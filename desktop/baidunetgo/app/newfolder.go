package app

import (
	"context"
	"math"
	"path"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
)

// The maker is the row that ends a folder's files, or its last tile in
// the grid, where what the folder holds is made: a folder, or files
// uploaded, picked or dragged onto the window, which light it up while
// they are over it. It takes the place of a button for each in the title
// bar.
//
// A new folder is named where folders are, at the top: the rows make room
// for it, and it comes from the maker's button into the gap (landing.go).
// Once made, it goes from there to its place among the folders.

// makerID keys the maker's tile among the grid's, and draftID the folder
// being named among the files, whose ids are above them, uploads'
// negative ones included.
const (
	makerID int64 = math.MinInt64
	draftID int64 = math.MinInt64 + 1
)

// creating is a folder being named: Enter makes it, Escape, or moving the
// focus away with its name untouched, gives up. It stays, waiting, until
// the folder shows in the listing, which then chooses it.
type creating struct {
	dir   string
	first string // the name it was given
	draft string
	fresh bool // not shown yet: the input takes the focus when it shows
	held  bool // the input has had the focus
	busy  bool // the netdisk making it
	made  string
	loads int // the listing's loads when it was made
}

// newFolder starts naming a new folder in l, at its top, coming from a
// box in the window.
func (a *App) newFolder(l *listing, from ui.Rect) {
	if m := a.creating; m != nil && m.busy {
		return
	}
	a.renaming, a.slow = nil, slowClick{}
	name := unusedName(l, "新建文件夹")
	a.creating = &creating{dir: l.dir, first: name, draft: name, fresh: true}
	a.fly(l.dir, draftKey(l.dir), baidu.File{Name: name, IsDir: true}, from)
	l.sel.Clear()
	l.selected = -1
	l.scroll.ScrollTo(0, 0)
	l.grid.scroll.ScrollTo(0, 0)
	a.refresh()
}

// unusedName is name, or name numbered as freeName does when l already
// has an item of that name.
func unusedName(l *listing, name string) string {
	taken := map[string]bool{}
	for _, f := range l.files {
		if f.FsID != draftID {
			taken[strings.ToLower(f.Name)] = true
		}
	}
	if !taken[strings.ToLower(name)] {
		return name
	}
	return freeName(name, taken)
}

// creatingIn returns the folder being named in l, if any.
func (a *App) creatingIn(l *listing) *creating {
	if m := a.creating; m != nil && m.dir == l.dir {
		return m
	}
	return nil
}

// placeDraft puts the folder being named at the top of l's files, and
// takes it out once it is made or given up.
func (a *App) placeDraft(l *listing) {
	m := a.creatingIn(l)
	if m == nil && !l.dirty && (len(l.files) == 0 || l.files[0].FsID != draftID) {
		return
	}
	if m != nil && !l.dirty && len(l.files) > 0 && l.files[0].FsID == draftID && l.files[0].Name == m.first {
		return
	}
	if i := l.index(draftID); i >= 0 {
		l.files = append(l.files[:i:i], l.files[i+1:]...)
		l.dirty = true
	}
	if m == nil || !l.loaded {
		return
	}
	l.dirty = true
	draft := baidu.File{FsID: draftID, IsDir: true, Name: m.first, Path: path.Join(l.dir, m.first)}
	l.files = append([]baidu.File{draft}, l.files...)
}

// settleMaker ends naming a folder once the listing read after making it
// has come in, choosing the folder, which goes from the top to its place.
func (a *App) settleMaker(l *listing) {
	m := a.creatingIn(l)
	if m == nil || m.made == "" || l.loads <= m.loads {
		return
	}
	a.creating = nil
	i := l.indexNamed(m.made)
	if i < 0 {
		return
	}
	a.fly(l.dir, l.files[i].Path, l.files[i], l.draftAt)
	l.landing = l.files[i].Path
}

// chooseLanded chooses the folder made once its card has landed: the list
// paints a row chosen itself, under the row hidden while the card flies.
func (a *App) chooseLanded(l *listing, now time.Time) {
	if l.landing == "" {
		return
	}
	if fl := a.flights[l.landing]; fl != nil && fl.progress(now) < 1 {
		return
	}
	i := l.indexKey(l.landing)
	l.landing = ""
	if i < 0 {
		return
	}
	l.sel.Clear()
	l.sel.Add(l.files[i].FsID)
	l.selected = i
	l.lead.Set(l.files[i].FsID)
	l.refocus = true
	if a.gridView {
		l.grid.pivot = i
	}
}

// makeFolder makes the folder named, unless its name is empty, which
// gives up, or one the netdisk would refuse, which a toast says and,
// after Enter, leaves it to be named again.
func (a *App) makeFolder(l *listing, enter bool) {
	m := a.creating
	name := strings.TrimSpace(m.draft)
	why := ""
	switch {
	case name == "":
		a.creating = nil
		return
	case strings.ContainsAny(name, badNameChars):
		why = `名称不能包含 / \ : * ? " < > |`
	case l.indexNamed(name) >= 0 && l.files[l.indexNamed(name)].FsID != draftID:
		why = "这里已有名为「" + name + "」的项目"
	}
	s := a.sess
	if why != "" || s == nil {
		if why != "" {
			a.toast(why, "error")
		}
		if !enter || s == nil {
			a.creating = nil
		}
		return
	}
	m.busy = true
	dir := l.dir
	go func() {
		err := s.client.Mkdir(context.Background(), path.Join(dir, name))
		a.update(func() {
			if a.creating != m {
				return
			}
			if err != nil {
				a.toast("无法新建「"+name+"」："+err.Error(), "error")
				m.busy, m.held, m.fresh = false, false, true
				return
			}
			m.made, m.loads = name, l.loads
			a.reload(dir)
		})
	}()
}

// makerField is the input naming a new folder, where its name shows.
func (a *App) makerField(t *ui.Theme, l *listing, center bool) {
	m := a.creating
	in, value := nameInput(t, m.draft, "新文件夹的名称", center)
	in.OnChange(func() { m.draft = value.Peek() })
	in.OnSubmit(func() {
		if a.creating == m && !m.busy {
			m.draft = value.Peek()
			l.draftAt = in.Bounds()
			a.makeFolder(l, true)
			a.refresh()
		}
	})
	in.OnShortcut(0, ui.KeyEscape, func() {
		if a.creating == m && !m.busy {
			a.creating = nil
			l.refocus = true
			a.refresh()
		}
	})
	in.OnFocus(func(on bool) {
		if on || a.creating != m || m.busy {
			return
		}
		m.draft = value.Peek()
		l.draftAt = in.Bounds()
		if strings.TrimSpace(m.draft) == m.first {
			a.creating = nil
		} else {
			a.makeFolder(l, false)
		}
		a.refresh()
	})
	in.Disabled(func() bool { a.revision.Get(); return m.busy })
	in.Focus()
	in.SetTextSelection(0, utf8.RuneCountInString(m.draft))
}

// makerButton is one of the maker's actions: its icon white on an accent
// disc, its label in the accent, as Reminders' new item.
func makerButton(t *ui.Theme, ic, label string) ui.Element {
	b := ui.ButtonBase().Label(label).Style(style.Height(28), style.Padding(0, 8, 0, 8), style.Gap(8), style.Align(style.Center), style.Radius(7), style.TextColor(t.Accent), style.FontWeight(500))
	b.Style(style.Hover(style.Background(t.Accent.Alpha(0.1))), ui.Animate(&ui.Transition{Colors: true, Animation: motionHover}))
	b.Children(func() {
		ui.Box().Style(style.Width(18), style.Height(18), style.Radius(9), style.Align(style.Center), style.Justify(style.Center), style.Background(t.Accent), style.TextColor(t.AccentText)).Children(func() {
			ui.Icon(icon(ic)).Style(style.FontSize(12))
		})
		ui.Text(label).Style(style.SingleLine(true))
	})
	return b
}

// newFolderButton is the maker's button making a folder, the folder being
// named coming from it.
func (a *App) newFolderButton(t *ui.Theme, l *listing) ui.Element {
	b := makerButton(t, "plus", "新建文件夹")
	b.OnClick(func() {
		a.newFolder(l, b.Bounds())
	})
	return b
}

// makerRow is the maker as the row ending the list, or the empty
// folder's.
func (a *App) makerRow(t *ui.Theme, p *palette, l *listing, center bool) ui.Element {
	row := ui.Row().Key("maker").Style(style.Height(rowHeight+4), style.Padding(0, 2, 0, 2), style.Gap(4), style.Align(style.Center), style.Radius(8))
	if center {
		row.Style(style.Justify(style.Center))
	}
	ui.Effect(func() { row.Size().Get(); l.makerAt = row.Bounds() })
	row.Style(style.Background(func() style.Color {
		if l.target.Get() == l.dir {
			return t.Accent.Alpha(0.12)
		}
		return style.Transparent
	}))
	row.Children(func() {
		a.newFolderButton(t, l)
		up := makerButton(t, "upload", "上传文件")
		up.OnClick(func() {
			a.pickUpload(l.dir, up.Bounds())
		})
	})
	return row
}

// makerTile is the maker as the grid's last tile.
func (a *App) makerTile(t *ui.Theme, p *palette, l *listing, e ui.Element) {
	e.Style(style.Padding(10), style.Gap(8), style.Align(style.Center), style.Radius(t.Radius)).Label("新建")
	ui.Effect(func() { e.Size().Get(); l.makerAt = e.Bounds() })
	e.Style(style.Background(func() style.Color {
		if l.target.Get() == l.dir {
			return t.Accent.Alpha(0.12)
		}
		return style.Transparent
	}))
	e.Children(func() {
		box := ui.Box().Style(style.Width(124), style.Height(112), style.Radius(12), style.Align(style.Center), style.Justify(style.Center), style.Background(p.Group))
		box.Children(func() {
			ic := "plus"
			ui.Box().Style(style.Width(44), style.Height(44), style.Radius(22), style.Align(style.Center), style.Justify(style.Center), style.Background(t.Accent), style.TextColor(t.AccentText)).Children(func() {
				ui.Icon(icon(ic)).Style(style.FontSize(22))
			})
		})
		ui.Column().Style(style.Gap(0), style.Align(style.Center)).Children(func() {
			a.newFolderButton(t, l)
			up := makerButton(t, "upload", "上传文件")
			up.OnClick(func() {
				a.pickUpload(l.dir, up.Bounds())
			})
		})
	})
}

// emptyFolder is a folder with nothing in it, the maker under the words.
func (a *App) emptyFolder(t *ui.Theme, p *palette, l *listing) {
	ui.Column().Style(style.Grow(1), style.Align(style.Center), style.Justify(style.Center), style.Gap(6), style.Padding(40)).Style(popIn).Children(func() {
		ui.Box().Style(style.Width(52), style.Height(52), style.Radius(14), style.Align(style.Center), style.Justify(style.Center), style.Background(p.Group)).Style(style.MarginBottom(8)).Children(func() {
			ui.Icon(icon("folder-open")).Style(style.FontSize(24), style.TextColor(p.Faint))
		})
		ui.Text("这里还空着").Style(style.FontSize(15), style.FontWeight(600))
		ui.Text("新建一个文件夹，或把文件拖进窗口上传").Style(style.TextColor(t.TextMuted), style.TextAlign(style.Center), style.MaxWidth(360))
		a.makerRow(t, p, l, true).Style(style.Width(320)).Style(style.MarginTop(14))
	})
}
