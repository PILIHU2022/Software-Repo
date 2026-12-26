package app

import (
	"path"
	"slices"
	"strings"
	"time"

	"github.com/egoist/mygo/plugins/loading"
	"github.com/egoist/mygo/style"
	"github.com/egoist/mygo/transfer"
	"github.com/egoist/mygo/ui"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
)

const rowHeight = 28

// A folder's files come in one after another from the top as it first
// shows, each popping up from a little below and a little smaller: the
// rows rowStagger apart, the tiles tileStagger, over entranceFor each,
// the first entranceMax staggered and the rest with the last of them.
const (
	rowStagger  = 28 * time.Millisecond
	tileStagger = 45 * time.Millisecond
	entranceFor = 340 * time.Millisecond
	entranceMax = 24
)

// filesPage is the browser showing one directory.
func (a *App) filesPage(t *ui.Theme, p *palette, dir string) {
	c := ui.Current()
	l := a.listingFor(dir)
	a.fileActions(l)
	var check func()
	var cancel func()
	check = func() {
		if a.currentDir() == dir && l.loaded && !l.loading && time.Since(l.read) >= staleAfter {
			a.load(l)
		}
		cancel = c.After(5*time.Second, check)
	}
	cancel = c.After(5*time.Second, check)
	ui.OnCleanup(func() { cancel() })
	loop := ui.OnFrame(func(f ui.Frame) bool {
		if a.currentDir() != dir {
			return false
		}
		a.passTime(f.Now)
		a.refresh()
		return a.moving() || a.flying(l)
	})

	page := ui.Column().Key("files:" + dir).Style(style.Grow(1))
	a.dropTarget(page, l, dir)
	ui.Watch(a.revision.Get, func(_, _ uint64) {
		now := c.Now()
		a.arrivals(l, now)
		if l.loaded && l.sorted != a.order {
			l.dirty = true
			sortFiles(l.files, a.order)
			l.sorted = a.order
		}
		a.settleMaker(l)
		a.placeDraft(l)
		a.followFlights(l, now)
		a.chooseLanded(l, now)
		if a.currentDir() == dir && (a.moving() || a.flying(l)) {
			loop.Start()
		}
		// The list owns immutable snapshots. Keep rows by FsID across reorders.
		if l.dirty || len(l.items.Peek()) != len(l.files)+1 {
			l.dirty = false
			items := make([]baidu.File, len(l.files)+1)
			copy(items, l.files)
			items[len(l.files)].FsID = makerID
			l.items.Set(items)
		}
		if l.refocus {
			l.refocus = false
			if a.gridView {
				l.grid.el.Focus()
			} else if l.list != nil {
				l.list.Focus()
			}
		}
	})
	ui.WatchFunc(func() []int64 { a.revision.Get(); return l.sel.Keys() }, func(keys, _ []int64) {
		l.sole = 0
		for _, id := range keys {
			if id < 0 || a.dying[id] != nil {
				l.sel.Delete(id)
			} else if len(keys) == 1 {
				l.sole = id
			}
		}
	}, slices.Equal[[]int64])
	page.Children(func() {
		type mode struct {
			loaded, empty, grid bool
			err                 string
		}
		ui.DynamicOn(func() mode {
			a.revision.Get()
			items := l.items.Get()
			return mode{l.loaded, len(items) <= 1, a.gridView, l.err}
		}, func(m mode) {
			switch {
			case !m.loaded && m.err != "":
				emptyState(t, p, "triangle-alert", "无法读取这个文件夹", m.err, func() { a.load(l); a.refresh() })
			case !m.loaded:
				loadingHint(t)
			case m.empty:
				a.emptyFolder(t, p, l)
			case m.grid:
				a.fileGrid(t, p, l)
			default:
				a.fileList(t, p, l)
			}
		})
		ui.Dynamic(func() {
			a.revision.Get()
			l.sel.Len()
			if l.loaded {
				a.statusBar(t, p, l)
			}
		})
		a.selectionBar(t, p, l, page)
		ui.Dynamic(func() { a.revision.Get(); a.flightCards(t, p, l, page.Bounds()) })
		ui.Show(func() bool { return l.target.Get() != "" }, func() {
			ui.Row().PassThrough(true).Style(style.Position(style.Absolute), style.Bottom(42), style.Attach(style.AnchorBottom, style.AnchorBottom), style.Background(t.Accent), style.TextColor(t.AccentText), style.Padding(8, 14), style.Radius(14), style.Gap(6), style.Align(style.Center)).Children(func() {
				ui.Icon(icon("upload"))
				ui.Text(func() string {
					n := ""
					if l.count.Get() > 0 {
						n = itoa(l.count.Get()) + " 项"
					}
					return "松开以上传" + n + "到「" + dirLabel(l.target.Get()) + "」"
				})
			})
		})
	})
}

// The innermost drop target wins. Keep the target in place while dragging
// so the folder under the pointer never scrolls away unexpectedly.
func (a *App) dropTarget(e ui.Element, l *listing, dir string) {
	c := ui.Current()
	var at ui.Point
	var stop func()
	leave := func() {
		if stop != nil {
			stop()
			stop = nil
		}
		if l.target.Peek() == dir {
			l.target.Set("")
			l.count.Set(0)

		}
	}
	ui.OnCleanup(leave)
	over := func(on bool) {
		if !on {
			leave()
			return
		}
		if l.target.Peek() == dir {
			return
		}
		l.target.Set(dir)

		if dir != l.dir {
			stop = c.After(850*time.Millisecond, func() {
				if e.Valid() && l.target.Peek() == dir && a.currentDir() == l.dir {
					leave()
					a.router.Push(filesRoute(dir))
				}
			})
		}
	}
	drop := func(files []string) {
		leave()
		if len(files) == 0 || a.currentDir() != l.dir {
			return
		}
		a.upload(files, dir)
		if dir == l.dir {
			b := e.Bounds()
			if at == (ui.Point{}) {
				at = ui.Point{X: b.X + b.W/2, Y: b.Y + b.H/2}
			}
			a.land(dir, files, ui.Rect{X: at.X, Y: at.Y, W: 2, H: 2})
		}
		a.refresh()
	}
	e.OnFileDragOver(over).OnFileDragMove(func(p ui.Point) { at = p }).OnFileDrop(drop)
	e.OnDataDragOver(func(offer transfer.Offer, on bool) {
		over(on)
		if on {
			l.count.Set(len(offer.Files))
		}
	}).OnDataDrop(transfer.DropOptions{Formats: []transfer.Format{transfer.FileList}}, func(d transfer.Drop) { files, _ := d.Data.Files(); drop(files) })
}

// entering plays only when a file first appears, never on selection or scroll.
func entering(e ui.Element, l *listing, i int, now time.Time, stagger time.Duration) {
	if now.Sub(l.shown) > entranceMax*stagger+entranceFor {
		return
	}
	in := ui.Keyframes([]ui.Keyframe{{At: 0, Value: 0}, {At: entranceFor, Value: 1, Ease: easeStandard}}, ui.KeyframeOptions{Delay: time.Duration(min(i, entranceMax)) * stagger})
	e.Style(ui.LiveOpacity(in), ui.LivePose(func() style.Transform { return style.Transform{Y: 10 * (1 - in.Get()), Scale: 0.97 + 0.03*in.Get()} }))
}

// loadingHint shows a folder loading: nothing at first, as most load at
// once, then a spinner fading in.
func loadingHint(t *ui.Theme) {
	ui.Column().Style(style.Grow(1), style.Align(style.Center), style.Justify(style.Center)).Children(func() {
		s := loading.Ring(loading.Options{Size: 20, Color: t.TextMuted, Easing: loading.EaseInOut}).Label("加载中")
		s.Style(ui.LiveOpacity(ui.Keyframes([]ui.Keyframe{{At: 0, Value: 0}, {At: 400 * time.Millisecond, Value: 0}, {At: 600 * time.Millisecond, Value: 1}})))
	})
}

func (a *App) fileList(t *ui.Theme, p *palette, l *listing) {
	ui.DynamicOn(func() baidu.Order { a.revision.Get(); return a.order }, func(baidu.Order) { a.listHeader(t, p) })
	list := ui.List(l.items, func(f baidu.File) int64 { return f.FsID }, func(file baidu.File, row ui.ListRow) {
		now := ui.Current().Now()
		if file.FsID == makerID {
			ui.Column().Style(style.Padding(6, 0, 0, 0)).Children(func() { a.makerRow(t, p, l, false) })
			return
		}
		f := &file
		r := ui.Row().Style(style.Height(rowHeight), style.Padding(0, 10), style.Gap(8), style.Align(style.Center), style.Radius(6), style.TextColor(t.Text))
		draft := f.FsID == draftID
		entering(r, l, ui.Untrack(row.Index), now, rowStagger)
		a.bindFileMotion(r, l, f, t, false)
		if f.IsDir && !draft && f.FsID > 0 {
			a.dropTarget(r, l, f.Path)
		}
		emphasized := func() bool { return row.Selected() && l.list != nil && l.list.Focused() }
		r.Style(style.Dynamic(func() style.Attr {
			switch {
			case draft:
				return style.Background(t.Background.Mix(t.Accent, 0.08))
			case l.target.Get() == f.Path || emphasized():
				return style.Of(style.Background(t.Accent), style.TextColor(t.AccentText))
			case row.Selected():
				return style.Background(t.Background.Mix(t.Text, 0.09))
			}
			bg := t.Background
			if row.Index()%2 == 1 {
				bg = bg.Mix(t.Text, 0.028)
			}
			return style.Of(style.Background(bg), style.Hover(style.Background(t.Background.Mix(t.Text, 0.05))))
		}))
		muted := func() style.Color {
			if emphasized() || l.target.Get() == f.Path {
				return t.AccentText.Alpha(0.8)
			}
			return t.TextMuted
		}
		r.Children(func() {
			a.fileIcon(t, p, f, 18)
			a.fileName(t, l, f, false)
			size := "—"
			if !f.IsDir {
				size = humanSize(f.Size)
			}
			ui.Text(kindLabel(f)).Style(style.Width(colType), style.TextColor(muted), style.SingleLine(true))
			figure(size).Style(style.Width(colSize), style.TextAlign(style.End), style.TextColor(muted))
			when := stampTime(f.Mtime, now)
			if draft {
				when = ""
			}
			ui.Text(func() string {
				if f.FsID < 0 {
					a.revision.Get()
					if g := a.gathers[f.Path]; g != nil {
						return uploadLabel(g)
					}
				}
				return when
			}).Style(style.Width(colTime), style.TextAlign(style.End), style.TextColor(muted))
		})
		if f.FsID >= 0 {
			a.fileMenu(row.Element(), l, file)
		}
	}).Select(l.lead).SelectMany(l.sel).DragSelect().MoveAnimation(motionPanel).Header(func(f baidu.File) bool { return f.FsID == makerID }).RowLabel(func(f baidu.File) string { return f.Name }).OnActivate(a.open)
	l.list = list
	list.TrackScroll(l.scroll).Style(style.Grow(1), style.Padding(0, 10, 16, 10))
	ui.Effect(func() {
		id := l.lead.Get()
		l.items.Get()
		if id != 0 {
			l.selected = l.index(id)
		}
	})
	if enterRenames {
		list.OnShortcut(0, ui.KeyEnter, func() {
			if files := l.chosen(); len(files) == 1 {
				a.rename(l, files[0])
			}
		})
	}
}

func (a *App) fileName(t *ui.Theme, l *listing, f *baidu.File, grid bool) {
	ui.DynamicOn(func() bool { a.revision.Get(); return a.renamingIn(l, f) }, func(editing bool) {
		if editing || f.FsID == draftID {
			field := func() {
				if editing {
					a.nameField(t, l, f, grid)
				} else if a.creatingIn(l) != nil {
					a.makerField(t, l, grid)
				}
			}
			if grid {
				ui.Row().Style(style.Width(tileNameWidth)).Children(field)
			} else {
				field()
			}
			return
		}
		card := f.FsID > 0 && (kindOf(f) == kindVideo || kindOf(f).hasThumb() && f.Thumb != "")
		var name ui.Element
		if grid {
			shown := a.tileName(f.Name)
			name = ui.Text(shown).Style(style.NoWrap(true), style.TextAlign(style.Center), style.LineHeight(1.25))
			if strings.Count(shown, "…") > strings.Count(f.Name, "…") && !card {
				name.Tooltip(f.Name)
			}
		} else {
			name = ui.Text(f.Name).Style(style.Grow(1), style.Shrink(1), style.SingleLine(true))
			if !card {
				wholeOnHover(name, f.Name)
			}
		}
		a.clickName(l, f, name)
		if card {
			a.fileCard(name, t, f)
		}
	})
}

// List columns, in the header and the rows.
const (
	colType = 84
	colSize = 76
	colTime = 128
)

// listHeader names the columns, sorting by the one clicked: the column
// sorted by in the text color, with a chevron of its direction.
func (a *App) listHeader(t *ui.Theme, p *palette) {
	ui.Row().Style(style.Height(28), style.NoShrink(true), style.Padding(0, 20, 0, 20), style.Gap(8), style.Align(style.Center), style.BorderColor(p.Hairline), style.FontSize(12), style.BorderWidth(0, 0, 1, 0)).Children(func() {
		col := func(label, by string, width float32) {
			h := ui.ButtonBase().Label("按"+label+"排序").Style(style.Gap(3), style.Align(style.Center), style.TextColor(t.TextMuted))
			if width > 0 {
				h.Style(style.Width(width), style.Justify(style.End))
			} else {
				h.Style(style.Grow(1), style.Justify(style.Start), style.Margin(0, 0, 0, 26))
			}
			if a.order.By == by {
				h.Style(style.TextColor(t.Text), style.FontWeight(600))
			} else {
				h.Style(style.Hover(style.TextColor(t.Text)))
			}
			h.Children(func() {
				ui.Text(label)
				if a.order.By == by {
					ui.Icon(icon(map[bool]string{true: "chevron-down", false: "chevron-up"}[a.order.Desc])).Style(style.FontSize(11))
				}
			})
			h.OnClick(func() {
				defer a.refresh()
				if a.order.By == by {
					a.order.Desc = !a.order.Desc
				} else {
					a.order = baidu.Order{By: by, Desc: by != "name"}
				}
			})
		}
		col("名称", "name", 0)
		ui.Text("种类").Style(style.Width(colType), style.TextColor(t.TextMuted))
		col("大小", "size", colSize)
		col("修改日期", "time", colTime)
	})
}

// statusBar is the line under the browser: how many items, and what the
// transfers are doing.
func (a *App) statusBar(t *ui.Theme, p *palette, l *listing) {
	ui.Row().Style(style.Height(28), style.NoShrink(true), style.Padding(0, 20, 0, 20), style.Gap(14), style.Align(style.Center), style.BorderColor(p.Hairline), style.FontSize(11), style.TextColor(t.TextMuted), style.BorderWidth(1, 0, 0, 0)).Children(func() {
		n := len(l.files)
		if l.index(draftID) >= 0 {
			n--
		}
		label := itoa(n) + " 项"
		if n := ui.Untrack(l.sel.Len); n > 1 {
			label = "已选 " + itoa(n) + " 项，共 " + label
		}
		figure(label)
		ui.Spacer()
		if n, speed := a.transferPulse(); n > 0 {
			statusDot(t.Accent, itoa(n)+" 个传输")
			statusDot(t.Success, humanSpeed(speed))
		}
	})
}

// statusDot is a reading of the status bar after a dot of its color.
func statusDot(color style.Color, label string) {
	ui.Row().Style(style.Gap(5), style.Align(style.Center)).Children(func() {
		ui.Box().Style(style.Width(6), style.Height(6), style.Radius(3), style.Background(color))
		figure(label)
	})
}

func (a *App) fileGrid(t *ui.Theme, p *palette, l *listing) {
	a.tileGrid(l, func(e ui.Element) { a.makerTile(t, p, l, e) }, func(file baidu.File, i int, tile ui.Element) {
		f := &file
		tile.Style(style.Padding(10), style.Gap(8), style.Align(style.Center), style.Radius(t.Radius), style.TextColor(t.Text))
		if f.IsDir && f.FsID > 0 {
			a.dropTarget(tile, l, f.Path)
		}
		tile.Style(style.Dynamic(func() style.Attr {
			if l.target.Get() == f.Path || l.sel.Has(f.FsID) {
				return style.Background(t.Background.Mix(t.Accent, 0.16))
			}
			return style.Hover(style.Background(t.Background.Mix(t.Text, 0.05)))
		}), ui.Animate(&ui.Transition{Colors: true, Animation: motionHover}))
		entering(tile, l, i, ui.Current().Now(), tileStagger)
		a.bindFileMotion(tile, l, f, t, true)
		tile.Children(func() {
			ui.Box().Style(style.Width(124), style.Height(112), style.Radius(8), style.Align(style.Center), style.Justify(style.Center), style.Overflow(style.Clip)).Children(func() {
				k := kindOf(f)
				ui.Dynamic(func() {
					if bmp := a.visibleThumb(f, 124); bmp != nil {
						a.thumbImage(f, bmp)
						if k == kindVideo {
							ui.Box().Style(style.Position(style.Absolute), style.Bottom(6), style.Right(6), style.Width(22), style.Height(22), style.Radius(11), style.Align(style.Center), style.Justify(style.Center), style.Background(style.RGBA(0, 0, 0, 0.55)), style.TextColor(style.Hex("#ffffff"))).Children(func() { ui.Icon(icon("play")).Style(style.FontSize(11)) })
						}
					} else if k == kindFolder {
						folderGlyph(p, 72)
					} else {
						ui.Column().Style(style.Gap(6), style.Align(style.Center)).Children(func() {
							ui.Icon(icon(k.look(p).icon)).Style(style.FontSize(44), style.TextColor(p.Faint))
							ui.Text(typeLabel(f)).Style(style.FontSize(10), style.FontWeight(600), style.TextColor(t.TextMuted))
						})
					}
				})
			})
			a.fileName(t, l, f, true)
		})
		if f.FsID >= 0 {
			a.fileMenu(tile, l, file)
		}
	})
}

// tileNameWidth is how wide a grid tile's name may be: the narrowest
// tile's width inside its padding.
const tileNameWidth = 132

// tileName lays a name out for a grid tile on at most two lines, as
// Finder does: the first breaks where the name stops fitting, after a
// separator when one is near the end, and the second keeps the end of the
// name, extension and all, cutting from its middle what does not fit.
// Release names have no spaces, so wrapping alone runs them over the
// tiles beside them or ends them before the episode and extension.
func (a *App) tileName(name string) string {
	if s, ok := a.tileNames[name]; ok {
		return s
	}
	fits := func(r []rune) bool {
		w := ui.ShapeText(string(r), style.Attr{}, 0).Width
		return w <= tileNameWidth
	}
	// longest is the most runes, at least one, that fit of those f takes.
	longest := func(n int, f func(int) []rune) int {
		lo, hi := 1, n
		for lo < hi {
			m := (lo + hi + 1) / 2
			if fits(f(m)) {
				lo = m
			} else {
				hi = m - 1
			}
		}
		return lo
	}
	r := []rune(name)
	out := name
	if !fits(r) {
		cut := longest(len(r), func(n int) []rune { return r[:n] })
		for i := cut - 1; i >= cut*2/3; i-- {
			if strings.ContainsRune(" ._-()[]【】", r[i]) {
				cut = i + 1
				break
			}
		}
		first, rest := r[:cut], []rune(strings.TrimLeft(string(r[cut:]), " "))
		if !fits(rest) {
			middle := func(n int) []rune {
				head, tail := rest[:n-n/2], rest[len(rest)-n/2:]
				return append(append(append([]rune{}, head...), '…'), tail...)
			}
			rest = middle(longest(len(rest), middle))
		}
		out = strings.TrimRight(string(first), " ") + "\n" + string(rest)
	}
	if a.tileNames == nil {
		a.tileNames = map[string]string{}
	}
	a.tileNames[name] = out
	return out
}

// fileIcon shows a file's thumbnail, else a solid folder, else its kind's
// icon in a single quiet color.
func (a *App) fileIcon(t *ui.Theme, p *palette, f *baidu.File, size float32) {
	k := kindOf(f)
	if k == kindFolder {
		folderGlyph(p, size)
		return
	}
	ui.Box().Style(style.Width(size), style.Height(size), style.Radius(3), style.Overflow(style.Clip), style.Align(style.Center), style.Justify(style.Center)).Children(func() {
		ui.Dynamic(func() {
			if k.hasThumb() {
				if bmp := a.visibleThumb(f, size); bmp != nil {
					a.thumbImage(f, bmp)
					return
				}
			}
			ui.Icon(icon(k.look(p).icon)).Style(style.FontSize(size*0.92), style.TextColor(t.TextMuted))
		})
	})
}

func (a *App) thumbImage(f *baidu.File, bmp *ui.Bitmap) {
	ui.Show(func() bool { a.revision.Get(); return !a.previewing(f) }, func() {
		ui.Image(bmp).Fit(ui.Cover).Style(style.Width(style.Fill), style.Height(style.Fill), style.Enter(style.Opacity(0)), ui.Animate(&ui.Transition{Animation: motionPanel, Opacity: true, Match: thumbMatch{f.FsID}}))
	})
}

// The netdisk's poster is cheap. Start a muted scrub preview only after
// the user asks for one, and close the decoder when the card disappears.
func (a *App) fileCard(name ui.Element, t *ui.Theme, f *baidu.File) {
	ui.PreviewCard(name, func(panel ui.Element) {
		panel.Style(style.Width(264))
		isVideo := kindOf(f) == kindVideo
		var controls func()
		poster := func() {
			if bmp := a.visibleThumb(f, 240); bmp != nil {
				ui.Image(bmp).Fit(ui.Contain).Style(style.Width(240), style.Height(150))
			}
		}
		if isVideo {
			controls = a.videoCard(*f, poster)
		} else {
			ui.Dynamic(poster)
		}
		if a.gridView || ui.ShapeText(f.Name, style.FontSize(t.FontSize), 0).Width > name.Bounds().W {
			ui.Text(f.Name).Style(style.FontWeight(600))
		}
		ui.Text(kindLabel(f) + " · " + humanSize(f.Size)).Style(style.TextColor(t.TextMuted))
		if controls != nil {
			controls()
		}
	}, ui.PreviewCardOptions{Delay: 850 * time.Millisecond})
}

// folderGlyph is a folder, solid in the folder color: the one color a
// file list shows, as it is what tells folders apart.
func folderGlyph(p *palette, size float32) ui.Element {
	color := p.Folder
	return ui.Box().Style(style.Width(size), style.Height(size)).Draw(func(pt *ui.Painter, r ui.Rect) {
		s := r.W / 24
		at := func(x, y float32) (float32, float32) { return r.X + x*s, r.Y + y*s }
		var path ui.Path
		path.MoveTo(at(2.5, 6.5))
		qx, qy := at(2.5, 5)
		ex, ey := at(4, 5)
		path.QuadTo(qx, qy, ex, ey)
		path.LineTo(at(9.2, 5))
		path.LineTo(at(11.2, 7.2))
		path.LineTo(at(20, 7.2))
		qx, qy = at(21.5, 7.2)
		ex, ey = at(21.5, 8.7)
		path.QuadTo(qx, qy, ex, ey)
		path.LineTo(at(21.5, 18))
		qx, qy = at(21.5, 19.5)
		ex, ey = at(20, 19.5)
		path.QuadTo(qx, qy, ex, ey)
		path.LineTo(at(4, 19.5))
		qx, qy = at(2.5, 19.5)
		ex, ey = at(2.5, 18)
		path.QuadTo(qx, qy, ex, ey)
		path.Close()
		pt.FillPath(&path, color)
	})
}

// typeLabel is a file's type in a few capitals: its extension, else its
// kind.
func typeLabel(f *baidu.File) string {
	ext := strings.ToUpper(strings.TrimPrefix(path.Ext(f.Name), "."))
	if ext != "" && len(ext) <= 5 {
		return ext
	}
	return kindOf(f).look(nil).label
}

// kindLabel is what a file is, in words, as Finder's Kind column.
func kindLabel(f *baidu.File) string {
	k := kindOf(f)
	switch k {
	case kindFolder:
		return "文件夹"
	case kindOther:
		if ext := strings.ToUpper(strings.TrimPrefix(path.Ext(f.Name), ".")); ext != "" && len(ext) <= 5 {
			return ext + " 文件"
		}
	}
	return k.look(nil).label
}

// fileMenu gives a file's row its context menu, acting on the files
// chosen when the row is one of them, else on the row's.
func (a *App) fileMenu(e ui.Element, l *listing, f baidu.File) {
	contextMenu(e, func(m *ui.Menu) {
		files := []baidu.File{f}
		if l.sel.Has(f.FsID) {
			files = l.chosen()
		}
		one := len(files) == 1
		if one {
			m.Item("打开").OnClick(func() {
				a.open(f)
				a.refresh()
			})
		}
		if k := kindOf(&f); one && (k == kindVideo || k == kindAudio) {
			m.Item("用 " + string(a.settings.selectedPlayer()) + " 播放").OnClick(func() {
				a.playExternal(f)
			})
		}
		m.Separator()
		m.Item("下载").OnClick(func() {
			a.download(files)
		})
		m.Item("分享").OnClick(func() {
			a.share(files)
			a.refresh()
		})
		m.Separator()
		if one {
			m.Item("重命名").Shortcut(0, ui.KeyF2).OnClick(func() {
				a.rename(l, f)
				a.refresh()
			})
		}
		m.Item("移动到…").OnClick(func() {
			a.ask(dlgMove, l.dir, files)
			a.refresh()
		})
		m.Item("复制到…").OnClick(func() {
			a.ask(dlgCopy, l.dir, files)
			a.refresh()
		})
		if one {
			m.Item("复制路径").OnClick(func() {
				a.copy(f.Path, "已复制路径")
				a.refresh()
			})
		}
		if one && kindOf(&f) == kindImage {
			m.Item("复制图片").OnClick(func() {
				a.copyImage(f, nil)
				a.refresh()
			})
		}
		m.Item("显示详情").Shortcut(ui.Cmd, ui.KeyI).OnClick(func() {
			a.showInfo(l.dir, files)
			a.refresh()
		})
		m.Separator()
		m.Item("删除").Shortcut(0, ui.KeyDelete).OnClick(func() {
			a.remove(l.dir, files)
			a.refresh()
		})
	})
}

// breadcrumbs shows where the browser is: the folder as the title and the
// folders above it as links before it (what it holds is in the status
// bar). It comes before the tools: they fold to give it room before it
// folds itself (foldTools). When the path is still wider than the room it
// folds the folders above into "…" from the top down, as Finder's path
// bar does, so the folder's own name goes last: "…" opens a menu of those
// it folded, and only a name too long for the room alone shortens.
func (a *App) breadcrumbs(t *ui.Theme, p *palette, dir string) {
	parts := []string{"/"}
	if dir != "/" {
		parts = append(parts, strings.Split(strings.TrimPrefix(dir, "/"), "/")...)
	}
	labels := slices.Clone(parts)
	labels[0] = "我的文件"
	row := ui.Row().Style(style.Grow(1), style.Shrink(1), style.MinWidth(0), style.Gap(1), style.Align(style.Center), style.Overflow(style.ClipX))
	widths := crumbWidths(labels)
	target := func(i int) string { return "/" + path.Join(parts[1:i+1]...) }
	size := row.Size()
	ui.Watch(size.Get, func(v, _ ui.Size) {
		room := v.Width
		if room <= 0 && !a.compact && ui.Untrack(a.currentDir) == dir && a.toolsWidth[0] > 0 {
			a.folded.Set(true)
			return
		}
		if next := a.foldTools(crumbsWidth(widths), room); next != a.compact && ui.Untrack(a.currentDir) == dir {
			a.compact = next
			a.folded.Set(next)
		}
	})
	row.Children(func() {
		type fit struct {
			from int
			root bool
		}
		ui.DynamicOn(func() fit { from, root := fitCrumbs(widths, size.Get().Width); return fit{from, root} }, func(v fit) {
			from, root := v.from, v.root
			chevron := func() {
				ui.Icon(icon("chevron-right")).Style(style.FontSize(12), style.TextColor(p.Faint))
			}
			for i := range parts {
				if i < from && !(i == 0 && root) {
					continue
				}
				if i > 0 && (i != from || root) {
					chevron()
				}
				if i == from && from > 0 {
					a.foldedCrumbs(t, labels, from, root, target)
					chevron()
				}
				label := labels[i]
				last := i == len(parts)-1
				// The tip tells the whole path, as the name may be cut short.
				tip := strings.Join(labels[:i+1], " / ")
				crumb := ui.ButtonBase().Key(i).Label(label).Tooltip(tip).Style(style.Padding(0, 3, 0, 3), style.Radius(4), style.NoShrink(true), style.FontSize(14)).
					Style(rowEnter)
				if last {
					crumb.Style(style.FontWeight(700), style.Shrink(1), style.MinWidth(0))
				} else {
					crumb.Style(style.HitSlop(5, 3), style.FontWeight(500), style.TextColor(t.TextMuted), style.Hover(style.TextColor(t.Text)))
					crumb.OnClick(func() { a.router.Push(filesRoute(target(i))) })
				}
				crumb.Children(func() { ui.Text(label).Style(style.SingleLine(true)) })
			}
		})
	})
}

// foldTools tells whether the folder's tools fold, from last frame's room
// for the path and the path's whole width: whenever the path would not
// show whole beside them open, however wide the window, so that the path
// never folds while they could give it room. Folded, they open again only
// once the path, whole, would still fit beside them open.
func (a *App) foldTools(path, room float32) bool {
	if room <= 0 {
		return a.compact // nothing laid out yet
	}
	if !a.toolsFolded {
		return path > room
	}
	cost := a.toolsWidth[0] - a.toolsWidth[1]
	// On startup the first layout can fold before the open tools report
	// their width. Allow for the larger view switch and upload label until
	// both measurements are available.
	if a.toolsWidth[0] == 0 || a.toolsWidth[1] == 0 {
		cost = 72
	}
	if a.searchOpen {
		cost += searchOpenWidth - searchOpenFolded
	} else {
		cost += searchWidth - searchFolded
	}
	return path > room-cost
}

// foldedCrumbs is the "…" standing for the folders the path folded, those
// before from (but the top one when root keeps it out): a menu of them,
// the nearest first, as Finder lists a folder's parents.
func (a *App) foldedCrumbs(t *ui.Theme, labels []string, from int, root bool, target func(int) string) {
	first := 0
	if root {
		first = 1
	}
	b := ui.ButtonBase().Key("folded").Label("上层文件夹").Tooltip(strings.Join(labels[first:from], " / ")).
		Style(style.Padding(0, 4, 0, 4), style.Radius(4), style.NoShrink(true), style.FontSize(14), style.FontWeight(500), style.TextColor(t.TextMuted))
	b.Style(style.Hover(style.TextColor(t.Text)))
	b.Children(func() { ui.Text("…") })
	menuButton(b, func(m *ui.Menu) {
		for i := from - 1; i >= first; i-- {
			m.Item(labels[i]).OnClick(func() {
				a.router.Push(filesRoute(target(i)))
			})
		}
	})
}

// crumbChevron is the width of a chevron between crumbs and the gaps by it.
const crumbChevron = 13

// crumbWidths measures the crumbs of a path, each with its padding.
func crumbWidths(labels []string) []float32 {
	const pad = 6
	widths := make([]float32, len(labels))
	for i, l := range labels {
		weight := 500
		if i == len(labels)-1 {
			weight = 700
		}
		w := ui.ShapeText(l, style.Of(style.FontSize(14), style.FontWeight(style.Weight(weight))), 0).Width
		widths[i] = w + pad
	}
	return widths
}

// crumbsWidth is how wide crumbs of these widths are side by side, with
// the chevrons between them.
func crumbsWidth(widths []float32) float32 {
	var w float32
	for _, x := range widths {
		w += x + crumbChevron
	}
	return w - crumbChevron
}

// fitCrumbs chooses which crumbs of a path, of these widths, fit in room
// DIPs: those from from on, after a "…" for the rest when from > 0, and
// with root the top one kept before the "…". It folds from the top down,
// keeping the top while it can, and at worst shows "…" and the last, which
// then shortens. No room yet (the first frame) shows them all.
func fitCrumbs(widths []float32, room float32) (from int, root bool) {
	if room <= 0 {
		return 0, true
	}
	const chevron = crumbChevron
	ellipsis := ui.ShapeText("…", style.Of(style.FontSize(14), style.FontWeight(500)), 0).Width
	ellipsis += 8 + chevron
	tail := func(i int) float32 { return crumbsWidth(widths[i:]) }
	last := len(widths) - 1
	for from := 0; from <= last; from++ {
		w := tail(from)
		if from == 1 {
			continue // the top kept and nothing folded is from 0
		} else if from > 1 {
			w += widths[0] + chevron + ellipsis
		}
		if w <= room {
			return from, true
		}
	}
	if last == 0 {
		return 0, true
	}
	return last, false
}

// filesToolbar is the title bar's controls while browsing.
func (a *App) filesToolbar(t *ui.Theme, p *palette, dir string) {
	ui.Row().Style(style.Gap(0)).Children(func() {
		iconButton(t, p, "chevron-left", "后退").Disabled(func() bool { return !a.router.CanGoBack() }).OnClick(func() {
			a.router.Back()
		})
		iconButton(t, p, "chevron-right", "前进").Disabled(func() bool { return !a.router.CanGoForward() }).OnClick(func() {
			a.router.Forward()
		})
	})
	a.breadcrumbs(t, p, dir)
	a.searchField(t, p)
	ui.Show(func() bool { a.revision.Get(); return a.gridView }, func() { a.sortMenu(t, p) })
	// Those that fold, together so that their width, open and folded,
	// tells foldTools what opening them takes from the path.
	ui.DynamicOn(a.folded.Get, func(folded bool) {
		tools := ui.Row().Key("folding-tools").Style(style.Gap(8), style.Align(style.Center), style.NoShrink(true))
		a.compact = folded
		a.toolsFolded = folded
		ui.Effect(func() {
			if w := tools.Size().Get().Width; w > 0 {
				if folded {
					a.toolsWidth[1] = w
				} else {
					a.toolsWidth[0] = w
				}
			}
		})
		tools.Children(func() {
			ui.DynamicOn(func() bool { a.revision.Get(); return a.gridView }, func(bool) { a.viewSwitch(t, p) })
			a.refreshButton(t, p, func() bool { l := a.listings[dir]; return l != nil && l.loading }, func() { a.reload(dir) })
			up := pillOf(t, p, "upload", "上传", true, a.compact)
			up.OnClick(func() { a.pickUpload(dir, up.Bounds()) })
		})
	})
}

// sortOrders are what the browser sorts by, as the list's columns.
var sortOrders = []struct{ by, label string }{{"name", "名称"}, {"size", "大小"}, {"time", "修改日期"}}

// sortMenu is the grid's button choosing the order, which the list
// chooses by its columns: what to sort by, then which way.
func (a *App) sortMenu(t *ui.Theme, p *palette) {
	menuButton(toolButton(t, p, "arrow-down-wide-narrow", "排序方式"), func(m *ui.Menu) {
		for _, o := range sortOrders {
			m.Item(o.label).Radio(a.order.By == o.by).OnClick(func() {
				if a.order.By != o.by {
					a.order = baidu.Order{By: o.by, Desc: o.by != "name"}
					a.refresh()
				}
			})
		}
		m.Separator()
		m.Item("升序").Radio(!a.order.Desc).OnClick(func() {
			a.order.Desc = false
			a.refresh()
		})
		m.Item("降序").Radio(a.order.Desc).OnClick(func() {
			a.order.Desc = true
			a.refresh()
		})
	})
}

// viewSwitch toggles between the list and the grid.
func (a *App) viewSwitch(t *ui.Theme, p *palette) {
	chosen := 0
	if a.gridView {
		chosen = 1
	}
	labels, icons := []string{"列表", "网格"}, []string{"list", "layout-grid"}
	change := func() { a.gridView = chosen == 1; a.refresh() }
	if a.compact {
		popUp(t, p, &chosen, labels, icons, change).Label("视图")
	} else {
		segmentedOf(t, p, &chosen, 2, func(i int, s ui.Element) {
			s.Style(style.Width(34)).Label(labels[i])
			s.Children(func() { ui.Icon(icon(icons[i])).Style(style.FontSize(14)) })
		}, change).Label("视图")
	}
}

// previewing reports whether the preview shows f.
func (a *App) previewing(f *baidu.File) bool { return a.pv != nil && a.pv.file.FsID == f.FsID }
