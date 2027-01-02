package updates

import (
	"archive/tar"
	"archive/zip"
	"bytes"
	"compress/gzip"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// fakeBinary is what a package holds for the app: text, not a real binary,
// as an install replaces the file's bytes without ever running them.
const fakeBinary = "假装是新的二进制"

// targetBinary is what the app's file holds before an install.
const targetBinary = "旧的二进制"

// writeTarGz writes a gzipped tar package holding files, keyed by their paths
// in the package, at path.
func writeTarGz(t *testing.T, path string, files map[string]string) {
	t.Helper()
	var buf bytes.Buffer
	gz := gzip.NewWriter(&buf)
	tw := tar.NewWriter(gz)
	for name, body := range files {
		hdr := &tar.Header{Name: name, Mode: 0o755, Size: int64(len(body)), Typeflag: tar.TypeReg}
		if err := tw.WriteHeader(hdr); err != nil {
			t.Fatal(err)
		}
		if _, err := tw.Write([]byte(body)); err != nil {
			t.Fatal(err)
		}
	}
	if err := tw.Close(); err != nil {
		t.Fatal(err)
	}
	if err := gz.Close(); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, buf.Bytes(), 0o644); err != nil {
		t.Fatal(err)
	}
}

// writeZip writes a zip package holding files at path.
func writeZip(t *testing.T, path string, files map[string]string) {
	t.Helper()
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	for name, body := range files {
		f, err := zw.Create(name)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := f.Write([]byte(body)); err != nil {
			t.Fatal(err)
		}
	}
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, buf.Bytes(), 0o644); err != nil {
		t.Fatal(err)
	}
}

// installedApp makes a folder holding the app's binary as it runs now, and
// returns the folder and the binary's path.
func installedApp(t *testing.T) (dir, exe string) {
	t.Helper()
	dir = t.TempDir()
	exe = filepath.Join(dir, "baidunetgo")
	if err := os.WriteFile(exe, []byte(targetBinary), 0o755); err != nil {
		t.Fatal(err)
	}
	return dir, exe
}

// tempFiles lists dir's files whose name starts with start, to check that a
// failed install left nothing behind.
func tempFiles(t *testing.T, dir, start string) []string {
	t.Helper()
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	var out []string
	for _, e := range entries {
		if strings.HasPrefix(e.Name(), start) {
			out = append(out, e.Name())
		}
	}
	return out
}

// checkInstalled checks the app's file now holds body at 0755, and that the
// file it replaced is kept as .old.
func checkInstalled(t *testing.T, dir, exe string) {
	t.Helper()
	data, err := os.ReadFile(exe)
	if err != nil || string(data) != fakeBinary {
		t.Errorf("binary %q, %v", data, err)
	}
	info, err := os.Stat(exe)
	if err != nil {
		t.Fatal(err)
	}
	if perm := info.Mode().Perm(); perm != 0o755 {
		t.Errorf("mode %v, want 0755", perm)
	}
	old, err := os.ReadFile(exe + ".old")
	if err != nil || string(old) != targetBinary {
		t.Errorf("old binary %q, %v", old, err)
	}
	if left := tempFiles(t, dir, ".baidunetgo.install-"); len(left) > 0 {
		t.Errorf("temporary files left behind: %q", left)
	}
}

// TestInstallToTarGz replaces the app with the binary from a tar.gz package
// holding it in a folder, keeping the replaced file as .old.
func TestInstallToTarGz(t *testing.T) {
	dir, exe := installedApp(t)
	// The app's folder in the package, plus a deeper copy of the same name,
	// which the shallower one wins over.
	archive := filepath.Join(t.TempDir(), "baidunetgo-9.9.9-linux-amd64.tar.gz")
	writeTarGz(t, archive, map[string]string{
		"baidunetgo/baidunetgo":       fakeBinary,
		"baidunetgo/extra/baidunetgo": "不该被选中的二进制",
		"baidunetgo/install.sh":       "#!/bin/sh\n",
	})

	got, err := installTo(archive, exe)
	if err != nil {
		t.Fatalf("installTo: %v", err)
	}
	if got != exe {
		t.Errorf("installed to %q, want %q", got, exe)
	}
	checkInstalled(t, dir, exe)
}

// TestInstallToZip does the same with a zip package.
func TestInstallToZip(t *testing.T) {
	dir, exe := installedApp(t)
	archive := filepath.Join(t.TempDir(), "BaiduNetGo-9.9.9-windows-amd64.zip")
	writeZip(t, archive, map[string]string{
		"BaiduNetGo/baidunetgo": fakeBinary,
		"BaiduNetGo/readme.txt": "readme",
	})

	if _, err := installTo(archive, exe); err != nil {
		t.Fatalf("installTo: %v", err)
	}
	checkInstalled(t, dir, exe)
}

// TestInstallToMissingBinary asks for a package that holds no file of the
// app's name and expects an error saying which name it looked for.
func TestInstallToMissingBinary(t *testing.T) {
	dir, exe := installedApp(t)
	archive := filepath.Join(t.TempDir(), "pkg.tar.gz")
	writeTarGz(t, archive, map[string]string{"app/other": "不是它"})

	_, err := installTo(archive, exe)
	if err == nil {
		t.Fatal("installTo succeeded without the app's binary")
	}
	if !strings.Contains(err.Error(), "baidunetgo") {
		t.Errorf("error %q does not name the binary", err)
	}
	data, readErr := os.ReadFile(exe)
	if readErr != nil || string(data) != targetBinary {
		t.Errorf("the app was changed by a failed install: %q, %v", data, readErr)
	}
	if left := tempFiles(t, dir, ".baidunetgo.install-"); len(left) > 0 {
		t.Errorf("temporary files left behind: %q", left)
	}
}

// TestInstallToUnsupportedPackage refuses what this code cannot unpack, such
// as a .dmg, and says it must be installed by hand.
func TestInstallToUnsupportedPackage(t *testing.T) {
	_, exe := installedApp(t)
	archive := filepath.Join(t.TempDir(), "BaiduNetGo-9.9.9.dmg")
	if err := os.WriteFile(archive, []byte("dmg"), 0o644); err != nil {
		t.Fatal(err)
	}
	_, err := installTo(archive, exe)
	if err == nil {
		t.Fatal("installTo unpacked a dmg")
	}
	if !strings.Contains(err.Error(), "手动安装") {
		t.Errorf("error %q does not send the user to a manual install", err)
	}
}

// TestInstallToReadOnlyDir expects a folder the user cannot write, as a
// package manager's install under /opt is, to be refused with a note about
// the package manager rather than a partial write.
func TestInstallToReadOnlyDir(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("root writes a read-only folder, so the check cannot fail")
	}
	dir, exe := installedApp(t)
	archive := filepath.Join(t.TempDir(), "pkg.tar.gz")
	writeTarGz(t, archive, map[string]string{"app/baidunetgo": fakeBinary})
	if err := os.Chmod(dir, 0o500); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.Chmod(dir, 0o700) })

	_, err := installTo(archive, exe)
	if err == nil {
		t.Fatal("installTo wrote into a folder it cannot write")
	}
	for _, want := range []string{"pacman", "包管理器"} {
		if !strings.Contains(err.Error(), want) {
			t.Errorf("error %q does not mention %q", err, want)
		}
	}
	data, readErr := os.ReadFile(exe)
	if readErr != nil || string(data) != targetBinary {
		t.Errorf("the app was changed by a failed install: %q, %v", data, readErr)
	}
	if left := tempFiles(t, dir, ".baidunetgo.install-"); len(left) > 0 {
		t.Errorf("temporary files left behind: %q", left)
	}
}

func TestInstallToUpdatesBundleSiblings(t *testing.T) {
	dir, exe := installedApp(t)
	oldLib := filepath.Join(dir, "lib", "libbngcore.so")
	keepLib := filepath.Join(dir, "lib", "unrelated.so")
	asset := filepath.Join(dir, "data", "flutter_assets", "AssetManifest.json")
	for _, f := range []string{oldLib, keepLib, asset} {
		if err := os.MkdirAll(filepath.Dir(f), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(f, []byte("old"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	archive := filepath.Join(t.TempDir(), "BaiduNetGo-9.9.9-linux-amd64.tar.gz")
	writeTarGz(t, archive, map[string]string{
		"bundle/baidunetgo":                             fakeBinary,
		"bundle/lib/libbngcore.so":                      "new-core",
		"bundle/lib/unrelated.so":                       "new-unrelated",
		"bundle/data/flutter_assets/AssetManifest.json": "new-asset",
		"bundle/readme.txt":                             "untouched-top-level-file",
	})
	if _, err := installTo(archive, exe); err != nil {
		t.Fatalf("installTo: %v", err)
	}
	checkInstalled(t, dir, exe)
	for path, want := range map[string]string{
		oldLib:  "new-core",
		keepLib: "new-unrelated",
		asset:   "new-asset",
	} {
		got, err := os.ReadFile(path)
		if err != nil || string(got) != want {
			t.Errorf("%s = %q (%v), want %q", path, got, err, want)
		}
	}
	if _, err := os.Stat(filepath.Join(dir, "readme.txt")); !os.IsNotExist(err) {
		t.Errorf("top-level non-lib/data file must not be copied into the app directory: %v", err)
	}
	if left := tempFiles(t, filepath.Join(dir, "lib"), ".bng-part-"); len(left) > 0 {
		t.Errorf("temporary bundle files left behind: %q", left)
	}
}

// TestCanInstallOn checks which platforms may install in place.
func TestCanInstallOn(t *testing.T) {
	for goos, want := range map[string]bool{
		"linux":   true,
		"windows": false,
		"darwin":  false,
	} {
		if got := canInstallOn(goos); got != want {
			t.Errorf("canInstallOn(%q) = %v, want %v", goos, got, want)
		}
	}
}
