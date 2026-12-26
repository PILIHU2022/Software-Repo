package app

import (
	"path"
	"path/filepath"
	"time"

	s "github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
)

// Files come into a folder from where they were put: the rows after the
// place each goes make room for it, and it flies there from where it was
// dropped, from the button that picked it or made it, or, a folder made,
// from where it was named. It waits for the room (motionLand's delay), so
// the two do not cross.
//
// What flies is a card over the page (flight), not the row: a list clips
// its rows to their places, so a row coming from elsewhere would show
// only once it got there. The row stays hidden while its card is on the
// way, and shows as it lands, where the card is.

// flight is a file's card on its way into its folder: waiting where it
// was put until the folder's listing has the file, then flying to its row
// or tile.
type flight struct {
	dir  string
	file baidu.File // what the card shows
	from ui.Rect    // where it was put, in the window
	to   ui.Rect    // its row or tile, as the frame before showed it
	born time.Time  // when it was put, set by the first frame to show it
	at   time.Time  // when it set off, zero while it waits
}

// flightWait is how long a card waits for its file to show, as for an
// upload a conflict holds up, before it fades; flightCards how many cards
// a drop shows, one over another, the files after them just coming in.
const (
	flightWait  = 8 * time.Second
	flightCards = 5
)

// draftKey keys the flight of the folder being named in dir, whose path
// changes as it is named.
func draftKey(dir string) string { return "\x00draft:" + dir }

// flightKey keys the flight to f's row or tile in l.
func flightKey(l *listing, f *baidu.File) string {
	if f.FsID == draftID {
		return draftKey(l.dir)
	}
	return f.Path
}

// fly starts a card of f on its way into dir from a box in the window.
func (a *App) fly(dir, key string, f baidu.File, from ui.Rect) {
	if from.W <= 0 {
		return
	}
	if a.flights == nil {
		a.flights = map[string]*flight{}
	}
	a.flights[key] = &flight{dir: dir, file: f, from: from}
}

// land starts files from local paths on their way into dir, their cards
// centered on a box in the window.
func (a *App) land(dir string, locals []string, from ui.Rect) {
	for i, local := range locals[:min(len(locals), flightCards)] {
		name := filepath.Base(local)
		k := float32(i) * 6
		box := ui.Rect{X: from.X + from.W/2 - 110 + k, Y: from.Y + from.H/2 - 15 + k, W: 220, H: 30}
		f := baidu.File{Name: name, Path: path.Join(dir, name), IsDir: path.Ext(name) == ""}
		a.fly(dir, f.Path, f, box)
	}
}

// followFlights sets off the cards whose files l now has, scrolling to
// them, and forgets those landed a while ago or that waited too long.
func (a *App) followFlights(l *listing, now time.Time) {
	for key, fl := range a.flights {
		if fl.dir != l.dir {
			continue
		}
		if fl.born.IsZero() {
			fl.born = now
		}
		if fl.at.IsZero() {
			if i := l.indexKey(key); i >= 0 {
				fl.at = now
				if a.gridView {
					l.grid.scrollIntoView(i, a.gridSize[1])
				} else {
					if l.list != nil {
						l.list.ScrollTo(i, s.Center)
					}
				}
			} else if now.Sub(fl.born) > flightWait {
				delete(a.flights, key)
			}
			continue
		}
		if now.Sub(fl.at) > motionLand.Delay+motionLand.Duration+300*time.Millisecond {
			delete(a.flights, key)
		}
	}
}

// indexKey returns where the row of a flight's key is in l, -1 if none.
func (l *listing) indexKey(key string) int {
	if key == draftKey(l.dir) {
		return l.index(draftID)
	}
	for i := range l.files {
		if l.files[i].Path == key && l.files[i].FsID != draftID {
			return i
		}
	}
	return -1
}

// progress is how far the card is on its way, from 0 to 1, eased: 0
// while it waits and the rows make room.
func (fl *flight) progress(now time.Time) float32 {
	if fl.at.IsZero() || fl.to.W <= 0 {
		return 0
	}
	if abs32(fl.from.X-fl.to.X) < 2 && abs32(fl.from.Y-fl.to.Y) < 2 {
		return 1 // there already, as a folder made where it was named
	}
	return easeStandard(since(now, fl.at.Add(motionLand.Delay), motionLand.Duration))
}

func (a *App) flying(l *listing) bool {
	for _, fl := range a.flights {
		if fl.dir == l.dir {
			return true
		}
	}
	return false
}

// Keep the row mounted while the card flies to its measured position.
func (a *App) bindFileMotion(e ui.Element, l *listing, f *baidu.File, t *ui.Theme, grid bool) {
	c := ui.Current()
	active := false
	ui.Watch(a.revision.Get, func(_, _ uint64) {
		fl := a.flights[flightKey(l, f)]
		if fl == nil && a.dying[f.FsID] == nil && a.gathers[f.Path] == nil && !active {
			return
		}
		now := c.Now()
		e.Style(s.Opacity(1))
		if active {
			e.Effect(nil)
		}
		passing, gone := a.passing(e, f, t, now)
		active = passing || fl != nil
		if !grid {
			e.Style(s.Height(rowHeight * (1 - gone)))
		}
		if fl != nil {
			if b := e.Bounds(); b.W > 0 {
				fl.to = b
			}
			if fl.progress(now) < 1 {
				e.Style(s.Opacity(0))
			}
		}
	})
}

// flightCards shows the cards of the files on their way into l's folder,
// over the page whose box is page.
func (a *App) flightCards(t *ui.Theme, p *palette, l *listing, page ui.Rect) {
	c := ui.Current()
	now := c.Now()
	for key, fl := range a.flights {
		if fl.dir != l.dir {
			continue
		}
		k := fl.progress(now)
		if k >= 1 {
			continue
		}

		box := fl.from
		if k > 0 {
			box = ui.Rect{X: lerp(fl.from.X, fl.to.X, k), Y: lerp(fl.from.Y, fl.to.Y, k), W: lerp(fl.from.W, fl.to.W, k), H: lerp(fl.from.H, fl.to.H, k)}
		}
		f := fl.file
		if m := a.creatingIn(l); m != nil && key == draftKey(l.dir) {
			f.Name = m.draft
		}
		lift := 1 - k // the card settles into the page as it lands
		tile := a.gridView && box.H > 60
		var card ui.Element
		if tile {
			card = ui.Column().Key("flight:" + key).Style(s.Justify(s.Center))
		} else {
			card = ui.Row().Key("flight:" + key)
		}
		card.PassThrough(true).Style(s.Position(s.Absolute), s.Left(box.X-page.X), s.Top(box.Y-page.Y), s.Width(box.W), s.Height(box.H), s.Padding(0, 10), s.Gap(8), s.Align(s.Center), s.Radius(8), s.Overflow(s.Clip), s.Background(p.Card), s.BorderWidth(1), s.BorderColor(p.Hairline.Alpha(lift)), s.Shadow(s.BoxShadow{Y: 8 * lift, Blur: 24 * lift, Spread: -8, Color: p.Shadow.Alpha(lift)}), s.TextColor(t.Text))
		card.Children(func() {
			if tile && f.IsDir {
				folderGlyph(p, lerp(18, 72, k))
			} else {
				a.fileIcon(t, p, &f, 18)
			}
			ui.Text(f.Name).Style(s.Grow(1), s.Shrink(1), s.SingleLine(true))
			if !tile && box.W > 480 {
				// The row's columns, coming in as the card becomes it.
				ui.Text(kindLabel(&f)).Style(s.Width(colType), s.TextColor(t.TextMuted), s.SingleLine(true), s.Opacity(k))
			}
		})
	}
}

func lerp(a, b, k float32) float32 { return a + (b-a)*k }

func abs32(v float32) float32 {
	if v < 0 {
		return -v
	}
	return v
}
