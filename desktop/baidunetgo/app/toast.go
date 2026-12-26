package app

import (
	"time"

	s "github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"
)

// How long toasts show: one offering to undo long enough to reach it,
// one telling what began only a moment.
const (
	undoToast  = 4 * time.Second
	briefToast = 2500 * time.Millisecond
)

// toast shows a message at the bottom of the window. It runs on the UI
// thread, from the view or an update.
func (a *App) toast(msg, kind string) {
	a.pendingToasts = append(a.pendingToasts, ui.Toast{Title: msg, Type: kind})
	a.refresh()
}

// toasts shows the messages asked for, with the app's look.
func (a *App) toasts(t *ui.Theme, p *palette) {
	c := ui.Current()
	ui.Effect(func() {
		a.revision.Get()
		for _, tt := range a.pendingToasts {
			c.AddToast(tt)
		}
		a.pendingToasts = nil
	})
	ui.ToastViewportBase(func(viewport ui.Element) {
		viewport.Style(s.AlignSelf(s.Center), s.Margin(s.AutoMargin, 0, 20, 0), s.Align(s.Center), s.Gap(8))
	}, func(toast ui.ToastParts) {
		tt := toast.Toast
		toast.Root.Style(s.Direction(s.Horizontal), s.Gap(10), s.Padding(8, 10, 8, 14), s.Radius(12), s.Align(s.Center), s.MaxWidth(520), s.Background(p.Card), s.BorderWidth(1), s.BorderColor(p.Hairline), s.Shadow(s.BoxShadow{Y: 14, Blur: 36, Spread: -10, Color: p.Shadow}), ui.Animate(&ui.Transition{Animation: motionFade, Opacity: true, Pose: true}), s.Enter(s.Translate(0, 8), s.Opacity(0)), s.Exit(s.Opacity(0)))
		toast.Root.Children(func() {
			ic, color := "info", t.Accent
			switch tt.Type {
			case "error":
				ic, color = "triangle-alert", t.Danger
			case "success":
				ic, color = "circle-check", t.Success
			}
			ui.Icon(icon(ic)).Style(s.FontSize(17), s.TextColor(color))
			ui.Column().Style(s.Shrink(1), s.Gap(2)).Children(func() {
				ui.Text(tt.Title).Style(s.FontWeight(500))
				if tt.Description != "" {
					ui.Text(tt.Description).Style(s.FontSize(t.Rem(0.86)), s.TextColor(t.TextMuted))
				}
			})
			if tt.Action != "" {
				toast.ActionButton().Style(s.Padding(4, 10), s.Radius(7), s.Background(p.Control), s.TextColor(t.Accent)).
					Children(func() { ui.Text(tt.Action).Style(s.FontWeight(500)) })
			}
			close := toast.CloseButton().Label("关闭").Style(s.Width(24), s.Height(24), s.Radius(12), s.Align(s.Center), s.Justify(s.Center), s.TextColor(t.TextMuted), s.Hover(s.Background(p.Hover)))
			close.Children(func() { ui.Icon(icon("x")).Style(s.FontSize(13)) })
		})
	})
}
