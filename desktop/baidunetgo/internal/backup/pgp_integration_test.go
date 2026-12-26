package backup

import (
	"bytes"
	"context"
	"path"
	"strings"
	"testing"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/pgp"
)

// TestEncryptWithRealPGP checks the encryption the app actually uses: a run
// with Encrypt set and no EncryptStream of its own encrypts through
// internal/pgp (the bridge), and what lands on the netdisk decrypts with
// pgp.Decrypt back to the original bytes.
func TestEncryptWithRealPGP(t *testing.T) {
	const passphrase = "correct horse battery staple"
	dir := t.TempDir()
	files := map[string]string{
		"photo.txt":     strings.Repeat("backup me, please. ", 500) + "\n中文和字节 12345\n",
		"sub/notes.txt": "another file, small one",
		"empty.txt":     "",
	}
	for name, content := range files {
		write(t, dir, name, content)
	}

	cl := newFake()
	before := tempLeftovers(t)
	cfg := Config{
		Dest:    "/备份",
		Folders: []Folder{{Local: dir, Remote: "照片"}},
		Encrypt: true,
		// EncryptStream left nil: the pgp bridge must stand in.
		Parallel: 2,
	}
	res, err := Run(context.Background(), cl, cfg, NewState(), passphrase, nil)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != len(files) || res.Failed != 0 || len(res.Errors) != 0 {
		t.Fatalf("result = %+v, want %d uploaded", res, len(files))
	}
	if len(tempLeftovers(t)) != len(before) {
		t.Errorf("staging files were left behind: before %v, after %v", before, tempLeftovers(t))
	}

	remotes := map[string]string{}
	for _, u := range mustUploads(t, cl) {
		remotes[u.remote] = u.local
	}
	for name, want := range files {
		remote := path.Join("/备份/照片", name+pgp.Suffix)
		if !strings.HasSuffix(remote, ".gpg") {
			t.Fatalf("pgp.Suffix is %q, but the engine appends .gpg", pgp.Suffix)
		}
		if _, ok := remotes[remote]; !ok {
			t.Errorf("%s was not uploaded to %s", name, remote)
			continue
		}
		data, ok := cl.file(remote)
		if !ok || len(data) == 0 {
			t.Errorf("%s is not on the netdisk", remote)
			continue
		}
		var out bytes.Buffer
		if err := pgp.Decrypt(&out, bytes.NewReader([]byte(data)), passphrase); err != nil {
			t.Errorf("pgp.Decrypt(%s): %v", remote, err)
			continue
		}
		if out.String() != want {
			t.Errorf("%s decrypts to %d bytes, want %d", remote, out.Len(), len(want))
		}
		if err := pgp.Decrypt(&bytes.Buffer{}, bytes.NewReader([]byte(data)), "wrong passphrase"); err == nil {
			t.Errorf("%s decrypts with the wrong passphrase", remote)
		}
	}
}

// mustUploads returns the uploads a fake client recorded.
func mustUploads(t *testing.T, cl *fakeClient) []uploadCall {
	t.Helper()
	_, _, uploads := cl.calls()
	if len(uploads) == 0 {
		t.Fatal("no uploads were made")
	}
	return uploads
}
