package app

import (
	"context"
	"path"
	"strings"

	s "github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
)

// picker chooses a folder of the netdisk, as the destination of a move or
// a copy.
type picker struct {
	dir     string
	folders map[string][]baidu.File
	loading map[string]bool
}

// pickerFolders returns the folders in dir, loading them the first time.
func (a *App) pickerFolders(pk *picker, dir string) ([]baidu.File, bool) {
	if pk.folders == nil {
		pk.folders, pk.loading = map[string][]baidu.File{}, map[string]bool{}
	}
	if fs, ok := pk.folders[dir]; ok {
		return fs, true
	}
	if l := a.listings[dir]; l != nil && l.loaded {
		var fs []baidu.File
		for _, f := range l.files {
			if f.IsDir {
				fs = append(fs, f)
			}
		}
		pk.folders[dir] = fs
		return fs, true
	}
	if !pk.loading[dir] && a.sess != nil {
		pk.loading[dir] = true
		folders, loading := pk.folders, pk.loading
		c := a.sess.client
		go func() {
			files, err := c.List(context.Background(), dir, baidu.Order{By: "name"})
			a.update(func() {
				loading[dir] = false
				var fs []baidu.File
				if err == nil {
					for _, f := range files {
						if f.IsDir {
							fs = append(fs, f)
						}
					}
					sortFiles(fs, baidu.Order{By: "name"})
				}
				folders[dir] = fs
			})
		}()
	}
	return nil, false
}

func (a *App) pickerDialog(t *ui.Theme, p *palette) {
	d := &a.dlg
	pk := &d.picker
	verb := "移动"
	if d.kind == dlgCopy {
		verb = "复制"
	}
	dialogTitle(t, verb+countLabel(d.files)+"到…", "")
	moving := map[string]bool{}
	for _, f := range d.files {
		moving[f.Path] = true
	}
	a.folderChooser(t, p, pk, 260, moving)
	// A folder cannot go into itself, nor stay where it is when moved.
	a.dialogButtons(t, p, verb+"到这里", func() bool {
		a.revision.Get()
		for _, f := range d.files {
			if pk.dir == f.Path || strings.HasPrefix(pk.dir, f.Path+"/") || (d.kind == dlgMove && path.Dir(f.Path) == pk.dir) {
				return true
			}
		}
		return false
	}, func() {
		a.moveOrCopy(d.kind, d.files, d.dir, pk.dir)
	})
}

// moveOrCopy moves or copies files from one folder into another, asking
// first what to do with names it has already.
func (a *App) moveOrCopy(kind dialogKind, files []baidu.File, from, to string) {
	verb := "移动"
	if kind == dlgCopy {
		verb = "复制"
	}
	names := make([]string, len(files))
	for i, f := range files {
		names[i] = f.Name
	}
	a.dlg.busy, a.dlg.err = true, ""
	a.refresh()
	a.place(verb, to, names, paths(files), func(pl placement) {
		var srcs, dests []string
		for i, f := range files {
			if pl.names[i] != "" {
				srcs, dests = append(srcs, f.Path), append(dests, pl.names[i])
			}
		}
		if l := a.listings[from]; l != nil {
			l.sel.Clear()
		}
		if len(srcs) == 0 {
			a.dlg.busy, a.dlg.open = false, false
			return
		}
		replaced := paths(pl.replaced)
		op := func(ctx context.Context, c *baidu.Client) error {
			if err := c.Delete(ctx, replaced); err != nil {
				return err
			}
			if kind == dlgCopy {
				return c.CopyAs(ctx, srcs, dests, to)
			}
			return c.MoveAs(ctx, srcs, dests, to)
		}
		if len(replaced) > 0 {
			a.recycleDirty = true
		}
		a.run(op, []string{from, to}, "已"+verb+"到「"+dirLabel(to)+"」", nil)
	})
}

// folderChooser lets the user go through the netdisk's folders to choose
// one, pk.dir; skip names folders that cannot be chosen.
func (a *App) folderChooser(t *ui.Theme, p *palette, pk *picker, height float32, skip map[string]bool) {
	type location struct {
		dir   string
		ready bool
	}
	ui.DynamicOn(func() location {
		a.revision.Get()
		_, ready := pk.folders[pk.dir]
		return location{pk.dir, ready}
	}, func(_ location) {
		ui.Row().Style(s.Gap(4), s.Align(s.Center)).Children(func() {
			up := iconButton(t, p, "arrow-left", "上一级").Disabled(pk.dir == "/")
			up.OnClick(func() {
				pk.dir = path.Dir(pk.dir)
				a.refresh()
			})
			ui.Icon(icon("folder")).Style(s.FontSize(16), s.TextColor(p.Folder))
			ui.Text(dirLabel(pk.dir)).Style(s.FontWeight(600), s.SingleLine(true)).ContentTransition(ui.ContentTransition{})
		})
		box := ui.Column().Style(s.Height(height), s.Radius(10), s.BorderWidth(1), s.BorderColor(p.Hairline), s.Overflow(s.Clip))
		box.Children(func() {
			folders, ok := a.pickerFolders(pk, pk.dir)
			switch {
			case !ok:
				ui.Column().Style(s.Grow(1), s.Align(s.Center), s.Justify(s.Center)).Children(func() { ui.Spinner().Label("加载中") })
			case len(folders) == 0:
				ui.Column().Style(s.Grow(1), s.Align(s.Center), s.Justify(s.Center)).Children(func() {
					ui.Text("没有子文件夹").Style(s.TextColor(t.TextMuted))
				})
			default:
				ui.List(folders, func(f baidu.File) int64 { return f.FsID }, func(f baidu.File, _ ui.ListRow) {
					off := skip[f.Path]
					row := ui.ButtonBase().Key(f.Path).Label("打开 "+f.Name).Style(s.Height(40), s.Padding(0, 12, 0, 12), s.Gap(10), s.Justify(s.Start), s.Align(s.Center)).Disabled(off)
					if off {
						row.Style(ui.LiveOpacity(0.4))
					} else {
						row.Style(s.Hover(s.Background(p.Hover)))
					}
					row.Children(func() {
						ui.Icon(icon("folder")).Style(s.FontSize(17), s.TextColor(p.Folder))
						wholeOnHover(ui.Text(f.Name).Style(s.Grow(1), s.SingleLine(true)), f.Name)
						ui.Icon(icon("chevron-right")).Style(s.FontSize(14), s.TextColor(t.TextMuted))
					})
					row.OnClick(func() {
						pk.dir = f.Path
						a.refresh()
					})
				}).Style(s.Grow(1), s.Padding(4))
			}
		})
	})
}
