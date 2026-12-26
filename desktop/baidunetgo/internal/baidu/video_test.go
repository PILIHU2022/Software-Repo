package baidu_test

import (
	"bytes"
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"slices"
	"strings"
	"sync"
	"testing"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/fakepan"
)

func TestVideoQualities(t *testing.T) {
	srv := fakepan.New()
	defer srv.Close()
	// A source that only a 480 stream fits, and one whose size the netdisk
	// does not know.
	srv.Add(fakepan.Node{Path: "/视频/低清.mp4", Category: 1, Size: 1 << 20, Width: 854, Height: 480})
	srv.Add(fakepan.Node{Path: "/视频/尺寸未知.mp4", Category: 1, Size: 1 << 20})
	c := baidu.OpenAt(baidu.Credentials{BDUSS: "x", UID: 1}, srv.URL)
	ctx := context.Background()
	cases := []struct {
		name   string
		path   string
		vip    int
		types  []string
		height []int
	}{
		{"1080 source, SVIP", "/电影/千与千寻.mp4", 2,
			[]string{"M3U8_AUTO_1080", "M3U8_AUTO_720", "M3U8_AUTO_480", "M3U8_AUTO_360"},
			[]int{1080, 720, 480, 360}},
		{"1080 source, VIP", "/电影/千与千寻.mp4", 1,
			[]string{"M3U8_AUTO_720", "M3U8_AUTO_480", "M3U8_AUTO_360"},
			[]int{720, 480, 360}},
		{"1080 source, no membership", "/电影/千与千寻.mp4", 0,
			[]string{"M3U8_AUTO_720", "M3U8_AUTO_480", "M3U8_AUTO_360"},
			[]int{720, 480, 360}},
		{"480 source", "/视频/低清.mp4", 2,
			[]string{"M3U8_AUTO_480", "M3U8_AUTO_360"},
			[]int{480, 360}},
		{"unknown height", "/视频/尺寸未知.mp4", 2,
			[]string{"M3U8_AUTO_480", "M3U8_AUTO_360"},
			[]int{480, 360}},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			qs, err := c.VideoQualities(ctx, tc.path, tc.vip)
			if err != nil {
				t.Fatal(err)
			}
			var types []string
			var heights []int
			for _, q := range qs {
				if q.Label == "" {
					t.Errorf("%s has no label", q.Type)
				}
				types = append(types, q.Type)
				heights = append(heights, q.Height)
			}
			if !slices.Equal(types, tc.types) {
				t.Errorf("types = %v, want %v", types, tc.types)
			}
			if !slices.Equal(heights, tc.height) {
				t.Errorf("heights = %v, want %v", heights, tc.height)
			}
		})
	}
	qs, err := c.VideoQualities(ctx, "/电影/千与千寻.mp4", 2)
	if err != nil || qs[0].Label != "超清 1080P" || qs[1].Label != "高清 720P" {
		t.Errorf("labels %+v, %v", qs, err)
	}
	if _, err := c.VideoQualities(ctx, "/电影/不存在.mp4", 2); err == nil {
		t.Error("a missing video got qualities")
	}
}

func TestVideoPlaylist(t *testing.T) {
	srv := fakepan.New()
	defer srv.Close()
	c := baidu.OpenAt(baidu.Credentials{BDUSS: "x", UID: 1}, srv.URL)
	ctx := context.Background()
	body, err := c.VideoPlaylist(ctx, "/电影/千与千寻.mp4", "M3U8_AUTO_720", 2)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.HasPrefix(body, []byte("#EXTM3U")) || !bytes.Contains(body, []byte("/api/streaming/seg?")) {
		t.Errorf("playlist = %q", body)
	}
	if _, err := c.VideoPlaylist(ctx, "/电影/千与千寻.mp4", "M3U8_AUTO_9000", 2); err == nil || !strings.Contains(err.Error(), "画质") {
		t.Errorf("unknown quality: %v", err)
	}
	if _, err := c.VideoPlaylist(ctx, "/电影/不存在.mp4", "M3U8_AUTO_720", 2); err == nil {
		t.Error("a missing video got a playlist")
	}
}

// TestVideoPlaylistAd covers the fake's ad check: the first answer is 133
// with a token, and the retry carries it back.
func TestVideoPlaylistAd(t *testing.T) {
	srv := fakepan.New()
	defer srv.Close()
	srv.Add(fakepan.Node{
		Path: "/电影/广告验证.mp4", Category: 1, Size: 1 << 30,
		Width: 1920, Height: 1080, AdToken: "广告 token+/=",
	})
	c := baidu.OpenAt(baidu.Credentials{BDUSS: "x", UID: 1}, srv.URL)
	body, err := c.VideoPlaylist(context.Background(), "/电影/广告验证.mp4", "M3U8_AUTO_480", 0)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.HasPrefix(body, []byte("#EXTM3U")) {
		t.Errorf("playlist = %q", body)
	}
}

// TestVideoPlaylistAdCached checks the request itself: jsToken is always
// present, the 133 answer's token is sent encoded on the retry, and the
// token stays cached so the next quality needs no extra round trip.
func TestVideoPlaylistAdCached(t *testing.T) {
	var mu sync.Mutex
	var reqs []url.Values
	var srv *httptest.Server
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/streaming" {
			http.NotFound(w, r)
			return
		}
		q := r.URL.Query()
		mu.Lock()
		reqs = append(reqs, q)
		n := len(reqs)
		mu.Unlock()
		if !q.Has("jsToken") {
			t.Error("the request has no jsToken parameter")
		}
		if r.Header.Get("User-Agent") != baidu.UserAgent {
			t.Errorf("User-Agent = %q", r.Header.Get("User-Agent"))
		}
		if !strings.HasSuffix(r.Header.Get("Referer"), "/disk/home") {
			t.Errorf("Referer = %q", r.Header.Get("Referer"))
		}
		if n == 1 {
			if q.Get("adToken") != "" {
				t.Errorf("the first request carried adToken %q", q.Get("adToken"))
			}
			io.WriteString(w, `{"errno":133,"show_msg":"需要广告验证","adToken":"tok+/="}`)
			return
		}
		io.WriteString(w, "#EXTM3U\n#EXT-X-ENDLIST\n")
	}))
	defer srv.Close()
	c := baidu.OpenAt(baidu.Credentials{BDUSS: "x", UID: 1}, srv.URL)
	ctx := context.Background()
	if _, err := c.VideoPlaylist(ctx, "/电影/x.mp4", "M3U8_AUTO_720", 2); err != nil {
		t.Fatal(err)
	}
	if _, err := c.VideoPlaylist(ctx, "/电影/x.mp4", "M3U8_AUTO_480", 2); err != nil {
		t.Fatal(err)
	}
	mu.Lock()
	defer mu.Unlock()
	if len(reqs) != 3 {
		t.Fatalf("%d requests, want 3", len(reqs))
	}
	if got := reqs[1].Get("adToken"); got != "tok+/=" {
		t.Errorf("retry adToken = %q", got)
	}
	if got := reqs[2].Get("adToken"); got != "tok+/=" {
		t.Errorf("cached adToken = %q", got)
	}
}

// TestVideoPlaylistAnswers checks what the endpoint's other answers become:
// a manifest behind a BOM and spaces, a JSON error whose message shows, and
// an answer with no manifest at all.
func TestVideoPlaylistAnswers(t *testing.T) {
	cases := []struct {
		name    string
		body    string
		wantErr string // "" wants the manifest back instead
	}{
		{"manifest behind a BOM", "\xef\xbb\xbf\n  #EXTM3U\n#EXT-X-ENDLIST\n  ", ""},
		{"PCS error code", `{"errno":0,"error_code":31341,"error_msg":"缺少参数"}`, "缺少参数"},
		{"show_msg", `{"errno":133,"show_msg":"需要广告验证"}`, "需要广告验证"},
		{"no manifest", `{"errno":0}`, "画质"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				io.WriteString(w, tc.body)
			}))
			defer srv.Close()
			c := baidu.OpenAt(baidu.Credentials{BDUSS: "x", UID: 1}, srv.URL)
			body, err := c.VideoPlaylist(context.Background(), "/电影/x.mp4", "M3U8_AUTO_720", 2)
			if tc.wantErr == "" {
				if err != nil {
					t.Fatal(err)
				}
				if string(body) != "#EXTM3U\n#EXT-X-ENDLIST" {
					t.Errorf("playlist = %q", body)
				}
				return
			}
			if err == nil || !strings.Contains(err.Error(), tc.wantErr) {
				t.Errorf("error = %v, want %q", err, tc.wantErr)
			}
		})
	}
}
