package app

import (
	"context"
	"errors"
	"strconv"
	"time"

	s "github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/migrate"
)

// loginState is the sign-in screen.
type loginState struct {
	page int
	tab  int // 0 QR code, 1 cookie, 2 saved accounts

	qr        *ui.Bitmap
	qrState   baidu.QRState
	qrErr     string
	qrLoading bool
	qrGen     int
	qrCancel  context.CancelFunc

	cookie string
	busy   bool
	err    string

	others  []migrate.Account // accounts other clients are signed in with
	checked bool
}

func (l *loginState) stopQR() {
	if l.qrCancel != nil {
		l.qrCancel()
		l.qrCancel = nil
	}
	l.qrGen++
}

// startQR asks for a QR code and follows it until it is confirmed or
// expires.
func (a *App) startQR() {
	l := &a.login
	l.stopQR()
	gen := l.qrGen
	ctx, cancel := context.WithCancel(context.Background())
	l.qrCancel = cancel
	l.qrLoading, l.qrErr, l.qr, l.qrState = true, "", nil, baidu.QRWaiting
	current := func() bool { return a.login.qrGen == gen && a.phase == phaseLogin }

	go func() {
		q, err := baidu.NewQRLogin(ctx)
		if ctx.Err() != nil {
			return
		}
		a.update(func() {
			if !current() {
				return
			}
			a.login.qrLoading = false
			if err != nil {
				a.login.qrErr = err.Error()
				return
			}
			if bmp, err := ui.DecodeBitmap(q.Image); err == nil {
				a.login.qr = bmp.Pixelated()
			} else {
				a.login.qrErr = "二维码无法显示"
			}
		})
		if err != nil {
			return
		}
		for {
			st, err := q.Poll(ctx)
			if ctx.Err() != nil {
				return
			}
			if err != nil {
				time.Sleep(2 * time.Second)
				continue
			}
			a.update(func() {
				if current() {
					a.login.qrState = st
				}
			})
			switch st {
			case baidu.QRExpired:
				return
			case baidu.QRConfirmed:
				cr, err := q.Finish(ctx)
				if ctx.Err() != nil {
					return
				}
				if err != nil {
					a.update(func() {
						if current() {
							a.login.qrErr = err.Error()
							a.login.qrState = baidu.QRExpired
						}
					})
					return
				}
				a.update(func() {
					if current() && !a.login.busy {
						a.login.busy = true
						go a.signIn(cr, true)
					}
				})
				return
			}
		}
	}()
}

// loginView is the sign-in screen: the QR code, and links to the other
// ways in. It shows only without a saved session or another client's
// account, or after signing out.
func (a *App) loginView(t *ui.Theme, p *palette) {
	l := &a.login
	if !l.busy && l.tab == 0 && l.qr == nil && !l.qrLoading && l.qrErr == "" {
		a.startQR()
	}
	if l.tab != 0 && l.qrCancel != nil {
		l.stopQR()
		l.qr, l.qrLoading = nil, false
	}

	root := ui.Box().Style(s.Width(s.Fill), s.Height(s.Fill), s.Background(t.Background), s.Overflow(s.Clip))
	root.Children(func() {
		// The top drags the window.
		ui.Box().Style(s.Position(s.Absolute), s.Top(0), s.Left(0), s.Right(0), s.Height(barHeight())).DragWindow()

		ui.Column().Style(s.Position(s.Absolute), s.Top(0), s.Left(0), s.Right(0), s.Bottom(0), s.Align(s.Center), s.Justify(s.Center)).Children(func() {
			ui.Column().Key("login").Style(s.Width(324), s.Gap(20), s.Align(s.Center)).Style(popIn).Children(func() {
				ui.Column().Style(s.Gap(8), s.Align(s.Center)).Children(func() {
					logoMark(t, p, 56).Style(s.Margin(0, 0, 6, 0))
					ui.Text("登录百度网盘").Style(s.FontSize(20), s.FontWeight(700))
					if l.tab != 2 {
						ui.Text("用百度网盘 App 扫一扫，或粘贴 Cookie").Style(s.FontSize(12), s.TextColor(t.TextMuted))
					}
				})
				if l.tab == 2 {
					a.accountPicker(t, p)
					return
				}
				if l.tab == 0 {
					ui.Column().Key("qr").Style(s.Align(s.Center), s.Gap(14)).Style(popIn).Children(func() {
						a.qrPanel(t, p)
					})
				} else {
					ui.Column().Key("cookie").Style(s.Width(324), s.Gap(12)).Style(popIn).Children(func() {
						a.cookiePanel(t, p)
					})
				}
				a.loginLinks(t, p)
				if len(a.accountList()) > 0 {
					pill(t, p, "", "使用已保存的账号", false).Disabled(l.busy).OnClick(func() { l.stopQR(); l.qr, l.qrLoading = nil, false; l.tab, l.err = 2, ""; a.refresh() })
				}
			})
		})
	})
}

// loginLinks are the other ways in, as quiet links on one line.
func (a *App) loginLinks(t *ui.Theme, p *palette) {
	l := &a.login
	if !l.checked && !a.fake {
		l.checked = true
		l.others = migrate.Find()
	}
	link := func(label string) ui.Element {
		b := ui.ButtonBase().Label(label).Style(s.Height(24), s.Padding(0, 4, 0, 4), s.Radius(3), s.TextColor(t.Accent)).Disabled(l.busy)
		b.Style(s.Hover(s.TextColor(t.AccentHover)))
		b.Children(func() { ui.Text(label).Style(s.FontSize(12)) })
		return b
	}
	ui.Row().Style(s.Gap(10), s.Align(s.Center)).Children(func() {
		if len(l.others) > 0 {
			link("迁移" + l.others[0].Label() + "的登录").OnClick(func() {
				l.busy, l.err = true, ""
				go a.migrateNow(l.others)
				a.refresh()
			})
			ui.Text("|").Style(s.TextColor(p.Hairline))
		}
		other := []string{"Cookie 登录", "扫码登录"}[l.tab]
		link(other).OnClick(func() {
			l.tab = 1 - l.tab
			l.err = ""
			a.refresh()
		})
	})
}

func (a *App) qrPanel(t *ui.Theme, p *palette) {
	l := &a.login
	frame := ui.Box().Style(s.Width(196), s.Height(196), s.Radius(16), s.Padding(14), s.Background(s.Hex("#ffffff")), s.Overflow(s.Clip), s.BorderWidth(1), s.BorderColor(p.Hairline), s.Shadow(s.BoxShadow{X: 0, Y: 8, Blur: 28, Spread: -10, Color: p.Shadow}))
	frame.Children(func() {
		switch {
		case l.qr != nil:
			img := ui.Image(l.qr).Fit(ui.Contain).Style(s.Width(s.Fill), s.Height(s.Fill))
			veiled := l.qrState == baidu.QRScanned || l.qrState == baidu.QRExpired || l.busy
			if veiled {
				img.Style(s.Opacity(.12))
			}
			img.Style(popIn)
		case l.qrErr == "":
			ui.Box().Style(s.Width(s.Fill), s.Height(s.Fill), s.Align(s.Center), s.Justify(s.Center)).Children(func() {
				ui.Spinner().Style(s.Width(24), s.Height(24), s.TextColor(s.Hex("#5e5e58"))).Label("加载二维码")
			})
		}
		a.qrOverlay(t, p)
	})

	hint := "百度网盘 App 扫码"
	switch {
	case l.busy:
		hint = "正在登录…"
	case l.qrErr != "":
		hint = l.qrErr
	case l.qrState == baidu.QRScanned:
		hint = "已扫描，在手机上确认"
	case l.qrState == baidu.QRExpired:
		hint = "二维码已过期"
	}
	ui.Text(hint).Style(s.TextColor(t.TextMuted), s.TextAlign(s.Center)).
		ContentTransition(ui.ContentTransition{})
	if l.err != "" {
		ui.Text(l.err).Style(s.TextColor(t.Danger), s.TextAlign(s.Center))
	}
}

// qrOverlay shows what happened to the code over it.
func (a *App) qrOverlay(t *ui.Theme, p *palette) {
	l := &a.login
	var ic, label string
	color := lightTheme.Success
	switch {
	case l.busy:
		ic, label = "loader-circle", "登录中"
	case l.qrErr != "" || l.qrState == baidu.QRExpired:
		ic, label = "refresh-cw", "刷新二维码"
	case l.qrState == baidu.QRScanned:
		ic, label = "circle-check", "已扫描"
	default:
		return
	}
	ui.Column().Key(label).Style(s.Position(s.Absolute), s.Top(0), s.Left(0), s.Right(0), s.Bottom(0), s.Align(s.Center), s.Justify(s.Center), s.Gap(8)).
		Style(popIn).Children(func() {
		if label == "刷新二维码" {
			btn := ui.ButtonBase().Label(label).Style(s.Height(28), s.Padding(0, 12, 0, 12), s.Radius(7), s.Gap(6), s.Align(s.Center), s.Background(lightTheme.Accent), s.TextColor(lightTheme.AccentText))
			btn.Style(s.Hover(s.Background(lightTheme.AccentHover)))
			btn.Children(func() {
				ui.Icon(icon(ic)).Style(s.FontSize(14))
				ui.Text(label).Style(s.FontWeight(500))
			})
			btn.OnClick(func() {
				a.startQR()
				a.refresh()
			})
			return
		}
		i := ui.Icon(icon(ic)).Style(s.FontSize(28), s.TextColor(color))
		if ic == "loader-circle" {
			spin := ui.Loop(900*time.Millisecond, ui.Linear)
			i.Style(s.Rotate(func() float32 { return spin.Get() * 360 }))
		}
		ui.Text(label).Style(s.FontWeight(500), s.TextColor(lightTheme.Text))
	})
}

func (a *App) cookiePanel(t *ui.Theme, p *palette) {
	l := &a.login
	ui.Text("粘贴 pan.baidu.com 的 Cookie，或 BDUSS 与 STOKEN").Style(s.TextColor(t.TextMuted))
	cookie := ui.NewSignal(l.cookie)
	in := ui.TextArea(cookie).OnChange(func() { l.cookie = cookie.Peek() }).Placeholder("BDUSS=…; STOKEN=…").Lines(4, 6).Style(s.Font("monospace"), s.FontSize(12)).Label("Cookie")
	if l.err != "" {
		in.Error(l.err)
		ui.Text(l.err).Style(s.TextColor(t.Danger)).Style(rowEnter)
	}
	btn := pill(t, p, "", "登录", true).Disabled(func() bool { return l.busy || cookie.Get() == "" })
	if l.busy {
		btn.Children(func() {
			ui.Spinner().Style(s.TextColor(t.AccentText))
		})
	}
	btn.OnClick(func() {
		defer a.refresh()
		cr, err := baidu.ParseCredentials(l.cookie)
		if err != nil {
			l.err = err.Error()
			return
		}
		l.err, l.busy = "", true
		go a.signIn(cr, true)
	})
	ui.Text("登录凭据加密保存在本机").Style(s.TextColor(t.TextMuted), s.FontSize(11))
}

// migrateNow signs in with the first of the other clients' accounts that
// still signs in, from the sign-in screen.
func (a *App) migrateNow(accs []migrate.Account) {
	if !a.migrate(accs, "") {
		a.signInFailed(errors.New("其他客户端的登录已失效"), true)
	}
}

// logoMark is the app's mark, as an app icon: four blocks on a tile of
// the accent color, the last one still coming, as the downloads fetch
// theirs.
func logoMark(t *ui.Theme, p *palette, size float32) ui.Element {
	cell := size * 0.22
	gap := size * 0.08
	top, bottom := s.Hex("#3d9bff"), s.Hex("#0062e0")
	return ui.Box().Style(s.Width(size), s.Height(size)).Draw(func(pt *ui.Painter, r ui.Rect) {
		pt.Shadow(r, size*0.24, 0, size*0.04, size*0.12, 0, p.Shadow)
		pt.FillGradient(r, ui.LinearGradient{From: top, To: bottom, Angle: 180}, size*0.24)
		x0 := r.X + (r.W-2*cell-gap)/2
		y0 := r.Y + (r.H-2*cell-gap)/2
		for i := range 4 {
			color := s.Hex("#ffffff")
			if i == 3 {
				color = color.Alpha(0.5)
			}
			x := x0 + float32(i%2)*(cell+gap)
			y := y0 + float32(i/2)*(cell+gap)
			pt.Fill(ui.Rect{X: x, Y: y, W: cell, H: cell}, color, size*0.04)
		}
	})
}

func (a *App) accountPicker(t *ui.Theme, p *palette) {
	l := &a.login
	accounts := a.accountList()
	const count = 4
	l.page = min(l.page, max(0, (len(accounts)-1)/count))
	start := l.page * count
	for _, acc := range accounts[start:min(start+count, len(accounts))] {
		ui.Row().Style(s.Width(324), s.Gap(8), s.Align(s.Center)).Children(func() {
			label := acc.Name + " · " + strconv.FormatInt(acc.UK, 10)
			b := ui.ButtonBase().Label(label).Disabled(l.busy).Style(s.Grow(1), s.Shrink(1), s.Height(32), s.Radius(8), s.Background(p.Control), s.Hover(s.Background(p.Hover)))
			b.Children(func() { ui.Text(label).Style(s.SingleLine(true), s.Shrink(1)) })
			b.OnClick(func() { l.busy, l.err = true, ""; go a.signIn(acc.Credentials, false); a.refresh() })
			pill(t, p, "", "移除", false).Disabled(l.busy).OnClick(func() {
				a.saveMu.Lock()
				old := a.accounts
				a.accounts = nil
				for _, x := range old {
					if x.UK != acc.UK {
						a.accounts = append(a.accounts, x)
					}
				}
				if err := a.writeAccounts(); err != nil {
					a.accounts = old
					l.err = err.Error()
				} else {
					l.err = ""
					if len(a.accounts) == 0 {
						l.tab = 0
						a.settings.SkipImport = true
						a.settings.save()
					}
				}
				a.saveMu.Unlock()
				a.refresh()
			})
		})
	}
	if len(accounts) > count {
		ui.Row().Style(s.Gap(8)).Children(func() {
			pill(t, p, "", "上一页", false).Disabled(l.busy || start == 0).OnClick(func() { l.page--; a.refresh() })
			pill(t, p, "", "下一页", false).Disabled(l.busy || start+count >= len(accounts)).OnClick(func() { l.page++; a.refresh() })
		})
	}
	if l.busy {
		ui.Text("正在登录…")
	} else if l.err != "" {
		ui.Text(l.err).Style(s.TextColor(t.Danger))
	}
	pill(t, p, "", "添加账号", false).Disabled(l.busy).OnClick(func() { l.tab, l.err = 0, ""; a.refresh() })
}
