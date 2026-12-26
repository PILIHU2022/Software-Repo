package app

import (
	"slices"
	"time"

	"github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"
)

// iconButton is a quiet round button showing an icon, named for assistive
// technology and its tip: a gray disc shows under it as the pointer rests.
func iconButton(t *ui.Theme, p *palette, ic, label string) ui.Element {
	b := ui.ButtonBase().Label(label).Tooltip(label).Style(style.HitSlop(3), style.Width(28), style.Height(28), style.Radius(14), style.Align(style.Center), style.Justify(style.Center), style.TextColor(t.TextMuted))
	b.Style(style.Disabled(style.Opacity(.35)), style.Hover(style.Background(p.Hover), style.TextColor(t.Text)), style.Pressed(style.Background(t.SurfacePressed), style.TextColor(t.Text)))
	b.Children(func() { ui.Icon(icon(ic)).Style(style.FontSize(15)) })
	return b
}

// toolButton is a round button of the title bar, on a gray disc as
// Pulse's.
func toolButton(t *ui.Theme, p *palette, ic, label string) ui.Element {
	b := toolBase(t, p, label)
	b.Children(func() { ui.Icon(icon(ic)).Style(style.FontSize(14)) })
	return b
}

func toolBase(t *ui.Theme, p *palette, label string) ui.Element {
	return ui.ButtonBase().Label(label).Tooltip(label).Style(style.HitSlop(3), style.Width(28), style.Height(28), style.Radius(14), style.Align(style.Center), style.Justify(style.Center), style.TextColor(t.Text), buttonColors(p.Control, t.SurfaceHover, t.SurfacePressed))
}

// Let the press outlast a fast response. The loader owns the busy
// state, so failures and route changes need no separate timer or reset.
func (a *App) refreshButton(t *ui.Theme, p *palette, loading func() bool, load func()) {
	busy := func() bool { a.revision.Get(); return loading() }
	scale := ui.NewAnimated(1, motionPanel)
	b := toolBase(t, p, "刷新").Disabled(busy).Style(style.Scale(scale.Get), style.Disabled(style.TextColor(t.Accent)))
	b.OnClick(func() {
		if loading() {
			return
		}
		scale.Jump(.86)
		scale.Set(1)
		load()
		a.refresh()
	})
	b.Children(func() {
		ui.DynamicOn(busy, func(active bool) {
			glyph := ui.Icon(icon("refresh-cw")).Style(style.FontSize(14))
			if active {
				spin := ui.Loop(850*time.Millisecond, ui.Linear)
				glyph.Style(style.Rotate(func() float32 { return spin.Get() * 360 }))
			}
		})
	})
}

// pill is a push button with an optional icon and a label: the main action
// of a view filled with the accent color, a quiet one on the control gray.
func pill(t *ui.Theme, p *palette, ic, label string, primary bool) ui.Element {
	return pillOf(t, p, ic, label, primary, false)
}

// pillOf is pill, but folded to a round button of just its icon, as a
// title bar's tools fold when it is narrow.
func pillOf(t *ui.Theme, p *palette, ic, label string, primary, folded bool) ui.Element {
	b := ui.ButtonBase().Label(label).Style(style.Height(28), style.Padding(0, 12, 0, 12), style.Radius(7), style.Gap(5), style.Align(style.Center))
	if folded {
		b.Style(style.Width(28), style.Padding(0), style.Radius(14), style.Justify(style.Center)).Tooltip(label)
	}
	if primary {
		b.Style(buttonColors(t.Accent, t.AccentHover, t.AccentPressed), style.TextColor(t.AccentText))
	} else {
		b.Style(buttonColors(p.Control, t.SurfaceHover, t.SurfacePressed))
	}
	b.Children(func() {
		if ic != "" {
			ui.Icon(icon(ic)).Style(style.FontSize(13))
		}
		if !folded {
			ui.Text(label).Style(style.FontWeight(500), style.SingleLine(true))
		}
	})
	return b
}

// wholeOnHover shows the full text when the layout cut it with an ellipsis.
func wholeOnHover(el ui.Element, s string) ui.Element {
	return el.TooltipTruncated()
}
func buttonColors(bg, hover, pressed style.Color) style.Attr {
	return style.Of(style.Background(bg), style.Hover(style.Background(hover)), style.Pressed(style.Background(pressed)), style.Disabled(style.Opacity(.42)), ui.Animate(&ui.Transition{Colors: true, Animation: motionHover}))
}

// figure is a number, its digits of one width so that they line up and
// hold still as they change.
func figure(s string) ui.Element {
	return ui.Text(s).Style(style.FontFeatures("tnum"), style.SingleLine(true))
}

// numberChoice is a whole number chosen from a pop-up of presets, as
// System Settings chooses its numbers: the value itself among them when it
// is none of them, as a measured one may be, and zero read as none when
// that is given. The unit goes by the setting's name, not here. It
// reports a new value.
func numberChoice(t *ui.Theme, p *palette, value *int, presets []int, none, label string, change func()) {
	values := slices.Clone(presets)
	if !slices.Contains(values, *value) {
		values = append(values, *value)
		slices.Sort(values)
	}
	labels := make([]string, len(values))
	for i, v := range values {
		labels[i] = itoa(v)
		if v == 0 && none != "" {
			labels[i] = none
		}
	}
	chosen := slices.Index(values, *value)
	popUp(t, p, &chosen, labels, nil, func() { *value = values[chosen]; change() }).Label(label)
}

// chip is a small rounded label tinted with a color, as for a membership
// or a state.
func chip(label string, color style.Color) ui.Element {
	return ui.Text(label).Style(style.FontSize(11), style.FontWeight(600), style.Padding(1, 7), style.Radius(9), style.Background(color.Alpha(0.14)), style.TextColor(color), style.SingleLine(true))
}

// segmented is a capsule of labels, the chosen one raised on a white thumb
// that glides to it, as the segmented controls of macOS.
func segmented(t *ui.Theme, p *palette, chosen *ui.Signal[int], labels ...string) ui.Element {
	return segments(t, p, chosen, len(labels), func(i int, s ui.Element) {
		s.Label(labels[i]).Style(style.Padding(0, 12))
		s.Children(func() {
			ui.Text(labels[i]).Style(style.FontSize(12), style.FontWeight(500), style.SingleLine(true), style.FontFeatures("tnum")).
				ContentTransition(ui.ContentTransition{Numeric: true})
		})
	})
}

// choice is a segmented capsule of labels, folded into a pop-up button
// when compact, as Pulse's toolbars fold theirs in a narrow window.
func choice(t *ui.Theme, p *palette, chosen *ui.Signal[int], compact bool, labels ...string) ui.Element {
	if compact {
		return popupSignal(t, p, chosen, labels, nil)
	}
	return segmented(t, p, chosen, labels...)
}

// popUp is a pop-up button of choices, as AppKit's: the one chosen, its
// icon when icons are given, else its label, over stacked chevrons,
// opening a menu of them all with the chosen one checked.
func popUp(t *ui.Theme, p *palette, chosen *int, labels, icons []string, changed ...func()) ui.Element {
	v := selectionSignal(chosen, changed)
	return popupSignal(t, p, v, labels, icons)
}
func selectionSignal(chosen *int, changed []func()) *ui.Signal[int] {
	v := ui.NewSignal(*chosen)
	ui.Watch(v.Get, func(i, old int) {
		if *chosen == i {
			return
		}
		*chosen = i
		for _, fn := range changed {
			fn()
		}
	})
	return v
}
func popupSignal(t *ui.Theme, p *palette, v *ui.Signal[int], labels, icons []string) ui.Element {

	b := ui.ButtonBase().Label(labels[v.Peek()]).Style(style.Height(28), style.PaddingStart(10), style.PaddingEnd(7), style.Radius(14), style.Gap(4), style.Align(style.Center), style.NoShrink(true))
	b.Style(buttonColors(p.Control, t.SurfaceHover, t.SurfacePressed))
	b.Children(func() {
		if icons != nil {
			ui.Dynamic(func() { ui.Icon(icon(icons[v.Get()])).Style(style.FontSize(14)) })
		} else {
			ui.Text(func() string { return labels[v.Get()] }).Style(style.FontSize(12), style.FontWeight(500), style.SingleLine(true), style.FontFeatures("tnum"))
		}
		ui.Icon(icon("chevrons-up-down")).Style(style.FontSize(11), style.TextColor(t.TextMuted))
	})
	menuButton(b, func(m *ui.Menu) {
		for i, l := range labels {
			m.Item(l).Radio(i == v.Peek()).OnClick(func() {
				v.Set(i)
				b.SetChanged()
			})
		}
	})
	return b
}

// segmentedOf is a segmented capsule whose segments build sets up.
func segmentedOf(t *ui.Theme, p *palette, chosen *int, n int, build func(i int, s ui.Element), changed ...func()) ui.Element {
	return segments(t, p, selectionSignal(chosen, changed), n, build)
}
func segments(t *ui.Theme, p *palette, chosen *ui.Signal[int], n int, build func(int, ui.Element)) ui.Element {
	seg := ui.SegmentedBase(chosen)
	seg.Group.Style(style.Height(28), style.Padding(2), style.Radius(14), style.Background(p.Control))
	x := ui.AnimateTo(func() float32 { return float32(chosen.Get()) }, motionPanel)
	ui.Effect(func() { x.Get(); seg.Group.Repaint() })
	thumb, shadow, dark := p.Raised, p.Shadow, t.Dark
	seg.Group.Draw(func(pt *ui.Painter, r ui.Rect) {
		w := (r.W - 4) / float32(n)
		at := ui.Rect{X: r.X + 2 + x.Peek()*w, Y: r.Y + 2, W: w, H: r.H - 4}
		if !dark {
			pt.Shadow(at, 12, 0, 1, 3, 0, shadow)
		}
		pt.Fill(at, thumb, 12)
	})
	seg.Group.Children(func() {
		for i := range n {
			s := seg.Segment().Style(style.Grow(1), style.Basis(0), style.Height(24), style.Align(style.Center), style.Justify(style.Center), style.TextColor(t.TextMuted), style.Checked(style.TextColor(t.Text)))
			build(i, s)
		}
	})
	return seg.Group
}

func statusBadge(t *ui.Theme, status string) {
	ui.Row().Style(style.Height(24), style.Radius(12), style.Padding(0, 10),
		style.Shrink(1), style.Align(style.Center), style.Background(t.Accent.Alpha(0.10))).Children(func() {
		ui.Text(status).Style(style.FontSize(12), style.FontWeight(500), style.FontFeatures("tnum"),
			style.TextColor(t.Text.Mix(t.Accent, 0.65)), style.SingleLine(true), style.Shrink(1))
	})
}

// stripe gives a list's row i its fill: gray under the pointer, a faint
// band on every other row.
func stripe(r ui.Element, p *palette, i int) ui.Element {
	r.Style(style.Radius(6), style.Hover(style.Background(p.Hover)))
	if i%2 == 1 {
		r.Style(style.Background(p.Stripe))
	}
	return r
}

// group is a rounded gray panel on the content, holding a summary or a
// set of rows.
func group(p *palette) ui.Element {
	return ui.Column().Style(style.Radius(12), style.Background(p.Group))
}

// emptyState is a centered message with an icon, as for an empty folder.
func emptyState(t *ui.Theme, p *palette, ic, title, detail string, action func()) {
	ui.Column().Style(style.Grow(1), style.Align(style.Center), style.Justify(style.Center), style.Gap(6), style.Padding(40)).Style(popIn).Children(func() {
		ui.Box().Style(style.Width(52), style.Height(52), style.Radius(14), style.Align(style.Center), style.Justify(style.Center), style.Background(p.Group)).Style(style.Margin(0, 0, 8, 0)).Children(func() {
			ui.Icon(icon(ic)).Style(style.FontSize(24), style.TextColor(p.Faint))
		})
		ui.Text(title).Style(style.FontSize(15), style.FontWeight(600))
		if detail != "" {
			ui.Text(detail).Style(style.TextColor(t.TextMuted), style.TextAlign(style.Center), style.MaxWidth(360))
		}
		if action != nil {
			pill(t, p, "refresh-cw", "重试", false).Style(style.Margin(10, 0, 0, 0)).OnClick(func() {
				action()
			})
		}
	})
}

// skeletonRows shows placeholder rows pulsing while a listing loads.
func skeletonRows(t *ui.Theme, p *palette) {
	ui.Column().Style(style.Grow(1), style.Padding(6, 12), style.Gap(0)).Children(func() {
		pulse := ui.Loop(1400*time.Millisecond, ui.Bounce(ui.EaseInOut))
		for i := range 14 {
			row := ui.Row().Style(style.Height(rowHeight), style.Padding(0, 10, 0, 10), style.Gap(10), style.Align(style.Center), style.Radius(6))
			if i%2 == 1 {
				row.Style(style.Background(p.Stripe))
			}
			row.Style(style.Opacity(func() float32 { return .55 + .45*pulse.Get() - float32(i)*.03 }))
			row.Children(func() {
				ui.Box().Style(style.Width(16), style.Height(16), style.Radius(4), style.Background(p.Control))
				ui.Box().Style(style.Width(float32(140+(i*53)%160)), style.Height(9), style.Radius(4), style.Background(p.Control))
			})
		}
	})
}
