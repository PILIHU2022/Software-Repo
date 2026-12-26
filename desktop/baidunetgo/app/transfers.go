package app

import (
	"context"
	"os"
	"path"
	"path/filepath"
	"slices"
	"strings"
	"time"

	"github.com/egoist/mygo"
	"github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/transfer"
)

// transfersState is the transfers page.
type transfersState struct {
	tab   int // 0 going, 1 done
	tasks []transfer.Task
	gen   int // counts changes of tasks

	speeds  []float64 // the total speed each second, the latest last
	sampled time.Time // when speeds last took a sample
}

// startTransfers starts the queue of a session.
func (a *App) startTransfers() {
	state := ""
	if !a.fake && a.sess.user.UK != 0 {
		if dir, err := mygo.App.Path(mygo.PathUserData); err == nil {
			state = transferPath(dir, a.sess.user.UK)
		}
	}
	m := transfer.New(a.sess.client, baidu.Expired, state)
	cfg := a.transferConfig()
	m.Threads, m.Parallel, m.Upload, m.Block = cfg.Threads, cfg.Parallel, cfg.Upload, cfg.Block
	m.OnChange = func() {
		tasks := m.Tasks()
		a.update(func() {
			if a.xfer == m {
				a.transfers.tasks = tasks
				a.transfers.gen++
				a.showTransfers(tasks)
			}
		})
	}
	m.OnFinish = func(t transfer.Task) {
		a.update(func() {
			if a.xfer == m {
				a.finished(t)
			}
		})
	}
	m.OnSkip = func(dir string, err error) {
		a.update(func() {
			if a.xfer != m {
				return
			}
			a.toast("无法读取「"+path.Base(dir)+"」，其中的文件没有加入下载："+err.Error(), "error")
		})
	}
	a.xfer = m
	a.transfers.tasks = m.Tasks()
	a.holdTransfers()
}

func (a *App) stopTransfers() {
	if a.xfer != nil {
		a.xfer.Close()
		a.xfer = nil
	}
	a.transfers = transfersState{}
	a.gathers = nil
	a.showTransfers(nil)
}

// finished tells of a task that ended.
func (a *App) finished(t transfer.Task) {
	if t.Kind == transfer.Upload {
		a.reload(path.Dir(t.Remote))
	}
	if t.State == transfer.Failed {
		a.toast("「"+t.Name+"」传输失败："+t.Err, "error")
		return
	}
	// A click shows the file (Notification), so each has its own ID.
	verb, id := "下载", "file:"+t.Local
	if t.Kind == transfer.Upload {
		verb, id = "上传", "dir:"+path.Dir(t.Remote)
	}
	if a.win != nil && !a.win.IsFocused() {
		mygo.NewNotification(mygo.NotificationOptions{ID: id, Title: verb + "完成", Body: t.Name, Group: "transfers"}).Show()
	}
}

// download queues files to download.
func (a *App) download(files []baidu.File) {
	if a.xfer == nil || len(files) == 0 {
		return
	}
	a.xfer.AddDownloads(files, a.settings.downloadDir())
	defer a.refresh()
	a.pendingToasts = append(a.pendingToasts, ui.Toast{
		Title: "已加入下载：" + countLabel(files), Type: "success", Action: "查看", Timeout: briefToast,
		OnAction: func() { a.router.Push("/transfers") },
	})
}

// upload queues local files and folders to go into dir, asking first what
// to do with names it has already.
func (a *App) upload(locals []string, dir string) {
	if a.xfer == nil || len(locals) == 0 {
		return
	}
	names := make([]string, len(locals))
	for i, l := range locals {
		names[i] = filepath.Base(l)
	}
	a.place("上传", dir, names, nil, func(pl placement) {
		renamed := map[string]string{}
		var going []string
		for i, l := range locals {
			if pl.names[i] != "" {
				going = append(going, l)
				renamed[l] = pl.names[i]
			}
		}
		if len(pl.replaced) == 0 {
			if a.dlg.kind == dlgConflict {
				a.dlg.open = false
			}
			if len(going) > 0 {
				a.queueUploads(going, dir, renamed)
			}
			return
		}
		// What they replace goes to the recycle bin first, dissolving.
		a.run(func(ctx context.Context, c *baidu.Client) error { return c.Delete(ctx, paths(pl.replaced)) }, []string{dir}, "", func() {
			a.recycleDirty = true
			a.queueUploads(going, dir, renamed)
		})
		if l := a.listings[dir]; l != nil {
			ids := make([]int64, len(pl.replaced))
			for i, f := range pl.replaced {
				ids[i] = f.FsID
			}
			a.dissolve(l, ids)
		}
	})
}

func (a *App) queueUploads(locals []string, dir string, names map[string]string) {
	if a.xfer == nil {
		return
	}
	a.xfer.AddUploads(locals, dir, names)
	n := itoa(len(locals)) + " 项"
	if len(locals) == 1 {
		n = "「" + names[locals[0]] + "」"
	}
	defer a.refresh()
	a.pendingToasts = append(a.pendingToasts, ui.Toast{
		Title: "正在上传" + n + "到「" + dirLabel(dir) + "」", Type: "success", Action: "查看", Timeout: briefToast,
		OnAction: func() { a.router.Push("/transfers") },
	})
}

// pickUpload asks for files to upload into dir, which come into it from
// the box in the window that asked.
func (a *App) pickUpload(dir string, from ui.Rect) {
	win := a.win
	go func() {
		files, err := mygo.Dialog.Open(mygo.OpenDialogOptions{Parent: win, Title: "选择要上传的文件", ButtonLabel: "上传", Multiple: true})
		if err != nil || len(files) == 0 {
			return
		}
		a.update(func() {
			a.upload(files, dir)
			a.land(dir, files, from)
		})
	}()
}

// activeTransfers counts the tasks not finished.
func (a *App) activeTransfers() int {
	n := 0
	for _, t := range a.transfers.tasks {
		if t.State == transfer.Running || t.State == transfer.Queued {
			n++
		}
	}
	return n
}

// transferPulse returns how many tasks run and their speed together.
func (a *App) transferPulse() (int, float64) {
	n, speed := 0, 0.0
	for _, t := range a.transfers.tasks {
		if t.State == transfer.Running {
			n++
			speed += t.Speed
		}
	}
	return n, speed
}

// transferCounts counts the tasks running down and up, those queued, and
// adds up their speed.
func (a *App) transferCounts() (down, up, queued int, speed float64) {
	for _, task := range a.transfers.tasks {
		switch {
		case task.State == transfer.Queued:
			queued++
		case task.State != transfer.Running:
		case task.Kind == transfer.Download:
			down++
			speed += task.Speed
		default:
			up++
			speed += task.Speed
		}
	}
	return
}

// speedHistory is how many seconds of speed the transfers page draws.
const speedHistory = 120

// sampleSpeed notes the transfers' speed once a second while any runs,
// for the chart of the transfers page.
func (a *App) sampleSpeed(now time.Time) {
	n, speed := a.transferPulse()
	x := &a.transfers
	if n == 0 && len(x.speeds) == 0 {
		return
	}
	if now.Sub(x.sampled) >= time.Second {
		x.sampled = now
		x.speeds = append(x.speeds, speed)
		if len(x.speeds) > speedHistory {
			x.speeds = x.speeds[len(x.speeds)-speedHistory:]
		}
		if n == 0 && slices.Max(x.speeds) == 0 {
			x.speeds = nil // idle for the whole chart: start afresh next time
		}
	}

}

func (a *App) transfersPage(t *ui.Theme, p *palette) {
	x := &a.transfers
	// A row owns the same signal as its task changes. Progress changes
	// neither remount that row nor interrupt the list's move animations.
	type row struct {
		id   int64
		task *ui.Signal[transfer.Task]
	}
	rows := ui.NewSignalFunc([]row(nil), slices.Equal[[]row])
	ui.Watch(func() [2]int { a.revision.Get(); return [2]int{x.gen, x.tab} }, func(_, _ [2]int) {
		prev := make(map[int64]*ui.Signal[transfer.Task])
		for _, r := range rows.Peek() {
			prev[r.id] = r.task
		}
		var next []row
		for _, v := range x.tasks {
			if (v.State == transfer.Done) != (x.tab == 1) {
				continue
			}
			sig := prev[v.ID]
			if sig == nil {
				sig = ui.NewSignalFunc(v, func(x, y transfer.Task) bool {
					return x.State == y.State && x.Done == y.Done && x.Speed == y.Speed && x.Size == y.Size && x.Err == y.Err && x.Verifying == y.Verifying && x.RetryAt == y.RetryAt && x.Name == y.Name && x.Local == y.Local
				})
			} else {
				sig.Set(v)
			}
			next = append(next, row{v.ID, sig})
		}
		rows.Set(next)
	})
	type page struct {
		empty, reading bool
		tab            int
	}
	ui.DynamicOn(func() page {
		a.revision.Get()
		return page{len(rows.Get()) == 0, a.xfer != nil && a.xfer.Reading() > 0 && x.tab == 0, x.tab}
	}, func(v page) {
		reading := v.reading
		if v.empty && reading {
			ui.Column().Style(style.Grow(1), style.Align(style.Center), style.Justify(style.Center)).Children(func() { ui.Spinner().Label("正在读取文件夹") })
			return
		}
		if v.empty {
			if x.tab == 0 {
				emptyState(t, p, "arrow-up-down", "没有正在进行的传输", "下载或上传的文件会出现在这里", nil)
			} else {
				emptyState(t, p, "circle-check", "还没有完成的传输", "", nil)
			}
			return
		}
		ui.Column().Style(style.Grow(1)).Children(func() {
			if x.tab == 0 {
				a.speedCard(t, p)
			}
			if reading {
				ui.Row().Style(style.Gap(8), style.Padding(0, 20, 0, 20), style.Align(style.Center)).Children(func() {
					ui.Spinner()
					ui.Text("正在读取文件夹，其中的文件会陆续加入").Style(style.FontSize(12), style.TextColor(t.TextMuted))
				})
			}
			ui.List(rows, func(r row) int64 { return r.id }, func(r row, _ ui.ListRow) { a.transferRow(t, p, r.task) }).MoveAnimation(motionPanel).OnActivate(func(r row) {
				task := r.task.Peek()
				if task.State == transfer.Done && task.Kind == transfer.Download {
					mygo.Shell.OpenPath(task.Local)
				}
			}).Style(style.Grow(1), style.Padding(4, 10, 20, 10))
		})
	})
}

// Run the sampler for the lifetime of the shell, including while the
// transfer page is hidden. The clock stops once all samples are idle.
func (a *App) sampleTransfers() {
	c := ui.Current()
	ui.DynamicOn(func() bool { a.revision.Get(); n, _ := a.transferPulse(); return n > 0 || len(a.transfers.speeds) > 0 }, func(active bool) {
		if !active {
			return
		}
		var cancel func()
		var tick func()
		tick = func() {
			a.sampleSpeed(c.Now())
			if len(a.transfers.speeds) > 0 {
				cancel = c.After(time.Second, tick)
			}
			a.refresh()
		}
		tick()
		ui.OnCleanup(func() {
			if cancel != nil {
				cancel()
			}
		})
	})
}

// speedCard is what the transfers do together, as Pulse's power card: the
// speed in large figures, the tasks and connections beside it, and the
// last two minutes of speed in dots.
func (a *App) speedCard(t *ui.Theme, p *palette) {
	type stats struct {
		down, up, queued int
		speed            float64
	}
	totals := ui.NewMemo(func() stats { a.revision.Get(); d, u, q, s := a.transferCounts(); return stats{d, u, q, s} })
	cfg := a.transferConfig()
	green := navItems[1].tile
	group(p).Style(style.Margin(4, 20, 8, 20), style.Padding(16, 18), style.Gap(12), popIn).Children(func() {
		ui.Row().Style(style.Gap(36), style.Align(style.End)).Children(func() {
			ui.Column().Style(style.Gap(2)).Children(func() {
				ui.Text("当前速度").Style(style.FontSize(12), style.TextColor(t.TextMuted))
				ui.Row().Style(style.Gap(5), style.Align(style.Baseline)).Children(func() {
					parts := ui.NewMemo(func() [2]string {
						if speed := totals.Get().speed; speed > 0 {
							n, unit, _ := strings.Cut(humanSpeed(speed), " ")
							return [2]string{n, unit}
						}
						return [2]string{"0", "B/s"}
					})
					ui.Text(func() string { return parts.Get()[0] }).Style(style.FontSize(36), style.FontWeight(700), style.FontFeatures("tnum")).ContentTransition(ui.ContentTransition{Numeric: true})
					ui.Text(func() string { return parts.Get()[1] }).Style(style.FontSize(16), style.FontWeight(600), style.TextColor(t.TextMuted))
				})
			})
			stat := func(label string, value func() string) {
				ui.Column().Style(style.Gap(2), style.PaddingBottom(6)).Children(func() {
					ui.Text(label).Style(style.FontSize(12), style.TextColor(t.TextMuted))
					ui.Text(value).Style(style.FontWeight(600), style.FontFeatures("tnum")).ContentTransition(ui.ContentTransition{Numeric: true})
				})
			}
			stat("下载", func() string { return itoa(totals.Get().down) })
			stat("上传", func() string { return itoa(totals.Get().up) })
			stat("排队", func() string { return itoa(totals.Get().queued) })
			stat("连接", func() string { return itoa(cfg.Threads) + " × " + itoa(cfg.Parallel) })
		})
		chart := ui.Box().Style(style.Height(64), style.Width(style.Fill), style.Radius(8), style.Background(green.Alpha(0.07))).Draw(func(pt *ui.Painter, r ui.Rect) {
			dotChart(pt, ui.Rect{X: r.X + 10, Y: r.Y + 8, W: r.W - 20, H: r.H - 16}, a.transfers.speeds, green)
		})
		sample := ui.NewMemo(func() time.Time { a.revision.Get(); return a.transfers.sampled })
		ui.Effect(func() { sample.Get(); chart.Repaint() })
		pointerTip(chart, func(f float32) string {
			sample.Get()
			values := a.transfers.speeds
			width := chart.Size().Get().Width
			f = clamp((f*width-10)/max(1, width-20), 0, 1)
			ago := int((1-f)*(speedHistory-1) + 0.5)
			if ago >= len(values) {
				return ""
			}
			label := "现在"
			if ago > 0 {
				label = itoa(ago) + " 秒前"
			}
			return label + " · " + humanSpeed(values[len(values)-1-ago])
		})
		ui.Row().Style(style.Margin(-6, 10, 0, 10)).Style(style.FontSize(10), style.TextColor(p.Faint)).Children(func() {
			ui.Text("2 分钟前")
			ui.Spacer()
			ui.Text("1 分钟前")
			ui.Spacer()
			ui.Text("现在")
		})
	})
}

// dotChart draws values as columns of dots, the latest at the right, each
// as tall as its share of the largest, on a grid of faint dots.
func dotChart(pt *ui.Painter, r ui.Rect, values []float64, color style.Color) {
	const d, step = 3.5, 6
	cols, rows := int((r.W+step-d)/step), int((r.H+step-d)/step)
	if cols <= 0 || rows <= 0 {
		return
	}
	x0 := r.X + r.W - float32(cols-1)*step - d
	top := 0.0
	for _, v := range values {
		top = max(top, v)
	}
	faint := color.Alpha(0.18)
	for col := range cols {
		i := len(values) - 1 - int(float64(cols-1-col)*(speedHistory-1)/float64(max(1, cols-1))+0.5)
		lit := 0
		if i >= 0 && top > 0 && values[i] > 0 {
			lit = max(1, int(values[i]/top*float64(rows)+0.5))
		}
		for row := range rows {
			c := faint
			if rows-row <= lit {
				c = color
			}
			pt.Fill(ui.Rect{X: x0 + float32(col)*step, Y: r.Y + float32(row)*step, W: d, H: d}, c, d/2)
		}
	}
}

// transferRow is one task, as the rows of Pulse's lists of apps: its name
// and how it goes on a line, a slim bar of its progress under them.
func (a *App) transferRow(t *ui.Theme, p *palette, current *ui.Signal[transfer.Task]) {
	ui.DynamicOn(func() transfer.State { return current.Get().State }, func(_ transfer.State) {
		task := current.Peek()
		col := ui.Column().Key(task.ID).Style(style.Padding(8, 10), style.Gap(6), style.Radius(8))
		col.Style(style.Hover(style.Background(p.Hover)))
		f := baidu.File{Name: task.Name, Path: task.Remote}
		col.Children(func() {
			ui.Row().Style(style.Gap(8), style.Align(style.Center)).Children(func() {
				a.fileIcon(t, p, &f, 18)
				wholeOnHover(ui.Text(task.Name).Style(style.SingleLine(true), style.Shrink(1)), task.Name)
				arrow, color := "↓", t.Accent
				if task.Kind == transfer.Upload {
					arrow, color = "↑", t.Success
				}
				if task.State != transfer.Running {
					color = p.Faint
				}
				ui.Text(arrow).Style(style.FontSize(12), style.FontWeight(700), style.TextColor(color))
				ui.Spacer()
				detail := ui.Text(func() string { return transferDetail(current.Get()) }).Style(style.FontFeatures("tnum"), style.FontSize(12), style.TextColor(t.TextMuted), style.Shrink(1))
				if task.State == transfer.Failed {
					detail.Style(style.TextColor(t.Danger))
				} else if task.State == transfer.Queued && task.Retries > 0 {
					detail.Style(style.TextColor(t.Warning))
				}
				ui.Row().Style(style.Gap(0)).Children(func() { a.transferActions(t, p, task) })
			})
			if task.State != transfer.Done {
				frac := ui.NewMemo(func() float32 {
					v := current.Get()
					if v.Size <= 0 {
						return 0
					}
					return clamp(float32(float64(v.Done)/float64(v.Size)), 0, 1)
				})
				fill := t.Accent
				switch task.State {
				case transfer.Paused, transfer.Queued:
					fill = p.Faint
				case transfer.Failed:
					fill = t.Danger
				}
				if task.Kind == transfer.Upload && task.State == transfer.Running {
					fill = t.Success
				}
				ui.Row().Style(style.Gap(10), style.Align(style.Center), style.PaddingStart(26)).Children(func() {
					bar := ui.Box().Style(style.Grow(1), style.Height(5), style.Radius(3), style.Background(p.Control))
					shown := ui.AnimateTo(frac.Get, motionPanel)
					ui.Effect(func() { shown.Get(); bar.Repaint() })
					bar.Draw(func(pt *ui.Painter, r ui.Rect) {
						if w := r.W * shown.Peek(); w > 0 {
							pt.Fill(ui.Rect{X: r.X, Y: r.Y, W: max(w, r.H), H: r.H}, fill, r.H/2)
						}
					})
					ui.Text(func() string { return itoa(int(frac.Get()*100)) + "%" }).Style(style.FontFeatures("tnum"), style.Width(34), style.FontSize(11), style.TextAlign(style.End), style.TextColor(t.TextMuted))
				})
			}
		})
	})
}

func transferDetail(task transfer.Task) string {
	sizes := humanSize(task.Done) + " / " + humanSize(task.Size)
	switch task.State {
	case transfer.Queued:
		if task.Retries > 0 {
			return "稍后重试（" + itoa(task.Retries) + "/5）：" + task.Err
		}
		return "等待中 · " + sizes
	case transfer.Paused:
		return "已暂停 · " + sizes
	case transfer.Failed:
		return "失败：" + task.Err
	case transfer.Done:
		where := task.Local
		if task.Kind == transfer.Upload {
			where = task.Remote
		}
		return humanSize(task.Size) + " · " + where
	}
	if task.Verifying {
		return "正在校验 · " + humanSize(task.Size)
	}
	s := sizes + " · " + humanSpeed(task.Speed)
	if task.Speed > 0 && task.Size > task.Done {
		s += " · 剩余 " + humanDuration(time.Duration(float64(task.Size-task.Done)/task.Speed)*time.Second)
	}
	return s
}

func humanDuration(d time.Duration) string {
	switch {
	case d < time.Minute:
		return itoa(int(d.Seconds())) + " 秒"
	case d < time.Hour:
		return itoa(int(d.Minutes())) + " 分钟"
	}
	return itoa(int(d.Hours())) + " 小时 " + itoa(int(d.Minutes())%60) + " 分"
}

func (a *App) transferActions(t *ui.Theme, p *palette, task transfer.Task) {
	m := a.xfer
	if m == nil {
		return
	}
	switch task.State {
	case transfer.Running, transfer.Queued:
		iconButton(t, p, "pause", "暂停").OnClick(func() {
			m.Pause(task.ID)
		})
	case transfer.Paused, transfer.Failed:
		iconButton(t, p, "play", "继续").OnClick(func() {
			m.Resume(task.ID)
		})
	case transfer.Done:
		if task.Kind == transfer.Download {
			iconButton(t, p, "external-link", "打开").OnClick(func() {
				mygo.Shell.OpenPath(task.Local)
			})
			iconButton(t, p, "folder-open", "在文件夹中显示").OnClick(func() {
				mygo.Shell.ShowItemInFolder(task.Local)
			})
		} else {
			iconButton(t, p, "folder-open", "在网盘中显示").OnClick(func() { a.router.Push(filesRoute(path.Dir(task.Remote))) })
		}
	}
	label := "取消"
	if task.State == transfer.Done {
		label = "移除记录"
	}
	iconButton(t, p, "x", label).OnClick(func() {
		m.Remove(task.ID)
	})
}

// transfersToolbar is the title bar's controls on the transfers page.
func (a *App) transfersToolbar(t *ui.Theme, p *palette) {
	m := a.xfer
	if m == nil {
		return
	}
	tab := ui.NewSignal(a.transfers.tab)
	ui.Watch(tab.Get, func(i, _ int) {
		if a.transfers.tab != i {
			a.transfers.tab = i
			a.refresh()
		}
	})
	type counts struct{ stopped, going, done int }
	ui.DynamicOn(func() counts {
		a.revision.Get()
		stopped, going, done := 0, 0, 0
		for _, task := range a.transfers.tasks {
			if task.State == transfer.Paused || task.State == transfer.Failed {
				stopped++
			}
			if task.State == transfer.Done {
				done++
			} else {
				going++
			}
		}
		return counts{stopped, going, done}
	}, func(n counts) {
		stopped, going, done := n.stopped, n.going, n.done
		tabs := choice(t, p, tab, a.compact, "进行中 "+itoa(going), "已完成 "+itoa(done)).Label("传输")
		if !a.compact {
			tabs.Style(style.Width(190))
		}
		if a.activeTransfers() > 0 {
			pill(t, p, "", "全部暂停", false).OnClick(func() {
				m.PauseAll()
			})
		} else if stopped > 0 {
			pill(t, p, "", "全部开始", false).OnClick(m.ResumeAll)
		}
		ui.Show(func() bool { return tab.Get() == 1 && done > 0 }, func() { toolButton(t, p, "trash-2", "清除已完成").OnClick(m.ClearFinished) })
	})
	toolButton(t, p, "folder-open", "打开下载文件夹").OnClick(func() {
		dir := a.settings.downloadDir()
		os.MkdirAll(dir, 0o755)
		mygo.Shell.OpenPath(dir)
	})
}
