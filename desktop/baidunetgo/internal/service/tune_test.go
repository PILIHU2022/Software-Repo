package service

import (
	"context"
	"encoding/json"
	"errors"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/remote"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/tune"
)

const tuneTestMB = 1 << 20

// measuredResult is a probe result with every number chosen away from the
// free-account defaults, so the tests notice when a value is ignored.
func measuredResult() *tune.Result {
	mb := float64(tuneTestMB)
	return &tune.Result{
		Version: tune.Version,
		File:    "/电影/测速.mkv",
		Size:    512 << 20,
		Hosts: []tune.Sample{
			{Host: "slow.example", Speed: 5 * mb, Bytes: 5 * tuneTestMB},
			{Host: "fast.example", Speed: 9 * mb, Bytes: 9 * tuneTestMB},
		},
		Threads: []tune.Sample{
			{Value: 1, Speed: 8.5 * mb},
			{Value: 2, Speed: 9 * mb},
			{Value: 4, Speed: 9 * mb},
		},
		Blocks: []tune.Sample{
			{Value: 1 * tuneTestMB, Speed: 9 * mb},
			{Value: 2 * tuneTestMB, Speed: 8 * mb},
			{Value: 4 * tuneTestMB, Speed: 8 * mb},
		},
		Files: []tune.Sample{
			{Value: 1, Speed: 9 * mb},
			{Value: 2, Speed: 9 * mb},
		},
		Upload: []tune.Sample{
			{Value: 4, Speed: 5 * mb},
			{Value: 8, Speed: 5 * mb},
			{Value: 16, Speed: 9 * mb},
			{Value: 32, Speed: 9 * mb},
		},
		At: time.Date(2026, 2, 21, 10, 30, 0, 0, time.UTC),
	}
}

func boolPtr(v bool) *bool { return &v }

// TestTransferPlanFollowsTheMyGoRules pins how the stored measurement,
// auto_tune, manual_transfer and the manual numbers combine.
func TestTransferPlanFollowsTheMyGoRules(t *testing.T) {
	measured := measuredResult()
	// The fake netdisk's user is an SVIP; this fixture is its measurement.
	wantMeasured := tune.Config{
		Threads: 1, Parallel: 2, Upload: 16,
		Block: 1 << 20, Ahead: 2, Hosts: []string{"fast.example", "slow.example"},
	}
	if got := tune.Recommend(2, measured); !reflect.DeepEqual(got, wantMeasured) {
		t.Fatalf("test fixture no longer matches tune.Recommend: %+v", got)
	}

	cases := []struct {
		name    string
		set     Settings
		vip     int
		want    tune.Config
		auto    bool
		measure bool
	}{
		{
			name: "legacy profile keeps the old manual defaults",
			set:  Settings{},
			want: tune.Config{Threads: 4, Parallel: 2, Upload: 4, Block: tune.DefaultBlock, Ahead: 4},
		},
		{
			name: "legacy profile keeps its own manual counts",
			set:  Settings{Threads: 8, ParallelDownload: 5, Upload: 2},
			want: tune.Config{Threads: 8, Parallel: 5, Upload: 2, Block: tune.DefaultBlock, Ahead: 4},
		},
		{
			name: "auto_tune on before measuring uses the membership defaults",
			set:  Settings{AutoTune: boolPtr(true)},
			want: tune.Config{Threads: 2, Parallel: 2, Upload: 4, Block: tune.DefaultBlock, Ahead: 2},
			auto: true,
		},
		{
			name: "auto_tune on follows the measurement",
			set:  Settings{AutoTune: boolPtr(true), Tune: &TuneRecord{VIP: 2, Result: measured}},
			vip:  2,
			want: wantMeasured,
			auto: true, measure: true,
		},
		{
			name: "manual_transfer keeps the manual counts but the measured host, block and ahead",
			set: Settings{
				Threads: 8, ParallelDownload: 5, Upload: 2, Manual: true,
				Tune: &TuneRecord{VIP: 2, Result: measured},
			},
			vip: 2,
			want: tune.Config{
				Threads: 8, Parallel: 5, Upload: 2,
				Block: 1 << 20, Ahead: 2, Hosts: []string{"fast.example", "slow.example"},
			},
			measure: true,
		},
		{
			name: "auto_tune off keeps the manual counts but the measured host, block and ahead",
			set: Settings{
				Threads: 8, ParallelDownload: 5, Upload: 2, AutoTune: boolPtr(false),
				Tune: &TuneRecord{VIP: 2, Result: measured},
			},
			vip: 2,
			want: tune.Config{
				Threads: 8, Parallel: 5, Upload: 2,
				Block: 1 << 20, Ahead: 2, Hosts: []string{"fast.example", "slow.example"},
			},
			measure: true,
		},
		{
			name: "a MyGo profile with a current measurement is automatic",
			set:  Settings{Tune: &TuneRecord{VIP: 2, Result: measured}},
			vip:  2,
			want: wantMeasured,
			auto: true, measure: true,
		},
		{
			name: "a measurement of another membership is ignored",
			set:  Settings{AutoTune: boolPtr(true), Tune: &TuneRecord{VIP: 1, Result: measured}},
			vip:  2,
			want: tune.Config{Threads: 16, Parallel: 3, Upload: 8, Block: tune.DefaultBlock, Ahead: 4},
			auto: true,
		},
		{
			name: "an old probe version is ignored",
			set: Settings{
				AutoTune: boolPtr(true),
				Tune: &TuneRecord{VIP: 0, Result: func() *tune.Result {
					r := measuredResult()
					r.Version = tune.Version - 1
					return r
				}()},
			},
			want: tune.Config{Threads: 2, Parallel: 2, Upload: 4, Block: tune.DefaultBlock, Ahead: 2},
			auto: true,
		},
		{
			name: "SVIP defaults before measuring",
			set:  Settings{AutoTune: boolPtr(true)},
			vip:  2,
			want: tune.Config{Threads: 16, Parallel: 3, Upload: 8, Block: tune.DefaultBlock, Ahead: 4},
			auto: true,
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			plan := transferPlanFor(tc.set, tc.vip)
			if !reflect.DeepEqual(plan.Config, tc.want) {
				t.Errorf("config = %+v, want %+v", plan.Config, tc.want)
			}
			if plan.Auto != tc.auto || plan.Measured != tc.measure {
				t.Errorf("auto/measured = %v/%v, want %v/%v", plan.Auto, plan.Measured, tc.auto, tc.measure)
			}
			// AutoTuneEnabled is what maybeAutoTune asks, so it must agree.
			if got := tc.set.AutoTuneEnabled(tc.vip); got != tc.auto {
				t.Errorf("AutoTuneEnabled = %v, want %v", got, tc.auto)
			}
		})
	}
}

// TestAutoTuneSettingsRoundTrip keeps auto_tune, auto_tune_started and
// MyGo's tune_attempts in settings.json, with false and absent distinct.
func TestAutoTuneSettingsRoundTrip(t *testing.T) {
	dir := t.TempDir()
	started := time.Date(2026, 2, 21, 10, 0, 0, 0, time.UTC)
	set := Settings{
		AutoTune:        boolPtr(true),
		AutoTuneStarted: true,
		TuneAttempts:    map[int]time.Time{2: started},
	}
	if err := set.Save(dir); err != nil {
		t.Fatalf("save: %v", err)
	}
	got := LoadSettings(dir)
	if got.AutoTune == nil || !*got.AutoTune || !got.AutoTuneStarted {
		t.Errorf("auto settings lost in the round trip: %+v", got)
	}
	if !got.TuneAttempts[2].Equal(started) {
		t.Errorf("tune_attempts = %v, want %v", got.TuneAttempts, started)
	}

	// Explicit false must survive as false, while an absent key stays absent.
	off, err := json.Marshal(Settings{AutoTune: boolPtr(false)})
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	if !strings.Contains(string(off), `"auto_tune":false`) {
		t.Errorf("explicit false not written: %s", off)
	}
	absent, err := json.Marshal(Settings{})
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	if strings.Contains(string(absent), "auto_tune") {
		t.Errorf("absent auto_tune must not be written: %s", absent)
	}
}

// fastTune shortens a probe so a test measures the fake netdisk in
// milliseconds, not in seconds.
func fastTune(t *testing.T, per time.Duration) {
	t.Helper()
	oldPer, oldTimeout, oldBudget, oldVIP2 := tunePer, tuneTimeout, tuneBudget, tuneBudgetVIP2
	tunePer = per
	tuneTimeout = 30 * time.Second
	tuneBudget = 2 << 20
	tuneBudgetVIP2 = 2 << 20
	oldRemote := remote.Parallel
	t.Cleanup(func() {
		tunePer, tuneTimeout, tuneBudget, tuneBudgetVIP2 = oldPer, oldTimeout, oldBudget, oldVIP2
		remote.SetParallel(oldRemote)
	})
}

// tuneTestService starts a core over a temp profile and signs it in to the
// fake netdisk. SignInFake runs attach, which is where an automatic probe
// starts.
func tuneTestService(t *testing.T, set Settings, cfg Config) *Service {
	t.Helper()
	dir := t.TempDir()
	if err := set.Save(dir); err != nil {
		t.Fatalf("save settings: %v", err)
	}
	cfg.DataDir = dir
	s, err := New(cfg)
	if err != nil {
		t.Fatalf("service.New: %v", err)
	}
	t.Cleanup(s.Close)
	if err := s.SignInFake(); err != nil {
		t.Fatalf("SignInFake: %v", err)
	}
	return s
}

// waitTuneIdle waits for the probe under way to record its outcome.
func waitTuneIdle(t *testing.T, s *Service, timeout time.Duration) TuneStatus {
	t.Helper()
	deadline := time.Now().Add(timeout)
	for {
		st := s.TuneStatus()
		if !st.Running {
			return st
		}
		if time.Now().After(deadline) {
			t.Fatalf("测速在 %s 内没有结束：%+v", timeout, st)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

// TestAutoTuneProbeOnFakeNetdisk runs the whole path on the fake netdisk:
// signing in starts the probe once, the result is saved to settings.json and
// applied to the transfer manager, previews, stream and client host order.
func TestAutoTuneProbeOnFakeNetdisk(t *testing.T) {
	fastTune(t, 20*time.Millisecond)
	set := Settings{AutoTune: boolPtr(true)}
	s := tuneTestService(t, set, Config{})

	// Sign-in started the probe; asking again is a no-op while it runs.
	first := s.TuneStatus()
	if !first.Running {
		// The fake may already have finished on a very fast machine; that
		// still means the automatic probe started.
		if !first.Measured {
			t.Fatalf("the automatic probe did not start: %+v", first)
		}
	} else {
		if err := s.StartTune(); err != nil {
			t.Fatalf("second StartTune: %v", err)
		}
		// A second start must not reset the run in progress.
		if again := s.TuneStatus(); again.StartedAt != first.StartedAt {
			t.Errorf("a second StartTune restarted the probe: %q -> %q", first.StartedAt, again.StartedAt)
		}
	}

	st := waitTuneIdle(t, s, 30*time.Second)
	if st.Error != "" {
		t.Fatalf("probe failed: %s", st.Error)
	}
	if !st.Auto || !st.Measured || st.Record == nil || st.Record.Result == nil {
		t.Fatalf("state after probe = %+v", st)
	}
	if st.Record.VIP != 2 || st.Record.Result.Version != tune.Version {
		t.Errorf("record = vip %d version %d", st.Record.VIP, st.Record.Result.Version)
	}
	if len(st.Config.Hosts) == 0 || st.BestHost != st.Config.Hosts[0] {
		t.Fatalf("hosts = %v best = %q", st.Config.Hosts, st.BestHost)
	}
	if st.Speed <= 0 {
		t.Errorf("speed = %v, want the measured total", st.Speed)
	}
	if st.Config.Threads <= 0 || st.Config.Parallel <= 0 || st.Config.Upload <= 0 || st.Config.Block <= 0 || st.Config.Ahead <= 0 {
		t.Errorf("config = %+v", st.Config)
	}

	// settings.json carries the measurement and the one-shot auto marker.
	saved := LoadSettings(s.cfg.DataDir)
	if saved.Tune == nil || saved.Tune.Result == nil {
		t.Fatalf("no tune record saved: %+v", saved.Tune)
	}
	if !saved.AutoTuneStarted {
		t.Errorf("auto_tune_started was not saved")
	}
	if saved.AutoTune == nil || !*saved.AutoTune {
		t.Errorf("auto_tune lost while saving the result")
	}

	// The plan was applied to the transfer queue.
	info := s.xfer.Info()
	if info.Threads != st.Config.Threads || info.Upload != st.Config.Upload || info.ParallelDown != st.Config.Parallel {
		t.Errorf("transfer manager = %+v, plan = %+v", info, st.Config)
	}
	if info.ParallelUp != DefaultParallel {
		t.Errorf("upload concurrency = %d, want the Android default %d", info.ParallelUp, DefaultParallel)
	}
	if s.xfer.Block != st.Config.Block {
		t.Errorf("download block = %d, want %d", s.xfer.Block, st.Config.Block)
	}

	// Previews and the loopback stream follow the clamped read-ahead.
	wantAhead := min(max(st.Config.Ahead, 2), 8)
	if got := remote.Parallel; got != wantAhead {
		t.Errorf("remote.Parallel = %d, want %d", got, wantAhead)
	}
	if stream := s.streamServerOrNil(); stream == nil {
		t.Errorf("stream server missing after sign-in")
	} else if stream.Ahead != wantAhead {
		t.Errorf("stream.Ahead = %d, want %d", stream.Ahead, wantAhead)
	}

	// The measured host is preferred by the client's link ordering.
	c, err := s.client()
	if err != nil {
		t.Fatalf("client: %v", err)
	}
	links, err := c.DownloadURLs(context.Background(), st.Record.Result.File)
	if err != nil {
		t.Fatalf("DownloadURLs(%q): %v", st.Record.Result.File, err)
	}
	if len(links) == 0 {
		t.Fatalf("no download links for %q", st.Record.Result.File)
	}
	if got := baidu.Host(links[0]); got != st.BestHost {
		t.Errorf("first download link host = %q, want fastest %q", got, st.BestHost)
	}
}

// TestMaybeAutoTuneSkipsWhatItShould covers the one-shot guards around the
// automatic probe.
func TestMaybeAutoTuneSkipsWhatItShould(t *testing.T) {
	fastTune(t, 20*time.Millisecond)

	cases := []struct {
		name     string
		set      Settings
		cfg      Config
		measured bool
	}{
		{
			name: "auto_tune off does not probe",
			set:  Settings{AutoTune: boolPtr(false)},
		},
		{
			name: "legacy profile without auto_tune does not probe",
			set:  Settings{},
		},
		{
			name: "an earlier automatic attempt is not retried",
			set:  Settings{AutoTune: boolPtr(true), AutoTuneStarted: true},
		},
		{
			name: "MyGo's tune_attempts also stops a retry",
			set: Settings{
				AutoTune:     boolPtr(true),
				TuneAttempts: map[int]time.Time{0: time.Now()},
			},
		},
		{
			name:     "a current measurement is not measured again",
			set:      Settings{AutoTune: boolPtr(true), Tune: &TuneRecord{VIP: 2, Result: measuredResult()}},
			measured: true,
		},
		{
			name: "manual_transfer stops the implicit auto probe",
			set:  Settings{Manual: true},
		},
		{
			name: "a background core leaves probing to the UI",
			set:  Settings{AutoTune: boolPtr(true)},
			cfg:  Config{Background: true},
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			s := tuneTestService(t, tc.set, tc.cfg)
			time.Sleep(150 * time.Millisecond)
			st := s.TuneStatus()
			if st.Running {
				t.Fatalf("an unexpected probe is running: %+v", st)
			}
			if st.Measured != tc.measured || (st.Record != nil) != tc.measured {
				t.Errorf("measured/record = %v/%v, want %v: %+v", st.Measured, st.Record != nil, tc.measured, st)
			}
		})
	}
}

// TestTuneCancelDiscardsPartialResult stops a running probe at once.
func TestTuneCancelDiscardsPartialResult(t *testing.T) {
	// Long enough per measurement that no stage can finish before the cancel.
	fastTune(t, 5*time.Second)
	s := tuneTestService(t, Settings{}, Config{})

	if err := s.StartTune(); err != nil {
		t.Fatalf("StartTune: %v", err)
	}
	before := s.TuneStatus()
	if !before.Running {
		t.Fatalf("probe did not start: %+v", before)
	}
	if err := s.StartTune(); err != nil {
		t.Fatalf("StartTune while running: %v", err)
	}
	if again := s.TuneStatus(); again.StartedAt != before.StartedAt {
		t.Errorf("StartTune while running restarted it: %q -> %q", before.StartedAt, again.StartedAt)
	}
	s.CancelTune()

	st := waitTuneIdle(t, s, 15*time.Second)
	if st.Error != errTuneCanceled.Error() {
		t.Errorf("error = %q, want %q", st.Error, errTuneCanceled.Error())
	}
	if st.Record != nil || st.Measured {
		t.Errorf("a canceled probe kept a result: %+v", st)
	}
	saved := LoadSettings(s.cfg.DataDir)
	if saved.Tune != nil {
		t.Errorf("a canceled probe wrote a record: %+v", saved.Tune)
	}
}

// TestStartTuneNeedsSignIn keeps the API honest before login.
func TestStartTuneNeedsSignIn(t *testing.T) {
	s, err := New(Config{DataDir: t.TempDir()})
	if err != nil {
		t.Fatalf("service.New: %v", err)
	}
	t.Cleanup(s.Close)
	if err := s.StartTune(); err != ErrNotLoggedIn {
		t.Errorf("StartTune = %v, want ErrNotLoggedIn", err)
	}
	if err := s.StartTune(); err != ErrNotLoggedIn {
		t.Errorf("second StartTune = %v, want ErrNotLoggedIn", err)
	}
	if st := s.TuneStatus(); st.Running || st.Measured {
		t.Errorf("status before sign-in = %+v", st)
	}
}

// TestTuneStatusBeforeMeasuring shows what the card draws on a fresh
// profile that is about to be measured.
func TestTuneStatusBeforeMeasuring(t *testing.T) {
	s := tuneTestService(t, Settings{
		AutoTune:        boolPtr(true),
		AutoTuneStarted: true,
	}, Config{})
	st := s.TuneStatus()
	if !st.Auto || st.Measured || st.Record != nil || st.Running || st.Error != "" {
		t.Fatalf("status = %+v", st)
	}
	want := tune.ForVIP(2)
	if st.Config.Threads != want.Threads || st.Config.Parallel != want.Parallel ||
		st.Config.Upload != want.Upload || st.Config.Block != want.Block || st.Config.Ahead != want.Ahead {
		t.Errorf("config = %+v, want %+v", st.Config, want)
	}
	if st.BestHost != "" || len(st.Config.Hosts) != 0 || st.Speed != 0 {
		t.Errorf("unmeasured status has a host or speed: %+v", st)
	}
}

// TestTuneStatusJSON pins the wire keys the Android card parses.
func TestTuneStatusJSON(t *testing.T) {
	res := measuredResult()
	set := Settings{AutoTune: boolPtr(true), Tune: &TuneRecord{VIP: 2, Result: res}}
	plan := transferPlanFor(set, 2)
	st := TuneStatus{
		Auto: true, Measured: true, VIP: 2, Config: tuneConfigDTO(plan.Config),
		BestHost: plan.Config.Hosts[0], Speed: res.Total(plan.Config),
		Record: &TuneRecord{VIP: 2, Result: res},
	}
	data, err := json.Marshal(st)
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	for _, key := range []string{
		`"running":false`, `"auto":true`, `"measured":true`, `"vip":2`,
		`"threads":1`, `"parallel":2`, `"upload":16`, `"block":1048576`, `"ahead":2`,
		`"hosts":["fast.example","slow.example"]`, `"best_host":"fast.example"`,
		`"record":`, `"at":"2026-02-21T10:30:00Z"`,
	} {
		if !strings.Contains(string(data), key) {
			t.Errorf("JSON lacks %s: %s", key, data)
		}
	}
}

func TestHumanSpeed(t *testing.T) {
	for _, tc := range []struct {
		bps  float64
		want string
	}{
		{0, "—"},
		{512, "512 B/s"},
		{1536, "1.5 KB/s"},
		{5 << 20, "5.0 MB/s"},
		{23 << 20, "23 MB/s"},
	} {
		if got := humanSpeed(tc.bps); got != tc.want {
			t.Errorf("humanSpeed(%v) = %q, want %q", tc.bps, got, tc.want)
		}
	}
}

// TestManualProbeKeepsTheAutoChoice pins the review finding T1: a profile
// whose auto_tune was absent (so the card showed the switch off and the
// manual counts in force) must stay manual after 开始测速; a current
// measurement alone must not silently turn automatic tuning on. The measured
// host order, block size and read-ahead still apply in every case.
func TestManualProbeKeepsTheAutoChoice(t *testing.T) {
	fastTune(t, 20*time.Millisecond)
	cases := []struct {
		name             string
		set              Settings
		wantAuto         bool
		wantManualCounts bool
		wantAutoTuneKey  bool
		wantAutoTune     bool
	}{
		{
			name:             "legacy manual profile stays manual after a manual probe",
			set:              Settings{Threads: 8, ParallelDownload: 5, Upload: 2},
			wantAuto:         false,
			wantManualCounts: true,
			wantAutoTuneKey:  true,
			wantAutoTune:     false,
		},
		{
			name:            "an explicit auto_tune true still follows the measurement",
			set:             Settings{AutoTune: boolPtr(true), AutoTuneStarted: true},
			wantAuto:        true,
			wantAutoTuneKey: true,
			wantAutoTune:    true,
		},
		{
			name:     "a MyGo profile with a current measurement stays automatic",
			set:      Settings{Tune: &TuneRecord{VIP: 2, Result: measuredResult()}},
			wantAuto: true,
			// auto_tune stays absent; the existing measurement makes it automatic.
			wantAutoTuneKey: false,
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			s := tuneTestService(t, tc.set, Config{})
			before := s.TuneStatus()
			if before.Running {
				t.Fatalf("an unexpected probe is running before the manual start: %+v", before)
			}
			if before.Auto != tc.wantAuto {
				t.Fatalf("auto before the probe = %v, want %v", before.Auto, tc.wantAuto)
			}

			if err := s.StartTune(); err != nil {
				t.Fatalf("StartTune: %v", err)
			}
			st := waitTuneIdle(t, s, 30*time.Second)
			if st.Error != "" {
				t.Fatalf("probe failed: %s", st.Error)
			}
			if st.Record == nil || st.Record.Result == nil {
				t.Fatalf("no measurement saved: %+v", st)
			}
			if st.Auto != tc.wantAuto {
				t.Fatalf("auto = %v after a manual probe, want %v", st.Auto, tc.wantAuto)
			}

			// Hosts, block and read-ahead always follow the measurement.
			recommended := tune.Recommend(2, st.Record.Result)
			if len(recommended.Hosts) == 0 {
				t.Fatalf("the fake netdisk measured no host order: %+v", recommended)
			}
			if st.Config.Block != recommended.Block || st.Config.Ahead != recommended.Ahead ||
				!reflect.DeepEqual(st.Config.Hosts, recommended.Hosts) {
				t.Errorf("measured host/block/ahead not applied: config %+v, recommendation %+v", st.Config, recommended)
			}

			if tc.wantManualCounts {
				if st.Config.Threads != 8 || st.Config.Parallel != 5 || st.Config.Upload != 2 {
					t.Errorf("manual counts replaced after a manual probe: %+v", st.Config)
				}
				info := s.xfer.Info()
				if info.Threads != 8 || info.ParallelDown != 5 || info.Upload != 2 {
					t.Errorf("transfer manager counts = %+v, want the manual 8/5/2", info)
				}
			} else if st.Config.Threads != recommended.Threads ||
				st.Config.Parallel != recommended.Parallel ||
				st.Config.Upload != recommended.Upload {
				t.Errorf("measured counts not applied: config %+v, recommendation %+v", st.Config, recommended)
			}

			// The service clears running before finishTune saves the result, so
			// wait for the save itself instead of racing it.
			deadline := time.Now().Add(15 * time.Second)
			for LoadSettings(s.cfg.DataDir).Tune == nil {
				if time.Now().After(deadline) {
					saved := LoadSettings(s.cfg.DataDir)
					t.Fatalf("settings.json has no tune record: %+v", saved.Tune)
				}
				time.Sleep(10 * time.Millisecond)
			}
			saved := LoadSettings(s.cfg.DataDir)
			if tc.wantAutoTuneKey {
				if saved.AutoTune == nil || *saved.AutoTune != tc.wantAutoTune {
					t.Errorf("settings.json auto_tune = %v, want %v", saved.AutoTune, tc.wantAutoTune)
				}
			} else if saved.AutoTune != nil {
				t.Errorf("settings.json auto_tune = %v, want the key left absent", *saved.AutoTune)
			}
			if saved.Tune == nil || saved.Tune.Result == nil {
				t.Fatalf("settings.json has no tune record: %+v", saved.Tune)
			}
			if saved.Tune.Result.Version != tune.Version {
				t.Errorf("saved probe version = %d, want %d", saved.Tune.Result.Version, tune.Version)
			}
		})
	}
}

// dirtyTuneResult is a measurement whose error texts carry signed download
// addresses, as low-level HTTP failures did before the probe redacted them.
func dirtyTuneResult() *tune.Result {
	signed := `Get "https://d.pcs.baidu.com/file?fid=1&sign=SECRET_SIGN&token=SECRET_TOKEN&access_token=SECRET_ACCESS": dial tcp 127.0.0.1:1: connect: connection refused`
	r := measuredResult()
	r.Hosts = append(r.Hosts, tune.Sample{Host: "slow.example", Speed: 1, Errors: 1, Err: signed})
	r.Threads = append(r.Threads, tune.Sample{Value: 3, Speed: 1, Errors: 1, Err: signed})
	r.Blocks = append(r.Blocks, tune.Sample{Value: 2 << 20, Speed: 1, Errors: 1, Err: signed})
	r.Files = append(r.Files, tune.Sample{Value: 3, Speed: 1, Errors: 1, Err: signed})
	r.Upload = append(r.Upload, tune.Sample{Value: 64, Speed: 1, Errors: 1, Err: signed})
	r.UploadErr = signed
	return r
}

// assertNoTuneAddress fails when a message still carries a netdisk address or
// one of the signed query parameters a download link has.
func assertNoTuneAddress(t *testing.T, msg string) {
	t.Helper()
	for _, bad := range []string{
		"http://", "https://", "pan.baidu.com", "baidupcs.com",
		"sign=", "token=", "access_token=", "bduss=", "stoken=", "SECRET",
	} {
		if strings.Contains(msg, bad) {
			t.Errorf("message still carries %q: %q", bad, msg)
		}
	}
}

// assertTuneRecordClean checks every error text a saved or published record
// carries, and that the test's signed fixture was actually present to redact.
func assertTuneRecordClean(t *testing.T, rec *TuneRecord) {
	t.Helper()
	if rec == nil || rec.Result == nil {
		t.Fatalf("missing tune record: %+v", rec)
	}
	checked := 0
	if rec.Result.UploadErr != "" {
		assertNoTuneAddress(t, rec.Result.UploadErr)
		checked++
	}
	for _, group := range [][]tune.Sample{
		rec.Result.Hosts, rec.Result.Threads, rec.Result.Blocks, rec.Result.Files, rec.Result.Upload,
	} {
		for _, s := range group {
			if s.Err == "" {
				continue
			}
			assertNoTuneAddress(t, s.Err)
			checked++
		}
	}
	if checked < 6 {
		t.Errorf("expected the dirty fixture's error texts, checked only %d: %+v", checked, rec.Result)
	}
	data, err := json.Marshal(rec)
	if err != nil {
		t.Fatalf("marshal record: %v", err)
	}
	assertNoTuneAddress(t, string(data))
}

// TestFinishTuneRedactsSignedURLs covers T2: errors from a probe, the notice
// a failure shows, and a saved record must carry no signed netdisk address.
func TestFinishTuneRedactsSignedURLs(t *testing.T) {
	signed := `Get "https://d.pcs.baidu.com/file?fid=1&sign=SECRET_SIGN&token=SECRET_TOKEN&access_token=SECRET_ACCESS": dial tcp 127.0.0.1:1: connect: connection refused`
	s := tuneTestService(t, Settings{AutoTune: boolPtr(true), AutoTuneStarted: true}, Config{})
	c, err := s.client()
	if err != nil {
		t.Fatalf("client: %v", err)
	}
	id, events := s.hub.Subscribe()
	defer s.hub.Unsubscribe(id)

	// 1. A failed probe: TuneStatus.Error and the error toast are redacted.
	s.tune.mu.Lock()
	s.tune.announce = true
	s.tune.mu.Unlock()
	s.finishTune(c, 2, nil, errors.New(signed))

	st := s.TuneStatus()
	if st.Error == "" {
		t.Fatal("a failed probe left no error text")
	}
	assertNoTuneAddress(t, st.Error)
	if !strings.Contains(st.Error, "网盘") {
		t.Errorf("TuneStatus.Error = %q, want the redaction placeholder", st.Error)
	}
	if st.Record != nil || st.Measured {
		t.Errorf("a failed probe kept a measurement: %+v", st)
	}
	notices := ""
	for _, e := range drainEvents(events) {
		if e.Type != "notice" {
			continue
		}
		data, _ := e.Data.(map[string]string)
		notices += data["text"] + "\n"
	}
	if notices == "" {
		t.Fatal("a failed manual probe published no notice")
	}
	if !strings.Contains(notices, "测速失败") {
		t.Errorf("notices = %q, want the probe failure toast", notices)
	}
	assertNoTuneAddress(t, notices)

	// 2. A successful probe with a dirty result: the saved record and the
	// published record are scrubbed, and the input record is left alone.
	dirty := dirtyTuneResult()
	s.finishTune(c, 2, dirty, nil)
	st = s.TuneStatus()
	if !st.Auto || !st.Measured || st.Record == nil {
		t.Fatalf("state after a successful probe = %+v", st)
	}
	assertTuneRecordClean(t, st.Record)
	saved := LoadSettings(s.cfg.DataDir)
	assertTuneRecordClean(t, saved.Tune)
	if dirty.UploadErr == "" || !strings.Contains(dirty.UploadErr, "https://") {
		t.Errorf("finishTune modified the caller's result: %q", dirty.UploadErr)
	}
}

// TestTuneStatusRedactsAnOldRecord covers a record already on disk from
// before the probe redacted its errors: GET /api/tune's status must not
// publish its signed address either.
func TestTuneStatusRedactsAnOldRecord(t *testing.T) {
	s := tuneTestService(t, Settings{
		AutoTune:        boolPtr(true),
		AutoTuneStarted: true,
		Tune:            &TuneRecord{VIP: 2, Result: dirtyTuneResult()},
	}, Config{})
	st := s.TuneStatus()
	if st.Record == nil {
		t.Fatalf("the old record disappeared: %+v", st)
	}
	assertTuneRecordClean(t, st.Record)
	data, err := json.Marshal(st)
	if err != nil {
		t.Fatalf("marshal status: %v", err)
	}
	assertNoTuneAddress(t, string(data))
}
