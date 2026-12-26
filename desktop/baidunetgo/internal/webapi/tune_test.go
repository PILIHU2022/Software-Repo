package webapi

import (
	"encoding/json"
	"net/http"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/service"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/tune"
)

// waitTuneIdle polls GET /api/tune until no probe is running.
func waitTuneIdle(t *testing.T, api *Server, base string) service.TuneStatus {
	t.Helper()
	deadline := time.Now().Add(20 * time.Second)
	for {
		var st service.TuneStatus
		if err := getJSON(t, api, base+"/api/tune", &st); err != nil {
			t.Fatalf("GET /api/tune: %v", err)
		}
		if !st.Running {
			return st
		}
		if time.Now().After(deadline) {
			t.Fatalf("测速没有结束：%+v", st)
		}
		time.Sleep(20 * time.Millisecond)
	}
}

// The tuning card reads the plan in force from GET /api/tune; on a fresh
// fake profile the switch is off, so the legacy manual plan stays in force.
func TestTuneStatusDefaultsOnFakeCore(t *testing.T) {
	api, _, base := startTestCore(t)

	var st service.TuneStatus
	if err := getJSON(t, api, base+"/api/tune", &st); err != nil {
		t.Fatalf("GET /api/tune: %v", err)
	}
	if st.Running || st.Error != "" || st.Auto || st.Measured || st.Record != nil {
		t.Errorf("status = %+v, want idle, manual and unmeasured", st)
	}
	if st.VIP != 2 {
		t.Errorf("vip = %d, want the fake SVIP (%d)", st.VIP, 2)
	}
	want := service.TuneStatus{Config: service.TuneConfig{
		Threads: 4, Parallel: 2, Upload: 4, Block: 4 << 20, Ahead: 4,
	}}
	if !reflect.DeepEqual(st.Config, want.Config) {
		t.Errorf("config = %+v, want the legacy manual plan %+v", st.Config, want.Config)
	}
	if st.BestHost != "" || st.Speed != 0 {
		t.Errorf("unmeasured status has a host or speed: %+v", st)
	}
}

// A manual 重新测速 runs the probe in the background; a second start does not
// restart it and a cancel ends it without saving a partial result.
func TestTuneStartAndCancelOverHTTP(t *testing.T) {
	api, _, base := startTestCore(t)

	var started service.TuneStatus
	if err := postJSON(t, api, base+"/api/tune/start", nil, &started); err != nil {
		t.Fatalf("POST /api/tune/start: %v", err)
	}
	if !started.Running {
		// The default probe lasts seconds, so a synchronous response must see
		// it running, not finished.
		t.Fatalf("POST /api/tune/start did not leave a probe running: %+v", started)
	}
	if started.Auto || started.Measured || started.Stage != "" {
		t.Errorf("freshly started status = %+v", started)
	}

	// Starting again while it runs is accepted and keeps the run in place.
	var again service.TuneStatus
	if err := postJSON(t, api, base+"/api/tune/start", nil, &again); err != nil {
		t.Fatalf("second POST /api/tune/start: %v", err)
	}
	if !again.Running || again.StartedAt != started.StartedAt {
		t.Errorf("second start reset the probe: %q -> %q", started.StartedAt, again.StartedAt)
	}

	var canceled service.TuneStatus
	if err := postJSON(t, api, base+"/api/tune/cancel", nil, &canceled); err != nil {
		t.Fatalf("POST /api/tune/cancel: %v", err)
	}
	st := waitTuneIdle(t, api, base)
	if st.Error != "测速已取消" {
		t.Errorf("error = %q, want 测速已取消", st.Error)
	}
	if st.Record != nil || st.Measured {
		t.Errorf("a canceled probe kept a measurement: %+v", st)
	}
}

// auto_tune belongs to the settings document: the switch written by the card
// is what GET /api/tune reports. Before sign-in a start is refused and no
// probe can run.
func TestTuneSettingsAndStartBeforeSignIn(t *testing.T) {
	api, base, dir := startCoreOnly(t)

	var st service.TuneStatus
	if err := getJSON(t, api, base+"/api/tune", &st); err != nil {
		t.Fatalf("GET /api/tune: %v", err)
	}
	if st.Auto || st.Measured || st.Running || st.VIP != 0 {
		t.Errorf("signed-out status = %+v", st)
	}
	want := service.TuneConfig{
		Threads: 4, Parallel: 2, Upload: 4, Block: 4 << 20, Ahead: 4,
	}
	if !reflect.DeepEqual(st.Config, want) {
		t.Errorf("signed-out config = %+v, want %+v", st.Config, want)
	}

	// Starting before sign-in is a 401 with the core's message.
	req, err := http.NewRequest(http.MethodPost, base+"/api/tune/start", nil)
	if err != nil {
		t.Fatalf("request: %v", err)
	}
	req.Header.Set("X-BNG-Token", api.Token())
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("POST /api/tune/start: %v", err)
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusUnauthorized {
		t.Errorf("POST /api/tune/start before sign-in = %d, want 401", res.StatusCode)
	}
	var failure struct {
		Error string `json:"error"`
	}
	if err := json.NewDecoder(res.Body).Decode(&failure); err != nil {
		t.Fatalf("decode error answer: %v", err)
	}
	if failure.Error != service.ErrNotLoggedIn.Error() {
		t.Errorf("error = %q, want %q", failure.Error, service.ErrNotLoggedIn.Error())
	}
	if st := waitTuneIdle(t, api, base); st.Measured || st.Record != nil {
		t.Errorf("a refused start measured something: %+v", st)
	}

	// Turning the switch on writes auto_tune and the status follows.
	var patched service.Settings
	if err := patchJSON(t, api, base+"/api/settings", map[string]any{"auto_tune": true}, &patched); err != nil {
		t.Fatalf("PATCH auto_tune=true: %v", err)
	}
	if patched.AutoTune == nil || !*patched.AutoTune {
		t.Fatalf("auto_tune = %v, want true", patched.AutoTune)
	}
	if err := getJSON(t, api, base+"/api/tune", &st); err != nil {
		t.Fatalf("GET /api/tune: %v", err)
	}
	if !st.Auto {
		t.Errorf("status auto = false after enabling the switch: %+v", st)
	}

	// Turning it off and changing the manual numbers makes the card's
	// fallback plan visible without any measurement.
	var next service.Settings
	if err := patchJSON(t, api, base+"/api/settings", map[string]any{
		"auto_tune": false, "threads": 8, "parallel_download": 5, "upload": 2,
	}, &next); err != nil {
		t.Fatalf("PATCH auto_tune=false: %v", err)
	}
	if next.AutoTune == nil || *next.AutoTune {
		t.Fatalf("auto_tune = %v, want an explicit false", next.AutoTune)
	}
	if err := getJSON(t, api, base+"/api/tune", &st); err != nil {
		t.Fatalf("GET /api/tune: %v", err)
	}
	if st.Auto {
		t.Errorf("status auto = true after disabling the switch: %+v", st)
	}
	if st.Config.Threads != 8 || st.Config.Parallel != 5 || st.Config.Upload != 2 {
		t.Errorf("manual config = %+v, want 8/5/2", st.Config)
	}
	if st.Config.Block != 4<<20 || st.Config.Ahead != 4 {
		t.Errorf("unmeasured block/ahead = %d/%d, want the legacy 4 MiB/4", st.Config.Block, st.Config.Ahead)
	}

	// The explicit false reached settings.json (not just the in-memory copy).
	if set := service.LoadSettings(dir); set.AutoTune == nil || *set.AutoTune {
		t.Errorf("settings.json auto_tune = %v, want false", set.AutoTune)
	}
}

// startTuneCoreWithSettings starts a signed-in fake core over a profile whose
// settings were saved before the core opened, and its API.
func startTuneCoreWithSettings(t *testing.T, set service.Settings) (*Server, string) {
	t.Helper()
	dir := t.TempDir()
	if err := set.Save(dir); err != nil {
		t.Fatalf("save settings: %v", err)
	}
	svc, err := service.New(service.Config{DataDir: dir, Fake: true, Version: "test"})
	if err != nil {
		t.Fatalf("service.New: %v", err)
	}
	api, err := Start(svc)
	if err != nil {
		t.Fatalf("webapi.Start: %v", err)
	}
	t.Cleanup(func() {
		api.Close()
		svc.Close()
	})
	svc.Start()
	base := api.URL()
	deadline := time.Now().Add(45 * time.Second)
	for time.Now().Before(deadline) {
		var st service.Status
		if err := getJSON(t, api, base+"/api/status", &st); err == nil && st.Phase == service.PhaseReady {
			return api, base
		}
		time.Sleep(50 * time.Millisecond)
	}
	t.Fatalf("the core never signed in to the fake netdisk")
	return nil, ""
}

// A record already on disk can carry a signed download address from before the
// probe redacted its errors: GET /api/tune must not publish it, including in
// the legacy record's per-sample errors.
func TestTuneStatusRedactsSignedURLsOverHTTP(t *testing.T) {
	signed := `Get "https://d.pcs.baidu.com/file?fid=1&sign=SECRET_SIGN&token=SECRET_TOKEN&access_token=SECRET_ACCESS": dial tcp 127.0.0.1:1: connect: connection refused`
	res := &tune.Result{
		Version: tune.Version,
		File:    "/电影/测速.mkv",
		Size:    512 << 20,
		Hosts:   []tune.Sample{{Host: "fast.example", Speed: 9e6, Err: signed}},
		Threads: []tune.Sample{{Value: 8, Speed: 9e6, Err: signed}},
		Blocks:  []tune.Sample{{Value: 4 << 20, Speed: 9e6, Err: signed}},
		Files:   []tune.Sample{{Value: 2, Speed: 9e6, Err: signed}},
		Upload:  []tune.Sample{{Value: 8, Speed: 5e6, Err: signed}},
		// The upload probe's own failure text, the same shape a real PCS
		// refusal takes.
		UploadErr: signed,
		At:        time.Date(2026, 2, 21, 10, 30, 0, 0, time.UTC),
	}
	auto := true
	set := service.Settings{
		AutoTune:        &auto,
		AutoTuneStarted: true,
		Tune:            &service.TuneRecord{VIP: 2, Result: res},
	}
	api, base := startTuneCoreWithSettings(t, set)

	var raw json.RawMessage
	if err := getJSON(t, api, base+"/api/tune", &raw); err != nil {
		t.Fatalf("GET /api/tune: %v", err)
	}
	body := string(raw)
	for _, bad := range []string{
		"http://", "https://", "pan.baidu.com", "baidupcs.com",
		"sign=", "token=", "access_token=", "bduss=", "stoken=", "SECRET",
	} {
		if strings.Contains(body, bad) {
			t.Errorf("GET /api/tune still carries %q: %s", bad, body)
		}
	}
	if !strings.Contains(body, "网盘") {
		t.Errorf("GET /api/tune lost the redaction placeholder: %s", body)
	}

	var st service.TuneStatus
	if err := json.Unmarshal(raw, &st); err != nil {
		t.Fatalf("decode status: %v", err)
	}
	if st.Record == nil || st.Record.Result == nil || !st.Auto || !st.Measured {
		t.Errorf("status after reading the seeded record = %+v", st)
	}
}
