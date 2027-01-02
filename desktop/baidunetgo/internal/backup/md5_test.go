package backup

import (
	"context"
	"os"
	"path"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// upperMD5Client is a fake netdisk whose listings spell every MD5 in upper case
// with spaces around it, as some netdisk responses (or a state cached by
// another client) may. The engine must treat that as the same content, not as
// a difference that turns into a conflict with two identical-looking checksums.
type upperMD5Client struct{ *fakeClient }

func (c upperMD5Client) List(ctx context.Context, dir string) ([]RemoteFile, error) {
	files, err := c.fakeClient.List(ctx, dir)
	if err != nil {
		return nil, err
	}
	for i := range files {
		if files[i].MD5 != "" {
			files[i].MD5 = " " + strings.ToUpper(files[i].MD5) + " "
		}
	}
	return files, nil
}

// TestCloudMD5CaseIsNotAConflict checks the root cause of a conflict page that
// said 同名但内容不同 while both MD5s were the same: an upper-case/spaced cloud
// checksum is a spelling difference, so the file is skipped as already backed
// up, while a real content difference is still a conflict.
func TestCloudMD5CaseIsNotAConflict(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "hello")
	write(t, dir, "c.txt", "mine")
	base := path.Join("/备份", filepath.Base(dir))
	cl := newFake()
	cl.putFile(path.Join(base, "a.txt"), "hello")  // another device uploaded the same content
	cl.putFile(path.Join(base, "c.txt"), "theirs") // a real difference
	asked := &askLog{answer: func(Conflict) Action { return Skip }}
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir}}, ResolveConflicts: asked.resolve}
	res, err := Run(context.Background(), upperMD5Client{cl}, cfg, NewState(), "", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 2 || res.Conflicts != 1 || res.ConflictSkipped != 1 {
		t.Fatalf("result = %+v, want a.txt skipped by content, c.txt a skipped conflict and nothing uploaded", res)
	}
	conflicts := asked.asked(t)
	if len(conflicts) != 1 || conflicts[0].Remote != path.Join(base, "c.txt") {
		t.Errorf("conflicts = %+v, want only the file whose content really differs", conflicts)
	}
	if conflicts[0].LocalMD5 != md5Hex([]byte("mine")) || conflicts[0].RemoteMD5 != md5Hex([]byte("theirs")) {
		t.Errorf("conflict MD5s = local %q remote %q, want lowercase hex on both sides", conflicts[0].LocalMD5, conflicts[0].RemoteMD5)
	}
}

// TestStateMD5CaseIsNormalized checks the fast path and the recorded state: an
// entry whose MD5 is upper case with spaces still matches a cloud listing that
// spells it the same way, so nothing is hashed, uploaded or asked about.
func TestStateMD5CaseIsNormalized(t *testing.T) {
	dir := t.TempDir()
	local := write(t, dir, "a.txt", "hello")
	remote := "/备份/照片/a.txt"
	info, err := os.Stat(local)
	if err != nil {
		t.Fatal(err)
	}
	cl := newFake()
	cl.putFile(remote, "hello")
	st := NewState()
	st.Entries[local] = Entry{
		Size: info.Size(), ModNano: info.ModTime().UnixNano(), Remote: remote,
		MD5: " " + strings.ToUpper(md5Hex([]byte("hello"))) + " ", At: time.Now(),
	}
	asked := &askLog{}
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}, ResolveConflicts: asked.resolve}
	res, err := Run(context.Background(), upperMD5Client{cl}, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 1 || res.Conflicts != 0 {
		t.Errorf("result = %+v, want the unchanged file skipped with no conflict", res)
	}
	asked.none(t)

	// A changed local file is still uploaded over the app's own copy: the
	// upper-case state entry matches the upper-case listing, so it is ours.
	write(t, dir, "a.txt", "hello again")
	cl.reset()
	res, err = Run(context.Background(), upperMD5Client{cl}, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 1 || res.Conflicts != 0 || res.Failed != 0 {
		t.Errorf("second result = %+v, want the changed file uploaded without a conflict", res)
	}
}

// TestWhitelistMD5CaseIsNormalized checks that a content skipped through the
// whitelist still matches a cloud listing that spells the MD5 in upper case.
func TestWhitelistMD5CaseIsNormalized(t *testing.T) {
	dir := t.TempDir()
	local := write(t, dir, "a.txt", "hello")
	ctx := context.Background()
	cl := newFake()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	st := NewState()
	if _, err := Run(ctx, cl, cfg, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	delete(st.Entries, local)
	asked := &askLog{answer: func(Conflict) Action { return Skip }}
	cfg.ResolveConflicts = asked.resolve
	res, err := Run(ctx, upperMD5Client{cl}, cfg, st, "", nil)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 1 || res.Conflicts != 0 {
		t.Errorf("result = %+v, want the file skipped by the whitelist with no conflict", res)
	}
	asked.none(t)
}

// TestRemovableMismatchIgnoresMD5Case checks that the deleted-file guard also
// compares the recorded MD5 with the cloud one ignoring case and spaces.
func TestRemovableMismatchIgnoresMD5Case(t *testing.T) {
	sum := md5Hex([]byte("hello"))
	entry := Entry{Remote: "/备份/a.txt", MD5: " " + strings.ToUpper(sum) + " "}
	if why := removableMismatch(entry, remoteMeta{md5: sum, size: 5}); why != "" {
		t.Errorf("removableMismatch on the same content = %q, want no complaint", why)
	}
	if why := removableMismatch(entry, remoteMeta{md5: md5Hex([]byte("other")), size: 5}); why == "" {
		t.Error("removableMismatch accepted a changed cloud copy")
	}
}
