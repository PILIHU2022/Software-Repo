package backup

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"sync"
	"testing"
	"time"
)

// resumeClient is a fake netdisk that also implements ResumableUploader. Every
// UploadResumable call is recorded (the from state included) and handed to the
// test's script, which decides what the attempt does.
type resumeClient struct {
	*fakeClient
	mu       sync.Mutex
	froms    []*UploadState
	attempts int
	script   func(ctx context.Context, n int, local, remote string, from *UploadState,
		progress func(done, total int64), note func(UploadState)) error
}

func newResumeClient() *resumeClient {
	return &resumeClient{fakeClient: newFake()}
}

func (c *resumeClient) UploadResumable(ctx context.Context, local, remote string, from *UploadState,
	progress func(done, total int64), note func(UploadState)) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	c.mu.Lock()
	c.attempts++
	n := c.attempts
	var fromCopy *UploadState
	if from != nil {
		fromCopy = cloneUploadState(*from)
	}
	c.froms = append(c.froms, fromCopy)
	script := c.script
	c.mu.Unlock()
	if script != nil {
		return script(ctx, n, local, remote, from, progress, note)
	}
	return c.complete(local, remote, progress, note)
}

// complete finishes an upload: it reports progress and the file's sums, then
// puts the file into the fake netdisk tree.
func (c *resumeClient) complete(local, remote string, progress func(done, total int64), note func(UploadState)) error {
	data, err := os.ReadFile(local)
	if err != nil {
		return err
	}
	info, err := os.Stat(local)
	if err != nil {
		return err
	}
	if progress != nil {
		progress(int64(len(data)), int64(len(data)))
	}
	if note != nil {
		note(UploadState{Size: info.Size(), Mtime: info.ModTime().UnixNano(), MD5: md5Hex(data)})
	}
	c.putFile(remote, string(data))
	return nil
}

// partialState is the state an interrupted upload of local leaves: the sums
// taken and one part of a two-part upload acknowledged.
func partialState(t *testing.T, local, id, part string) UploadState {
	t.Helper()
	info, err := os.Stat(local)
	if err != nil {
		// note is called from the upload's goroutine, where Fatal would end
		// the wrong goroutine; Errorf is safe there.
		t.Errorf("partialState: %v", err)
		return UploadState{}
	}
	return UploadState{
		Size:   info.Size(),
		Mtime:  info.ModTime().UnixNano(),
		MD5:    "aaaabbbbccccddddeeeeffff00001111",
		Slice:  "slice-1",
		CRC32:  12345,
		Blocks: []string{"block-1"},
		ID:     id,
		Parts:  []string{part, ""},
	}
}

// fromAt returns the from state the i-th UploadResumable call received.
func (c *resumeClient) fromAt(i int) *UploadState {
	c.mu.Lock()
	defer c.mu.Unlock()
	if i < 0 || i >= len(c.froms) {
		return nil
	}
	return c.froms[i]
}

// lastFrom returns the from state the latest UploadResumable call received.
func (c *resumeClient) lastFrom() *UploadState {
	c.mu.Lock()
	defer c.mu.Unlock()
	if len(c.froms) == 0 {
		return nil
	}
	return c.froms[len(c.froms)-1]
}

// TestRunResumesAfterCancelFromCheckpoint checks that a run stopped partway
// leaves an upload checkpoint, hands it to OnCheckpoint, and that the next run
// goes on from it and clears it when the upload succeeds.
func TestRunResumesAfterCancelFromCheckpoint(t *testing.T) {
	dir := t.TempDir()
	content := "hello resume"
	local := write(t, dir, "a.txt", content)
	remote := "/备份/照片/a.txt"

	cl := newResumeClient()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	cl.script = func(rctx context.Context, n int, l, r string, from *UploadState,
		progress func(done, total int64), note func(UploadState)) error {
		if n == 1 {
			note(partialState(t, l, "upload-1", "part-1"))
			cancel()
			return rctx.Err()
		}
		return cl.complete(l, r, progress, note)
	}

	var cpMu sync.Mutex
	var snaps []*State
	cfg := Config{
		Dest:     "/备份",
		Folders:  []Folder{{Local: dir, Remote: "照片"}},
		Parallel: 1,
		OnCheckpoint: func(s *State) {
			cpMu.Lock()
			snaps = append(snaps, s)
			cpMu.Unlock()
		},
	}
	st := NewState()
	if _, err := Run(ctx, cl, cfg, st, "", nil); !errors.Is(err, context.Canceled) {
		t.Fatalf("first Run err = %v, want context.Canceled", err)
	}
	cp, ok := st.Uploads[local]
	if !ok || cp.State.ID != "upload-1" || cp.Remote != remote ||
		len(cp.State.Parts) != 2 || cp.State.Parts[0] != "part-1" {
		t.Fatalf("checkpoint = %+v, %v; want the partial state of the first attempt", cp, ok)
	}
	cpMu.Lock()
	seen := false
	for _, s := range snaps {
		if c, ok := s.Uploads[local]; ok && c.State.ID == "upload-1" {
			seen = true
		}
	}
	cpMu.Unlock()
	if !seen {
		t.Fatalf("OnCheckpoint never received the checkpoint; %d snapshots", len(snaps))
	}

	res2, err := Run(context.Background(), cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res2.Uploaded != 1 || res2.Failed != 0 {
		t.Fatalf("second result = %+v, want 1 uploaded", res2)
	}
	from := cl.fromAt(1)
	if from == nil || from.ID != "upload-1" || len(from.Parts) != 2 || from.Parts[0] != "part-1" {
		t.Fatalf("second attempt from = %+v, want the saved checkpoint", from)
	}
	if len(st.Uploads) != 0 {
		t.Errorf("uploads left in state after success: %+v", st.Uploads)
	}
	if e, ok := st.Entries[local]; !ok || e.Remote != remote || e.MD5 != md5Hex([]byte(content)) {
		t.Errorf("entry = %+v, %v; want the file recorded", e, ok)
	}
}

// TestSingleFileCancelPreservesCheckpointAcrossRuns checks that dropping one
// file from a run with Control leaves its checkpoint behind, so the next run
// with a fresh Control resumes that upload.
func TestSingleFileCancelPreservesCheckpointAcrossRuns(t *testing.T) {
	dir := t.TempDir()
	local := write(t, dir, "a.txt", "hello cancel")
	remote := "/备份/照片/a.txt"

	cl := newResumeClient()
	started := make(chan struct{})
	cl.script = func(rctx context.Context, n int, l, r string, from *UploadState,
		progress func(done, total int64), note func(UploadState)) error {
		if n == 1 {
			note(partialState(t, l, "upload-2", "part-a"))
			close(started)
			<-rctx.Done()
			return rctx.Err()
		}
		return cl.complete(l, r, progress, note)
	}

	ctrl := NewControl()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}, Parallel: 1, Control: ctrl}
	st := NewState()
	done := make(chan struct{})
	var res Result
	var err error
	go func() {
		res, err = Run(context.Background(), cl, cfg, st, "", nil)
		close(done)
	}()
	<-started
	if err := ctrl.Cancel(remote); err != nil {
		t.Fatalf("Cancel: %v", err)
	}
	<-done
	if err != nil {
		t.Fatalf("first Run: %v", err)
	}
	if res.Canceled != 1 || res.Failed != 0 || res.Uploaded != 0 {
		t.Fatalf("first result = %+v, want 1 canceled", res)
	}
	if len(res.Errors) != 0 {
		t.Errorf("errors = %v, want none", res.Errors)
	}
	cp, ok := st.Uploads[local]
	if !ok || cp.State.ID != "upload-2" {
		t.Fatalf("checkpoint = %+v, %v; want it kept after a single-file cancel", cp, ok)
	}

	cfg.Control = NewControl()
	res2, err := Run(context.Background(), cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res2.Uploaded != 1 || res2.Failed != 0 {
		t.Fatalf("second result = %+v, want 1 uploaded", res2)
	}
	if from := cl.lastFrom(); from == nil || from.ID != "upload-2" {
		t.Fatalf("second attempt from = %+v, want the checkpoint", from)
	}
}

// TestCheckpointDiscardedWhenSourceChanges checks that a checkpoint never
// resumes a source file whose size or modification time changed: the upload
// is handed a nil from state.
func TestCheckpointDiscardedWhenSourceChanges(t *testing.T) {
	cases := []struct {
		name   string
		change func(t *testing.T, local string)
	}{
		{"size", func(t *testing.T, local string) {
			rewrite(t, local, "hello source changed size", time.Now().Add(time.Hour))
		}},
		{"mtime", func(t *testing.T, local string) {
			later := time.Now().Add(2 * time.Hour)
			if err := os.Chtimes(local, later, later); err != nil {
				t.Fatal(err)
			}
		}},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			dir := t.TempDir()
			local := write(t, dir, "a.txt", "hello source")
			cl := newResumeClient()
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			cl.script = func(rctx context.Context, n int, l, r string, from *UploadState,
				progress func(done, total int64), note func(UploadState)) error {
				if n == 1 {
					note(partialState(t, l, "upload-3", "part-x"))
					cancel()
					return rctx.Err()
				}
				return cl.complete(l, r, progress, note)
			}
			cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}, Parallel: 1}
			st := NewState()
			if _, err := Run(ctx, cl, cfg, st, "", nil); !errors.Is(err, context.Canceled) {
				t.Fatalf("first Run err = %v, want context.Canceled", err)
			}
			if _, ok := st.Uploads[local]; !ok {
				t.Fatalf("no checkpoint after the first run: %v", st.Uploads)
			}
			tc.change(t, local)
			res, err := Run(context.Background(), cl, cfg, st, "", nil)
			if err != nil {
				t.Fatalf("second Run: %v", err)
			}
			if res.Uploaded != 1 || res.Failed != 0 {
				t.Fatalf("second result = %+v, want 1 uploaded", res)
			}
			if from := cl.lastFrom(); from != nil {
				t.Errorf("second attempt from = %+v, want nil for a changed source", from)
			}
			if len(st.Uploads) != 0 {
				t.Errorf("uploads left in state: %+v", st.Uploads)
			}
		})
	}
}

// TestLocalMD5CacheAvoidsRehash checks that a cached MD5 is used without
// hashing the file again while size and mtime still match, and that a new mtime
// makes the file hash again and refresh the cache.
func TestLocalMD5CacheAvoidsRehash(t *testing.T) {
	dir := t.TempDir()
	content := "hello cache"
	local := write(t, dir, "a.txt", content)
	info, err := os.Stat(local)
	if err != nil {
		t.Fatal(err)
	}
	known := "00000000000000000000000000000000"
	if known == md5Hex([]byte(content)) {
		t.Fatal("test needs a cached MD5 that differs from the file's real one")
	}
	st := NewState()
	st.LocalMD5[local] = LocalMD5Entry{MD5: known, Size: info.Size(), ModNano: info.ModTime().UnixNano(), At: time.Now()}

	cl := newFake()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	if _, err := Run(context.Background(), cl, cfg, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	if got := st.Entries[local].MD5; got != known {
		t.Fatalf("entry MD5 = %q, want the cached %q (the file must not be hashed again)", got, known)
	}

	later := time.Now().Add(2 * time.Hour)
	if err := os.Chtimes(local, later, later); err != nil {
		t.Fatal(err)
	}
	after, err := os.Stat(local)
	if err != nil {
		t.Fatal(err)
	}
	cl.reset()
	res, err := Run(context.Background(), cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 1 {
		t.Fatalf("second result = %+v, want 1 skipped", res)
	}
	e, ok := st.LocalMD5[local]
	if !ok || e.MD5 != md5Hex([]byte(content)) || e.Size != after.Size() || e.ModNano != after.ModTime().UnixNano() {
		t.Fatalf("local MD5 cache = %+v, %v; want the real MD5 at the new mtime", e, ok)
	}
}

// TestEncryptedResumeReusesStagingAndClearsPartsOnReencrypt checks that an
// interrupted encrypted upload reuses its staging ciphertext on the next run
// instead of encrypting again, and that a lost staging file is encrypted
// afresh with the old parts cleared.
func TestEncryptedResumeReusesStagingAndClearsPartsOnReencrypt(t *testing.T) {
	dir := t.TempDir()
	content := "hello encrypted"
	local := write(t, dir, "a.txt", content)
	remote := "/备份/照片/a.txt.gpg"
	info, err := os.Stat(local)
	if err != nil {
		t.Fatal(err)
	}
	staging := stagingPath(pending{
		local:   local,
		remote:  remote,
		size:    info.Size(),
		modNano: info.ModTime().UnixNano(),
		encrypt: true,
	})
	t.Cleanup(func() { os.Remove(staging) })

	var encMu sync.Mutex
	encCalls := 0
	encrypt := func(dst io.Writer, src io.Reader, passphrase string) error {
		encMu.Lock()
		encCalls++
		encMu.Unlock()
		if _, err := io.WriteString(dst, "ENC:"); err != nil {
			return err
		}
		_, err := io.Copy(dst, src)
		return err
	}
	encCount := func() int {
		encMu.Lock()
		defer encMu.Unlock()
		return encCalls
	}

	cl := newResumeClient()
	var cancelRun context.CancelFunc
	cl.script = func(rctx context.Context, n int, l, r string, from *UploadState,
		progress func(done, total int64), note func(UploadState)) error {
		if n <= 2 {
			note(partialState(t, l, fmt.Sprintf("stg-%d", n), fmt.Sprintf("part-%d", n)))
			cancelRun()
			return rctx.Err()
		}
		return cl.complete(l, r, progress, note)
	}
	cfg := Config{
		Dest:          "/备份",
		Folders:       []Folder{{Local: dir, Remote: "照片"}},
		Encrypt:       true,
		EncryptStream: encrypt,
		Parallel:      1,
	}
	st := NewState()

	ctx1, cancel1 := context.WithCancel(context.Background())
	defer cancel1()
	cancelRun = cancel1
	if _, err := Run(ctx1, cl, cfg, st, "pw", nil); !errors.Is(err, context.Canceled) {
		t.Fatalf("first Run err = %v, want context.Canceled", err)
	}
	if encCount() != 1 {
		t.Fatalf("encrypt called %d times after the first run, want 1", encCount())
	}
	if _, err := os.Stat(staging); err != nil {
		t.Fatalf("staging file missing after the interrupted upload: %v", err)
	}
	cp := st.Uploads[local]
	if cp.State.ID != "stg-1" || cp.CipherSize <= 0 || cp.CipherMtime <= 0 {
		t.Fatalf("checkpoint = %+v; want ciphertext facts and the partial session", cp)
	}

	ctx2, cancel2 := context.WithCancel(context.Background())
	defer cancel2()
	cancelRun = cancel2
	if _, err := Run(ctx2, cl, cfg, st, "pw", nil); !errors.Is(err, context.Canceled) {
		t.Fatalf("second Run err = %v, want context.Canceled", err)
	}
	if encCount() != 1 {
		t.Fatalf("encrypt called %d times on the second run, want the staging reused", encCount())
	}
	if from := cl.fromAt(1); from == nil || from.ID != "stg-1" {
		t.Fatalf("second attempt from = %+v, want the reused staging's checkpoint", from)
	}
	if got := st.Uploads[local].State.ID; got != "stg-2" {
		t.Fatalf("checkpoint after the second run has ID %q, want the second attempt's", got)
	}

	if err := os.Remove(staging); err != nil {
		t.Fatalf("remove staging: %v", err)
	}
	res3, err := Run(context.Background(), cl, cfg, st, "pw", nil)
	if err != nil {
		t.Fatalf("third Run: %v", err)
	}
	if res3.Uploaded != 1 || res3.Failed != 0 {
		t.Fatalf("third result = %+v, want 1 uploaded", res3)
	}
	if encCount() != 2 {
		t.Fatalf("encrypt called %d times after the lost staging, want 2", encCount())
	}
	if from := cl.fromAt(2); from != nil && from.ID != "" {
		t.Errorf("third attempt from = %+v, want no old session", from)
	}
	if got, ok := cl.file(remote); !ok || got != "ENC:"+content {
		t.Errorf("%s = %q, %v; want the encrypted content", remote, got, ok)
	}
	if _, err := os.Stat(staging); !errors.Is(err, os.ErrNotExist) {
		t.Errorf("staging file left behind after success: %v", err)
	}
	if len(st.Uploads) != 0 {
		t.Errorf("uploads left in state after success: %+v", st.Uploads)
	}
	if e, ok := st.Entries[local]; !ok || e.MD5 != md5Hex([]byte(content)) {
		t.Errorf("entry = %+v, %v; want the plaintext MD5 recorded", e, ok)
	}
}
