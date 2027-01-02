package backup

import (
	"context"
	"errors"
	"sync"
)

// The states a file of a run can be put in by the user (see Control): the 暂停,
// 取消上传 and 继续上传 buttons beside one file of the upload list.
const (
	// filePaused holds a file back: it is neither uploaded nor counted as
	// anything, it stays in the caller's list and counts as remaining, and it
	// waits for a resume or a cancel. The rest of the run keeps uploading.
	filePaused = "paused"
	// fileCanceled drops a file from this run: it is not uploaded and not
	// counted as a failure, and it is left out of the state, so the next run
	// tries it again. A canceled file is not uploaded again in this run unless
	// the user retries it (see Retry).
	fileCanceled = "canceled"
)

// Control is the caller's hold on single files of a run: what the 暂停,
// 取消上传 and 继续上传 buttons beside one file of the list set. Pausing a
// file stops only that file, whether its upload is in flight or has not
// started yet; the other files keep uploading, and the run-level pause and stop
// work as they always did.
//
// A Control belongs to one run: make a fresh one with NewControl, pass it as
// Config.Control, and keep it for as long as the run lasts, so that the caller's
// UI goroutines can pause, resume and cancel files while Run is in flight. It is
// safe for concurrent use. A nil Config.Control means the caller cannot stop a
// single file, and the run behaves exactly as it did before this existed.
//
// A paused file is held before its upload starts, and an upload already in
// flight is canceled; either way the run is not over while a file is paused.
// Resume hands the file to a worker again, in the same run; when the client
// supports resumable uploads the engine passes its saved checkpoint so the
// parts already sent are kept (otherwise the file starts over). Cancel drops
// the file from this run only, keeping its checkpoint for the next run.
//
// A file whose upload failed, or that was canceled, is not held by any worker
// any more: Retry (继续上传 on a failed or canceled row) puts it back into the
// same run and uploads it at once, and Cancel on a failed file takes the
// failure back instead, so the run no longer counts it as one.
type Control struct {
	mu       sync.Mutex
	states   map[string]string // remote -> filePaused / fileCanceled
	inflight map[string]*uploadControl
	wake     chan struct{}
	// retry and discard are the run's own calls for the two file buttons no
	// worker can carry out because the file's upload is over: retry uploads a
	// failed or canceled file again, discard takes a failed file out of the
	// run's failures. The run sets them while it is going and clears them as
	// it ends.
	retry   func(remote string) error
	discard func(remote string) error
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

// Resume puts a paused file back into the run's uploads: the engine picks up
// from the file's checkpoint when the client can resume parts. Resuming a
// file that is not paused changes nothing; a failed or canceled file is not
// resumed here but retried (see Retry).
func (c *Control) Resume(remote string) error {
	c.mu.Lock()
	delete(c.states, remote)
	c.mu.Unlock()
	c.signal()
	return nil
}

// Retry puts a file that failed or was canceled back into the run, the 继续上传
// button beside a failed or canceled row: the state the user left the file in
// goes, and the run is asked to upload the file again at once, in this same
// run. When the run is already over — or was never handed its hooks — it is an
// error, and nothing is retried.
func (c *Control) Retry(remote string) error {
	c.mu.Lock()
	delete(c.states, remote)
	retry := c.retry
	c.mu.Unlock()
	c.signal()
	if retry == nil {
		return errors.New("备份已结束，无法继续上传这个文件")
	}
	return retry(remote)
}

// Cancel drops one file from this run: it is not uploaded, it is not counted as
// a failure, and it is left out of the state, so the next run tries it again.
// Its upload, if one is in flight, is canceled. A canceled file stays canceled
// for the rest of the run unless the user retries it. A file that already
// failed is taken out of the run's failures instead: the run no longer counts
// it as one, and its error goes with it.
func (c *Control) Cancel(remote string) error {
	c.mu.Lock()
	c.states[remote] = fileCanceled
	u := c.inflight[remote]
	if u != nil {
		u.reason = fileCanceled
	}
	discard := c.discard
	c.mu.Unlock()
	c.signal()
	if u != nil {
		u.cancel()
	}
	if discard != nil {
		return discard(remote)
	}
	return nil
}

// setHandlers installs the run's own calls for Retry and for Cancel on a file
// that already failed. The run sets them as it starts and clears them (nil,
// nil) as it ends, so that a button pressed after the run is over is an error
// instead of a write into a finished run.
func (c *Control) setHandlers(retry, discard func(remote string) error) {
	c.mu.Lock()
	c.retry, c.discard = retry, discard
	c.mu.Unlock()
}

// attach begins one upload: the file's own cancel is registered so that Pause
// and Cancel can stop it, and the state the file is in is reported back, so that
// a file the user paused or canceled before its upload began stops at once. The
// registration is returned so that detach removes this upload's own entry and
// not the one a resume or retry put there while the stopped upload unwound.
// The caller must detach when the upload returns.
func (c *Control) attach(remote string, cancel context.CancelFunc) (state string, u *uploadControl) {
	c.mu.Lock()
	defer c.mu.Unlock()
	state = c.states[remote]
	u = &uploadControl{cancel: cancel, reason: state}
	c.inflight[remote] = u
	return state, u
}

// detach ends an upload's registration.
func (c *Control) detach(remote string, u *uploadControl) {
	c.mu.Lock()
	if c.inflight[remote] == u {
		delete(c.inflight, remote)
	}
	c.mu.Unlock()
}

// reason is why one upload (its own registration u) was stopped: the pause or
// the cancel the user asked for. "" means nothing of the sort stopped it, so the
// run itself was canceled.
func (c *Control) reason(u *uploadControl) string {
	c.mu.Lock()
	defer c.mu.Unlock()
	if u != nil {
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
