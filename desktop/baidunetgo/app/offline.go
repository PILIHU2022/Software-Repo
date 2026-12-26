package app

import (
	"context"
	"slices"
	"strings"
	"time"

	s "github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
)

// offlineState is the page of offline downloads, which the netdisk does
// itself.
type offlineState struct {
	items   []baidu.Offline
	loaded  bool
	loading bool
	err     string
	polled  time.Time
	version uint64 // changes only when the server response changes
	url     string
	picker  picker
}

func (a *App) loadOffline() {
	o := &a.offline
	if a.sess == nil || o.loading {
		return
	}
	o.loading = true
	c := a.sess.client
	go func() {
		items, err := c.Offlines(context.Background())
		a.update(func() {
			o.version++
			o.loading, o.polled = false, time.Now()
			if err != nil {
				o.err = err.Error()
				return
			}
			slices.SortFunc(items, func(x, y baidu.Offline) int { return int(y.Created - x.Created) })
			for _, it := range items {
				if it.Status == 0 && !slices.ContainsFunc(o.items, func(p baidu.Offline) bool { return p.ID == it.ID && p.Status == 0 }) && o.loaded {
					a.reload(it.SavePath)
				}
			}
			o.items, o.loaded, o.err = items, true, ""
		})
	}()
}

func (a *App) offlinePage(t *ui.Theme, p *palette) {
	c := ui.Current()
	o := &a.offline
	if !o.loaded && !o.loading {
		a.loadOffline()
	}
	// Each response schedules at most one poll. Leaving this page or
	// getting a newer response cancels it.
	ui.Watch(func() uint64 { a.revision.Get(); return o.version }, func(_, _ uint64) {
		if slices.ContainsFunc(o.items, func(it baidu.Offline) bool { return it.Status == 1 }) {
			ui.OnCleanup(c.After(max(0, 3*time.Second-time.Since(o.polled)), a.loadOffline))
		}
	})
	ui.Column().Style(s.Grow(1)).Children(func() {
		ui.DynamicOn(func() uint64 { a.revision.Get(); return o.version }, func(_ uint64) {
			switch {
			case !o.loaded && o.err != "":
				emptyState(t, p, "triangle-alert", "无法读取离线任务", o.err, a.loadOffline)
			case !o.loaded:
				skeletonRows(t, p)
			case len(o.items) == 0:
				emptyState(t, p, "cloud-download", "没有离线下载", "把 HTTP 或磁力链接交给网盘，它会替你下载", nil)
			default:
				ui.List(o.items, func(it baidu.Offline) int64 { return it.ID }, func(it baidu.Offline, index ui.ListRow) {
					i := index.Index()
					row := stripe(ui.Row().Key(it.ID).Style(s.MinHeight(48), s.Padding(8, 10), s.Gap(10), s.Align(s.Center)), p, i)
					f := baidu.File{Name: it.Name, Path: it.SavePath + "/" + it.Name}
					row.Children(func() {
						a.fileIcon(t, p, &f, 28)
						ui.Column().Style(s.Grow(1), s.Shrink(1), s.Gap(4)).Children(func() {
							wholeOnHover(ui.Text(it.Name).Style(s.SingleLine(true)), it.Name)
							if it.Status == 1 {
								frac := float32(0)
								if it.Size > 0 {
									frac = float32(float64(it.Done) / float64(it.Size))
								}
								ui.Box().Style(s.Height(5), s.Radius(3), s.Background(p.Control), s.Overflow(s.Clip)).Children(func() {
									bar := ui.Box().Style(s.Height(5), s.Radius(3), s.Background(t.Accent))
									bar.Style(s.Width(s.Percent(frac*100)), ui.Animate(&ui.Transition{Animation: motionPanel, Width: true}))
								})
							}
							detail := it.StatusText() + " · " + humanSize(it.Size) + " · 保存到 " + dirLabel(it.SavePath)
							figure(detail).Style(s.FontSize(11), s.TextColor(t.TextMuted))
						})
						switch it.Status {
						case 0:
							iconButton(t, p, "folder-open", "在网盘中显示").OnClick(func() {
								a.router.Push(filesRoute(it.SavePath))
							})
						case 1:
							iconButton(t, p, "circle-x", "取消").OnClick(func() {
								a.offlineAct(it, false)
							})
						}
						iconButton(t, p, "x", "删除记录").OnClick(func() {
							a.offlineAct(it, true)
						})
					})
				}).Style(s.Grow(1), s.Padding(4, 10, 20))
			}
		})
	})
}

func (a *App) offlineAct(it baidu.Offline, del bool) {
	c := a.sess.client
	go func() {
		var err error
		if del {
			err = c.DeleteOffline(context.Background(), it.ID)
		} else {
			err = c.CancelOffline(context.Background(), it.ID)
		}
		a.update(func() {
			if err != nil {
				a.toast(err.Error(), "error")
				return
			}
			a.loadOffline()
		})
	}()
}

// offlineDialog adds an offline download.
func (a *App) offlineDialog(t *ui.Theme, p *palette) {
	o := &a.offline
	dialogTitle(t, "新建离线下载", "网盘会在云端下载，完成后出现在目标文件夹")
	url := ui.NewSignal(o.url)
	ui.TextArea(url).OnChange(func() { o.url = url.Peek() }).Lines(2, 4).Placeholder("https://… 或 magnet:?xt=…").AutoFocus().Style(s.Font("monospace"), s.FontSize(12)).Label("链接")
	ui.Text("保存到").Style(s.TextColor(t.TextMuted), s.FontSize(t.Rem(0.9)))
	a.folderChooser(t, p, &o.picker, 170, nil)
	a.dialogButtons(t, p, "开始下载", func() bool {
		src := strings.TrimSpace(url.Get())
		return !strings.HasPrefix(src, "magnet:") && !strings.Contains(src, "://")
	}, func() {
		src := strings.TrimSpace(url.Peek())
		dir := o.picker.dir
		a.run(func(ctx context.Context, c *baidu.Client) error {
			return c.AddOffline(ctx, src, dir)
		}, nil, "已添加离线任务", func() {
			o.url = ""
			a.loadOffline()
		})
	})
}

// offlineToolbar is the title bar's controls on the offline page.
func (a *App) offlineToolbar(t *ui.Theme, p *palette) {
	a.refreshButton(t, p, func() bool { return a.offline.loading }, a.loadOffline)
	pill(t, p, "plus", "新建任务", true).OnClick(func() {
		a.ask(dlgOffline, "/", nil)
		a.offline.picker = picker{dir: "/"}
	})
}
