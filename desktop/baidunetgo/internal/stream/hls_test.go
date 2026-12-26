package stream

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

// hlsTestServer makes a Server that only serves HLS, and lets the tests
// fetch the transcoder's addresses, which are loopback in a test.
func hlsTestServer(t *testing.T) *Server {
	t.Helper()
	old := hlsURLAllowed
	hlsURLAllowed = func(u *url.URL) bool { return u.Hostname() == "127.0.0.1" }
	t.Cleanup(func() { hlsURLAllowed = old })
	return &Server{hls: map[string]*hlsVideo{}}
}

// call runs one request through the server's handler.
func call(s *Server, method, target string, hdr http.Header) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, target, nil)
	for k, vs := range hdr {
		for _, v := range vs {
			req.Header.Add(k, v)
		}
	}
	rec := httptest.NewRecorder()
	s.ServeHTTP(rec, req)
	return rec
}

// playlistLines returns the addresses a rewritten playlist names.
func playlistLines(body string) []string {
	var out []string
	for _, line := range strings.Split(body, "\n") {
		if strings.HasPrefix(line, "http://") {
			out = append(out, line)
		}
	}
	return out
}

func TestHLSPlaylistAndSegments(t *testing.T) {
	var rangeSeen string
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/seg0", "/seg1":
			rangeSeen = r.Header.Get("Range")
			w.Header().Set("Content-Type", "video/mp2t")
			w.Write([]byte("segment-" + strings.TrimPrefix(r.URL.Path, "/")))
		case "/key":
			w.Write([]byte("0123456789abcdef"))
		default:
			http.NotFound(w, r)
		}
	}))
	defer up.Close()

	s := hlsTestServer(t)
	playlist := "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-KEY:METHOD=AES-128,URI=\"" + up.URL + "/key\"\n#EXTINF:2,\n" +
		up.URL + "/seg0\n#EXTINF:2,\n" + up.URL + "/seg1\n#EXT-X-ENDLIST\n"
	urls := s.AddHLS("movie.mp4", []HLSQuality{{Type: "M3U8_AUTO_720", Label: "高清 720P"}}, func(ctx context.Context, q string) ([]byte, error) {
		return []byte(playlist), nil
	})
	rec := call(s, "GET", urls["M3U8_AUTO_720"], nil)
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), "#EXTM3U") {
		t.Fatalf("playlist = %d %q", rec.Code, rec.Body.String())
	}
	lines := playlistLines(rec.Body.String())
	if len(lines) != 2 {
		t.Fatalf("addresses = %v", lines)
	}
	if !strings.Contains(rec.Body.String(), "/raw/") {
		t.Fatalf("key was not proxied: %q", rec.Body.String())
	}
	// The key.
	for _, line := range strings.Split(rec.Body.String(), "\n") {
		if strings.Contains(line, `URI="`) {
			target := line[strings.Index(line, `URI="`)+5 : strings.LastIndex(line, `"`)]
			r := call(s, "GET", target, nil)
			if r.Code != 200 || r.Body.String() != "0123456789abcdef" {
				t.Fatalf("key = %d %q", r.Code, r.Body.String())
			}
		}
	}
	// A segment, with the player's range passed through.
	hdr := http.Header{"Range": {"bytes=0-3"}}
	r := call(s, "GET", lines[1], hdr)
	if r.Code != 200 || r.Body.String() != "segment-seg1" {
		t.Fatalf("segment = %d %q", r.Code, r.Body.String())
	}
	if rangeSeen != "bytes=0-3" {
		t.Fatalf("range = %q", rangeSeen)
	}
	// HEAD does not carry the body.
	r = call(s, "HEAD", lines[0], nil)
	if r.Code != 200 || r.Body.Len() != 0 {
		t.Fatalf("head = %d %q", r.Code, r.Body.String())
	}
	// Unknown generation and index are 404s.
	bad := strings.Replace(lines[0], "/seg/", "/seg/999", 1)
	if r := call(s, "GET", bad, nil); r.Code != 404 {
		t.Fatalf("bad gen = %d", r.Code)
	}
	bad = strings.TrimSuffix(lines[0], "0") + "9"
	if r := call(s, "GET", bad, nil); r.Code != 404 {
		t.Fatalf("bad idx = %d", r.Code)
	}
}

func TestHLSSegmentRefreshesExpiredPlaylist(t *testing.T) {
	var expires atomic.Bool
	var fetches atomic.Int32
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/new" {
			w.Write([]byte("fresh-segment"))
			return
		}
		http.Error(w, "expired", http.StatusForbidden)
	}))
	defer up.Close()

	s := hlsTestServer(t)
	fetch := func(ctx context.Context, q string) ([]byte, error) {
		fetches.Add(1)
		name := "/old"
		if expires.Load() {
			name = "/new"
		}
		return []byte("#EXTM3U\n#EXTINF:2,\n" + up.URL + name + "\n#EXT-X-ENDLIST\n"), nil
	}
	urls := s.AddHLS("movie.mp4", []HLSQuality{{Type: "M3U8_AUTO_480"}}, fetch)
	rec := call(s, "GET", urls["M3U8_AUTO_480"], nil)
	lines := playlistLines(rec.Body.String())
	if len(lines) != 1 {
		t.Fatalf("addresses = %v", lines)
	}
	// The old address answers 403; the player still gets the segment from
	// the refreshed playlist.
	expires.Store(true)
	r := call(s, "GET", lines[0], nil)
	if r.Code != 200 || r.Body.String() != "fresh-segment" {
		t.Fatalf("refreshed = %d %q", r.Code, r.Body.String())
	}
	if fetches.Load() != 2 { // the first load and the refresh after the 403
		t.Fatalf("fetches = %d", fetches.Load())
	}
	// The old generation now points at the new one: the next segment of the
	// same playlist costs no further netdisk request.
	r = call(s, "GET", lines[0], nil)
	if r.Code != 200 || r.Body.String() != "fresh-segment" {
		t.Fatalf("replacement = %d %q", r.Code, r.Body.String())
	}
	if fetches.Load() != 2 {
		t.Fatalf("fetches after replacement = %d", fetches.Load())
	}
}

func TestHLSRejectsForeignAddresses(t *testing.T) {
	old := hlsURLAllowed
	hlsURLAllowed = func(u *url.URL) bool { return false }
	t.Cleanup(func() { hlsURLAllowed = old })
	s := &Server{hls: map[string]*hlsVideo{}}
	urls := s.AddHLS("v", []HLSQuality{{Type: "q"}}, func(ctx context.Context, q string) ([]byte, error) {
		return []byte("#EXTM3U\n#EXTINF:2,\nhttps://evil.example/x\n#EXT-X-ENDLIST\n"), nil
	})
	rec := call(s, "GET", urls["q"], nil)
	if !strings.Contains(rec.Body.String(), "https://evil.example/x") {
		t.Fatalf("foreign address should be left for the player, got %q", rec.Body.String())
	}
}

func TestHLSNotAPlaylist(t *testing.T) {
	fastRetries(t, 1)
	s := hlsTestServer(t)
	urls := s.AddHLS("v", []HLSQuality{{Type: "q"}}, func(ctx context.Context, q string) ([]byte, error) {
		return []byte(`{"errno":133}`), nil
	})
	rec := call(s, "GET", urls["q"], nil)
	if rec.Code != http.StatusBadGateway {
		t.Fatalf("status = %d body %q", rec.Code, rec.Body.String())
	}
}

func TestHLSFetchError(t *testing.T) {
	fastRetries(t, 1)
	s := hlsTestServer(t)
	urls := s.AddHLS("v", []HLSQuality{{Type: "q"}}, func(ctx context.Context, q string) ([]byte, error) {
		return nil, errors.New("网盘拒绝了请求")
	})
	rec := call(s, "GET", urls["q"], nil)
	if rec.Code != http.StatusBadGateway || !strings.Contains(rec.Body.String(), "网盘拒绝了请求") {
		t.Fatalf("status = %d body %q", rec.Code, rec.Body.String())
	}
}

func TestHLSUnknownToken(t *testing.T) {
	s := hlsTestServer(t)
	if r := call(s, "GET", "http://x/hls/nope/q.m3u8", nil); r.Code != 404 {
		t.Fatalf("status = %d", r.Code)
	}
}

func TestHLSPathEscapesQuality(t *testing.T) {
	s := hlsTestServer(t)
	urls := s.AddHLS("v", []HLSQuality{{Type: "M3U8_AUTO_720"}}, func(ctx context.Context, q string) ([]byte, error) {
		return []byte("#EXTM3U\n"), nil
	})
	if !strings.Contains(urls["M3U8_AUTO_720"], "M3U8_AUTO_720.m3u8") {
		t.Fatalf("url = %q", urls["M3U8_AUTO_720"])
	}
}

// TestHLSPlaylistIsReused: a player asks for the playlist again every time
// it seeks, and a switch opens at the watched position, so the answer is
// kept for a while instead of costing a netdisk call per request.
func TestHLSPlaylistIsReused(t *testing.T) {
	old := hlsPlaylistTTL
	hlsPlaylistTTL = time.Minute
	t.Cleanup(func() { hlsPlaylistTTL = old })

	var fetches atomic.Int32
	s := hlsTestServer(t)
	urls := s.AddHLS("v", []HLSQuality{{Type: "q"}}, func(ctx context.Context, q string) ([]byte, error) {
		fetches.Add(1)
		return []byte("#EXTM3U\n#EXTINF:2,\nhttps://127.0.0.1/seg\n#EXT-X-ENDLIST\n"), nil
	})
	for i := 0; i < 3; i++ {
		rec := call(s, "GET", urls["q"], nil)
		if rec.Code != 200 {
			t.Fatalf("load %d = %d %q", i, rec.Code, rec.Body.String())
		}
	}
	if got := fetches.Load(); got != 1 {
		t.Fatalf("fetches = %d, want 1 while the playlist is fresh", got)
	}

	// Once it is old, the next load asks the netdisk again.
	hlsPlaylistTTL = 0
	call(s, "GET", urls["q"], nil)
	if got := fetches.Load(); got != 2 {
		t.Fatalf("fetches after expiry = %d, want 2", got)
	}
}

// TestHLSPlaylistFetchIsShared: two requests for one quality while it is
// being fetched (a switch and the initial load, say) wait for that one
// fetch rather than asking the netdisk twice.
func TestHLSPlaylistFetchIsShared(t *testing.T) {
	var fetches atomic.Int32
	started := make(chan struct{}, 2)
	release := make(chan struct{})
	s := hlsTestServer(t)
	urls := s.AddHLS("v", []HLSQuality{{Type: "q"}}, func(ctx context.Context, q string) ([]byte, error) {
		fetches.Add(1)
		started <- struct{}{}
		<-release
		return []byte("#EXTM3U\n"), nil
	})

	done := make(chan int, 2)
	go func() { done <- call(s, "GET", urls["q"], nil).Code }()
	<-started
	go func() { done <- call(s, "GET", urls["q"], nil).Code }()
	// Give the second request time to arrive and join the fetch in flight.
	time.Sleep(50 * time.Millisecond)
	close(release)
	for i := 0; i < 2; i++ {
		if code := <-done; code != 200 {
			t.Fatalf("request %d = %d", i, code)
		}
	}
	if got := fetches.Load(); got != 1 {
		t.Fatalf("fetches = %d, want the two requests to share one", got)
	}
}

// TestHLSWarmsQualities: registering a video fetches every quality's
// playlist in the background, so the menu's streams do not each pay a
// netdisk round trip when the user first picks one.
func TestHLSWarmsQualities(t *testing.T) {
	var fetches atomic.Int32
	all := make(chan struct{})
	fetch := func(ctx context.Context, q string) ([]byte, error) {
		if fetches.Add(1) == 3 {
			close(all)
		}
		return []byte("#EXTM3U\n"), nil
	}
	s := &Server{hls: map[string]*hlsVideo{}, warm: true}
	urls := s.AddHLS("v", []HLSQuality{{Type: "a"}, {Type: "b"}, {Type: "c"}}, fetch)
	select {
	case <-all:
	case <-time.After(5 * time.Second):
		t.Fatalf("warmed only %d qualities", fetches.Load())
	}
	// The playlists warmed are the ones served: loading one costs nothing.
	if rec := call(s, "GET", urls["b"], nil); rec.Code != 200 {
		t.Fatalf("warmed playlist = %d %q", rec.Code, rec.Body.String())
	}
	if got := fetches.Load(); got != 3 {
		t.Fatalf("fetches after loading a warmed playlist = %d, want 3", got)
	}
}

// fastRetries shortens the transient-answer retries for a test, with the
// number of retries it wants.
func fastRetries(t *testing.T, attempts int) {
	t.Helper()
	oldAttempts, oldDelay := hlsPlaylistAttempts, hlsPlaylistRetryDelay
	hlsPlaylistAttempts, hlsPlaylistRetryDelay = attempts, time.Millisecond
	t.Cleanup(func() {
		hlsPlaylistAttempts, hlsPlaylistRetryDelay = oldAttempts, oldDelay
	})
}

// TestHLSPlaylistIsRetried: the transcoder answers errno 31341 while it is
// preparing a stream; asking again is what makes the quality play.
func TestHLSPlaylistIsRetried(t *testing.T) {
	fastRetries(t, 3)
	var calls atomic.Int32
	s := hlsTestServer(t)
	urls := s.AddHLS("v", []HLSQuality{{Type: "q"}}, func(ctx context.Context, q string) ([]byte, error) {
		if calls.Add(1) == 1 {
			return nil, errors.New("获取播放列表失败：未知错误 (31341)")
		}
		return []byte("#EXTM3U\n#EXTINF:2,\nhttps://127.0.0.1/seg\n#EXT-X-ENDLIST\n"), nil
	})
	rec := call(s, "GET", urls["q"], nil)
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), "#EXTM3U") {
		t.Fatalf("status = %d body %q", rec.Code, rec.Body.String())
	}
	if got := calls.Load(); got != 2 {
		t.Fatalf("fetches = %d, want the transient answer asked again", got)
	}
}
