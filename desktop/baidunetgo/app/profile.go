package app

import (
	"github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"
)

// profile is the foot of the sidebar: who is signed in, their membership
// and how full the netdisk is, opening a menu to sign out, and the gear
// of the settings.
func (a *App) profile(t *ui.Theme, p *palette) {
	s := a.sess
	if s == nil || s.user == nil {
		return
	}
	open := ui.NewSignal(false)
	ui.Row().Style(style.Padding(8, 10, 12, 10)).Style(style.Gap(4), style.Align(style.Center)).Children(func() {
		card := ui.ButtonBase().Label("账户").Style(style.Grow(1), style.Shrink(1), style.Justify(style.Start), style.Align(style.Center), style.Padding(4, 6), style.Radius(6), style.Gap(8))
		card.Style(style.Hover(style.Background(p.Hover)))
		card.Children(func() {
			avatar(t, s, 28)
			ui.Column().Style(style.Shrink(1), style.Gap(1)).Children(func() {
				ui.Row().Style(style.Gap(6), style.Align(style.Center)).Children(func() {
					ui.Text(s.user.Name).Style(style.FontSize(12), style.FontWeight(600), style.SingleLine(true), style.Shrink(1))
					if v := s.user.VIPLabel(); v != "" {
						chip(v, p.VIP).Style(style.FontSize(9), style.Padding(0, 5))
					}
				})
				if q := s.quota; q.Total > 0 {
					figure("已用 "+humanSize(q.Used)+" / "+humanSize(q.Total)).Style(style.FontSize(11), style.TextColor(t.TextMuted))
				}
			})
		})
		card.OnClick(func() {
			open.Set(!open.Peek())
		})
		ui.PopoverBase(card, open, func(panel ui.Element) {
			panel.Style(style.Width(196), style.Padding(5), style.Radius(10), style.Background(p.Card), style.BorderWidth(1), style.BorderColor(p.Hairline), style.Shadow(style.BoxShadow{Y: 10, Blur: 30, Spread: -8, Color: p.Shadow}), popIn)
			if q := s.quota; q.Total > 0 {
				frac := float32(float64(q.Used) / float64(q.Total))
				ui.Column().Style(style.Padding(6, 8, 8, 8)).Style(style.Gap(6)).Children(func() {
					ui.Row().Children(func() {
						ui.Text("网盘空间").Style(style.FontSize(12), style.TextColor(t.TextMuted))
						ui.Spacer()
						figure(itoa(int(frac*100+0.5))+"%").Style(style.FontSize(12), style.FontWeight(600))
					})
					ui.Box().Style(style.Height(4), style.Radius(2), style.Background(p.Control), style.Overflow(style.Clip)).Children(func() {
						ui.Box().Style(style.Height(4), style.Radius(2), style.Background(quotaColor(t, frac)), style.Width(style.Percent(min(frac, 1)*100)))
					})
				})
				ui.Divider().Style(style.Margin(2, 4))
			}
			if !a.fake && a.store != nil && s.user.UK != 0 {
				for _, label := range []string{"切换账号", "添加账号"} {
					b := ui.ButtonBase().Label(label).Style(style.Height(28), style.Padding(0, 8), style.Radius(6), style.Justify(style.Start), style.Hover(style.Background(p.Hover)))
					b.Children(func() { ui.Text(label) })
					b.OnClick(func() {
						open.Set(false)
						a.leaveAccount(false)
						if label == "切换账号" {
							a.login.tab = 2
						}
					})
				}
			}
			item := ui.ButtonBase().Label("退出登录").Style(style.Height(28), style.Padding(0, 8, 0, 8), style.Radius(6), style.Gap(8), style.Justify(style.Start), style.Align(style.Center), style.TextColor(t.Danger))
			item.Style(style.Hover(style.Background(t.Danger.Alpha(.1))))
			item.Children(func() {
				ui.Icon(icon("log-out")).Style(style.FontSize(14))
				ui.Text("退出登录")
			})
			item.OnClick(func() {
				open.Set(false)
				a.signOut()
			})
		})
		gear := iconButton(t, p, "settings", "设置")
		gear.Style(style.Dynamic(func() style.Attr {
			if a.section() == "/settings" {
				return style.Of(style.Background(p.Selected), style.TextColor(t.Text))
			}
			return style.Of()
		}))
		gear.OnClick(a.openSettings)
	})
}

// avatar is the profile photo of who is signed in, round, a person on the
// accent color until it has arrived or when there is none.
func avatar(t *ui.Theme, s *session, size float32) {
	ui.Box().Style(style.Width(size), style.Height(size), style.Radius(size/2), style.Align(style.Center), style.Justify(style.Center), style.NoShrink(true), style.Overflow(style.Clip), style.Background(t.Accent)).Children(func() {
		if s.avatar != nil {
			ui.Image(s.avatar).Fit(ui.Cover).Style(style.Width(style.Fill), style.Height(style.Fill)).Style(popIn)
			return
		}
		ui.Icon(icon("user")).Style(style.FontSize(size/2), style.TextColor(t.AccentText))
	})
}

func quotaColor(t *ui.Theme, frac float32) style.Color {
	switch {
	case frac > 0.9:
		return t.Danger
	case frac > 0.8:
		return t.Warning
	}
	return t.Accent
}
