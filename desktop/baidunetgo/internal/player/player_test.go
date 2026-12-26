package player

import (
	"bytes"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"sync"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/fakepan"
)

const sampleURL = "http://127.0.0.1:1234/token/a.mkv"

func TestPlayerArgs(t *testing.T) {
	mpv := MPV.Args(sampleURL, "电影.mkv")
	for _, required := range []string{"--force-window=yes", "--demuxer-seekable-cache=no", "--force-media-title=电影.mkv"} {
		if !slices.Contains(mpv, required) {
			t.Errorf("missing %s in %q", required, mpv)
		}
	}
	if len(mpv) < 2 || !slices.Equal(mpv[len(mpv)-2:], []string{"--", sampleURL}) {
		t.Fatalf("mpv args %q", mpv)
	}
	for _, k := range []Kind{VLC, PotPlayer} {
		if got := k.Args(sampleURL, "movie"); !slices.Equal(got, []string{sampleURL}) {
			t.Errorf("%s args %q", k, got)
		}
	}
	if got := IINA.Args(sampleURL, "movie"); !slices.Equal(got, []string{"--mpv-demuxer-seekable-cache=no", sampleURL}) {
		t.Errorf("IINA args %q", got)
	}
	for _, k := range []Kind{MPV, IINA, VLC, PotPlayer} {
		for _, remote := range []string{"https://pan.baidu.com/movie", "http://127.0.0.1:1234@remote.example:80/file", sampleURL + "?cookie=private"} {
			if k.Args(remote, "movie") != nil {
				t.Errorf("%s accepted a non-stream URL", k)
			}
		}
	}
}

func TestPlayerPaths(t *testing.T) {
	if slices.Contains(Choices(), PotPlayer) != (runtime.GOOS == "windows") {
		t.Fatal("PotPlayer should only appear on Windows")
	}
	if slices.Contains(Choices(), IINA) != (runtime.GOOS == "darwin") {
		t.Fatal("wrong platform choices")
	}
	exe, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	for _, k := range Choices() {
		if _, err := k.Find(exe); err != nil {
			t.Error(err)
		}
		if _, err := k.Find(filepath.Join(dir, "missing")); err == nil {
			t.Errorf("%s ignored missing custom path", k)
		}
		if _, err := k.Find(dir); err == nil {
			t.Errorf("%s accepted directory", k)
		}
		if err := k.Play(filepath.Join(dir, "missing"), sampleURL, "movie", nil); err == nil {
			t.Errorf("%s ignored launch failure", k)
		}
	}
}

// The external player should only see the local URL.
func TestMPVStreams(t *testing.T) {
	mpv, err := MPV.Find("")
	if err != nil {
		t.Skip("mpv not installed")
	}
	wav := fakepan.SampleWAV(0.5)
	var mu sync.Mutex
	var got http.Header
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		got = r.Header.Clone()
		mu.Unlock()
		http.ServeContent(w, r, "a.wav", time.Time{}, bytes.NewReader(wav))
	}))
	defer srv.Close()
	args := append([]string{"--ao=null", "--vo=null", "--really-quiet", "--no-config"}, MPV.Args(srv.URL+"/a.wav", "a")...)
	cmd := exec.Command(mpv, args...)
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("mpv: %v\n%s", err, out)
	}
	mu.Lock()
	defer mu.Unlock()
	if got == nil || got.Get("Cookie") != "" || got.Get("Authorization") != "" {
		t.Errorf("mpv sent %v", got)
	}
}
