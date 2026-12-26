package app

import (
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/egoist/mygo/ui"
)

func TestFolderDropAndHover(t *testing.T) {
	a, tt, srv := signedIn(t)
	tt.Advance(time.Second)
	r, ok := tt.Find("照片")
	if !ok {
		t.Fatal("missing photo folder")
	}
	at := r.Center()
	path := filepath.Join(t.TempDir(), "直达.txt")
	if err := os.WriteFile(path, []byte("hello"), 0600); err != nil {
		t.Fatal(err)
	}
	if !tt.DragFiles(at) || !tt.HasText("到「照片」") {
		t.Fatalf("folder target: %q", tt.Texts())
	}
	save(t, tt, "drop-folder")
	if !tt.DropFiles(at, path) {
		t.Fatal("drop rejected")
	}
	waitUntil(t, tt, "folder upload", func() bool { return srv.Exists("/照片/直达.txt") })
	if a.currentDir() != "/" || srv.Exists("/直达.txt") {
		t.Error("drop used parent or opened folder too soon")
	}
	tt.DragFiles(at)
	tt.Advance(350 * time.Millisecond)
	tt.DragFilesOut()
	tt.Advance(time.Second)
	if a.currentDir() != "/" {
		t.Fatal("hover after leave")
	}
	tt.DragFiles(at)
	tt.Advance(time.Second)
	tt.DragFilesOut()
	waitUntil(t, tt, "hovered listing", func() bool { return a.listings["/照片"] != nil && listed(a, "/照片", "直达.txt") })
	if a.currentDir() != "/照片" {
		t.Fatal(a.currentDir())
	}
}

func TestFixedSidebarKeepsBrowserStatus(t *testing.T) {
	a, tt, _ := signedIn(t)
	tt.Advance(time.Second)
	status := itoa(len(a.listings["/"].files)) + " 项"
	if tt.HasText("显示详情栏") {
		t.Fatal("obsolete inspector button still present")
	}
	if !tt.HasText(status) {
		t.Fatalf("missing browser status: %q", status)
	}
	before, found := tt.Find("隐藏侧栏")
	tt.Key(ui.Cmd|ui.Shift, ui.KeyS)
	tt.Advance(300 * time.Millisecond)
	if !a.sidebarCollapsed || !tt.HasText("显示侧栏") || !tt.HasText(status) || tt.HasText("演示用户") {
		t.Fatalf("sidebar shortcut or status bar: %q", tt.Texts())
	}
	if after, ok := tt.Find("显示侧栏"); !found || !ok || before != after {
		t.Fatalf("sidebar toggle moved from %v to %v", before, after)
	}
	if err := tt.Click("显示侧栏"); err != nil {
		t.Fatal(err)
	}
	waitFor(t, tt, "演示用户")
	tt.Advance(300 * time.Millisecond)
	file, ok := tt.Find("README.md")
	if !ok {
		t.Fatal("missing README.md")
	}
	// Drag where the old splitter was. The file pane must stay put.
	from := ui.Point{X: sidebarWidth, Y: 320}
	tt.Drag(from, ui.Point{X: from.X + 80, Y: from.Y})
	tt.Advance(300 * time.Millisecond)
	if after, ok := tt.Find("README.md"); !ok || after.X != file.X {
		t.Fatalf("drag moved file pane from %v to %v", file, after)
	}
	tt.Resize(780, 600)
	tt.Advance(time.Second)
	if narrow, ok := tt.Find("README.md"); !ok || narrow.X != file.X || a.sidebarCollapsed || !tt.HasText(status) {
		t.Fatalf("narrow window changed sidebar width or lost the status bar: %v -> %v", file, narrow)
	}
	save(t, tt, "sidebar-fixed-narrow")
	tt.Key(ui.Cmd|ui.Shift, ui.KeyS)
	tt.Advance(60 * time.Millisecond)
	mid, ok := tt.Find("README.md")
	if !ok || mid.X >= file.X || mid.X <= file.X-sidebarWidth {
		t.Fatalf("no intermediate position: %v -> %v", file, mid)
	}
	if err := tt.Click("显示侧栏"); err != nil {
		t.Fatal(err)
	}
	tt.Advance(time.Second)
	if end, ok := tt.Find("README.md"); !ok || end.X != file.X {
		t.Fatalf("reversal: %v", end)
	}
	tt.SetReduceMotion(true)
	tt.Key(ui.Cmd|ui.Shift, ui.KeyS)
	tt.Advance(16 * time.Millisecond)
	if tt.HasText("演示用户") || !tt.HasText(status) {
		t.Fatal("reduced motion should collapse immediately")
	}
}

func TestMarkdownFindAndSearchHistory(t *testing.T) {
	a, tt, _ := signedIn(t)
	a.rememberSearch("示例")
	a.rememberSearch("Go")
	a.rememberSearch("go")
	if got := a.searchHistory(); len(got) != 2 || got[0] != "go" {
		t.Fatalf("%q", got)
	}
	a.settings.SearchUK++
	if len(a.searchHistory()) != 0 {
		t.Fatal("another account's search")
	}
	a.open(fileNamed(t, a, "/", "README.md"))
	waitFor(t, tt, "查找")
	tt.Advance(time.Second)
	tt.Key(ui.Cmd, ui.KeyF)
	tt.Type("旅行")
	tt.Advance(300 * time.Millisecond)
	save(t, tt, "markdown-find")
	if tt.HasText("无匹配项") || !a.pv.finding.Peek() || a.query != "" {
		t.Fatal("find leaked to search")
	}
	tt.Key(0, ui.KeyEscape)
	if a.pv == nil || a.pv.finding.Peek() {
		t.Error("Escape must close only find")
	}
}

func TestSettingsShortcutRecorder(t *testing.T) {
	a, tt, _ := signedIn(t)
	tt.Resize(1180, 1500) // Keep the recorder visible with Linux font metrics.
	tt.Key(ui.Cmd, ui.KeyComma)
	waitFor(t, tt, "打开设置")
	tt.Advance(time.Second)
	if err := tt.Click("打开设置快捷键"); err != nil {
		t.Fatal(err)
	}
	tt.Key(ui.Cmd, ui.KeyF)
	if a.settings.SettingsKey != nil {
		t.Fatal("search shortcut stolen")
	}
	tt.Key(ui.Cmd|ui.Shift, ui.KeyK)
	tt.Advance(time.Second)
	if a.settings.keys().Settings.Key != ui.KeyK {
		t.Fatalf("binding: %+v", a.settings.keys())
	}
	a.router.Push("/files")
	tt.Advance(time.Second)
	tt.Key(ui.Cmd, ui.KeyComma)
	if a.router.Path() != "/files" {
		t.Error("old binding remained active")
	}
	tt.Key(ui.Cmd|ui.Shift, ui.KeyK)
	if a.router.Path() != "/settings" {
		t.Error("new binding inactive")
	}
}

func TestRefreshButtonRecoversAfterFailure(t *testing.T) {
	a, tt, _ := signedIn(t)
	tt.Advance(time.Second)
	save(t, tt, "list")
	l := a.listings["/"]
	r, ok := tt.Find("刷新")
	if !ok {
		t.Fatal("missing refresh")
	}
	// Hold a request open across clicks, then simulate its error callback.
	l.loading = true
	a.refresh()
	tt.Advance(time.Second)
	reads := l.loads
	tt.ClickAt(r.Center())
	tt.ClickAt(r.Center())
	if l.loads != reads {
		t.Fatal("duplicate refresh")
	}
	l.loading, l.err = false, "网络错误"
	a.refresh()
	tt.Advance(time.Second)
	if err := tt.Click("刷新"); err != nil {
		t.Fatal(err)
	}
	waitUntil(t, tt, "retry", func() bool { return l.loads == reads+1 && !l.loading && l.err == "" })
}
