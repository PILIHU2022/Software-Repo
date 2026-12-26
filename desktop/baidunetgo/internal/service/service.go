package service

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"os"
	"path"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/auth"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/fakepan"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/pdf"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/stream"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/transfer"
)

// Phase is where the core is in signing in.
type Phase string

const (
	PhaseBooting Phase = "booting" // reading the saved session
	PhaseLogin   Phase = "login"   // waiting for the user to sign in
	PhaseReady   Phase = "ready"   // signed in
)

// Config starts the core.
type Config struct {
	// DataDir holds the session, settings, transfer state and backup state,
	// like the desktop app's user data directory.
	DataDir string
	// CacheDir holds thumbnails and temporary preview copies.
	CacheDir string
	// Fake signs in to the in-process fake netdisk instead of Baidu.
	Fake bool
	// Version is the build's version, reported to the UI.
	Version string
	// Background marks a core that runs for a platform scheduler such as
	// Android's WorkManager: the Go core does not arm its own time.AfterFunc
	// automatic backup timer (the platform schedules the runs), while manual
	// and background runs still work.
	Background bool
}

// Service is the headless core. Its methods are safe from any goroutine;
// state that a request changes is guarded by mu and published to the UI as
// an SSE event.
type Service struct {
	cfg     Config
	version string

	mu       sync.Mutex
	settings Settings
	store    *auth.Store
	phase    Phase
	// netMu guards net, the runtime network state the frontend reports. It
	// is its own mutex so a poll of that state never waits on mu.
	netMu   sync.Mutex
	net     NetworkState
	nd      *baidu.Client
	user    *baidu.User
	quota   baidu.Quota
	lastErr string
	fakeSrv *fakepan.Server
	xfer    *transfer.Manager
	stream  *stream.Server
	qr      *baidu.QRLogin
	closed  bool

	undoStack  []undoEntry
	backup     backupState
	dedup      dedupState
	updates    updateState
	tune       tuneState
	recycleGen uint64
	// index caches the netdisk's directory tree for search.
	index searchIndex
	// progress tracks preview downloads for the UI's progress poll.
	preview previewProgress

	hub *Hub

	// autoUpdateOnce stops the launch's silent update check from running
	// more than once.
	autoUpdateOnce sync.Once
}

// New loads the settings and makes a core; Start boots it.
func New(cfg Config) (*Service, error) {
	if cfg.DataDir == "" {
		return nil, errors.New("service: no data directory")
	}
	if err := os.MkdirAll(cfg.DataDir, 0o700); err != nil {
		return nil, err
	}
	if cfg.CacheDir == "" {
		cfg.CacheDir = filepath.Join(cfg.DataDir, "cache")
	}
	os.MkdirAll(cfg.CacheDir, 0o700)
	s := &Service{
		cfg:      cfg,
		version:  cfg.Version,
		settings: LoadSettings(cfg.DataDir),
		phase:    PhaseBooting,
		hub:      NewHub(),
	}
	// The session is sealed with a keyring key when there is one; a headless
	// core has none, so auth.Store falls back to a 0600 session.key beside
	// it.
	s.store = &auth.Store{Dir: cfg.DataDir}
	return s, nil
}

// Start boots the session in the background and returns.
func (s *Service) Start() {
	// Compile PDFium now rather than when the first preview asks for it: it
	// takes a while on a phone and would look like a stuck first page. Warm
	// does the work on its own goroutine.
	pdf.Warm()
	go s.boot()
}

// Close shuts the core down: it saves the transfer queue and settings and
// stops the stream server.
func (s *Service) Close() {
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		return
	}
	s.closed = true
	xfer := s.xfer
	str := s.stream
	srv := s.fakeSrv
	s.mu.Unlock()

	s.CancelTune()
	s.backup.cancel()
	// Stop a crawl under way; its epoch is bumped so late results are
	// dropped rather than written after the core has closed.
	s.forgetIndex()
	if xfer != nil {
		xfer.Close()
	}
	if str != nil {
		str.Close()
	}
	if srv != nil {
		srv.Close()
	}
	s.hub.Close()
}

// Hub returns the event hub the web layer subscribes to.
func (s *Service) Hub() *Hub { return s.hub }

// DataDir is the profile directory.
func (s *Service) DataDir() string { return s.cfg.DataDir }

// Version is the build's version.
func (s *Service) Version() string { return s.version }

// Status is the state the UI draws its shell from.
type Status struct {
	Phase   Phase     `json:"phase"`
	Fake    bool      `json:"fake"`
	Version string    `json:"version"`
	Error   string    `json:"error,omitempty"`
	User    *UserInfo `json:"user,omitempty"`
	Quota   *Quota    `json:"quota,omitempty"`
}

// UserInfo is the signed-in account.
type UserInfo struct {
	UID       uint64 `json:"uid"`
	Name      string `json:"name"`
	AvatarURL string `json:"avatarUrl,omitempty"`
	VIP       int    `json:"vip"`
	VIPLabel  string `json:"vipLabel,omitempty"`
	VIPUntil  string `json:"vipUntil,omitempty"`
}

// Quota is the netdisk's space.
type Quota struct {
	Used  int64 `json:"used"`
	Total int64 `json:"total"`
}

// Status returns the current phase and account.
func (s *Service) Status() Status {
	s.mu.Lock()
	defer s.mu.Unlock()
	st := Status{Phase: s.phase, Fake: s.cfg.Fake, Version: s.version, Error: s.lastErr}
	if s.user != nil {
		u := UserInfo{
			UID: s.user.UID, Name: s.user.Name, AvatarURL: s.user.Avatar,
			VIP: s.user.VIP, VIPLabel: s.user.VIPLabel(),
		}
		if !s.user.VIPUntil.IsZero() {
			u.VIPUntil = s.user.VIPUntil.Format(time.RFC3339)
		}
		st.User = &u
	}
	if s.phase == PhaseReady {
		st.Quota = &Quota{Used: s.quota.Used, Total: s.quota.Total}
	}
	return st
}

// publish sends an event to every subscriber; it never blocks.
func (s *Service) publish(typ string, data any) {
	s.hub.Publish(Event{Type: typ, Data: data})
}

// notice shows a toast in the UI.
func (s *Service) notice(level, text string) {
	s.publish("notice", map[string]string{"level": level, "text": text})
}

// Settings returns a copy of the current settings.
func (s *Service) Settings() Settings {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.settings
}

// UpdateSettings changes the settings through fn, saves them and publishes
// the new object.
func (s *Service) UpdateSettings(fn func(*Settings)) error {
	s.mu.Lock()
	fn(&s.settings)
	next := s.settings
	s.mu.Unlock()
	if err := next.Save(s.cfg.DataDir); err != nil {
		return err
	}
	s.applyTransferSettings(next)
	s.publish("settings", next)
	s.maybeAutoTune()
	return nil
}

// client returns the signed-in client or ErrNotLoggedIn.
func (s *Service) client() (*baidu.Client, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.nd == nil {
		return nil, ErrNotLoggedIn
	}
	return s.nd, nil
}

// ErrNotLoggedIn is what operations return before signing in, or after the
// session expired.
var ErrNotLoggedIn = errors.New("登录已失效，请重新登录")

// boot signs in with the saved session, else asks the user to sign in.
func (s *Service) boot() {
	defer func() {
		if r := recover(); r != nil {
			log.Printf("service: boot: %v", r)
			s.setPhaseError(PhaseLogin, fmt.Sprint(r))
		}
	}()
	if s.cfg.Fake {
		srv := fakepan.New()
		s.mu.Lock()
		s.fakeSrv = srv
		s.mu.Unlock()
		s.signInWith(baidu.OpenAt(baidu.Credentials{BDUSS: "fake", UID: 1}, srv.URL), true)
		return
	}
	var cr baidu.Credentials
	err := s.store.Load(&cr)
	if err != nil {
		if !errors.Is(err, auth.ErrNoSession) {
			log.Printf("service: session: %v", err)
		}
		s.setPhase(PhaseLogin)
		return
	}
	c := baidu.Open(cr)
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	u, err := c.User(ctx)
	if err != nil {
		if errors.Is(err, baidu.ErrNotLoggedIn) {
			s.setPhaseError(PhaseLogin, "登录已失效，请重新登录")
			return
		}
		// Offline, say: keep the saved session for the next try.
		s.setPhaseError(PhaseLogin, "无法连接百度网盘："+err.Error())
		return
	}
	s.attach(c, u)
}

// setPhase changes the phase and publishes the status.
func (s *Service) setPhase(p Phase) {
	s.mu.Lock()
	s.phase = p
	s.lastErr = ""
	s.mu.Unlock()
	s.publish("status", s.Status())
}

// setPhaseError changes the phase with a message for the login screen.
func (s *Service) setPhaseError(p Phase, msg string) {
	s.mu.Lock()
	s.phase = p
	s.lastErr = msg
	s.mu.Unlock()
	s.publish("status", s.Status())
}

// attach wires a verified client: session, quota, transfers and the stream
// server.
func (s *Service) attach(c *baidu.Client, u *baidu.User) {
	// Stop a probe of an earlier session: its result would describe the
	// wrong account.
	s.CancelTune()
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	q, _ := c.Quota(ctx)
	cancel()

	expired := func(err error) bool { return errors.Is(err, baidu.ErrNotLoggedIn) }
	m := transfer.New(c, expired, filepath.Join(s.cfg.DataDir, "transfers.json"))
	m.OnChange = func() { s.publishTransfers() }
	m.OnFinish = func(t transfer.Task) {
		s.publishTransfers()
		if t.State == transfer.Done && t.Kind == transfer.Download {
			s.notice("done", "下载完成："+t.Name)
		}
	}
	str, err := stream.Start(c, expired)
	if err != nil {
		log.Printf("service: stream: %v", err)
	}

	s.mu.Lock()
	s.nd = c
	s.user = u
	s.quota = baidu.Quota{Total: q.Total, Used: q.Used}
	s.lastErr = ""
	if s.xfer != nil {
		s.xfer.Close()
	}
	s.xfer = m
	if s.stream != nil {
		s.stream.Close()
	}
	s.stream = str
	set := s.settings
	s.mu.Unlock()

	// Apply the saved transfer plan (measured hosts, block size and counts)
	// before anything starts, as MyGo's useSettings does after a sign-in.
	s.applyTransferSettings(set)

	s.loadNetdiskGen()
	s.attachIndex()
	// Publish Ready only once the search index knows this account: a list or
	// index request that arrives right after sign-in must be able to start a
	// crawl instead of being silently dropped for a missing uid.
	s.mu.Lock()
	s.phase = PhaseReady
	s.mu.Unlock()
	// Keep the session's cookies fresh: the netdisk rotates them.
	c.OnChange(func() { s.persistSession(c) })
	s.persistSession(c)
	// Whatever was running or waiting when the app was killed must not wait
	// for a tap on 继续: signed in, it goes on from the breakpoint by itself.
	// Tasks the user paused were saved paused, so they stay paused; done and
	// failed ones are left alone.
	resumed := m.ResumeInterrupted()
	s.publish("status", s.Status())
	s.publishTransfers()
	if resumed > 0 {
		s.notice("info", fmt.Sprintf("已继续 %d 个未完成的传输，从断点接着传", resumed))
	}
	// Opening the app backs up once: the first automatic run is due a few
	// seconds from now (backupFirstDelay) and the interval after that. The
	// timer itself decides at that moment whether the network and power state
	// allow the run (see runScheduledBackup); sign-out and Close cancel it.
	// A background core leaves automatic runs to the platform scheduler
	// (see Config.Background), so it arms no timer at all.
	if !s.cfg.Background && set.Backup.Auto && set.Backup.Interval > 0 {
		s.scheduleBackup()
	}
	// Measure once after signing in when 自动优化传输 is on and no current
	// measurement exists, as MyGo's maybeTune does.
	s.maybeAutoTune()
}

// persistSession seals the credentials into the data directory.
func (s *Service) persistSession(c *baidu.Client) {
	if s.cfg.Fake || s.store == nil {
		return
	}
	if err := s.store.Save(c.Credentials()); err != nil {
		log.Printf("service: save session: %v", err)
	}
}

// signInWith checks the credentials and attaches the client.
func (s *Service) signInWith(c *baidu.Client, fresh bool) {
	s.mu.Lock()
	s.phase = PhaseBooting
	s.mu.Unlock()
	s.publish("status", s.Status())
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	u, err := c.User(ctx)
	if err != nil {
		if errors.Is(err, baidu.ErrNotLoggedIn) {
			s.setPhaseError(PhaseLogin, "Cookie 已失效，请重新登录")
		} else {
			s.setPhaseError(PhaseLogin, "登录失败："+err.Error())
		}
		return
	}
	s.attach(c, u)
}

// SignInCookie signs in with a pasted cookie header or BDUSS.
func (s *Service) SignInCookie(cookie string) error {
	cr, err := baidu.ParseCredentials(cookie)
	if err != nil {
		return err
	}
	c := baidu.Open(cr)
	s.mu.Lock()
	s.phase = PhaseBooting
	s.mu.Unlock()
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	u, err := c.User(ctx)
	if err != nil {
		if errors.Is(err, baidu.ErrNotLoggedIn) {
			return errors.New("Cookie 已失效，请重新登录")
		}
		return fmt.Errorf("登录失败：%w", err)
	}
	s.attach(c, u)
	return nil
}

// SignInFake signs in to the in-process fake netdisk, for demos and tests:
// no account, no network, a small sample tree.
func (s *Service) SignInFake() error {
	srv := fakepan.New()
	s.mu.Lock()
	if s.fakeSrv != nil {
		s.fakeSrv.Close()
	}
	s.fakeSrv = srv
	s.mu.Unlock()
	s.signInWith(baidu.OpenAt(baidu.Credentials{BDUSS: "fake", UID: 1}, srv.URL), true)
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.phase != PhaseReady {
		return errors.New("假网盘登录失败")
	}
	return nil
}

// QRLogin is the QR sign-in state.
type QRLogin struct {
	Image   []byte `json:"-"` // the PNG, served separately
	Sign    string `json:"sign,omitempty"`
	Created string `json:"created,omitempty"`
}

// QRState is where a QR sign-in is.
type QRState string

const (
	QRWaiting   QRState = "waiting"
	QRScanned   QRState = "scanned"
	QRConfirmed QRState = "confirmed"
	QRExpired   QRState = "expired"
)

// StartQR asks Baidu for a QR code.
func (s *Service) StartQR() (*QRLogin, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	q, err := baidu.NewQRLogin(ctx)
	if err != nil {
		return nil, err
	}
	s.mu.Lock()
	s.qr = q
	s.mu.Unlock()
	return &QRLogin{Image: q.Image, Created: time.Now().Format(time.RFC3339)}, nil
}

// PollQR polls the QR code once; confirmed signs the user in.
func (s *Service) PollQR() (QRState, error) {
	s.mu.Lock()
	q := s.qr
	s.mu.Unlock()
	if q == nil {
		return QRExpired, errors.New("没有二维码，请重新获取")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	st, err := q.Poll(ctx)
	if err != nil {
		// A network hiccup reads as waiting, as the desktop app reads it.
		return QRWaiting, nil
	}
	switch st {
	case baidu.QRScanned:
		return QRScanned, nil
	case baidu.QRExpired:
		return QRExpired, nil
	case baidu.QRConfirmed:
		cr, err := q.Finish(ctx)
		if err != nil {
			return QRExpired, err
		}
		c := baidu.Open(cr)
		s.mu.Lock()
		s.qr = nil
		s.mu.Unlock()
		s.signInWith(c, true)
		s.mu.Lock()
		phase := s.phase
		s.mu.Unlock()
		if phase != PhaseReady {
			return QRExpired, errors.New("扫码登录失败，请重试")
		}
		return QRConfirmed, nil
	}
	return QRWaiting, nil
}

// SignOut forgets the session and returns to the login screen.
func (s *Service) SignOut() error {
	s.CancelTune()
	s.backup.cancel()
	s.mu.Lock()
	xfer := s.xfer
	s.xfer = nil
	str := s.stream
	s.stream = nil
	s.nd = nil
	s.user = nil
	s.quota = baidu.Quota{}
	s.phase = PhaseLogin
	s.lastErr = ""
	set := s.settings
	set.SkipImport = true
	s.settings = set
	store := s.store
	s.mu.Unlock()

	if xfer != nil {
		xfer.Close()
	}
	if str != nil {
		str.Close()
	}
	if err := set.Save(s.cfg.DataDir); err != nil {
		log.Printf("service: save settings: %v", err)
	}
	if store != nil {
		if err := store.Clear(); err != nil {
			log.Printf("service: clear session: %v", err)
		}
	}
	s.clearUndo()
	// Drop the account's in-memory index; the file stays for next time.
	s.forgetIndex()
	s.publish("status", s.Status())
	return nil
}

// streamServer returns the loopback stream server, or an error when the
// loopback listener could not start.
func (s *Service) streamServer() (*stream.Server, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.stream == nil {
		return nil, errors.New("播放服务未就绪")
	}
	return s.stream, nil
}

// jsonString renders v as JSON, for the cache files and for logging.
func jsonString(v any) string {
	data, err := json.Marshal(v)
	if err != nil {
		return ""
	}
	return string(data)
}

// now formats a time for the UI, or "" for the zero time.
func now(t time.Time) string {
	if t.IsZero() {
		return ""
	}
	return t.Format(time.RFC3339)
}

// cleanPath makes a netdisk path absolute and clean.
func cleanPath(p string) string {
	p = strings.TrimSpace(p)
	if p == "" {
		return "/"
	}
	if !strings.HasPrefix(p, "/") {
		p = "/" + p
	}
	return path.Clean(p)
}

// Event is one SSE message.
type Event struct {
	Type string
	Data any
}

// Hub fans events out to the web layer's SSE connections.
type Hub struct {
	mu     sync.Mutex
	nextID int
	subs   map[int]chan Event
	closed bool
}

// NewHub makes an event hub.
func NewHub() *Hub {
	return &Hub{subs: map[int]chan Event{}}
}

// Subscribe registers a listener; the returned channel is closed when the
// hub closes.
func (h *Hub) Subscribe() (int, <-chan Event) {
	ch := make(chan Event, 64)
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.closed {
		close(ch)
		return 0, ch
	}
	h.nextID++
	id := h.nextID
	h.subs[id] = ch
	return id, ch
}

// Unsubscribe drops a listener.
func (h *Hub) Unsubscribe(id int) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if ch, ok := h.subs[id]; ok {
		delete(h.subs, id)
		close(ch)
	}
}

// Publish sends e to every listener, dropping it for a listener whose
// buffer is full instead of blocking the caller.
func (h *Hub) Publish(e Event) {
	h.mu.Lock()
	defer h.mu.Unlock()
	for _, ch := range h.subs {
		select {
		case ch <- e:
		default:
		}
	}
}

// Close closes every listener channel.
func (h *Hub) Close() {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.closed {
		return
	}
	h.closed = true
	for id, ch := range h.subs {
		delete(h.subs, id)
		close(ch)
	}
}
