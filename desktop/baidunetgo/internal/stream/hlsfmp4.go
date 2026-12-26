package stream

import (
	"bufio"
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"strconv"
	"strings"
	"sync"

	"github.com/Eyevinn/mp4ff/mp4"
)

// The netdisk transcodes a video to several HLS qualities. The low ones
// (480P, 360P) are ordinary MPEG-TS, which a player demuxes as it comes.
// The high ones (1080P, 720P) are progressive MP4 cut into pieces: every
// segment starts with its own ftyp and moov and carries its samples in a
// plain mdat, and the playlist names the pieces ".ts" with no EXT-X-MAP.
//
// A player that opens such a playlist guesses MPEG-TS from the extension,
// sniffs the segment, finds no TS sync byte and fails with "Cannot find
// sync byte" or a malformed container error. The segments are not
// fragmented MP4 either: a sniffer looking for moof/mvex refuses them.
//
// This file turns a quality like that into real HLS fMP4 on the fly: one
// shared initialisation section (ftyp + moov with mvex, served as EXT-X-MAP)
// and one moof + mdat fragment per segment, with every track on a single
// continuous timeline. The samples themselves are not touched.

const (
	// hlsFMP4InitRange is the most of a segment's head that is asked for
	// when reading ftyp and moov. A segment's moov is a few kilobytes; the
	// range is only a ceiling and the body is closed as soon as moov has
	// been read.
	hlsFMP4InitRange = 1 << 20

	// hlsFMP4ProbeRange reads the signature at the start of a segment.
	hlsFMP4ProbeRange = "bytes=0-15"

	// hlsFMP4MetaWorkers bounds how many segment heads are read at once
	// when a seek needs the durations of segments not played yet.
	hlsFMP4MetaWorkers = 6

	// hlsFMP4CacheCap is how many rebuilt fragments are kept for re-reads.
	hlsFMP4CacheCap = 6
)

// hlsKind is what a quality's media segments are.
type hlsKind uint8

const (
	// hlsKindTS is the netdisk's original pipeline, proxied untouched.
	hlsKindTS hlsKind = iota
	// hlsKindFMP4 is progressive fMP4 rebuilt into HLS fMP4 fragments.
	hlsKindFMP4
)

// hlsUpstreamError is a non-success answer from the transcoder that the
// caller can act on: an expired signed address (403/404/410) is retried
// through a freshly fetched playlist.
type hlsUpstreamError struct {
	code int
	uri  string
}

func (e *hlsUpstreamError) Error() string {
	return fmt.Sprintf("转码服务返回 %d", e.code)
}

// isExpiredErr reports whether err is an expired signed address.
func isExpiredErr(err error) bool {
	var up *hlsUpstreamError
	return errors.As(err, &up) && expiredUpstream(up.code)
}

// hlsFMP4CacheKey names one rebuilt fragment: it belongs to the generation
// whose addresses and durations it was built from.
type hlsFMP4CacheKey struct {
	genID   uint64
	ordinal int
}

// hlsFMP4Track is one track of a quality as the fragments and the
// initialisation section describe it.
type hlsFMP4Track struct {
	id        uint32
	timescale uint32
	// initOffset is where the track's first sample sits in a segment's
	// movie timeline, in ticks of timescale: a leading empty edit delays
	// the track (video by about one frame in the first 720P segment).
	initOffset uint64
}

// hlsSegDurations is what one segment contributes to the continuous
// timeline: the total sample duration of each track, in its own timescale.
// It is filled from a segment's head when it was not rebuilt yet, or from
// the rebuild itself.
type hlsSegDurations struct {
	byTrack map[uint32]uint64
}

// hlsFMP4Plan is how a progressive-fMP4 quality is served as HLS fMP4:
// the shared initialisation section and the timeline that gives every
// segment's first sample its decode time.
type hlsFMP4Plan struct {
	uris   []string
	tracks []hlsFMP4Track
	init   []byte
	nsegs  int

	mu   sync.Mutex
	durs []*hlsSegDurations // by segment ordinal; nil means not known yet
}

// probeHLSKind reads the head of a quality's first segment to find out
// whether its segments are MPEG-TS or progressive fMP4. A quality that
// cannot be read is left on the old path: proxying its segments will show
// the real error, and every quality used to work that way.
func (s *Server) probeHLSKind(ctx context.Context, gen *hlsGen) (hlsKind, *hlsFMP4Plan, error) {
	uris := gen.segmentURIs()
	if len(uris) == 0 {
		return hlsKindTS, nil, nil
	}
	head, err := s.hlsGetBytes(ctx, uris[0], hlsFMP4ProbeRange, 16)
	if err != nil {
		// A playlist whose segment addresses already expired is not
		// fMP4-probed: the segment handler refreshes the playlist, and
		// the fresh generation is probed then.
		log.Printf("hls probe %s: %v", uriHost(uris[0]), err)
		return hlsKindTS, nil, nil
	}
	if len(head) < 8 || string(head[4:8]) != "ftyp" {
		return hlsKindTS, nil, nil
	}
	plan, err := s.buildFMP4Plan(ctx, uris)
	if err != nil {
		// The segment clearly is an MP4 init: serving it as TS would
		// just reproduce the failure, so the playlist reports the error
		// and is retried.
		return hlsKindTS, nil, err
	}
	return hlsKindFMP4, plan, nil
}

// buildFMP4Plan builds the initialisation section and the track layout of
// an fMP4 quality from its first segment's head.
func (s *Server) buildFMP4Plan(ctx context.Context, uris []string) (*hlsFMP4Plan, error) {
	raw, err := s.fetchFMP4Init(ctx, uris[0])
	if err != nil {
		return nil, fmt.Errorf("读取 fMP4 初始化段失败：%w", err)
	}
	file, err := mp4.DecodeFile(bytes.NewReader(raw), mp4.WithDecodeMode(mp4.DecModeLazyMdat))
	if err != nil {
		return nil, fmt.Errorf("解析 fMP4 初始化段失败：%w", err)
	}
	if file.Moov == nil || file.Moov.Mvhd == nil {
		return nil, errors.New("fMP4 初始化段缺少 moov")
	}
	movieTS := file.Moov.Mvhd.Timescale
	tracks := make([]hlsFMP4Track, 0, len(file.Moov.Traks))
	for _, trak := range file.Moov.Traks {
		if trak.Tkhd == nil || trak.Mdia == nil || trak.Mdia.Mdhd == nil {
			continue
		}
		tracks = append(tracks, hlsFMP4Track{
			id:         trak.Tkhd.TrackID,
			timescale:  trak.Mdia.Mdhd.Timescale,
			initOffset: fmp4InitOffset(trak, movieTS),
		})
	}
	if len(tracks) == 0 {
		return nil, errors.New("fMP4 初始化段没有轨道")
	}
	// The durations and edit lists are read before buildFMP4Init strips
	// them from the moov it repairs.
	durations := fmp4Durations(file)
	init, err := buildFMP4Init(file)
	if err != nil {
		return nil, err
	}
	plan := &hlsFMP4Plan{
		uris:   uris,
		tracks: tracks,
		init:   init,
		nsegs:  len(uris),
		durs:   make([]*hlsSegDurations, len(uris)),
	}
	plan.record(0, durations)
	return plan, nil
}

// fetchFMP4Init reads the ftyp and moov boxes at the head of a segment.
// The transcoder answers bounded ranges, so only the head is asked for and
// the body is closed once moov has been read.
func (s *Server) fetchFMP4Init(ctx context.Context, uri string) ([]byte, error) {
	res, err := s.fetchHLSReq(ctx, http.MethodGet, fmt.Sprintf("bytes=0-%d", hlsFMP4InitRange-1), uri)
	if err != nil {
		return nil, err
	}
	if expiredUpstream(res.StatusCode) {
		code := res.StatusCode
		drain(res)
		return nil, &hlsUpstreamError{code: code, uri: uri}
	}
	if res.StatusCode >= 400 {
		status := res.Status
		drain(res)
		return nil, fmt.Errorf("服务器返回 %s", status)
	}
	defer res.Body.Close()

	br := bufio.NewReaderSize(io.LimitReader(res.Body, hlsFMP4InitRange), 64<<10)
	var out bytes.Buffer
	sawFtyp := false
	for {
		hdr := make([]byte, 8)
		if _, err := io.ReadFull(br, hdr); err != nil {
			return nil, fmt.Errorf("读取 ftyp/moov 失败：%w", err)
		}
		size := uint64(binary.BigEndian.Uint32(hdr[:4]))
		typ := string(hdr[4:8])
		if size == 1 {
			ext := make([]byte, 8)
			if _, err := io.ReadFull(br, ext); err != nil {
				return nil, fmt.Errorf("读取 %q 长度失败：%w", typ, err)
			}
			hdr = append(hdr, ext...)
			size = binary.BigEndian.Uint64(ext)
		}
		hdrLen := uint64(len(hdr))
		if size < hdrLen {
			return nil, fmt.Errorf("box %q 长度无效", typ)
		}
		switch typ {
		case "ftyp", "moov", "free", "skip":
		default:
			if sawFtyp {
				return nil, fmt.Errorf("初始化段在 moov 前出现 %q", typ)
			}
			return nil, fmt.Errorf("初始化段不是 MP4：首个 box 是 %q", typ)
		}
		bodyLen := size - hdrLen
		if bodyLen > hlsFMP4InitRange {
			return nil, fmt.Errorf("初始化段 %q 过大（%d 字节）", typ, size)
		}
		body := make([]byte, bodyLen)
		if _, err := io.ReadFull(br, body); err != nil {
			return nil, fmt.Errorf("读取初始化段 %q 失败：%w", typ, err)
		}
		out.Write(hdr)
		out.Write(body)
		switch typ {
		case "ftyp":
			sawFtyp = true
		case "moov":
			if !sawFtyp {
				return nil, errors.New("初始化段缺少 ftyp")
			}
			return out.Bytes(), nil
		}
	}
}

// buildFMP4Init turns a progressive segment's moov into the initialisation
// section of an fMP4 HLS stream: sample tables are emptied, edit lists and
// durations are dropped and a movie-extends box is added, so an extractor
// knows the samples arrive in fragments. Everything needed to configure the
// tracks (sample descriptions, timescales, track ids) is kept.
func buildFMP4Init(file *mp4.File) ([]byte, error) {
	if file.Ftyp == nil || file.Moov == nil || file.Moov.Mvhd == nil {
		return nil, errors.New("初始化段缺少 ftyp/moov")
	}
	moov := file.Moov
	moov.Mvhd.Duration = 0
	mvex := mp4.NewMvexBox()
	seen := map[uint32]bool{}
	for _, trak := range moov.Traks {
		if trak.Tkhd == nil || trak.Mdia == nil || trak.Mdia.Mdhd == nil ||
			trak.Mdia.Minf == nil || trak.Mdia.Minf.Stbl == nil {
			continue
		}
		id := trak.Tkhd.TrackID
		if seen[id] {
			continue
		}
		seen[id] = true
		trak.Tkhd.Duration = 0
		trak.Mdia.Mdhd.Duration = 0
		if trak.Edts != nil {
			trak.Edts = nil
			trak.Children = removeMP4Box(trak.Children, "edts")
		}
		resetSampleTables(trak.Mdia.Minf.Stbl)
		mvex.AddChild(mp4.CreateTrex(id))
	}
	if len(mvex.Trexs) == 0 {
		return nil, errors.New("初始化段没有轨道")
	}
	moov.Children = removeMP4Box(moov.Children, "mvex")
	moov.AddChild(mvex)
	var buf bytes.Buffer
	if err := file.Ftyp.Encode(&buf); err != nil {
		return nil, err
	}
	if err := moov.Encode(&buf); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

// resetSampleTables replaces a progressive stbl's sample tables with empty
// ones, keeping the sample descriptions the fragments refer to. The empty
// stsz is not optional: media3's BoxParser.parseStbl, which sits under
// ExoPlayer's fMP4 extractor, throws "Track has no sample table size
// information" when a moov has neither stsz nor stz2, even for a fragmented
// stream. Empty stts/stsc/stco are kept alongside it as a normal fMP4 init
// carries them, and fragmented extractors ignore their zero entries.
func resetSampleTables(stbl *mp4.StblBox) {
	stbl.Ctts = nil
	stbl.Stss = nil
	stbl.Co64 = nil
	stbl.Sdtp = nil
	stbl.Sbgp = nil
	stbl.Sbgps = nil
	stbl.Sgpd = nil
	stbl.Sgpds = nil
	stbl.Subs = nil
	stbl.Saio = nil
	stbl.Saiz = nil
	kept := make([]mp4.Box, 0, len(stbl.Children))
	for _, c := range stbl.Children {
		if c.Type() == "stsd" {
			kept = append(kept, c)
		}
	}
	stbl.Children = kept
	stbl.Stts = nil
	stbl.Stsc = nil
	stbl.Stsz = nil
	stbl.Stco = nil
	stbl.AddChild(&mp4.SttsBox{})
	stbl.AddChild(&mp4.StscBox{})
	stbl.AddChild(&mp4.StszBox{})
	stbl.AddChild(&mp4.StcoBox{})
}

// removeMP4Box returns children without boxes of the given type.
func removeMP4Box(children []mp4.Box, typ string) []mp4.Box {
	out := children[:0]
	for _, c := range children {
		if c.Type() != typ {
			out = append(out, c)
		}
	}
	return out
}

// fmp4Durations totals each track's sample durations in ticks of its own
// timescale. A progressive segment carries its track durations in stts;
// the elst entries only say where a track starts in the movie timeline.
func fmp4Durations(file *mp4.File) map[uint32]uint64 {
	out := make(map[uint32]uint64, len(file.Moov.Traks))
	for _, trak := range file.Moov.Traks {
		if trak.Tkhd == nil || trak.Mdia == nil || trak.Mdia.Minf == nil || trak.Mdia.Minf.Stbl == nil {
			continue
		}
		var total uint64
		if stts := trak.Mdia.Minf.Stbl.Stts; stts != nil {
			for i := range stts.SampleCount {
				if i < len(stts.SampleTimeDelta) {
					total += uint64(stts.SampleCount[i]) * uint64(stts.SampleTimeDelta[i])
				}
			}
		}
		out[trak.Tkhd.TrackID] = total
	}
	return out
}

// fmp4InitOffset is where a track's first sample sits in the movie timeline
// of a segment: a leading empty edit delays the track by that much (video
// by about one frame in the first 720P segment, audio not at all).
//
// Only the leading run of empty edits is honoured. The netdisk's splitter
// also writes later per-segment empty edits (0, 5, 10, 15 ms cycling on the
// audio track); honouring those would shorten the audio of every segment
// and make it drift behind the video by hundreds of milliseconds over a
// film, and the decoded audio of neighbouring segments is continuous
// without them. The timeline therefore accumulates real sample durations.
func fmp4InitOffset(trak *mp4.TrakBox, movieTimescale uint32) uint64 {
	if trak.Edts == nil || trak.Mdia == nil || trak.Mdia.Mdhd == nil || movieTimescale == 0 {
		return 0
	}
	ts := uint64(trak.Mdia.Mdhd.Timescale)
	if ts == 0 {
		return 0
	}
	for _, el := range trak.Edts.Elst {
		var empty uint64
		for _, e := range el.Entries {
			if e.MediaTime != -1 {
				break
			}
			empty += e.SegmentDuration
		}
		return empty * ts / uint64(movieTimescale)
	}
	return 0
}

// record remembers one segment's track durations, first writer winning:
// the rebuild and a head read of the same segment agree, and a segment's
// timeline position never changes.
func (p *hlsFMP4Plan) record(ordinal int, durations map[uint32]uint64) {
	if p == nil || ordinal < 0 || ordinal >= p.nsegs {
		return
	}
	p.mu.Lock()
	if p.durs[ordinal] == nil {
		p.durs[ordinal] = &hlsSegDurations{byTrack: durations}
	}
	p.mu.Unlock()
}

// ensureDurations makes sure the media duration of every segment before
// ordinal is known, because a segment's timestamps are the sum of the
// durations of every segment before it. Segments this process already
// rebuilt are known; for the others (a seek over segments not played yet)
// only the head of each is read, where stts already totals its durations.
func (s *Server) ensureDurations(ctx context.Context, plan *hlsFMP4Plan, upTo int) error {
	if upTo > plan.nsegs {
		upTo = plan.nsegs
	}
	plan.mu.Lock()
	var missing []int
	for n := 0; n < upTo; n++ {
		if plan.durs[n] == nil {
			missing = append(missing, n)
		}
	}
	plan.mu.Unlock()
	if len(missing) == 0 {
		return nil
	}

	type result struct {
		ordinal int
		durs    map[uint32]uint64
		err     error
	}
	results := make(chan result, len(missing))
	sem := make(chan struct{}, hlsFMP4MetaWorkers)
	var wg sync.WaitGroup
	for _, n := range missing {
		wg.Add(1)
		go func(n int, uri string) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()
			raw, err := s.fetchFMP4Init(ctx, uri)
			if err != nil {
				results <- result{ordinal: n, err: err}
				return
			}
			file, err := mp4.DecodeFile(bytes.NewReader(raw), mp4.WithDecodeMode(mp4.DecModeLazyMdat))
			if err != nil {
				results <- result{ordinal: n, err: fmt.Errorf("解析第 %d 片失败：%w", n+1, err)}
				return
			}
			if file.Moov == nil {
				results <- result{ordinal: n, err: fmt.Errorf("第 %d 片缺少 moov", n+1)}
				return
			}
			results <- result{ordinal: n, durs: fmp4Durations(file)}
		}(n, plan.uris[n])
	}
	wg.Wait()
	close(results)
	var firstErr error
	for r := range results {
		if r.err != nil {
			// An expired address matters more than a transient error: it
			// is what makes the handler refresh the playlist.
			if firstErr == nil || (isExpiredErr(r.err) && !isExpiredErr(firstErr)) {
				firstErr = r.err
			}
			continue
		}
		plan.record(r.ordinal, r.durs)
	}
	return firstErr
}

// baseTimes is the decode time of every track's first sample in segment
// ordinal, in that track's timescale: the track's initial offset plus the
// real sample durations of all segments before it. Each track accumulates
// its own durations, so a track whose samples run a little longer than the
// playlist's EXTINF (the 720P audio runs 274.1 s against 274 s of video)
// stays on a continuous timeline instead of drifting from the other track.
func (p *hlsFMP4Plan) baseTimes(ordinal int) ([]uint64, error) {
	if ordinal < 0 || ordinal >= p.nsegs {
		return nil, fmt.Errorf("分片序号 %d 超出范围", ordinal)
	}
	out := make([]uint64, len(p.tracks))
	p.mu.Lock()
	defer p.mu.Unlock()
	for ti, tr := range p.tracks {
		b := tr.initOffset
		for n := 0; n < ordinal; n++ {
			d := p.durs[n]
			if d == nil {
				return nil, fmt.Errorf("第 %d 片的时长未知", n+1)
			}
			b += d.byTrack[tr.id]
		}
		out[ti] = b
	}
	return out, nil
}

// remuxFMP4Segment rebuilds one progressive segment as a fragmented MP4
// media segment: a moof and an mdat carrying the same samples at decode
// times on the continuous timeline. The per-track durations are returned
// so the next segment's base can be computed without reading this
// segment's head again.
func remuxFMP4Segment(raw []byte, plan *hlsFMP4Plan, ordinal int, bases []uint64) ([]byte, map[uint32]uint64, error) {
	rs := bytes.NewReader(raw)
	file, err := mp4.DecodeFile(rs, mp4.WithDecodeMode(mp4.DecModeLazyMdat))
	if err != nil {
		return nil, nil, fmt.Errorf("解析分片失败：%w", err)
	}
	if file.Moov == nil {
		return nil, nil, errors.New("分片缺少 moov")
	}
	traks := make(map[uint32]*mp4.TrakBox, len(file.Moov.Traks))
	for _, trak := range file.Moov.Traks {
		if trak.Tkhd != nil && trak.Mdia != nil && trak.Mdia.Minf != nil && trak.Mdia.Minf.Stbl != nil {
			traks[trak.Tkhd.TrackID] = trak
		}
	}
	durations := fmp4Durations(file)

	type trackSamples struct {
		planIndex int
		id        uint32
		samples   []mp4.Sample
		data      []byte
	}
	var packs []trackSamples
	var trackIDs []uint32
	for ti, tr := range plan.tracks {
		trak := traks[tr.id]
		if trak == nil {
			continue
		}
		stbl := trak.Mdia.Minf.Stbl
		if stbl.Stts == nil || stbl.Stsz == nil {
			continue
		}
		nr := stbl.Stsz.GetNrSamples()
		if nr == 0 {
			continue
		}
		durs, err := stbl.Stts.SampleDurations(nr)
		if err != nil {
			return nil, nil, fmt.Errorf("轨道 %d 时长表：%w", tr.id, err)
		}
		var ctos []int32
		if stbl.Ctts != nil {
			ctos, err = stbl.Ctts.CompositionTimeOffsets(nr)
			if err != nil {
				return nil, nil, fmt.Errorf("轨道 %d 合成时间表：%w", tr.id, err)
			}
		}
		var sync []bool
		if stbl.Stss != nil {
			sync, err = stbl.Stss.SampleIsSync(nr)
			if err != nil {
				return nil, nil, fmt.Errorf("轨道 %d 同步样本表：%w", tr.id, err)
			}
		}
		data, err := file.ReadSampleData(trak, 1, nr, rs, nil)
		if err != nil {
			return nil, nil, fmt.Errorf("轨道 %d 样本数据：%w", tr.id, err)
		}
		samples := make([]mp4.Sample, nr)
		off := 0
		for i := uint32(0); i < nr; i++ {
			if durs[i] == 0 {
				return nil, nil, fmt.Errorf("轨道 %d 第 %d 个样本时长为 0", tr.id, i+1)
			}
			size := stbl.Stsz.GetSampleSize(int(i + 1)) // one-based
			if off+int(size) > len(data) {
				return nil, nil, fmt.Errorf("轨道 %d 样本数据不足", tr.id)
			}
			flags := mp4.SyncSampleFlags
			if sync != nil && !sync[i] {
				flags = mp4.NonSyncSampleFlags | mp4.SampleDependsOn1
			}
			var cto int32
			if ctos != nil {
				cto = ctos[i]
			}
			samples[i] = mp4.NewSample(flags, durs[i], size, cto)
			off += int(size)
		}
		if off != len(data) {
			return nil, nil, fmt.Errorf("轨道 %d 样本数据长度不符（%d != %d）", tr.id, off, len(data))
		}
		packs = append(packs, trackSamples{planIndex: ti, id: tr.id, samples: samples, data: data})
		trackIDs = append(trackIDs, tr.id)
	}
	if len(packs) == 0 {
		return nil, nil, errors.New("分片里没有可用的样本")
	}

	// The tracks are added in the order they appear in the moov (video
	// before audio), and each track's data is appended to the mdat right
	// after its samples, which is exactly the write order the trun data
	// offsets are computed from.
	frag, err := mp4.CreateMultiTrackFragment(uint32(ordinal+1), trackIDs)
	if err != nil {
		return nil, nil, err
	}
	for _, p := range packs {
		base := bases[p.planIndex]
		for _, sample := range p.samples {
			if err := frag.AddSampleToTrack(sample, p.id, base); err != nil {
				return nil, nil, err
			}
		}
		frag.Mdat.AddSampleDataPart(p.data)
	}
	frag.SetTrunDataOffsets()
	var out bytes.Buffer
	if err := frag.Encode(&out); err != nil {
		return nil, nil, err
	}
	return out.Bytes(), durations, nil
}

// hlsGetBytes reads at most limit bytes of an address, passing a range. It
// is a probe: one try, because a quality that cannot be read at all is left
// on the original proxy path and its first segment request shows the error.
func (s *Server) hlsGetBytes(ctx context.Context, uri, rng string, limit int64) ([]byte, error) {
	res, err := s.hlsDoReq(ctx, http.MethodGet, rng, uri)
	if err != nil {
		return nil, err
	}
	if expiredUpstream(res.StatusCode) {
		code := res.StatusCode
		drain(res)
		return nil, &hlsUpstreamError{code: code, uri: uri}
	}
	if res.StatusCode >= 400 {
		status := res.Status
		drain(res)
		return nil, fmt.Errorf("服务器返回 %s", status)
	}
	defer res.Body.Close()
	data, err := io.ReadAll(io.LimitReader(res.Body, limit))
	if err != nil {
		return nil, err
	}
	return data, nil
}

// fetchHLSFull reads a whole segment. A progressive fMP4 segment has to be
// rebuilt, so the player's range cannot be passed through to the
// transcoder; it is applied to the rebuilt fragment instead.
func (s *Server) fetchHLSFull(ctx context.Context, uri string) ([]byte, error) {
	res, err := s.fetchHLSReq(ctx, http.MethodGet, "", uri)
	if err != nil {
		return nil, err
	}
	if expiredUpstream(res.StatusCode) {
		code := res.StatusCode
		drain(res)
		return nil, &hlsUpstreamError{code: code, uri: uri}
	}
	if res.StatusCode >= 400 {
		status := res.Status
		drain(res)
		return nil, fmt.Errorf("服务器返回 %s", status)
	}
	data, err := io.ReadAll(res.Body)
	res.Body.Close()
	if err != nil {
		return nil, err
	}
	return data, nil
}

// fmp4Cached returns a rebuilt fragment kept for re-reads.
func (v *hlsVideo) fmp4Cached(key hlsFMP4CacheKey) ([]byte, bool) {
	v.mu.Lock()
	defer v.mu.Unlock()
	c := v.fmp4[key]
	if c == nil {
		return nil, false
	}
	return c.data, true
}

// cacheFMP4 keeps a rebuilt fragment, dropping the oldest beyond the cap.
func (v *hlsVideo) cacheFMP4(key hlsFMP4CacheKey, data []byte) {
	v.mu.Lock()
	defer v.mu.Unlock()
	if v.fmp4 == nil {
		v.fmp4 = map[hlsFMP4CacheKey]*hlsCachedMedia{}
	}
	if _, ok := v.fmp4[key]; !ok {
		v.fmp4Order = append(v.fmp4Order, key)
	}
	v.fmp4[key] = &hlsCachedMedia{data: data}
	for len(v.fmp4Order) > hlsFMP4CacheCap {
		old := v.fmp4Order[0]
		v.fmp4Order = v.fmp4Order[1:]
		delete(v.fmp4, old)
	}
}

// serveHLSInit serves a generation's shared initialisation section.
func (s *Server) serveHLSInit(w http.ResponseWriter, r *http.Request, v *hlsVideo, tok, typ string, genID uint64) {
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
	if gen == nil || gen.kind != hlsKindFMP4 || gen.plan == nil || len(gen.plan.init) == 0 {
		http.NotFound(w, r)
		return
	}
	writeMediaRange(w, r, gen.plan.init, "video/mp4")
}

// serveHLSFMP4Segment rebuilds and serves one segment of an fMP4 quality.
// An expired address (or an expired address while reading the segment
// heads needed for the timeline) refreshes the playlist and retries the
// same position from the fresh generation.
func (s *Server) serveHLSFMP4Segment(w http.ResponseWriter, r *http.Request, v *hlsVideo, tok, typ string, gen *hlsGen, genID uint64, ordinal int) {
	for attempt := 0; attempt < 2; attempt++ {
		if gen == nil || gen.kind != hlsKindFMP4 || gen.plan == nil {
			http.NotFound(w, r)
			return
		}
		plan := gen.plan
		key := hlsFMP4CacheKey{genID: gen.id, ordinal: ordinal}
		if data, ok := v.fmp4Cached(key); ok {
			writeMediaRange(w, r, data, "video/mp4")
			return
		}
		uri, ok := nthOf(gen, "seg", ordinal)
		if !ok || !proxyable(uri) {
			http.NotFound(w, r)
			return
		}
		if err := s.ensureDurations(r.Context(), plan, ordinal); err != nil {
			if isExpiredErr(err) {
				if fresh := v.replaceGen(s, tok, typ, genID); fresh != nil {
					gen, genID = fresh, fresh.id
					continue
				}
			}
			log.Printf("hls fmp4 seg %d head: %v", ordinal, err)
			http.Error(w, "读取分片失败："+err.Error(), http.StatusBadGateway)
			return
		}
		bases, err := plan.baseTimes(ordinal)
		if err != nil {
			log.Printf("hls fmp4 seg %d timeline: %v", ordinal, err)
			http.Error(w, "读取分片失败："+err.Error(), http.StatusBadGateway)
			return
		}
		raw, err := s.fetchHLSFull(r.Context(), uri)
		if err != nil {
			if isExpiredErr(err) {
				if fresh := v.replaceGen(s, tok, typ, genID); fresh != nil {
					gen, genID = fresh, fresh.id
					continue
				}
			}
			log.Printf("hls fmp4 seg %d fetch %s: %v (ctxerr %v)", ordinal, uriHost(uri), err, r.Context().Err())
			http.Error(w, "读取分片失败："+err.Error(), http.StatusBadGateway)
			return
		}
		out, durs, err := remuxFMP4Segment(raw, plan, ordinal, bases)
		if err != nil {
			log.Printf("hls fmp4 seg %d remux: %v", ordinal, err)
			http.Error(w, "读取分片失败："+err.Error(), http.StatusBadGateway)
			return
		}
		plan.record(ordinal, durs)
		v.cacheFMP4(key, out)
		writeMediaRange(w, r, out, "video/mp4")
		return
	}
	http.Error(w, "读取分片失败", http.StatusBadGateway)
}

// replaceGen refreshes a quality after an address expired and points the
// old generation at the new one, so later requests for it need no refresh.
func (v *hlsVideo) replaceGen(s *Server, tok, typ string, oldID uint64) *hlsGen {
	fresh := v.refresh(s, tok, typ)
	if fresh == nil {
		return nil
	}
	v.mu.Lock()
	if v.replaced[typ] == nil {
		v.replaced[typ] = map[uint64]uint64{}
	}
	v.replaced[typ][oldID] = fresh.id
	v.mu.Unlock()
	return fresh
}

// writeMediaRange serves an in-memory media body with the player's range.
func writeMediaRange(w http.ResponseWriter, r *http.Request, data []byte, contentType string) {
	size := int64(len(data))
	h := w.Header()
	h.Set("Accept-Ranges", "bytes")
	h.Set("Content-Type", contentType)
	h.Set("Cache-Control", "no-store")
	if size == 0 {
		h.Set("Content-Length", "0")
		w.WriteHeader(http.StatusOK)
		return
	}
	start, end, partial, ok := parseRange(r.Header.Get("Range"), size)
	if !ok {
		h.Set("Content-Range", fmt.Sprintf("bytes */%d", size))
		http.Error(w, "range not satisfiable", http.StatusRequestedRangeNotSatisfiable)
		return
	}
	h.Set("Content-Length", strconv.FormatInt(end-start+1, 10))
	if partial {
		h.Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", start, end, size))
		w.WriteHeader(http.StatusPartialContent)
	} else {
		w.WriteHeader(http.StatusOK)
	}
	if r.Method == http.MethodHead {
		return
	}
	w.Write(data[start : end+1])
}

// insertHLSExtMap puts the EXT-X-MAP tag naming the shared initialisation
// section before the first media segment of a rewritten playlist.
func insertHLSExtMap(body []byte, base string, genID uint64) []byte {
	lines := strings.Split(string(body), "\n")
	at := -1
	for i, line := range lines {
		if strings.HasPrefix(line, "#EXTINF") {
			at = i
			break
		}
	}
	if at < 0 {
		return body
	}
	tag := `#EXT-X-MAP:URI="` + base + "init/" + strconv.FormatUint(genID, 10) + `.mp4"`
	out := make([]string, 0, len(lines)+1)
	out = append(out, lines[:at]...)
	out = append(out, tag)
	out = append(out, lines[at:]...)
	return []byte(strings.Join(out, "\n"))
}
