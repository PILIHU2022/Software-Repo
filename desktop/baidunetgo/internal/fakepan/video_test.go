package fakepan

import (
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"strings"
	"testing"
)

func TestFileMetas(t *testing.T) {
	s := New()
	defer s.Close()
	meta := func(target string) map[string]any {
		t.Helper()
		q := url.Values{"dlink": {"1"}, "target": {target}}
		return getJSON(t, s, "/api/filemetas?"+q.Encode())
	}
	target, _ := json.Marshal([]string{"/电影/千与千寻.mp4"})
	out := meta(string(target))
	if out["errno"] != float64(0) {
		t.Fatalf("filemetas: %v", out)
	}
	info, ok := out["info"].([]any)
	if !ok || len(info) != 1 {
		t.Fatalf("info = %v", out["info"])
	}
	first := info[0].(map[string]any)
	if first["width"] != float64(1920) || first["height"] != float64(1080) {
		t.Errorf("size = %vx%v", first["width"], first["height"])
	}
	if dlink, _ := first["dlink"].(string); !strings.HasPrefix(dlink, s.URL) {
		t.Errorf("dlink = %q", first["dlink"])
	}
	for _, bad := range []string{
		`["/电影/不存在.mp4"]`,
		`not json`,
		``,
	} {
		if out := meta(bad); out["errno"] != float64(2) {
			t.Errorf("target %q: errno %v", bad, out["errno"])
		}
	}
}

// streamingURL is the fake streaming endpoint's address for a quality.
func streamingURL(s *Server, p, typ string, extra url.Values) string {
	q := url.Values{
		"path": {p}, "app_id": {"250528"}, "clienttype": {"0"}, "type": {typ},
		"vip": {"2"}, "isplayer": {"1"}, "check_blue": {"1"}, "jsToken": {""},
	}
	for k, v := range extra {
		q[k] = v
	}
	return s.URL + "/api/streaming?" + q.Encode()
}

func TestStreaming(t *testing.T) {
	s := New()
	defer s.Close()
	resp, err := http.Get(streamingURL(s, "/电影/千与千寻.mp4", "M3U8_AUTO_720", nil))
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(resp.Body)
	if ct := resp.Header.Get("Content-Type"); ct != "application/x-mpegURL" {
		t.Errorf("Content-Type = %q", ct)
	}
	if !strings.HasPrefix(string(body), "#EXTM3U") {
		t.Fatalf("playlist = %q", body)
	}
	if n := strings.Count(string(body), "#EXTINF:"); n != 3 {
		t.Errorf("%d segments in %q", n, body)
	}
	// The segments are absolute, as the real transcoder's are.
	var seg string
	for _, line := range strings.Split(string(body), "\n") {
		if strings.HasPrefix(line, s.URL+"/api/streaming/seg?") {
			seg = line
			break
		}
	}
	if seg == "" {
		t.Fatalf("no absolute segment URL in %q", body)
	}
	sresp, err := http.Get(seg)
	if err != nil {
		t.Fatal(err)
	}
	sresp.Body.Close()
	if sresp.StatusCode != http.StatusOK {
		t.Errorf("segment: HTTP %d", sresp.StatusCode)
	}

	// The endpoint demands the jsToken parameter, empty or not.
	q := url.Values{"path": {"/电影/千与千寻.mp4"}, "type": {"M3U8_AUTO_720"}}
	if out := getJSON(t, s, "/api/streaming?"+q.Encode()); out["errno"] != float64(31341) {
		t.Errorf("without jsToken: %v", out)
	}
	// An unknown stream type, a missing file.
	for _, u := range []string{
		streamingURL(s, "/电影/千与千寻.mp4", "M3U8_AUTO_9000", nil),
		streamingURL(s, "/电影/不存在.mp4", "M3U8_AUTO_720", nil),
	} {
		resp, err := http.Get(u)
		if err != nil {
			t.Fatal(err)
		}
		var out map[string]any
		json.NewDecoder(resp.Body).Decode(&out)
		resp.Body.Close()
		if out["errno"] != float64(2) {
			t.Errorf("%s: %v", u, out)
		}
	}
}

// TestStreamingAd checks the ad check: an answer of errno 133 with the
// token, then the playlist once the token is sent back.
func TestStreamingAd(t *testing.T) {
	s := New()
	defer s.Close()
	s.Add(Node{Path: "/电影/广告验证.mp4", Category: 1, Size: 1 << 30, Width: 1920, Height: 1080, AdToken: "广告 token+/="})
	u := streamingURL(s, "/电影/广告验证.mp4", "M3U8_AUTO_480", nil)
	resp, err := http.Get(u)
	if err != nil {
		t.Fatal(err)
	}
	var out map[string]any
	json.NewDecoder(resp.Body).Decode(&out)
	resp.Body.Close()
	if out["errno"] != float64(133) || out["adToken"] != "广告 token+/=" {
		t.Fatalf("first answer = %v", out)
	}
	resp, err = http.Get(streamingURL(s, "/电影/广告验证.mp4", "M3U8_AUTO_480", url.Values{"adToken": {"广告 token+/="}}))
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if !strings.HasPrefix(string(body), "#EXTM3U") {
		t.Errorf("retry answer = %q", body)
	}
}
