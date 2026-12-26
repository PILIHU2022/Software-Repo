package player

import (
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"
)

// fakeProgram writes an executable that does nothing, standing in for a
// player a test must find but never launch for real.
func fakeProgram(t *testing.T, name string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), name)
	if err := os.WriteFile(p, []byte("#!/bin/sh\nexit 0\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestFindImageCustom(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("imv has no Windows build")
	}
	imv := fakeProgram(t, "my-imv")
	got, err := FindImage(imv)
	if err != nil {
		t.Fatalf("FindImage(%q): %v", imv, err)
	}
	if got != imv {
		t.Errorf("FindImage = %q, want the custom %q", got, imv)
	}
}

func TestFindImageCustomMissing(t *testing.T) {
	missing := filepath.Join(t.TempDir(), "not-imv")
	got, err := FindImage(missing)
	if !errors.Is(err, ErrNoImageViewer) {
		t.Fatalf("FindImage(%q) error = %v, want ErrNoImageViewer", missing, err)
	}
	if got != "" {
		t.Errorf("FindImage returned %q with the error", got)
	}
	if !strings.Contains(err.Error(), "imv") {
		t.Errorf("error %q does not name imv", err)
	}
}

func TestFindImageCustomNotExecutable(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("Windows keeps no execute bit")
	}
	p := filepath.Join(t.TempDir(), "imv")
	if err := os.WriteFile(p, []byte("not a program"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := FindImage(p); !errors.Is(err, ErrNoImageViewer) {
		t.Fatalf("FindImage(non-executable) error = %v, want ErrNoImageViewer", err)
	}
}

func TestFindImageFromPath(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("LookPath and execute bits differ there")
	}
	dir := t.TempDir()
	imv := filepath.Join(dir, "imv")
	if err := os.WriteFile(imv, []byte("#!/bin/sh\nexit 0\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", dir)
	got, err := FindImage("")
	if err != nil {
		t.Fatalf("FindImage from PATH: %v", err)
	}
	if got != imv {
		t.Errorf("FindImage = %q, want %q", got, imv)
	}
}

func TestImageCandidates(t *testing.T) {
	linux := imageCandidates("linux")
	for _, want := range []string{"/usr/bin/imv", "/usr/local/bin/imv", "/snap/bin/imv"} {
		if !contains(linux, want) {
			t.Errorf("Linux candidates %q lack %q", linux, want)
		}
	}
	mac := imageCandidates("darwin")
	for _, want := range []string{"/opt/homebrew/bin/imv", "/usr/local/bin/imv"} {
		if !contains(mac, want) {
			t.Errorf("macOS candidates %q lack %q", mac, want)
		}
	}
	if got := imageCandidates("windows"); got != nil {
		t.Errorf("Windows candidates = %q, want none", got)
	}
}

func contains(list []string, s string) bool {
	for _, v := range list {
		if v == s {
			return true
		}
	}
	return false
}

func TestArgsImage(t *testing.T) {
	titled := ArgsImage("/tmp/照片.png", "照片.png")
	want := []string{"-w", "照片.png", "--", "/tmp/照片.png"}
	if len(titled) != len(want) {
		t.Fatalf("ArgsImage = %q, want %q", titled, want)
	}
	for i := range want {
		if titled[i] != want[i] {
			t.Fatalf("ArgsImage = %q, want %q", titled, want)
		}
	}
	// -t is imv's slideshow duration, not a title: it must never appear.
	for _, a := range titled {
		if a == "-t" {
			t.Errorf("ArgsImage passes -t, which is imv's slideshow duration")
		}
	}

	untitled := ArgsImage("/tmp/a.png", "")
	if len(untitled) != 2 || untitled[0] != "--" || untitled[1] != "/tmp/a.png" {
		t.Errorf("ArgsImage without title = %q, want [-- /tmp/a.png]", untitled)
	}
}

// TestOpenImageRemovesTempFile checks the ownership OpenImage documents: the
// picture the caller downloaded for imv is gone once imv exits.
func TestOpenImageRemovesTempFile(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("the stand-in is a shell script")
	}
	imv := fakeProgram(t, "imv")
	pic := filepath.Join(t.TempDir(), "照片.png")
	if err := os.WriteFile(pic, []byte("not really a png"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := OpenImage(imv, pic, "照片.png"); err != nil {
		t.Fatalf("OpenImage: %v", err)
	}
	deadline := time.Now().Add(5 * time.Second)
	for {
		if _, err := os.Stat(pic); errors.Is(err, os.ErrNotExist) {
			return
		}
		if time.Now().After(deadline) {
			t.Fatalf("OpenImage left %q behind after imv exited", pic)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

// TestOpenImageStartFailureRemovesTempFile: if imv cannot start at all, the
// caller gets an error and still loses no temp file.
func TestOpenImageStartFailureRemovesTempFile(t *testing.T) {
	pic := filepath.Join(t.TempDir(), "a.png")
	if err := os.WriteFile(pic, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	err := OpenImage(filepath.Join(t.TempDir(), "missing-imv"), pic, "a.png")
	if err == nil {
		t.Fatal("OpenImage with a missing program returned no error")
	}
	if !strings.Contains(err.Error(), "imv") {
		t.Errorf("error %q does not name imv", err)
	}
	if _, statErr := os.Stat(pic); !errors.Is(statErr, os.ErrNotExist) {
		t.Errorf("OpenImage left %q behind after failing to start", pic)
	}
}
