package backup

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"strings"
	"sync"
	"testing"
	"time"
)

// fakeDeleteLog records the netdisk deletions asked of one fake client and the
// error a test wants them to fail with. It lives here rather than in
// fakeClient's struct because that type belongs to backup_test.go.
type fakeDeleteLog struct {
	mu    sync.Mutex
	calls [][]string
	fail  error
}

var fakeDeleteLogs sync.Map // map[*fakeClient]*fakeDeleteLog

// fakeDeletes returns the deletion log of f, making it on first use.
func fakeDeletes(f *fakeClient) *fakeDeleteLog {
	v, _ := fakeDeleteLogs.LoadOrStore(f, &fakeDeleteLog{})
	return v.(*fakeDeleteLog)
}

// Delete implements Deleter on the fake netdisk: it records the call and
// removes the files from the fake tree, unless the test asked it to fail.
func (f *fakeClient) Delete(ctx context.Context, paths []string) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	log := fakeDeletes(f)
	log.mu.Lock()
	defer log.mu.Unlock()
	log.calls = append(log.calls, append([]string(nil), paths...))
	if log.fail != nil {
		return log.fail
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	for _, p := range paths {
		if n, ok := f.tree[p]; ok && !n.isDir {
			delete(f.tree, p)
		}
	}
	return nil
}

// fakeDeleted returns every netdisk path the engine asked the fake client to
// delete, in call order.
func fakeDeleted(f *fakeClient) []string {
	log := fakeDeletes(f)
	log.mu.Lock()
	defer log.mu.Unlock()
	var out []string
	for _, call := range log.calls {
		out = append(out, call...)
	}
	return out
}

// fakeDeleteReset forgets the deletions recorded so far and clears a failure
// a test asked for.
func fakeDeleteReset(f *fakeClient) {
	log := fakeDeletes(f)
	log.mu.Lock()
	defer log.mu.Unlock()
	log.calls = nil
	log.fail = nil
}

// fakeDeleteFail makes the fake client's Delete fail with err.
func fakeDeleteFail(f *fakeClient, err error) {
	log := fakeDeletes(f)
	log.mu.Lock()
	defer log.mu.Unlock()
	log.fail = err
}

// fakeRemoveRemote removes a netdisk file behind the engine's back, the way
// another device deleting it would.
func fakeRemoveRemote(f *fakeClient, p string) {
	f.mu.Lock()
	delete(f.tree, p)
	f.mu.Unlock()
}

// plainClient exposes only the engine's Client methods of a fake, hiding its
// Delete, to stand for a client that cannot remove netdisk files.
type plainClient struct{ inner *fakeClient }

func (c plainClient) List(ctx context.Context, dir string) ([]RemoteFile, error) {
	return c.inner.List(ctx, dir)
}

func (c plainClient) Mkdir(ctx context.Context, dir string) error {
	return c.inner.Mkdir(ctx, dir)
}

func (c plainClient) Upload(ctx context.Context, local, remote string, progress func(done, total int64)) error {
	return c.inner.Upload(ctx, local, remote, progress)
}

// blankMD5Client is a fake netdisk whose listing never reports a file MD5, as
// the netdisk sometimes answers.
type blankMD5Client struct{ *fakeClient }

func (c blankMD5Client) List(ctx context.Context, dir string) ([]RemoteFile, error) {
	files, err := c.fakeClient.List(ctx, dir)
	for i := range files {
		files[i].MD5 = ""
	}
	return files, err
}

// TestDeleteRemovedNonEncrypted checks that a folder with DeleteRemoved removes
// the netdisk copy of a file deleted locally, counts it in Result.Deleted, and
// cleans the state entry, the remembered decision, the cached remote MD5 and
// the whitelist reference, while a folder without the flag deletes nothing.
func TestDeleteRemovedNonEncrypted(t *testing.T) {
	dir := t.TempDir()
	other := t.TempDir()
	a := write(t, dir, "a.txt", "alpha")
	b := write(t, dir, "b.txt", "beta")
	c := write(t, other, "c.txt", "gamma")
	remoteA := "/备份/照片/a.txt"
	remoteB := "/备份/照片/b.txt"
	remoteC := "/备份/文档/c.txt"
	base := Config{Dest: "/备份", Folders: []Folder{
		{Local: dir, Remote: "照片"},
		{Local: other, Remote: "文档"},
	}}
	ctx := context.Background()
	cl := newFake()
	st := NewState()
	res, err := Run(ctx, cl, base, st, "", nil)
	if err != nil {
		t.Fatalf("first Run: %v", err)
	}
	if res.Uploaded != 3 {
		t.Fatalf("first result = %+v, want 3 uploaded", res)
	}
	entryA, ok := st.Entries[a]
	if !ok || entryA.Remote != remoteA || entryA.MD5 != md5Hex([]byte("alpha")) {
		t.Fatalf("entry for a = %+v, %v", entryA, ok)
	}
	if _, ok := st.Entries[c]; !ok {
		t.Fatalf("no entry for c: %+v", st.Entries)
	}
	// Remove a and c locally, and remember a decision for a so that the
	// cleanup of Decisions can be seen too.
	if err := os.Remove(a); err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(c); err != nil {
		t.Fatal(err)
	}
	st.Decisions[a] = Decision{Remote: remoteA, LocalMD5: entryA.MD5}

	// With the flag off nothing is deleted or forgotten.
	cl.reset()
	res, err = Run(ctx, cl, base, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Deleted != 0 || len(res.Errors) != 0 {
		t.Errorf("second result = %+v, want nothing deleted and no errors", res)
	}
	if deleted := fakeDeleted(cl); len(deleted) != 0 {
		t.Errorf("deleted %v without DeleteRemoved, want nothing", deleted)
	}
	if _, ok := st.Entries[a]; !ok {
		t.Error("the entry for a went away without DeleteRemoved")
	}
	if got, ok := cl.file(remoteA); !ok || got != "alpha" {
		t.Errorf("netdisk a.txt = %q, %v, want it kept", got, ok)
	}

	// Turn the flag on for the first folder only: a goes, c stays.
	flagged := Config{Dest: "/备份", Folders: []Folder{
		{Local: dir, Remote: "照片", DeleteRemoved: true},
		{Local: other, Remote: "文档"},
	}}
	cl.reset()
	res, err = Run(ctx, cl, flagged, st, "", nil)
	if err != nil {
		t.Fatalf("third Run: %v", err)
	}
	if len(res.Errors) != 0 {
		t.Errorf("errors = %v, want none", res.Errors)
	}
	if res.Deleted != 1 {
		t.Errorf("Deleted = %d, want 1", res.Deleted)
	}
	if deleted := fakeDeleted(cl); len(deleted) != 1 || deleted[0] != remoteA {
		t.Errorf("deleted %v, want only %s", deleted, remoteA)
	}
	if _, ok := cl.file(remoteA); ok {
		t.Errorf("%s is still on the netdisk", remoteA)
	}
	if got, ok := cl.file(remoteB); !ok || got != "beta" {
		t.Errorf("netdisk b.txt = %q, %v, want it kept", got, ok)
	}
	if got, ok := cl.file(remoteC); !ok || got != "gamma" {
		t.Errorf("netdisk c.txt in the unflagged folder = %q, %v, want it kept", got, ok)
	}
	if _, ok := st.Entries[a]; ok {
		t.Errorf("entry for a still in state: %+v", st.Entries[a])
	}
	if _, ok := st.Entries[b]; !ok {
		t.Errorf("entry for b was removed: %+v", st.Entries)
	}
	if _, ok := st.Entries[c]; !ok {
		t.Error("entry for c in the unflagged folder was removed")
	}
	if _, ok := st.Decisions[a]; ok {
		t.Error("decision for a was kept")
	}
	if _, ok := st.RemoteMD5[remoteA]; ok {
		t.Error("cached remote MD5 for a was kept")
	}
	if _, ok := st.RemoteMD5[remoteB]; !ok {
		t.Error("cached remote MD5 for b was removed")
	}
	if _, ok := st.Whitelist[md5Hex([]byte("alpha"))]; ok {
		t.Errorf("whitelist still lists the content of a: %+v", st.Whitelist[md5Hex([]byte("alpha"))])
	}
	wantRemotes(t, whitelistEntry(t, st, "beta"), remoteB)
	wantRemotes(t, whitelistEntry(t, st, "gamma"), remoteC)
}

// TestDeleteRemovedKeepsWhitelistPathsOfRemainingFiles checks that deleting one
// copy drops only its own netdisk path from the whitelist: the same content
// still backed up at another path stays covered.
func TestDeleteRemovedKeepsWhitelistPathsOfRemainingFiles(t *testing.T) {
	dir := t.TempDir()
	a := write(t, dir, "a.txt", "same")
	b := write(t, dir, "b.txt", "same")
	remoteA := "/备份/照片/a.txt"
	remoteB := "/备份/照片/b.txt"
	ctx := context.Background()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	cl := newFake()
	st := NewState()
	if _, err := Run(ctx, cl, cfg, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	wantRemotes(t, whitelistEntry(t, st, "same"), remoteA, remoteB)
	if err := os.Remove(a); err != nil {
		t.Fatal(err)
	}
	cfg.Folders[0].DeleteRemoved = true
	res, err := Run(ctx, cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Deleted != 1 || len(res.Errors) != 0 {
		t.Errorf("result = %+v, want 1 deleted and no errors", res)
	}
	if _, ok := st.Entries[a]; ok {
		t.Error("entry for a was kept")
	}
	if _, ok := st.Entries[b]; !ok {
		t.Error("entry for b was removed")
	}
	wantRemotes(t, whitelistEntry(t, st, "same"), remoteB)
	if _, ok := st.RemoteMD5[remoteA]; ok {
		t.Error("cached remote MD5 for a was kept")
	}
	if _, ok := st.RemoteMD5[remoteB]; !ok {
		t.Error("cached remote MD5 for b was removed")
	}
	if _, ok := cl.file(remoteB); !ok {
		t.Errorf("%s was deleted", remoteB)
	}
}

// TestDeleteRemovedLeavesChangedCloudCopy checks that a cloud copy another
// device changed, or one whose MD5 cannot be read, is not deleted: the entry
// stays and the run reports why.
func TestDeleteRemovedLeavesChangedCloudCopy(t *testing.T) {
	dir := t.TempDir()
	a := write(t, dir, "a.txt", "alpha")
	remote := "/备份/照片/a.txt"
	ctx := context.Background()
	base := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	cl := newFake()
	st := NewState()
	if _, err := Run(ctx, cl, base, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	entry, ok := st.Entries[a]
	if !ok {
		t.Fatalf("no entry for a: %+v", st.Entries)
	}
	if err := os.Remove(a); err != nil {
		t.Fatal(err)
	}
	flagged := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片", DeleteRemoved: true}}}

	// Another device replaced the cloud copy: a different MD5, so it must not
	// be deleted.
	cl.putFile(remote, "ALPHA")
	res, err := Run(ctx, cl, flagged, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Deleted != 0 {
		t.Errorf("Deleted = %d, want 0 for a changed cloud copy", res.Deleted)
	}
	if deleted := fakeDeleted(cl); len(deleted) != 0 {
		t.Errorf("deleted %v, want nothing", deleted)
	}
	if len(res.Errors) != 1 {
		t.Fatalf("errors = %v, want one for the changed cloud copy", res.Errors)
	}
	if e := res.Errors[0]; e.Local != a || e.Remote != remote || !strings.Contains(e.Err.Error(), "云端") {
		t.Errorf("error = %+v, want one naming %s and the changed cloud copy", e, remote)
	}
	if _, ok := st.Entries[a]; !ok {
		t.Error("entry for a was removed although the cloud copy was changed")
	}
	if got, ok := cl.file(remote); !ok || got != "ALPHA" {
		t.Errorf("netdisk copy = %q, %v, want the other device's copy kept", got, ok)
	}
	wantRemotes(t, whitelistEntry(t, st, "alpha"), remote)

	// Restore the cloud copy and let the listing report no MD5 at all: without
	// an MD5 the copy cannot be compared, so it must not be deleted either.
	cl.putFile(remote, "alpha")
	fakeDeleteReset(cl)
	res, err = Run(ctx, blankMD5Client{cl}, flagged, st, "", nil)
	if err != nil {
		t.Fatalf("third Run: %v", err)
	}
	if res.Deleted != 0 || len(fakeDeleted(cl)) != 0 {
		t.Errorf("result = %+v, deleted %v; a copy without MD5 must not be deleted", res, fakeDeleted(cl))
	}
	if len(res.Errors) != 1 || !strings.Contains(res.Errors[0].Err.Error(), "MD5") {
		t.Errorf("errors = %v, want one about the missing MD5", res.Errors)
	}
	if _, ok := st.Entries[a]; !ok {
		t.Error("entry for a was removed although the netdisk reported no MD5")
	}

	// An entry from before MD5 dedup has no MD5 of its own: also not deleted.
	old := cloneFullState(st)
	if entry.MD5 == "" {
		t.Fatal("the recorded entry has no MD5")
	}
	old.Entries[a] = Entry{Remote: remote, At: entry.At}
	fakeDeleteReset(cl)
	res, err = Run(ctx, cl, flagged, old, "", nil)
	if err != nil {
		t.Fatalf("fourth Run: %v", err)
	}
	if res.Deleted != 0 || len(fakeDeleted(cl)) != 0 {
		t.Errorf("result = %+v, deleted %v; an entry without MD5 must not be deleted", res, fakeDeleted(cl))
	}
	if len(res.Errors) != 1 || !strings.Contains(res.Errors[0].Err.Error(), "MD5") {
		t.Errorf("errors = %v, want one about the missing recorded MD5", res.Errors)
	}
	if _, ok := old.Entries[a]; !ok {
		t.Error("entry for a was removed although it had no MD5 to compare")
	}
}

// TestDeleteRemovedCloudCopyGone checks that a file whose netdisk copy is gone
// already needs no Delete call: the state is cleaned up and Deleted stays 0.
func TestDeleteRemovedCloudCopyGone(t *testing.T) {
	dir := t.TempDir()
	a := write(t, dir, "a.txt", "alpha")
	b := write(t, dir, "b.txt", "beta")
	remoteA := "/备份/照片/a.txt"
	remoteB := "/备份/照片/b.txt"
	ctx := context.Background()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片", DeleteRemoved: true}}}
	cl := newFake()
	st := NewState()
	if _, err := Run(ctx, cl, cfg, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	if err := os.Remove(a); err != nil {
		t.Fatal(err)
	}
	st.Decisions[a] = Decision{Remote: remoteA}
	fakeRemoveRemote(cl, remoteA)

	res, err := Run(ctx, cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Deleted != 0 || len(res.Errors) != 0 {
		t.Errorf("result = %+v, want nothing deleted and no errors", res)
	}
	if deleted := fakeDeleted(cl); len(deleted) != 0 {
		t.Errorf("deleted %v although the cloud copy was gone already", deleted)
	}
	if _, ok := st.Entries[a]; ok {
		t.Error("entry for a was kept after its cloud copy was found gone")
	}
	if _, ok := st.Decisions[a]; ok {
		t.Error("decision for a was kept")
	}
	if _, ok := st.RemoteMD5[remoteA]; ok {
		t.Error("cached remote MD5 for a was kept")
	}
	if _, ok := st.Whitelist[md5Hex([]byte("alpha"))]; ok {
		t.Error("whitelist still lists the content of a")
	}
	if _, ok := st.Entries[b]; !ok {
		t.Error("entry for b was removed")
	}
	if got, ok := cl.file(remoteB); !ok || got != "beta" {
		t.Errorf("netdisk b.txt = %q, %v, want it kept", got, ok)
	}
	wantRemotes(t, whitelistEntry(t, st, "beta"), remoteB)
}

// TestDeleteRemovedEncrypted checks a .gpg folder: a cloud copy whose reported
// modification time is not later than the upload is deleted, while one
// modified after it is not.
func TestDeleteRemovedEncrypted(t *testing.T) {
	dir := t.TempDir()
	local := write(t, dir, "a.txt", "hello")
	remote := "/备份/照片/a.txt.gpg"
	ciphertext := "ENCRYPTED:pw:hello"
	ctx := context.Background()
	base := Config{
		Dest:          "/备份",
		Folders:       []Folder{{Local: dir, Remote: "照片"}},
		Encrypt:       true,
		EncryptStream: markerEncrypt,
	}
	cl := newFake()
	st := NewState()
	if _, err := Run(ctx, cl, base, st, "pw", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	entry, ok := st.Entries[local]
	if !ok || entry.Remote != remote || entry.At.IsZero() {
		t.Fatalf("entry = %+v, %v; want the encrypted upload recorded with its time", entry, ok)
	}
	if got, ok := cl.file(remote); !ok || got != ciphertext {
		t.Fatalf("%s = %q, %v; the first run should have uploaded it", remote, got, ok)
	}
	if err := os.Remove(local); err != nil {
		t.Fatal(err)
	}
	cfg := base
	cfg.Folders = []Folder{{Local: dir, Remote: "照片", DeleteRemoved: true}}

	// A .gpg copy written after this app's upload is somebody else's: kept and
	// reported.
	newer := time.Unix(entry.At.Unix()+5, 0)
	cl.putFileAt(remote, "ENCRYPTED:pw:theirs", time.Time{}, newer)
	res, err := Run(ctx, cl, cfg, st, "pw", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Deleted != 0 || len(fakeDeleted(cl)) != 0 {
		t.Errorf("result = %+v, deleted %v; a newer .gpg copy must not be deleted", res, fakeDeleted(cl))
	}
	if len(res.Errors) != 1 || !strings.Contains(res.Errors[0].Err.Error(), "加密") {
		t.Errorf("errors = %v, want one about the newer encrypted copy", res.Errors)
	}
	if _, ok := st.Entries[local]; !ok {
		t.Error("entry for a was removed although the .gpg copy was newer")
	}
	if got, ok := cl.file(remote); !ok || got != "ENCRYPTED:pw:theirs" {
		t.Errorf("netdisk copy = %q, %v, want the other device's copy kept", got, ok)
	}

	// A .gpg copy whose time is the upload's is still this app's upload and is
	// deleted.
	cl.putFileAt(remote, ciphertext, time.Time{}, time.Unix(entry.At.Unix(), 0))
	fakeDeleteReset(cl)
	res, err = Run(ctx, cl, cfg, st, "pw", nil)
	if err != nil {
		t.Fatalf("third Run: %v", err)
	}
	if res.Deleted != 1 || len(res.Errors) != 0 {
		t.Errorf("result = %+v, want 1 deleted and no errors", res)
	}
	if deleted := fakeDeleted(cl); len(deleted) != 1 || deleted[0] != remote {
		t.Errorf("deleted %v, want [%s]", deleted, remote)
	}
	if _, ok := cl.file(remote); ok {
		t.Errorf("%s is still on the netdisk", remote)
	}
	if _, ok := st.Entries[local]; ok {
		t.Error("entry for a was kept after its cloud copy was deleted")
	}
	if _, ok := st.Whitelist[md5Hex([]byte("hello"))]; ok {
		t.Error("whitelist still lists the content of a")
	}
}

// TestDeleteRemovedNeedsDeleter checks that a client without Delete reports one
// error per folder that had something to delete, and leaves its state and the
// netdisk copies alone.
func TestDeleteRemovedNeedsDeleter(t *testing.T) {
	dir := t.TempDir()
	other := t.TempDir()
	a := write(t, dir, "a.txt", "alpha")
	c := write(t, other, "c.txt", "gamma")
	remoteA := "/备份/照片/a.txt"
	remoteC := "/备份/文档/c.txt"
	ctx := context.Background()
	cfg := Config{Dest: "/备份", Folders: []Folder{
		{Local: dir, Remote: "照片", DeleteRemoved: true},
		{Local: other, Remote: "文档", DeleteRemoved: true},
	}}
	cl := newFake()
	st := NewState()
	if _, err := Run(ctx, cl, cfg, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	if err := os.Remove(a); err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(c); err != nil {
		t.Fatal(err)
	}

	// A client that only implements the engine's Client interface: the fake's
	// Delete is hidden.
	res, err := Run(ctx, plainClient{inner: cl}, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Deleted != 0 {
		t.Errorf("Deleted = %d, want 0", res.Deleted)
	}
	if deleted := fakeDeleted(cl); len(deleted) != 0 {
		t.Errorf("the fake's Delete was called: %v", deleted)
	}
	if len(res.Errors) != 2 {
		t.Fatalf("errors = %v, want one per folder", res.Errors)
	}
	for _, e := range res.Errors {
		if !strings.Contains(e.Err.Error(), "当前客户端不支持删除云端文件") {
			t.Errorf("error = %v, want the unsupported-client message", e.Err)
		}
		if e.Local != dir && e.Local != other {
			t.Errorf("error local = %q, want one of the two folders", e.Local)
		}
	}
	for _, local := range []string{a, c} {
		if _, ok := st.Entries[local]; !ok {
			t.Errorf("entry for %s was removed without deleting its cloud copy", local)
		}
	}
	if _, ok := st.RemoteMD5[remoteA]; !ok {
		t.Error("cached remote MD5 for a was removed")
	}
	if _, ok := st.Whitelist[md5Hex([]byte("alpha"))]; !ok {
		t.Error("whitelist reference to a was removed")
	}
	for _, remote := range []string{remoteA, remoteC} {
		if _, ok := cl.file(remote); !ok {
			t.Errorf("%s is gone from the netdisk", remote)
		}
	}
}

// TestDeleteRemovedFailureKeepsEntriesForRetry checks that a failed netdisk
// delete is reported and leaves the state as it was, so the next run tries
// again.
func TestDeleteRemovedFailureKeepsEntriesForRetry(t *testing.T) {
	dir := t.TempDir()
	a := write(t, dir, "a.txt", "alpha")
	remote := "/备份/照片/a.txt"
	ctx := context.Background()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片", DeleteRemoved: true}}}
	cl := newFake()
	st := NewState()
	if _, err := Run(ctx, cl, cfg, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	if err := os.Remove(a); err != nil {
		t.Fatal(err)
	}
	fakeDeleteFail(cl, errors.New("boom"))
	res, err := Run(ctx, cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Deleted != 0 {
		t.Errorf("Deleted = %d, want 0 after a failed delete", res.Deleted)
	}
	if len(res.Errors) != 1 || !strings.Contains(res.Errors[0].Err.Error(), "boom") {
		t.Errorf("errors = %v, want the delete failure", res.Errors)
	}
	if _, ok := st.Entries[a]; !ok {
		t.Error("entry for a was removed although the delete failed")
	}
	if _, ok := st.RemoteMD5[remote]; !ok {
		t.Error("cached remote MD5 for a was removed although the delete failed")
	}
	if got, ok := cl.file(remote); !ok || got != "alpha" {
		t.Errorf("netdisk copy = %q, %v, want it kept after the failed delete", got, ok)
	}
	wantRemotes(t, whitelistEntry(t, st, "alpha"), remote)

	// With the netdisk working again, the next run deletes it.
	fakeDeleteReset(cl)
	res, err = Run(ctx, cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("third Run: %v", err)
	}
	if res.Deleted != 1 || len(res.Errors) != 0 {
		t.Errorf("third result = %+v, want 1 deleted and no errors", res)
	}
	if _, ok := st.Entries[a]; ok {
		t.Error("entry for a was kept after the retry deleted the copy")
	}
}

// TestRemovableMismatch checks the cloud comparison behind DeleteRemoved,
// including an entry whose netdisk name is a .gpg one in a folder that no
// longer encrypts: the rule follows the entry's remote, not the folder.
func TestRemovableMismatch(t *testing.T) {
	at := time.Unix(1700000000, 0)
	entry := func(remote, md5 string, at time.Time) Entry {
		return Entry{Remote: remote, MD5: md5, At: at}
	}
	cases := []struct {
		name  string
		entry Entry
		meta  remoteMeta
		ok    bool
	}{
		{"plain matching md5", entry("/备份/照片/a.txt", "sum", at), remoteMeta{md5: "sum", size: 3}, true},
		{"plain changed md5", entry("/备份/照片/a.txt", "sum", at), remoteMeta{md5: "other", size: 3}, false},
		{"plain cloud md5 missing", entry("/备份/照片/a.txt", "sum", at), remoteMeta{size: 3}, false},
		{"plain entry md5 missing", entry("/备份/照片/a.txt", "", at), remoteMeta{md5: "sum", size: 3}, false},
		{"gpg at upload time", entry("/备份/照片/a.txt.gpg", "sum", at), remoteMeta{md5: "cipher", size: 9, mtime: at.Unix()}, true},
		{"gpg within clock slack", entry("/备份/照片/a.txt.gpg", "sum", at), remoteMeta{md5: "cipher", size: 9, mtime: at.Unix() + 2}, true},
		{"gpg newer than upload", entry("/备份/照片/a.txt.gpg", "sum", at), remoteMeta{md5: "cipher", size: 9, mtime: at.Unix() + 3}, false},
		{"gpg unknown time", entry("/备份/照片/a.txt.gpg", "sum", at), remoteMeta{size: 9}, true},
		{"gpg empty copy", entry("/备份/照片/a.txt.gpg", "sum", at), remoteMeta{size: 0, mtime: at.Unix()}, false},
		{"gpg entry without upload time", entry("/备份/照片/a.txt.gpg", "sum", time.Time{}), remoteMeta{size: 9, mtime: at.Unix()}, false},
	}
	for _, c := range cases {
		why := removableMismatch(c.entry, c.meta)
		if got := why == ""; got != c.ok {
			t.Errorf("%s: removableMismatch(%+v, %+v) = %q, want removable %v", c.name, c.entry, c.meta, why, c.ok)
		}
	}
}

// TestStateRemoveWhitelistRemote checks that removing a deleted netdisk path
// keeps the other paths of a content sorted and unique, drops a content left
// with none, and ignores an empty path.
func TestStateRemoveWhitelistRemote(t *testing.T) {
	st := NewState()
	a, b, c := "/备份/A/a.txt", "/备份/B/b.txt", "/备份/C/c.txt"
	now := time.Now()
	st.AddWhitelist("sum1", c, 1, whitelistSourceUpload, now)
	st.AddWhitelist("sum1", a, 1, whitelistSourceUpload, now)
	st.AddWhitelist("sum1", b, 1, whitelistSourceUpload, now)
	st.AddWhitelist("sum2", a, 1, whitelistSourceUpload, now)
	st.AddWhitelist("sum2", b, 1, whitelistSourceUpload, now)

	st.RemoveWhitelistRemote(a)
	wantRemotes(t, st.Whitelist["sum1"], b, c)
	wantRemotes(t, st.Whitelist["sum2"], b)
	if st.whitelistCovers("sum1", a) || !st.whitelistCovers("sum1", b) {
		t.Errorf("whitelist coverage after remove = %+v", st.Whitelist)
	}
	// Removing an unknown or empty path changes nothing.
	st.RemoveWhitelistRemote("")
	st.RemoveWhitelistRemote("/备份/Z/z.txt")
	wantRemotes(t, st.Whitelist["sum1"], b, c)
	// Removing the last path drops the whole content entry.
	st.RemoveWhitelistRemote(b)
	st.RemoveWhitelistRemote(c)
	if _, ok := st.Whitelist["sum1"]; ok {
		t.Errorf("sum1 still in whitelist after its last path was removed: %+v", st.Whitelist["sum1"])
	}
	if _, ok := st.Whitelist["sum2"]; ok {
		t.Errorf("sum2 still in whitelist after its last path was removed: %+v", st.Whitelist["sum2"])
	}
	var nilState *State
	nilState.RemoveWhitelistRemote(a) // must not panic
}

// TestFolderDeleteRemovedJSON checks the JSON name of Folder.DeleteRemoved and
// that an unset flag is left out, so older clients see no change.
func TestFolderDeleteRemovedJSON(t *testing.T) {
	off, err := json.Marshal(Folder{Local: "/sdcard/照片"})
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	if strings.Contains(string(off), "delete_removed") {
		t.Errorf("Folder JSON without the flag = %s, want no delete_removed key", off)
	}
	on, err := json.Marshal(Folder{Local: "/sdcard/照片", DeleteRemoved: true})
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	if !strings.Contains(string(on), `"delete_removed":true`) {
		t.Errorf("Folder JSON with the flag = %s, want delete_removed true", on)
	}
	var back Folder
	if err := json.Unmarshal([]byte(`{"local":"/sdcard/照片","remote":"照片","delete_removed":true}`), &back); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if !back.DeleteRemoved || back.Local != "/sdcard/照片" || back.Remote != "照片" {
		t.Errorf("Folder = %+v, want delete_removed true", back)
	}
}
