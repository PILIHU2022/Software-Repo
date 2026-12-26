package service

import (
	"context"
	"errors"
	"fmt"
	"log"
	"sync"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/remote"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/stream"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/tune"
)

// The probe's timings and data budget. They are variables so a test can
// shorten the probe instead of waiting seconds for each measurement.
var (
	// tunePer is how long each measurement of a probe lasts at most, as
	// MyGo's tunePer.
	tunePer = 5 * time.Second
	// tuneTimeout bounds the whole probe, as MyGo's runTune.
	tuneTimeout = 4 * time.Minute
	// tuneBudget is the bytes downloaded in all, shared by the measurements.
	tuneBudget     = int64(400 << 20)
	tuneBudgetVIP2 = int64(1200 << 20)
	// tuneMinFile and tuneMinFileSmall are the file sizes the probe looks
	// for, first the large ones and then the small fallback.
	tuneMinFile      = int64(128 << 20)
	tuneMinFileSmall = int64(24 << 20)
)

// legacyAhead is how many chunks previews and the loopback stream read
// ahead before any measurement, the value stream.Start used.
const legacyAhead = 4

var (
	errTuneCanceled = errors.New("测速已取消")
	errTuneTimeout  = errors.New("测速超时")
)

// tuneState is the 自动优化传输 card's state and the probe under way.
type tuneState struct {
	mu       sync.Mutex
	running  bool
	cancelFn context.CancelFunc
	announce bool
	stage    string
	err      string
	started  time.Time
	finished time.Time
	lastPub  time.Time
}

// TuneConfig is the transfer plan in force.
type TuneConfig struct {
	Threads  int      `json:"threads"`
	Parallel int      `json:"parallel"`
	Upload   int      `json:"upload"`
	Block    int64    `json:"block"`
	Ahead    int      `json:"ahead"`
	Hosts    []string `json:"hosts,omitempty"`
}

// TuneStatus is what the 自动优化传输 card draws and what GET /api/tune
// answers. The snake_case fields match the rest of the Android-owned keys.
type TuneStatus struct {
	Running    bool        `json:"running"`
	Stage      string      `json:"stage,omitempty"`
	Error      string      `json:"error,omitempty"`
	Auto       bool        `json:"auto"`
	Measured   bool        `json:"measured"`
	VIP        int         `json:"vip"`
	Config     TuneConfig  `json:"config"`
	BestHost   string      `json:"best_host,omitempty"`
	Speed      float64     `json:"speed"`
	Record     *TuneRecord `json:"record,omitempty"`
	StartedAt  string      `json:"started_at,omitempty"`
	FinishedAt string      `json:"finished_at,omitempty"`
}

// TuneResultFor returns the stored measurement when it was made with vip
// and the current probe version, else nil.
func (s Settings) TuneResultFor(vip int) *tune.Result {
	if t := s.Tune; t != nil && t.VIP == vip && t.Result != nil && t.Result.Version == tune.Version {
		return t.Result
	}
	return nil
}

// AutoTuneEnabled reports whether the connection counts follow the
// measurement. An explicit auto_tune key wins. Otherwise a profile written
// by MyGo (manual_transfer off, with a current measurement) is automatic,
// and a legacy profile with neither keeps the manual counts the core always
// used, so adding the feature does not change an existing install.
func (s Settings) AutoTuneEnabled(vip int) bool {
	if s.AutoTune != nil {
		return *s.AutoTune
	}
	if s.Manual {
		return false
	}
	if s.TuneResultFor(vip) != nil {
		return true
	}
	return false
}

// transferPlan is the transfer settings in force and how they were chosen.
type transferPlan struct {
	Config   tune.Config
	Auto     bool
	Measured bool
}

// transferPlanFor follows MyGo's transferConfig: the measured host, block
// size and read-ahead are used whenever a valid measurement exists, even
// when the user chose the connection counts by hand; the counts follow the
// measurement only while automatic tuning is on. Without an automatic
// choice and without a measurement the old core's manual defaults stay
// exactly as they were.
func transferPlanFor(set Settings, vip int) transferPlan {
	measured := set.TuneResultFor(vip)
	auto := set.AutoTuneEnabled(vip)
	cfg := tune.Recommend(vip, measured)
	if !auto {
		cfg.Threads = set.ThreadsOrDefault()
		cfg.Parallel = set.ParallelDownloadOrDefault()
		cfg.Upload = set.UploadOrDefault()
		if measured == nil {
			cfg.Ahead = legacyAhead
		}
	}
	return transferPlan{Config: cfg, Auto: auto, Measured: measured != nil}
}

func tuneConfigDTO(cfg tune.Config) TuneConfig {
	return TuneConfig{
		Threads: cfg.Threads, Parallel: cfg.Parallel, Upload: cfg.Upload,
		Block: cfg.Block, Ahead: cfg.Ahead, Hosts: cfg.Hosts,
	}
}

// tuneSettings returns the settings and the signed-in membership without
// holding the settings lock.
func (s *Service) tuneSettings() (Settings, int) {
	s.mu.Lock()
	defer s.mu.Unlock()
	vip := 0
	if s.user != nil {
		vip = s.user.VIP
	}
	return s.settings, vip
}

// sameClient reports whether c is still the signed-in client.
func (s *Service) sameClient(c *baidu.Client) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return c != nil && s.nd == c
}

// TuneStatus returns the tuning card's state.
func (s *Service) TuneStatus() TuneStatus {
	set, vip := s.tuneSettings()
	plan := transferPlanFor(set, vip)
	t := &s.tune
	t.mu.Lock()
	st := TuneStatus{
		Running: t.running, Stage: t.stage, Error: t.err,
		Auto: plan.Auto, Measured: plan.Measured, VIP: vip,
		Config:     tuneConfigDTO(plan.Config),
		StartedAt:  now(t.started),
		FinishedAt: now(t.finished),
	}
	if len(plan.Config.Hosts) > 0 {
		st.BestHost = plan.Config.Hosts[0]
	}
	t.mu.Unlock()
	st.Record = redactedTuneRecord(set.Tune)
	if plan.Measured && set.Tune != nil && set.Tune.Result != nil {
		st.Speed = set.Tune.Result.Total(plan.Config)
	}
	return st
}

// redactedTuneRecord returns a copy of rec whose measurement carries no
// netdisk address in its error texts. A record saved before the probe
// redacted them can still hold a signed URL, and /api/tune publishes the
// record to the UI.
func redactedTuneRecord(rec *TuneRecord) *TuneRecord {
	if rec == nil || rec.Result == nil {
		return rec
	}
	out := *rec
	out.Result = tune.RedactResult(rec.Result)
	return &out
}

// applyTransferSettings pushes the transfer plan in force into the queue,
// the netdisk client's download-host order and the preview/stream read-ahead.
func (s *Service) applyTransferSettings(set Settings) {
	s.mu.Lock()
	m := s.xfer
	c := s.nd
	vip := 0
	if s.user != nil {
		vip = s.user.VIP
	}
	s.mu.Unlock()
	plan := transferPlanFor(set, vip)
	if m != nil {
		// MyGo's Parallel is the download concurrency; the upload queue keeps
		// Android's own parallel_upload limit so a tuned download plan does
		// not silently change how many uploads run at once.
		m.Configure(plan.Config.Threads, plan.Config.Upload, plan.Config.Parallel, set.ParallelUploadOrDefault())
		m.SetBlock(plan.Config.Block)
		m.SetLimits(int64(set.DownLimit)<<20, int64(set.UpLimit)<<20)
	}
	if c != nil {
		c.SetHosts(plan.Config.Hosts)
		// Previews (remote.ReadAll) and the loopback stream both follow the
		// measured read-ahead, clamped as MyGo's useStreaming clamps it.
		ahead := min(max(plan.Config.Ahead, 2), 8)
		remote.SetParallel(ahead)
		if str := s.streamServerOrNil(); str != nil {
			str.SetAhead(ahead)
		}
	}
}

// streamServerOrNil returns the stream server, if the stream is up.
func (s *Service) streamServerOrNil() *stream.Server {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.stream
}

// maybeAutoTune starts the one automatic probe across sign-ins, as MyGo's
// maybeTune: only when automatic tuning is on, no current measurement
// exists, and no earlier attempt was recorded.
func (s *Service) maybeAutoTune() {
	if s.cfg.Background {
		return
	}
	s.mu.Lock()
	ready := !s.closed && s.nd != nil
	s.mu.Unlock()
	if !ready {
		return
	}
	set, vip := s.tuneSettings()
	if !set.AutoTuneEnabled(vip) || set.TuneResultFor(vip) != nil {
		return
	}
	if set.AutoTuneStarted || len(set.TuneAttempts) != 0 {
		return
	}
	// Record the start before network work so an interrupted probe is not
	// retried at every sign-in.
	if err := s.UpdateSettings(func(st *Settings) { st.AutoTuneStarted = true }); err != nil {
		log.Printf("service: tune: save auto start: %v", err)
		return
	}
	if err := s.startTune(false); err != nil {
		log.Printf("service: tune: auto probe: %v", err)
	}
}

// StartTune starts a measurement of download and upload speeds in the
// background, unless one is already running. It returns ErrNotLoggedIn
// before signing in.
func (s *Service) StartTune() error { return s.startTune(true) }

// startTune is StartTune with whether the run should show its outcome as a
// notice: a tap on 重新测速 does, the automatic probe does not.
func (s *Service) startTune(announce bool) error {
	c, err := s.client()
	if err != nil {
		return err
	}
	t := &s.tune
	t.mu.Lock()
	if t.running {
		t.mu.Unlock()
		return nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), tuneTimeout)
	t.running = true
	t.cancelFn = cancel
	t.announce = announce
	t.stage = ""
	t.err = ""
	t.started = time.Now()
	t.finished = time.Time{}
	t.lastPub = time.Time{}
	t.mu.Unlock()

	s.publish("tune", s.TuneStatus())
	_, vip := s.tuneSettings()
	go s.runTune(ctx, cancel, c, vip)
	return nil
}

// CancelTune stops the probe under way, if any. Its partial result is
// discarded.
func (s *Service) CancelTune() {
	t := &s.tune
	t.mu.Lock()
	cancel := t.cancelFn
	t.mu.Unlock()
	if cancel != nil {
		cancel()
	}
}

// runTune measures transfers, on large files of the account read into
// nowhere and uploads never finished, and keeps the result, as MyGo's
// runTune.
func (s *Service) runTune(ctx context.Context, cancel context.CancelFunc, c *baidu.Client, vip int) {
	defer cancel()
	defer func() {
		if r := recover(); r != nil {
			log.Printf("service: tune: %v", r)
			s.finishTune(c, vip, nil, fmt.Errorf("测速出错：%v", r))
		}
	}()

	var (
		res *tune.Result
		err error
	)
	files, ferr := tune.FindFiles(ctx, c, tuneMinFile, 2)
	if ferr != nil {
		files, ferr = tune.FindFiles(ctx, c, tuneMinFileSmall, 2)
	}
	if ferr != nil {
		err = ferr
	} else {
		budget := tuneBudget
		if vip == 2 {
			budget = tuneBudgetVIP2
		}
		res, err = tune.Probe(ctx, c, files, tune.Options{
			VIP: vip, Per: tunePer, Budget: budget, Upload: true,
			Stage: s.setTuneStage,
		})
	}
	// A cancel during file discovery may surface as "no large file found"
	// rather than a context error, so the context decides the outcome.
	if ctxErr := ctx.Err(); ctxErr != nil {
		res = nil
		err = errTuneCanceled
		if errors.Is(ctxErr, context.DeadlineExceeded) {
			err = errTuneTimeout
		}
	}
	switch {
	case errors.Is(err, context.Canceled):
		err = errTuneCanceled
	case errors.Is(err, context.DeadlineExceeded):
		err = errTuneTimeout
	}
	s.finishTune(c, vip, res, err)
}

// setTuneStage records what the probe measures now and pushes it to the UI,
// at most every 180 ms.
func (s *Service) setTuneStage(name string) {
	t := &s.tune
	at := time.Now()
	t.mu.Lock()
	if !t.running {
		t.mu.Unlock()
		return
	}
	t.stage = name
	pub := at.Sub(t.lastPub) >= 180*time.Millisecond
	if pub {
		t.lastPub = at
	}
	t.mu.Unlock()
	if pub {
		s.publish("tune", s.TuneStatus())
	}
}

// finishTune records the outcome, saves a successful measurement into
// settings.json (applying it at once) and tells the UI.
func (s *Service) finishTune(c *baidu.Client, vip int, res *tune.Result, err error) {
	t := &s.tune
	t.mu.Lock()
	t.running = false
	t.stage = ""
	t.cancelFn = nil
	t.finished = time.Now()
	announce := t.announce
	t.announce = false
	if err != nil {
		// A probe's error can carry the signed download address it failed
		// on; neither the card nor a toast may show it.
		t.err = tune.RedactURLs(err.Error())
	} else {
		t.err = ""
	}
	t.mu.Unlock()

	switch {
	case err != nil:
		if announce && !errors.Is(err, errTuneCanceled) {
			s.notice("error", "测速失败："+tune.RedactURLs(err.Error()))
		}
	case res == nil:
	case !s.sameClient(c):
		// Signed out or switched account while measuring: the result does
		// not describe the account signed in now, so drop it as MyGo does.
	default:
		// Keep an old or future measurement from writing a signed address
		// into settings.json.
		res = tune.RedactResult(res)
		if uerr := s.UpdateSettings(func(st *Settings) {
			// Decide from the settings before this result is stored: when
			// automatic tuning was off (explicitly, or because a legacy
			// profile has no auto_tune key and no current measurement yet),
			// a manual probe must not turn it on and replace the manual
			// connection counts. Record the user's choice as an explicit
			// false; the measured hosts, block and read-ahead still apply.
			wasAuto := st.AutoTuneEnabled(vip)
			if st.AutoTune == nil && !wasAuto {
				off := false
				st.AutoTune = &off
			}
			st.Tune = &TuneRecord{VIP: vip, Result: res}
		}); uerr != nil {
			log.Printf("service: save tune: %v", uerr)
			if announce {
				s.notice("error", "无法保存测速结果："+tune.RedactURLs(uerr.Error()))
			}
		} else if announce {
			set, nowVIP := s.tuneSettings()
			plan := transferPlanFor(set, nowVIP)
			s.notice("success", fmt.Sprintf("已根据测速优化：每个文件 %d 个连接，同时 %d 个文件，约 %s",
				plan.Config.Threads, plan.Config.Parallel, humanSpeed(res.Total(plan.Config))))
		}
	}
	s.publish("tune", s.TuneStatus())
}

// humanSpeed formats bytes a second the way MyGo's toast did.
func humanSpeed(bps float64) string {
	if bps <= 0 {
		return "—"
	}
	const unit = 1024.0
	f := bps
	for _, u := range []string{"B", "KB", "MB", "GB", "TB"} {
		if f < unit {
			if f < 10 {
				return fmt.Sprintf("%.1f %s/s", f, u)
			}
			return fmt.Sprintf("%.0f %s/s", f, u)
		}
		f /= unit
	}
	return fmt.Sprintf("%.1f PB/s", f)
}
