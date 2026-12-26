package stream

import (
	"bytes"
	"context"
	"io"
	"math/rand"
	"mime"
	"net/http"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/fakepan"
)

func TestServesOpenRanges(t *testing.T) {
	srv := fakepan.New()
	defer srv.Close()
	data := make([]byte, 5*chunk+777)
	rand.New(rand.NewSource(2)).Read(data)
	srv.Add(fakepan.Node{Path: "/影片.mkv", Data: data, Category: 1})
	c := baidu.OpenAt(baidu.Credentials{BDUSS: "x", UID: 1}, srv.URL)
	s, err := Start(c, baidu.Expired)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	u := s.URL("/影片.mkv", int64(len(data)))
	for _, tc := range []struct {
		rng    string
		want   []byte
		status int
	}{
		{"", data, 200},
		{"bytes=0-", data, 206},
		{"bytes=3000000-", data[3000000:], 206},
		{"bytes=100-199", data[100:200], 206},
		{"bytes=-500", data[len(data)-500:], 206},
	} {
		req, _ := http.NewRequest("GET", u, nil)
		if tc.rng != "" {
			req.Header.Set("Range", tc.rng)
		}
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		got, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		if resp.StatusCode != tc.status || !bytes.Equal(got, tc.want) {
			t.Errorf("%q: %s, %d bytes, want %d", tc.rng, resp.Status, len(got), len(tc.want))
		}
	}
	resp, _ := http.Get(s.URL("/影片.mkv", 10)[:len("http://")+len(s.ln.Addr().String())] + "/guess/x")
	if resp.StatusCode != 404 {
		t.Error("an unknown token was served")
	}
}

func TestPreviewURLLifetime(t *testing.T) {
	srv := fakepan.New()
	defer srv.Close()
	c := baidu.OpenAt(baidu.Credentials{BDUSS: "x", UID: 1}, srv.URL)
	s, err := Start(c, baidu.Expired)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	first, release := s.PreviewURL("/README.md", 166)
	other, closeOther := s.PreviewURL("/README.md", 166)
	defer closeOther()
	release()
	release()
	for addr, status := range map[string]int{first: 404, other: 200} {
		r, err := http.Head(addr)
		if err != nil {
			t.Fatal(err)
		}
		r.Body.Close()
		if r.StatusCode != status {
			t.Errorf("got %d, want %d", r.StatusCode, status)
		}
	}
}

type waitingSource struct {
	started   chan int64
	cancelled chan struct{}
}

func (s *waitingSource) DownloadURL(context.Context, string) (string, error) { return "link", nil }
func (s *waitingSource) Fetch(ctx context.Context, _ string, _, n int64) (*http.Response, error) {
	s.started <- n
	<-ctx.Done()
	s.cancelled <- struct{}{}
	return nil, ctx.Err()
}

func TestPreviewReleaseCancelsRead(t *testing.T) {
	src := &waitingSource{make(chan int64, 4), make(chan struct{}, 4)}
	s, err := Start(src, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	u, release := s.PreviewURL("/card.mp4", 10*chunk)
	defer release()
	go func() {
		if r, err := http.Get(u); err == nil {
			r.Body.Close()
		}
	}()
	select {
	case n := <-src.started:
		if n > 256<<10 {
			t.Fatalf("read %d bytes for a hover frame", n)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("no preview request")
	}
	release()
	select {
	case <-src.cancelled:
	case <-time.After(3 * time.Second):
		t.Fatal("release left a range request running")
	}
}

// TestPictureMimeTypes checks the init() registrations that serveHTTP's
// mime.TypeByExtension relies on; unregistered picture types would be sent
// as application/octet-stream and refused by image decoders.
func TestPictureMimeTypes(t *testing.T) {
	for ext, want := range map[string]string{
		".heic": "image/heic",
		".heif": "image/heif",
		".avif": "image/avif",
		".jfif": "image/jpeg",
		".webp": "image/webp",
		".tiff": "image/tiff",
		".svg":  "image/svg+xml",
	} {
		if got := mime.TypeByExtension(ext); got != want {
			t.Errorf("mime.TypeByExtension(%q) = %q, want %q", ext, got, want)
		}
	}
}
