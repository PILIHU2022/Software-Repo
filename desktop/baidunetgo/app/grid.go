package app

import (
	"math"
	"slices"

	s "github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
)

// The grid's measures. A slot is a tile with half the space between tiles
// around it: at least tileMinW+2*tileInsetX wide, gridPitch high.
const (
	tileMinW   = 150
	tileInsetX = 2
	tileInsetY = 5
	gridPitch  = 192
	gridPadTop = 7
	gridPadX   = 14
	gridPadEnd = 21
)

// gridState is where a listing's grid is: its scrolling, its columns, and
// where each tile showed in the last frame.
//
// The grid lays its tiles out itself rather than with ui.GridView, which
// builds each line of tiles as an element of its own: a tile a new number
// of columns moves to another line is then another element, built anew,
// and jumps there. Here every tile is a child of one element, keyed by its
// file, and glides from where it showed to its new place.
type gridState struct {
	scroll *ui.ScrollState
	el     ui.Element
	cols   int
	pivot  int // where Shift chooses from
}

// gridSlot carries an immutable snapshot; changes of column count reuse
// the slot, and ui.For keeps all tiles still visible while scrolling.
type gridSlot struct {
	file baidu.File
	i    int
}

// gridCols is how many columns tiles take in a grid w wide.
func gridCols(w float32) int {
	return max(1, int(math.Floor(float64(w/(tileMinW+2*tileInsetX)))))
}

// tileGrid shows the files of l as tiles, built only as they show, with
// tile(i, e) filling the tile of file i and maker(e) the maker's, the
// last: a click chooses it, as the arrows
// do in two dimensions while the grid has the focus, Cmd and Shift choose
// several, and a double click or Enter opens it.
func (a *App) tileGrid(l *listing, maker func(e ui.Element), tile func(f baidu.File, i int, e ui.Element)) {
	g := &l.grid
	grid := ui.ScrollView().Key("grid").Style(s.Grow(1), s.Padding(gridPadTop, gridPadX, gridPadEnd, gridPadX)).TrackScroll(g.scroll).Focusable().FocusRing(false).Role(ui.RoleList).Label("文件")
	g.el = grid
	size := grid.Size()
	cols := ui.NewMemo(func() int {
		w := size.Get().Width - 2*gridPadX
		return gridCols(w)
	})
	ui.Effect(func() {
		b := size.Get()
		width := b.Width - 2*gridPadX
		if width <= 0 {
			return
		}
		a.gridSize = [2]float32{width, b.Height}
		n := cols.Get()
		if g.cols > 0 && n != g.cols {
			y := max(ui.Untrack(g.scroll.Y)-gridPadTop, 0)
			row := int(y / gridPitch)
			g.scroll.ScrollTo(0, gridPadTop+float32(row*g.cols/n)*gridPitch+(y-float32(row)*gridPitch))
		}
		g.cols = n
	})
	rows := func() int { return (len(l.items.Get()) + cols.Get() - 1) / cols.Get() }
	visible := ui.NewMemoFunc(func() []gridSlot {
		b := size.Get()
		if b.Width <= 0 {
			return nil
		}
		n := cols.Get()
		y := g.scroll.Y()
		first := max(0, int((y-gridPadTop)/gridPitch)-1) * n
		last := min(len(l.items.Get()), (int((y+b.Height)/gridPitch)+2)*n)
		items := l.items.Get()
		slots := make([]gridSlot, 0, max(last-first, 0))
		for i := first; i < last; i++ {
			slots = append(slots, gridSlot{items[i], i})
		}
		return slots
	}, slices.Equal[[]gridSlot])
	grid.Children(func() {
		ui.Box().Style(s.Width(s.Fill), s.Height(func() float32 { return float32(rows()) * gridPitch })).Children(func() {
			ui.For(visible, func(x gridSlot) int64 { return x.file.FsID }, func(x gridSlot) {
				i, f := x.i, x.file
				dx, dy := ui.NewAnimated(0, motionPanel), ui.NewAnimated(0, motionPanel)
				var prev int
				var oldX, oldY float32
				ui.Effect(func() {
					n := cols.Get()
					w := size.Get().Width - 2*gridPadX
					px, py := float32(i%n)*w/float32(n), float32(i/n)*gridPitch
					if prev > 0 && prev != n {
						dx.Jump(oldX - px + dx.Peek())
						dy.Jump(oldY - py + dy.Peek())
						dx.Set(0)
						dy.Set(0)
					}
					prev, oldX, oldY = n, px, py
				})
				slot := ui.Column().Style(s.Position(s.Absolute), s.Height(gridPitch), s.Padding(tileInsetY, tileInsetX), ui.LivePose(ui.AnimatedPose{X: dx, Y: dy}), s.Dynamic(func() s.Attr {
					n := cols.Get()
					return s.Of(s.Top(float32(i/n)*gridPitch), s.Left(s.Percent(float32(i%n)*100/float32(n))), s.Width(s.Percent(100/float32(n))))
				}))
				slot.Children(func() {
					e := ui.Column().Style(s.Grow(1))
					if f.FsID == makerID {
						maker(e)
						return
					}
					e.Role(ui.RoleListItem).Label(f.Name)
					e.OnPointer(func(ev ui.PointerEvent) {
						if ev.Kind != ui.PointerPress || a.renamingIn(l, &f) || f.FsID < 0 || i >= len(l.files) {
							return
						}
						if ev.Button == 0 {
							g.click(l, i, ev.Mods)
							grid.Focus()
							if ev.Clicks == 2 {
								a.open(f)
							}
						} else if ev.Button == 1 && !l.sel.Has(f.FsID) {
							g.choose(l, i)
						}
					})
					tile(f, i, e)
				})
			})
		})
	})
	grid.OnKey(func(ev ui.KeyEvent) bool {
		if a.renaming != nil || a.creating != nil {
			return false
		}
		n := len(l.files)
		if to, extend, ok := g.keys(ev, l, n); ok {
			if extend {
				g.extend(l, to)
			} else {
				g.choose(l, to)
			}
			g.scrollIntoView(to, size.Get().Height)
			return true
		}
		if ev.Mods == ui.Cmd && ev.Key == ui.KeyA {
			for _, f := range l.files {
				if f.FsID > 0 {
					l.sel.Add(f.FsID)
				}
			}
			return true
		}
		if ev.Mods == 0 && ev.Key == ui.KeyEnter && l.selected >= 0 && l.selected < n {
			if enterRenames {
				a.rename(l, l.files[l.selected])
			} else {
				a.open(l.files[l.selected])
			}
			return true
		}
		return false
	})
}

// click chooses tile i as a click with mods does: alone, Cmd adding it or
// taking it out, Shift choosing those from the one last chosen.
func (g *gridState) click(l *listing, i int, mods ui.Modifiers) {
	switch {
	case mods&ui.Shift != 0:
		g.extend(l, i)
	case mods&ui.Cmd != 0:
		if id := l.files[i].FsID; l.sel.Has(id) {
			l.sel.Delete(id)
		} else {
			l.sel.Add(id)
		}
		l.selected, g.pivot = i, i
	default:
		g.choose(l, i)
	}
}

// choose chooses tile i alone.
func (g *gridState) choose(l *listing, i int) {
	l.sel.Clear()
	l.sel.Add(l.files[i].FsID)
	l.selected, g.pivot = i, i
}

// extend chooses the tiles from the pivot to i.
func (g *gridState) extend(l *listing, i int) {
	p := g.pivot
	if p < 0 || p >= len(l.files) || l.sel.Len() == 0 {
		g.choose(l, i)
		return
	}
	l.sel.Clear()
	for j := min(p, i); j <= max(p, i); j++ {
		l.sel.Add(l.files[j].FsID)
	}
	l.selected = i
}

// keys returns the tile the arrows, Home and End move the choice to while
// the grid has the focus, and whether Shift extends the choice to it.
func (g *gridState) keys(ev ui.KeyEvent, l *listing, n int) (to int, extend, ok bool) {
	if n == 0 || g.cols == 0 || ev.Mods&^ui.Shift != 0 {
		return 0, false, false
	}
	cols, at := g.cols, l.selected
	in := at >= 0 && at < n
	to = -1
	for _, m := range []struct {
		key ui.Key
		d   int
	}{{ui.KeyRight, 1}, {ui.KeyLeft, -1}, {ui.KeyDown, cols}, {ui.KeyUp, -cols}} {
		if ev.Key != m.key {
			continue
		}
		extend = ev.Mods == ui.Shift
		switch {
		case !in:
			to = 0
		case at+m.d >= 0 && at+m.d < n:
			to = at + m.d
		case m.d == cols && at/cols < (n-1)/cols:
			to = n - 1 // the last line, shorter
		}
	}
	if ev.Key == ui.KeyHome {
		to, extend = 0, false
	}
	if ev.Key == ui.KeyEnd {
		to, extend = n-1, false
	}
	if extend && (g.pivot < 0 || !in) {
		g.pivot = max(at, 0)
	}
	return to, extend, to >= 0
}

// scrollIntoView scrolls the grid as little as shows tile i in a viewport
// viewH high.
func (g *gridState) scrollIntoView(i int, viewH float32) {
	top := gridPadTop + float32(i/max(g.cols, 1))*gridPitch
	switch {
	case top < g.scroll.Y():
		g.scroll.ScrollTo(0, top)
	case top+gridPitch > g.scroll.Y()+viewH:
		g.scroll.ScrollTo(0, top+gridPitch-viewH)
	}
}
