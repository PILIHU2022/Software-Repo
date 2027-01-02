package service

import (
	"context"
	"encoding/json"
	"math"
	"os"
	"path"
	"path/filepath"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/backup"
)

// TestBackupSettingsTransferCounts checks the backup's own concurrency settings:
// parallel for files compared/uploaded at once and threads for one file's
// connections, with defaults and 1..16 clamping, and that they are separate
// from the manual transfer counts.
func TestBackupSettingsTransferCounts(t *testing.T) {
	zero := Settings{}
	if got := zero.BackupParallelOrDefault(); got != DefaultParallel {
		t.Errorf("BackupParallelOrDefault on a fresh Settings = %d, want %d", got, DefaultParallel)
	}
	if got := zero.BackupThreadsOrDefault(); got != DefaultThreads {
		t.Errorf("BackupThreadsOrDefault on a fresh Settings = %d, want %d", got, DefaultThreads)
	}
	cases := []struct {
		parallel, threads int
		wantP, wantT      int
	}{
		{1, 1, 1, 1},
		{6, 2, 6, 2},
		{16, 16, 16, 16},
		{99, 99, backup.MaxParallel, backup.MaxThreads},
		{-1, -2, DefaultParallel, DefaultThreads},
	}
	for _, tc := range cases {
		set := Settings{Backup: BackupSettings{Parallel: tc.parallel, Threads: tc.threads}}
		if got := set.BackupParallelOrDefault(); got != tc.wantP {
			t.Errorf("parallel %d: BackupParallelOrDefault = %d, want %d", tc.parallel, got, tc.wantP)
		}
		if got := set.BackupThreadsOrDefault(); got != tc.wantT {
			t.Errorf("threads %d: BackupThreadsOrDefault = %d, want %d", tc.threads, got, tc.wantT)
		}
	}
	// The manual transfer counts (threads/parallel/upload) neither feed the
	// backup's numbers nor are changed by them.
	set := Settings{
		Threads: 8, Parallel: 7, Upload: 9, ParallelDownload: 5, ParallelUpload: 4,
		Backup: BackupSettings{Parallel: 3, Threads: 5},
	}
	if got := set.BackupParallelOrDefault(); got != 3 {
		t.Errorf("backup parallel followed a manual transfer setting: %d, want 3", got)
	}
	if got := set.BackupThreadsOrDefault(); got != 5 {
		t.Errorf("backup threads followed a manual transfer setting: %d, want 5", got)
	}
	if set.ThreadsOrDefault() != 8 || set.UploadOrDefault() != 9 || set.ParallelOrDefault() != 7 {
		t.Errorf("manual transfer counts = threads %d upload %d parallel %d, want 8/9/7",
			set.ThreadsOrDefault(), set.UploadOrDefault(), set.ParallelOrDefault())
	}
}

// TestBackupTransferCountsJSON checks that backup.parallel and backup.threads
// live in settings.json under those names, survive a save and load, and default
// when an older file has neither.
func TestBackupTransferCountsJSON(t *testing.T) {
	dir := t.TempDir()
	in := Settings{Backup: BackupSettings{Auto: true, Dest: "/备份", Parallel: 6, Threads: 2}}
	in.Backup.Folders = append(in.Backup.Folders, backup.Folder{Local: filepath.Join(dir, "照片")})
	if err := in.Save(dir); err != nil {
		t.Fatalf("Save: %v", err)
	}
	got := LoadSettings(dir)
	if got.Backup.Parallel != 6 || got.Backup.Threads != 2 {
		t.Errorf("backup transfer counts after reload = parallel %d threads %d, want 6/2",
			got.Backup.Parallel, got.Backup.Threads)
	}
	if got.BackupParallelOrDefault() != 6 || got.BackupThreadsOrDefault() != 2 {
		t.Errorf("backup transfer counts after reload with defaults = %d/%d, want 6/2",
			got.BackupParallelOrDefault(), got.BackupThreadsOrDefault())
	}
	data, err := os.ReadFile(filepath.Join(dir, "settings.json"))
	if err != nil {
		t.Fatalf("read settings: %v", err)
	}
	var raw map[string]any
	if err := json.Unmarshal(data, &raw); err != nil {
		t.Fatalf("unmarshal settings: %v", err)
	}
	backupRaw, ok := raw["backup"].(map[string]any)
	if !ok {
		t.Fatalf("settings.json backup = %v, want an object", raw["backup"])
	}
	if v, ok := backupRaw["parallel"].(float64); !ok || v != 6 {
		t.Errorf("settings.json backup.parallel = %v, want 6", backupRaw["parallel"])
	}
	if v, ok := backupRaw["threads"].(float64); !ok || v != 2 {
		t.Errorf("settings.json backup.threads = %v, want 2", backupRaw["threads"])
	}
	// An old file without the two counts reads them as the defaults, and a
	// save from it does not invent a value that would pin them.
	oldDir := t.TempDir()
	if err := os.WriteFile(filepath.Join(oldDir, "settings.json"), []byte(`{"backup":{"auto":true,"dest":"/备份"}}`), 0o600); err != nil {
		t.Fatalf("write old settings: %v", err)
	}
	old := LoadSettings(oldDir)
	if old.Backup.Parallel != 0 || old.Backup.Threads != 0 {
		t.Errorf("old settings read backup counts as %d/%d, want 0/0", old.Backup.Parallel, old.Backup.Threads)
	}
	if old.BackupParallelOrDefault() != DefaultParallel || old.BackupThreadsOrDefault() != DefaultThreads {
		t.Errorf("old settings defaults = %d/%d, want %d/%d",
			old.BackupParallelOrDefault(), old.BackupThreadsOrDefault(), DefaultParallel, DefaultThreads)
	}
}

// TestBackupClientUploadThreads checks the adapter hands backup.threads to the
// netdisk's upload (its per-file connection count), defaulting to 4 and capping
// at MaxThreads, with no file concurrency of its own to mix it up with.
func TestBackupClientUploadThreads(t *testing.T) {
	cases := []struct{ threads, want int }{
		{0, backup.DefaultThreads},
		{-3, backup.DefaultThreads},
		{1, 1},
		{7, 7},
		{16, backup.MaxThreads},
		{99, backup.MaxThreads},
	}
	for _, tc := range cases {
		if got := (backupClient{threads: tc.threads}).uploadThreads(); got != tc.want {
			t.Errorf("uploadThreads with threads %d = %d, want %d", tc.threads, got, tc.want)
		}
	}
}

// TestStartBackupUsesBackupParallelAndThreads checks that a run takes its file
// concurrency and its per-file connection count from the backup settings, not
// from the manual transfer counts, and that the adapter gets the thread count.
func TestStartBackupUsesBackupParallelAndThreads(t *testing.T) {
	dir := t.TempDir()
	folder := filepath.Join(dir, "照片")
	if err := os.MkdirAll(folder, 0o700); err != nil {
		t.Fatalf("mkdir: %v", err)
	}
	if err := os.WriteFile(filepath.Join(folder, "a.txt"), []byte("hello"), 0o600); err != nil {
		t.Fatalf("write: %v", err)
	}
	// Manual transfer counts are deliberately different: none of them may leak
	// into the backup's parallel or thread count.
	set := Settings{Threads: 8, Parallel: 7, Upload: 9, Backup: BackupSettings{Parallel: 4, Threads: 2}}
	set.Backup.Folders = append(set.Backup.Folders, backup.Folder{Local: folder, Remote: "照片"})
	if err := set.Save(dir); err != nil {
		t.Fatalf("save settings: %v", err)
	}
	s, err := New(Config{DataDir: dir})
	if err != nil {
		t.Fatalf("service.New: %v", err)
	}
	t.Cleanup(s.Close)
	if err := s.SignInFake(); err != nil {
		t.Fatalf("SignInFake: %v", err)
	}
	oldRun := runBackup
	var gotCfg backup.Config
	var gotClient backup.Client
	called := false
	runBackup = func(ctx context.Context, cl backup.Client, cfg backup.Config, st *backup.State, pass string, report func(backup.Progress)) (backup.Result, error) {
		called = true
		gotCfg, gotClient = cfg, cl
		return oldRun(ctx, cl, cfg, st, pass, report)
	}
	t.Cleanup(func() { runBackup = oldRun })
	if err := s.StartBackup(nil); err != nil {
		t.Fatalf("StartBackup: %v", err)
	}
	st := waitBackupIdle(t, s)
	if !called {
		t.Fatal("the run did not go through the engine")
	}
	if gotCfg.Parallel != 4 || gotCfg.Threads != 2 {
		t.Errorf("run config = parallel %d threads %d, want 4/2", gotCfg.Parallel, gotCfg.Threads)
	}
	bc, ok := gotClient.(backupClient)
	if !ok {
		t.Fatalf("run client = %T, want backupClient", gotClient)
	}
	if bc.threads != 2 || bc.uploadThreads() != 2 {
		t.Errorf("backupClient threads = %d (effective %d), want 2", bc.threads, bc.uploadThreads())
	}
	if st.Uploaded != 1 || st.Failed != 0 {
		t.Errorf("run status = uploaded %d failed %d, want the one file uploaded", st.Uploaded, st.Failed)
	}
}

// TestBackupStatusAggregatesUploadSpeed checks the top-level speed the clients
// read: the sum of the speeds of the files that are uploading right now, with
// hashing, skipped and finished rows left out, serialized as "speed".
func TestBackupStatusAggregatesUploadSpeed(t *testing.T) {
	s := pauseTestService(t)
	b := &s.backup
	b.running = true
	base := time.Now()
	note := func(remote string, done, total int64, phase, note string, at time.Time) {
		b.inflight.note(backup.Progress{
			Folder: "/sdcard/DCIM",
			File:   "照片/" + path.Base(remote),
			Remote: remote,
			Done:   done,
			Total:  total,
			Phase:  phase,
			Note:   note,
		}, at)
	}
	note("/备份/a.heic", 0, 100, "upload", "正在上传", base)
	note("/备份/b.heic", 0, 100, "upload", "正在上传", base)
	note("/备份/a.heic", 50, 100, "upload", "正在上传", base.Add(time.Second))
	note("/备份/b.heic", 25, 100, "upload", "正在上传", base.Add(time.Second))
	// A hashing row and a skipped row send nothing: even if their bookkeeping
	// carried a speed, it must not be counted.
	note("/备份/c.heic", 0, 100, "hash", "正在算本机 MD5", base.Add(2*time.Second))
	note("/备份/d.heic", 100, 100, "skip", "内容未变，跳过", base.Add(2*time.Second))
	for remote, rec := range b.inflight.files {
		if remote != "/备份/a.heic" && remote != "/备份/b.heic" {
			rec.bf.Speed = 5000
		}
	}
	st := s.BackupStatus()
	if want := 75.0; math.Abs(st.Speed-want) > 0.01 {
		t.Errorf("Speed = %v, want %v (50 + 25, only the uploading files)", st.Speed, want)
	}
	data, err := json.Marshal(st)
	if err != nil {
		t.Fatalf("marshal status: %v", err)
	}
	var raw map[string]any
	if err := json.Unmarshal(data, &raw); err != nil {
		t.Fatalf("unmarshal status: %v", err)
	}
	v, ok := raw["speed"].(float64)
	if !ok {
		t.Fatalf("status JSON has no top-level speed: %s", data)
	}
	if math.Abs(v-75.0) > 0.01 {
		t.Errorf("status JSON speed = %v, want 75", v)
	}

	// Once nothing is sending, the aggregate is 0.
	b.inflight.reset()
	if st := s.BackupStatus(); st.Speed != 0 {
		t.Errorf("Speed with nothing in flight = %v, want 0", st.Speed)
	}
}

// TestBackupStatusKeepsPausedProgress checks that a paused run's status keeps
// the finished-file count of the run itself while its goroutine winds down,
// rather than the stale totals of the last completed run: the paused ratio a
// page shows must not drop.
func TestBackupStatusKeepsPausedProgress(t *testing.T) {
	s := fileControlService(t) // running with planned 3 and progress uploaded 1
	b := &s.backup
	b.mu.Lock()
	b.running = false
	b.paused = true
	b.uploaded, b.skipped, b.failed = 0, 0, 0 // the previous run's totals
	b.mu.Unlock()
	st := s.BackupStatus()
	if st.Plan != 3 || st.Remaining != 2 {
		t.Errorf("paused status plan %d remaining %d, want 3 and 2", st.Plan, st.Remaining)
	}
	// finishRunLocked records the same counters when the goroutine is gone:
	// the ratio stays what it was.
	b.mu.Lock()
	b.uploaded, b.skipped, b.failed = 1, 0, 0
	b.mu.Unlock()
	if st := s.BackupStatus(); st.Plan != 3 || st.Remaining != 2 {
		t.Errorf("paused status after winddown plan %d remaining %d, want 3 and 2", st.Plan, st.Remaining)
	}
}
