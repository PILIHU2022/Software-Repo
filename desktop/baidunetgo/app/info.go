package app

import (
	"path"
	"strconv"
	"strings"
	"time"

	"github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
)

// showInfo opens the details of files, as Finder's Get Info: a folder's
// listing is read for what it holds.
func (a *App) showInfo(dir string, files []baidu.File) {
	if len(files) == 0 {
		return
	}
	a.ask(dlgInfo, dir, files)
	if len(files) == 1 && files[0].IsDir {
		a.listingFor(files[0].Path)
	}
}

// infoDialog shows what the netdisk knows of the files in the dialog: of
// one, its kind, size, place, times and checksum; of several, how many and
// how large.
func (a *App) infoDialog(t *ui.Theme, p *palette) {
	files := a.dlg.files
	a.infoDetails(t, p, files)
	ui.Row().Style(style.Gap(8), style.Justify(style.End), style.MarginTop(4)).Children(func() {
		if len(files) == 1 {
			pill(t, p, "copy", "复制路径", false).OnClick(func() { a.copy(files[0].Path, "已复制路径"); a.refresh() })
		}
		pill(t, p, "", "完成", true).AutoFocus().OnClick(a.cancelDialog)
	})
}

func (a *App) infoDetails(t *ui.Theme, p *palette, files []baidu.File) {
	if len(files) == 0 {
		return
	}
	one := len(files) == 1
	f := files[0]
	ui.Row().Style(style.Gap(12), style.Align(style.Center)).Children(func() {
		ui.Box().Style(style.Width(48), style.Height(48), style.Align(style.Center), style.Justify(style.Center), style.NoShrink(true)).Children(func() {
			if one {
				a.fileIcon(t, p, &f, 48)
			} else {
				ui.Icon(icon("layers")).Style(style.FontSize(36), style.TextColor(t.TextMuted))
			}
		})
		ui.Column().Style(style.Grow(1), style.Shrink(1), style.Gap(3)).Children(func() {
			title := itoa(len(files)) + " 项"
			kind := countKinds(files)
			if one {
				title, kind = f.Name, kindLabel(&f)
			}
			ui.Text(title).Style(style.FontSize(15), style.BreakAll(true), style.FontWeight(600)).Selectable()
			ui.Text(kind).Style(style.TextColor(t.TextMuted), style.SingleLine(true))
		})
	})
	ui.Column().Style(style.Padding(4, 12), style.Radius(10), style.Background(p.Group)).Dividers(style.Rule{Width: 1, Color: p.Hairline}).Children(func() {
		row := func(label, value string) {
			ui.Row().Style(style.Padding(7, 0), style.Gap(12), style.Align(style.Start)).Children(func() {
				ui.Text(label).Style(style.Width(64), style.NoShrink(true), style.TextColor(t.TextMuted))
				ui.Text(value).Style(style.Grow(1), style.Shrink(1), style.BreakAll(label == "MD5" || label == "位置"), style.FontFeatures("tnum")).Selectable()
			})
		}
		switch {
		case one && f.IsDir:
			ui.DynamicOn(func() string { a.revision.Get(); return a.folderHolds(f.Path) }, func(contents string) { row("包含", contents) })
		case one:
			row("大小", exactSize(f.Size))
		default:
			var size int64
			for _, f := range files {
				size += f.Size
			}
			row("大小", exactSize(size)+map[bool]string{true: "（不含文件夹）", false: ""}[strings.Contains(countKinds(files), "文件夹")])
		}
		row("位置", dirPathLabel(path.Dir(f.Path)))
		if one {
			if f.Ctime > 0 {
				row("创建时间", fullTime(f.Ctime))
			}
			if f.Mtime > 0 {
				row("修改时间", fullTime(f.Mtime))
			}
			if !f.IsDir && f.MD5 != "" {
				row("MD5", f.MD5)
			}
		}
	})
}

// folderHolds says what a folder holds, from its listing.
func (a *App) folderHolds(dir string) string {
	l := a.listingFor(dir)
	switch {
	case !l.loaded && l.err != "":
		return "无法读取：" + l.err
	case !l.loaded:
		return "正在读取…"
	case len(l.files) == 0:
		return "空文件夹"
	}
	s := itoa(len(l.files)) + " 项"
	var size int64
	files := 0
	for _, f := range l.files {
		if !f.IsDir {
			files++
			size += f.Size
		}
	}
	if files > 0 {
		s += "，其中 " + itoa(files) + " 个文件共 " + humanSize(size)
	}
	return s
}

// countKinds counts the folders and files of a choice.
func countKinds(files []baidu.File) string {
	dirs := 0
	for _, f := range files {
		if f.IsDir {
			dirs++
		}
	}
	var s []string
	if dirs > 0 {
		s = append(s, itoa(dirs)+" 个文件夹")
	}
	if n := len(files) - dirs; n > 0 {
		s = append(s, itoa(n)+" 个文件")
	}
	return strings.Join(s, "，")
}

// exactSize is a size both short and in bytes, as Finder's info shows it.
func exactSize(n int64) string {
	if n < 1000 {
		return itoa(int(n)) + " 字节"
	}
	return humanSize(n) + "（" + groupDigits(n) + " 字节）"
}

// groupDigits writes n with a comma every three digits.
func groupDigits(n int64) string {
	s := strconv.FormatInt(n, 10)
	var b strings.Builder
	for i, r := range s {
		if i > 0 && (len(s)-i)%3 == 0 {
			b.WriteByte(',')
		}
		b.WriteRune(r)
	}
	return b.String()
}

// dirPathLabel is a folder's path as the browser names it: under 我的文件.
func dirPathLabel(dir string) string {
	if dir == "/" {
		return "我的文件"
	}
	return "我的文件" + dir
}

func fullTime(unix int64) string {
	return time.Unix(unix, 0).Format("2006年1月2日 15:04:05")
}
