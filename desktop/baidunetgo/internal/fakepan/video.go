package fakepan

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"path"
	"strconv"
	"strings"
	"time"
)

// videoRoutes adds the endpoints the client asks about videos: their size
// through filemetas and their HLS streams through streaming.
func (s *Server) videoRoutes(mux *http.ServeMux) {
	mux.HandleFunc("/api/filemetas", s.fileMetas)
	mux.HandleFunc("/api/streaming", s.streaming)
	mux.HandleFunc("/api/streaming/seg", s.streamSegment)
}

// fileMetas answers a metadata query, as /api/filemetas does. The client
// sends the path in a JSON target array (a target by fs_id is not accepted
// by the real endpoint); each info entry carries the video's width and
// height, which the listing API does not have.
func (s *Server) fileMetas(w http.ResponseWriter, r *http.Request) {
	var targets []string
	if err := json.Unmarshal([]byte(r.URL.Query().Get("target")), &targets); err != nil || len(targets) == 0 {
		writeJSON(w, map[string]any{"errno": 2, "errmsg": "参数错误"})
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	info := make([]map[string]any, 0, len(targets))
	for _, p := range targets {
		n := s.nodes[path.Clean("/"+p)]
		if n == nil {
			// The real endpoint answers errno 2 for a path it does not
			// know, unlike the listing API's -9.
			writeJSON(w, map[string]any{"errno": 2, "errmsg": "参数错误", "show_msg": "文件不存在"})
			return
		}
		info = append(info, s.metaEntry(n))
	}
	writeJSON(w, map[string]any{"errno": 0, "info": info})
}

// metaEntry is a node as /api/filemetas describes it.
func (s *Server) metaEntry(n *Node) map[string]any {
	e := s.entry(n)
	e["width"] = n.Width
	e["height"] = n.Height
	e["dlink"] = s.URL + "/file?path=" + url.QueryEscape(n.Path)
	return e
}

// streaming answers with a small HLS playlist of one quality, whose segment
// URLs are absolute, as the real transcoder's are: a player reads the
// segments without the session's cookies.
func (s *Server) streaming(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	// The real endpoint answers errno 31341 unless jsToken is present, even
	// though an empty value is fine.
	if !q.Has("jsToken") {
		writeJSON(w, map[string]any{"errno": 31341, "errmsg": "缺少 jsToken"})
		return
	}
	p := path.Clean("/" + q.Get("path"))
	typ := q.Get("type")
	s.mu.Lock()
	n := s.nodes[p]
	s.mu.Unlock()
	if n == nil || n.IsDir {
		writeJSON(w, map[string]any{"errno": 2, "show_msg": "文件不存在"})
		return
	}
	if !knownVideoType(typ) {
		writeJSON(w, map[string]any{"errno": 2, "show_msg": "该画质不可用"})
		return
	}
	if n.AdToken != "" && q.Get("adToken") != n.AdToken {
		// Some videos need an ad check first; the token it answers with is
		// what the retry must carry.
		writeJSON(w, map[string]any{"errno": 133, "show_msg": "需要广告验证", "adToken": n.AdToken})
		return
	}
	var segs strings.Builder
	for i := 1; i <= 3; i++ {
		seg := s.URL + "/api/streaming/seg?" + url.Values{
			"path": {n.Path},
			"type": {typ},
			"seq":  {strconv.Itoa(i)},
			"sign": {strconv.FormatInt(time.Now().UnixNano(), 36)},
		}.Encode()
		fmt.Fprintf(&segs, "#EXTINF:4.000000,\n%s\n", seg)
	}
	w.Header().Set("Content-Type", "application/x-mpegURL")
	fmt.Fprintf(w, "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:4\n#EXT-X-MEDIA-SEQUENCE:0\n%s#EXT-X-ENDLIST\n", segs.String())
}

// streamSegment serves one segment of the fake streams: bytes no player can
// decode, but enough for a playlist to be walked.
func (s *Server) streamSegment(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "video/mp2t")
	w.Write(make([]byte, 188*4))
}

// knownVideoType reports whether typ is one of the streams the netdisk
// transcodes.
func knownVideoType(typ string) bool {
	switch typ {
	case "M3U8_AUTO_360", "M3U8_AUTO_480", "M3U8_AUTO_720", "M3U8_AUTO_1080":
		return true
	}
	return false
}
