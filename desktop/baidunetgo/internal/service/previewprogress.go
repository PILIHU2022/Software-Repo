package service

import (
	"math"
	"sync"
	"time"
)

// Preview phases reported by previewProgress.
const (
	// PreviewFetching is a netdisk download in progress.
	PreviewFetching = "fetching"
	// PreviewParsing is a PDF being opened by PDFium after its download.
	PreviewParsing = "parsing"
	// PreviewReady is a finished preview.
	PreviewReady = "ready"
	// PreviewError is a preview that failed; Error says why.
	PreviewError = "error"
)

// previewProgressTTL is how long a finished preview is kept after its last
// change, so a stale signal never sticks.
const previewProgressTTL = 30 * time.Second

// previewProgressActiveMax is the much longer cap for a download that is
// still in flight: a slow netdisk fetch must not vanish because it went
// quiet for the terminal TTL, or its eventual finish/fail would be lost.
const previewProgressActiveMax = 10 * time.Minute

// PreviewProgress is the download state of one preview, as the UI polls it
// at GET /api/preview/progress. Every field is always present; an unknown or
// expired path has an empty Phase and zeroes.
type PreviewProgress struct {
	Phase   string  `json:"phase"`
	Done    int64   `json:"done"`    // bytes read so far
	Total   int64   `json:"total"`   // bytes to read, 0 when unknown
	Speed   float64 `json:"speed"`   // bytes per second since the start
	Percent float64 `json:"percent"` // 0..100
	Elapsed float64 `json:"elapsed"` // seconds since the preview started
	Error   string  `json:"error"`   // why it failed, for Phase == "error"
}

// previewEntry is one path's progress. touched is when it last changed and
// is what the expiry is measured from.
type previewEntry struct {
	phase   string
	done    int64
	total   int64
	started time.Time
	touched time.Time
	err     string
}

// previewProgress is the in-memory registry the service keeps. It is cheap
// to read and never starts a download by itself.
type previewProgress struct {
	mu      sync.Mutex
	entries map[string]*previewEntry
}

// PreviewProgress returns how far the preview of p has got. It is a cheap
// in-memory read and never starts a download itself; an unknown or expired
// path is the zero value with an empty Phase.
func (s *Service) PreviewProgress(p string) PreviewProgress {
	return s.preview.get(cleanPath(p))
}

// readPreview runs one preview download and reports its bytes to the
// registry. It leaves the entry in previewFetching on success: a PDF still
// has to be parsed, so the caller moves it to parsing/ready (or fails it).
// A download error is recorded and wrapped with op.
func (s *Service) readPreview(op, path string, total int64, read func(report func(done int64)) ([]byte, error)) ([]byte, error) {
	s.preview.begin(path, total)
	data, err := read(func(done int64) { s.preview.advance(path, done) })
	if err != nil {
		werr := wrapNetdisk(op, err)
		s.preview.fail(path, werr)
		return nil, werr
	}
	return data, nil
}

// begin starts (or restarts) a preview's progress.
func (p *previewProgress) begin(path string, total int64) {
	now := time.Now()
	p.mu.Lock()
	p.pruneLocked(now)
	if p.entries == nil {
		p.entries = map[string]*previewEntry{}
	}
	p.entries[path] = &previewEntry{
		phase: PreviewFetching, total: total, started: now, touched: now,
	}
	p.mu.Unlock()
}

// advance records bytes read. remote.ReadAll calls it from several
// goroutines, so done never goes backwards.
func (p *previewProgress) advance(path string, done int64) {
	now := time.Now()
	p.mu.Lock()
	if e := p.entries[path]; e != nil && e.phase == PreviewFetching {
		if done > e.done {
			e.done = done
		}
		e.touched = now
	}
	p.mu.Unlock()
}

// setPhase moves an entry to another phase, keeping its byte counts.
func (p *previewProgress) setPhase(path, phase string) {
	now := time.Now()
	p.mu.Lock()
	if e := p.entries[path]; e != nil {
		e.phase = phase
		e.touched = now
	}
	p.mu.Unlock()
}

// finish marks a preview ready.
func (p *previewProgress) finish(path string) {
	now := time.Now()
	p.mu.Lock()
	if e := p.entries[path]; e != nil {
		e.phase = PreviewReady
		e.err = ""
		if e.total > 0 {
			e.done = e.total
		}
		e.touched = now
	}
	p.mu.Unlock()
}

// fail marks a preview failed with a message for the UI.
func (p *previewProgress) fail(path string, err error) {
	if err == nil {
		return
	}
	now := time.Now()
	p.mu.Lock()
	if e := p.entries[path]; e != nil {
		e.phase = PreviewError
		e.err = err.Error()
		e.touched = now
	}
	p.mu.Unlock()
}

// get returns an entry for the UI, pruning expired ones first. An unknown
// path is the zero value with an empty Phase.
func (p *previewProgress) get(path string) PreviewProgress {
	now := time.Now()
	p.mu.Lock()
	defer p.mu.Unlock()
	p.pruneLocked(now)
	e := p.entries[path]
	if e == nil {
		return PreviewProgress{}
	}
	out := PreviewProgress{Phase: e.phase, Done: e.done, Total: e.total, Error: e.err}
	if !e.started.IsZero() {
		// An active download runs against the clock; a finished one keeps
		// the speed it ended with instead of decaying until it expires.
		end := now
		if e.phase == PreviewReady || e.phase == PreviewError {
			end = e.touched
		}
		elapsed := end.Sub(e.started).Seconds()
		if elapsed < 0 {
			elapsed = 0
		}
		out.Elapsed = round2(elapsed)
		if elapsed > 0 {
			out.Speed = round2(float64(e.done) / elapsed)
		}
	}
	switch {
	case e.total > 0:
		pct := float64(e.done) * 100 / float64(e.total)
		if pct > 100 {
			pct = 100
		}
		out.Percent = round2(pct)
	case e.phase == PreviewReady:
		// A zero-byte file has nothing to read but is done.
		out.Percent = 100
	}
	return out
}

// pruneLocked drops entries nothing has touched for a while.
func (p *previewProgress) pruneLocked(now time.Time) {
	for path, e := range p.entries {
		switch e.phase {
		case PreviewFetching, PreviewParsing:
			// In flight: the short TTL is about finished previews the UI
			// polls once. An active download is kept until its much longer
			// cap, so a slow one can still report ready or error.
			if now.Sub(e.started) > previewProgressActiveMax {
				delete(p.entries, path)
			}
		default:
			if now.Sub(e.touched) > previewProgressTTL {
				delete(p.entries, path)
			}
		}
	}
}

// round2 keeps the JSON numbers the UI shows short.
func round2(v float64) float64 { return math.Round(v*100) / 100 }
