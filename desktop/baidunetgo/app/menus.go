package app

import (
	s "github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"
)

func styledMenu(build func(*ui.Menu)) func(*ui.Menu) {
	return func(m *ui.Menu) {
		m.Style(s.Radius(10), s.Padding(4), popIn).ItemStyle(s.Padding(5, 10), s.Radius(6))
		build(m)
	}
}
func contextMenu(e ui.Element, build func(*ui.Menu)) ui.Element {
	return e.PopoverMenu(styledMenu(build))
}
func menuButton(e ui.Element, build func(*ui.Menu)) ui.Element {
	return e.PopoverMenuButton(styledMenu(build))
}
