package stream

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

// HLSQuality is one transcoded stream of a video, as the netdisk names it.
type HLSQuality struct {
	// Type is the netdisk's name for the stream, "M3U8_AUTO_720" say. It
	// goes into the loopback address, so a player asks for that quality.
	Type string
	// Label is how the app names it to the user, "高清 720P" say.
	Label string
}

// HLSFetch returns a quality's m3u8 playlist. The server asks for it each
// time a player loads the address, so a playlist whose segment addresses
// have expired is fetched again rather than replayed from a cache.
type HLSFetch func(ctx context.Context, quality string) ([]byte, error)

// hlsPlaylistCap is how many playlists of one quality are kept: a player
// can still be reading the previous one when a switch fetches another.
const hlsPlaylistCap = 4

// hlsPlaylistTTL is how long a fetched playlist is reused. Reusing it is
// what makes a quality switch fast: ffmpeg asks for the playlist when it
// opens the new stream and again when it seeks to the position, and the
// position is where the stream really starts, so a switch used to cost two
// netdisk round trips before the first segment. A signed address that
// expires while a playlist is cached is still handled by the segment
// handler, which refreshes the playlist when the transcoder answers 403.
//
// It is a variable so tests can shorten it.
var hlsPlaylistTTL = 2 * time.Minute

// hlsPlaylistTimeout bounds one fetch. The player's own request context is
// not used: a request abandoned while another waits for the same playlist
// must not cancel the fetch.
const hlsPlaylistTimeout = 30 * time.Second

// The transcoder answers errno 31341 (or a 5xx) while it is still preparing
// a video's stream, and the same request works again a moment later: that is
// what a quality switch looked like when 360P "could not be played". Asking
// again a couple of times turns that transient answer into a playlist.
//
// They are variables so tests can shorten the wait.
var (
	hlsPlaylistAttempts   = 3
	hlsPlaylistRetryDelay = 500 * time.Millisecond
)

// errNoPlaylist is what a quality answers when the netdisk sends something
// that is not a manifest (an error envelope, say).
var errNoPlaylist = errors.New("该画质暂时不可用")

// hlsVideo is one playing video's playlists.
type hlsVideo struct {
	name      string
	qualities map[string]HLSQuality
	fetch     HLSFetch

	mu   sync.Mutex
	next uint64
	// gens are the rewritten playlists of each quality, newest last. Their
	// addresses name a generation, so a segment request can be answered
	// with the URLs of the playlist the player actually read.
	gens map[string][]*hlsGen
	// replaced points an expired generation at the one that replaced it,
	// so a player that keeps asking for the old playlist's segments does
	// not refetch the playlist for every one of them.
	replaced map[string]map[uint64]uint64
	// playlists are the rewritten playlists already fetched, by quality,
	// and fetching is the one fetch per quality in flight, shared by
	// every request that asks for that quality meanwhile.
	playlists map[string]*hlsPlaylist
	fetching  map[string]*hlsFetch
	// types are the qualities in the order they were registered, so
	// warming them asks the netdisk in menu order.
	types []string
	// fmp4 keeps rebuilt fragments of progressive-fMP4 qualities, keyed by
	// generation and ordinal, so a re-read within one generation does not
	// ask the transcoder again.
	fmp4      map[hlsFMP4CacheKey]*hlsCachedMedia
	fmp4Order []hlsFMP4CacheKey
}

// hlsPlaylist is a rewritten playlist and when it was fetched.
type hlsPlaylist struct {
	body []byte
	at   time.Time
}

// hlsCachedMedia is a rebuilt media body kept for re-reads.
type hlsCachedMedia struct {
	data []byte
}

// hlsFetch is one playlist fetch that concurrent requests wait for.
type hlsFetch struct {
	done chan struct{}
	body []byte
	err  error
}

// hlsGen is one fetched playlist after its addresses were pointed at this
// server: the addresses to fetch for it, and which of them are segments.
type hlsGen struct {
	id   uint64
	at   time.Time
	uris []string
	segs []int // indexes in uris that are media segments
	raws []int // indexes in uris that are keys or init sections
	// kind is what the quality's segments are. The zero value (TS) keeps
	// the original proxy path; plan is set for progressive fMP4 qualities.
	kind hlsKind
	plan *hlsFMP4Plan
}

// segmentURIs returns the addresses of the generation's media segments, in
// playlist order.
func (g *hlsGen) segmentURIs() []string {
	out := make([]string, 0, len(g.segs))
	for _, idx := range g.segs {
		if idx >= 0 && idx < len(g.uris) {
			out = append(out, g.uris[idx])
		}
	}
	return out
}

var hlsURITag = regexp.MustCompile(`URI="([^"]*)"`)

// hlsURLAllowed says whether the server will fetch an address a playlist
// names. The netdisk's transcoder serves from its own domains; anything
// else is left for the player rather than fetched with this app's network.
var hlsURLAllowed = func(u *url.URL) bool {
	if u.Scheme != "https" {
		return false
	}
	h := strings.ToLower(u.Hostname())
	return h == "baidu.com" || strings.HasSuffix(h, ".baidu.com") ||
		h == "baidupcs.com" || strings.HasSuffix(h, ".baidupcs.com")
}

// hlsClient fetches a playlist's segments. A whole film's segments are
// streamed, so no client timeout is set; the transport bounds connecting
// and the wait for headers, and the request's context bounds copying.
// Connections are not reused: a player that abandons a segment leaves part
// of it unread, and the netdisk's transcoder has answered a reused
// connection's next request with the abandoned bytes.
var hlsClient = &http.Client{Transport: &http.Transport{
	Proxy:                 http.ProxyFromEnvironment,
	ForceAttemptHTTP2:     true,
	DisableKeepAlives:     true, // see below
	TLSHandshakeTimeout:   15 * time.Second,
	ResponseHeaderTimeout: 20 * time.Second,
	ExpectContinueTimeout: time.Second,
}}

// AddHLS registers a video's transcoded qualities and returns the loopback
// address of each quality's playlist, by Type. The addresses hold a random
// token: other programs cannot guess them, and the playlists and their
// segments carry what the netdisk's cookie must not be put on a command
// line for.
func (s *Server) AddHLS(name string, qualities []HLSQuality, fetch HLSFetch) map[string]string {
	b := make([]byte, 16)
	rand.Read(b)
	tok := hex.EncodeToString(b)
	v := &hlsVideo{
		name:      name,
		qualities: map[string]HLSQuality{},
		fetch:     fetch,
		gens:      map[string][]*hlsGen{},
		replaced:  map[string]map[uint64]uint64{},
		playlists: map[string]*hlsPlaylist{},
		fetching:  map[string]*hlsFetch{},
	}
	urls := map[string]string{}
	base := s.loopback() + "/hls/" + tok + "/"
	for _, q := range qualities {
		if q.Type == "" || fetch == nil {
			continue
		}
		v.qualities[q.Type] = q
		v.types = append(v.types, q.Type)
		urls[q.Type] = base + url.PathEscape(q.Type) + ".m3u8"
	}
	s.mu.Lock()
	s.hls[tok] = v
	s.mu.Unlock()
	// Fetch every quality's playlist once in the background, in menu order.
	// The first switch then finds its playlist ready instead of waiting for
	// the netdisk while mpv sits on the old stream's last frame; a server
	// without a listener (tests build those) has nothing to warm.
	if s.warm && len(v.types) > 1 {
		go v.warm(s, tok)
	}
	return urls
}

// warm fetches the playlists of a video's qualities ahead of the player.
func (v *hlsVideo) warm(s *Server, tok string) {
	for _, typ := range v.types {
		if _, err := v.playlist(s, tok, typ); err != nil {
			// A quality the netdisk will not play yet is not the end of
			// the warm-up: the others may still be fine.
			continue
		}
	}
}

// serveHLS answers the player's requests: a quality's playlist, a segment
// or a key. A playlist is fetched once and reused for a while (see
// hlsPlaylistTTL), and every segment is fetched by this process rather than
// by the player: some of the netdisk's transcoder hosts answer libcurl with
// replies ffmpeg cannot read, while Go's client reads them.
func (s *Server) serveHLS(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	rest := strings.TrimPrefix(r.URL.Path, "/hls/")
	tok, tail, ok := strings.Cut(rest, "/")
	if !ok {
		http.NotFound(w, r)
		return
	}
	s.mu.Lock()
	v := s.hls[tok]
	s.mu.Unlock()
	if v == nil {
		http.NotFound(w, r)
		return
	}
	parts := strings.Split(tail, "/")
	if len(parts) == 1 {
		typ, ok := strings.CutSuffix(parts[0], ".m3u8")
		if !ok {
			http.NotFound(w, r)
			return
		}
		s.serveHLSPlaylist(w, r, v, tok, unescape(typ))
		return
	}
	if len(parts) == 3 && parts[1] == "init" {
		gen, err := strconv.ParseUint(strings.TrimSuffix(parts[2], ".mp4"), 10, 64)
		if err == nil {
			s.serveHLSInit(w, r, v, tok, unescape(parts[0]), gen)
			return
		}
	}
	if len(parts) == 4 {
		typ := unescape(parts[0])
		action := parts[1]
		gen, err1 := strconv.ParseUint(parts[2], 10, 64)
		// Segments carry .ts: FFmpeg's HLS demuxer refuses a segment URL
		// whose extension is not in its allowed list, and the extension is
		// all it looks at.
		idx, err2 := strconv.ParseUint(strings.TrimSuffix(parts[3], ".ts"), 10, 32)
		if (action == "seg" || action == "raw") && err1 == nil && err2 == nil {
			s.serveHLSSegment(w, r, v, tok, typ, action, gen, int(idx))
			return
		}
	}
	http.NotFound(w, r)
}

func unescape(s string) string {
	if u, err := url.PathUnescape(s); err == nil {
		return u
	}
	return s
}

// serveHLSPlaylist fetches a quality's playlist, points every address in it
// at this server and serves it.
func (s *Server) serveHLSPlaylist(w http.ResponseWriter, r *http.Request, v *hlsVideo, tok, typ string) {
	if _, ok := v.qualities[typ]; !ok {
		http.NotFound(w, r)
		return
	}
	if err := r.Context().Err(); err != nil {
		http.Error(w, "请求已取消", http.StatusBadGateway)
		return
	}
	body, err := v.playlist(s, tok, typ)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadGateway)
		return
	}
	h := w.Header()
	h.Set("Content-Type", "application/vnd.apple.mpegurl")
	h.Set("Cache-Control", "no-store")
	h.Set("Content-Length", strconv.Itoa(len(body)))
	if r.Method == http.MethodHead {
		return
	}
	w.Write(body)
}

// playlist returns a quality's playlist pointed at this server, from the
// cache when it was fetched recently enough. Concurrent requests for the
// same quality share one fetch: a player that seeks asks for the playlist
// again while the switch that loaded it may still be preparing another.
func (v *hlsVideo) playlist(s *Server, tok, typ string) ([]byte, error) {
	v.mu.Lock()
	if c := v.playlists[typ]; c != nil && time.Since(c.at) < hlsPlaylistTTL {
		body := c.body
		v.mu.Unlock()
		return body, nil
	}
	if f := v.fetching[typ]; f != nil {
		v.mu.Unlock()
		<-f.done
		return f.body, f.err
	}
	f := &hlsFetch{done: make(chan struct{})}
	v.fetching[typ] = f
	v.mu.Unlock()

	body, err := v.fetchPlaylist(s, tok, typ)

	v.mu.Lock()
	delete(v.fetching, typ)
	if err == nil {
		v.playlists[typ] = &hlsPlaylist{body: body, at: time.Now()}
	}
	f.body, f.err = body, err
	v.mu.Unlock()
	close(f.done)
	return body, err
}

// fetchPlaylist asks the netdisk for a quality's playlist, refuses anything
// that is not a manifest, and points its addresses at this server. An answer
// the transcoder gives while it is still preparing the stream is asked for
// again a couple of times before the quality is called unavailable.
func (v *hlsVideo) fetchPlaylist(s *Server, tok, typ string) ([]byte, error) {
	var last error
	for attempt := 0; attempt < hlsPlaylistAttempts; attempt++ {
		if attempt > 0 {
			time.Sleep(time.Duration(attempt) * hlsPlaylistRetryDelay)
		}
		body, err := v.fetchPlaylistOnce(s, tok, typ)
		if err == nil {
			return body, nil
		}
		last = err
	}
	return nil, last
}

// fetchPlaylistOnce is one ask of one quality's playlist.
func (v *hlsVideo) fetchPlaylistOnce(s *Server, tok, typ string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), hlsPlaylistTimeout)
	defer cancel()
	raw, err := v.fetch(ctx, typ)
	if err != nil {
		return nil, err
	}
	raw = bytes.TrimPrefix(raw, []byte("\xef\xbb\xbf"))
	if !bytes.HasPrefix(bytes.TrimSpace(raw), []byte("#EXTM3U")) {
		// An error envelope rather than a playlist: the player shows the
		// reason instead of trying to decode JSON as HLS.
		return nil, errNoPlaylist
	}
	body, gen := v.rewrite(s, tok, typ, raw)
	// The netdisk's high qualities are progressive MP4 pieces with no
	// EXT-X-MAP: a player guesses TS from the ".ts" suffix and fails on the
	// first segment. Probe the first segment's head and, for such a
	// quality, publish a shared initialisation section and serve rebuilt
	// fMP4 fragments instead.
	kind, plan, err := s.probeHLSKind(ctx, gen)
	if err != nil {
		return nil, err
	}
	if kind == hlsKindFMP4 && plan != nil {
		v.mu.Lock()
		gen.kind = hlsKindFMP4
		gen.plan = plan
		v.mu.Unlock()
		base := s.loopback() + "/hls/" + tok + "/" + url.PathEscape(typ) + "/"
		body = insertHLSExtMap(body, base, gen.id)
	}
	return body, nil
}

// rewrite makes a fetched playlist's addresses point at this server. Tags
// such as EXT-X-KEY and EXT-X-MAP keep their URI attribute, pointed at the
// raw proxy; media lines become segments. Relative addresses are left as
// they are: the netdisk does not use them, and resolving them against a
// loopback address would be wrong.
func (v *hlsVideo) rewrite(s *Server, tok, typ string, raw []byte) ([]byte, *hlsGen) {
	base := s.loopback() + "/hls/" + tok + "/" + url.PathEscape(typ) + "/"
	var genID uint64
	v.mu.Lock()
	genID = v.next
	v.next++
	v.mu.Unlock()

	gen := &hlsGen{id: genID, at: time.Now()}
	var out bytes.Buffer
	for _, line := range strings.Split(string(raw), "\n") {
		line = strings.TrimSuffix(line, "\r")
		if strings.HasPrefix(line, "#") {
			if strings.Contains(line, `URI="`) {
				line = hlsURITag.ReplaceAllStringFunc(line, func(m string) string {
					target := hlsURITag.FindStringSubmatch(m)[1]
					if !proxyable(target) {
						return m
					}
					gen.uris = append(gen.uris, target)
					gen.raws = append(gen.raws, len(gen.uris)-1)
					return `URI="` + base + "raw/" + strconv.FormatUint(genID, 10) + "/" + strconv.Itoa(len(gen.uris)-1) + `"`
				})
			}
			out.WriteString(line)
			out.WriteByte('\n')
			continue
		}
		if strings.TrimSpace(line) == "" {
			out.WriteByte('\n')
			continue
		}
		if !proxyable(line) {
			out.WriteString(line)
			out.WriteByte('\n')
			continue
		}
		gen.uris = append(gen.uris, line)
		gen.segs = append(gen.segs, len(gen.uris)-1)
		out.WriteString(base + "seg/" + strconv.FormatUint(genID, 10) + "/" + strconv.Itoa(len(gen.uris)-1) + ".ts")
		out.WriteByte('\n')
	}

	v.mu.Lock()
	gens := append(v.gens[typ], gen)
	if len(gens) > hlsPlaylistCap {
		gens = gens[len(gens)-hlsPlaylistCap:]
	}
	v.gens[typ] = gens
	v.mu.Unlock()
	return out.Bytes(), gen
}

// proxyable reports whether a playlist address is absolute and allowed.
func proxyable(raw string) bool {
	u, err := url.Parse(raw)
	if err != nil || !u.IsAbs() {
		return false
	}
	return hlsURLAllowed(u)
}

// serveHLSSegment proxies one segment or raw file. An expired address (the
// netdisk answers 403/404) makes it fetch the playlist again and retry the
// same position, so a film that runs past its links' lifetime keeps
// playing.
func (s *Server) serveHLSSegment(w http.ResponseWriter, r *http.Request, v *hlsVideo, tok, typ, action string, genID uint64, idx int) {
	if _, ok := v.qualities[typ]; !ok {
		http.NotFound(w, r)
		return
	}
	v.mu.Lock()
	for range 8 {
		next, ok := v.replaced[typ][genID]
		if !ok {
			break
		}
		genID = next
	}
	var gen *hlsGen
	for _, g := range v.gens[typ] {
		if g.id == genID {
			gen = g
			break
		}
	}
	v.mu.Unlock()
	if gen == nil || idx < 0 || idx >= len(gen.uris) {
		http.NotFound(w, r)
		return
	}
	ordinal, ok := ordinalOf(gen, action, idx)
	if !ok || !proxyable(gen.uris[idx]) {
		http.NotFound(w, r)
		return
	}
	if action == "seg" && gen.kind == hlsKindFMP4 {
		// A progressive-fMP4 segment cannot be passed through as it is:
		// it has to be rebuilt as a moof + mdat fragment. The player's
		// range is applied to the rebuilt body, not forwarded.
		s.serveHLSFMP4Segment(w, r, v, tok, typ, gen, genID, ordinal)
		return
	}
	uri := gen.uris[idx]

	res, err := s.fetchHLS(r, uri)
	if err != nil {
		log.Printf("hls seg %d fetch %s: %v (ctxerr %v)", idx, uriHost(uri), err, r.Context().Err())
		http.Error(w, "读取分片失败："+err.Error(), http.StatusBadGateway)
		return
	}
	if expiredUpstream(res.StatusCode) {
		drain(res)
		// The playlist has outlived its signed addresses: fetch it again
		// and use the same position in the new one.
		if fresh := v.refresh(s, tok, typ); fresh != nil {
			v.mu.Lock()
			if v.replaced[typ] == nil {
				v.replaced[typ] = map[uint64]uint64{}
			}
			v.replaced[typ][genID] = fresh.id
			v.mu.Unlock()
			if action == "seg" && fresh.kind == hlsKindFMP4 && fresh.plan != nil {
				// The quality was probed before its first address expired,
				// so it still looked like TS. The refreshed generation knows
				// it is fMP4 and rebuilds the segment; the cached playlist
				// now carries its EXT-X-MAP for the player's next load.
				s.serveHLSFMP4Segment(w, r, v, tok, typ, fresh, fresh.id, ordinal)
				return
			}
			if next, ok := nthOf(fresh, action, ordinal); ok {
				uri = next
				res, err = s.fetchHLS(r, uri)
				if err != nil {
					http.Error(w, "读取分片失败："+err.Error(), http.StatusBadGateway)
					return
				}
			}
		}
	}
	defer res.Body.Close()
	if res.StatusCode >= 400 {
		log.Printf("hls seg %d upstream %d %s", idx, res.StatusCode, uriHost(uri))
		http.Error(w, "读取分片失败："+res.Status, http.StatusBadGateway)
		return
	}
	h := w.Header()
	for _, name := range []string{"Content-Type", "Content-Length", "Content-Range", "Accept-Ranges", "Last-Modified", "ETag"} {
		if val := res.Header.Get(name); val != "" {
			h.Set(name, val)
		}
	}
	if h.Get("Content-Type") == "" {
		h.Set("Content-Type", "application/octet-stream")
	}
	w.WriteHeader(res.StatusCode)
	if r.Method == http.MethodHead {
		return
	}
	io.Copy(w, res.Body)
}

// refresh fetches a quality's playlist again after genID's addresses
// expired, rewrites it and returns the newest generation. A playlist whose
// addresses are not a manifest is refused, as on the first load. The new
// playlist replaces the cached one, so a later load starts from addresses
// the transcoder has just signed rather than the expired ones.
func (v *hlsVideo) refresh(s *Server, tok, typ string) *hlsGen {
	body, err := v.fetchPlaylist(s, tok, typ)
	if err != nil {
		return nil
	}
	v.mu.Lock()
	defer v.mu.Unlock()
	if v.playlists == nil {
		v.playlists = map[string]*hlsPlaylist{}
	}
	v.playlists[typ] = &hlsPlaylist{body: body, at: time.Now()}
	gens := v.gens[typ]
	if len(gens) == 0 {
		return nil
	}
	return gens[len(gens)-1]
}

// fetchHLS asks the netdisk's transcoder for one address, passing the
// player's range through. The transcoder's edge answers a segment with 502
// now and then while the same address works a moment later, and a player
// treats one failed segment as a hole in the film, so a gateway error or a
// dropped connection is retried a couple of times.
func (s *Server) fetchHLS(r *http.Request, uri string) (*http.Response, error) {
	var last error
	for attempt := 0; attempt < 3; attempt++ {
		if attempt > 0 {
			select {
			case <-r.Context().Done():
				return nil, r.Context().Err()
			case <-time.After(time.Duration(attempt) * 400 * time.Millisecond):
			}
		}
		res, err := s.hlsDo(r, uri)
		if err != nil {
			if r.Context().Err() != nil {
				return nil, err
			}
			last = err
			continue
		}
		if retryStatus(res.StatusCode) {
			last = fmt.Errorf("服务器返回 %s", res.Status)
			drain(res)
			continue
		}
		return res, nil
	}
	return nil, last
}

// hlsDo is one request for one address.
func (s *Server) hlsDo(r *http.Request, uri string) (*http.Response, error) {
	req, err := http.NewRequestWithContext(r.Context(), r.Method, uri, nil)
	if err != nil {
		return nil, err
	}
	if rng := r.Header.Get("Range"); rng != "" {
		req.Header.Set("Range", rng)
	}
	return hlsClient.Do(req)
}

// fetchHLSReq asks the transcoder for one address with an explicit method
// and range. It retries the edge's transient failures the same way fetchHLS
// does and hands an expired signed address back to the caller, which can
// refresh the playlist.
func (s *Server) fetchHLSReq(ctx context.Context, method, rng, uri string) (*http.Response, error) {
	var last error
	for attempt := 0; attempt < 3; attempt++ {
		if attempt > 0 {
			select {
			case <-ctx.Done():
				return nil, ctx.Err()
			case <-time.After(time.Duration(attempt) * 400 * time.Millisecond):
			}
		}
		res, err := s.hlsDoReq(ctx, method, rng, uri)
		if err != nil {
			if ctx.Err() != nil {
				return nil, err
			}
			last = err
			continue
		}
		if retryStatus(res.StatusCode) {
			last = fmt.Errorf("服务器返回 %s", res.Status)
			drain(res)
			continue
		}
		return res, nil
	}
	return nil, last
}

// hlsDoReq is one request for one address with an explicit method and range.
func (s *Server) hlsDoReq(ctx context.Context, method, rng, uri string) (*http.Response, error) {
	req, err := http.NewRequestWithContext(ctx, method, uri, nil)
	if err != nil {
		return nil, err
	}
	if rng != "" {
		req.Header.Set("Range", rng)
	}
	return hlsClient.Do(req)
}

// retryStatus reports the answers worth asking again: the edge's own
// failures, not the address having expired.
func retryStatus(code int) bool {
	switch code {
	case http.StatusTooManyRequests, http.StatusInternalServerError, http.StatusBadGateway, http.StatusServiceUnavailable, http.StatusGatewayTimeout:
		return true
	}
	return false
}

// expiredUpstream reports the statuses a signed address answers after its
// lifetime.
func expiredUpstream(code int) bool {
	return code == http.StatusForbidden || code == http.StatusNotFound || code == http.StatusGone
}

// ordinalOf is where idx sits among the generation's segments or raws.
func ordinalOf(g *hlsGen, action string, idx int) (int, bool) {
	list := g.segs
	if action == "raw" {
		list = g.raws
	}
	for i, j := range list {
		if j == idx {
			return i, true
		}
	}
	return 0, false
}

// nthOf is the uri index of the ordinal-th segment or raw in g.
func nthOf(g *hlsGen, action string, ordinal int) (string, bool) {
	list := g.segs
	if action == "raw" {
		list = g.raws
	}
	if ordinal < 0 || ordinal >= len(list) {
		return "", false
	}
	idx := list[ordinal]
	if idx < 0 || idx >= len(g.uris) {
		return "", false
	}
	return g.uris[idx], true
}

func uriHost(raw string) string {
	if u, err := url.Parse(raw); err == nil {
		return u.Host
	}
	return ""
}

func drain(res *http.Response) {
	io.Copy(io.Discard, io.LimitReader(res.Body, 64<<10))
	res.Body.Close()
}
