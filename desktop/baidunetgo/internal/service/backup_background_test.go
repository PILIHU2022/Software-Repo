package service

import (
	"context"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/backup"
)

// waitBackupIdle waits for the run under way to wind down and returns the
// status it left behind. Waiting for the run's done channel (not just
// running=false) also waits for the goroutine's final scheduling step, so a
// test can stop the automatic timer afterwards without racing it.
func waitBackupIdle(t *testing.T, s *Service) BackupStatus {
	t.Helper()
	b := &s.backup
	b.mu.Lock()
	done := b.done
	b.mu.Unlock()
	if done != nil {
		select {
		case <-done:
		case <-time.After(60 * time.Second):
			t.Fatal("the backup run never ended")
		}
	}
	return s.BackupStatus()
}

// TestResolveBackupConflictsMapsSkipUnremembered checks the HTTP-facing
// decision value the Kotlin UI sends when it cannot ask (UI hidden or timeout):
// 2 must become the engine's unremembered skip, while 0/1 keep their meanings.
func TestResolveBackupConflictsMapsSkipUnremembered(t *testing.T) {
	s := &Service{}
	ch := make(chan []backup.Action, 1)
	s.backup.runID = 7
	s.backup.answer = ch

	if err := s.ResolveBackupConflicts(7, []int{2}); err != nil {
		t.Fatalf("ResolveBackupConflicts: %v", err)
	}
	got := <-ch
	if len(got) != 1 || got[0] != backup.SkipUnremembered {
		t.Fatalf("actions = %v, want [SkipUnremembered]", got)
	}
	if s.backup.answer != nil {
		t.Error("the answer channel should be consumed")
	}
}

// drainEvents reads the events already buffered for a subscriber.
func drainEvents(events <-chan Event) []Event {
	var out []Event
	for {
		select {
		case e, ok := <-events:
			if !ok {
				return out
			}
			out = append(out, e)
		default:
			return out
		}
	}
}

// waitConflictQuestion waits for the run to put its conflicts to the UI and
// returns the run id the answer goes with.
func waitConflictQuestion(t *testing.T, events <-chan Event) uint64 {
	t.Helper()
	deadline := time.After(15 * time.Second)
	for {
		select {
		case e := <-events:
			if e.Type != "backup-conflicts" {
				continue
			}
			data, ok := e.Data.(map[string]any)
			if !ok {
				t.Fatalf("conflict event data = %T, want map", e.Data)
			}
			runID, ok := data["runId"].(uint64)
			if !ok {
				t.Fatalf("conflict event runId = %T, want uint64", data["runId"])
			}
			return runID
		case <-deadline:
			t.Fatal("the manual run did not ask about the conflict")
			return 0
		}
	}
}

// A background run asks the same automatic gate as the core's own timer: on
// mobile data it starts nothing and says why.
func TestBackgroundBackupSkippedOnMobileData(t *testing.T) {
	s := networkTestService(t)
	stopScheduledRun(t, s)
	s.SetNetworkState(true, false)

	st, err := s.StartBackupBackground(nil)
	if err != nil {
		t.Fatalf("StartBackupBackground on mobile data: %v", err)
	}
	if st.Running {
		t.Fatal("a background run started on mobile data")
	}
	if st.AutoBlocked != AutoBlockedMobile {
		t.Errorf("AutoBlocked = %q, want %q", st.AutoBlocked, AutoBlockedMobile)
	}
}

// Power saving mode blocks a background run too, whatever the network.
func TestBackgroundBackupSkippedInPowerSave(t *testing.T) {
	s := networkTestService(t)
	stopScheduledRun(t, s)
	s.SetNetworkState(false, true)

	st, err := s.StartBackupBackground(nil)
	if err != nil {
		t.Fatalf("StartBackupBackground in power save: %v", err)
	}
	if st.Running {
		t.Fatal("a background run started in power saving mode")
	}
	if st.AutoBlocked != AutoBlockedPowerSave {
		t.Errorf("AutoBlocked = %q, want %q", st.AutoBlocked, AutoBlockedPowerSave)
	}
}

// With the gate open, a background run with no folders of its own uses the
// configured ones and completes.
func TestBackgroundBackupRunsConfiguredFolders(t *testing.T) {
	s := networkTestService(t)
	stopScheduledRun(t, s)
	s.SetNetworkState(false, false)

	if _, err := s.StartBackupBackground(nil); err != nil {
		t.Fatalf("StartBackupBackground: %v", err)
	}
	st := waitBackupIdle(t, s)
	stopScheduledRun(t, s)
	if st.Uploaded != 1 {
		t.Errorf("Uploaded = %d, want 1; status %+v", st.Uploaded, st)
	}
	if st.Bytes != int64(len("hello")) {
		t.Errorf("Bytes = %d, want %d", st.Bytes, len("hello"))
	}
}

// A background attempt does not restart a run the user paused.
func TestBackgroundBackupRespectsPause(t *testing.T) {
	s := networkTestService(t)
	stopScheduledRun(t, s)
	s.SetNetworkState(false, false)
	b := &s.backup
	b.mu.Lock()
	b.paused = true
	b.mu.Unlock()

	st, err := s.StartBackupBackground(nil)
	if err != nil {
		t.Fatalf("StartBackupBackground while paused: %v", err)
	}
	if st.Running {
		t.Fatal("a background run started while the user had paused backups")
	}
	if !st.Paused {
		t.Error("status lost the pause")
	}
}

// A background run skips conflicts silently and remembers nothing: the next
// manual run still asks about the same conflict.
func TestBackgroundBackupSkipsConflictsWithoutAskingOrRemembering(t *testing.T) {
	s := networkTestService(t)
	stopScheduledRun(t, s)
	s.SetNetworkState(false, false)

	// The first run records the file in the engine's state.
	if err := s.StartBackup(nil); err != nil {
		t.Fatalf("first manual StartBackup: %v", err)
	}
	st := waitBackupIdle(t, s)
	stopScheduledRun(t, s)
	if st.Uploaded != 1 {
		t.Fatalf("first run Uploaded = %d, want 1; status %+v", st.Uploaded, st)
	}

	// Another device replaces the netdisk copy, so the next run sees a
	// conflict it did not upload.
	c, err := s.client()
	if err != nil {
		t.Fatalf("client: %v", err)
	}
	other := filepath.Join(t.TempDir(), "other.txt")
	if err := os.WriteFile(other, []byte("changed remotely"), 0o600); err != nil {
		t.Fatalf("write remote copy: %v", err)
	}
	if err := c.Upload(context.Background(), other, "/备份/照片/a.txt", 1, nil, nil, nil); err != nil {
		t.Fatalf("replace remote copy: %v", err)
	}

	id, events := s.hub.Subscribe()
	defer s.hub.Unsubscribe(id)
	if _, err := s.StartBackupBackground(nil); err != nil {
		t.Fatalf("StartBackupBackground: %v", err)
	}
	st = waitBackupIdle(t, s)
	stopScheduledRun(t, s)
	if st.Conflicts != 1 || st.Skipped != 1 || st.Uploaded != 0 {
		t.Errorf("background run status: conflicts %d skipped %d uploaded %d, want 1/1/0",
			st.Conflicts, st.Skipped, st.Uploaded)
	}
	for _, e := range drainEvents(events) {
		if e.Type == "backup-conflicts" {
			t.Fatal("a background run asked the UI about a conflict")
		}
	}
	s.backup.mu.Lock()
	decisions := len(s.backup.st.Decisions)
	s.backup.mu.Unlock()
	if decisions != 0 {
		t.Errorf("background run remembered %d conflict decisions, want none", decisions)
	}

	// The same conflict is still a question for a manual run.
	id2, events2 := s.hub.Subscribe()
	defer s.hub.Unsubscribe(id2)
	if err := s.StartBackup(nil); err != nil {
		t.Fatalf("second manual StartBackup: %v", err)
	}
	runID := waitConflictQuestion(t, events2)
	if err := s.ResolveBackupConflicts(runID, []int{1}); err != nil { // 1 = skip
		t.Fatalf("ResolveBackupConflicts: %v", err)
	}
	st = waitBackupIdle(t, s)
	stopScheduledRun(t, s)
	if st.Conflicts != 1 || st.Skipped != 1 || st.Uploaded != 0 {
		t.Errorf("manual run status: conflicts %d skipped %d uploaded %d, want 1/1/0",
			st.Conflicts, st.Skipped, st.Uploaded)
	}
	s.backup.mu.Lock()
	decisions = len(s.backup.st.Decisions)
	s.backup.mu.Unlock()
	if decisions != 1 {
		t.Errorf("manual run remembered %d conflict decisions, want 1", decisions)
	}
}

// A core started for a background worker arms no Go automatic timer, at
// launch or after a run, while manual backups still run.
func TestBackgroundConfigLeavesTheTimerToThePlatform(t *testing.T) {
	dir := t.TempDir()
	folder := filepath.Join(dir, "照片")
	if err := os.MkdirAll(folder, 0o700); err != nil {
		t.Fatalf("mkdir: %v", err)
	}
	if err := os.WriteFile(filepath.Join(folder, "a.txt"), []byte("hello"), 0o600); err != nil {
		t.Fatalf("write: %v", err)
	}
	set := Settings{Backup: BackupSettings{Auto: true, Interval: 15}}
	set.Backup.Folders = append(set.Backup.Folders, backup.Folder{Local: folder, Remote: "照片"})
	if err := set.Save(dir); err != nil {
		t.Fatalf("save settings: %v", err)
	}
	s, err := New(Config{DataDir: dir, Background: true})
	if err != nil {
		t.Fatalf("service.New: %v", err)
	}
	t.Cleanup(s.Close)
	if err := s.SignInFake(); err != nil {
		t.Fatalf("SignInFake: %v", err)
	}

	b := &s.backup
	b.mu.Lock()
	scheduled := b.scheduler != nil
	b.mu.Unlock()
	if scheduled {
		t.Fatal("a background core armed the Go automatic timer")
	}

	if err := s.StartBackup(nil); err != nil {
		t.Fatalf("manual StartBackup on a background core: %v", err)
	}
	st := waitBackupIdle(t, s)
	if st.Uploaded != 1 {
		t.Errorf("Uploaded = %d, want 1; status %+v", st.Uploaded, st)
	}

	b.mu.Lock()
	scheduled = b.scheduler != nil
	next := b.nextRun
	b.mu.Unlock()
	if scheduled || !next.IsZero() {
		t.Errorf("after a run the background core armed a timer (scheduled %v, next %v)", scheduled, next)
	}
}
