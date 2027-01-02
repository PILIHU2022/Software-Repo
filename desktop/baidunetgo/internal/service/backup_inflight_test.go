package service

import (
	"encoding/json"
	"path"
	"strings"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/backup"
)

func progress(remote string, done, total int64) backup.Progress {
	return backup.Progress{
		Folder: "/sdcard/DCIM",
		File:   "照片/" + path.Base(remote),
		Remote: remote,
		Done:   done,
		Total:  total,
	}
}

// A run sends several files at once; the 传输 page lists them all, each with
// its own progress and speed, until its bytes are in.
func TestBackupInFlightListsEveryFile(t *testing.T) {
	var f backupInFlight
	t0 := time.Unix(1000, 0)

	f.note(progress("/备份/b.heic", 0, 100), t0)
	f.note(progress("/备份/a.heic", 0, 200), t0)
	f.note(progress("/备份/b.heic", 50, 100), t0.Add(time.Second))
	f.note(progress("/备份/a.heic", 100, 200), t0.Add(time.Second))

	files := f.snapshot(t0.Add(2 * time.Second))
	if len(files) != 2 {
		t.Fatalf("got %d files, want 2", len(files))
	}
	// Sorted by netdisk path, so the list does not jump around as the map
	// is walked.
	if files[0].Remote != "/备份/a.heic" || files[1].Remote != "/备份/b.heic" {
		t.Fatalf("not sorted by remote: %v", files)
	}
	if files[0].Done != 100 || files[0].Total != 200 {
		t.Fatalf("a: done %d total %d", files[0].Done, files[0].Total)
	}
	if files[1].File != "照片/b.heic" {
		t.Fatalf("file %q", files[1].File)
	}
	// 100 bytes in one second for a, 50 for b.
	if got, want := files[0].Speed, 100.0; got < want*0.99 || got > want*1.01 {
		t.Fatalf("a speed %v, want %v", got, want)
	}
	if got, want := files[1].Speed, 50.0; got < want*0.99 || got > want*1.01 {
		t.Fatalf("b speed %v, want %v", got, want)
	}

	// b finishes: the list drops it and keeps a.
	files = f.snapshot(t0.Add(3 * time.Second))
	if len(files) != 2 {
		t.Fatalf("before the end emit the file is still listed, got %d", len(files))
	}
	f.note(progress("/备份/b.heic", 100, 100), t0.Add(4*time.Second))
	files = f.snapshot(t0.Add(4 * time.Second))
	if len(files) != 1 || files[0].Remote != "/备份/a.heic" {
		t.Fatalf("finished file should be gone, got %v", files)
	}
}

// A failed upload is never reported as finished, so a report that stops
// coming drops out of the list instead of hanging there forever.
func TestBackupInFlightDropsStaleFiles(t *testing.T) {
	var f backupInFlight
	t0 := time.Unix(2000, 0)
	f.note(progress("/备份/c.heic", 10, 100), t0)

	if got := len(f.snapshot(t0.Add(30 * time.Second))); got != 1 {
		t.Fatalf("still fresh: got %d", got)
	}
	if got := len(f.snapshot(t0.Add(inflightActiveStaleAfter + time.Second))); got != 0 {
		t.Fatalf("stale file kept: got %d", got)
	}
}

// A report with no size (the walk's start, a scan) says nothing about a file.
func TestBackupInFlightIgnoresEmptyReports(t *testing.T) {
	var f backupInFlight
	t0 := time.Unix(3000, 0)
	f.note(backup.Progress{Files: 12}, t0)
	f.note(progress("", 0, 0), t0)
	if got := f.snapshot(t0); len(got) != 0 {
		t.Fatalf("got %v", got)
	}
}

// reset ends the list, so a finished run leaves nothing behind for the next
// status report.
func TestBackupInFlightReset(t *testing.T) {
	var f backupInFlight
	t0 := time.Unix(4000, 0)
	f.note(progress("/备份/d.heic", 10, 100), t0)
	if got := len(f.snapshot(t0)); got != 1 {
		t.Fatalf("got %d", got)
	}
	f.reset()
	if got := len(f.snapshot(t0)); got != 0 {
		t.Fatalf("after reset got %d", got)
	}
}

// The page reads Files from the status JSON, so it has to be there, once.
func TestBackupStatusCarriesFiles(t *testing.T) {
	st := BackupStatus{
		Running:  true,
		Progress: BackupProgress{File: "a.heic", Total: 10, Done: 5},
		Files: []BackupFile{{
			Folder: "/sdcard/DCIM",
			File:   "照片/a.heic",
			Remote: "/备份/a.heic",
			Done:   5,
			Total:  10,
			Speed:  1024,
		}},
	}
	data, err := json.Marshal(st)
	if err != nil {
		t.Fatal(err)
	}
	var got map[string]any
	if err := json.Unmarshal(data, &got); err != nil {
		t.Fatal(err)
	}
	files, ok := got["files"].([]any)
	if !ok || len(files) != 1 {
		t.Fatalf("files: %v", got["files"])
	}
	one, ok := files[0].(map[string]any)
	if !ok {
		t.Fatalf("file: %v", files[0])
	}
	for _, key := range []string{"folder", "file", "remote", "done", "total", "speed"} {
		if _, ok := one[key]; !ok {
			t.Fatalf("missing %q in %v", key, one)
		}
	}
}

// skipReport and failReport are one file's last report, as the engine sends
// them: a file over for this run, one skipped and one failed.
func skipReport(remote, note string, total int64) backup.Progress {
	return backup.Progress{
		Folder: "/sdcard/DCIM",
		File:   "照片/" + path.Base(remote),
		Remote: remote,
		Done:   total,
		Total:  total,
		Phase:  "skip",
		Note:   note,
	}
}

func failReport(remote, note, why string, total int64) backup.Progress {
	return backup.Progress{
		Folder: "/sdcard/DCIM",
		File:   "照片/" + path.Base(remote),
		Remote: remote,
		Total:  total,
		Phase:  "fail",
		Note:   note,
		Err:    why,
	}
}

// TestBackupInFlightListsSkippedAndFailedFiles checks that what a run skipped
// stays on the 传输 page for a while, with its state and note, and then goes,
// while a failed file stays first of all — during and after the run, until the
// next run starts or the user acts on it.
func TestBackupInFlightListsSkippedAndFailedFiles(t *testing.T) {
	var f backupInFlight
	t0 := time.Unix(5000, 0)
	f.note(skipReport("/备份/a.heic", "内容未变，跳过", 100), t0)
	f.note(failReport("/备份/b.heic", "上传失败", "netdisk refused", 200), t0.Add(time.Second))
	f.note(backup.Progress{Folder: "/sdcard/DCIM", File: "照片/c.heic", Remote: "/备份/c.heic",
		Total: 300, Phase: "hash", Note: "正在算本机 MD5"}, t0.Add(2*time.Second))

	files := f.snapshot(t0.Add(3 * time.Second))
	if len(files) != 3 {
		t.Fatalf("got %d files, want 3: %+v", len(files), files)
	}
	// The failed file comes first, since it waits for the user; then the one
	// still moving; then the ones that ended, the most recent first.
	if files[0].Remote != "/备份/b.heic" || files[0].State != "failed" ||
		files[0].Note != "上传失败：netdisk refused" {
		t.Errorf("files[0] = %+v, want the failed file with its reason", files[0])
	}
	if files[1].Remote != "/备份/c.heic" || files[1].State != "hashing" ||
		files[1].Note != "正在算本机 MD5" {
		t.Errorf("files[1] = %+v, want the hashing file", files[1])
	}
	if files[2].Remote != "/备份/a.heic" || files[2].State != "skipped" ||
		files[2].Note != "内容未变，跳过" {
		t.Errorf("files[2] = %+v, want the skipped file", files[2])
	}

	// The skipped one goes after 60 s, while the failed one stays and the one
	// still running has its own, wider window.
	files = f.snapshot(t0.Add(2*time.Second + inflightStaleAfter + time.Second))
	if len(files) != 2 || files[0].Remote != "/备份/b.heic" || files[0].State != "failed" ||
		files[1].Remote != "/备份/c.heic" {
		t.Fatalf("after the ended window got %+v, want the failed file and the hashing one", files)
	}
	// The failed one is not dropped with the active window either: it waits for
	// the user, however long that is.
	if files = f.snapshot(t0.Add(2*time.Second + inflightActiveStaleAfter + time.Second)); len(files) != 1 ||
		files[0].Remote != "/备份/b.heic" || files[0].State != "failed" {
		t.Errorf("after the active window got %+v, want only the failed file", files)
	}
	// Once the run is over the failed row still stays with its reason (never
	// dropped by the 60 s window, however long ago it failed), and a new run
	// clears it on reset.
	f.finish()
	if files = f.snapshot(t0.Add(10 * time.Minute)); len(files) != 1 ||
		files[0].Remote != "/备份/b.heic" || files[0].State != "failed" {
		t.Errorf("after the run got %+v, want only the failed file kept", files)
	}
	f.reset()
	if files = f.snapshot(t0.Add(10 * time.Minute)); len(files) != 0 {
		t.Errorf("after reset got %+v, want none", files)
	}
}

// An uploaded file leaves the list at once, as it did before: the page shows
// what a run is doing, not what it has done.
func TestBackupInFlightDropsUploadedFilesAtOnce(t *testing.T) {
	var f backupInFlight
	t0 := time.Unix(6000, 0)
	f.note(backup.Progress{Folder: "/sdcard/DCIM", File: "照片/a.heic", Remote: "/备份/a.heic",
		Done: 0, Total: 100, Phase: "upload", Note: "正在上传"}, t0)
	if got := len(f.snapshot(t0)); got != 1 {
		t.Fatalf("got %d files, want the uploading one", got)
	}
	f.note(backup.Progress{Folder: "/sdcard/DCIM", File: "照片/a.heic", Remote: "/备份/a.heic",
		Done: 100, Total: 100, Phase: "upload", Note: "正在上传"}, t0.Add(time.Second))
	if got := len(f.snapshot(t0.Add(2 * time.Second))); got != 0 {
		t.Errorf("got %d files after the upload finished, want none", got)
	}
}

// A report without a phase, as a client written before phases sends, still
// lists the file as uploading.
func TestBackupInFlightTreatsPlainReportAsUploading(t *testing.T) {
	var f backupInFlight
	t0 := time.Unix(7000, 0)
	f.note(progress("/备份/a.heic", 10, 100), t0)
	files := f.snapshot(t0)
	if len(files) != 1 || files[0].State != "uploading" || files[0].Note != "正在上传" {
		t.Fatalf("files = %+v, want one uploading", files)
	}
}

// TestNotePhaseTracksTheRun checks that the run's phase and its clock follow
// the run-level reports only: a file skipped while hashing must not reset the
// hash phase's clock, which is what makes 已 N 秒 say how long the run has
// been stuck.
func TestNotePhaseTracksTheRun(t *testing.T) {
	var b backupState
	t0 := time.Unix(8000, 0)
	b.notePhase(backup.Progress{Phase: "index", Note: "正在读取云端备份目录"}, t0)
	if b.phase != "index" || b.phaseNote != "正在读取云端备份目录" {
		t.Fatalf("phase = %q note = %q, want index", b.phase, b.phaseNote)
	}
	if got := b.phaseSeconds(t0.Add(23 * time.Second)); got != 23 {
		t.Errorf("phaseSeconds = %d, want 23", got)
	}

	b.notePhase(backup.Progress{Phase: "hash", Note: "正在算本机 MD5"}, t0.Add(30*time.Second))
	if got := b.phaseSeconds(t0.Add(42 * time.Second)); got != 12 {
		t.Errorf("phaseSeconds after the phase change = %d, want 12", got)
	}
	// A file-level report and a report without a phase leave the clock alone.
	b.notePhase(backup.Progress{Phase: "skip", Note: "内容未变，跳过"}, t0.Add(35*time.Second))
	b.notePhase(backup.Progress{Phase: "fail", Note: "上传失败"}, t0.Add(36*time.Second))
	b.notePhase(backup.Progress{Files: 3}, t0.Add(37*time.Second))
	if b.phase != "hash" {
		t.Errorf("phase = %q after file-level reports, want hash", b.phase)
	}
	if got := b.phaseSeconds(t0.Add(44 * time.Second)); got != 14 {
		t.Errorf("phaseSeconds = %d, want 14: the hash phase began at 30 s", got)
	}
	// A report of the same phase does not restart it either.
	b.notePhase(backup.Progress{Phase: "hash", Note: "正在算本机 MD5"}, t0.Add(40*time.Second))
	if got := b.phaseSeconds(t0.Add(45 * time.Second)); got != 15 {
		t.Errorf("phaseSeconds = %d, want 15", got)
	}
}

// The page reads the phase of the run from the status JSON, so the fields have
// to be there under the names the clients decode.
func TestBackupStatusCarriesPhase(t *testing.T) {
	s := pauseTestService(t)
	s.backup.phase, s.backup.phaseNote = "hash", "正在算本机 MD5"
	s.backup.phaseAt = time.Now().Add(-23 * time.Second)
	s.backup.progress = backup.Progress{Files: 10, Uploaded: 2, Phase: "hash", Note: "正在算本机 MD5"}

	st := s.BackupStatus()
	if st.Phase != "hash" || st.Note != "正在算本机 MD5" {
		t.Fatalf("status phase %q note %q, want hash", st.Phase, st.Note)
	}
	if st.PhaseSeconds != 23 {
		t.Errorf("PhaseSeconds = %d, want 23", st.PhaseSeconds)
	}
	if st.Progress.Phase != "hash" || st.Progress.Note != "正在算本机 MD5" {
		t.Errorf("progress = %+v, want the phase on it too", st.Progress)
	}

	data, err := json.Marshal(st)
	if err != nil {
		t.Fatalf("marshal status: %v", err)
	}
	for _, want := range []string{`"phase":"hash"`, `"note":"正在算本机 MD5"`, `"phaseSeconds":23`} {
		if !strings.Contains(string(data), want) {
			t.Errorf("status JSON %s does not contain %s", data, want)
		}
	}
	var got map[string]any
	if err := json.Unmarshal(data, &got); err != nil {
		t.Fatalf("unmarshal status: %v", err)
	}
	if v, ok := got["phaseSeconds"].(float64); !ok || v != 23 {
		t.Errorf("phaseSeconds = %v, want 23", got["phaseSeconds"])
	}

	// No phase, no clock.
	s.backup.phase, s.backup.phaseAt = "", time.Time{}
	if got := s.BackupStatus(); got.Phase != "" || got.PhaseSeconds != 0 {
		t.Errorf("status after the run = %+v, want no phase", got)
	}
}
