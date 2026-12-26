package stream

import (
	"bytes"
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/Eyevinn/mp4ff/mp4"
)

// The fixtures in testdata are two tiny progressive MP4 segments cut from
// the real 720P quality: same ftyp/moov as the transcoder's segments (video
// with a 42 ms leading empty edit and two composition offsets, audio with a
// leading empty edit only in the second one), a single contiguous chunk per
// track and the first few samples' bytes.
//
// tiny_seg0.mp4: video 2 samples (256 ticks each at 15360), offsets 0/512,
//
//	sync/not sync; audio 3 samples (1024 ticks at 48000).
//
// tiny_seg1.mp4: video 2 samples (256 ticks, no ctts), audio 2 samples.
const (
	tinyVideoID        = 1
	tinyAudioID        = 2
	tinyVideoTS        = 15360
	tinyAudioTS        = 48000
	tinyVideoDelta     = 256
	tinyAudioDelta     = 1024
	tinyVideoInit      = 645 // 42 ms at movie timescale 1000, converted to 15360
	tinySeg0VideoDur   = 2 * tinyVideoDelta
	tinySeg0AudioDur   = 3 * tinyAudioDelta
	tinySeg1VideoDur   = 2 * tinyVideoDelta
	tinySeg1AudioDur   = 2 * tinyAudioDelta
	tinySeg1AudioInit  = 240 // 5 ms leading empty edit, converted to 48000
	tinyPLTargetDurTag = "#EXT-X-TARGETDURATION:2"
)

func readTiny(t *testing.T, name string) []byte {
	t.Helper()
	data, err := os.ReadFile(filepath.Join("testdata", name))
	if err != nil {
		t.Fatalf("read testdata/%s: %v", name, err)
	}
	return data
}

// tinyTrack is what one track of a tiny source segment holds, in sample order.
type tinyTrack struct {
	data  []byte
	sizes []uint32
	durs  []uint32
	ctos  []int32
	syncs []bool
}

// tinySource reads a tiny source segment the way the remuxer does, so the
// expected samples and flags come from the fixture itself.
func tinySource(t *testing.T, raw []byte) map[uint32]*tinyTrack {
	t.Helper()
	file, err := mp4.DecodeFile(bytes.NewReader(raw))
	if err != nil {
		t.Fatalf("decode source: %v", err)
	}
	out := map[uint32]*tinyTrack{}
	for _, trak := range file.Moov.Traks {
		stbl := trak.Mdia.Minf.Stbl
		nr := stbl.Stsz.GetNrSamples()
		durs, err := stbl.Stts.SampleDurations(nr)
		if err != nil {
			t.Fatalf("source track %d durations: %v", trak.Tkhd.TrackID, err)
		}
		ctos := make([]int32, nr)
		if stbl.Ctts != nil {
			if ctos, err = stbl.Ctts.CompositionTimeOffsets(nr); err != nil {
				t.Fatalf("source track %d ctts: %v", trak.Tkhd.TrackID, err)
			}
		}
		syncs := make([]bool, nr)
		if stbl.Stss != nil {
			if syncs, err = stbl.Stss.SampleIsSync(nr); err != nil {
				t.Fatalf("source track %d stss: %v", trak.Tkhd.TrackID, err)
			}
		} else {
			for i := range syncs {
				syncs[i] = true
			}
		}
		data, err := file.ReadSampleData(trak, 1, nr, nil, nil)
		if err != nil {
			t.Fatalf("source track %d data: %v", trak.Tkhd.TrackID, err)
		}
		var all []byte
		sizes := make([]uint32, nr)
		for i := range sizes {
			sizes[i] = stbl.Stsz.GetSampleSize(i + 1)
			all = append(all, data[:sizes[i]]...)
			data = data[sizes[i]:]
		}
		out[trak.Tkhd.TrackID] = &tinyTrack{data: all, sizes: sizes, durs: durs, ctos: ctos, syncs: syncs}
	}
	return out
}

// fragmentFromBody decodes a rebuilt media segment and returns its one
// moof+mdat fragment.
func fragmentFromBody(t *testing.T, body []byte) *mp4.Fragment {
	t.Helper()
	if len(body) < 8 || string(body[4:8]) != "moof" {
		head := body
		if len(head) > 8 {
			head = head[:8]
		}
		t.Fatalf("media segment does not start with moof: % X", head)
	}
	file, err := mp4.DecodeFile(bytes.NewReader(body))
	if err != nil {
		t.Fatalf("decode rebuilt fragment: %v", err)
	}
	if len(file.Segments) != 1 || len(file.Segments[0].Fragments) != 1 {
		t.Fatalf("segments = %d, fragments = %d", len(file.Segments), len(file.Segments[0].Fragments))
	}
	frag := file.Segments[0].Fragments[0]
	if frag.Moof == nil || frag.Mdat == nil {
		t.Fatalf("fragment lacks moof or mdat")
	}
	return frag
}

// checkTinyFragment compares a rebuilt fragment with the source track by
// track: decode times start at the given bases and run on, durations,
// composition offsets and sync flags are the source's, and every sample's
// bytes are the source's.
func checkTinyFragment(t *testing.T, body []byte, src map[uint32]*tinyTrack, bases map[uint32]uint64) {
	t.Helper()
	frag := fragmentFromBody(t, body)
	if len(frag.Moof.Trafs) != len(src) {
		t.Fatalf("trafs = %d, want %d", len(frag.Moof.Trafs), len(src))
	}
	for id, want := range src {
		var traf *mp4.TrafBox
		for _, cand := range frag.Moof.Trafs {
			if cand.Tfhd != nil && cand.Tfhd.TrackID == id {
				traf = cand
			}
		}
		if traf == nil || traf.Tfdt == nil {
			t.Fatalf("track %d: missing traf or tfdt", id)
		}
		if got := traf.Tfdt.BaseMediaDecodeTime(); got != bases[id] {
			t.Fatalf("track %d tfdt = %d, want %d", id, got, bases[id])
		}
		samples, err := frag.GetFullSamples(mp4.CreateTrex(id))
		if err != nil {
			t.Fatalf("track %d samples: %v", id, err)
		}
		if len(samples) != len(want.durs) {
			t.Fatalf("track %d samples = %d, want %d", id, len(samples), len(want.durs))
		}
		var got []byte
		dt := bases[id]
		for i, s := range samples {
			got = append(got, s.Data...)
			if s.DecodeTime != dt {
				t.Fatalf("track %d sample %d decode time = %d, want %d", id, i, s.DecodeTime, dt)
			}
			dt += uint64(s.Dur)
			if s.Dur != want.durs[i] {
				t.Fatalf("track %d sample %d dur = %d, want %d", id, i, s.Dur, want.durs[i])
			}
			if s.CompositionTimeOffset != want.ctos[i] {
				t.Fatalf("track %d sample %d cto = %d, want %d", id, i, s.CompositionTimeOffset, want.ctos[i])
			}
			isSync := s.Flags&mp4.SyncSampleFlags != 0
			if isSync != want.syncs[i] {
				t.Fatalf("track %d sample %d sync = %v, want %v", id, i, isSync, want.syncs[i])
			}
		}
		if !bytes.Equal(got, want.data) {
			t.Fatalf("track %d sample bytes differ (%d vs %d bytes)", id, len(got), len(want.data))
		}
	}
}

// pathHits counts upstream requests per path.
type pathHits struct {
	mu sync.Mutex
	m  map[string]int
}

func (p *pathHits) add(path string) {
	p.mu.Lock()
	if p.m == nil {
		p.m = map[string]int{}
	}
	p.m[path]++
	p.mu.Unlock()
}

func (p *pathHits) get(path string) int {
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.m[path]
}

// tinyUpstream serves the given bodies with Range and HEAD support.
func tinyUpstream(t *testing.T, segs map[string][]byte, hits *pathHits) *httptest.Server {
	t.Helper()
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if hits != nil {
			hits.add(r.URL.Path)
		}
		data, ok := segs[r.URL.Path]
		if !ok {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "application/octet-stream")
		http.ServeContent(w, r, "", time.Time{}, bytes.NewReader(data))
	}))
	t.Cleanup(up.Close)
	return up
}

// lastGen returns the newest generation of a quality the test server built.
func lastGen(t *testing.T, s *Server, typ string) *hlsGen {
	t.Helper()
	var gen *hlsGen
	for _, v := range s.hls {
		gens := v.gens[typ]
		if len(gens) > 0 {
			gen = gens[len(gens)-1]
		}
	}
	if gen == nil {
		t.Fatalf("no generation for %s", typ)
	}
	return gen
}

func mapLine(body string) (line, uri string, at int) {
	at = -1
	for i, l := range strings.Split(body, "\n") {
		if strings.HasPrefix(l, "#EXT-X-MAP:") {
			line = l
			at = i
			start := strings.Index(l, `URI="`)
			if start >= 0 {
				uri = l[start+5 : len(l)-1]
			}
			return
		}
	}
	return
}

func TestHLSFMP4PlaylistAndSegments(t *testing.T) {
	raw0 := readTiny(t, "tiny_seg0.mp4")
	raw1 := readTiny(t, "tiny_seg1.mp4")
	src0 := tinySource(t, raw0)
	src1 := tinySource(t, raw1)
	hits := &pathHits{}
	up := tinyUpstream(t, map[string][]byte{"/seg0.ts": raw0, "/seg1.ts": raw1}, hits)

	s := hlsTestServer(t)
	playlist := "#EXTM3U\n" + tinyPLTargetDurTag + "\n#EXT-X-DISCONTINUITY\n#EXTINF:2,\n" +
		up.URL + "/seg0.ts\n#EXTINF:2,\n" + up.URL + "/seg1.ts\n#EXT-X-ENDLIST\n"
	urls := s.AddHLS("movie.mp4", []HLSQuality{{Type: "M3U8_AUTO_720", Label: "高清 720P"}}, func(ctx context.Context, q string) ([]byte, error) {
		return []byte(playlist), nil
	})
	rec := call(s, "GET", urls["M3U8_AUTO_720"], nil)
	if rec.Code != 200 {
		t.Fatalf("playlist = %d %q", rec.Code, rec.Body.String())
	}
	body := rec.Body.String()

	// The playlist now names the shared initialisation section, right
	// before the first segment (after its discontinuity), and every media
	// line still points at this server.
	lines := strings.Split(body, "\n")
	wantFirst := []string{"#EXTM3U", tinyPLTargetDurTag, "#EXT-X-DISCONTINUITY"}
	for i, want := range wantFirst {
		if lines[i] != want {
			t.Fatalf("playlist line %d = %q, want %q\n%s", i, lines[i], want, body)
		}
	}
	_, mapURI, mapAt := mapLine(body)
	if mapAt != len(wantFirst) {
		t.Fatalf("EXT-X-MAP at line %d, want %d\n%s", mapAt, len(wantFirst), body)
	}
	if !strings.HasSuffix(mapURI, "/init/0.mp4") {
		t.Fatalf("EXT-X-MAP URI = %q", mapURI)
	}
	segLines := playlistLines(body)
	if len(segLines) != 2 {
		t.Fatalf("segments = %v", segLines)
	}
	if !strings.HasSuffix(segLines[0], "/seg/0/0.ts") || !strings.HasSuffix(segLines[1], "/seg/0/1.ts") {
		t.Fatalf("segment lines = %v", segLines)
	}
	gen := lastGen(t, s, "M3U8_AUTO_720")
	if gen.kind != hlsKindFMP4 || gen.plan == nil {
		t.Fatalf("server did not recognise the quality as fMP4: %+v", gen)
	}
	if len(gen.plan.tracks) != 2 || gen.plan.tracks[0].id != tinyVideoID || gen.plan.tracks[1].id != tinyAudioID {
		t.Fatalf("plan tracks = %+v", gen.plan.tracks)
	}
	if tr := gen.plan.tracks[0]; tr.timescale != tinyVideoTS || tr.initOffset != tinyVideoInit {
		t.Fatalf("video plan = %+v", tr)
	}
	if tr := gen.plan.tracks[1]; tr.timescale != tinyAudioTS || tr.initOffset != 0 {
		t.Fatalf("audio plan = %+v", tr)
	}

	// The playback: playlist caching must not fetch it again.
	again := call(s, "GET", urls["M3U8_AUTO_720"], nil)
	if again.Code != 200 || again.Body.String() != body {
		t.Fatalf("cached playlist = %d, differs = %v", again.Code, again.Body.String() != body)
	}

	// The initialisation section: ftyp + moov with mvex, no edit lists,
	// no sample tables and zero durations.
	initRec := call(s, "GET", mapURI, nil)
	if initRec.Code != 200 {
		t.Fatalf("init = %d %q", initRec.Code, initRec.Body.String())
	}
	for name, want := range map[string]string{"Content-Type": "video/mp4", "Accept-Ranges": "bytes", "Cache-Control": "no-store"} {
		if got := initRec.Header().Get(name); got != want {
			t.Fatalf("init %s = %q, want %q", name, got, want)
		}
	}
	initData := initRec.Body.Bytes()
	if len(initData) < 8 || string(initData[4:8]) != "ftyp" {
		t.Fatalf("init does not start with ftyp")
	}
	initFile, err := mp4.DecodeFile(bytes.NewReader(initData))
	if err != nil {
		t.Fatalf("decode init: %v", err)
	}
	if initFile.Ftyp == nil || initFile.Moov == nil || initFile.Moov.Mvhd == nil {
		t.Fatalf("init lacks ftyp/moov/mvhd")
	}
	if initFile.Moov.Mvhd.Duration != 0 {
		t.Fatalf("mvhd duration = %d", initFile.Moov.Mvhd.Duration)
	}
	if initFile.Moov.Mvex == nil || len(initFile.Moov.Mvex.Trexs) != 2 {
		t.Fatalf("mvex = %+v", initFile.Moov.Mvex)
	}
	for _, trak := range initFile.Moov.Traks {
		if trak.Edts != nil {
			t.Fatalf("trak %d still has edts", trak.Tkhd.TrackID)
		}
		for _, c := range trak.Children {
			if c.Type() == "edts" {
				t.Fatalf("trak %d still carries an edts child", trak.Tkhd.TrackID)
			}
		}
		if trak.Tkhd.Duration != 0 || trak.Mdia.Mdhd.Duration != 0 {
			t.Fatalf("trak %d durations not zeroed", trak.Tkhd.TrackID)
		}
		stbl := trak.Mdia.Minf.Stbl
		if stbl == nil || stbl.Stsd == nil {
			t.Fatalf("trak %d lost stsd", trak.Tkhd.TrackID)
		}
		// media3's BoxParser.parseStbl requires an stsz (even an empty one)
		// in a moov, so the init keeps empty stts/stsc/stsz/stco tables after
		// stsd. See resetSampleTables.
		wantTypes := []string{"stsd", "stts", "stsc", "stsz", "stco"}
		if len(stbl.Children) != len(wantTypes) {
			t.Fatalf("trak %d stbl children = %v, want %v", trak.Tkhd.TrackID, stbl.Children, wantTypes)
		}
		for i, want := range wantTypes {
			if got := stbl.Children[i].Type(); got != want {
				t.Fatalf("trak %d stbl child %d = %s, want %s", trak.Tkhd.TrackID, i, got, want)
			}
		}
		if len(stbl.Stts.SampleCount) != 0 || len(stbl.Stsc.Entries) != 0 ||
			len(stbl.Stsz.SampleSize) != 0 || stbl.Stsz.SampleNumber != 0 ||
			len(stbl.Stco.ChunkOffset) != 0 {
			t.Fatalf("trak %d sample tables are not empty: stts=%v stsc=%v stsz=%d/%v stco=%v",
				trak.Tkhd.TrackID, stbl.Stts.SampleCount, stbl.Stsc.Entries, stbl.Stsz.SampleNumber,
				stbl.Stsz.SampleSize, stbl.Stco.ChunkOffset)
		}
		if stbl.Stss != nil || stbl.Ctts != nil || stbl.Co64 != nil {
			t.Fatalf("trak %d still has progressive-only tables", trak.Tkhd.TrackID)
		}
	}

	// HEAD and Range on the initialisation section.
	head := call(s, "HEAD", mapURI, nil)
	if head.Code != 200 || head.Body.Len() != 0 || head.Header().Get("Content-Length") != strconv.Itoa(len(initData)) {
		t.Fatalf("init HEAD = %d len=%d cl=%q", head.Code, head.Body.Len(), head.Header().Get("Content-Length"))
	}
	part := call(s, "GET", mapURI, http.Header{"Range": {"bytes=0-9"}})
	if part.Code != 206 || !bytes.Equal(part.Body.Bytes(), initData[:10]) ||
		part.Header().Get("Content-Range") != "bytes 0-9/"+strconv.Itoa(len(initData)) {
		t.Fatalf("init range = %d %q %q", part.Code, part.Body.String(), part.Header().Get("Content-Range"))
	}
	badRange := call(s, "GET", mapURI, http.Header{"Range": {"bytes=999999-"}})
	if badRange.Code != 416 || badRange.Header().Get("Content-Range") != "bytes */"+strconv.Itoa(len(initData)) {
		t.Fatalf("init bad range = %d %q", badRange.Code, badRange.Header().Get("Content-Range"))
	}

	// Segment 0: rebuilt held in moof+mdat, samples unchanged, first decode
	// times at the track's initial offset.
	seg0 := call(s, "GET", segLines[0], nil)
	if seg0.Code != 200 {
		t.Fatalf("seg0 = %d %q", seg0.Code, seg0.Body.String())
	}
	if ct := seg0.Header().Get("Content-Type"); ct != "video/mp4" {
		t.Fatalf("seg0 content type = %q", ct)
	}
	frag0 := seg0.Body.Bytes()
	checkTinyFragment(t, frag0, src0, map[uint32]uint64{tinyVideoID: tinyVideoInit, tinyAudioID: 0})
	if got := hits.get("/seg0.ts"); got != 3 {
		// probe (16 B) + init head (up to 1 MiB) + full segment
		t.Fatalf("seg0 upstream requests = %d, want 3", got)
	}

	// Segment 1 continues the timeline by segment 0's sample durations. Its
	// head is not read: only the rebuild itself needs it.
	seg1 := call(s, "GET", segLines[1], nil)
	if seg1.Code != 200 {
		t.Fatalf("seg1 = %d %q", seg1.Code, seg1.Body.String())
	}
	frag1 := seg1.Body.Bytes()
	checkTinyFragment(t, frag1, src1, map[uint32]uint64{
		tinyVideoID: tinyVideoInit + tinySeg0VideoDur,
		tinyAudioID: tinySeg0AudioDur,
	})
	if got := hits.get("/seg1.ts"); got != 1 {
		t.Fatalf("seg1 upstream requests = %d, want 1", got)
	}

	// A Range on a rebuilt segment is answered from the rebuilt body, not
	// forwarded upstream; HEAD carries no body.
	hBefore := hits.get("/seg0.ts")
	rangeSeg := call(s, "GET", segLines[0], http.Header{"Range": {"bytes=0-99"}})
	if rangeSeg.Code != 206 || !bytes.Equal(rangeSeg.Body.Bytes(), frag0[:100]) ||
		rangeSeg.Header().Get("Content-Range") != "bytes 0-99/"+strconv.Itoa(len(frag0)) {
		t.Fatalf("seg range = %d %q %q", rangeSeg.Code, rangeSeg.Header().Get("Content-Range"), rangeSeg.Body.String())
	}
	if hits.get("/seg0.ts") != hBefore {
		t.Fatalf("a cached segment range went upstream")
	}
	headSeg := call(s, "HEAD", segLines[1], nil)
	if headSeg.Code != 200 || headSeg.Body.Len() != 0 || headSeg.Header().Get("Content-Length") != strconv.Itoa(len(frag1)) {
		t.Fatalf("seg HEAD = %d len=%d cl=%q", headSeg.Code, headSeg.Body.Len(), headSeg.Header().Get("Content-Length"))
	}
	if hits.get("/seg1.ts") != 1 {
		t.Fatalf("HEAD of a cached segment went upstream")
	}

	// Unknown generations and segment indexes are 404s.
	badGen := strings.Replace(segLines[0], "/seg/0/", "/seg/999/", 1)
	if r := call(s, "GET", badGen, nil); r.Code != 404 {
		t.Fatalf("bad generation = %d", r.Code)
	}
	badIdx := strings.TrimSuffix(segLines[0], "0.ts") + "9.ts"
	if r := call(s, "GET", badIdx, nil); r.Code != 404 {
		t.Fatalf("bad segment index = %d", r.Code)
	}
	badInit := strings.Replace(mapURI, "/init/0.mp4", "/init/999.mp4", 1)
	if r := call(s, "GET", badInit, nil); r.Code != 404 {
		t.Fatalf("bad init generation = %d", r.Code)
	}
}

func TestHLSFMP4RefreshesExpiredPlaylist(t *testing.T) {
	raw0 := readTiny(t, "tiny_seg0.mp4")
	raw1 := readTiny(t, "tiny_seg1.mp4")
	src0 := tinySource(t, raw0)
	var expires atomic.Bool
	hits := &pathHits{}
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits.add(r.URL.Path)
		switch r.URL.Path {
		case "/new0.ts":
			w.Header().Set("Content-Type", "application/octet-stream")
			http.ServeContent(w, r, "", time.Time{}, bytes.NewReader(raw0))
		case "/new1.ts":
			w.Header().Set("Content-Type", "application/octet-stream")
			http.ServeContent(w, r, "", time.Time{}, bytes.NewReader(raw1))
		case "/old0.ts", "/old1.ts":
			if expires.Load() {
				http.Error(w, "expired", http.StatusForbidden)
				return
			}
			data := raw0
			if r.URL.Path == "/old1.ts" {
				data = raw1
			}
			w.Header().Set("Content-Type", "application/octet-stream")
			http.ServeContent(w, r, "", time.Time{}, bytes.NewReader(data))
		default:
			http.NotFound(w, r)
		}
	}))
	defer up.Close()

	var fetches atomic.Int32
	fetch := func(ctx context.Context, q string) ([]byte, error) {
		fetches.Add(1)
		base := "/old"
		if expires.Load() {
			base = "/new"
		}
		return []byte("#EXTM3U\n" + tinyPLTargetDurTag + "\n#EXTINF:2,\n" + up.URL + base + "0.ts\n#EXTINF:2,\n" + up.URL + base + "1.ts\n#EXT-X-ENDLIST\n"), nil
	}
	s := hlsTestServer(t)
	urls := s.AddHLS("movie.mp4", []HLSQuality{{Type: "M3U8_AUTO_720"}}, fetch)
	rec := call(s, "GET", urls["M3U8_AUTO_720"], nil)
	if rec.Code != 200 {
		t.Fatalf("playlist = %d %q", rec.Code, rec.Body.String())
	}
	_, oldMapURI, _ := mapLine(rec.Body.String())
	segLines := playlistLines(rec.Body.String())
	if len(segLines) != 2 || oldMapURI == "" {
		t.Fatalf("playlist lines = %v map=%q", segLines, oldMapURI)
	}
	if fetches.Load() != 1 {
		t.Fatalf("playlist fetches = %d, want 1", fetches.Load())
	}

	// The signed addresses expire: the old segment answers 403 and the
	// playlist now names fresh ones. The player still gets the segment,
	// rebuilt from the fresh generation.
	expires.Store(true)
	r := call(s, "GET", segLines[0], nil)
	if r.Code != 200 {
		t.Fatalf("refreshed segment = %d %q", r.Code, r.Body.String())
	}
	checkTinyFragment(t, r.Body.Bytes(), src0, map[uint32]uint64{tinyVideoID: tinyVideoInit, tinyAudioID: 0})
	if fetches.Load() != 2 {
		t.Fatalf("playlist fetches = %d, want 2 (initial load + refresh)", fetches.Load())
	}
	freshHits := hits.get("/new0.ts")

	// The old generation now points at the fresh one: the same request is
	// answered from the rebuilt cache with no upstream call at all.
	again := call(s, "GET", segLines[0], nil)
	if again.Code != 200 || !bytes.Equal(again.Body.Bytes(), r.Body.Bytes()) {
		t.Fatalf("replacement = %d, same body = %v", again.Code, bytes.Equal(again.Body.Bytes(), r.Body.Bytes()))
	}
	if fetches.Load() != 2 || hits.get("/new0.ts") != freshHits {
		t.Fatalf("after replacement: fetches=%d new0 hits=%d, want 2 and %d", fetches.Load(), hits.get("/new0.ts"), freshHits)
	}

	// An initialisation section URL from the old playlist follows the
	// replacement too, so a player holding the old playlist can still init.
	initRec := call(s, "GET", oldMapURI, nil)
	if initRec.Code != 200 || len(initRec.Body.Bytes()) < 8 || string(initRec.Body.Bytes()[4:8]) != "ftyp" {
		t.Fatalf("old generation init = %d %q", initRec.Code, initRec.Body.String())
	}
}

// TestHLSFMP4RefreshesOnExpiredTimelineHead: seeking to a segment whose
// preceding durations are unknown makes the handler read the heads of the
// segments before it. If one of those addresses expired, the playlist is
// refreshed and the same position is served from the fresh generation.
func TestHLSFMP4RefreshesOnExpiredTimelineHead(t *testing.T) {
	raw0 := readTiny(t, "tiny_seg0.mp4")
	raw1 := readTiny(t, "tiny_seg1.mp4")
	src0 := tinySource(t, raw0)
	var expireMiddle atomic.Bool
	hits := &pathHits{}
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits.add(r.URL.Path)
		var data []byte
		switch r.URL.Path {
		case "/old0.ts", "/new0.ts", "/old2.ts", "/new2.ts":
			data = raw0
		case "/old1.ts", "/new1.ts":
			data = raw1
			if strings.HasPrefix(r.URL.Path, "/old") && expireMiddle.Load() {
				http.Error(w, "expired", http.StatusForbidden)
				return
			}
		default:
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "application/octet-stream")
		http.ServeContent(w, r, "", time.Time{}, bytes.NewReader(data))
	}))
	defer up.Close()

	var fetches atomic.Int32
	fetch := func(ctx context.Context, q string) ([]byte, error) {
		fetches.Add(1)
		base := "/old"
		if expireMiddle.Load() {
			base = "/new"
		}
		return []byte("#EXTM3U\n" + tinyPLTargetDurTag + "\n#EXTINF:2,\n" + up.URL + base + "0.ts\n#EXTINF:2,\n" + up.URL + base + "1.ts\n#EXTINF:2,\n" + up.URL + base + "2.ts\n#EXT-X-ENDLIST\n"), nil
	}
	s := hlsTestServer(t)
	urls := s.AddHLS("movie.mp4", []HLSQuality{{Type: "M3U8_AUTO_720"}}, fetch)
	rec := call(s, "GET", urls["M3U8_AUTO_720"], nil)
	if rec.Code != 200 {
		t.Fatalf("playlist = %d %q", rec.Code, rec.Body.String())
	}
	segLines := playlistLines(rec.Body.String())
	if len(segLines) != 3 {
		t.Fatalf("segments = %v", segLines)
	}

	// Jump straight to the third segment: its decode time needs the
	// durations of the first two, so the second segment's head is read.
	// That address has expired by then.
	expireMiddle.Store(true)
	r := call(s, "GET", segLines[2], nil)
	if r.Code != 200 {
		t.Fatalf("segment after head refresh = %d %q", r.Code, r.Body.String())
	}
	checkTinyFragment(t, r.Body.Bytes(), src0, map[uint32]uint64{
		tinyVideoID: tinyVideoInit + tinySeg0VideoDur + tinySeg1VideoDur,
		tinyAudioID: tinySeg0AudioDur + tinySeg1AudioDur,
	})
	if fetches.Load() != 2 {
		t.Fatalf("playlist fetches = %d, want 2", fetches.Load())
	}
	if hits.get("/new2.ts") != 1 {
		t.Fatalf("new2 full fetches = %d, want 1", hits.get("/new2.ts"))
	}
}

// TestHLSLeavesTSPlaylistUnchanged: a quality whose first segment is not an
// MP4 init keeps the plain proxy path, with no added EXT-X-MAP, and the
// player's range is forwarded upstream as before.
func TestHLSLeavesTSPlaylistUnchanged(t *testing.T) {
	var rangeSeen string
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/ts0" {
			rangeSeen = r.Header.Get("Range")
			w.Header().Set("Content-Type", "video/mp2t")
			w.Write([]byte("\x47\x40\x00\x10segment"))
			return
		}
		http.NotFound(w, r)
	}))
	defer up.Close()
	s := hlsTestServer(t)
	playlist := "#EXTM3U\n" + tinyPLTargetDurTag + "\n#EXTINF:2,\n" + up.URL + "/ts0\n#EXT-X-ENDLIST\n"
	urls := s.AddHLS("movie.mp4", []HLSQuality{{Type: "M3U8_AUTO_480"}}, func(ctx context.Context, q string) ([]byte, error) {
		return []byte(playlist), nil
	})
	rec := call(s, "GET", urls["M3U8_AUTO_480"], nil)
	if rec.Code != 200 {
		t.Fatalf("playlist = %d %q", rec.Code, rec.Body.String())
	}
	if strings.Contains(rec.Body.String(), "#EXT-X-MAP") {
		t.Fatalf("TS playlist gained an EXT-X-MAP:\n%s", rec.Body.String())
	}
	lines := playlistLines(rec.Body.String())
	if len(lines) != 1 {
		t.Fatalf("segments = %v", lines)
	}
	if gen := lastGen(t, s, "M3U8_AUTO_480"); gen.kind != hlsKindTS || gen.plan != nil {
		t.Fatalf("TS quality detected as fMP4: kind=%v plan=%v", gen.kind, gen.plan)
	}
	r := call(s, "GET", lines[0], http.Header{"Range": {"bytes=0-3"}})
	if r.Code != 200 || r.Body.String() != "\x47\x40\x00\x10segment" {
		t.Fatalf("TS segment = %d %q", r.Code, r.Body.String())
	}
	if rangeSeen != "bytes=0-3" {
		t.Fatalf("TS range = %q, want the player's range forwarded", rangeSeen)
	}
}

// TestHLSFMP4AfterExpiredProbeRoutesRebuiltSegment: if the first segment's
// address has already expired while the playlist is probed, the quality
// cannot be recognised and is served as TS for that load. When the segment
// request then refreshes the playlist, the fresh generation is recognised
// as fMP4 and the segment is rebuilt (matching the refreshed playlist) rather
// than proxied as raw progressive MP4 bytes.
func TestHLSFMP4AfterExpiredProbeRoutesRebuiltSegment(t *testing.T) {
	raw0 := readTiny(t, "tiny_seg0.mp4")
	raw1 := readTiny(t, "tiny_seg1.mp4")
	src0 := tinySource(t, raw0)
	var refreshed atomic.Bool
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/new0.ts":
			w.Header().Set("Content-Type", "application/octet-stream")
			http.ServeContent(w, r, "", time.Time{}, bytes.NewReader(raw0))
		case "/new1.ts":
			w.Header().Set("Content-Type", "application/octet-stream")
			http.ServeContent(w, r, "", time.Time{}, bytes.NewReader(raw1))
		case "/old0.ts", "/old1.ts":
			http.Error(w, "expired", http.StatusForbidden)
		default:
			http.NotFound(w, r)
		}
	}))
	defer up.Close()

	var fetches atomic.Int32
	fetch := func(ctx context.Context, q string) ([]byte, error) {
		fetches.Add(1)
		base := "/old"
		if refreshed.Load() {
			base = "/new"
		}
		return []byte("#EXTM3U\n" + tinyPLTargetDurTag + "\n#EXTINF:2,\n" + up.URL + base + "0.ts\n#EXTINF:2,\n" + up.URL + base + "1.ts\n#EXT-X-ENDLIST\n"), nil
	}
	s := hlsTestServer(t)
	urls := s.AddHLS("movie.mp4", []HLSQuality{{Type: "M3U8_AUTO_720"}}, fetch)
	rec := call(s, "GET", urls["M3U8_AUTO_720"], nil)
	if rec.Code != 200 {
		t.Fatalf("playlist = %d %q", rec.Code, rec.Body.String())
	}
	// The expired probe left the playlist on the TS path: no EXT-X-MAP.
	if strings.Contains(rec.Body.String(), "#EXT-X-MAP") {
		t.Fatalf("expired probe still produced EXT-X-MAP:\n%s", rec.Body.String())
	}
	if gen := lastGen(t, s, "M3U8_AUTO_720"); gen.kind != hlsKindTS {
		t.Fatalf("expired probe kind = %v, want TS", gen.kind)
	}
	segLines := playlistLines(rec.Body.String())
	if len(segLines) != 2 {
		t.Fatalf("segments = %v", segLines)
	}

	// The segment request refreshes the playlist; the new generation is
	// fMP4, so the response must be a rebuilt fragment.
	refreshed.Store(true)
	r := call(s, "GET", segLines[0], nil)
	if r.Code != 200 {
		t.Fatalf("segment = %d %q", r.Code, r.Body.String())
	}
	if ct := r.Header().Get("Content-Type"); ct != "video/mp4" {
		t.Fatalf("rebuilt segment content type = %q", ct)
	}
	checkTinyFragment(t, r.Body.Bytes(), src0, map[uint32]uint64{tinyVideoID: tinyVideoInit, tinyAudioID: 0})
	if fetches.Load() != 2 {
		t.Fatalf("playlist fetches = %d, want 2", fetches.Load())
	}

	// The cached playlist has been replaced by the fresh one, which now
	// carries the EXT-X-MAP the player needs on its next load.
	next := call(s, "GET", urls["M3U8_AUTO_720"], nil)
	_, mapURI, _ := mapLine(next.Body.String())
	if mapURI == "" || !strings.HasSuffix(mapURI, "/init/1.mp4") {
		t.Fatalf("refreshed playlist map = %q\n%s", mapURI, next.Body.String())
	}
}

func TestInsertHLSExtMap(t *testing.T) {
	body := []byte("#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-DISCONTINUITY\n#EXTINF:2,\nhttp://x/a\n#EXTINF:2,\nhttp://x/b\n#EXT-X-ENDLIST\n")
	want := "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-DISCONTINUITY\n" +
		`#EXT-X-MAP:URI="http://127.0.0.1:1/hls/t/q/init/7.mp4"` + "\n" +
		"#EXTINF:2,\nhttp://x/a\n#EXTINF:2,\nhttp://x/b\n#EXT-X-ENDLIST\n"
	if got := string(insertHLSExtMap(body, "http://127.0.0.1:1/hls/t/q/", 7)); got != want {
		t.Fatalf("inserted playlist =\n%q\nwant\n%q", got, want)
	}
	// A playlist without a media segment is not touched.
	plain := "#EXTM3U\n#EXT-X-ENDLIST\n"
	if got := string(insertHLSExtMap([]byte(plain), "b/", 1)); got != plain {
		t.Fatalf("no-EXTINF playlist changed: %q", got)
	}
	// A playlist with an existing EXT-X-MAP is not given a second one:
	// insertHLSExtMap only inserts at the first EXTINF; the caller uses it
	// for progressive-MP4 playlists, which have no EXT-X-MAP.
}

func TestFMP4InitOffsetHonoursLeadingEmptyEditsOnly(t *testing.T) {
	trak0 := func(raw []byte, id uint32) *mp4.TrakBox {
		file, err := mp4.DecodeFile(bytes.NewReader(raw))
		if err != nil {
			t.Fatalf("decode: %v", err)
		}
		for _, trak := range file.Moov.Traks {
			if trak.Tkhd.TrackID == id {
				return trak
			}
		}
		t.Fatalf("track %d missing", id)
		return nil
	}
	raw0 := readTiny(t, "tiny_seg0.mp4")
	raw1 := readTiny(t, "tiny_seg1.mp4")
	movieTS := uint32(1000)
	if got := fmp4InitOffset(trak0(raw0, tinyVideoID), movieTS); got != tinyVideoInit {
		t.Fatalf("seg0 video init offset = %d, want %d", got, tinyVideoInit)
	}
	if got := fmp4InitOffset(trak0(raw0, tinyAudioID), movieTS); got != 0 {
		t.Fatalf("seg0 audio init offset = %d, want 0", got)
	}
	if got := fmp4InitOffset(trak0(raw1, tinyAudioID), movieTS); got != tinySeg1AudioInit {
		t.Fatalf("seg1 audio init offset = %d, want %d", got, tinySeg1AudioInit)
	}

	// Only the leading run of empty edits counts: a later empty edit (the
	// transcoder writes cycling ones on audio) must not delay the track.
	elst := &mp4.ElstBox{Entries: []mp4.ElstEntry{
		{SegmentDuration: 5, MediaTime: -1, MediaRateInteger: 1},
		{SegmentDuration: 10, MediaTime: -1, MediaRateInteger: 1},
		{SegmentDuration: 100, MediaTime: 0, MediaRateInteger: 1},
		{SegmentDuration: 20, MediaTime: -1, MediaRateInteger: 1},
	}}
	trak := trak0(raw1, tinyAudioID)
	trak.Edts = &mp4.EdtsBox{Elst: []*mp4.ElstBox{elst}}
	if got, want := fmp4InitOffset(trak, movieTS), uint64((5+10)*tinyAudioTS/1000); got != want {
		t.Fatalf("leading empty edits = %d, want %d", got, want)
	}
	trak.Edts = nil
	if got := fmp4InitOffset(trak, movieTS); got != 0 {
		t.Fatalf("no edts = %d, want 0", got)
	}
}

func TestRemuxFMP4SegmentRejectsInvalidInput(t *testing.T) {
	plan := &hlsFMP4Plan{tracks: []hlsFMP4Track{{id: tinyVideoID, timescale: tinyVideoTS, initOffset: tinyVideoInit}}}
	if _, _, err := remuxFMP4Segment([]byte("not an mp4 at all"), plan, 0, []uint64{0}); err == nil {
		t.Fatalf("garbage input was accepted")
	}
	raw0 := readTiny(t, "tiny_seg0.mp4")
	noTracks := &hlsFMP4Plan{tracks: []hlsFMP4Track{{id: 99, timescale: 1}}}
	if _, _, err := remuxFMP4Segment(raw0, noTracks, 0, []uint64{0}); err == nil {
		t.Fatalf("a segment without any planned track was accepted")
	}
	// The plan's track is present; a missing base would panic/test badly, so
	// only the positive path with a correct base is exercised here.
	out, durs, err := remuxFMP4Segment(raw0, plan, 0, []uint64{tinyVideoInit})
	if err != nil {
		t.Fatalf("valid segment with one planned track: %v", err)
	}
	if len(out) == 0 || string(out[4:8]) != "moof" {
		t.Fatalf("output is not a fragment: % X", out[:min(8, len(out))])
	}
	if durs[tinyVideoID] != tinySeg0VideoDur {
		t.Fatalf("durations = %v, want video %d", durs, tinySeg0VideoDur)
	}
}
