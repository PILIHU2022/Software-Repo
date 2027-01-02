package backup

import (
	"context"
	"errors"
	"path"
	"path/filepath"
	"testing"
	"time"
)

// countRemotes counts how often one netdisk path was uploaded.
func countRemotes(remotes []string, remote string) int {
	n := 0
	for _, r := range remotes {
		if r == remote {
			n++
		}
	}
	return n
}

// TestFoldersUploadOneAfterAnother checks that the albums of a run go one
// after the other — the next album starts only once the album before it has
// finished — while the files inside one album upload several at once.
func TestFoldersUploadOneAfterAnother(t *testing.T) {
	root := t.TempDir()
	dirA := filepath.Join(root, "album-a")
	dirB := filepath.Join(root, "album-b")
	write(t, dirA, "a1.txt", "first of a")
	write(t, dirA, "a2.txt", "second of a")
	write(t, dirB, "b1.txt", "first of b")

	cl := newFake()
	remoteA1 := path.Join("/备份", "album-a", "a1.txt")
	remoteA2 := path.Join("/备份", "album-a", "a2.txt")
	remoteB1 := path.Join("/备份", "album-b", "b1.txt")
	gateA1, gateA2 := make(chan struct{}), make(chan struct{})
	cl.mu.Lock()
	cl.gates[remoteA1] = gateA1
	cl.gates[remoteA2] = gateA2
	cl.mu.Unlock()

	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dirA}, {Local: dirB}}, Parallel: 2}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	done := make(chan struct{})
	var res Result
	var err error
	go func() {
		res, err = Run(ctx, cl, cfg, NewState(), "", nil)
		close(done)
	}()
	waitFor(t, "album a's two files to upload together", func() bool {
		remotes := cl.uploadedRemotes()
		return countRemotes(remotes, remoteA1) == 1 && countRemotes(remotes, remoteA2) == 1
	})
	if got := countRemotes(cl.uploadedRemotes(), remoteB1); got != 0 {
		t.Fatalf("album b started uploading while album a was still going: %d uploads", got)
	}
	if _, max := cl.concurrency(); max != 2 {
		t.Errorf("most uploads in flight = %d, want 2: one album's files upload together", max)
	}
	close(gateA1)
	close(gateA2)
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("the run did not end")
	}
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 3 || res.Failed != 0 {
		t.Fatalf("result = %+v, want 3 uploaded", res)
	}
	remotes := cl.uploadedRemotes()
	if len(remotes) != 3 || remotes[2] != remoteB1 {
		t.Errorf("uploads in order = %v, want album b's file after both of album a's", remotes)
	}
}

// TestRetryAFailedFileInTheSameRun is the 继续上传 button beside a failed file:
// the retry uploads the file again in the same run, takes the failure and its
// error back, and the run ends with everything uploaded.
func TestRetryAFailedFileInTheSameRun(t *testing.T) {
	f := newControlFixture(t)
	defer f.stop()
	open := f.gate("a.txt")
	remote := f.remote("b.txt")
	f.cl.mu.Lock()
	f.cl.failUpload[remote] = errors.New("netdisk refused")
	// The failure is cleared as soon as the first attempt begins, so that the
	// retry goes through.
	f.cl.onStart = func(_ context.Context, r string) {
		f.cl.mu.Lock()
		delete(f.cl.failUpload, r)
		f.cl.mu.Unlock()
	}
	f.cl.mu.Unlock()
	f.start(2)
	// a.txt is held by its gate, so the run is still going.
	f.waitUploads("a.txt", 1)
	failed := f.waitPhase("b.txt", phaseFail)
	if failed.Note != "上传失败" || failed.Err != "netdisk refused" {
		t.Fatalf("failed report = %+v, want the upload failure", failed)
	}
	if failed.Failed != 1 {
		t.Errorf("failed count in the report = %d, want 1", failed.Failed)
	}
	f.waitUploaded("c.txt")

	if err := f.ctrl.Retry(remote); err != nil {
		t.Fatalf("Retry: %v", err)
	}
	waitFor(t, "b.txt to be uploaded again", func() bool { return f.uploadCount("b.txt") >= 2 })
	open()
	res := f.waitEnd()
	if res.Uploaded != 3 || res.Failed != 0 || res.Canceled != 0 {
		t.Errorf("result = %+v, want 3 uploaded and nothing failed or canceled", res)
	}
	if len(res.Errors) != 0 {
		t.Errorf("errors = %v, want none after the retry", res.Errors)
	}
	if got := f.uploadCount("b.txt"); got != 2 {
		t.Errorf("b.txt was uploaded %d times, want the failed attempt and the retry", got)
	}
	if _, ok := f.st.Entries[filepath.Join(f.dir, "b.txt")]; !ok {
		t.Error("the retried file was not recorded in the state")
	}
	if data, ok := f.cl.file(remote); !ok || data != "content of b.txt" {
		t.Errorf("netdisk copy = %q (%v), want the whole file", data, ok)
	}
}

// TestRetryACanceledFileInTheSameRun continues a file whose upload the user
// canceled: the retry uploads it in the same run, takes the cancel back out of
// the count and records the file in the state.
func TestRetryACanceledFileInTheSameRun(t *testing.T) {
	f := newControlFixture(t)
	defer f.stop()
	open := f.gate("a.txt")
	if err := f.ctrl.Pause(f.remote("c.txt")); err != nil {
		t.Fatalf("Pause: %v", err)
	}
	f.start(1)
	f.waitUploads("a.txt", 1)
	remote := f.remote("a.txt")
	if err := f.ctrl.Cancel(remote); err != nil {
		t.Fatalf("Cancel: %v", err)
	}
	open()
	canceled := f.waitPhase("a.txt", phaseCancel)
	if canceled.Canceled != 1 || canceled.Failed != 0 {
		t.Errorf("canceled report = %+v, want 1 canceled and no failure", canceled)
	}
	f.waitUploaded("b.txt")
	// c.txt is paused, so the run is still going when 继续上传 is pressed.
	if err := f.ctrl.Retry(remote); err != nil {
		t.Fatalf("Retry: %v", err)
	}
	waitFor(t, "a.txt to upload again", func() bool { return f.uploadCount("a.txt") >= 2 })
	if err := f.ctrl.Cancel(f.remote("c.txt")); err != nil {
		t.Fatalf("Cancel c.txt: %v", err)
	}
	res := f.waitEnd()
	if res.Uploaded != 2 || res.Canceled != 1 || res.Failed != 0 {
		t.Errorf("result = %+v, want 2 uploaded and 1 canceled", res)
	}
	if len(res.Errors) != 0 {
		t.Errorf("errors = %v, want none", res.Errors)
	}
	if _, ok := f.st.Entries[filepath.Join(f.dir, "a.txt")]; !ok {
		t.Error("the retried file was not recorded in the state")
	}
	if data, ok := f.cl.file(remote); !ok || data != "content of a.txt" {
		t.Errorf("netdisk copy = %q (%v), want the whole file", data, ok)
	}
}

// TestCancelAFailedFileTakesTheFailureBack is 取消上传 on a failed file: the run
// no longer counts it as a failure, its error goes, and the file is left out of
// the state for the next run to try again.
func TestCancelAFailedFileTakesTheFailureBack(t *testing.T) {
	f := newControlFixture(t)
	defer f.stop()
	open := f.gate("a.txt")
	remote := f.remote("b.txt")
	f.cl.mu.Lock()
	f.cl.failUpload[remote] = errors.New("netdisk refused")
	f.cl.mu.Unlock()
	f.start(2)
	f.waitUploads("a.txt", 1)
	failed := f.waitPhase("b.txt", phaseFail)
	if failed.Failed != 1 {
		t.Errorf("failed count in the report = %d, want 1", failed.Failed)
	}
	if err := f.ctrl.Cancel(remote); err != nil {
		t.Fatalf("Cancel: %v", err)
	}
	canceled := f.waitPhase("b.txt", phaseCancel)
	if canceled.Canceled != 1 || canceled.Failed != 0 {
		t.Errorf("canceled report = %+v, want 1 canceled and no failure", canceled)
	}
	open()
	res := f.waitEnd()
	if res.Failed != 0 || res.Canceled != 1 || res.Uploaded != 2 {
		t.Errorf("result = %+v, want 2 uploaded and the failed one canceled", res)
	}
	if len(res.Errors) != 0 {
		t.Errorf("errors = %v, want none: the failure was taken back", res.Errors)
	}
	if _, ok := f.st.Entries[filepath.Join(f.dir, "b.txt")]; ok {
		t.Error("a canceled file was recorded in the state")
	}
	if _, ok := f.cl.file(remote); ok {
		t.Error("a canceled file reached the netdisk")
	}
	if got := f.uploadCount("b.txt"); got != 1 {
		t.Errorf("b.txt was uploaded %d times, want only the failed attempt", got)
	}
}

// Retry without a run behind the control is an error, and Resume clears a
// canceled state, so that a worker started later is not stopped at once.
func TestControlRetryNeedsARun(t *testing.T) {
	ctrl := NewControl()
	remote := "/备份/a.heic"
	if err := ctrl.Cancel(remote); err != nil {
		t.Fatalf("Cancel: %v", err)
	}
	if got := ctrl.State(remote); got != fileCanceled {
		t.Fatalf("State = %q, want %q", got, fileCanceled)
	}
	if err := ctrl.Resume(remote); err != nil {
		t.Fatalf("Resume: %v", err)
	}
	if got := ctrl.State(remote); got != "" {
		t.Errorf("State after Resume = %q, want empty", got)
	}
	if err := ctrl.Retry(remote); err == nil {
		t.Error("Retry without a run returned no error")
	}
}

// Retry hands the file to the run's hook, with the state the user left it in
// cleared first, and is an error once the run has cleared its hooks.
func TestControlRetryCallsTheRunsHook(t *testing.T) {
	ctrl := NewControl()
	remote := "/备份/a.heic"
	if err := ctrl.Cancel(remote); err != nil {
		t.Fatalf("Cancel: %v", err)
	}
	var got string
	ctrl.setHandlers(func(r string) error {
		got = r
		if s := ctrl.State(r); s != "" {
			t.Errorf("State while retrying = %q, want empty before the hook runs", s)
		}
		return nil
	}, nil)
	if err := ctrl.Retry(remote); err != nil {
		t.Fatalf("Retry: %v", err)
	}
	if got != remote {
		t.Errorf("the retry hook was called with %q, want %q", got, remote)
	}
	ctrl.setHandlers(nil, nil)
	if err := ctrl.Retry(remote); err == nil {
		t.Error("Retry after the run cleared its hooks returned no error")
	}
}
