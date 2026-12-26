//go:build linux

package fontconfig

import (
	"context"
	"os/exec"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	// timeout bounds fc-match: it answers in milliseconds, so a longer
	// wait only delays a frame.
	timeout = 500 * time.Millisecond
	// maxFamilies keeps the list short enough to draw and to read: the
	// first fontconfig picks, its fallbacks for missing glyphs, and a few
	// more in the order fontconfig itself would try them.
	maxFamilies = 6
)

// fcMatch is the program detection runs. Tests point it at a fake
// script; the PATH is searched when it holds a bare name.
var fcMatch = "fc-match"

// result is what fc-match said once; a zero result means none.
type result struct {
	families []string // the best match's families, then its fallbacks
	size     float32  // the point size fontconfig resolved for the match
	hasSize  bool
}

var (
	mu       sync.Mutex
	cached   result
	detected bool // whether cached holds an answer, failure included
)

// detect runs fc-match for the default sans-serif and parses the chain of
// families it would use and the size. It runs at most once per process,
// until Reset, as detection is cached.
func detect() result {
	mu.Lock()
	defer mu.Unlock()
	if detected {
		return cached
	}
	detected = true
	cached = probe()
	return cached
}

// probe asks fc-match for every match of the default sans-serif, best
// first, with each one's families and point size.
func probe() result {
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	out, err := exec.CommandContext(ctx, fcMatch, "-s", "-f", "%{family}\t%{size}\n", "sans-serif").Output()
	if err != nil {
		return result{}
	}
	return parse(string(out))
}

// parse reads one match per line, each "families,comma,separated<TAB>size",
// in fontconfig's order. The first usable family of each line joins the
// chain, deduplicated and capped; the size comes from the first line, the
// match itself, as the fallback lines carry other fonts' own sizes.
func parse(out string) result {
	var r result
	seen := map[string]bool{}
	for i, line := range strings.Split(strings.ReplaceAll(out, "\r\n", "\n"), "\n") {
		families, size := line, ""
		if k := strings.IndexByte(line, '\t'); k >= 0 {
			families, size = line[:k], line[k+1:]
		}
		if i == 0 {
			if pt, err := strconv.ParseFloat(strings.TrimSpace(size), 32); err == nil && pt > 0 {
				r.size, r.hasSize = float32(pt), true
			}
		}
		name := pickFamily(strings.Split(families, ","))
		if name == "" || seen[name] {
			continue
		}
		seen[name] = true
		r.families = append(r.families, name)
		if len(r.families) >= maxFamilies {
			break
		}
	}
	if len(r.families) == 0 {
		return result{}
	}
	return r
}

// pickFamily is the name to use for one match: the first all-ASCII one,
// which is the family's own name rather than a localized alias Pango may
// know under another name, else the first usable one at all.
func pickFamily(names []string) string {
	first := ""
	for _, name := range names {
		name = cleanFamily(name)
		if name == "" {
			continue
		}
		if first == "" {
			first = name
		}
		if isASCII(name) {
			return name
		}
	}
	return first
}

// cleanFamily drops the emptiness and placeholders fc-match can print in
// place of a real family.
func cleanFamily(s string) string {
	s = strings.TrimSpace(s)
	switch strings.ToLower(s) {
	case "", "-", "system", "system-ui", "sans-serif", "serif", "monospace", "ui-sans-serif", "ui-serif", "ui-monospace":
		return ""
	}
	for _, r := range s {
		if r < 0x20 || r == 0x7f {
			return ""
		}
	}
	return s
}

// isASCII reports whether s is plain ASCII, so a localized family name
// such as 霞鹜文楷 屏幕阅读版 does not stand for the family.
func isASCII(s string) bool {
	for _, r := range s {
		if r > 0x7e || r < 0x20 {
			return false
		}
	}
	return true
}

// List is the ordered chain of families fontconfig resolves for
// sans-serif, best first, each the family's ASCII name where it has one.
func List() []string {
	families := detect().families
	return append([]string(nil), families...)
}

// Families is that chain as the comma-separated list MyGo's theme takes
// for its font, or "" when nothing was found.
func Families() string { return strings.Join(detect().families, ",") }

// Family is the first, best family of the chain, or "".
func Family() string {
	if families := detect().families; len(families) > 0 {
		return families[0]
	}
	return ""
}

// Size is that family's size in points, and whether fontconfig gave one.
func Size() (float32, bool) {
	r := detect()
	return r.size, r.hasSize
}

// Detected describes the detected font for the interface, as
// "LXGW WenKai Screen, Noto Sans, Twemoji 12pt", or "" when nothing was
// found.
func Detected() string {
	r := detect()
	if len(r.families) == 0 {
		return ""
	}
	s := strings.Join(r.families, ", ")
	if r.hasSize {
		s += " " + strconv.FormatFloat(float64(r.size), 'f', -1, 32) + "pt"
	}
	return s
}

// Reset forgets the cached answer, so the next call asks fc-match again;
// the settings page's 重新检测 button uses it to pick up fonts installed
// while the app runs.
func Reset() {
	mu.Lock()
	detected = false
	cached = result{}
	mu.Unlock()
}
