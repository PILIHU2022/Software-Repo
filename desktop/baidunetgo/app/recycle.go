package app

import (
	"context"
	"path"
	"slices"

	s "github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
)

// recycleState is the recycle bin page.
type recycleState struct {
	items   []baidu.Recycled
	loaded  bool
	loading bool
	err     string
	version uint64           // changes only when the server response changes
	confirm *ui.Signal[bool] // asking to empty it
	busy    map[int64]bool
}

func (a *App) loadRecycle() {
	r := &a.recycle
	if a.sess == nil || r.loading {
		return
	}
	r.loading, r.err = true, ""
	c := a.sess.client
	go func() {
		items, err := c.RecycleList(context.Background())
		a.update(func() {
			r.version++
			r.loading = false
			if err != nil {
				r.err = err.Error()
				return
			}
			r.items, r.loaded = items, true
		})
	}()
}

func (a *App) recyclePage(t *ui.Theme, p *palette) {
	c := ui.Current()
	r := &a.recycle
	if (!r.loaded || a.recycleDirty) && !r.loading {
		a.recycleDirty = false
		a.loadRecycle()
	}
	if r.busy == nil {
		r.busy = map[int64]bool{}
	}
	ui.Column().Style(s.Grow(1)).Children(func() {
		ui.DynamicOn(func() uint64 { a.revision.Get(); return r.version }, func(_ uint64) {
			switch {
			case !r.loaded && r.err != "":
				emptyState(t, p, "triangle-alert", "无法读取回收站", r.err, a.loadRecycle)
			case !r.loaded:
				skeletonRows(t, p)
			case len(r.items) == 0:
				emptyState(t, p, "trash-2", "回收站是空的", "删除的文件会在这里保留一段时间", nil)
			default:
				now := c.Now()
				ui.List(r.items, func(it baidu.Recycled) int64 { return it.FsID }, func(it baidu.Recycled, index ui.ListRow) {
					i := index.Index()
					row := stripe(ui.Row().Key(it.FsID).Style(s.Height(44), s.Padding(0, 10, 0, 10), s.Gap(10), s.Align(s.Center)), p, i)
					row.Children(func() {
						a.fileIcon(t, p, &it.File, 28)
						ui.Column().Style(s.Grow(1), s.Shrink(1), s.Gap(1)).Children(func() {
							wholeOnHover(ui.Text(it.Name).Style(s.SingleLine(true)), it.Name)
							ui.Text("原位置："+dirLabel(path.Dir(it.Path))+" · "+humanTime(it.Mtime, now)).
								Style(s.FontSize(11), s.TextColor(t.TextMuted), s.SingleLine(true))
						})
						days := itoa(it.LeftDays) + " 天后清除"
						if it.LeftDays <= 3 {
							chip(days, t.Warning)
						} else {
							figure(days).Style(s.FontSize(12), s.TextColor(t.TextMuted))
						}
						ui.Show(func() bool { a.revision.Get(); return r.busy[it.FsID] }, func() { ui.Spinner().Label("处理中") }, func() {
							iconButton(t, p, "rotate-ccw", "还原").OnClick(func() {
								a.recycleAct(it, false)
							})
							del := iconButton(t, p, "x", "彻底删除")
							del.Style(s.Hover(s.TextColor(t.Danger)))
							del.OnClick(func() {
								a.recycleAct(it, true)
							})
						})
					})
				}).Style(s.Grow(1), s.Padding(4, 10, 20))
			}
		})
	})
	if r.confirm == nil {
		r.confirm = ui.NewSignal(false)
	}
	ui.Dialog(r.confirm, func(_ ui.Element) {
		dialogTitle(t, "清空回收站？", "")
		ui.Text("其中的 " + itoa(len(r.items)) + " 项会被彻底删除，无法恢复。").Style(s.TextColor(t.TextMuted))
		ui.Row().Style(s.Gap(8), s.Justify(s.End)).Children(func() {
			pill(t, p, "", "取消", false).OnClick(func() {
				r.confirm.Set(false)
			})
			b := pill(t, p, "", "清空", true).Style(s.Background(t.Danger))
			b.OnClick(func() {
				r.confirm.Set(false)
				a.emptyRecycle()
			})
		})
	})
}

// recycleAct restores an item, or deletes it for good.
func (a *App) recycleAct(it baidu.Recycled, purge bool) {
	r := &a.recycle
	r.busy[it.FsID] = true
	a.refresh()
	c := a.sess.client
	go func() {
		var err error
		if purge {
			err = c.Purge(context.Background(), []int64{it.FsID})
		} else {
			err = c.Restore(context.Background(), []int64{it.FsID})
		}
		a.update(func() {
			delete(r.busy, it.FsID)
			if err != nil {
				a.toast(err.Error(), "error")
				return
			}
			r.version++
			r.items = slices.DeleteFunc(r.items, func(x baidu.Recycled) bool { return x.FsID == it.FsID })
			if purge {
				a.toast("已彻底删除「"+it.Name+"」", "success")
			} else {
				a.toast("已还原「"+it.Name+"」", "success")
				a.reload(path.Dir(it.Path))
			}
		})
	}()
}

func (a *App) emptyRecycle() {
	r := &a.recycle
	c := a.sess.client
	go func() {
		err := c.EmptyRecycle(context.Background())
		a.update(func() {
			if err != nil {
				a.toast(err.Error(), "error")
				return
			}
			r.version++
			r.items = nil
			a.toast("回收站已清空", "success")
		})
	}()
}

// recycleToolbar is the title bar's controls on the recycle bin.
func (a *App) recycleToolbar(t *ui.Theme, p *palette) {
	a.refreshButton(t, p, func() bool { return a.recycle.loading }, a.loadRecycle)
	ui.Show(func() bool { a.revision.Get(); return len(a.recycle.items) > 0 }, func() {
		pill(t, p, "trash-2", "清空回收站", false).OnClick(func() {
			a.recycle.confirm.Set(true)
		})
	})
}
