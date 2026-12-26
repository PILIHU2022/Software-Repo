package backup

import (
	"context"
	"errors"
	"sync"
)

// The states a file of a run can be put in by the user (see Control): the 暂停
// and 取消上传 buttons beside one file of the upload list.
const (
	// filePaused holds a file back: it is neither uploaded nor counted as
	// anything, it stays in the caller's list and counts as remaining, and it
	// waits for a resume or a cancel. The rest of the run keeps uploading.
	filePaused = "paused"
	// fileCanceled drops a file from this run: it is not uploaded and not
	// counted as a failure, and it is left out of the state, so the next run
	// tries it again. A canceled file cannot be resumed in this run.
	fileCanceled = "canceled"
)

// errFileCanceled is returned by Pause and Resume for a file the user has
// already dropped from the run.
var errFileCanceled = errors.New("backup: the file was canceled from this run")

// Control is the caller's hold on single files of a run: what the 暂停 and
// 取消上传 buttons beside one file of the list set. Pausing a file stops only
// that file, whether its upload is in flight or has not started yet; the other
// files keep uploading, and the run-level pause and stop work as they always
// did.
//
// A Control belongs to one run: make a fresh one with NewControl, pass it as
// Config.Control, and keep it for as long as the run lasts, so that the caller's
// UI goroutines can pause, resume and cancel files while Run is in flight. It is
// safe for concurrent use. A nil Config.Control means the caller cannot stop a
// single file, and the run behaves exactly as it did before this existed.
//
// A paused file is held before its upload starts, and an upload already in
// flight is canceled; either way the run is not over while a file is paused.
// Resume hands the file to a worker again, in the same run, from the beginning
// (the backup client has no part-level resume, so what the stopped upload sent
// is thrown away). Cancel drops the file from this run only.
type Control struct {
	mu       sync.Mutex
	states   map[string]string // remote -> filePaused / fileCanceled
	inflight map[string]*uploadControl
	wake     chan struct{}
}

// uploadControl is one upload in flight as the user's buttons see it.
type uploadControl struct {
	cancel context.CancelFunc
	// reason is the filePaused or fileCanceled that canceled this upload. It is
	// latched so that a resume arriving before the upload has unwound still
	// leaves the file held: the worker reads it to know what the file's end
	// means.
	reason string
}

// NewControl makes the per-file control of one run.
func NewControl() *Control {
	return &Control{
		states:   map[string]string{},
		inflight: map[string]*uploadControl{},
		wake:     make(chan struct{}, 1),
	}
}

// State says what the user asked about a file of the run: "" while it is to
// upload (or is uploading), "paused", or "canceled". A file the run has not
// reached yet, and one that is not part of the run at all, are "".
func (c *Control) State(remote string) string {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.states[remote]
}

// Pause holds one file of the run back. An upload in flight is canceled, and
// neither the stopped upload nor the held file is a failure of the file or of
// the run: the other files keep uploading, the file stays in the list as paused
// and counts as remaining until Resume or Cancel. Pausing a file that is paused
// already changes nothing.
func (c *Control) Pause(remote string) error {
	c.mu.Lock()
	if c.states[remote] == fileCanceled {
		c.mu.Unlock()
		return errFileCanceled
	}
	c.states[remote] = filePaused
	u := c.inflight[remote]
	if u != nil {
		u.reason = filePaused
	}
	c.mu.Unlock()
	c.signal()
	if u != nil {
		u.cancel()
	}
	return nil
}

// Resume puts a paused file back into the run's uploads, which restart it from
// the beginning: the backup client resumes no parts. Resuming a file that is
// not paused changes nothing.
func (c *Control) Resume(remote string) error {
	c.mu.Lock()
	if c.states[remote] == fileCanceled {
		c.mu.Unlock()
		return errFileCanceled
	}
	delete(c.states, remote)
	c.mu.Unlock()
	c.signal()
	return nil
}

// Cancel drops one file from this run: it is not uploaded, it is not counted as
// a failure, and it is left out of the state, so the next run tries it again.
// Its upload, if one is in flight, is canceled. A canceled file stays canceled
// for the rest of the run.
func (c *Control) Cancel(remote string) error {
	c.mu.Lock()
	c.states[remote] = fileCanceled
	u := c.inflight[remote]
	if u != nil {
		u.reason = fileCanceled
	}
	c.mu.Unlock()
	c.signal()
	if u != nil {
		u.cancel()
	}
	return nil
}

// attach begins one upload: the file's own cancel is registered so that Pause
// and Cancel can stop it, and the state the file is in is reported back, so that
// a file the user paused or canceled before its upload began stops at once. The
// caller must detach when the upload returns.
func (c *Control) attach(remote string, cancel context.CancelFunc) (state string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	state = c.states[remote]
	c.inflight[remote] = &uploadControl{cancel: cancel, reason: state}
	return state
}

// detach ends an upload's registration.
func (c *Control) detach(remote string) {
	c.mu.Lock()
	delete(c.inflight, remote)
	c.mu.Unlock()
}

// reason is why a file's upload was stopped: the pause or the cancel the user
// asked for. "" means nothing of the sort stopped it, so the run itself was
// canceled.
func (c *Control) reason(remote string) string {
	c.mu.Lock()
	defer c.mu.Unlock()
	if u := c.inflight[remote]; u != nil {
		return u.reason
	}
	return ""
}

// changes is the channel a wait for a resume or a cancel selects on. Every
// Pause, Resume and Cancel signals it, and the waiter then looks at the files it
// holds: one signal is enough, whatever happened meanwhile.
func (c *Control) changes() <-chan struct{} { return c.wake }

// signal wakes the run's wait, without blocking: a signal already pending means
// the wait has not scanned its files yet, and it scans all of them anyway.
func (c *Control) signal() {
	select {
	case c.wake <- struct{}{}:
	default:
	}
}
