package backup

import (
	"context"
	"errors"
	"path"
	"path/filepath"
	"sync"
	"testing"
	"time"
)

// controlFixture is one run the tests drive from outside: the files a.txt,
// b.txt and c.txt in a temporary folder, the fake netdisk, the run's per-file
// control, its reports and its end. The run is started by the test, so that a
// file can be paused or canceled before it begins.
type controlFixture struct {
	t    *testing.T
	dir  string
	base string // the netdisk folder the run uploads into
	cl   *fakeClient
	ctrl *Control
	st   *State
	log  *reportLog

	cancel context.CancelFunc
	done   chan struct{}
	res    Result
	err    error
}

// newControlFixture makes the folder and the state, but starts no run.
func newControlFixture(t *testing.T) *controlFixture {
	t.Helper()
	dir := t.TempDir()
	for _, name := range []string{"a.txt", "b.txt", "c.txt"} {
		write(t, dir, name, "content of "+name)
	}
	return &controlFixture{
		t:    t,
		dir:  dir,
		base: path.Join("/备份", filepath.Base(dir)),
		cl:   newFake(),
		ctrl: NewControl(),
		st:   NewState(),
		log:  &reportLog{},
		done: make(chan struct{}),
	}
}

// remote is the full netdisk path of one of the folder's files.
func (f *controlFixture) remote(name string) string { return path.Join(f.base, name) }

// gate holds the named file's uploads until the returned function is called.
func (f *controlFixture) gate(name string) func() {
	ch := make(chan struct{})
	f.cl.mu.Lock()
	f.cl.gates[f.remote(name)] = ch
	f.cl.mu.Unlock()
	var once sync.Once
	return func() { once.Do(func() { close(ch) }) }
}

// start runs the backup on a goroutine, with the control wired in.
func (f *controlFixture) start(parallel int) {
	f.t.Helper()
	ctx, cancel := context.WithCancel(context.Background())
	f.cancel = cancel
	cfg := Config{
		Dest:     "/备份",
		Folders:  []Folder{{Local: f.dir}},
		Parallel: parallel,
		Control:  f.ctrl,
	}
	go func() {
		defer close(f.done)
		f.res, f.err = Run(ctx, f.cl, cfg, f.st, "", f.log.add)
	}()
}

// stop cancels the run and waits for it, for a test that ends with files held or
// fails before the run is over.
func (f *controlFixture) stop() {
	f.t.Helper()
	if f.cancel != nil {
		f.cancel()
	}
	select {
	case <-f.done:
	case <-time.After(5 * time.Second):
		f.t.Fatal("the run did not end after its context was canceled")
	}
}

// ended says whether the run has returned.
func (f *controlFixture) ended() bool {
	select {
	case <-f.done:
		return true
	default:
		return false
	}
}

// waitEnd waits for the run to return and answers with its result.
func (f *controlFixture) waitEnd() Result {
	f.t.Helper()
	select {
	case <-f.done:
	case <-time.After(5 * time.Second):
		f.t.Fatal("the run did not end")
	}
	if f.err != nil {
		f.t.Fatalf("Run: %v", f.err)
	}
	return f.res
}

// uploadCount is how many uploads the run started for the named file.
func (f *controlFixture) uploadCount(name string) int {
	remote, n := f.remote(name), 0
	for _, r := range f.cl.uploadedRemotes() {
		if r == remote {
			n++
		}
	}
	return n
}

// waitUploads waits until the run has started want uploads of the named file,
// which is how a test knows an upload is in flight.
func (f *controlFixture) waitUploads(name string, want int) {
	f.t.Helper()
	waitFor(f.t, name+" to start uploading", func() bool { return f.uploadCount(name) >= want })
}

// waitUploaded waits for the named file's upload to finish.
func (f *controlFixture) waitUploaded(name string) {
	f.t.Helper()
	waitFor(f.t, name+" to finish uploading", func() bool {
		for _, e := range f.log.files(name) {
			if e.Phase == phaseUpload && e.Total > 0 && e.Done >= e.Total {
				return true
			}
		}
		return false
	})
}

// waitPhase waits for a report of the named file in one of the file-level
// phases the user's buttons produce, and answers with it.
func (f *controlFixture) waitPhase(name, phase string) Progress {
	f.t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		for _, e := range f.log.files(name) {
			if e.Phase == phase {
				return e
			}
		}
		time.Sleep(time.Millisecond)
	}
	f.t.Fatalf("%s never reported the %q phase; reports: %+v", name, phase, f.log.all())
	return Progress{}
}

// lastReport is the file's last report, or a zero Progress when it has none.
func (f *controlFixture) lastReport(name string) Progress {
	all := f.log.files(name)
	if len(all) == 0 {
		return Progress{}
	}
	return all[len(all)-1]
}

// entry says whether the engine recorded the named file in its state.
func (f *controlFixture) entry(name string) bool {
	_, ok := f.st.Entries[filepath.Join(f.dir, name)]
	return ok
}

// TestPauseOneFileInFlightKeepsTheRestUploading pauses a file whose upload is
// running: that upload stops without the run failing, the other files finish,
// the file stays in the run as paused (planned, no state entry yet), and the
// resume uploads it again in the same run.
func TestPauseOneFileInFlightKeepsTheRestUploading(t *testing.T) {
	f := newControlFixture(t)
	defer f.stop()
	open := f.gate("a.txt")
	f.start(2)
	f.waitUploads("a.txt", 1)

	remote := f.remote("a.txt")
	if err := f.ctrl.Pause(remote); err != nil {
		t.Fatalf("Pause: %v", err)
	}
	if got := f.ctrl.State(remote); got != filePaused {
		t.Errorf("State = %q, want %q", got, filePaused)
	}
	// The other two files go on and finish while a.txt is held.
	f.waitUploaded("b.txt")
	f.waitUploaded("c.txt")
	paused := f.waitPhase("a.txt", phasePause)
	if paused.Note != notePaused {
		t.Errorf("paused note = %q, want %q", paused.Note, notePaused)
	}
	if paused.Planned != 3 {
		t.Errorf("planned in the paused report = %d, want 3", paused.Planned)
	}
	if paused.Paused != 1 {
		t.Errorf("paused count in the report = %d, want 1", paused.Paused)
	}
	// A paused file is no failure of the run.
	if r := f.lastReport("a.txt"); r.Phase == phaseFail {
		t.Errorf("a.txt failed: %+v", r)
	}
	// The run waits for the paused file instead of ending with it left over.
	if f.ended() {
		t.Fatal("the run ended while a file was paused")
	}

	// Resume it in the same run: the worker picks it up again.
	open()
	if err := f.ctrl.Resume(remote); err != nil {
		t.Fatalf("Resume: %v", err)
	}
	res := f.waitEnd()
	if res.Uploaded != 3 || res.Canceled != 0 || res.Failed != 0 || res.Paused != 0 {
		t.Errorf("result = %+v, want 3 uploaded and nothing failed, canceled or paused", res)
	}
	if len(res.Errors) != 0 {
		t.Errorf("errors = %v, want none", res.Errors)
	}
	if got := f.uploadCount("a.txt"); got != 2 {
		t.Errorf("a.txt was uploaded %d times, want the stopped one and the resumed one", got)
	}
	if !f.entry("a.txt") {
		t.Error("the resumed file was not recorded in the state")
	}
	if data, ok := f.cl.file(f.remote("a.txt")); !ok || data != "content of a.txt" {
		t.Errorf("netdisk copy = %q (%v), want the whole file", data, ok)
	}
}

// TestPauseBeforeTheRunStartsHoldsTheFile pauses a file before its upload
// begins: it is never handed to a worker, the run reports it as paused and keeps
// it, and 继续 uploads it in the same run.
func TestPauseBeforeTheRunStartsHoldsTheFile(t *testing.T) {
	f := newControlFixture(t)
	defer f.stop()
	remote := f.remote("b.txt")
	if err := f.ctrl.Pause(remote); err != nil {
		t.Fatalf("Pause: %v", err)
	}
	f.start(2)
	f.waitUploaded("a.txt")
	f.waitUploaded("c.txt")
	paused := f.waitPhase("b.txt", phasePause)
	if want := int64(len("content of b.txt")); paused.Done != 0 || paused.Total != want {
		t.Errorf("paused report done %d total %d, want 0 of %d", paused.Done, paused.Total, want)
	}
	if got := f.uploadCount("b.txt"); got != 0 {
		t.Errorf("a paused file was uploaded %d times, want none", got)
	}
	if f.ended() {
		t.Fatal("the run ended while a file was paused")
	}

	if err := f.ctrl.Resume(remote); err != nil {
		t.Fatalf("Resume: %v", err)
	}
	res := f.waitEnd()
	if res.Uploaded != 3 || res.Failed != 0 {
		t.Errorf("result = %+v, want all 3 uploaded", res)
	}
	if got := f.uploadCount("b.txt"); got != 1 {
		t.Errorf("b.txt was uploaded %d times, want once after the resume", got)
	}
}

// TestCancelOneFileDropsItFromTheRun cancels a file whose upload is in flight:
// the upload stops, the file is not a failure, its entry is not written, so the
// next run tries it again, and the run finishes with the other files.
func TestCancelOneFileDropsItFromTheRun(t *testing.T) {
	f := newControlFixture(t)
	defer f.stop()
	open := f.gate("a.txt")
	f.start(2)
	f.waitUploads("a.txt", 1)
	remote := f.remote("a.txt")
	if err := f.ctrl.Cancel(remote); err != nil {
		t.Fatalf("Cancel: %v", err)
	}
	open()
	res := f.waitEnd()
	if res.Uploaded != 2 || res.Canceled != 1 || res.Failed != 0 {
		t.Errorf("result = %+v, want 2 uploaded and 1 canceled, nothing failed", res)
	}
	if len(res.Errors) != 0 {
		t.Errorf("errors = %v, want none: a canceled file is not a failure", res.Errors)
	}
	canceled := f.waitPhase("a.txt", phaseCancel)
	if canceled.Note != noteCanceled {
		t.Errorf("canceled note = %q, want %q", canceled.Note, noteCanceled)
	}
	if f.entry("a.txt") {
		t.Error("a canceled file was recorded in the state, so the next run would not retry it")
	}
	if _, ok := f.cl.file(remote); ok {
		t.Error("a canceled file reached the netdisk")
	}
	if got := f.uploadCount("a.txt"); got != 1 {
		t.Errorf("a.txt was uploaded %d times, want only the canceled attempt", got)
	}
	// A canceled file is not in the state, so a second run uploads it.
	res2, err := Run(context.Background(), f.cl, Config{Dest: "/备份", Folders: []Folder{{Local: f.dir}}, Parallel: 2}, f.st, "", nil)
	if err != nil {
		t.Fatalf("second run: %v", err)
	}
	if res2.Uploaded != 1 {
		t.Errorf("second run uploaded %d files, want only the canceled one", res2.Uploaded)
	}
}

// TestCancelBeforeTheRunStartsDropsTheFile cancels a file before its upload
// begins: it is reported as canceled and no upload is ever started for it.
func TestCancelBeforeTheRunStartsDropsTheFile(t *testing.T) {
	f := newControlFixture(t)
	defer f.stop()
	if err := f.ctrl.Cancel(f.remote("b.txt")); err != nil {
		t.Fatalf("Cancel: %v", err)
	}
	f.start(2)
	f.waitUploaded("a.txt")
	f.waitUploaded("c.txt")
	res := f.waitEnd()
	if res.Uploaded != 2 || res.Canceled != 1 || res.Failed != 0 {
		t.Errorf("result = %+v, want 2 uploaded and 1 canceled", res)
	}
	if got := f.uploadCount("b.txt"); got != 0 {
		t.Errorf("a canceled file was uploaded %d times, want none", got)
	}
	if f.entry("b.txt") {
		t.Error("a canceled file was recorded in the state")
	}
	f.waitPhase("b.txt", phaseCancel)
}

// TestCancelAPausedFileFreesTheRun cancels a file that is paused: the run stops
// waiting for it, and the file is dropped as canceled.
func TestCancelAPausedFileFreesTheRun(t *testing.T) {
	f := newControlFixture(t)
	defer f.stop()
	open := f.gate("a.txt")
	f.start(1)
	f.waitUploads("a.txt", 1)
	remote := f.remote("a.txt")
	if err := f.ctrl.Pause(remote); err != nil {
		t.Fatalf("Pause: %v", err)
	}
	open()
	f.waitPhase("a.txt", phasePause)
	if err := f.ctrl.Cancel(remote); err != nil {
		t.Fatalf("Cancel: %v", err)
	}
	res := f.waitEnd()
	if res.Uploaded != 2 || res.Canceled != 1 || res.Failed != 0 || res.Paused != 0 {
		t.Errorf("result = %+v, want 2 uploaded, 1 canceled and none left paused", res)
	}
	f.waitPhase("a.txt", phaseCancel)
}

// TestAPausedFileIsStillPausedWhenTheRunIsStopped stops a run with a file
// paused: the run ends with context.Canceled, reports the paused file in its
// result and leaves it out of the state, so the next run tries it again.
func TestAPausedFileIsStillPausedWhenTheRunIsStopped(t *testing.T) {
	f := newControlFixture(t)
	defer f.stop()
	open := f.gate("a.txt")
	f.start(1)
	f.waitUploads("a.txt", 1)
	if err := f.ctrl.Pause(f.remote("a.txt")); err != nil {
		t.Fatalf("Pause: %v", err)
	}
	open()
	f.waitPhase("a.txt", phasePause)
	f.cancel()
	select {
	case <-f.done:
	case <-time.After(5 * time.Second):
		t.Fatal("the run did not end after it was stopped")
	}
	if !isContextCanceled(f.err) {
		t.Errorf("Run error = %v, want context.Canceled", f.err)
	}
	if f.res.Paused != 1 {
		t.Errorf("paused in the result = %d, want 1", f.res.Paused)
	}
	if f.entry("a.txt") {
		t.Error("a paused file was recorded in the state")
	}
}

// TestPlannedCountsTheWalk checks Progress.Planned: the walk's own reports carry
// no plan yet, the plan is fixed when the walk has collected every file, and
// every report after that (hash, skip, upload) says how many files the run
// plans. A run of nothing but skips still plans what it found.
func TestPlannedCountsTheWalk(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "hello")
	write(t, dir, "sub/b.txt", "world")

	st := NewState()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir}}}
	if _, err := Run(context.Background(), newFake(), cfg, st, "", nil); err != nil {
		t.Fatalf("first run: %v", err)
	}

	// The same folder again: both files are unchanged, so the run has nothing to
	// upload, but it still plans the two files it found.
	log := &reportLog{}
	if _, err := Run(context.Background(), newFake(), cfg, st, "", log.add); err != nil {
		t.Fatalf("second run: %v", err)
	}
	var uploads []Progress
	for _, e := range log.all() {
		switch e.Phase {
		case phaseUpload:
			uploads = append(uploads, e)
		case phaseScan:
			if e.Planned != 0 {
				t.Errorf("scan report has planned %d, want 0 until the walk has collected every file", e.Planned)
			}
			if e.Uploaded+e.Skipped+e.Failed+e.Canceled != 0 {
				t.Errorf("scan report counts files finished before the plan is known: %+v", e)
			}
		case phaseHash, phaseSkip:
			if e.Planned != 2 {
				t.Errorf("%q report has planned %d, want 2", e.Phase, e.Planned)
			}
			if e.Files != 2 {
				t.Errorf("%q report has files %d, want 2", e.Phase, e.Files)
			}
		}
	}
	if len(uploads) == 0 {
		t.Fatal("the upload phase was never reported")
	}
	for _, e := range uploads {
		if e.Planned != 2 {
			t.Errorf("upload report of %q has planned %d, want 2", e.File, e.Planned)
		}
		if e.Files != 2 {
			t.Errorf("upload report of %q has files %d, want 2", e.File, e.Files)
		}
	}
}

// isContextCanceled says whether err is a context's cancellation.
func isContextCanceled(err error) bool { return errors.Is(err, context.Canceled) }
