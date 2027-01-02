// Package webapi exposes the headless core over HTTP/JSON on the loopback
// interface, with a token the UI is given at startup and an SSE stream of
// state changes. It is what the Flutter frontend talks to on every
// platform; the Go core runs in the same process (Android via c-shared, the
// desktop through the same library) or as cmd/bngcore for debugging.
package webapi

import (
	"bufio"
	"crypto/rand"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net"
	"net/http"
	"strconv"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/backup"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/service"
)

// Server serves the core's API.
type Server struct {
	svc   *service.Service
	token string
	mux   *http.ServeMux
	ln    net.Listener
	srv   *http.Server
}

// Start listens on a random loopback port and serves the core's API.
func Start(svc *service.Service) (*Server, error) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return nil, err
	}
	s := &Server{
		svc:   svc,
		token: randomToken(),
		mux:   http.NewServeMux(),
		ln:    ln,
	}
	s.routes()
	s.srv = &http.Server{
		Handler:           s.withAuth(s.mux),
		ReadHeaderTimeout: 10 * time.Second,
	}
	go func() {
		if err := s.srv.Serve(ln); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Printf("webapi: serve: %v", err)
		}
	}()
	return s, nil
}

// Port is the port the API listens on.
func (s *Server) Port() int {
	if a, ok := s.ln.Addr().(*net.TCPAddr); ok {
		return a.Port
	}
	return 0
}

// Token is the access token every request must carry.
func (s *Server) Token() string { return s.token }

// URL is where the API answers.
func (s *Server) URL() string {
	return "http://" + s.ln.Addr().String()
}

// Close stops the server.
func (s *Server) Close() error { return s.srv.Close() }

// randomToken makes a token no other program can guess.
func randomToken() string {
	b := make([]byte, 24)
	rand.Read(b)
	return hex.EncodeToString(b)
}

// withAuth checks the token, except on the ping route the UI uses to detect
// the backend before it knows anything else.
//
// A read (GET/HEAD) may name the token in the query string as well as in the
// X-BNG-Token header: image widgets (Flutter's Image.network) load a URL and
// cannot set a header. Anything that changes state still needs the header, so
// a URL carrying the token cannot be replayed as a write.
func (s *Server) withAuth(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/api/ping" {
			next.ServeHTTP(w, r)
			return
		}
		token := r.Header.Get("X-BNG-Token")
		if token == "" && (r.Method == http.MethodGet || r.Method == http.MethodHead) {
			token = r.URL.Query().Get("token")
		}
		if subtle.ConstantTimeCompare([]byte(token), []byte(s.token)) != 1 {
			http.Error(w, `{"error":"forbidden"}`, http.StatusForbidden)
			return
		}
		next.ServeHTTP(w, r)
	})
}

// routes registers every endpoint.
func (s *Server) routes() {
	m := s.mux
	m.HandleFunc("/api/ping", s.handlePing)
	m.HandleFunc("/api/status", s.handleStatus)
	m.HandleFunc("/api/events", s.handleEvents)

	m.HandleFunc("/api/login/cookie", s.handleLoginCookie)
	m.HandleFunc("/api/login/qr", s.handleLoginQR)
	m.HandleFunc("/api/login/qr/poll", s.handleLoginQRPoll)
	m.HandleFunc("/api/login/fake", s.handleLoginFake)
	m.HandleFunc("/api/logout", s.handleLogout)

	m.HandleFunc("/api/user", s.handleUser)
	m.HandleFunc("/api/settings", s.handleSettings)
	m.HandleFunc("/api/network", s.handleNetwork)
	m.HandleFunc("/api/tune", s.handleTune)
	m.HandleFunc("/api/tune/start", s.handleTuneStart)
	m.HandleFunc("/api/tune/cancel", s.handleTuneCancel)

	m.HandleFunc("/api/list", s.handleList)
	m.HandleFunc("/api/search", s.handleSearch)
	m.HandleFunc("/api/index", s.handleIndex)
	m.HandleFunc("/api/detail", s.handleDetail)
	m.HandleFunc("/api/preview", s.handlePreview)
	m.HandleFunc("/api/preview/progress", s.handlePreviewProgress)
	m.HandleFunc("/api/localfs", s.handleLocalFS)
	m.HandleFunc("/api/pdf/info", s.handlePDFInfo)
	m.HandleFunc("/api/pdf/page", s.handlePDFPage)
	m.HandleFunc("/api/video/session", s.handleVideoSession)
	m.HandleFunc("/api/conflicts", s.handleConflicts)
	m.HandleFunc("/api/undo", s.handleUndo)
	m.HandleFunc("/api/mkdir", s.handleMkdir)
	m.HandleFunc("/api/rename", s.handleRename)
	m.HandleFunc("/api/move", s.handleMove)
	m.HandleFunc("/api/copy", s.handleCopy)
	m.HandleFunc("/api/delete", s.handleDelete)
	m.HandleFunc("/api/recycle", s.handleRecycle)
	m.HandleFunc("/api/recycle/restore", s.handleRecycleRestore)
	m.HandleFunc("/api/recycle/purge", s.handleRecyclePurge)
	m.HandleFunc("/api/recycle/empty", s.handleRecycleEmpty)
	m.HandleFunc("/api/shares", s.handleShares)
	m.HandleFunc("/api/shares/cancel", s.handleSharesCancel)
	m.HandleFunc("/api/share/open", s.handleShareOpen)
	m.HandleFunc("/api/share/list", s.handleShareList)
	m.HandleFunc("/api/share/save", s.handleShareSave)
	m.HandleFunc("/api/offline", s.handleOffline)
	m.HandleFunc("/api/offline/cancel", s.handleOfflineCancel)
	m.HandleFunc("/api/offline/delete", s.handleOfflineDelete)

	m.HandleFunc("/api/upload", s.handleUpload)
	m.HandleFunc("/api/download", s.handleDownload)
	m.HandleFunc("/api/transfers", s.handleTransfers)
	m.HandleFunc("/api/transfers/action", s.handleTransferAction)
	m.HandleFunc("/api/transfers/clear", s.handleTransfersClear)
	m.HandleFunc("/api/transfers/pause-all", s.handleTransfersPauseAll)
	m.HandleFunc("/api/transfers/resume-all", s.handleTransfersResumeAll)

	m.HandleFunc("/api/backup", s.handleBackup)
	m.HandleFunc("/api/backup/run", s.handleBackupRun)
	m.HandleFunc("/api/backup/cancel", s.handleBackupCancel)
	m.HandleFunc("/api/backup/pause", s.handleBackupPause)
	m.HandleFunc("/api/backup/resume", s.handleBackupResume)
	m.HandleFunc("/api/backup/file/pause", s.handleBackupFilePause)
	m.HandleFunc("/api/backup/file/resume", s.handleBackupFileResume)
	m.HandleFunc("/api/backup/file/cancel", s.handleBackupFileCancel)
	m.HandleFunc("/api/backup/passphrase", s.handleBackupPassphrase)
	m.HandleFunc("/api/backup/keys/import", s.handleBackupKeyImport)
	m.HandleFunc("/api/backup/keys/remove", s.handleBackupKeyRemove)
	m.HandleFunc("/api/backup/keys/generate", s.handleBackupKeyGenerate)
	m.HandleFunc("/api/backup/keys/select", s.handleBackupKeySelect)
	m.HandleFunc("/api/backup/keys/label", s.handleBackupKeyLabel)
	m.HandleFunc("/api/backup/keys/trust", s.handleBackupKeyTrust)
	m.HandleFunc("/api/backup/conflicts", s.handleBackupConflicts)

	m.HandleFunc("/api/dedup", s.handleDedup)
	m.HandleFunc("/api/dedup/scan", s.handleDedupScan)
	m.HandleFunc("/api/dedup/delete", s.handleDedupDelete)
	m.HandleFunc("/api/dedup/cancel", s.handleDedupCancel)

	m.HandleFunc("/api/updates/check", s.handleUpdatesCheck)
	m.HandleFunc("/api/updates/download", s.handleUpdatesDownload)
	m.HandleFunc("/api/updates/install", s.handleUpdatesInstall)
}

// --- helpers ---------------------------------------------------------

// writeJSON answers with v.
func writeJSON(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	if err := json.NewEncoder(w).Encode(v); err != nil {
		log.Printf("webapi: encode: %v", err)
	}
}

// fail answers with an error the UI shows as is.
func fail(w http.ResponseWriter, err error) {
	status := http.StatusBadRequest
	if errors.Is(err, service.ErrNotLoggedIn) {
		status = http.StatusUnauthorized
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(map[string]string{"error": err.Error()})
}

// decode reads a JSON body into v.
func decode(r *http.Request, v any) error {
	defer r.Body.Close()
	data, err := io.ReadAll(io.LimitReader(r.Body, 4<<20))
	if err != nil {
		return err
	}
	if len(data) == 0 {
		return nil
	}
	return json.Unmarshal(data, v)
}

// query returns a query parameter with a default.
func query(r *http.Request, name, def string) string {
	if v := r.URL.Query().Get(name); v != "" {
		return v
	}
	return def
}

// wantMethod rejects a request of the wrong method.
func wantMethod(w http.ResponseWriter, r *http.Request, method string) bool {
	if r.Method != method {
		w.Header().Set("Allow", method)
		http.Error(w, `{"error":"method not allowed"}`, http.StatusMethodNotAllowed)
		return false
	}
	return true
}

// --- status and login ------------------------------------------------

func (s *Server) handlePing(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, map[string]any{"ok": true, "version": s.svc.Version()})
}

func (s *Server) handleStatus(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	writeJSON(w, s.svc.Status())
}

func (s *Server) handleUser(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	writeJSON(w, s.svc.Status())
}

func (s *Server) handleLoginCookie(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Cookie string `json:"cookie"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := s.svc.SignInCookie(body.Cookie); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, s.svc.Status())
}

func (s *Server) handleLoginQR(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	q, err := s.svc.StartQR()
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]any{
		"image":   base64.StdEncoding.EncodeToString(q.Image),
		"created": q.Created,
	})
}

func (s *Server) handleLoginQRPoll(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	state, err := s.svc.PollQR()
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]any{"state": string(state), "status": s.svc.Status()})
}

func (s *Server) handleLoginFake(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	if err := s.svc.SignInFake(); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, s.svc.Status())
}

func (s *Server) handleLogout(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	if err := s.svc.SignOut(); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, s.svc.Status())
}

// --- settings --------------------------------------------------------

func (s *Server) handleSettings(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		writeJSON(w, s.svc.Settings())
	case http.MethodPatch:
		// A PATCH overlays the keys it carries on the settings held now, so a
		// client that sends only what it changed (or a document with keys this
		// build does not know) cannot wipe the rest of the profile.
		var patch map[string]json.RawMessage
		if err := decode(r, &patch); err != nil {
			fail(w, err)
			return
		}
		if err := s.patchSettings(patch); err != nil {
			fail(w, err)
			return
		}
		writeJSON(w, s.svc.Settings())
	case http.MethodPut, http.MethodPost:
		var next service.Settings
		if err := decode(r, &next); err != nil {
			fail(w, err)
			return
		}
		if err := s.svc.UpdateSettings(func(st *service.Settings) { *st = next }); err != nil {
			fail(w, err)
			return
		}
		writeJSON(w, s.svc.Settings())
	default:
		http.Error(w, `{"error":"method not allowed"}`, http.StatusMethodNotAllowed)
	}
}

// patchSettings applies a PATCH body to the settings held now. The result is
// decoded back into service.Settings, whose JSON handling keeps unknown keys
// (top-level and inside backup) so they are written to settings.json again.
// Only the "backup" object is merged key by key; every other value (including
// the album_encrypt/album_dest maps inside it) is replaced as a whole, so a
// client removing a map entry is not undone by the old value.
func (s *Server) patchSettings(patch map[string]json.RawMessage) error {
	if len(patch) == 0 {
		return nil
	}
	current, err := json.Marshal(s.svc.Settings())
	if err != nil {
		return err
	}
	var base map[string]json.RawMessage
	if err := json.Unmarshal(current, &base); err != nil {
		return err
	}
	out := make(map[string]json.RawMessage, len(base)+len(patch))
	for key, value := range base {
		out[key] = value
	}
	for key, value := range patch {
		if key == "backup" {
			if baseBackup, errBase := jsonObjectOf(out[key]); errBase == nil {
				if patchBackup, errPatch := jsonObjectOf(value); errPatch == nil {
					for backupKey, backupValue := range patchBackup {
						baseBackup[backupKey] = backupValue
					}
					if merged, err := json.Marshal(baseBackup); err == nil {
						value = merged
					}
				}
			}
		}
		out[key] = value
	}
	encoded, err := json.Marshal(out)
	if err != nil {
		return err
	}
	var next service.Settings
	if err := json.Unmarshal(encoded, &next); err != nil {
		return err
	}
	return s.svc.UpdateSettings(func(st *service.Settings) { *st = next })
}

// jsonObjectOf decodes raw as a JSON object; null and arrays are not objects.
func jsonObjectOf(raw json.RawMessage) (map[string]json.RawMessage, error) {
	var obj map[string]json.RawMessage
	if err := json.Unmarshal(raw, &obj); err != nil {
		return nil, err
	}
	if obj == nil {
		return nil, errors.New("not a JSON object")
	}
	return obj, nil
}

// handleNetwork stores the runtime network state the frontend detects (the
// phone's mobile data and power saving mode, which a headless core cannot
// see) and returns it. GET is the stored state; POST/PUT replace all of it,
// so the core never keeps a stale value.
func (s *Server) handleNetwork(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		writeJSON(w, s.svc.NetworkState())
	case http.MethodPost, http.MethodPut:
		var next service.NetworkState
		if err := decode(r, &next); err != nil {
			fail(w, err)
			return
		}
		writeJSON(w, s.svc.SetNetworkState(next.Metered, next.PowerSave))
	default:
		http.Error(w, `{"error":"method not allowed"}`, http.StatusMethodNotAllowed)
	}
}

// --- automatic tuning ----------------------------------------------

// handleTune reports the 自动优化传输 state and the transfer plan in force.
func (s *Server) handleTune(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	writeJSON(w, s.svc.TuneStatus())
}

// handleTuneStart starts a measurement unless one is already running, and
// answers with the state right after the request.
func (s *Server) handleTuneStart(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	if err := s.svc.StartTune(); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, s.svc.TuneStatus())
}

// handleTuneCancel stops a measurement under way; its partial result is
// discarded, as MyGo does when the account changes.
func (s *Server) handleTuneCancel(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	s.svc.CancelTune()
	writeJSON(w, s.svc.TuneStatus())
}

// --- files -----------------------------------------------------------

func (s *Server) handleList(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	dir := query(r, "dir", "/")
	by := query(r, "by", "name")
	desc := query(r, "desc", "0") == "1" || query(r, "desc", "") == "true"
	files, err := s.svc.List(dir, by, desc)
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]any{"dir": dir, "files": files})
}

func (s *Server) handleSearch(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	res, err := s.svc.Search(query(r, "dir", "/"), query(r, "q", ""))
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, res)
}

// handleIndex reports the search cache's state (GET) or starts a crawl
// (POST) and returns the state as it is then. Publishing the progress and
// completion is the service's job, through the "index" SSE event.
func (s *Server) handleIndex(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		writeJSON(w, s.svc.IndexStatus())
	case http.MethodPost:
		if err := s.svc.StartIndexCrawl(true); err != nil {
			fail(w, err)
			return
		}
		writeJSON(w, s.svc.IndexStatus())
	default:
		w.Header().Set("Allow", "GET, POST")
		http.Error(w, `{"error":"method not allowed"}`, http.StatusMethodNotAllowed)
	}
}

func (s *Server) handleDetail(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	f, err := s.svc.Detail(query(r, "path", ""))
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, f)
}

func (s *Server) handlePreview(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	p, err := s.svc.Preview(query(r, "path", ""))
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, p)
}

// handlePreviewProgress reports how far a preview download has got. It is a
// read of the service's in-memory registry: it never starts a download.
func (s *Server) handlePreviewProgress(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	writeJSON(w, s.svc.PreviewProgress(query(r, "path", "")))
}

func (s *Server) handlePDFInfo(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	info, err := s.svc.PDFInfo(query(r, "path", ""))
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, info)
}

// handlePDFPage streams one rendered page as image/png.
func (s *Server) handlePDFPage(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	index := 0
	if v := query(r, "index", "0"); v != "" {
		if n, err := strconv.Atoi(v); err == nil {
			index = n
		}
	}
	width := 0
	if v := query(r, "width", ""); v != "" {
		if n, err := strconv.Atoi(v); err == nil {
			width = n
		}
	}
	data, err := s.svc.PDFPage(query(r, "path", ""), index, width)
	if err != nil {
		fail(w, err)
		return
	}
	w.Header().Set("Content-Type", "image/png")
	w.Header().Set("Cache-Control", "max-age=300")
	w.Write(data)
}

func (s *Server) handleLocalFS(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	listing, err := s.svc.LocalFS(query(r, "path", ""), query(r, "files", "") == "1")
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, listing)
}

func (s *Server) handleVideoSession(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Path string `json:"path"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	qualities, err := s.svc.VideoSession(body.Path)
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]any{"qualities": qualities})
}

func (s *Server) handleMkdir(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Dir  string `json:"dir"`
		Name string `json:"name"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := s.svc.Mkdir(body.Dir, body.Name); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]bool{"ok": true})
}

func (s *Server) handleRename(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Path string `json:"path"`
		Name string `json:"name"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := s.svc.Rename(body.Path, body.Name); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]bool{"ok": true})
}

func (s *Server) handleMove(w http.ResponseWriter, r *http.Request) {
	s.handlePathsOp(w, r, s.svc.Move)
}

func (s *Server) handleCopy(w http.ResponseWriter, r *http.Request) {
	s.handlePathsOp(w, r, s.svc.Copy)
}

func (s *Server) handlePathsOp(w http.ResponseWriter, r *http.Request, fn func([]string, string, string) error) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Paths    []string `json:"paths"`
		Dir      string   `json:"dir"`
		Conflict string   `json:"conflict"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := fn(body.Paths, body.Dir, body.Conflict); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]bool{"ok": true})
}

// handleUndo reports the undo state (GET) or reverses the last step (POST).
func (s *Server) handleUndo(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		depth, label := s.svc.UndoStatus()
		writeJSON(w, map[string]any{"depth": depth, "label": label})
	case http.MethodPost:
		label, err := s.svc.Undo()
		if err != nil {
			fail(w, err)
			return
		}
		depth, next := s.svc.UndoStatus()
		writeJSON(w, map[string]any{"undone": label, "depth": depth, "label": next})
	default:
		http.Error(w, `{"error":"method not allowed"}`, http.StatusMethodNotAllowed)
	}
}

// handleConflicts reports which of the names already exist in a folder, so
// the UI can ask about them before moving or uploading.
func (s *Server) handleConflicts(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Dir   string   `json:"dir"`
		Names []string `json:"names"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	conflicts, err := s.svc.Conflicts(body.Dir, body.Names)
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]any{"conflicts": conflicts})
}

func (s *Server) handleDelete(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Paths []string `json:"paths"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := s.svc.Delete(body.Paths); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]bool{"ok": true})
}

func (s *Server) handleRecycle(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	items, err := s.svc.Recycle()
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]any{"items": items})
}

func (s *Server) handleRecycleRestore(w http.ResponseWriter, r *http.Request) {
	s.handleIDs(w, r, s.svc.RestoreRecycle)
}

func (s *Server) handleRecyclePurge(w http.ResponseWriter, r *http.Request) {
	s.handleIDs(w, r, s.svc.PurgeRecycle)
}

func (s *Server) handleRecycleEmpty(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	if err := s.svc.EmptyRecycle(); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]bool{"ok": true})
}

func (s *Server) handleIDs(w http.ResponseWriter, r *http.Request, fn func([]int64) error) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		IDs []int64 `json:"ids"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := fn(body.IDs); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]bool{"ok": true})
}

func (s *Server) handleShares(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		items, err := s.svc.Shares()
		if err != nil {
			fail(w, err)
			return
		}
		writeJSON(w, map[string]any{"items": items})
	case http.MethodPost:
		var body struct {
			Paths []string `json:"paths"`
			Pwd   string   `json:"pwd"`
			Days  int      `json:"days"`
		}
		if err := decode(r, &body); err != nil {
			fail(w, err)
			return
		}
		link, err := s.svc.CreateShare(body.Paths, body.Pwd, body.Days)
		if err != nil {
			fail(w, err)
			return
		}
		writeJSON(w, map[string]any{"link": link})
	default:
		http.Error(w, `{"error":"method not allowed"}`, http.StatusMethodNotAllowed)
	}
}

func (s *Server) handleSharesCancel(w http.ResponseWriter, r *http.Request) {
	s.handleIDs(w, r, s.svc.CancelShares)
}

func (s *Server) handleShareOpen(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Link string `json:"link"`
		Pwd  string `json:"pwd"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	sh, err := s.svc.OpenShare(body.Link, body.Pwd)
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, sh)
}

func (s *Server) handleShareList(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	files, err := s.svc.ShareList(query(r, "token", ""), query(r, "dir", "/"))
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]any{"files": files})
}

func (s *Server) handleShareSave(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Token string  `json:"token"`
		FsIDs []int64 `json:"fsIds"`
		Dir   string  `json:"dir"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	n, err := s.svc.SaveShared(body.Token, body.FsIDs, body.Dir)
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]any{"saved": n})
}

func (s *Server) handleOffline(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		items, err := s.svc.Offlines()
		if err != nil {
			fail(w, err)
			return
		}
		writeJSON(w, map[string]any{"items": items})
	case http.MethodPost:
		var body struct {
			Source string `json:"source"`
			Dir    string `json:"dir"`
		}
		if err := decode(r, &body); err != nil {
			fail(w, err)
			return
		}
		if err := s.svc.AddOffline(body.Source, body.Dir); err != nil {
			fail(w, err)
			return
		}
		writeJSON(w, map[string]bool{"ok": true})
	default:
		http.Error(w, `{"error":"method not allowed"}`, http.StatusMethodNotAllowed)
	}
}

func (s *Server) handleOfflineCancel(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		ID int64 `json:"id"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := s.svc.CancelOffline(body.ID); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]bool{"ok": true})
}

func (s *Server) handleOfflineDelete(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		ID int64 `json:"id"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := s.svc.DeleteOffline(body.ID); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]bool{"ok": true})
}

// --- transfers -------------------------------------------------------

func (s *Server) handleUpload(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Locals   []string `json:"locals"`
		Dir      string   `json:"dir"`
		Conflict string   `json:"conflict"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := s.svc.Upload(body.Locals, body.Dir, body.Conflict); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, s.svc.Transfers())
}

func (s *Server) handleDownload(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Paths []string `json:"paths"`
		Dir   string   `json:"dir"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := s.svc.Download(body.Paths, body.Dir); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, s.svc.Transfers())
}

func (s *Server) handleTransfers(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	writeJSON(w, s.svc.Transfers())
}

func (s *Server) handleTransferAction(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Action string  `json:"action"`
		IDs    []int64 `json:"ids"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := s.svc.DoTransfers(service.TransferAction(body.Action), body.IDs); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, s.svc.Transfers())
}

func (s *Server) handleTransfersClear(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	if err := s.svc.ClearTransfers(); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, s.svc.Transfers())
}

func (s *Server) handleTransfersPauseAll(w http.ResponseWriter, r *http.Request) {
	s.svc.PauseAllTransfers()
	writeJSON(w, s.svc.Transfers())
}

func (s *Server) handleTransfersResumeAll(w http.ResponseWriter, r *http.Request) {
	s.svc.ResumeAllTransfers()
	writeJSON(w, s.svc.Transfers())
}

// --- backup ----------------------------------------------------------

func (s *Server) handleBackup(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	writeJSON(w, s.svc.BackupStatus())
}

func (s *Server) handleBackupRun(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Folders    []backup.Folder `json:"folders"`
		Background bool            `json:"background"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if body.Background {
		// An automatic run from the platform scheduler: gated by the network
		// and power state, conflicts skipped without asking. A blocked attempt
		// is not an error; the status says why it was skipped.
		st, err := s.svc.StartBackupBackground(body.Folders)
		if err != nil {
			fail(w, err)
			return
		}
		writeJSON(w, st)
		return
	}
	if err := s.svc.StartBackup(body.Folders); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, s.svc.BackupStatus())
}

func (s *Server) handleBackupCancel(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	s.svc.CancelBackup()
	writeJSON(w, s.svc.BackupStatus())
}

func (s *Server) handleBackupPause(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	st, err := s.svc.PauseBackup()
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, st)
}

func (s *Server) handleBackupResume(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	st, err := s.svc.ResumeBackup()
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, st)
}

// backupFileRemote reads the one file a per-file backup call names: its full
// netdisk path. It answers the request itself when the body cannot be read.
func (s *Server) backupFileRemote(w http.ResponseWriter, r *http.Request) (string, bool) {
	if !wantMethod(w, r, http.MethodPost) {
		return "", false
	}
	var body struct {
		Remote string `json:"remote"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return "", false
	}
	// An empty path is no file: the service says 请指定文件, through fail(), so
	// the page shows the same kind of error it shows for every other bad request.
	return body.Remote, true
}

// handleBackupFilePause holds one file of the run back, the 暂停 button beside it
// in the upload list: the file stops, or never starts, and every other file goes
// on.
func (s *Server) handleBackupFilePause(w http.ResponseWriter, r *http.Request) {
	remote, ok := s.backupFileRemote(w, r)
	if !ok {
		return
	}
	st, err := s.svc.PauseBackupFile(remote)
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, st)
}

// handleBackupFileResume sends a paused file of the run again, in the same run.
func (s *Server) handleBackupFileResume(w http.ResponseWriter, r *http.Request) {
	remote, ok := s.backupFileRemote(w, r)
	if !ok {
		return
	}
	st, err := s.svc.ResumeBackupFile(remote)
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, st)
}

// handleBackupFileCancel drops one file from the run, without counting it failed.
func (s *Server) handleBackupFileCancel(w http.ResponseWriter, r *http.Request) {
	remote, ok := s.backupFileRemote(w, r)
	if !ok {
		return
	}
	st, err := s.svc.CancelBackupFile(remote)
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, st)
}

func (s *Server) handleBackupPassphrase(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Passphrase string `json:"passphrase"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := s.svc.SetBackupPassphrase(body.Passphrase); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, s.svc.BackupStatus())
}

func (s *Server) handleBackupKeyImport(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Kind       string `json:"kind"`
		Data       string `json:"data"`
		Passphrase string `json:"passphrase"`
		Label      string `json:"label"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := s.svc.ImportBackupKeyWithLabel(body.Kind, body.Data, body.Passphrase, body.Label); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, s.svc.BackupStatus())
}

func (s *Server) handleBackupKeyRemove(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Kind string `json:"kind"`
		ID   string `json:"id"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := s.svc.RemoveBackupKey(body.Kind, body.ID); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, s.svc.BackupStatus())
}

func (s *Server) handleBackupKeyGenerate(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Name       string `json:"name"`
		Email      string `json:"email"`
		Passphrase string `json:"passphrase"`
		Algorithm  string `json:"algorithm"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	pub, err := s.svc.GenerateBackupKeyPairWithAlgorithm(body.Name, body.Email, body.Passphrase, body.Algorithm)
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]any{"public": pub, "status": s.svc.BackupStatus()})
}

func (s *Server) handleBackupKeySelect(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		ID string `json:"id"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := s.svc.SelectBackupSigner(body.ID); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, s.svc.BackupStatus())
}

func (s *Server) handleBackupKeyLabel(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		ID    string `json:"id"`
		Label string `json:"label"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := s.svc.SetBackupSignerLabel(body.ID, body.Label); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, s.svc.BackupStatus())
}

func (s *Server) handleBackupKeyTrust(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		ID      string `json:"id"`
		Trusted bool   `json:"trusted"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := s.svc.SetBackupSignerTrust(body.ID, body.Trusted); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, s.svc.BackupStatus())
}

func (s *Server) handleBackupConflicts(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		RunID     uint64 `json:"runId"`
		Decisions []int  `json:"decisions"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := s.svc.ResolveBackupConflicts(body.RunID, body.Decisions); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]bool{"ok": true})
}

// --- dedup -----------------------------------------------------------

func (s *Server) handleDedup(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	writeJSON(w, s.svc.DedupStatus())
}

func (s *Server) handleDedupScan(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Root string `json:"root"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	if err := s.svc.ScanDuplicates(body.Root); err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, s.svc.DedupStatus())
}

func (s *Server) handleDedupDelete(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	var body struct {
		Paths []string `json:"paths"`
	}
	if err := decode(r, &body); err != nil {
		fail(w, err)
		return
	}
	n, err := s.svc.DeleteDuplicates(body.Paths)
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]any{"deleted": n, "status": s.svc.DedupStatus()})
}

func (s *Server) handleDedupCancel(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	s.svc.CancelDedup()
	writeJSON(w, s.svc.DedupStatus())
}

// --- updates ---------------------------------------------------------

func (s *Server) handleUpdatesCheck(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodGet) {
		return
	}
	info, err := s.svc.CheckUpdate()
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, info)
}

func (s *Server) handleUpdatesDownload(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	path, err := s.svc.DownloadUpdate()
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]any{"file": path})
}

func (s *Server) handleUpdatesInstall(w http.ResponseWriter, r *http.Request) {
	if !wantMethod(w, r, http.MethodPost) {
		return
	}
	path, err := s.svc.InstallUpdate()
	if err != nil {
		fail(w, err)
		return
	}
	writeJSON(w, map[string]any{"file": path})
}

// --- events ----------------------------------------------------------

// handleEvents streams state changes as server-sent events. A subscriber
// that goes away is dropped; the UI reconnects after a second.
func (s *Server) handleEvents(w http.ResponseWriter, r *http.Request) {
	flusher, ok := w.(http.Flusher)
	if !ok {
		http.Error(w, "streaming unsupported", http.StatusInternalServerError)
		return
	}
	h := w.Header()
	h.Set("Content-Type", "text/event-stream; charset=utf-8")
	h.Set("Cache-Control", "no-store")
	h.Set("Connection", "keep-alive")
	h.Set("X-Accel-Buffering", "no")
	w.WriteHeader(http.StatusOK)
	flusher.Flush()

	id, ch := s.svc.Hub().Subscribe()
	defer s.svc.Hub().Unsubscribe(id)

	bw := bufio.NewWriter(w)
	// The first event is the state as it is now, so a UI that just
	// connected does not wait for the next change. The index state goes
	// too: a UI that connected after a crawl finished would otherwise keep
	// its spinner until the next index event, which may never come.
	// The tuning state is sent as well, so a reconnecting card learns a probe
	// that finished while the stream was down.
	writeSSE(bw, "status", s.svc.Status())
	writeSSE(bw, "index", s.svc.IndexStatus())
	writeSSE(bw, "tune", s.svc.TuneStatus())
	bw.Flush()
	flusher.Flush()

	keep := time.NewTicker(20 * time.Second)
	defer keep.Stop()
	for {
		select {
		case <-r.Context().Done():
			return
		case <-keep.C:
			io.WriteString(bw, ": keep-alive\n\n")
			if bw.Flush() != nil {
				return
			}
			flusher.Flush()
		case ev, ok := <-ch:
			if !ok {
				return
			}
			writeSSE(bw, ev.Type, ev.Data)
			if err := bw.Flush(); err != nil {
				return
			}
			flusher.Flush()
		}
	}
}

// writeSSE writes one event.
func writeSSE(w *bufio.Writer, typ string, data any) {
	payload, err := json.Marshal(data)
	if err != nil {
		return
	}
	if typ != "" {
		w.WriteString("event: ")
		w.WriteString(typ)
		w.WriteString("\n")
	}
	w.WriteString("data: ")
	w.Write(payload)
	w.WriteString("\n\n")
}
