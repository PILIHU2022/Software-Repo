package backup

import (
	"context"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"
	"time"
)

// whitelistEntry returns the whitelist entry of content, failing the test when
// there is none.
func whitelistEntry(t *testing.T, st *State, content string) WhitelistEntry {
	t.Helper()
	sum := md5Hex([]byte(content))
	e, ok := st.Whitelist[sum]
	if !ok {
		t.Fatalf("whitelist has no entry for %q (md5 %s): %v", content, sum, st.Whitelist)
	}
	return e
}

// wantRemotes checks that a whitelist entry names exactly the wanted netdisk
// paths, in ascending order and without duplicates.
func wantRemotes(t *testing.T, e WhitelistEntry, want ...string) {
	t.Helper()
	exp := append([]string(nil), want...)
	sort.Strings(exp)
	if strings.Join(e.Remotes, ",") != strings.Join(exp, ",") {
		t.Errorf("whitelist remotes = %v, want %v", e.Remotes, exp)
	}
}

// cloneFullState copies every map of st, the whitelist included, so that a test
// can run several outcomes from one recorded state.
func cloneFullState(st *State) *State {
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
	for k, v := range st.Whitelist {
		v.Remotes = append([]string(nil), v.Remotes...)
		out.Whitelist[k] = v
	}
	return out
}

// TestStateWhitelistRoundTrip checks the whitelist of the State: adding keeps
// the paths unique and sorted and the other paths of a content, empty keys are
// ignored, and the map survives Save and LoadState while an old file without it
// loads with an empty one.
func TestStateWhitelistRoundTrip(t *testing.T) {
	t1 := time.Date(2026, 1, 2, 3, 4, 5, 0, time.UTC)
	t2 := t1.Add(time.Hour)
	md5a := md5Hex([]byte("hello"))

	st := NewState()
	if st.Whitelist == nil || len(st.Whitelist) != 0 {
		t.Fatalf("new state whitelist = %v, want an empty map", st.Whitelist)
	}
	// An empty MD5 or netdisk path is ignored.
	st.AddWhitelist("", "/备份/照片/a.txt", 5, whitelistSourceUpload, t1)
	st.AddWhitelist(md5a, "", 5, whitelistSourceUpload, t1)
	if len(st.Whitelist) != 0 {
		t.Fatalf("whitelist = %v after empty adds, want none", st.Whitelist)
	}

	st.AddWhitelist(md5a, "/备份/照片/a.txt", 5, whitelistSourceUpload, t1)
	e := st.Whitelist[md5a]
	if e.Size != 5 || e.Source != whitelistSourceUpload || !e.At.Equal(t1) {
		t.Errorf("entry = %+v, want size 5, source upload, at %v", e, t1)
	}
	wantRemotes(t, e, "/备份/照片/a.txt")

	// More paths are added in ascending order, a repeated one is not recorded
	// twice, a zero size keeps the remembered one and source and time move on.
	st.AddWhitelist(md5a, "/备份/相册/a.txt", 0, whitelistSourceMD5, t2)
	st.AddWhitelist(md5a, "/备份/照片/a.txt", 0, whitelistSourceMD5, t2)
	st.AddWhitelist(md5a, "/备份/A/a.txt", 0, whitelistSourceMD5, t2)
	e = st.Whitelist[md5a]
	if e.Size != 5 || e.Source != whitelistSourceMD5 || !e.At.Equal(t2) {
		t.Errorf("entry = %+v, want size 5 kept, source md5, at %v", e, t2)
	}
	wantRemotes(t, e, "/备份/照片/a.txt", "/备份/相册/a.txt", "/备份/A/a.txt")

	// A non-zero size replaces the remembered one.
	st.AddWhitelist(md5a, "/备份/A/a.txt", 7, whitelistSourceUpload, t2)
	if got := st.Whitelist[md5a].Size; got != 7 {
		t.Errorf("size = %d, want 7", got)
	}
	if !st.whitelistCovers(md5a, "/备份/照片/a.txt") || st.whitelistCovers(md5a, "/备份/别处/a.txt") {
		t.Errorf("whitelistCovers wrong for %v", st.Whitelist[md5a].Remotes)
	}
	if st.whitelistCovers("", "/备份/照片/a.txt") || st.whitelistCovers(md5Hex([]byte("other")), "/备份/照片/a.txt") {
		t.Error("whitelistCovers must not match an empty or unknown MD5")
	}

	statePath := filepath.Join(t.TempDir(), "backup-state.json")
	if err := st.Save(statePath); err != nil {
		t.Fatalf("Save: %v", err)
	}
	loaded := LoadState(statePath)
	got, ok := loaded.Whitelist[md5a]
	if !ok {
		t.Fatalf("whitelist not loaded: %v", loaded.Whitelist)
	}
	if got.Size != 7 || got.Source != whitelistSourceUpload || !got.At.Equal(t2) {
		t.Errorf("loaded entry = %+v, want size 7, source upload, at %v", got, t2)
	}
	wantRemotes(t, got, "/备份/照片/a.txt", "/备份/相册/a.txt", "/备份/A/a.txt")

	// A state file written before the whitelist existed loads with an empty
	// one, and saving a hand-made state fills the map in.
	old := filepath.Join(t.TempDir(), "old-state.json")
	if err := os.WriteFile(old, []byte(`{"version":1,"entries":{}}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if oldLoaded := LoadState(old); oldLoaded.Whitelist == nil || len(oldLoaded.Whitelist) != 0 {
		t.Errorf("old state whitelist = %v, want an empty map", oldLoaded.Whitelist)
	}
	bare := &State{Version: StateVersion}
	if err := bare.Save(filepath.Join(t.TempDir(), "bare.json")); err != nil {
		t.Fatalf("Save bare: %v", err)
	}
	if bare.Whitelist == nil {
		t.Error("Save left Whitelist nil")
	}
}

// TestWhitelistRecordsUploadedFile checks that every successful upload records
// the plaintext MD5 under the netdisk path it was uploaded to, with the
// plaintext size and the upload as its source.
func TestWhitelistRecordsUploadedFile(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "hello")
	write(t, dir, "b.txt", "world!")
	cl := newFake()
	st := NewState()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	if _, err := Run(context.Background(), cl, cfg, st, "", nil); err != nil {
		t.Fatalf("Run: %v", err)
	}
	e := whitelistEntry(t, st, "hello")
	if e.Size != int64(len("hello")) || e.Source != whitelistSourceUpload || e.At.IsZero() {
		t.Errorf("whitelist entry = %+v, want the plaintext size, source upload and a time", e)
	}
	wantRemotes(t, e, "/备份/照片/a.txt")
	eb := whitelistEntry(t, st, "world!")
	wantRemotes(t, eb, "/备份/照片/b.txt")
}

// TestWhitelistSkipsAfterEntriesLost checks that a file whose state entry is
// gone is skipped without an upload when the whitelist knows its content at
// the same netdisk path, and that the skip fills the entry in again.
func TestWhitelistSkipsAfterEntriesLost(t *testing.T) {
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

	// The entry is lost: only the whitelist is left.
	delete(st.Entries, local)
	cl.reset()
	res, err := Run(ctx, cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 1 || res.Failed != 0 || res.Conflicts != 0 {
		t.Errorf("result = %+v, want the file skipped by the whitelist", res)
	}
	if ups := cl.uploadedRemotes(); len(ups) != 0 {
		t.Errorf("uploaded %v, want nothing for content the whitelist knows", ups)
	}
	back, ok := st.Entries[local]
	if !ok || back.MD5 != md5Hex([]byte("hello")) || back.Remote != remote || back.Size != int64(len("hello")) {
		t.Errorf("entry = %+v, %v; the whitelist skip should fill the entry in", back, ok)
	}
	e := whitelistEntry(t, st, "hello")
	if e.Source != whitelistSourceMD5 {
		t.Errorf("whitelist source = %q, want %q after the whitelist skip", e.Source, whitelistSourceMD5)
	}
	wantRemotes(t, e, remote)

	// The restored entry lets the next run take the cheap path.
	cl.reset()
	res, err = Run(ctx, cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("third Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 1 {
		t.Errorf("third result = %+v, want the file skipped again", res)
	}
}

// TestWhitelistDoesNotCoverAnotherRemote checks that a content confirmed at
// one netdisk path is still uploaded to another: the whitelist is per path, not
// per content alone.
func TestWhitelistDoesNotCoverAnotherRemote(t *testing.T) {
	dir := t.TempDir()
	local := write(t, dir, "a.txt", "hello")
	ctx := context.Background()
	cl := newFake()
	st := NewState()
	first := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	if _, err := Run(ctx, cl, first, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	delete(st.Entries, local)

	second := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "相册"}}}
	cl.reset()
	res, err := Run(ctx, cl, second, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 1 || res.Skipped != 0 || res.Failed != 0 {
		t.Errorf("result = %+v, want the file uploaded to the new path", res)
	}
	if ups := cl.uploadedRemotes(); len(ups) != 1 || ups[0] != "/备份/相册/a.txt" {
		t.Errorf("uploaded %v, want only /备份/相册/a.txt", ups)
	}
	if got, _ := cl.file("/备份/相册/a.txt"); got != "hello" {
		t.Errorf("the new path = %q, want the local content", got)
	}
	e := whitelistEntry(t, st, "hello")
	wantRemotes(t, e, "/备份/照片/a.txt", "/备份/相册/a.txt")
}

// TestWhitelistRecordedOnMD5MatchSkip checks that a skip decided by comparing
// the local MD5 with the netdisk's records the content in the whitelist, even
// when the state had no entry for the file at all.
func TestWhitelistRecordedOnMD5MatchSkip(t *testing.T) {
	dir := t.TempDir()
	local := write(t, dir, "a.txt", "hello")
	remote := "/备份/照片/a.txt"
	cl := newFake()
	cl.putFile(remote, "hello") // another device uploaded the same content
	st := NewState()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	res, err := Run(context.Background(), cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 1 || res.Failed != 0 || res.Conflicts != 0 {
		t.Errorf("result = %+v, want the file skipped by MD5", res)
	}
	if ups := cl.uploadedRemotes(); len(ups) != 0 {
		t.Errorf("uploaded %v, want nothing for content the netdisk already has", ups)
	}
	entry, ok := st.Entries[local]
	if !ok || entry.MD5 != md5Hex([]byte("hello")) || entry.Remote != remote {
		t.Errorf("entry = %+v, %v; the MD5 skip should record it", entry, ok)
	}
	e := whitelistEntry(t, st, "hello")
	if e.Source != whitelistSourceMD5 || e.Size != int64(len("hello")) {
		t.Errorf("whitelist entry = %+v, want source md5 and the plaintext size", e)
	}
	wantRemotes(t, e, remote)
}

// TestWhitelistBackfilledFromFastPath checks that a state written before the
// whitelist existed gains its entries from the fast path, which skips by the
// state without reading the file.
func TestWhitelistBackfilledFromFastPath(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "hello")
	remote := "/备份/照片/a.txt"
	ctx := context.Background()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	cl := newFake()
	st := NewState()
	if _, err := Run(ctx, cl, cfg, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	st.Whitelist = nil
	cl.reset()
	res, err := Run(ctx, cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 1 {
		t.Errorf("result = %+v, want the unchanged file skipped by the state", res)
	}
	if ups := cl.uploadedRemotes(); len(ups) != 0 {
		t.Errorf("uploaded %v, want nothing", ups)
	}
	e := whitelistEntry(t, st, "hello")
	if e.Source != whitelistSourceMD5 {
		t.Errorf("whitelist source = %q, want %q from the fast path", e.Source, whitelistSourceMD5)
	}
	wantRemotes(t, e, remote)
}

// TestWhitelistNotTrustedWhenRemoteChanged checks that the whitelist does not
// let a file be skipped once the netdisk copy at its path holds other content:
// the run goes on to the conflict check, leaves the copy alone when the caller
// skips it, and records the upload when the caller overwrites it.
func TestWhitelistNotTrustedWhenRemoteChanged(t *testing.T) {
	dir := t.TempDir()
	local := write(t, dir, "a.txt", "hello")
	remote := "/备份/照片/a.txt"
	ctx := context.Background()
	base := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	cl := newFake()
	st := NewState()
	if _, err := Run(ctx, cl, base, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	overwriteState := cloneFullState(st)

	// Another device replaces the netdisk copy with other content of the same
	// size, and the state entry is gone: the whitelist alone must not skip it.
	cl.putFile(remote, "HELLO")
	delete(st.Entries, local)
	asked := &askLog{answer: func(Conflict) Action { return Skip }}
	cfg := base
	cfg.ResolveConflicts = asked.resolve
	cl.reset()
	res, err := Run(ctx, cl, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	conflicts := asked.asked(t)
	if len(conflicts) != 1 || conflicts[0].Remote != remote || conflicts[0].LocalMD5 != md5Hex([]byte("hello")) {
		t.Fatalf("conflicts = %+v, want one for the changed copy", conflicts)
	}
	if res.Uploaded != 0 || res.Conflicts != 1 || res.ConflictSkipped != 1 {
		t.Errorf("result = %+v, want the changed copy left alone as a conflict", res)
	}
	if got, _ := cl.file(remote); got != "HELLO" {
		t.Errorf("%s = %q, want the other device's copy kept", remote, got)
	}
	e := whitelistEntry(t, st, "hello")
	if e.Source != whitelistSourceUpload {
		t.Errorf("whitelist source = %q, want it untouched by the skipped conflict", e.Source)
	}
	wantRemotes(t, e, remote)

	// The same situation answered with Overwrite restores the local content
	// and records the upload again.
	over := &askLog{answer: func(Conflict) Action { return Overwrite }}
	cfg2 := base
	cfg2.ResolveConflicts = over.resolve
	cl.reset()
	res, err = Run(ctx, cl, cfg2, overwriteState, "", nil)
	if err != nil {
		t.Fatalf("third Run: %v", err)
	}
	over.asked(t)
	if res.Uploaded != 1 || res.Conflicts != 1 || res.ConflictSkipped != 0 {
		t.Errorf("third result = %+v, want the conflict overwritten", res)
	}
	if got, _ := cl.file(remote); got != "hello" {
		t.Errorf("%s = %q, want the local content restored", remote, got)
	}
	if e := whitelistEntry(t, overwriteState, "hello"); e.Source != whitelistSourceUpload {
		t.Errorf("whitelist source = %q, want %q after the overwrite", e.Source, whitelistSourceUpload)
	}
}

// TestEncryptedWhitelistSkipsAfterEntryLost checks that an encrypted run records
// the plaintext MD5 of an uploaded file under its .gpg path, and that a lost
// state entry still lets the file be skipped while the cloud copy is still
// plausibly this app's upload. A newer .gpg copy is still asked about.
func TestEncryptedWhitelistSkipsAfterEntryLost(t *testing.T) {
	dir := t.TempDir()
	local := write(t, dir, "a.txt", "hello")
	remote := "/备份/照片/a.txt.gpg"
	ciphertext := "ENCRYPTED:pw:hello"
	ctx := context.Background()
	cfg := Config{
		Dest:          "/备份",
		Folders:       []Folder{{Local: dir, Remote: "照片"}},
		Encrypt:       true,
		EncryptStream: markerEncrypt,
	}
	cl := newFake()
	st := NewState()
	if _, err := Run(ctx, cl, cfg, st, "pw", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	if got, ok := cl.file(remote); !ok || got != ciphertext {
		t.Fatalf("%s = %q, %v; the first run should have uploaded it", remote, got, ok)
	}
	// The whitelist records the plaintext MD5 and size under the .gpg path.
	e := whitelistEntry(t, st, "hello")
	if e.Size != int64(len("hello")) || e.Source != whitelistSourceUpload {
		t.Errorf("whitelist entry = %+v, want the plaintext size and source upload", e)
	}
	wantRemotes(t, e, remote)

	// The local file is touched and the entry is lost; the cloud copy is still
	// the upload the whitelist recorded, so no upload is needed.
	later := time.Now().Add(2 * time.Hour)
	if err := os.Chtimes(local, later, later); err != nil {
		t.Fatal(err)
	}
	delete(st.Entries, local)
	cl.reset()
	res, err := Run(ctx, cl, cfg, st, "pw", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 1 || res.Failed != 0 || res.Conflicts != 0 {
		t.Errorf("result = %+v, want the encrypted file skipped by the whitelist", res)
	}
	if ups := cl.uploadedRemotes(); len(ups) != 0 {
		t.Errorf("uploaded %v, want nothing for content the whitelist knows", ups)
	}
	if got, ok := cl.file(remote); !ok || got != ciphertext {
		t.Errorf("%s = %q, %v; the cloud copy should be untouched", remote, got, ok)
	}
	back, ok := st.Entries[local]
	if !ok || back.MD5 != md5Hex([]byte("hello")) || back.Remote != remote {
		t.Errorf("entry = %+v, %v; the whitelist skip should fill it in", back, ok)
	}
	if e := whitelistEntry(t, st, "hello"); e.Source != whitelistSourceMD5 {
		t.Errorf("whitelist source = %q, want %q after the whitelist skip", e.Source, whitelistSourceMD5)
	}

	// A .gpg copy newer than this app's upload is somebody else's even though
	// the whitelist knows the plaintext: with the entry restored the run asks
	// instead of skipping.
	newer := time.Unix(time.Now().Add(time.Hour).Unix(), 0)
	cl.putFileAt(remote, "ENCRYPTED:pw:theirs", newer, newer)
	asked := &askLog{answer: func(Conflict) Action { return Skip }}
	cfg.ResolveConflicts = asked.resolve
	cl.reset()
	res, err = Run(ctx, cl, cfg, st, "pw", nil)
	if err != nil {
		t.Fatalf("third Run: %v", err)
	}
	conflicts := asked.asked(t)
	if len(conflicts) != 1 || !conflicts[0].Encrypted || conflicts[0].Remote != remote {
		t.Fatalf("conflicts = %+v, want the newer .gpg copy asked about", conflicts)
	}
	if res.Uploaded != 0 || res.Conflicts != 1 || res.ConflictSkipped != 1 {
		t.Errorf("result = %+v, want the newer copy left alone", res)
	}
	if got, _ := cl.file(remote); got != "ENCRYPTED:pw:theirs" {
		t.Errorf("%s = %q, want the other device's copy kept", remote, got)
	}
}
