package backup

import (
	"context"
	"crypto/md5"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"sync"
	"testing"
	"time"
)

// fakeClient is an in-memory netdisk that records what the engine does.
type fakeClient struct {
	mu sync.Mutex
	// tree holds every directory and file of the fake netdisk by full path;
	// "/" is always a directory.
	tree map[string]remoteNode

	lists   []string
	mkdirs  []string
	uploads []uploadCall

	failList   map[string]error
	failMkdir  map[string]error
	failUpload map[string]error

	// onStart, when set, runs as each upload starts, with the context the
	// engine passed.
	onStart func(ctx context.Context, remote string)
	// hold, when set, makes uploads wait for it to be closed (or the context
	// to be canceled), so a test can let several run at once.
	hold chan struct{}
	// gates, when set for a netdisk path, holds the uploads of that path until
	// the channel is closed (or the context is canceled), so that a test can
	// keep one file's upload in flight while the others go on. It is looked up
	// as each upload begins, so a test may set one before the run starts.
	gates map[string]chan struct{}

	inFlight    int
	maxInFlight int
}

type remoteNode struct {
	isDir bool
	data  []byte
	// ctime and mtime are the times the fake netdisk reports for a file, in
	// Unix seconds, zero when a test did not set them.
	ctime int64
	mtime int64
}

type uploadCall struct {
	local  string
	remote string
	size   int64 // of the data uploaded, set once read
	failed bool
}

func newFake() *fakeClient {
	return &fakeClient{
		tree:       map[string]remoteNode{"/": {isDir: true}},
		failList:   map[string]error{},
		failMkdir:  map[string]error{},
		failUpload: map[string]error{},
		gates:      map[string]chan struct{}{},
	}
}

// putDir makes the netdisk directory p (and its parents).
func (f *fakeClient) putDir(p string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.putDirLocked(p)
}

func (f *fakeClient) putDirLocked(p string) {
	if p == "" || p == "/" {
		return
	}
	parent := path.Dir(p)
	if parent != "/" {
		f.putDirLocked(parent)
	}
	if n, ok := f.tree[p]; ok && !n.isDir {
		panic("fakeClient: " + p + " is a file")
	}
	f.tree[p] = remoteNode{isDir: true}
}

// putFile makes a netdisk file, for a destination that exists already.
func (f *fakeClient) putFile(p, content string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.putDirLocked(path.Dir(p))
	f.tree[p] = remoteNode{data: []byte(content)}
}

// putFileAt makes a netdisk file with the creation and modification times the
// netdisk reports for it; a zero time is reported as none.
func (f *fakeClient) putFileAt(p, content string, created, modified time.Time) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.putDirLocked(path.Dir(p))
	f.tree[p] = remoteNode{data: []byte(content), ctime: unixSec(created), mtime: unixSec(modified)}
}

// unixSec is a time as the netdisk reports it: Unix seconds, zero for none.
func unixSec(t time.Time) int64 {
	if t.IsZero() {
		return 0
	}
	return t.Unix()
}

// file returns the content of a netdisk file.
func (f *fakeClient) file(p string) (string, bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	n, ok := f.tree[p]
	return string(n.data), ok && !n.isDir
}

// isDir says whether a netdisk path is a directory.
func (f *fakeClient) isDir(p string) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	n, ok := f.tree[p]
	return ok && n.isDir
}

// reset forgets the calls of earlier runs but keeps the tree.
func (f *fakeClient) reset() {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.lists = nil
	f.mkdirs = nil
	f.uploads = nil
	f.inFlight = 0
	f.maxInFlight = 0
}

// calls returns copies of what the engine did so far.
func (f *fakeClient) calls() (lists, mkdirs []string, uploads []uploadCall) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]string(nil), f.lists...), append([]string(nil), f.mkdirs...), append([]uploadCall(nil), f.uploads...)
}

// concurrency returns the uploads in flight and the most that ever were.
func (f *fakeClient) concurrency() (inFlight, maxInFlight int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.inFlight, f.maxInFlight
}

// uploadedRemotes returns the netdisk paths the engine uploaded to, in the
// order the uploads started.
func (f *fakeClient) uploadedRemotes() []string {
	_, _, uploads := f.calls()
	out := make([]string, len(uploads))
	for i, u := range uploads {
		out[i] = u.remote
	}
	return out
}

func (f *fakeClient) List(ctx context.Context, dir string) ([]RemoteFile, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	f.lists = append(f.lists, dir)
	if err := f.failList[dir]; err != nil {
		return nil, err
	}
	n, ok := f.tree[dir]
	if !ok || !n.isDir {
		return nil, fmt.Errorf("fake netdisk: %q is not a directory", dir)
	}
	var out []RemoteFile
	for p, node := range f.tree {
		if p != "/" && path.Dir(p) == dir {
			rf := RemoteFile{Name: path.Base(p), Size: int64(len(node.data)), IsDir: node.isDir}
			if !node.isDir {
				rf.MD5 = md5Hex(node.data)
				rf.CTime, rf.MTime = node.ctime, node.mtime
			}
			out = append(out, rf)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return out, nil
}

// md5Hex is the lowercase hex MD5 of data, the netdisk's MD5 of a file.
func md5Hex(data []byte) string {
	sum := md5.Sum(data)
	return hex.EncodeToString(sum[:])
}

func (f *fakeClient) Mkdir(ctx context.Context, dir string) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	if err := f.failMkdir[dir]; err != nil {
		return err
	}
	if dir == "" || dir == "/" {
		return fmt.Errorf("fake netdisk: cannot mkdir %q", dir)
	}
	if n, ok := f.tree[dir]; ok {
		if n.isDir {
			return fmt.Errorf("fake netdisk: %q is there already", dir)
		}
		return fmt.Errorf("fake netdisk: %q is a file", dir)
	}
	parent := path.Dir(dir)
	if n, ok := f.tree[parent]; !ok || !n.isDir {
		return fmt.Errorf("fake netdisk: parent of %q is missing", dir)
	}
	f.tree[dir] = remoteNode{isDir: true}
	f.mkdirs = append(f.mkdirs, dir)
	return nil
}

func (f *fakeClient) Upload(ctx context.Context, local, remote string, progress func(done, total int64)) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	f.mu.Lock()
	idx := len(f.uploads)
	f.uploads = append(f.uploads, uploadCall{local: local, remote: remote})
	f.inFlight++
	if f.inFlight > f.maxInFlight {
		f.maxInFlight = f.inFlight
	}
	hold, hook, fail := f.hold, f.onStart, f.failUpload[remote]
	gate := f.gates[remote]
	parentOK := f.tree[path.Dir(remote)].isDir
	f.mu.Unlock()
	defer func() {
		f.mu.Lock()
		f.inFlight--
		f.mu.Unlock()
	}()

	if hook != nil {
		hook(ctx, remote)
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	if !parentOK {
		return fmt.Errorf("fake netdisk: parent of %q is missing", remote)
	}
	if gate != nil {
		select {
		case <-gate:
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	if hold != nil {
		select {
		case <-hold:
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	data, err := os.ReadFile(local)
	if err != nil {
		return err
	}
	if progress != nil {
		progress(int64(len(data)), int64(len(data)))
	}
	f.mu.Lock()
	f.uploads[idx].size = int64(len(data))
	if fail != nil {
		f.uploads[idx].failed = true
	}
	f.mu.Unlock()
	if fail != nil {
		return fail
	}
	f.mu.Lock()
	f.tree[remote] = remoteNode{data: data}
	f.mu.Unlock()
	return nil
}

// reportLog collects the progress reports of a run.
type reportLog struct {
	mu     sync.Mutex
	events []Progress
}

func (l *reportLog) add(p Progress) {
	l.mu.Lock()
	l.events = append(l.events, p)
	l.mu.Unlock()
}

func (l *reportLog) all() []Progress {
	l.mu.Lock()
	defer l.mu.Unlock()
	return append([]Progress(nil), l.events...)
}

// files returns the events of one file, in order.
func (l *reportLog) files(file string) []Progress {
	var out []Progress
	for _, e := range l.all() {
		if e.File == file {
			out = append(out, e)
		}
	}
	return out
}

// starts returns the events that start a file's upload: Done 0 with a positive
// total. A file's hash report looks the same, so the phase tells them apart.
func (l *reportLog) starts() []Progress {
	var out []Progress
	for _, e := range l.all() {
		if e.Done == 0 && e.Total > 0 && (e.Phase == "" || e.Phase == phaseUpload) {
			out = append(out, e)
		}
	}
	return out
}

// write makes a local file, and the directories above it.
func write(t *testing.T, dir, name, content string) string {
	t.Helper()
	p := filepath.Join(dir, filepath.FromSlash(name))
	if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(p, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	return p
}

// rewrite changes a local file's content and sets its modification time
// explicitly, so that a test knows whether it changed.
func rewrite(t *testing.T, p, content string, mtime time.Time) {
	t.Helper()
	if err := os.WriteFile(p, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Chtimes(p, mtime, mtime); err != nil {
		t.Fatal(err)
	}
}

// waitFor waits for a condition, failing the test if it takes too long.
func waitFor(t *testing.T, what string, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		if cond() {
			return
		}
		time.Sleep(time.Millisecond)
	}
	t.Fatalf("timed out waiting for %s", what)
}

// tempLeftovers lists the engine's staging files left in os.TempDir().
func tempLeftovers(t *testing.T) []string {
	t.Helper()
	entries, err := os.ReadDir(os.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	var out []string
	for _, e := range entries {
		if strings.HasPrefix(e.Name(), TempPrefix) {
			out = append(out, filepath.Join(os.TempDir(), e.Name()))
		}
	}
	return out
}

// TestFirstRun checks that a first run uploads the whole tree, makes the
// netdisk folders, and reports progress for every file.
func TestFirstRun(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "hello")
	write(t, dir, "sub/b.txt", "world!")

	cl := newFake()
	log := &reportLog{}
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir}}}
	res, err := Run(context.Background(), cl, cfg, NewState(), "", log.add)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Folders != 1 || res.Uploaded != 2 || res.Skipped != 0 || res.Failed != 0 {
		t.Fatalf("result = %+v, want 1 folder, 2 uploaded", res)
	}
	if res.Bytes != int64(len("hello")+len("world!")) {
		t.Errorf("Bytes = %d, want %d", res.Bytes, len("hello")+len("world!"))
	}
	if len(res.Errors) != 0 {
		t.Errorf("errors = %v, want none", res.Errors)
	}
	folder := filepath.Base(dir) // the default remote name
	for name, want := range map[string]string{
		"a.txt":     "hello",
		"sub/b.txt": "world!",
	} {
		remote := path.Join("/备份", folder, name)
		if got, ok := cl.file(remote); !ok || got != want {
			t.Errorf("%s = %q, %v; want %q", remote, got, ok, want)
		}
	}
	_, mkdirs, _ := cl.calls()
	want := []string{"/备份", path.Join("/备份", folder), path.Join("/备份", folder, "sub")}
	if strings.Join(mkdirs, ",") != strings.Join(want, ",") {
		t.Errorf("mkdirs = %v, want %v", mkdirs, want)
	}

	for _, name := range []string{"a.txt", "sub/b.txt"} {
		events := log.files(name)
		if len(events) < 2 {
			t.Errorf("%s: %d progress events, want a start and an end", name, len(events))
			continue
		}
		if events[0].Done != 0 || events[0].Total == 0 {
			t.Errorf("%s: first event = %+v, want the start", name, events[0])
		}
		last := events[len(events)-1]
		if last.Done != last.Total || last.Done == 0 {
			t.Errorf("%s: last event = %+v, want the end", name, last)
		}
		if last.Folder != dir || last.Remote != path.Join("/备份", folder, name) {
			t.Errorf("%s: event = %+v, want folder %q", name, last, dir)
		}
		if last.Encrypted {
			t.Errorf("%s: event says encrypted, but the run does not encrypt", name)
		}
	}
}

// TestSecondRunSkips checks that an unchanged second run skips everything and
// touches the netdisk not at all, with the state read back from its file.
func TestSecondRunSkips(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "hello")
	write(t, dir, "sub/b.txt", "world!")

	cl := newFake()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	ctx := context.Background()
	st := NewState()
	if _, err := Run(ctx, cl, cfg, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	statePath := filepath.Join(t.TempDir(), "state.json")
	if err := st.Save(statePath); err != nil {
		t.Fatalf("Save: %v", err)
	}
	loaded := LoadState(statePath)
	if len(loaded.Entries) != 2 {
		t.Fatalf("state has %d entries, want 2", len(loaded.Entries))
	}

	cl.reset()
	res, err := Run(ctx, cl, cfg, loaded, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 2 || res.Failed != 0 || res.Bytes != 0 {
		t.Errorf("result = %+v, want 2 skipped, nothing else", res)
	}
	// A run lists the backup tree to check the netdisk, but an unchanged second
	// run must not make or upload anything.
	lists, mkdirs, uploads := cl.calls()
	if len(mkdirs) != 0 || len(uploads) != 0 {
		t.Errorf("second run changed the netdisk: mkdirs %v, uploads %d", mkdirs, len(uploads))
	}
	for _, dir := range lists {
		if dir != "/备份/照片" && !strings.HasPrefix(dir, "/备份/照片/") {
			t.Errorf("second run listed %q, want only the backup tree", dir)
		}
	}
	if got, ok := cl.file("/备份/照片/a.txt"); !ok || got != "hello" {
		t.Errorf("a.txt = %q, %v; the first run's copy should still be there", got, ok)
	}
}

// TestChangedFileReuploaded checks that a file changed with its size kept is
// uploaded again, that a renamed file goes to a new, added remote path, and
// that nothing old is deleted.
func TestChangedFileReuploaded(t *testing.T) {
	dir := t.TempDir()
	a := write(t, dir, "a.txt", "hello")
	write(t, dir, "b.txt", "keep me")
	ctx := context.Background()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}

	cl := newFake()
	st := NewState()
	if _, err := Run(ctx, cl, cfg, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}

	rewrite(t, a, "HELLO", time.Now().Add(time.Hour)) // same size, other content
	cl.reset()
	res, err := Run(ctx, cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 1 || res.Skipped != 1 {
		t.Fatalf("result = %+v, want 1 uploaded, 1 skipped", res)
	}
	remotes := cl.uploadedRemotes()
	if len(remotes) != 1 || remotes[0] != "/备份/照片/a.txt" {
		t.Errorf("uploaded %v, want only a.txt", remotes)
	}
	if got, _ := cl.file("/备份/照片/a.txt"); got != "HELLO" {
		t.Errorf("a.txt = %q, want HELLO", got)
	}
	if got, _ := cl.file("/备份/照片/b.txt"); got != "keep me" {
		t.Errorf("b.txt = %q, want it untouched", got)
	}

	// A rename is a new local path, so a new remote path: the file is
	// uploaded again, and the copy under the old name is left alone.
	renamed := filepath.Join(dir, "renamed.txt")
	if err := os.Rename(a, renamed); err != nil {
		t.Fatal(err)
	}
	cl.reset()
	res, err = Run(ctx, cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("third Run: %v", err)
	}
	if res.Uploaded != 1 || res.Skipped != 1 {
		t.Fatalf("result = %+v, want 1 uploaded, 1 skipped", res)
	}
	if remotes := cl.uploadedRemotes(); len(remotes) != 1 || remotes[0] != "/备份/照片/renamed.txt" {
		t.Errorf("uploaded %v, want renamed.txt", remotes)
	}
	if got, ok := cl.file("/备份/照片/a.txt"); !ok || got != "HELLO" {
		t.Errorf("the old remote file was deleted or changed: %q, %v", got, ok)
	}
	if got, _ := cl.file("/备份/照片/renamed.txt"); got != "HELLO" {
		t.Errorf("renamed.txt = %q, want HELLO", got)
	}
}

// TestNestedFolders checks that netdisk folders are made one level at a time,
// only where they are missing, and only for directories that hold files.
func TestNestedFolders(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "a")
	write(t, dir, "sub/b.txt", "b")
	write(t, dir, "sub/deep/c.txt", "c")
	if err := os.MkdirAll(filepath.Join(dir, "empty", "deeper"), 0o755); err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}

	cl := newFake()
	if _, err := Run(ctx, cl, cfg, NewState(), "", nil); err != nil {
		t.Fatalf("Run: %v", err)
	}
	_, mkdirs, _ := cl.calls()
	want := []string{"/备份", "/备份/照片", "/备份/照片/sub", "/备份/照片/sub/deep"}
	if strings.Join(mkdirs, ",") != strings.Join(want, ",") {
		t.Errorf("mkdirs = %v, want %v", mkdirs, want)
	}
	if cl.isDir("/备份/照片/empty") || cl.isDir("/备份/照片/empty/deeper") {
		t.Error("an empty local directory was mirrored, but nothing in it is to be uploaded")
	}

	cl.reset()
	if _, err := Run(ctx, cl, cfg, NewState(), "", nil); err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if _, mkdirs, _ := cl.calls(); len(mkdirs) != 0 {
		t.Errorf("mkdirs on a tree that exists = %v, want none", mkdirs)
	}

	// A folder that is there already is not made again.
	cl = newFake()
	cl.putDir("/备份/照片")
	dir2 := t.TempDir()
	write(t, dir2, "a.txt", "a")
	write(t, dir2, "sub/deep/c.txt", "c")
	cfg2 := Config{Dest: "/备份", Folders: []Folder{{Local: dir2, Remote: "照片"}}}
	if _, err := Run(ctx, cl, cfg2, NewState(), "", nil); err != nil {
		t.Fatalf("Run: %v", err)
	}
	_, mkdirs, _ = cl.calls()
	want = []string{"/备份/照片/sub", "/备份/照片/sub/deep"}
	if strings.Join(mkdirs, ",") != strings.Join(want, ",") {
		t.Errorf("mkdirs = %v, want %v", mkdirs, want)
	}
}

// TestExclusions checks that the default and configured names are skipped at
// any depth.
func TestExclusions(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "keep.txt", "keep")
	write(t, dir, ".git/config", "git")
	write(t, dir, "sub/node_modules/x.js", "nm")
	write(t, dir, ".cache/c", "cache")
	write(t, dir, "sub/.Trash/t", "trash")
	write(t, dir, "sub/.DS_Store", "ds")
	write(t, dir, "Thumbs.db", "thumbs")
	write(t, dir, "~$doc.docx", "lock")
	write(t, dir, "secret.log", "secret")

	cl := newFake()
	cfg := Config{
		Dest:    "/备份",
		Folders: []Folder{{Local: dir, Remote: "照片"}},
		Exclude: []string{"secret.log"},
	}
	res, err := Run(context.Background(), cl, cfg, NewState(), "", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 1 || res.Skipped != 0 || res.Failed != 0 {
		t.Errorf("result = %+v, want only keep.txt", res)
	}
	if remotes := cl.uploadedRemotes(); len(remotes) != 1 || remotes[0] != "/备份/照片/keep.txt" {
		t.Errorf("uploaded %v, want only keep.txt", remotes)
	}
}

// TestTrashArtifactsSkipped checks the recycled-media names of Android and the
// desktop trash: they are skipped silently, at any depth, so a backup neither
// uploads deleted photos nor fails on the provider's permission checks for
// them.
func TestTrashArtifactsSkipped(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "keep.txt", "keep")
	write(t, dir, ".trashed-1799061831-IMG20261205192343.heic", "deleted")
	write(t, dir, ".Trash/old.bin", "trash")
	write(t, dir, ".mediaTrash/x.jpg", "trash")
	write(t, dir, "sub/.trash-42-old.jpg", "trash")
	write(t, dir, "sub/.trashed-1-photo.jpg", "trash")
	write(t, dir, "sub/keep2.txt", "keep2")

	cl := newFake()
	log := &reportLog{}
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	res, err := Run(context.Background(), cl, cfg, NewState(), "", log.add)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 2 || res.Failed != 0 || len(res.Errors) != 0 {
		t.Fatalf("result = %+v, want only the two kept files and no errors", res)
	}
	got := cl.uploadedRemotes()
	sort.Strings(got)
	want := []string{"/备份/照片/keep.txt", "/备份/照片/sub/keep2.txt"}
	if fmt.Sprint(got) != fmt.Sprint(want) {
		t.Errorf("uploaded %v, want %v", got, want)
	}
	for _, e := range log.all() {
		if strings.Contains(e.File, "trash") || strings.Contains(e.File, "Trashed") {
			t.Errorf("progress reported a trash artifact: %+v", e)
		}
	}
}

// TestPerFolderEncryption checks that one run can mix folders that encrypt
// with folders that do not: the folder's own choice wins over Config.Encrypt,
// the progress events say which is which, and the state still skips both on
// the next run.
func TestPerFolderEncryption(t *testing.T) {
	plainDir := t.TempDir()
	write(t, plainDir, "a.txt", "hello")
	secretDir := t.TempDir()
	write(t, secretDir, "b.txt", "world!")
	no, yes := false, true

	cl := newFake()
	log := &reportLog{}
	cfg := Config{
		Dest: "/备份",
		Folders: []Folder{
			{Local: plainDir, Remote: "plain", Encrypt: &no},
			{Local: secretDir, Remote: "secret", Encrypt: &yes},
		},
		// The run-wide default is off; the secret folder switches it on for
		// itself.
		EncryptStream: markerEncrypt,
	}
	st := NewState()
	res, err := Run(context.Background(), cl, cfg, st, "pw", log.add)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 2 || res.Failed != 0 {
		t.Fatalf("result = %+v, want 2 uploaded", res)
	}
	if got, ok := cl.file("/备份/plain/a.txt"); !ok || got != "hello" {
		t.Errorf("/备份/plain/a.txt = %q, %v; want plain hello", got, ok)
	}
	if got, ok := cl.file("/备份/secret/b.txt.gpg"); !ok || got != "ENCRYPTED:pw:world!" {
		t.Errorf("/备份/secret/b.txt.gpg = %q, %v; want its encrypted content", got, ok)
	}
	if _, ok := cl.file("/备份/secret/b.txt"); ok {
		t.Error("the encrypted folder also uploaded a plain copy")
	}
	for _, e := range log.all() {
		switch {
		case strings.HasSuffix(e.File, "a.txt") && e.Encrypted:
			t.Errorf("plain file %q was reported encrypted", e.File)
		case strings.HasSuffix(e.File, "b.txt") && !e.Encrypted:
			t.Errorf("encrypted file %q was reported plain", e.File)
		}
	}

	cl.reset()
	res, err = Run(context.Background(), cl, cfg, st, "pw", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 2 {
		t.Errorf("second result = %+v, want 2 skipped", res)
	}
}

// TestPerFolderEncryptionGlobalDefault checks the two ways a folder can follow
// the run's Config.Encrypt default and the way it overrides it back to plain.
func TestPerFolderEncryptionGlobalDefault(t *testing.T) {
	inherited := t.TempDir()
	write(t, inherited, "a.txt", "a")
	plain := t.TempDir()
	write(t, plain, "b.txt", "b")
	no := false

	cl := newFake()
	cfg := Config{
		Dest: "/备份",
		Folders: []Folder{
			{Local: inherited, Remote: "inherited"},
			{Local: plain, Remote: "plain", Encrypt: &no},
		},
		Encrypt:       true,
		EncryptStream: markerEncrypt,
	}
	res, err := Run(context.Background(), cl, cfg, NewState(), "pw", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 2 {
		t.Fatalf("result = %+v, want 2 uploaded", res)
	}
	if _, ok := cl.file("/备份/inherited/a.txt.gpg"); !ok {
		t.Error("a folder without its own choice did not follow Config.Encrypt")
	}
	if got, ok := cl.file("/备份/plain/b.txt"); !ok || got != "b" {
		t.Errorf("/备份/plain/b.txt = %q, %v; want the plain override", got, ok)
	}
}

// TestEncryptionSkippedWhenNoFolderEncrypts checks that a run whose every
// folder opts out needs no passphrase at all, even with Config.Encrypt on.
func TestEncryptionSkippedWhenNoFolderEncrypts(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "a")
	no := false
	cl := newFake()
	cfg := Config{
		Dest:          "/备份",
		Folders:       []Folder{{Local: dir, Remote: "照片", Encrypt: &no}},
		Encrypt:       true,
		EncryptStream: markerEncrypt,
	}
	res, err := Run(context.Background(), cl, cfg, NewState(), "", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 1 {
		t.Fatalf("result = %+v, want the plain file uploaded", res)
	}
	if got, ok := cl.file("/备份/照片/a.txt"); !ok || got != "a" {
		t.Errorf("/备份/照片/a.txt = %q, %v; want plain a", got, ok)
	}
}

// TestFolderEncryptionNeedsPassphrase checks the other direction: a folder
// that opts into encryption while the run default is off still cannot run
// without a passphrase.
func TestFolderEncryptionNeedsPassphrase(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "a")
	yes := true
	cl := newFake()
	cfg := Config{
		Dest:          "/备份",
		Folders:       []Folder{{Local: dir, Remote: "照片", Encrypt: &yes}},
		EncryptStream: markerEncrypt,
	}
	if _, err := Run(context.Background(), cl, cfg, NewState(), "", nil); err == nil {
		t.Fatal("a folder that encrypts ran without a passphrase")
	}
	if remotes := cl.uploadedRemotes(); len(remotes) != 0 {
		t.Errorf("uploaded %v before the passphrase check", remotes)
	}
}

// markerEncrypt is a fake EncryptStream: it writes a marker, then the source.
func markerEncrypt(dst io.Writer, src io.Reader, passphrase string) error {
	if _, err := io.WriteString(dst, "ENCRYPTED:"+passphrase+":"); err != nil {
		return err
	}
	_, err := io.Copy(dst, src)
	return err
}

// TestEncryption checks that encrypted uploads carry the encrypted bytes to a
// ".gpg" name, and that the staging files are unique, in os.TempDir, and
// removed afterwards.
func TestEncryption(t *testing.T) {
	before := tempLeftovers(t)
	dir := t.TempDir()
	write(t, dir, "a.txt", "hello")
	write(t, dir, "b.txt", "world!")

	cl := newFake()
	maxTemp := 0
	var tempMu sync.Mutex
	cl.onStart = func(ctx context.Context, remote string) {
		leftovers := tempLeftovers(t)
		tempMu.Lock()
		if len(leftovers) > maxTemp {
			maxTemp = len(leftovers)
		}
		tempMu.Unlock()
	}
	log := &reportLog{}
	cfg := Config{
		Dest:          "/备份",
		Folders:       []Folder{{Local: dir, Remote: "照片"}},
		Encrypt:       true,
		EncryptStream: markerEncrypt,
		Parallel:      2,
	}
	st := NewState()
	res, err := Run(context.Background(), cl, cfg, st, "pw", log.add)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 2 || res.Failed != 0 {
		t.Fatalf("result = %+v, want 2 uploaded", res)
	}

	_, _, uploads := cl.calls()
	if len(uploads) != 2 {
		t.Fatalf("%d uploads, want 2", len(uploads))
	}
	temps := map[string]bool{}
	for _, u := range uploads {
		if !strings.HasSuffix(u.remote, ".gpg") {
			t.Errorf("%s does not end with .gpg", u.remote)
		}
		if filepath.Dir(u.local) != filepath.Clean(os.TempDir()) {
			t.Errorf("staging file %q is not in %q", u.local, os.TempDir())
		}
		if temps[u.local] {
			t.Errorf("staging file %q was used twice", u.local)
		}
		temps[u.local] = true
		if _, err := os.Stat(u.local); !errors.Is(err, os.ErrNotExist) {
			t.Errorf("staging file %q was not removed: %v", u.local, err)
		}
	}
	want := map[string]string{
		"/备份/照片/a.txt.gpg": "ENCRYPTED:pw:hello",
		"/备份/照片/b.txt.gpg": "ENCRYPTED:pw:world!",
	}
	for remote, content := range want {
		if got, ok := cl.file(remote); !ok || got != content {
			t.Errorf("%s = %q, %v; want %q", remote, got, ok, content)
		}
	}
	if maxTemp > cfg.Parallel {
		t.Errorf("%d staging files existed at once, more than Parallel %d", maxTemp, cfg.Parallel)
	}
	for _, e := range log.all() {
		if e.File == "" {
			continue // the run's own phases name no file
		}
		if !e.Encrypted {
			t.Errorf("progress %+v says not encrypted, but the run encrypts", e)
		}
	}
	if len(tempLeftovers(t)) != len(before) {
		t.Errorf("staging files were left behind: before %v, after %v", before, tempLeftovers(t))
	}
	// The state records the .gpg name, so the next run skips the files.
	if got := st.Entries[filepath.Join(dir, "a.txt")].Remote; got != "/备份/照片/a.txt.gpg" {
		t.Errorf("state remote = %q, want the .gpg name", got)
	}
	cl.reset()
	res, err = Run(context.Background(), cl, cfg, st, "pw", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 2 {
		t.Errorf("second result = %+v, want 2 skipped", res)
	}
}

// TestEncryptionTempRemovedOnFailure checks that a failed encrypted upload
// keeps its staging file for a resume, that the file is retried next run, and
// that the staging file goes away once that upload succeeds.
func TestEncryptionTempRemovedOnFailure(t *testing.T) {
	before := tempLeftovers(t)
	t.Cleanup(func() {
		keep := map[string]bool{}
		for _, p := range before {
			keep[p] = true
		}
		for _, p := range tempLeftovers(t) {
			if !keep[p] {
				os.Remove(p)
			}
		}
	})
	dir := t.TempDir()
	write(t, dir, "a.txt", "hello")
	remote := "/备份/照片/a.txt.gpg"

	cl := newFake()
	cl.failUpload[remote] = errors.New("netdisk refused")
	cfg := Config{
		Dest:          "/备份",
		Folders:       []Folder{{Local: dir, Remote: "照片"}},
		Encrypt:       true,
		EncryptStream: markerEncrypt,
	}
	st := NewState()
	res, err := Run(context.Background(), cl, cfg, st, "pw", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Failed != 1 || res.Uploaded != 0 || len(res.Errors) != 1 {
		t.Fatalf("result = %+v, want one failure", res)
	}
	_, _, uploads := cl.calls()
	if len(uploads) != 1 {
		t.Fatalf("%d uploads, want 1", len(uploads))
	}
	if _, err := os.Stat(uploads[0].local); err != nil {
		t.Errorf("staging file %q was removed after the failure: %v", uploads[0].local, err)
	}
	if _, ok := st.Entries[filepath.Join(dir, "a.txt")]; ok {
		t.Error("a failed file was recorded in the state, so the next run would skip it")
	}

	// The next run retries it.
	cl.failUpload = map[string]error{}
	cl.reset()
	if _, err := Run(context.Background(), cl, cfg, st, "pw", nil); err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if got, ok := cl.file(remote); !ok || !strings.HasPrefix(got, "ENCRYPTED:pw:") {
		t.Errorf("%s = %q, %v; want the retried file", remote, got, ok)
	}
	if len(tempLeftovers(t)) != len(before) {
		t.Errorf("staging files were left behind: before %v, after %v", before, tempLeftovers(t))
	}
}

// TestCancel checks that canceling the context stops the run promptly and
// returns context.Canceled, keeping the files done before.
func TestCancel(t *testing.T) {
	dir := t.TempDir()
	for _, name := range []string{"a.txt", "b.txt", "c.txt", "d.txt", "e.txt"} {
		write(t, dir, name, "content of "+name)
	}
	cl := newFake()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	cl.onStart = func(ctx context.Context, remote string) {
		cancel()
	}
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}, Parallel: 1}
	start := time.Now()
	res, err := Run(ctx, cl, cfg, NewState(), "", nil)
	if !errors.Is(err, context.Canceled) {
		t.Fatalf("err = %v, want context.Canceled", err)
	}
	if d := time.Since(start); d > 5*time.Second {
		t.Errorf("cancellation took %v", d)
	}
	if res.Uploaded != 0 || res.Failed != 0 {
		t.Errorf("result = %+v, want nothing uploaded and no failure", res)
	}
	if got := len(cl.uploadedRemotes()); got != 1 {
		t.Errorf("%d uploads started after the cancel, want 1", got)
	}
}

// TestUploadFailureContinues checks that one failed file neither stops the
// others nor is recorded in the state, and that the next run retries it.
func TestUploadFailureContinues(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "a")
	write(t, dir, "b.txt", "b")
	write(t, dir, "c.txt", "c")
	remoteB := "/备份/照片/b.txt"

	cl := newFake()
	cl.failUpload[remoteB] = errors.New("netdisk refused")
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	st := NewState()
	res, err := Run(context.Background(), cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 2 || res.Failed != 1 || res.Skipped != 0 {
		t.Fatalf("result = %+v, want 2 uploaded and 1 failed", res)
	}
	if len(res.Errors) != 1 || res.Errors[0].Local != filepath.Join(dir, "b.txt") || res.Errors[0].Remote != remoteB {
		t.Errorf("errors = %+v, want one for b.txt", res.Errors)
	}
	if _, ok := st.Entries[filepath.Join(dir, "b.txt")]; ok {
		t.Error("the failed file was recorded in the state")
	}
	for _, name := range []string{"a.txt", "c.txt"} {
		if _, ok := cl.file("/备份/照片/" + name); !ok {
			t.Errorf("%s was not uploaded", name)
		}
	}

	cl.failUpload = map[string]error{}
	cl.reset()
	res, err = Run(context.Background(), cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 1 || res.Skipped != 2 || res.Failed != 0 {
		t.Errorf("second result = %+v, want 1 uploaded and 2 skipped", res)
	}
	if remotes := cl.uploadedRemotes(); len(remotes) != 1 || remotes[0] != remoteB {
		t.Errorf("second run uploaded %v, want only b.txt", remotes)
	}
	if got, ok := cl.file(remoteB); !ok || got != "b" {
		t.Errorf("b.txt = %q, %v; want it uploaded on the retry", got, ok)
	}
}

// TestMkdirFailureContinues checks that a folder that cannot be made is
// collected once and counts its files as failed, without stopping the rest.
func TestMkdirFailureContinues(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "a")
	write(t, dir, "sub/b.txt", "b")
	write(t, dir, "sub/c.txt", "c")
	badDir := "/备份/照片/sub"

	cl := newFake()
	cl.failMkdir[badDir] = errors.New("netdisk refused")
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	st := NewState()
	res, err := Run(context.Background(), cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 1 || res.Failed != 2 {
		t.Fatalf("result = %+v, want 1 uploaded and 2 failed", res)
	}
	if len(res.Errors) != 1 || res.Errors[0].Remote != badDir {
		t.Errorf("errors = %+v, want one for %s", res.Errors, badDir)
	}
	if _, ok := cl.file("/备份/照片/a.txt"); !ok {
		t.Error("a.txt was not uploaded")
	}

	cl.failMkdir = map[string]error{}
	cl.reset()
	res, err = Run(context.Background(), cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 2 || res.Failed != 0 {
		t.Errorf("second result = %+v, want the two files under sub uploaded", res)
	}
}

// TestDeterministicOrder checks that the files are handed out in path order,
// whatever the parallel setting is.
func TestDeterministicOrder(t *testing.T) {
	dir := t.TempDir()
	names := []string{"b.txt", "a.txt", "d/c.txt", "d/a.txt", "z.txt", "e/f/g.txt"}
	for _, name := range names {
		write(t, dir, name, name)
	}
	want := []string{
		"/备份/照片/a.txt",
		"/备份/照片/b.txt",
		"/备份/照片/d/a.txt",
		"/备份/照片/d/c.txt",
		"/备份/照片/e/f/g.txt",
		"/备份/照片/z.txt",
	}
	var orders [][]string
	for _, parallel := range []int{1, 3, 4} {
		cl := newFake()
		log := &reportLog{}
		cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}, Parallel: parallel}
		if _, err := Run(context.Background(), cl, cfg, NewState(), "", log.add); err != nil {
			t.Fatalf("Run: %v", err)
		}
		var order []string
		for _, e := range log.starts() {
			order = append(order, e.Remote)
		}
		if strings.Join(order, ",") != strings.Join(want, ",") {
			t.Errorf("parallel %d: upload start order = %v, want %v", parallel, order, want)
		}
		uploaded := cl.uploadedRemotes()
		sort.Strings(uploaded)
		sorted := append([]string(nil), want...)
		sort.Strings(sorted)
		if strings.Join(uploaded, ",") != strings.Join(sorted, ",") {
			t.Errorf("parallel %d: uploaded %v, want %v", parallel, uploaded, sorted)
		}
		orders = append(orders, order)
	}
	for i := 1; i < len(orders); i++ {
		if strings.Join(orders[i], ",") != strings.Join(orders[0], ",") {
			t.Errorf("order depends on Parallel: %v vs %v", orders[0], orders[i])
		}
	}
}

// TestParallelLimit checks that at most Parallel uploads run at once, that a
// zero Parallel means DefaultParallel, and that a huge one is capped.
func TestParallelLimit(t *testing.T) {
	cases := []struct {
		parallel int
		want     int
	}{
		{parallel: 1, want: 1},
		{parallel: 3, want: 3},
		{parallel: 0, want: DefaultParallel},
		{parallel: 99, want: MaxParallel},
	}
	for _, tc := range cases {
		t.Run(fmt.Sprintf("parallel=%d", tc.parallel), func(t *testing.T) {
			dir := t.TempDir()
			// Enough files for the raised cap: with fewer than MaxParallel files
			// the run can never reach the cap it is tested against.
			n := MaxParallel + 2
			for i := 0; i < n; i++ {
				write(t, dir, fmt.Sprintf("f%d.txt", i), "content")
			}
			cl := newFake()
			cl.hold = make(chan struct{})
			cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}, Parallel: tc.parallel}
			done := make(chan error, 1)
			go func() {
				_, err := Run(context.Background(), cl, cfg, NewState(), "", nil)
				done <- err
			}()
			waitFor(t, fmt.Sprintf("%d uploads in flight", tc.want), func() bool {
				_, max := cl.concurrency()
				return max >= tc.want
			})
			time.Sleep(30 * time.Millisecond) // let a worker too many start, if the cap were wrong
			close(cl.hold)
			if err := <-done; err != nil {
				t.Fatalf("Run: %v", err)
			}
			_, max := cl.concurrency()
			if max != tc.want {
				t.Errorf("%d uploads ran at once, want %d", max, tc.want)
			}
			if got := len(cl.uploadedRemotes()); got != n {
				t.Errorf("%d files uploaded, want %d", got, n)
			}
		})
	}
}

// TestStateRoundTrip checks the state file: where it goes, its mode, and what
// loading it back gives, including the files it tolerates being wrong.
func TestStateRoundTrip(t *testing.T) {
	dir := t.TempDir()
	when := time.Now().Round(0)

	st := NewState()
	if st.Version != StateVersion || st.Entries == nil {
		t.Fatalf("new state = %+v", st)
	}
	p := filepath.Join(dir, "profile", "backup-state.json") // the directory is made
	st.Entries["/home/me/照片/a.jpg"] = Entry{Size: 42, ModNano: 1234, Remote: "/备份/照片/a.jpg", At: when}
	if err := st.Save(p); err != nil {
		t.Fatalf("Save: %v", err)
	}
	info, err := os.Stat(p)
	if err != nil {
		t.Fatalf("Stat: %v", err)
	}
	if perm := info.Mode().Perm(); perm != 0o600 {
		t.Errorf("mode = %o, want 600", perm)
	}
	loaded := LoadState(p)
	if loaded.Version != StateVersion || len(loaded.Entries) != 1 {
		t.Fatalf("loaded = %+v", loaded)
	}
	got, ok := loaded.Entries["/home/me/照片/a.jpg"]
	if !ok || got.Size != 42 || got.ModNano != 1234 || got.Remote != "/备份/照片/a.jpg" || !got.At.Equal(when) {
		t.Errorf("entry = %+v, %v", got, ok)
	}

	// Saving again replaces the file, keeping one entry.
	st.Entries["/home/me/照片/b.jpg"] = Entry{Size: 1}
	if err := st.Save(p); err != nil {
		t.Fatalf("second Save: %v", err)
	}
	if got := len(LoadState(p).Entries); got != 2 {
		t.Errorf("%d entries after the second save, want 2", got)
	}
	if leftovers, _ := filepath.Glob(filepath.Join(filepath.Dir(p), ".backup-state-*")); len(leftovers) != 0 {
		t.Errorf("temporary state files were left behind: %v", leftovers)
	}

	if got := LoadState(filepath.Join(dir, "nothing-here.json")); got.Version != StateVersion || len(got.Entries) != 0 {
		t.Errorf("missing file loaded as %+v, want an empty state", got)
	}
	corrupt := filepath.Join(dir, "corrupt.json")
	if err := os.WriteFile(corrupt, []byte("{not json"), 0o600); err != nil {
		t.Fatal(err)
	}
	if got := LoadState(corrupt); got.Version != StateVersion || len(got.Entries) != 0 {
		t.Errorf("corrupt file loaded as %+v, want an empty state", got)
	}
	old := filepath.Join(dir, "old.json")
	if err := os.WriteFile(old, []byte(`{"version":0,"entries":{"/a":{"size":1}}}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if got := LoadState(old); len(got.Entries) != 0 {
		t.Errorf("state of another version loaded as %+v, want an empty state", got)
	}

	var nilState *State
	if err := nilState.Save(filepath.Join(dir, "x.json")); err == nil {
		t.Error("saving a nil state succeeded, want an error")
	}
	if err := st.Save(""); err == nil {
		t.Error("saving to an empty path succeeded, want an error")
	}
}

// TestRunErrors checks the errors a run refuses to start with.
func TestRunErrors(t *testing.T) {
	ctx := context.Background()
	cl := newFake()
	if _, err := Run(ctx, nil, Config{Dest: "/备份"}, NewState(), "", nil); err == nil {
		t.Error("a run without a client succeeded")
	}
	if _, err := Run(ctx, cl, Config{Dest: "  "}, NewState(), "", nil); err == nil {
		t.Error("a run without a destination succeeded")
	}
	// A passphrase is needed to encrypt, and nothing is uploaded without one.
	dir := t.TempDir()
	write(t, dir, "a.txt", "a")
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}, Encrypt: true}
	var calls int
	cfg.EncryptStream = func(dst io.Writer, src io.Reader, passphrase string) error {
		calls++
		_, err := io.Copy(dst, src)
		return err
	}
	if _, err := Run(ctx, cl, cfg, NewState(), "", nil); err == nil {
		t.Error("encryption without a passphrase succeeded")
	}
	if calls != 0 {
		t.Errorf("%d encryption calls without a passphrase, want none", calls)
	}
}

// TestEmptyAndMissingFolders checks that a folder with nothing in it makes no
// netdisk folder and uploads nothing, and that a missing one is an error of
// its own without aborting the other folders.
func TestEmptyAndMissingFolders(t *testing.T) {
	empty := t.TempDir()
	good := t.TempDir()
	write(t, good, "a.txt", "a")
	missing := filepath.Join(t.TempDir(), "gone")

	cl := newFake()
	cfg := Config{Dest: "备份", Folders: []Folder{
		{Local: empty, Remote: "空"},
		{Local: missing, Remote: "丢失"},
		{Local: good, Remote: "照片"},
	}}
	res, err := Run(context.Background(), cl, cfg, NewState(), "", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Folders != 3 || res.Uploaded != 1 || res.Skipped != 0 {
		t.Errorf("result = %+v, want 3 folders and 1 uploaded", res)
	}
	if len(res.Errors) != 1 || res.Errors[0].Local != missing {
		t.Errorf("errors = %+v, want one for the missing folder", res.Errors)
	}
	if cl.isDir("/备份/空") {
		t.Error("an empty folder was mirrored to the netdisk")
	}
	if got, ok := cl.file("/备份/照片/a.txt"); !ok || got != "a" {
		t.Errorf("a.txt = %q, %v; the destination without a leading slash should work", got, ok)
	}
}

// TestNoDeletes checks that the engine never deletes anything, locally or on
// the netdisk, even when local files go away.
func TestNoDeletes(t *testing.T) {
	dir := t.TempDir()
	a := write(t, dir, "a.txt", "a")
	write(t, dir, "b.txt", "b")
	ctx := context.Background()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	cl := newFake()
	st := NewState()
	if _, err := Run(ctx, cl, cfg, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	// Remove a local file and a whole directory, then run again.
	if err := os.Remove(a); err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(filepath.Join(dir, "b.txt")); err != nil {
		t.Fatal(err)
	}
	cl.reset()
	res, err := Run(ctx, cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 0 || len(res.Errors) != 0 {
		t.Errorf("result = %+v, want nothing to do", res)
	}
	for _, name := range []string{"a.txt", "b.txt"} {
		if _, ok := cl.file("/备份/照片/" + name); !ok {
			t.Errorf("%s was deleted from the netdisk, but nothing may be deleted", name)
		}
	}
}

// TestBytesCountSealedFile checks that the bytes counted are the local file's,
// not the encrypted copy's.
func TestBytesCountSealedFile(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "hello")
	cl := newFake()
	cfg := Config{
		Dest:          "/备份",
		Folders:       []Folder{{Local: dir, Remote: "照片"}},
		Encrypt:       true,
		EncryptStream: markerEncrypt,
	}
	res, err := Run(context.Background(), cl, cfg, NewState(), "pw", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Bytes != int64(len("hello")) {
		t.Errorf("Bytes = %d, want the local size %d", res.Bytes, len("hello"))
	}
}

// TestFileErrorText checks that a FileError says what failed where.
func TestFileErrorText(t *testing.T) {
	e := FileError{Local: "/l/a.txt", Remote: "/r/a.txt", Err: errors.New("boom")}
	if got := e.Error(); !strings.Contains(got, "/l/a.txt") || !strings.Contains(got, "/r/a.txt") || !strings.Contains(got, "boom") {
		t.Errorf("Error() = %q, want the paths and the cause", got)
	}
	if !errors.Is(e, e.Err) {
		t.Error("a FileError does not unwrap to its cause")
	}
	if got := (FileError{Local: "/l/a.txt", Err: errors.New("boom")}).Error(); !strings.Contains(got, "/l/a.txt") {
		t.Errorf("Error() without a remote = %q", got)
	}
}

// TestNilEntriesState checks that a state made by hand, with no entries map,
// works: it is a full run, and the entries it records fill the map.
func TestNilEntriesState(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "a")
	cl := newFake()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	st := &State{Version: StateVersion}
	if _, err := Run(context.Background(), cl, cfg, st, "", nil); err != nil {
		t.Fatalf("Run: %v", err)
	}
	if len(st.Entries) != 1 {
		t.Errorf("%d entries recorded, want 1", len(st.Entries))
	}
}

// TestDefaultExcludes checks that the defaults the settings page shows are the
// names the run skips.
func TestDefaultExcludes(t *testing.T) {
	got := DefaultExcludes()
	want := []string{".git", "node_modules", ".cache", ".Trash", ".DS_Store", "Thumbs.db"}
	if strings.Join(got, ",") != strings.Join(want, ",") {
		t.Errorf("DefaultExcludes() = %v, want %v", got, want)
	}
	got[0] = "changed"
	if DefaultExcludes()[0] != ".git" {
		t.Error("DefaultExcludes() returns a slice the caller can change under it")
	}
}

// TestTouchSameContentSkipsMD5 checks that a file whose mtime changed but whose
// content did not is skipped by MD5 on the second run, without an upload.
func TestTouchSameContentSkipsMD5(t *testing.T) {
	dir := t.TempDir()
	a := write(t, dir, "a.txt", "hello")
	write(t, dir, "b.txt", "world!")
	ctx := context.Background()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}

	cl := newFake()
	st := NewState()
	if _, err := Run(ctx, cl, cfg, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	// Same content, new mtime: the fast path no longer applies, MD5 must.
	later := time.Now().Add(2 * time.Hour)
	if err := os.Chtimes(a, later, later); err != nil {
		t.Fatal(err)
	}
	cl.reset()
	res, err := Run(ctx, cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 2 || res.Failed != 0 {
		t.Errorf("result = %+v, want 2 skipped after a touch", res)
	}
	if ups := cl.uploadedRemotes(); len(ups) != 0 {
		t.Errorf("uploaded %v, want nothing on a touch", ups)
	}
}

// TestSameSizeChangedContentReuploadsMD5 checks that a file of the same size
// but other content is uploaded even though its state entry exists.
func TestSameSizeChangedContentReuploadsMD5(t *testing.T) {
	dir := t.TempDir()
	a := write(t, dir, "a.txt", "hello")
	write(t, dir, "b.txt", "world!")
	ctx := context.Background()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}

	cl := newFake()
	st := NewState()
	if _, err := Run(ctx, cl, cfg, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	rewrite(t, a, "HELLO", time.Now().Add(time.Hour)) // same length
	cl.reset()
	res, err := Run(ctx, cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 1 || res.Skipped != 1 {
		t.Fatalf("result = %+v, want 1 uploaded, 1 skipped", res)
	}
	if ups := cl.uploadedRemotes(); len(ups) != 1 || ups[0] != "/备份/照片/a.txt" {
		t.Errorf("uploaded %v, want only a.txt", ups)
	}
	if got, _ := cl.file("/备份/照片/a.txt"); got != "HELLO" {
		t.Errorf("a.txt = %q, want HELLO", got)
	}
}

// TestEncryptedMD5Dedupe checks that an encrypted run skips a touched file with
// the same plaintext, and uploads it again once the plaintext changes.
func TestEncryptedMD5Dedupe(t *testing.T) {
	dir := t.TempDir()
	a := write(t, dir, "a.txt", "hello")
	ctx := context.Background()
	cfg := Config{
		Dest:          "/备份",
		Folders:       []Folder{{Local: dir, Remote: "照片"}},
		Encrypt:       true,
		EncryptStream: markerEncrypt,
	}
	remote := "/备份/照片/a.txt.gpg"

	cl := newFake()
	st := NewState()
	if _, err := Run(ctx, cl, cfg, st, "pw", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}

	// Same plaintext, new mtime: skipped by the plaintext MD5.
	later := time.Now().Add(2 * time.Hour)
	if err := os.Chtimes(a, later, later); err != nil {
		t.Fatal(err)
	}
	cl.reset()
	res, err := Run(ctx, cl, cfg, st, "pw", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 1 {
		t.Fatalf("second result = %+v, want 1 skipped", res)
	}

	// Other plaintext with a new mtime: uploaded again.
	rewrite(t, a, "HELLO", time.Now().Add(3*time.Hour))
	cl.reset()
	res, err = Run(ctx, cl, cfg, st, "pw", nil)
	if err != nil {
		t.Fatalf("third Run: %v", err)
	}
	if res.Uploaded != 1 || res.Skipped != 0 {
		t.Fatalf("third result = %+v, want 1 uploaded", res)
	}
	if ups := cl.uploadedRemotes(); len(ups) != 1 || ups[0] != remote {
		t.Errorf("uploaded %v, want %s", ups, remote)
	}
	if got, _ := cl.file(remote); got != "ENCRYPTED:pw:HELLO" {
		t.Errorf("%s = %q, want the new plaintext", remote, got)
	}
}

// TestRemoteMD5PersistedAndRefreshed checks that the remote MD5 cache survives
// the state file and is refreshed when the netdisk changes from elsewhere.
func TestRemoteMD5PersistedAndRefreshed(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "hello")
	ctx := context.Background()
	remote := "/备份/照片/a.txt"
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}

	cl := newFake()
	st := NewState()
	if _, err := Run(ctx, cl, cfg, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	if got := st.RemoteMD5[remote]; got != md5Hex([]byte("hello")) {
		t.Fatalf("RemoteMD5[%s] = %q after upload, want %q", remote, got, md5Hex([]byte("hello")))
	}

	// The cache round-trips through the state file.
	statePath := filepath.Join(t.TempDir(), "backup-state.json")
	if err := st.Save(statePath); err != nil {
		t.Fatalf("Save: %v", err)
	}
	loaded := LoadState(statePath)
	if got := loaded.RemoteMD5[remote]; got != md5Hex([]byte("hello")) {
		t.Fatalf("loaded RemoteMD5[%s] = %q, want it persisted", remote, got)
	}

	// Another device overwrote a.txt and added a file this run does not know.
	// The overwritten copy is somebody else's, so the run asks before replacing
	// it; this test is about the cache, so it says yes.
	cl.putFile(remote, "HELLO") // same size, other MD5
	cl.putFile("/备份/照片/other.txt", "from another device")
	cl.reset()
	cfg.ResolveConflicts = func(ctx context.Context, conflicts []Conflict) ([]Action, error) {
		got := make([]Action, len(conflicts))
		for i := range got {
			got[i] = Overwrite
		}
		return got, nil
	}
	res, err := Run(ctx, cl, cfg, loaded, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	// The local copy of a.txt is restored, and the added remote file shows up
	// in the refreshed cache.
	if res.Uploaded != 1 {
		t.Errorf("result = %+v, want a.txt uploaded back", res)
	}
	if res.Conflicts != 1 || res.ConflictSkipped != 0 {
		t.Errorf("result = %+v, want the overwritten copy counted as one conflict", res)
	}
	if got, _ := cl.file(remote); got != "hello" {
		t.Errorf("%s = %q, want the local plaintext restored", remote, got)
	}
	if got := loaded.RemoteMD5[remote]; got != md5Hex([]byte("hello")) {
		t.Errorf("RemoteMD5[%s] = %q, want it refreshed to the uploaded MD5", remote, got)
	}
	if _, ok := loaded.RemoteMD5["/备份/照片/other.txt"]; !ok {
		t.Errorf("RemoteMD5 was not refreshed with the file from another device: %v", loaded.RemoteMD5)
	}
}

// TestOldStateWithoutMD5Backfilled checks that a version-1 state written before
// MD5 dedup loads, is skipped by content on the next run, and gains the MD5.
func TestOldStateWithoutMD5Backfilled(t *testing.T) {
	dir := t.TempDir()
	p := write(t, dir, "a.txt", "hello")
	info, err := os.Stat(p)
	if err != nil {
		t.Fatal(err)
	}
	remote := "/备份/照片/a.txt"
	statePath := filepath.Join(t.TempDir(), "backup-state.json")
	old := fmt.Sprintf(`{"version":1,"entries":{%q:{"size":%d,"mod_nano":%d,"remote":%q,"at":"2026-01-01T00:00:00Z"}}}`,
		p, info.Size(), info.ModTime().UnixNano(), remote)
	if err := os.WriteFile(statePath, []byte(old), 0o600); err != nil {
		t.Fatal(err)
	}
	st := LoadState(statePath)
	if len(st.Entries) != 1 {
		t.Fatalf("old state loaded with %d entries, want 1", len(st.Entries))
	}
	if e := st.Entries[p]; e.MD5 != "" {
		t.Fatalf("old entry has MD5 %q, want it empty", e.MD5)
	}

	// The netdisk already has the same content.
	cl := newFake()
	cl.putFile(remote, "hello")
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	res, err := Run(context.Background(), cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 1 {
		t.Fatalf("result = %+v, want 1 skipped", res)
	}
	if ups := cl.uploadedRemotes(); len(ups) != 0 {
		t.Errorf("uploaded %v, want nothing for the file already on the netdisk", ups)
	}
	if got := st.Entries[p].MD5; got != md5Hex([]byte("hello")) {
		t.Errorf("entry MD5 = %q after the run, want it backfilled", got)
	}
}

// TestOldStateWithoutMD5EditIsNoConflict checks that a state written before MD5
// dedup does not turn an edit of the user's own file into a conflict: an entry
// without an MD5 that is for the same netdisk path still says this app uploaded
// the file, so the edited local file replaces that copy without asking. The
// other way round, the conflict question would come up on every run and its
// default answer (skip) would block the edit, remembering the skip.
func TestOldStateWithoutMD5EditIsNoConflict(t *testing.T) {
	dir := t.TempDir()
	local := write(t, dir, "a.txt", "hello")
	remote := "/备份/照片/a.txt"
	ctx := context.Background()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}

	cl := newFake()
	st := NewState()
	if _, err := Run(ctx, cl, cfg, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	entry, ok := st.Entries[local]
	if !ok || entry.MD5 == "" || entry.Remote != remote {
		t.Fatalf("entry = %+v, %v; the first run should have recorded the upload", entry, ok)
	}
	// Rewrite the entry as a state written before MD5 dedup: same upload, no MD5.
	entry.MD5 = ""
	st.Entries[local] = entry
	if got, ok := cl.file(remote); !ok || got != "hello" {
		t.Fatalf("%s = %q, %v; want this app's own upload there", remote, got, ok)
	}

	// The user edits the file: the cloud copy is still this app's own upload,
	// so the file is uploaded over it without putting a question to the caller.
	rewrite(t, local, "hello, edited by the user", time.Now().Add(time.Hour))
	asked := &askLog{answer: func(Conflict) Action { return Skip }}
	cfg.ResolveConflicts = asked.resolve
	cl.reset()
	res, err := Run(ctx, cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	asked.none(t)
	if res.Conflicts != 0 || res.ConflictSkipped != 0 {
		t.Errorf("result = %+v, want no conflict for this app's own upload", res)
	}
	if res.Uploaded != 1 || res.Skipped != 0 || res.Failed != 0 {
		t.Errorf("result = %+v, want the edited file uploaded", res)
	}
	if ups := cl.uploadedRemotes(); len(ups) != 1 || ups[0] != remote {
		t.Errorf("uploaded %v, want only %s", ups, remote)
	}
	if got, _ := cl.file(remote); got != "hello, edited by the user" {
		t.Errorf("%s = %q, want the edited local content", remote, got)
	}
	if len(st.Decisions) != 0 {
		t.Errorf("decisions = %v, want none: no conflict was asked about", st.Decisions)
	}
}

// askLog is a Config.ResolveConflicts for a test: it records what the run put to
// it, and answers with answer, or with nothing asked for when answer is nil
// (Overwrite), every conflict answered with Overwrite.
type askLog struct {
	answer func(Conflict) Action
	// before, when set, runs inside the call, so a test can check the netdisk
	// is still untouched while the caller is deciding.
	before func()
	// err, when set, is what the resolver returns instead of decisions.
	err error
	// actions, when set, is returned as it is, for a wrong length or a value
	// other than Overwrite, Skip and SkipUnremembered.
	actions []Action

	calls [][]Conflict
}

func (a *askLog) resolve(_ context.Context, conflicts []Conflict) ([]Action, error) {
	a.calls = append(a.calls, append([]Conflict(nil), conflicts...))
	if a.before != nil {
		a.before()
	}
	if a.err != nil {
		return nil, a.err
	}
	if a.actions != nil {
		return a.actions, nil
	}
	out := make([]Action, len(conflicts))
	for i, c := range conflicts {
		if a.answer != nil {
			out[i] = a.answer(c)
		}
	}
	return out, nil
}

// asked returns the conflicts of the run's one call, failing the test when the
// resolver was called another number of times.
func (a *askLog) asked(t *testing.T) []Conflict {
	t.Helper()
	if len(a.calls) != 1 {
		t.Fatalf("the resolver was called %d times, want once", len(a.calls))
	}
	return a.calls[0]
}

// none fails the test when the resolver was called at all.
func (a *askLog) none(t *testing.T) {
	t.Helper()
	if len(a.calls) != 0 {
		t.Fatalf("the resolver was called %d times, want never", len(a.calls))
	}
}

// conflictFixture is one local file whose netdisk target holds somebody else's
// copy, ready for a run that has to ask about it.
type conflictFixture struct {
	dir    string
	local  string
	remote string
	// created and modified are the times the fake netdisk reports for the
	// remote copy; whole seconds, as the netdisk has them.
	created  time.Time
	modified time.Time
	cl       *fakeClient
	cfg      Config
	st       *State
}

func newConflictFixture(t *testing.T) *conflictFixture {
	t.Helper()
	dir := t.TempDir()
	f := &conflictFixture{
		dir:      dir,
		local:    write(t, dir, "a.txt", "hello"),
		remote:   "/备份/照片/a.txt",
		created:  time.Date(2025, 3, 4, 5, 6, 7, 0, time.UTC),
		modified: time.Date(2026, 5, 6, 7, 8, 9, 0, time.UTC),
		cl:       newFake(),
		st:       NewState(),
	}
	f.cl.putFileAt(f.remote, "from another device", f.created, f.modified)
	f.cfg = Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	return f
}

// TestConflictCollectedAndOverwritten checks that a netdisk copy somebody else
// wrote is reported with both sides described, that all of them are collected
// across folders before anything is uploaded, and that an overwrite replaces
// them.
func TestConflictCollectedAndOverwritten(t *testing.T) {
	dirA := t.TempDir()
	dirB := t.TempDir()
	localA := write(t, dirA, "a.txt", "hello")
	localB := write(t, dirB, "b/c.txt", "ccc")
	infoA, err := os.Stat(localA)
	if err != nil {
		t.Fatal(err)
	}
	created := time.Date(2025, 3, 4, 5, 6, 7, 0, time.UTC)
	modified := time.Date(2026, 5, 6, 7, 8, 9, 0, time.UTC)
	remoteA, remoteB := "/备份/一/a.txt", "/备份/二/b/c.txt"

	cl := newFake()
	cl.putFileAt(remoteA, "theirs", created, modified)
	cl.putFileAt(remoteB, "theirs too", created, modified)
	// A file with nothing on the netdisk is uploaded without a question.
	write(t, dirA, "plain.txt", "plain")

	asked := &askLog{answer: func(Conflict) Action { return Overwrite }}
	asked.before = func() {
		// The walk must be done and nothing written yet: overwriting the first
		// folder's copy while the caller is still deciding about the second
		// would make a cancelled run half done.
		if ups := cl.uploadedRemotes(); len(ups) != 0 {
			t.Errorf("the run uploaded %v while the conflicts were being resolved", ups)
		}
		if _, mkdirs, _ := cl.calls(); len(mkdirs) != 0 {
			t.Errorf("the run made netdisk folders %v while the conflicts were being resolved", mkdirs)
		}
	}
	cfg := Config{
		Dest: "/备份",
		Folders: []Folder{
			{Local: dirA, Remote: "一"},
			{Local: dirB, Remote: "二"},
		},
		ResolveConflicts: asked.resolve,
	}
	st := NewState()
	res, err := Run(context.Background(), cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	conflicts := asked.asked(t)
	if len(conflicts) != 2 {
		t.Fatalf("%d conflicts, want 2: %+v", len(conflicts), conflicts)
	}

	a := conflicts[0]
	if a.Folder != dirA || a.Local != localA || a.Rel != "a.txt" || a.Remote != remoteA {
		t.Errorf("first conflict = %+v, want %s -> %s", a, localA, remoteA)
	}
	if a.LocalSize != int64(len("hello")) || a.LocalMD5 != md5Hex([]byte("hello")) {
		t.Errorf("local side = size %d, MD5 %q; want %d and %q", a.LocalSize, a.LocalMD5, len("hello"), md5Hex([]byte("hello")))
	}
	if !a.LocalModTime.Equal(infoA.ModTime()) {
		t.Errorf("LocalModTime = %v, want %v", a.LocalModTime, infoA.ModTime())
	}
	if a.LocalCreated.After(time.Now().Add(time.Minute)) {
		t.Errorf("LocalCreated = %v, in the future", a.LocalCreated)
	}
	if a.RemoteSize != int64(len("theirs")) || a.RemoteMD5 != md5Hex([]byte("theirs")) {
		t.Errorf("remote side = size %d, MD5 %q; want %d and %q", a.RemoteSize, a.RemoteMD5, len("theirs"), md5Hex([]byte("theirs")))
	}
	if !a.RemoteModTime.Equal(modified) || !a.RemoteCreated.Equal(created) {
		t.Errorf("remote times = created %v, modified %v; want %v and %v", a.RemoteCreated, a.RemoteModTime, created, modified)
	}
	if a.Encrypted {
		t.Error("the conflict says encrypted, but the run does not encrypt")
	}

	b := conflicts[1]
	if b.Folder != dirB || b.Local != localB || b.Rel != "b/c.txt" || b.Remote != remoteB {
		t.Errorf("second conflict = %+v, want %s -> %s", b, localB, remoteB)
	}

	if res.Conflicts != 2 || res.ConflictSkipped != 0 {
		t.Errorf("result = %+v, want 2 conflicts and none skipped", res)
	}
	if res.Folders != 2 || res.Uploaded != 3 || res.Skipped != 0 || res.Failed != 0 {
		t.Errorf("result = %+v, want 2 folders and 3 files uploaded", res)
	}
	for remote, want := range map[string]string{remoteA: "hello", remoteB: "ccc"} {
		if got, ok := cl.file(remote); !ok || got != want {
			t.Errorf("%s = %q, %v; want the local content %q", remote, got, ok, want)
		}
	}
	if len(st.Decisions) != 0 {
		t.Errorf("decisions = %v, want none after overwriting", st.Decisions)
	}
}

// TestConflictSkipIsRemembered checks that a skip leaves the netdisk copy
// alone, is counted as a conflict and as skipped, and is written to the state
// so that the next run does not ask again.
func TestConflictSkipIsRemembered(t *testing.T) {
	f := newConflictFixture(t)
	asked := &askLog{answer: func(Conflict) Action { return Skip }}
	f.cfg.ResolveConflicts = asked.resolve
	res, err := Run(context.Background(), f.cl, f.cfg, f.st, "", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	asked.asked(t)
	if res.Uploaded != 0 || res.Skipped != 1 || res.Failed != 0 {
		t.Errorf("result = %+v, want the file skipped", res)
	}
	if res.Conflicts != 1 || res.ConflictSkipped != 1 {
		t.Errorf("result = %+v, want 1 conflict, 1 conflict skipped", res)
	}
	if ups := f.cl.uploadedRemotes(); len(ups) != 0 {
		t.Errorf("uploaded %v, want nothing for a skipped conflict", ups)
	}
	if got, ok := f.cl.file(f.remote); !ok || got != "from another device" {
		t.Errorf("%s = %q, %v; a skip must leave the netdisk copy alone", f.remote, got, ok)
	}
	d, ok := f.st.Decisions[f.local]
	if !ok {
		t.Fatalf("no decision recorded for %s: %v", f.local, f.st.Decisions)
	}
	if d.Remote != f.remote || d.LocalMD5 != md5Hex([]byte("hello")) || d.RemoteMD5 != md5Hex([]byte("from another device")) {
		t.Errorf("decision = %+v, want the conflict as it was", d)
	}
	if d.RemoteSize != int64(len("from another device")) || d.RemoteMTime != f.modified.Unix() {
		t.Errorf("decision = %+v, want the netdisk size %d and time %v", d, len("from another device"), f.modified)
	}
	if d.Encrypted {
		t.Error("the decision says encrypted, but the run does not encrypt")
	}
	if d.At.IsZero() {
		t.Error("the decision has no time")
	}

	// The same conflict again: no question, and the counters say so.
	f.cl.reset()
	again := &askLog{answer: func(Conflict) Action { return Overwrite }}
	f.cfg.ResolveConflicts = again.resolve
	res, err = Run(context.Background(), f.cl, f.cfg, f.st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	again.none(t)
	if res.Uploaded != 0 || res.Skipped != 1 || res.Conflicts != 1 || res.ConflictSkipped != 1 {
		t.Errorf("second result = %+v, want the remembered conflict skipped silently", res)
	}
	if _, mkdirs, _ := f.cl.calls(); len(mkdirs) != 0 {
		t.Errorf("the second run made netdisk folders %v, want none", mkdirs)
	}
	if got, _ := f.cl.file(f.remote); got != "from another device" {
		t.Errorf("%s = %q, want the netdisk copy untouched", f.remote, got)
	}
}

// TestConflictSkipUnrememberedIsNotRemembered checks the manual-run answer used
// when the UI cannot ask: the conflict is skipped for this run, but nothing is
// written to the state, so the next run asks again.
func TestConflictSkipUnrememberedIsNotRemembered(t *testing.T) {
	f := newConflictFixture(t)
	asked := &askLog{answer: func(Conflict) Action { return SkipUnremembered }}
	f.cfg.ResolveConflicts = asked.resolve
	res, err := Run(context.Background(), f.cl, f.cfg, f.st, "", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	asked.asked(t)
	if res.Uploaded != 0 || res.Skipped != 1 || res.Failed != 0 {
		t.Errorf("result = %+v, want the file skipped", res)
	}
	if res.Conflicts != 1 || res.ConflictSkipped != 1 {
		t.Errorf("result = %+v, want 1 conflict, 1 conflict skipped", res)
	}
	if got, ok := f.cl.file(f.remote); !ok || got != "from another device" {
		t.Errorf("%s = %q, %v; a skip must leave the netdisk copy alone", f.remote, got, ok)
	}
	if d, ok := f.st.Decisions[f.local]; ok {
		t.Fatalf("decision = %+v, want none for an unremembered skip", d)
	}

	// The same conflict is asked again on the next run; this time the answer
	// overwrites it.
	f.cl.reset()
	again := &askLog{answer: func(Conflict) Action { return Overwrite }}
	f.cfg.ResolveConflicts = again.resolve
	res, err = Run(context.Background(), f.cl, f.cfg, f.st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	again.asked(t)
	if res.Uploaded != 1 || res.Conflicts != 1 || res.ConflictSkipped != 0 {
		t.Errorf("second result = %+v, want the overwritten file uploaded", res)
	}
	if got, _ := f.cl.file(f.remote); got != "hello" {
		t.Errorf("%s = %q, want the local content after the overwrite", f.remote, got)
	}
	if _, ok := f.st.Decisions[f.local]; ok {
		t.Error("the overwrite left a decision behind")
	}
}

// TestConflictAskedAgainAfterLocalChange checks that a remembered skip does not
// outlive the local file it was made for.
func TestConflictAskedAgainAfterLocalChange(t *testing.T) {
	f := newConflictFixture(t)
	f.cfg.ResolveConflicts = (&askLog{answer: func(Conflict) Action { return Skip }}).resolve
	if _, err := Run(context.Background(), f.cl, f.cfg, f.st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	if _, ok := f.st.Decisions[f.local]; !ok {
		t.Fatalf("no decision after the skip: %v", f.st.Decisions)
	}

	// The local file is edited (same size, other content): a new conflict.
	rewrite(t, f.local, "HELLO", f.modified.Add(time.Hour))
	asked := &askLog{answer: func(Conflict) Action { return Overwrite }}
	f.cfg.ResolveConflicts = asked.resolve
	res, err := Run(context.Background(), f.cl, f.cfg, f.st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	conflicts := asked.asked(t)
	if len(conflicts) != 1 || conflicts[0].LocalMD5 != md5Hex([]byte("HELLO")) {
		t.Fatalf("conflicts = %+v, want one with the new local content", conflicts)
	}
	if res.Uploaded != 1 || res.Conflicts != 1 || res.ConflictSkipped != 0 {
		t.Errorf("result = %+v, want the overwritten file uploaded", res)
	}
	if got, _ := f.cl.file(f.remote); got != "HELLO" {
		t.Errorf("%s = %q, want HELLO", f.remote, got)
	}
	if _, ok := f.st.Decisions[f.local]; ok {
		t.Error("the decision survived the overwrite, so a later conflict would be silenced")
	}
}

// TestConflictAskedAgainAfterRemoteChange checks that a remembered skip does not
// outlive the netdisk copy it was made for.
func TestConflictAskedAgainAfterRemoteChange(t *testing.T) {
	f := newConflictFixture(t)
	f.cfg.ResolveConflicts = (&askLog{answer: func(Conflict) Action { return Skip }}).resolve
	if _, err := Run(context.Background(), f.cl, f.cfg, f.st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}

	// Another device changes the netdisk copy: a new conflict, even though the
	// local file is untouched.
	later := f.modified.Add(2 * time.Hour)
	f.cl.putFileAt(f.remote, "newer from another device", f.created, later)
	asked := &askLog{answer: func(Conflict) Action { return Skip }}
	f.cfg.ResolveConflicts = asked.resolve
	res, err := Run(context.Background(), f.cl, f.cfg, f.st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	conflicts := asked.asked(t)
	if len(conflicts) != 1 {
		t.Fatalf("%d conflicts, want 1", len(conflicts))
	}
	if c := conflicts[0]; c.RemoteMD5 != md5Hex([]byte("newer from another device")) || !c.RemoteModTime.Equal(later) {
		t.Errorf("conflict = %+v, want the new netdisk copy", c)
	}
	if res.Uploaded != 0 || res.Conflicts != 1 || res.ConflictSkipped != 1 || res.Skipped != 1 {
		t.Errorf("result = %+v, want the new conflict skipped", res)
	}
	if got, _ := f.cl.file(f.remote); got != "newer from another device" {
		t.Errorf("%s = %q, want the netdisk copy untouched", f.remote, got)
	}
	if d := f.st.Decisions[f.local]; d.RemoteMD5 != md5Hex([]byte("newer from another device")) || d.RemoteMTime != later.Unix() {
		t.Errorf("decision = %+v, want it updated to the new conflict", d)
	}
}

// TestOwnChangeIsNoConflict checks that a file this app uploaded, changed since
// by the user, is uploaded without a question: the netdisk copy is the app's
// own, so replacing it loses nothing.
func TestOwnChangeIsNoConflict(t *testing.T) {
	dir := t.TempDir()
	local := write(t, dir, "a.txt", "hello")
	remote := "/备份/照片/a.txt"
	cl := newFake()
	asked := &askLog{answer: func(Conflict) Action { return Skip }}
	cfg := Config{
		Dest:             "/备份",
		Folders:          []Folder{{Local: dir, Remote: "照片"}},
		ResolveConflicts: asked.resolve,
	}
	st := NewState()
	if _, err := Run(context.Background(), cl, cfg, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	if got, ok := cl.file(remote); !ok || got != "hello" {
		t.Fatalf("%s = %q, %v; the first run should have uploaded it", remote, got, ok)
	}

	rewrite(t, local, "HELLO", time.Now().Add(time.Hour))
	cl.reset()
	res, err := Run(context.Background(), cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	asked.none(t)
	if res.Conflicts != 0 || res.ConflictSkipped != 0 {
		t.Errorf("result = %+v, want no conflict for the app's own upload", res)
	}
	if res.Uploaded != 1 {
		t.Errorf("result = %+v, want the changed file uploaded", res)
	}
	if got, _ := cl.file(remote); got != "HELLO" {
		t.Errorf("%s = %q, want HELLO", remote, got)
	}
}

// TestEncryptedConflict checks the conflict rules of an encrypted run: a .gpg
// copy the state does not explain is somebody else's and is asked about, while
// one that is this app's own upload (same netdisk name, not newer than the
// recorded upload) is replaced without a question.
func TestEncryptedConflict(t *testing.T) {
	remote := "/备份/照片/a.txt.gpg"

	// (a) A .gpg copy from another device, and no state entry at all.
	dir := t.TempDir()
	local := write(t, dir, "a.txt", "hello")
	created := time.Date(2025, 3, 4, 5, 6, 7, 0, time.UTC)
	modified := time.Date(2026, 5, 6, 7, 8, 9, 0, time.UTC)
	cl := newFake()
	cl.putFileAt(remote, "ENCRYPTED:pw:theirs", created, modified)
	asked := &askLog{answer: func(Conflict) Action { return Skip }}
	base := Config{
		Dest:             "/备份",
		Folders:          []Folder{{Local: dir, Remote: "照片"}},
		Encrypt:          true,
		EncryptStream:    markerEncrypt,
		ResolveConflicts: asked.resolve,
	}
	st := NewState()
	res, err := Run(context.Background(), cl, base, st, "pw", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	conflicts := asked.asked(t)
	if len(conflicts) != 1 {
		t.Fatalf("%d conflicts, want 1", len(conflicts))
	}
	c := conflicts[0]
	if !c.Encrypted || c.Remote != remote || c.Rel != "a.txt" {
		t.Errorf("conflict = %+v, want the .gpg copy", c)
	}
	if c.RemoteMD5 != md5Hex([]byte("ENCRYPTED:pw:theirs")) || c.RemoteSize != int64(len("ENCRYPTED:pw:theirs")) {
		t.Errorf("remote side = MD5 %q size %d, want the ciphertext's", c.RemoteMD5, c.RemoteSize)
	}
	if !c.RemoteModTime.Equal(modified) || !c.RemoteCreated.Equal(created) {
		t.Errorf("remote times = %v, %v; want %v and %v", c.RemoteCreated, c.RemoteModTime, created, modified)
	}
	if c.LocalMD5 != md5Hex([]byte("hello")) || c.LocalSize != int64(len("hello")) {
		t.Errorf("local side = MD5 %q size %d, want the plaintext's", c.LocalMD5, c.LocalSize)
	}
	if res.Uploaded != 0 || res.Conflicts != 1 || res.ConflictSkipped != 1 {
		t.Errorf("result = %+v, want the conflict skipped", res)
	}
	if _, ok := cl.file(remote); !ok {
		t.Error("the skipped netdisk copy was removed")
	}

	// (b) The state says this app uploaded it, and the copy is not newer: it is
	// the app's own upload, so the changed local file replaces it.
	info, err := os.Stat(local)
	if err != nil {
		t.Fatal(err)
	}
	st = NewState()
	st.Entries[local] = Entry{
		Size: info.Size(), ModNano: info.ModTime().UnixNano(),
		MD5: md5Hex([]byte("hello")), Remote: remote, At: time.Now(),
	}
	rewrite(t, local, "HELLO", time.Now().Add(time.Hour))
	cl = newFake()
	cl.putFileAt(remote, "ENCRYPTED:pw:hello", time.Now().Add(-2*time.Hour), time.Now().Add(-time.Hour))
	own := &askLog{answer: func(Conflict) Action { return Skip }}
	base.ResolveConflicts = own.resolve
	res, err = Run(context.Background(), cl, base, st, "pw", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	own.none(t)
	if res.Conflicts != 0 || res.Uploaded != 1 {
		t.Errorf("result = %+v, want the app's own .gpg replaced without a conflict", res)
	}
	if got, _ := cl.file(remote); got != "ENCRYPTED:pw:HELLO" {
		t.Errorf("%s = %q, want the new plaintext", remote, got)
	}

	// (c) The copy is newer than the recorded upload: another device wrote it,
	// so it is a conflict.
	st = NewState()
	st.Entries[local] = Entry{
		Size: info.Size(), ModNano: info.ModTime().UnixNano(),
		MD5: md5Hex([]byte("hello")), Remote: remote, At: time.Now().Add(-time.Hour),
	}
	rewrite(t, local, "HELLO2", time.Now().Add(2*time.Hour))
	cl = newFake()
	cl.putFileAt(remote, "ENCRYPTED:pw:theirs", time.Now(), time.Now())
	theirs := &askLog{answer: func(Conflict) Action { return Skip }}
	base.ResolveConflicts = theirs.resolve
	res, err = Run(context.Background(), cl, base, st, "pw", nil)
	if err != nil {
		t.Fatalf("third Run: %v", err)
	}
	conflicts = theirs.asked(t)
	if len(conflicts) != 1 || !conflicts[0].Encrypted {
		t.Fatalf("conflicts = %+v, want 1 encrypted conflict for the newer copy", conflicts)
	}
	if res.Conflicts != 1 || res.ConflictSkipped != 1 || res.Uploaded != 0 {
		t.Errorf("result = %+v, want the newer copy left alone", res)
	}
}

// TestNilResolverSkipsWithoutRemembering checks that a run with no resolver
// leaves every conflict alone without writing a decision, so that a caller who
// wires one later is asked about them.
func TestNilResolverSkipsWithoutRemembering(t *testing.T) {
	f := newConflictFixture(t)
	res, err := Run(context.Background(), f.cl, f.cfg, f.st, "", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 1 || res.Conflicts != 1 || res.ConflictSkipped != 1 {
		t.Errorf("result = %+v, want the conflict skipped and counted", res)
	}
	if got, ok := f.cl.file(f.remote); !ok || got != "from another device" {
		t.Errorf("%s = %q, %v; a run with no resolver must not overwrite", f.remote, got, ok)
	}
	if len(f.st.Decisions) != 0 {
		t.Fatalf("decisions = %v, want none without a resolver", f.st.Decisions)
	}

	// The conflict comes back once a resolver is there.
	asked := &askLog{answer: func(Conflict) Action { return Skip }}
	f.cfg.ResolveConflicts = asked.resolve
	if _, err := Run(context.Background(), f.cl, f.cfg, f.st, "", nil); err != nil {
		t.Fatalf("second Run: %v", err)
	}
	asked.asked(t)
	if len(f.st.Decisions) != 1 {
		t.Errorf("decisions = %v, want the skip remembered once a resolver answered", f.st.Decisions)
	}
}

// TestConflictResolverErrors checks that a resolver error and a wrong number of
// decisions fail the run, without uploading anything or writing a decision.
func TestConflictResolverErrors(t *testing.T) {
	boom := errors.New("the user closed the dialog")
	cases := []struct {
		name   string
		answer *askLog
		check  func(t *testing.T, err error)
	}{
		{
			name:   "error",
			answer: &askLog{err: boom},
			check: func(t *testing.T, err error) {
				if !errors.Is(err, boom) {
					t.Errorf("err = %v, want it to wrap %v", err, boom)
				}
			},
		},
		{
			name:   "too few decisions",
			answer: &askLog{actions: []Action{}},
			check: func(t *testing.T, err error) {
				if err == nil || !strings.Contains(err.Error(), "0 decisions for 1 conflicts") {
					t.Errorf("err = %v, want a length mismatch", err)
				}
			},
		},
		{
			name:   "unknown action",
			answer: &askLog{actions: []Action{Action(42)}},
			check: func(t *testing.T, err error) {
				if err == nil || !strings.Contains(err.Error(), "action 42") {
					t.Errorf("err = %v, want the unknown action named", err)
				}
			},
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			f := newConflictFixture(t)
			f.cfg.ResolveConflicts = tc.answer.resolve
			res, err := Run(context.Background(), f.cl, f.cfg, f.st, "", nil)
			tc.check(t, err)
			if ups := f.cl.uploadedRemotes(); len(ups) != 0 {
				t.Errorf("uploaded %v, want nothing after a failed resolution", ups)
			}
			if _, mkdirs, _ := f.cl.calls(); len(mkdirs) != 0 {
				t.Errorf("made netdisk folders %v, want none after a failed resolution", mkdirs)
			}
			if len(f.st.Decisions) != 0 {
				t.Errorf("decisions = %v, want none", f.st.Decisions)
			}
			if got, _ := f.cl.file(f.remote); got != "from another device" {
				t.Errorf("%s = %q, want the netdisk copy untouched", f.remote, got)
			}
			if res.Uploaded != 0 {
				t.Errorf("result = %+v, want nothing uploaded", res)
			}
		})
	}
}

// TestConflictResolverCanceled checks that a run whose caller never answers
// gives up when its context is canceled, instead of waiting forever, and leaves
// the netdisk alone.
func TestConflictResolverCanceled(t *testing.T) {
	f := newConflictFixture(t)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	started := make(chan struct{})
	release := make(chan struct{})
	defer close(release) // let the resolver goroutine finish after the run gave up
	f.cfg.ResolveConflicts = func(ctx context.Context, conflicts []Conflict) ([]Action, error) {
		close(started)
		<-release // a dialog the user never finishes
		return nil, ctx.Err()
	}
	done := make(chan error, 1)
	go func() {
		_, err := Run(ctx, f.cl, f.cfg, f.st, "", nil)
		done <- err
	}()
	<-started
	cancel()
	select {
	case err := <-done:
		if !errors.Is(err, context.Canceled) {
			t.Fatalf("err = %v, want context.Canceled", err)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("the run kept waiting for the resolver after the context was canceled")
	}
	if ups := f.cl.uploadedRemotes(); len(ups) != 0 {
		t.Errorf("uploaded %v, want nothing", ups)
	}
	if len(f.st.Decisions) != 0 {
		t.Errorf("decisions = %v, want none", f.st.Decisions)
	}
}

// TestListFailureReportsNoConflict checks that a netdisk directory whose
// listing failed is never judged for conflicts on what the cache remembers: the
// file keeps the old incremental behaviour and is uploaded.
func TestListFailureReportsNoConflict(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "hello")
	remote := "/备份/照片/a.txt"

	cl := newFake()
	cl.putFileAt(remote, "from another device", time.Now(), time.Now())
	cl.failList["/备份/照片"] = errors.New("netdisk refused")
	st := NewState()
	// The cache remembers a copy that is not the local file's, which a conflict
	// judgement would take for somebody else's file.
	st.RemoteMD5[remote] = md5Hex([]byte("from another device"))

	asked := &askLog{answer: func(Conflict) Action { return Skip }}
	cfg := Config{
		Dest:             "/备份",
		Folders:          []Folder{{Local: dir, Remote: "照片"}},
		ResolveConflicts: asked.resolve,
	}
	res, err := Run(context.Background(), cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	asked.none(t)
	if res.Conflicts != 0 || res.ConflictSkipped != 0 {
		t.Errorf("result = %+v, want no conflict on a failed listing", res)
	}
	if res.Uploaded != 1 || res.Skipped != 0 {
		t.Errorf("result = %+v, want the file uploaded as before", res)
	}
	if got, _ := cl.file(remote); got != "hello" {
		t.Errorf("%s = %q, want the local content", remote, got)
	}
}

// TestStateDecisionsRoundTrip checks that the remembered skips survive the
// state file, and that a state written before they existed loads and is usable.
func TestStateDecisionsRoundTrip(t *testing.T) {
	dir := t.TempDir()
	when := time.Now().Round(0)
	st := NewState()
	if st.Decisions == nil {
		t.Fatal("a new state has no decisions map")
	}
	st.Decisions["/home/me/照片/a.jpg"] = Decision{
		Remote:      "/备份/照片/a.jpg.gpg",
		LocalMD5:    "aa11",
		RemoteMD5:   "bb22",
		RemoteSize:  4096,
		RemoteMTime: 1700000000,
		Encrypted:   true,
		At:          when,
	}
	p := filepath.Join(dir, "backup-state.json")
	if err := st.Save(p); err != nil {
		t.Fatalf("Save: %v", err)
	}
	loaded := LoadState(p)
	d, ok := loaded.Decisions["/home/me/照片/a.jpg"]
	if !ok {
		t.Fatalf("decisions = %v, want the one saved", loaded.Decisions)
	}
	if d.Remote != "/备份/照片/a.jpg.gpg" || d.LocalMD5 != "aa11" || d.RemoteMD5 != "bb22" ||
		d.RemoteSize != 4096 || d.RemoteMTime != 1700000000 || !d.Encrypted || !d.At.Equal(when) {
		t.Errorf("decision = %+v, %v; want it as it was saved", d, ok)
	}

	// A state of the same version written before decisions existed still
	// loads, with an empty map a run can write to.
	old := filepath.Join(dir, "old.json")
	if err := os.WriteFile(old, []byte(`{"version":1,"entries":{"/a":{"size":1}}}`), 0o600); err != nil {
		t.Fatal(err)
	}
	got := LoadState(old)
	if len(got.Entries) != 1 {
		t.Errorf("entries = %v, want the old file's", got.Entries)
	}
	if got.Decisions == nil || len(got.Decisions) != 0 {
		t.Errorf("decisions = %v, want an empty, usable map", got.Decisions)
	}
	got.Decisions["/a"] = Decision{Remote: "/r/a"}
	if err := got.Save(filepath.Join(dir, "again.json")); err != nil {
		t.Fatalf("Save: %v", err)
	}
	if d, ok := LoadState(filepath.Join(dir, "again.json")).Decisions["/a"]; !ok || d.Remote != "/r/a" {
		t.Errorf("decision = %+v, %v; want it to survive another save", d, ok)
	}
}

// TestLocalCreationTime checks that the local creation time the engine reports
// is a real time for the file, or zero where the platform cannot tell.
func TestLocalCreationTime(t *testing.T) {
	dir := t.TempDir()
	p := write(t, dir, "a.txt", "hello")
	info, err := os.Stat(p)
	if err != nil {
		t.Fatal(err)
	}
	created := fileCreated(p, info)
	if created.IsZero() {
		// The documented answer when the platform or file system has none.
		t.Logf("%s: no creation time for %s; zero is the documented answer", runtime.GOOS, p)
		return
	}
	now := time.Now()
	if created.After(now.Add(time.Minute)) {
		t.Errorf("creation time %v is in the future", created)
	}
	if created.Before(now.Add(-time.Hour)) {
		t.Errorf("creation time %v is long before the file was written", created)
	}
	if created.After(info.ModTime().Add(time.Second)) {
		t.Errorf("creation time %v is after the modification time %v", created, info.ModTime())
	}
}

// cloneState returns a state that shares no maps with st, so that a test can run
// several variants of the same situation from one recorded state.
func cloneState(st *State) *State {
	out := NewState()
	out.Version = st.Version
	for k, v := range st.Entries {
		out.Entries[k] = v
	}
	for k, v := range st.RemoteMD5 {
		out.RemoteMD5[k] = v
	}
	for k, v := range st.Decisions {
		out.Decisions[k] = v
	}
	return out
}

// TestEncryptedNewerCloudCopyAsked checks that an encrypted run notices a .gpg
// copy another device wrote after this app's upload even when the local file has
// not changed: the ciphertext cannot be compared with the plaintext, so the
// netdisk's modification time is the signal that the copy is not ours, and the
// caller is asked instead of the copy being replaced or skipped silently.
func TestEncryptedNewerCloudCopyAsked(t *testing.T) {
	dir := t.TempDir()
	local := write(t, dir, "a.txt", "hello")
	remote := "/备份/照片/a.txt.gpg"
	ciphertext := "ENCRYPTED:pw:hello"
	cfg := Config{
		Dest:          "/备份",
		Folders:       []Folder{{Local: dir, Remote: "照片"}},
		Encrypt:       true,
		EncryptStream: markerEncrypt,
	}

	cl := newFake()
	first := NewState()
	if _, err := Run(context.Background(), cl, cfg, first, "pw", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	entry, ok := first.Entries[local]
	if !ok {
		t.Fatalf("no state entry after the first run: %v", first.Entries)
	}
	if got, ok := cl.file(remote); !ok || got != ciphertext {
		t.Fatalf("%s = %q, %v; the first run should have uploaded it", remote, got, ok)
	}

	// The cloud copy the run left, at a time the netdisk does not report: an
	// unchanged run still skips silently.
	askedNone := &askLog{}
	cfg.ResolveConflicts = askedNone.resolve
	cl.reset()
	res, err := Run(context.Background(), cl, cfg, cloneState(first), "pw", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	askedNone.none(t)
	if res.Skipped != 1 || res.Uploaded != 0 || res.Conflicts != 0 {
		t.Errorf("result = %+v, want the unchanged file skipped silently", res)
	}

	// The same copy with a time older than the upload: still ours, still a
	// silent skip, and no upload.
	older := time.Unix(entry.At.Unix()-int64(time.Hour/time.Second), 0)
	cl.putFileAt(remote, ciphertext, older, older)
	unchanged := &askLog{}
	cfg.ResolveConflicts = unchanged.resolve
	cl.reset()
	res, err = Run(context.Background(), cl, cfg, cloneState(first), "pw", nil)
	if err != nil {
		t.Fatalf("third Run: %v", err)
	}
	unchanged.none(t)
	if res.Skipped != 1 || res.Uploaded != 0 || res.Conflicts != 0 {
		t.Errorf("result = %+v, want the older copy skipped silently", res)
	}
	if ups := cl.uploadedRemotes(); len(ups) != 0 {
		t.Errorf("uploaded %v, want nothing for an unchanged file", ups)
	}

	// Another device replaces the .gpg copy at a time the netdisk says is later
	// than this app's upload; the local file is untouched, so only the cloud
	// time reveals that the copy is not ours.
	newer := time.Unix(entry.At.Unix()+encryptedOwnWindow+1, 0)
	cl.putFileAt(remote, "ENCRYPTED:pw:theirs", older, newer)
	asked := &askLog{answer: func(Conflict) Action { return Skip }}
	cfg.ResolveConflicts = asked.resolve
	cl.reset()
	res, err = Run(context.Background(), cl, cfg, cloneState(first), "pw", nil)
	if err != nil {
		t.Fatalf("fourth Run: %v", err)
	}
	conflicts := asked.asked(t)
	if len(conflicts) != 1 {
		t.Fatalf("%d conflicts, want 1: %+v", len(conflicts), conflicts)
	}
	c := conflicts[0]
	if !c.Encrypted || c.Remote != remote || c.Local != local || c.Rel != "a.txt" {
		t.Errorf("conflict = %+v, want the replaced .gpg copy", c)
	}
	if c.RemoteMD5 != md5Hex([]byte("ENCRYPTED:pw:theirs")) || !c.RemoteModTime.Equal(newer) {
		t.Errorf("remote side = MD5 %q, time %v; want the copy another device wrote", c.RemoteMD5, c.RemoteModTime)
	}
	if res.Conflicts != 1 || res.ConflictSkipped != 1 || res.Skipped != 1 || res.Uploaded != 0 {
		t.Errorf("result = %+v, want the conflict skipped", res)
	}
	if got, _ := cl.file(remote); got != "ENCRYPTED:pw:theirs" {
		t.Errorf("%s = %q, want the skipped copy kept", remote, got)
	}

	// Overwriting it puts the local plaintext back.
	over := &askLog{answer: func(Conflict) Action { return Overwrite }}
	cfg.ResolveConflicts = over.resolve
	cl.reset()
	res, err = Run(context.Background(), cl, cfg, cloneState(first), "pw", nil)
	if err != nil {
		t.Fatalf("fifth Run: %v", err)
	}
	over.asked(t)
	if res.Conflicts != 1 || res.ConflictSkipped != 0 || res.Uploaded != 1 {
		t.Errorf("result = %+v, want the conflict overwritten", res)
	}
	if got, _ := cl.file(remote); got != ciphertext {
		t.Errorf("%s = %q, want the local plaintext uploaded again", remote, got)
	}
}

// TestFolderOwnDestination checks that a folder with a destination of its own
// is uploaded into it, whole, under its own name: "<its dest>/<folder name>/…".
// That is the same layout the shared destination gives, so an entry that picks
// a directory is not a different kind of backup, and the folders without one go
// on using the run's.
func TestFolderOwnDestination(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "hello")
	write(t, dir, "sub/b.txt", "world!")
	other := t.TempDir()
	write(t, other, "c.txt", "third")

	cl := newFake()
	cfg := Config{
		Dest: "/备份",
		Folders: []Folder{
			{Local: dir, Dest: "/归档/旧电脑"},
			{Local: other}, // no destination: follows Dest
		},
	}
	res, err := Run(context.Background(), cl, cfg, NewState(), "", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Folders != 2 || res.Uploaded != 3 || res.Failed != 0 {
		t.Fatalf("result = %+v, want 2 folders and 3 files uploaded", res)
	}

	folder := filepath.Base(dir)
	// Where the entry with a destination goes, and where the one without does.
	own := path.Join("/归档/旧电脑", folder)
	shared := path.Join("/备份", filepath.Base(other))
	for _, want := range []struct {
		remote  string
		content string
	}{
		{path.Join(own, "a.txt"), "hello"},
		{path.Join(own, "sub/b.txt"), "world!"},
		{path.Join(shared, "c.txt"), "third"},
	} {
		if got, ok := cl.file(want.remote); !ok || got != want.content {
			t.Errorf("%s = %q, %v; want %q", want.remote, got, ok, want.content)
		}
	}
	// The chosen directory's parents are made, and nothing is written under
	// the shared destination for the folder that chose its own.
	if !cl.isDir("/归档/旧电脑") {
		t.Error("the folder's own destination was not created")
	}
	if cl.isDir(path.Join("/备份", folder)) {
		t.Errorf("/备份/%s was created for a folder that chose another destination", folder)
	}
	_, mkdirs, _ := cl.calls()
	for _, mk := range mkdirs {
		if mk == path.Join("/备份", folder) {
			t.Errorf("mkdirs = %v, want no shared-destination folder for the entry with its own", mkdirs)
		}
	}
}

// TestFolderOwnDestinationSkipsSameContent checks that pointing a folder at a
// directory that already holds the same files costs no re-upload: the run lists
// what is there and compares MD5s, exactly as for the shared destination.
func TestFolderOwnDestinationSkipsSameContent(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "hello")
	folder := filepath.Base(dir)
	remote := path.Join("/归档", folder, "a.txt")

	cl := newFake()
	cl.putFile(remote, "hello")
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Dest: "/归档"}}}
	res, err := Run(context.Background(), cl, cfg, NewState(), "", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 1 || res.Conflicts != 0 {
		t.Errorf("result = %+v, want the identical copy skipped without a conflict", res)
	}
	if uploads := cl.uploadedRemotes(); len(uploads) != 0 {
		t.Errorf("uploads = %v, want none", uploads)
	}
}
