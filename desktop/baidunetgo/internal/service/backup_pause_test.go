package service

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/backup"
)

// pauseTestService builds the smallest Service the pause and resume calls
// touch: a temporary data directory (where backup-state.json goes), the hub
// they publish to, and no signed-in netdisk client, which is what makes a
// resume fail before it can clear the pause flag.
func pauseTestService(t *testing.T) *Service {
	t.Helper()
	return &Service{cfg: Config{DataDir: t.TempDir()}, hub: NewHub()}
}

// Pausing while nothing runs is the 暂停 button on a freshly launched app: the
// call fails with 备份没有在运行 and leaves the status saying nothing runs.
func TestPauseBackupNeedsARunningRun(t *testing.T) {
	s := pauseTestService(t)
	st, err := s.PauseBackup()
	if err == nil {
		t.Fatal("PauseBackup on an idle service returned no error")
	}
	if got, want := err.Error(), "备份没有在运行"; got != want {
		t.Errorf("error = %q, want %q", got, want)
	}
	if st.Running || st.Paused {
		t.Errorf("status running %v paused %v, want both false", st.Running, st.Paused)
	}
}

// Pausing cancels the run, reports it paused rather than stopped, and clears
// everything the stopped run left behind: the files it was sending, its
// conflict question, its scheduler. The pause is what 继续 then offers.
func TestPauseBackupStopsTheRunAndKeepsThePause(t *testing.T) {
	s := pauseTestService(t)
	b := &s.backup
	id, events := s.hub.Subscribe()
	defer s.hub.Unsubscribe(id)

	canceled := false
	b.running = true
	b.cancelFn = func() { canceled = true }
	b.inflight.note(backup.Progress{
		Folder: "/sdcard/DCIM",
		File:   "照片/a.heic",
		Remote: "/备份/a.heic",
		Done:   5,
		Total:  10,
	}, time.Now())
	b.conflicts = []backup.Conflict{{
		Folder: "/sdcard/DCIM",
		Local:  "/sdcard/DCIM/照片/a.heic",
		Remote: "/备份/a.heic",
	}}
	b.answer = make(chan []backup.Action, 1)
	b.scheduler = time.AfterFunc(time.Hour, func() {})
	b.nextRun = time.Now().Add(time.Hour)

	st, err := s.PauseBackup()
	if err != nil {
		t.Fatalf("PauseBackup: %v", err)
	}
	if !canceled {
		t.Error("the run's context was not canceled")
	}
	if !st.Paused || st.Running {
		t.Errorf("status running %v paused %v, want running false and paused true", st.Running, st.Paused)
	}
	if files := b.inflight.snapshot(time.Now()); len(files) != 0 {
		t.Errorf("in-flight files after pausing = %v, want none", files)
	}
	if b.conflicts != nil {
		t.Errorf("conflicts after pausing = %v, want nil", b.conflicts)
	}
	if b.answer != nil {
		t.Errorf("answer channel after pausing = %v, want nil", b.answer)
	}
	if b.cancelFn != nil {
		t.Error("cancelFn was not cleared")
	}
	if b.scheduler != nil || !b.nextRun.IsZero() {
		t.Errorf("scheduler %v nextRun %v, want the automatic run dropped", b.scheduler, b.nextRun)
	}
	// The page learns about the pause from the event, not the poll.
	select {
	case e := <-events:
		if e.Type != "backup" {
			t.Errorf("event type = %q, want backup", e.Type)
		}
	default:
		t.Error("pausing published no event")
	}
}

// finishRunLocked is what a run's goroutine does when it ends. A paused run
// ends with context.Canceled, which is not an error to report, and the
// winding down must not take the pause flag away: 继续 still has to be
// offered after the goroutine is gone.
func TestPausedSurvivesTheRunCleanup(t *testing.T) {
	s := pauseTestService(t)
	b := &s.backup

	b.running = true
	b.paused = true
	b.inflight.note(backup.Progress{
		Folder: "/sdcard/DCIM",
		File:   "照片/b.heic",
		Remote: "/备份/b.heic",
		Done:   5,
		Total:  10,
	}, time.Now())
	b.mu.Lock()
	paused := s.finishRunLocked(backup.Result{Uploaded: 2, Skipped: 1}, context.Canceled)
	b.mu.Unlock()

	if !paused {
		t.Error("finishRunLocked did not report the run paused")
	}
	if !b.paused {
		t.Error("the pause flag was cleared by the run's own cleanup")
	}
	if b.running {
		t.Error("running is still set after the run ended")
	}
	if b.lastErr != "" {
		t.Errorf("lastErr = %q, want empty for a paused (canceled) run", b.lastErr)
	}
	if b.uploaded != 2 || b.skipped != 1 {
		t.Errorf("uploaded %d skipped %d, want 2 and 1", b.uploaded, b.skipped)
	}
	if files := b.inflight.snapshot(time.Now()); len(files) != 0 {
		t.Errorf("in-flight files after the run ended = %v, want none", files)
	}

	// A run that failed on its own records why, and reports no pause.
	b.running = true
	b.paused = false
	b.mu.Lock()
	paused = s.finishRunLocked(backup.Result{Uploaded: 3}, errors.New("broken"))
	b.mu.Unlock()
	if paused {
		t.Error("a run that failed without a pause reported itself paused")
	}
	if b.paused {
		t.Error("paused set by a run that was not paused")
	}
	if b.lastErr != "broken" {
		t.Errorf("lastErr = %q, want %q", b.lastErr, "broken")
	}
}

// 继续 before signing in cannot start anything, and it says so: the failure
// comes before the pause flag would be cleared, so the run is still there to
// carry on once the account is back.
func TestResumeBackupAfterPauseKeepsThePauseWhenItCannotStart(t *testing.T) {
	s := pauseTestService(t)
	s.backup.paused = true

	st, err := s.ResumeBackup()
	if err == nil {
		t.Fatal("ResumeBackup without a netdisk client returned no error")
	}
	if !errors.Is(err, ErrNotLoggedIn) {
		t.Errorf("error = %v, want %v", err, ErrNotLoggedIn)
	}
	if !st.Paused {
		t.Error("status lost the pause after a resume that could not start")
	}
	if st.Running {
		t.Error("a resume that could not start reports a running backup")
	}
	if !s.backup.paused {
		t.Error("the pause flag was cleared by a resume that could not start")
	}
}

// The 备份 page reads the pause from the status JSON, so the field has to be
// there under the name the clients decode.
func TestPausedIsReportedInTheStatus(t *testing.T) {
	s := pauseTestService(t)
	s.backup.paused = true

	st := s.BackupStatus()
	if !st.Paused {
		t.Fatal("BackupStatus().Paused is false, want true")
	}
	data, err := json.Marshal(st)
	if err != nil {
		t.Fatalf("marshal status: %v", err)
	}
	if !strings.Contains(string(data), `"paused":true`) {
		t.Errorf("status JSON %s does not contain \"paused\":true", data)
	}
	var got map[string]any
	if err := json.Unmarshal(data, &got); err != nil {
		t.Fatalf("unmarshal status: %v", err)
	}
	if v, ok := got["paused"].(bool); !ok || !v {
		t.Errorf("paused = %v, want true", got["paused"])
	}
}
