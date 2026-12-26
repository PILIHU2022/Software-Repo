//go:build linux

package fontconfig

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// fakeFc points detection at a shell script that prints body, and clears
// the cache so the test sees this script.
func fakeFc(t *testing.T, body string) {
	t.Helper()
	dir := t.TempDir()
	p := filepath.Join(dir, "fc-match")
	script := "#!/bin/sh\n" + body + "\n"
	if err := os.WriteFile(p, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	old := fcMatch
	fcMatch = p
	Reset()
	t.Cleanup(func() {
		fcMatch = old
		Reset()
	})
}

// match formats one fc-match -s line: families comma-separated, a tab and
// the size.
func match(size string, families ...string) string {
	return strings.Join(families, ",") + "\t" + size
}

// TestChain checks the normal answer: the best match's localized and own
// name, then fontconfig's fallbacks, all in order, and the size of the
// match itself rather than of a fallback.
func TestChain(t *testing.T) {
	fakeFc(t, `printf '`+match("12", "霞鹜文楷 屏幕阅读版", "LXGW WenKai Screen")+"\n"+
		match("58.56", "Twemoji")+"\n"+
		match("12", "Noto Sans")+"\n"+
		match("12", "DejaVu Sans")+"\n'")
	if got := Family(); got != "LXGW WenKai Screen" {
		t.Errorf("Family() = %q, want the ASCII family name", got)
	}
	if got, want := Families(), "LXGW WenKai Screen,Twemoji,Noto Sans,DejaVu Sans"; got != want {
		t.Errorf("Families() = %q, want %q", got, want)
	}
	if got, want := strings.Join(List(), "|"), "LXGW WenKai Screen|Twemoji|Noto Sans|DejaVu Sans"; got != want {
		t.Errorf("List() = %q, want %q", got, want)
	}
	if pt, ok := Size(); !ok || pt != 12 {
		t.Errorf("Size() = %v, %v, want 12", pt, ok)
	}
	if got := Detected(); got != "LXGW WenKai Screen, Twemoji, Noto Sans, DejaVu Sans 12pt" {
		t.Errorf("Detected() = %q", got)
	}
}

// TestChainKeepsLocalizedName checks that a match with no ASCII name keeps
// its one name, so the chain still names a real family.
func TestChainKeepsLocalizedName(t *testing.T) {
	fakeFc(t, `printf '`+match("12", "霞鹜文楷 屏幕阅读版")+"\n'")
	if got := Family(); got != "霞鹜文楷 屏幕阅读版" {
		t.Errorf("Family() = %q", got)
	}
}

// TestChainFiltersPlaceholders checks that placeholders and blanks are
// dropped from the chain rather than passed to Pango.
func TestChainFiltersPlaceholders(t *testing.T) {
	fakeFc(t, `printf '`+match("12", "System")+"\n"+
		match("12", "sans-serif")+"\n"+
		match("12", "serif")+"\n"+
		match("12", "")+"\n"+
		match("12", "Real Font")+"\n'")
	if got, want := Families(), "Real Font"; got != want {
		t.Errorf("Families() = %q, want %q", got, want)
	}
}

// TestChainDedupes checks that a family fontconfig lists more than once,
// as it does for each matching file, joins the chain once.
func TestChainDedupes(t *testing.T) {
	fakeFc(t, `printf '`+match("12", "DejaVu Sans")+"\n"+
		match("12", "DejaVu Sans")+"\n"+
		match("12", "Arial")+"\n"+
		match("12", "DejaVu Sans")+"\n'")
	if got, want := Families(), "DejaVu Sans,Arial"; got != want {
		t.Errorf("Families() = %q, want %q", got, want)
	}
}

// TestChainCap checks that only the first maxFamilies families are kept.
func TestChainCap(t *testing.T) {
	var body strings.Builder
	body.WriteString("printf '")
	for i := 0; i < maxFamilies+4; i++ {
		if i > 0 {
			body.WriteString(`\n`)
		}
		body.WriteString(match("12", "Font "+string(rune('A'+i))))
	}
	body.WriteString("'\n")
	fakeFc(t, body.String())
	if got := len(List()); got != maxFamilies {
		t.Errorf("List() has %d families, want %d", got, maxFamilies)
	}
}

// TestSizeFirstLineOnly checks that a fallback font's own size, such as
// Twemoji's 58.56, does not become the interface size.
func TestSizeFirstLineOnly(t *testing.T) {
	fakeFc(t, `printf '`+match("12", "Main Font")+"\n"+
		match("58.56", "Twemoji")+"\n'")
	if pt, ok := Size(); !ok || pt != 12 {
		t.Errorf("Size() = %v, %v, want 12", pt, ok)
	}
}

// TestParseNoSize checks that a missing or unusable size line keeps the
// families and reports no size.
func TestParseNoSize(t *testing.T) {
	for _, size := range []string{"", "not-a-number", "0", "-3"} {
		fakeFc(t, `printf '`+match(size, "Some Font")+"\n'")
		if got := Families(); got != "Some Font" {
			t.Errorf("Families() = %q for size %q", got, size)
		}
		if _, ok := Size(); ok {
			t.Errorf("Size() said it had a size for %q", size)
		}
		if got := Detected(); got != "Some Font" {
			t.Errorf("Detected() = %q for size %q", got, size)
		}
	}
}

// TestDetectEmpty checks that no output means no font, not a panic.
func TestDetectEmpty(t *testing.T) {
	fakeFc(t, `exit 0`)
	if got := Families(); got != "" {
		t.Errorf("Families() = %q", got)
	}
	if got := List(); got != nil {
		t.Errorf("List() = %q", got)
	}
	if got := Family(); got != "" {
		t.Errorf("Family() = %q", got)
	}
	if _, ok := Size(); ok {
		t.Error("Size() said it had a size")
	}
	if got := Detected(); got != "" {
		t.Errorf("Detected() = %q", got)
	}
}

// TestDetectFailure checks a failing fc-match: empty, silently.
func TestDetectFailure(t *testing.T) {
	fakeFc(t, `exit 1`)
	if got := Families(); got != "" {
		t.Errorf("Families() = %q", got)
	}
	if _, ok := Size(); ok {
		t.Error("Size() said it had a size")
	}
}

// TestDetectTimeout checks that an fc-match that never answers is cut off
// by the timeout and leaves no font rather than hanging.
func TestDetectTimeout(t *testing.T) {
	fakeFc(t, `exec sleep 5`) // exec, so the timeout kills it rather than a shell
	start := time.Now()
	if got := Families(); got != "" {
		t.Errorf("Families() = %q", got)
	}
	if _, ok := Size(); ok {
		t.Error("Size() said it had a size")
	}
	if d := time.Since(start); d > 3*time.Second {
		t.Errorf("detection took %v, want about the timeout", d)
	}
}

// TestDetectCached checks that detection runs once: the script counts its
// calls, and changing the answer without Reset is ignored.
func TestDetectCached(t *testing.T) {
	dir := t.TempDir()
	counter := filepath.Join(dir, "count")
	p := filepath.Join(dir, "fc-match")
	script := "#!/bin/sh\necho x >> " + counter + "\nprintf '" + match("11", "Cached Font") + "\\n'\n"
	if err := os.WriteFile(p, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	old := fcMatch
	fcMatch = p
	Reset()
	t.Cleanup(func() {
		fcMatch = old
		Reset()
	})
	for i := 0; i < 3; i++ {
		Family()
		Families()
		List()
		Size()
		Detected()
	}
	data, err := os.ReadFile(counter)
	if err != nil {
		t.Fatal(err)
	}
	if n := strings.Count(string(data), "x"); n != 1 {
		t.Errorf("fc-match ran %d times, want once", n)
	}
}

// TestResetDetectsAgain checks that Reset makes the next call ask again,
// which the settings page's 重新检测 button needs.
func TestResetDetectsAgain(t *testing.T) {
	fakeFc(t, `printf '`+match("12", "First Font")+"\n'")
	if got := Family(); got != "First Font" {
		t.Fatalf("Family() = %q", got)
	}
	dir := t.TempDir()
	p := filepath.Join(dir, "fc-match")
	if err := os.WriteFile(p, []byte("#!/bin/sh\nprintf '"+match("13", "Second Font")+"\\n'\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	fcMatch = p
	Reset()
	if got := Family(); got != "Second Font" {
		t.Errorf("Family() after Reset = %q, want Second Font", got)
	}
	if pt, ok := Size(); !ok || pt != 13 {
		t.Errorf("Size() after Reset = %v, %v", pt, ok)
	}
}

// TestCRLF checks that fc-match's output survives CRLF line endings.
func TestCRLF(t *testing.T) {
	fakeFc(t, `printf '`+match("12", "Main Font")+`\r\n`+match("12", "Fallback")+`\r\n'`)
	if got, want := Families(), "Main Font,Fallback"; got != want {
		t.Errorf("Families() = %q, want %q", got, want)
	}
}
