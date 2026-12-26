package app

import (
	"strings"

	"github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"
)

// navItem is a page of the sidebar, its icon on a tile of its color.
type navItem struct {
	path, label string
	tile        style.Color
}

// navItems are the sidebar's pages; those from navSplit on sit under the
// title navSection.
var navItems = []navItem{
	{"/files", "我的文件", style.Hex("#2f7cf6")},
	{"/transfers", "传输", style.Hex("#34c759")},
	{"/shares", "分享", style.Hex("#ff9500")},
	{"/offline", "离线下载", style.Hex("#30b0c7")},
	{"/recycle", "回收站", style.Hex("#8e8e93")},
}

const (
	navSplit   = 2
	navSection = "网盘"

	sidebarWidth = 216
	navRowHeight = 28
	navGap       = 2
	navHeader    = 30 // a section's title over its rows
	titleBarMin  = 52
	// compactBar is the title bar's width under which its choices fold
	// into pop-up buttons.
	compactBar = 720
)

// barHeight is how tall the title bar is: as tall as the window says, so
// that what it holds centers on the traffic lights, else titleBarMin.
func barHeight() float32 {
	c := ui.Current()
	if h := ui.Untrack(c.TitleBar().Get).Height; h >= 40 {
		return h
	}
	return titleBarMin
}

// shell is the window around the pages: the sidebar over the window's
// material, and the pane of the page with its title bar.
func (a *App) shell(t *ui.Theme, p *palette) {
	c := ui.Current()
	ui.Effect(func() {
		if dir := a.currentDir(); dir != "" {
			a.lastDir = dir
		}
	})
	collapsed := ui.NewSignal(a.sidebarCollapsed)
	toggle := func() {
		a.sidebarCollapsed = !collapsed.Peek()
		collapsed.Set(a.sidebarCollapsed)
	}
	a.bindShortcuts(toggle)
	// Keep the page mounted. Reveal the fixed-width navigation from its
	// right edge so that its contents never wrap during a reversal.
	width := ui.AnimateTo(func() float32 {
		if collapsed.Get() {
			return 0
		}
		return sidebarWidth + 1
	}, motionPanel)
	a.sampleTransfers()
	vibrant := ui.Untrack(c.Vibrancy().Get)
	if vibrant {
		c.Root().Style(style.Background(style.Transparent))
	}
	row := ui.Row().Style(style.Width(style.Fill), style.Height(style.Fill), style.Align(style.Stretch))
	row.Draw(func(p *ui.Painter, _ ui.Rect) { a.gpu = p.Accelerated() })
	row.Children(func() {
		ui.Box().Style(style.Width(width.Get), style.Height(style.Fill), style.NoShrink(true), style.Overflow(style.Clip)).Children(func() {
			ui.Show(func() bool { return width.Get() > 0 }, func() {
				side := ui.Column().Style(style.Position(style.Absolute), style.Right(1), style.Width(sidebarWidth), style.Height(style.Fill), style.NoShrink(true))
				if !vibrant {
					side.Style(style.Background(p.Sidebar))
				}
				side.Children(func() { a.sidebar(t, p) })
				ui.Box().Style(style.Position(style.Absolute), style.Right(0), style.Width(1), style.Height(style.Fill), style.Background(p.Hairline))
			})
		})
		ui.Column().Style(style.Grow(1), style.MinWidth(0), style.Height(style.Fill), style.Background(t.Background)).Children(func() {
			a.titleBar(t, p, width)
			a.router.View(func(r *ui.Route) {
				switch {
				case r.Match("/files/{path...}"):
					dir := dirOfRoute(r.Path())
					r.Title(dirLabel(dir))
					a.filesPage(t, p, dir)
				case r.Match("/transfers"):
					r.Title("传输")
					a.transfersPage(t, p)
				case r.Match("/shares"):
					r.Title("我的分享")
					a.sharesPage(t, p)
				case r.Match("/offline"):
					r.Title("离线下载")
					a.offlinePage(t, p)
				case r.Match("/recycle"):
					r.Title("回收站")
					a.recyclePage(t, p)
				case r.Match("/search"):
					r.Title("搜索")
					a.searchPage(t, p)
				case r.Match("/settings"):
					r.Title("设置")
					a.settingsPage(t, p)
				}
			})
		})
	})
	// Keep both animations alive when the accessible label changes.
	scale := ui.NewAnimated(1, motionHover)
	arrow := ui.AnimateTo(func() float32 {
		if collapsed.Get() {
			return 1
		}
		return 0
	}, motionHover)
	ui.Dynamic(func() {
		label := map[bool]string{true: "显示侧栏", false: "隐藏侧栏"}[collapsed.Get()]
		ui.ButtonBase().Style(style.Position(style.Absolute), style.Left(func() float32 {
			return max(c.TitleBar().Get().Left, 0) + 4
		}), style.Top((barHeight()-28)/2), style.Width(32), style.Height(28), style.Radius(6), style.Align(style.Center), style.Justify(style.Center), style.TextColor(t.TextMuted), style.Hover(style.Background(p.Hover), style.TextColor(t.Text))).Label(label).Tooltip(label).OnClick(toggle).OnPress(func(down bool) {
			if down {
				scale.Jump(.86)
			} else {
				scale.Set(1)
			}
		}).Children(func() {
			ui.Box().Style(style.Width(16), style.Height(16), style.Scale(scale.Get)).Children(func() {
				ui.Icon(icon("panel-left")).Style(style.FontSize(16))
				ui.Icon(icon("panel-expand")).Style(style.Position(style.Absolute), style.Left(0), style.Top(0), style.FontSize(16), style.Opacity(arrow.Get))
			})
		})
	})
}

// section returns the sidebar entry the page shown belongs to.
func (a *App) section() string {
	path := a.router.Path()
	for _, it := range navItems {
		if path == it.path || strings.HasPrefix(path, it.path+"/") {
			return it.path
		}
	}
	return path
}

func (a *App) sidebar(t *ui.Theme, p *palette) {
	ui.Box().Style(style.Height(barHeight()), style.NoShrink(true)).DragWindow()
	ui.ScrollView().Style(style.Grow(1), style.Padding(0, 10)).Children(func() { a.nav(t, p) })
	ui.DynamicOn(func() session {
		a.revision.Get()
		if a.sess != nil {
			return *a.sess
		}
		return session{}
	}, func(session) { a.profile(t, p) })
}

// navY is where the row of item i starts in the sidebar's list.
func navY(i int) float32 {
	y := float32(i) * (navRowHeight + navGap)
	if i >= navSplit {
		y += navHeader
	}
	return y
}

// nav builds the sidebar's pages over a backdrop of the accent color that
// glides to the one chosen.
func (a *App) nav(t *ui.Theme, p *palette) {
	chosen := func() int {
		for i, it := range navItems {
			if a.section() == it.path {
				return i
			}
		}
		return -1
	}
	list := ui.Column().Style(style.Gap(navGap))
	y := ui.AnimateTo(func() float32 { return navY(max(chosen(), 0)) }, motionPanel)
	shown := ui.AnimateTo(func() float32 {
		if chosen() < 0 {
			return 0
		}
		return 1
	}, motionHover)
	ui.Effect(func() { y.Get(); shown.Get(); list.Repaint() })
	fill := t.Accent
	list.Draw(func(pt *ui.Painter, r ui.Rect) {
		pt.Fill(ui.Rect{X: r.X, Y: r.Y + y.Peek(), W: r.W, H: navRowHeight}, fill.Alpha(shown.Peek()), 6)
	})
	list.Children(func() {
		for i, it := range navItems {
			if i == navSplit {
				ui.Text(navSection).Style(style.Height(navHeader-navGap), style.FontSize(11), style.FontWeight(600), style.TextColor(p.Faint), style.SingleLine(true)).Style(style.Padding(12, 8, 0, 8))

			}
			ui.DynamicOn(func() bool { return i == chosen() }, func(on bool) { a.navRow(t, p, it, on) })
		}
	})
}

func (a *App) navRow(t *ui.Theme, p *palette, it navItem, on bool) ui.Element {
	row := ui.ButtonBase().Label(it.label).Style(style.Height(navRowHeight), style.Radius(6), style.Padding(0, 6, 0, 6), style.Gap(8), style.Justify(style.Start), style.Align(style.Center))
	text, value := t.Text, t.TextMuted
	if on {
		text, value = t.AccentText, t.AccentText.Alpha(0.85)
	} else {
		row.Style(style.Hover(style.Background(p.Hover)))
	}
	row.Style(style.TextColor(text))
	row.Children(func() {
		tile := ui.Box().Style(style.Width(20), style.Height(20), style.Radius(5), style.Background(it.tile))
		var gesture *ui.Animated
		if on {
			gesture = ui.Keyframes([]ui.Keyframe{{At: 0, Value: 0}, {At: navIconRun, Value: float32(navIconRun.Milliseconds())}})
			ui.Effect(func() { gesture.Get(); tile.Repaint() })
		}
		white := style.Hex("#ffffff")
		tile.Draw(func(pt *ui.Painter, r ui.Rect) {
			ms := float32(navIconRun.Milliseconds())
			if gesture != nil {
				ms = gesture.Peek()
			}
			navGlyph(pt, ui.Rect{X: r.X + 3, Y: r.Y + 3, W: r.W - 6, H: r.H - 6}, it.path, ms, white)
		})
		ui.Text(it.label).Style(style.SingleLine(true), style.Grow(1))
		ui.Text(func() string { a.revision.Get(); return a.navValue(it.path) }).Style(style.FontFeatures("tnum"), style.SingleLine(true), style.FontSize(11), style.TextColor(value)).ContentTransition(ui.ContentTransition{Numeric: true})
	})
	row.OnClick(func() {
		if a.router.Path() != it.path {
			a.router.Push(it.path)
		}
	})
	return row
}

// navValue is the figure a sidebar page shows at its end, as Pulse's
// show each meter's reading: what the page holds or does now.
func (a *App) navValue(page string) string {
	switch page {
	case "/files":
		if s := a.sess; s != nil && s.quota.Total > 0 {
			return itoa(int(float64(s.quota.Used)/float64(s.quota.Total)*100+0.5)) + "%"
		}
	case "/transfers":
		if n, speed := a.transferPulse(); n > 0 {
			return humanSpeed(speed)
		}
		if n := a.activeTransfers(); n > 0 {
			return itoa(n)
		}
	case "/shares":
		if a.shares.loaded && len(a.shares.items) > 0 {
			return itoa(len(a.shares.items))
		}
	case "/offline":
		if a.offline.loaded && len(a.offline.items) > 0 {
			return itoa(len(a.offline.items))
		}
	case "/recycle":
		if a.recycle.loaded && len(a.recycle.items) > 0 {
			return itoa(len(a.recycle.items))
		}
	}
	return ""
}

// titleBar is the band at the top of the pane, which drags the window:
// the page's title over a line of what it holds, then its tools. It keeps
// clear of all of bar.Right: on Linux that is a GTK header bar wider than
// its buttons, and its empty part, though transparent, takes the clicks.
func (a *App) titleBar(t *ui.Theme, p *palette, sidebar ui.Reader[float32]) {
	c := ui.Current()
	bar := ui.Untrack(c.TitleBar().Get)
	row := ui.Row().Style(style.Height(barHeight()), style.NoShrink(true), style.PaddingStart(func() float32 {
		return max(20, 60+max(0, c.TitleBar().Get().Left)-sidebar.Get())
	}), style.PaddingEnd(bar.Right+14), style.Align(style.Center), style.Gap(8)).DragWindow()
	size := row.Size()
	type toolbarKey struct {
		route   string
		compact bool
	}
	row.Children(func() {
		ui.DynamicOn(func() toolbarKey {
			w := size.Get().Width
			return toolbarKey{a.router.Location(), a.currentDir() == "" && w > 0 && w < compactBar}
		}, func(k toolbarKey) {
			a.compact = k.compact
			if ui.Untrack(a.currentDir) != "" {
				a.compact = a.folded.Peek()
			}
			if dir := ui.Untrack(a.currentDir); dir != "" {
				a.filesToolbar(t, p, dir)
				return
			}
			if ui.Untrack(a.router.Path) == "/search" {
				iconButton(t, p, "chevron-left", "后退").Disabled(func() bool { return !a.router.CanGoBack() }).OnClick(func() {
					a.router.Back()
				})
			}
			ui.Text(a.router.Title()).Style(style.FontSize(14), style.FontWeight(700), style.SingleLine(true), style.NoShrink(true))
			ui.Spacer()
			ui.Dynamic(func() {
				a.revision.Get()
				if status := a.pageStatus(); status != "" {
					statusBadge(t, status)
				}
			})
			switch ui.Untrack(a.section) {
			case "/recycle":
				a.recycleToolbar(t, p)
			case "/transfers":
				a.transfersToolbar(t, p)
			case "/shares":
				a.sharesToolbar(t, p)
			case "/offline":
				a.offlineToolbar(t, p)
			case "/search":
				a.searchField(t, p)
			}
		})
	})
}

func (a *App) pageStatus() string {
	switch a.section() {
	case "/transfers":
		down, up, queued, speed := a.transferCounts()
		if down+up+queued == 0 {
			return "暂无进行中的任务"
		}
		if a.compact && speed > 0 {
			return humanSpeed(speed)
		}
		s := []string{}
		if down > 0 {
			s = append(s, itoa(down)+" 个下载")
		}
		if up > 0 {
			s = append(s, itoa(up)+" 个上传")
		}
		if queued > 0 {
			s = append(s, itoa(queued)+" 个排队")
		}
		if speed > 0 {
			s = append(s, humanSpeed(speed))
		}
		return strings.Join(s, " · ")
	case "/shares":
		if a.shares.loaded {
			return itoa(len(a.shares.items)) + " 个链接"
		}
	case "/offline":
		if a.offline.loaded {
			return itoa(len(a.offline.items)) + " 个任务"
		}
	case "/recycle":
		if a.recycle.loaded {
			return itoa(len(a.recycle.items)) + " 项"
		}
	case "/search":
		if !a.found.loading && a.found.err == "" {
			where := ""
			if a.found.in != "/" {
				where = "在「" + dirLabel(a.found.in) + "」中"
			}
			if a.found.more {
				return where + "找到超过 " + itoa(len(a.found.results)) + " 个结果，只列出这些"
			}
			return where + "找到 " + itoa(len(a.found.results)) + " 个结果"
		}
	case "/settings":
		v := version()
		if v != "" && v[0] >= '0' && v[0] <= '9' {
			v = "v" + v
		}
		return "BaiduNetGo " + v
	}
	return ""
}
