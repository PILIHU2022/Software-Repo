package updates

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"
)

func TestIsNewer(t *testing.T) {
	cases := []struct {
		current, candidate string
		want               bool
		wantErr            bool
	}{
		{"0.8.3", "0.9.0", true, false},
		{"0.8.10", "0.8.9", false, false},
		{"v0.8.3", "v1.0.0", true, false},
		{"1.0.0", "1.0.0", false, false},
		{"1.2.3", "1.2.2", false, false},
		{"0.8.3", "0.8.3.1", true, false},
		{"0.8.3.1", "0.8.3", false, false},
		{"", "0.9.0", true, false},           // a development build takes the feed's word
		{"0.8.3", "0.9.0-beta", true, false}, // a pre-release tag is ignored
		{"0.8.3", "", false, true},
		{"0.8.3", "最新", false, true},
	}
	for _, c := range cases {
		got, err := isNewer(c.current, c.candidate)
		if (err != nil) != c.wantErr {
			t.Errorf("isNewer(%q, %q) err %v, wantErr %v", c.current, c.candidate, err, c.wantErr)
			continue
		}
		if err == nil && got != c.want {
			t.Errorf("isNewer(%q, %q) = %v, want %v", c.current, c.candidate, got, c.want)
		}
	}
}

// feedServing serves body at /update.json.
func feedServing(t *testing.T, body string, code int) *httptest.Server {
	t.Helper()
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/update.json" {
			http.NotFound(w, r)
			return
		}
		w.WriteHeader(code)
		fmt.Fprint(w, body)
	}))
	t.Cleanup(s.Close)
	return s
}

func TestCheckStandardFeed(t *testing.T) {
	url := `{"linux-amd64": "https://example.com/baidunetgo-0.9.0-linux-amd64.tar.gz"}`
	s := feedServing(t, `{"version": "0.9.0", "notes": "修复若干问题", "date": "2026-11-14", "url": `+url+`, "unknown": 42}`, 200)
	info, err := Check(context.Background(), s.URL+"/update.json", "0.8.3")
	if err != nil {
		t.Fatal(err)
	}
	if info.Version != "0.9.0" || info.Notes != "修复若干问题" {
		t.Errorf("info %+v", info)
	}
	if !info.Newer {
		t.Error("0.9.0 not reported newer than 0.8.3")
	}
	if info.URL != "https://example.com/baidunetgo-0.9.0-linux-amd64.tar.gz" {
		t.Errorf("url %q", info.URL)
	}
}

func TestCheckSimpleFeed(t *testing.T) {
	s := feedServing(t, `{"version":"1.0.0","url":"https://example.com/pkg.tar.gz"}`, 200)
	info, err := Check(context.Background(), s.URL+"/update.json", "1.0.0")
	if err != nil {
		t.Fatal(err)
	}
	if info.Newer {
		t.Error("1.0.0 reported newer than 1.0.0")
	}
	if info.URL != "https://example.com/pkg.tar.gz" {
		t.Errorf("url %q", info.URL)
	}
}

func TestCheckMissingPlatform(t *testing.T) {
	s := feedServing(t, `{"version":"1.0.0","url":{"windows-arm64":"https://example.com/p"}}`, 200)
	_, err := Check(context.Background(), s.URL+"/update.json", "1.0.0")
	if err == nil || !strings.Contains(err.Error(), "下载地址") {
		t.Fatalf("err %v, want a missing-address note", err)
	}
}

func TestCheckErrors(t *testing.T) {
	if _, err := Check(context.Background(), "", "0.8.3"); !errors.Is(err, ErrNotConfigured) {
		t.Fatalf("empty feed err %v, want ErrNotConfigured", err)
	}
	for _, c := range []struct {
		name, body string
		code       int
		want       string
	}{
		{"bad json", "{", 200, "无法解析更新信息"},
		{"no version", `{"url":"https://example.com/p"}`, 200, "版本号"},
		{"bad version", `{"version":"最新","url":"https://example.com/p"}`, 200, "无法解析更新信息"},
		{"no url", `{"version":"1.0.0"}`, 200, "下载地址"},
		{"server error", "gone", 500, "更新地址返回"},
	} {
		s := feedServing(t, c.body, c.code)
		if _, err := Check(context.Background(), s.URL+"/update.json", "0.8.3"); err == nil || !strings.Contains(err.Error(), c.want) {
			t.Errorf("%s: err %v, want it to say %q", c.name, err, c.want)
		}
	}
}

func TestCheckTimeout(t *testing.T) {
	old := checkTimeout
	checkTimeout = 50 * time.Millisecond
	t.Cleanup(func() { checkTimeout = old })
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		time.Sleep(300 * time.Millisecond)
		fmt.Fprint(w, `{"version":"1.0.0","url":"https://example.com/p"}`)
	}))
	defer s.Close()
	if _, err := Check(context.Background(), s.URL, "0.8.3"); err == nil || !strings.Contains(err.Error(), "无法连接更新地址") {
		t.Fatalf("slow feed err %v, want a timeout note", err)
	}
}

func TestDownload(t *testing.T) {
	content := []byte(strings.Repeat("baidunetgo", 10000))
	var srv *httptest.Server
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/pkg.tar.gz":
			w.Header().Set("Content-Length", fmt.Sprint(len(content)))
			w.Write(content)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()

	dest := t.TempDir()
	var calls int
	var lastDone, lastTotal int64
	info := &Info{Version: "1.0.0", URL: srv.URL + "/pkg.tar.gz"}
	got, err := Download(context.Background(), info, dest, func(done, total int64) {
		calls++
		lastDone, lastTotal = done, total
	})
	if err != nil {
		t.Fatal(err)
	}
	if filepath.Base(got) != "pkg.tar.gz" || got != filepath.Join(dest, "pkg.tar.gz") {
		t.Errorf("path %q", got)
	}
	if data, err := os.ReadFile(got); err != nil || string(data) != string(content) {
		t.Errorf("content %d bytes, err %v; want %d", len(data), err, len(content))
	}
	if calls == 0 || lastDone != int64(len(content)) || lastTotal != int64(len(content)) {
		t.Errorf("progress %d calls, last %d/%d", calls, lastDone, lastTotal)
	}
	if _, err := os.Stat(got + ".part"); !os.IsNotExist(err) {
		t.Errorf("a .part file survived: %v", err)
	}
}

func TestDownloadName(t *testing.T) {
	var srv *httptest.Server
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprint(w, "x")
	}))
	defer srv.Close()
	dest := t.TempDir()
	got, err := Download(context.Background(), &Info{Version: "1.2.3", URL: srv.URL + "/"}, dest, nil)
	if err != nil {
		t.Fatal(err)
	}
	want := "baidunetgo-1.2.3-" + runtimeOSArch() + ".bin"
	if filepath.Base(got) != want {
		t.Errorf("name %q, want %q", filepath.Base(got), want)
	}
}

func TestDownloadErrors(t *testing.T) {
	var srv *httptest.Server
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, "no", http.StatusForbidden)
	}))
	defer srv.Close()
	dest := t.TempDir()
	if _, err := Download(context.Background(), nil, dest, nil); err == nil {
		t.Error("nil info downloaded")
	}
	_, err := Download(context.Background(), &Info{Version: "1", URL: srv.URL + "/x"}, dest, nil)
	if err == nil || !strings.Contains(err.Error(), "下载失败") {
		t.Fatalf("err %v, want a 下载失败 note", err)
	}
	ents, _ := os.ReadDir(dest)
	if len(ents) != 0 {
		t.Errorf("a failed download left %v", ents)
	}
}

func TestDownloadCancel(t *testing.T) {
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		time.Sleep(time.Second)
	}))
	defer s.Close()
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	_, err := Download(ctx, &Info{Version: "1", URL: s.URL + "/x"}, t.TempDir(), nil)
	if err == nil || !strings.Contains(err.Error(), "下载失败") {
		t.Fatalf("err %v, want a cancellation note", err)
	}
}

func runtimeOSArch() string { return runtime.GOOS + "-" + runtime.GOARCH }
