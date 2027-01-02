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

// fileControlService is the smallest Service the per-file buttons of the backup
// list touch: a run marked as under way with a fresh per-file control, and the
// hub the status is published to.
func fileControlService(t *testing.T) *Service {
	t.Helper()
	s := pauseTestService(t)
	b := &s.backup
	b.running = true
	b.ctrl = backup.NewControl()
	b.progress = backup.Progress{
		Files:    3,
		Uploaded: 1,
		Skipped:  0,
		Failed:   0,
		Planned:  3,
		Phase:    "upload",
		Note:     "正在上传",
	}
	b.planned = 3
	return s
}

// note puts one file into the list the page draws, as a progress report does.
func noteFile(b *backupState, remote string, done, total int64) {
	b.inflight.note(backup.Progress{
		Folder: "/sdcard/DCIM",
		File:   "照片/" + remote[strings.LastIndex(remote, "/")+1:],
		Remote: remote,
		Done:   done,
		Total:  total,
		Phase:  "upload",
		Note:   "正在上传",
	}, time.Now())
}

// fileRow finds one file in the status the page draws.
func fileRow(t *testing.T, st BackupStatus, remote string) BackupFile {
	t.Helper()
	for _, f := range st.Files {
		if f.Remote == remote {
			return f
		}
	}
	t.Fatalf("status has no row for %q: %+v", remote, st.Files)
	return BackupFile{}
}

// Without a run there is nothing to pause: the buttons say 备份没有在运行.
func TestBackupFileControlNeedsARunningRun(t *testing.T) {
	s := pauseTestService(t)
	for _, call := range []struct {
		what string
		run  func(string) (BackupStatus, error)
	}{
		{"pause", s.PauseBackupFile},
		{"resume", s.ResumeBackupFile},
		{"cancel", s.CancelBackupFile},
	} {
		st, err := call.run("/备份/a.heic")
		if err == nil {
			t.Fatalf("%s without a run returned no error", call.what)
		}
		if got, want := err.Error(), "备份没有在运行"; got != want {
			t.Errorf("%s error = %q, want %q", call.what, got, want)
		}
		if st.Running {
			t.Errorf("%s reported a running backup", call.what)
		}
	}
	// A run without the per-file control is a run that cannot pause one file.
	s.backup.running = true
	s.backup.ctrl = nil
	if _, err := s.PauseBackupFile("/备份/a.heic"); err == nil {
		t.Error("PauseBackupFile without a control returned no error")
	}
}

// An empty path is no file, and a run that never heard of the path has none
// either: both are errors the page shows.
func TestBackupFileControlNeedsAFile(t *testing.T) {
	s := fileControlService(t)
	if _, err := s.PauseBackupFile("   "); err == nil || !strings.Contains(err.Error(), "请指定文件") {
		t.Errorf("empty remote: error = %v, want 请指定文件", err)
	}
	for _, call := range []struct {
		what string
		run  func(string) (BackupStatus, error)
	}{
		{"pause", s.PauseBackupFile},
		{"resume", s.ResumeBackupFile},
		{"cancel", s.CancelBackupFile},
	} {
		if _, err := call.run("/备份/没有.heic"); err == nil || !strings.Contains(err.Error(), "没有这个文件") {
			t.Errorf("%s of an unknown file: error = %v, want 没有这个文件", call.what, err)
		}
	}
}

// Pausing one file marks just that row paused, in the reply itself, and the row
// stays listed while the run goes on however long the pause lasts. The other
// files are untouched, and the file counts as remaining.
func TestPauseBackupFilePausesOneRow(t *testing.T) {
	s := fileControlService(t)
	b := &s.backup
	noteFile(b, "/备份/a.heic", 10, 100)
	noteFile(b, "/备份/b.heic", 20, 100)

	st, err := s.PauseBackupFile("/备份/a.heic")
	if err != nil {
		t.Fatalf("PauseBackupFile: %v", err)
	}
	if got := b.ctrl.State("/备份/a.heic"); got != "paused" {
		t.Errorf("control state = %q, want paused", got)
	}
	a := fileRow(t, st, "/备份/a.heic")
	if a.State != "paused" || a.Note != "已暂停" {
		t.Errorf("a.heic row = %+v, want paused / 已暂停", a)
	}
	if a.Done != 10 || a.Total != 100 {
		t.Errorf("a.heic done %d total %d, want the progress it had", a.Done, a.Total)
	}
	if f := fileRow(t, st, "/备份/b.heic"); f.State != "uploading" {
		t.Errorf("b.heic row = %+v, want it still uploading", f)
	}
	// The status carries the plan and what is left of it: one file uploaded, one
	// uploading and one paused, so two are still to come.
	if st.Plan != 3 || st.Remaining != 2 {
		t.Errorf("plan %d remaining %d, want 3 and 2", st.Plan, st.Remaining)
	}

	// A paused file is quiet, so nothing reports it again: the row must not go
	// stale while the run is going on, however long the pause lasts.
	later := b.inflight.snapshot(time.Now().Add(inflightActiveStaleAfter + time.Minute))
	if len(later) != 1 || later[0].Remote != "/备份/a.heic" || later[0].State != "paused" {
		t.Fatalf("after the active window the list = %+v, want the paused row kept", later)
	}

	// Pausing it again changes nothing and is no error.
	if _, err := s.PauseBackupFile("/备份/a.heic"); err != nil {
		t.Errorf("pausing a paused file: %v", err)
	}
}

// Resuming a paused file immediately puts the row back to uploading with the
// local progress counter reset; the upload itself resumes from the engine's
// checkpoint when the client supports resuming parts.
func TestResumeBackupFileRestartsTheRow(t *testing.T) {
	s := fileControlService(t)
	b := &s.backup
	noteFile(b, "/备份/a.heic", 40, 100)
	if _, err := s.PauseBackupFile("/备份/a.heic"); err != nil {
		t.Fatalf("PauseBackupFile: %v", err)
	}

	st, err := s.ResumeBackupFile("/备份/a.heic")
	if err != nil {
		t.Fatalf("ResumeBackupFile: %v", err)
	}
	if got := b.ctrl.State("/备份/a.heic"); got != "" {
		t.Errorf("control state after the resume = %q, want empty", got)
	}
	a := fileRow(t, st, "/备份/a.heic")
	if a.State != "uploading" || a.Note != "正在上传" {
		t.Errorf("a.heic row = %+v, want uploading again", a)
	}
	if a.Done != 0 || a.Speed != 0 {
		t.Errorf("a.heic done %d speed %v after the resume, want the upload to start over", a.Done, a.Speed)
	}
	if a.Total != 100 {
		t.Errorf("a.heic total = %d, want the file's size", a.Total)
	}
}

// Canceling a file drops it from the run: the row says 已取消上传 and stays for
// the usual finished-file window, the file is not a failure, and the plan counts
// it as done for this run.
func TestCancelBackupFileDropsTheRow(t *testing.T) {
	s := fileControlService(t)
	b := &s.backup
	noteFile(b, "/备份/a.heic", 10, 100)

	st, err := s.CancelBackupFile("/备份/a.heic")
	if err != nil {
		t.Fatalf("CancelBackupFile: %v", err)
	}
	if got := b.ctrl.State("/备份/a.heic"); got != "canceled" {
		t.Errorf("control state = %q, want canceled", got)
	}
	a := fileRow(t, st, "/备份/a.heic")
	if a.State != "canceled" || a.Note != "已取消上传" {
		t.Errorf("a.heic row = %+v, want canceled / 已取消上传", a)
	}
	// Canceled for this run, so it is not remaining, and it is not a failure.
	if st.Failed != 0 || st.LastError != "" {
		t.Errorf("status failed %d lastError %q, want no failure for a canceled file", st.Failed, st.LastError)
	}
	if st.Plan != 3 || st.Remaining != 1 {
		t.Errorf("plan %d remaining %d, want 3 and 1 (one uploaded, one canceled)", st.Plan, st.Remaining)
	}

	// Canceling again is no error, and pausing a canceled file is: it is out of
	// this run until the user continues it.
	if _, err := s.CancelBackupFile("/备份/a.heic"); err != nil {
		t.Errorf("canceling a canceled file: %v", err)
	}
	if _, err := s.PauseBackupFile("/备份/a.heic"); err == nil || !strings.Contains(err.Error(), "已取消上传") {
		t.Errorf("pausing a canceled file: error = %v, want 已取消上传", err)
	}

	// The row stays for the finished-file window and then goes.
	kept := b.inflight.snapshot(time.Now().Add(inflightStaleAfter - time.Second))
	if len(kept) != 1 || kept[0].State != "canceled" {
		t.Errorf("before the window the list = %+v, want the canceled row", kept)
	}
	if gone := b.inflight.snapshot(time.Now().Add(inflightStaleAfter + time.Second)); len(gone) != 0 {
		t.Errorf("after the window the list = %+v, want none", gone)
	}
}

// A file that is over for this run has no button left: pause, resume and cancel
// say so instead of pretending.
func TestBackupFileControlOnAFinishedFile(t *testing.T) {
	s := fileControlService(t)
	b := &s.backup
	skip := backup.Progress{Folder: "/sdcard/DCIM", File: "照片/c.heic", Remote: "/备份/c.heic",
		Done: 100, Total: 100, Phase: "skip", Note: "内容未变，跳过"}
	b.inflight.note(skip, time.Now())
	for _, call := range []struct {
		what string
		run  func(string) (BackupStatus, error)
	}{
		{"pause", s.PauseBackupFile},
		{"resume", s.ResumeBackupFile},
		{"cancel", s.CancelBackupFile},
	} {
		if _, err := call.run("/备份/c.heic"); err == nil || !strings.Contains(err.Error(), "已经传完") {
			t.Errorf("%s of a finished file: error = %v, want 已经传完", call.what, err)
		}
	}
}

// A failed file waits for the user: 暂停 refuses it, 继续上传 asks the run to
// upload it again (which this service has none of, so it says so and leaves the
// row as it was), and 取消上传 takes it out of the run's failures and counts it
// as a file dropped from this run.
func TestBackupFileControlOnAFailedFile(t *testing.T) {
	s := fileControlService(t)
	b := &s.backup
	b.progress.Failed = 1
	b.inflight.note(failReport("/备份/a.heic", "上传失败", "netdisk refused", 100), time.Now())

	a := fileRow(t, s.BackupStatus(), "/备份/a.heic")
	if a.State != "failed" || !strings.Contains(a.Note, "netdisk refused") {
		t.Fatalf("a.heic row = %+v, want the failure with its reason", a)
	}
	if _, err := s.PauseBackupFile("/备份/a.heic"); err == nil || !strings.Contains(err.Error(), "只能继续上传或取消上传") {
		t.Errorf("pausing a failed file: error = %v, want 只能继续上传或取消上传", err)
	}
	if _, err := s.ResumeBackupFile("/备份/a.heic"); err == nil || !strings.Contains(err.Error(), "备份已结束") {
		t.Errorf("continuing a failed file without a run behind it: error = %v, want 备份已结束", err)
	}
	if row := fileRow(t, s.BackupStatus(), "/备份/a.heic"); row.State != "failed" {
		t.Errorf("row after the refused 继续上传 = %+v, want it still failed", row)
	}

	st, err := s.CancelBackupFile("/备份/a.heic")
	if err != nil {
		t.Fatalf("CancelBackupFile: %v", err)
	}
	a = fileRow(t, st, "/备份/a.heic")
	if a.State != "canceled" || a.Note != "已取消上传" {
		t.Errorf("a.heic row = %+v, want canceled / 已取消上传", a)
	}
	if b.progress.Failed != 0 {
		t.Errorf("progress failed = %d, want none: a canceled failure is no failure", b.progress.Failed)
	}
	if b.canceled != 1 {
		t.Errorf("canceled = %d, want 1", b.canceled)
	}
	if st.Plan != 3 || st.Remaining != 1 {
		t.Errorf("plan %d remaining %d, want 3 and 1 (one uploaded, one canceled)", st.Plan, st.Remaining)
	}
}

// The buttons each state of a file offers: a skipped file is over, a failed or
// canceled one can be continued or canceled (not paused), and one still moving
// or paused can do all three.
func TestFileActionAllowedMatrix(t *testing.T) {
	for _, tt := range []struct {
		state                 string
		pause, resume, cancel bool
	}{
		{state: backupFileHashing, pause: true, resume: true, cancel: true},
		{state: backupFileUploading, pause: true, resume: true, cancel: true},
		{state: backupFilePaused, pause: true, resume: true, cancel: true},
		{state: backupFileFailed, pause: false, resume: true, cancel: true},
		{state: backupFileCanceled, pause: false, resume: true, cancel: true},
		{state: backupFileSkipped, pause: false, resume: false, cancel: false},
	} {
		got := [3]bool{
			fileActionAllowed(tt.state, filePause) == nil,
			fileActionAllowed(tt.state, fileResume) == nil,
			fileActionAllowed(tt.state, fileCancel) == nil,
		}
		want := [3]bool{tt.pause, tt.resume, tt.cancel}
		if got != want {
			t.Errorf("buttons of a %q file = %v, want %v", tt.state, got, want)
		}
	}
}

// 继续上传 on a failed row puts it straight back to uploading, with the
// progress and the end of the stopped try gone; canceling it from there marks
// it canceled for the finished-file window.
func TestApplyRetriesAFailedRow(t *testing.T) {
	var f backupInFlight
	t0 := time.Unix(9000, 0)
	f.note(failReport("/备份/a.heic", "上传失败", "netdisk refused", 100), t0)
	if files := f.snapshot(t0); len(files) != 1 || files[0].State != "failed" {
		t.Fatalf("files = %+v, want one failed", files)
	}
	if !f.apply("/备份/a.heic", fileResume, t0.Add(time.Second)) {
		t.Error("continuing a failed file reported no change")
	}
	files := f.snapshot(t0.Add(time.Second))
	if len(files) != 1 || files[0].State != backupFileUploading || files[0].Note != "正在上传" {
		t.Fatalf("files after 继续上传 = %+v, want one uploading", files)
	}
	if files[0].Done != 0 || files[0].Speed != 0 {
		t.Errorf("done %d speed %v after 继续上传, want the try started over", files[0].Done, files[0].Speed)
	}
	if ended := f.files["/备份/a.heic"].ended; !ended.IsZero() {
		t.Errorf("ended = %v after 继续上传, want it cleared", ended)
	}
	if f.apply("/备份/a.heic", fileResume, t0.Add(2*time.Second)) {
		t.Error("continuing an uploading file reported a change")
	}
	f.note(failReport("/备份/a.heic", "上传失败", "still refused", 100), t0.Add(3*time.Second))
	if !f.apply("/备份/a.heic", fileCancel, t0.Add(4*time.Second)) {
		t.Error("canceling a failed file reported no change")
	}
	files = f.snapshot(t0.Add(4 * time.Second))
	if len(files) != 1 || files[0].State != backupFileCanceled || files[0].Note != "已取消上传" {
		t.Errorf("files after 取消上传 = %+v, want one canceled", files)
	}
	if f.apply("/备份/a.heic", fileCancel, t0.Add(5*time.Second)) {
		t.Error("canceling a canceled file reported a change")
	}
	if got := f.snapshot(t0.Add(4*time.Second + inflightStaleAfter + time.Second)); len(got) != 0 {
		t.Errorf("after the finished-file window the list = %+v, want none", got)
	}
}

// The page reads plan and remaining from the status JSON, so they have to be
// there under the names the clients decode, and remaining never goes below zero.
func TestBackupStatusCarriesPlanAndRemaining(t *testing.T) {
	s := fileControlService(t)
	s.backup.progress.Uploaded, s.backup.progress.Skipped, s.backup.progress.Failed = 1, 1, 1
	st := s.BackupStatus()
	if st.Plan != 3 || st.Remaining != 0 {
		t.Errorf("plan %d remaining %d, want 3 and 0", st.Plan, st.Remaining)
	}
	// Before the walk says how many files it found there is no plan, and nothing
	// is remaining of it either.
	s.backup.planned = 0
	s.backup.progress.Planned = 0
	if st := s.BackupStatus(); st.Plan != 0 || st.Remaining != 0 {
		t.Errorf("before the walk plan %d remaining %d, want both 0", st.Plan, st.Remaining)
	}
	// A run that is over reports what it planned and what was left of it from its
	// own counters, and the count of a plan that its counters overshoot stays 0.
	s.backup.running = false
	s.backup.ctrl = nil
	s.backup.planned = 3
	s.backup.uploaded, s.backup.skipped, s.backup.failed = 2, 1, 0
	if st := s.BackupStatus(); st.Plan != 3 || st.Remaining != 0 {
		t.Errorf("after the run plan %d remaining %d, want 3 and 0", st.Plan, st.Remaining)
	}
	s.backup.uploaded = 5
	if st := s.BackupStatus(); st.Remaining != 0 {
		t.Errorf("remaining = %d with more finished files than planned, want 0", st.Remaining)
	}

	s.backup.planned = 6
	s.backup.uploaded, s.backup.skipped, s.backup.failed, s.backup.canceled = 2, 1, 1, 1
	st = s.BackupStatus()
	if st.Plan != 6 || st.Remaining != 1 {
		t.Errorf("plan %d remaining %d, want 6 and 1", st.Plan, st.Remaining)
	}
	data, err := json.Marshal(st)
	if err != nil {
		t.Fatalf("marshal status: %v", err)
	}
	for _, want := range []string{`"plan":6`, `"remaining":1`} {
		if !strings.Contains(string(data), want) {
			t.Errorf("status JSON %s does not contain %s", data, want)
		}
	}
	var got map[string]any
	if err := json.Unmarshal(data, &got); err != nil {
		t.Fatalf("unmarshal status: %v", err)
	}
	if v, ok := got["plan"].(float64); !ok || v != 6 {
		t.Errorf("plan = %v, want 6", got["plan"])
	}
	if v, ok := got["remaining"].(float64); !ok || v != 1 {
		t.Errorf("remaining = %v, want 1", got["remaining"])
	}
}

// The status of a run that is over keeps the rows that ended — a canceled file
// included, so its 已取消上传 is still visible — and drops the ones still moving.
func TestEndOfRunKeepsEndedRows(t *testing.T) {
	s := fileControlService(t)
	b := &s.backup
	noteFile(b, "/备份/a.heic", 10, 100)
	if _, err := s.CancelBackupFile("/备份/a.heic"); err != nil {
		t.Fatalf("CancelBackupFile: %v", err)
	}
	noteFile(b, "/备份/b.heic", 20, 100)

	b.mu.Lock()
	b.running = true
	paused := s.finishRunLocked(backup.Result{Uploaded: 1, Canceled: 1}, nil)
	b.mu.Unlock()
	if paused {
		t.Error("a run that finished reported itself paused")
	}
	if b.ctrl != nil {
		t.Error("the per-file control outlived the run")
	}
	if b.lastErr != "" {
		t.Errorf("lastErr = %q, want empty: a canceled file is no error", b.lastErr)
	}
	if b.canceled != 1 {
		t.Errorf("canceled = %d, want 1", b.canceled)
	}
	st := s.BackupStatus()
	if len(st.Files) != 1 || st.Files[0].Remote != "/备份/a.heic" || st.Files[0].State != "canceled" {
		t.Errorf("rows after the run = %+v, want only the canceled one", st.Files)
	}
}

// A run stopped by the user — 停止, 暂停, or the run ending with files canceled —
// is a finished run, not a failed one: nothing sets LastError. A run that broke
// on its own still says why.
func TestPausedAndCanceledFilesAreNoRunError(t *testing.T) {
	s := fileControlService(t)
	b := &s.backup
	b.mu.Lock()
	paused := s.finishRunLocked(backup.Result{Uploaded: 1, Canceled: 1}, context.Canceled)
	b.mu.Unlock()
	// The user never paused the run itself, so this was a stop.
	if paused {
		t.Error("a stopped run reported itself paused")
	}
	if b.lastErr != "" {
		t.Errorf("lastErr = %q after a stopped run, want empty", b.lastErr)
	}
	if b.failed != 0 {
		t.Errorf("failed = %d, want none", b.failed)
	}
	b.mu.Lock()
	s.finishRunLocked(backup.Result{}, errors.New("broken"))
	b.mu.Unlock()
	if b.lastErr != "broken" {
		t.Errorf("lastErr = %q, want %q", b.lastErr, "broken")
	}
}

// The phases the buttons produce map to the states and notes the page draws.
func TestBackupFileStateOfPausedAndCanceled(t *testing.T) {
	for _, tt := range []struct {
		phase string
		state string
		note  string
		ended bool
	}{
		{phase: "pause", state: "paused", note: "已暂停", ended: false},
		{phase: "cancel", state: "canceled", note: "已取消上传", ended: true},
	} {
		state, note, ended := backupFileState(backup.Progress{Phase: tt.phase})
		if state != tt.state || note != tt.note || ended != tt.ended {
			t.Errorf("phase %q -> %q / %q / ended %v, want %q / %q / %v",
				tt.phase, state, note, ended, tt.state, tt.note, tt.ended)
		}
		// A report without a note still says what happened.
		if note == "" {
			t.Errorf("phase %q reported an empty note", tt.phase)
		}
	}
}
