package app

import (
	"cmp"
	"context"
	"net/url"
	"path"
	"slices"
	"strings"
	"unicode/utf8"

	"github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
)

// searchState is the results of the last search.
type searchState struct {
	query   string
	in      string // the folder searched, "/" for the whole netdisk
	results []baidu.File
	more    bool // there were more results than it read
	loading bool
	err     string
	serial  uint64
}

// search starts in the current folder or keeps the scope of the current search.
func (a *App) search(q string) {
	if q == "" {
		return
	}
	a.rememberSearch(q)
	v := url.Values{"q": {q}}
	if dir := a.currentDir(); dir != "" && dir != "/" {
		v.Set("from", dir)
		v.Set("in", dir)
	} else if a.router.Path() == "/search" {
		for _, k := range []string{"from", "in"} {
			if x := a.router.Query(k); x != "" {
				v.Set(k, x)
			}
		}
	}
	a.found.query = "" // searched again, even for the same words
	a.router.Push("/search?" + v.Encode())
	a.refresh()
}

func (a *App) searchPage(t *ui.Theme, p *palette) {
	type params struct{ q, from, in string }
	ui.DynamicOn(func() params {
		if a.router.Path() != "/search" {
			return params{}
		}
		return params{a.router.Query("q"), a.router.Query("from"), a.router.Query("in")}
	}, func(v params) {
		if v.q != "" {
			a.searchResults(t, p, v.q, v.from, v.in)
		}
	})
}
func (a *App) searchResults(t *ui.Theme, p *palette, q, from, in string) {
	c := ui.Current()
	s := &a.found
	if in == "" {
		in = "/"
	}
	if (s.query != q || s.in != in) && a.sess != nil {
		s.query, s.in, s.results, s.more, s.loading, s.err = q, in, nil, false, true, ""
		s.serial++
		id, session := s.serial, a.sess
		client := session.client
		go func() {
			res, more, err := client.Search(context.Background(), in, q)
			a.update(func() {
				if s.serial != id || session != a.sess || s.query != q || s.in != in {
					return
				}
				s.loading = false
				if err != nil {
					s.err = err.Error()
					return
				}
				sortFiles(res, baidu.Order{By: "name"})
				s.results, s.more = res, more
			})
		}()
	}
	if from != "" {
		initial := 0
		if in != "/" {
			initial = 1
		}
		scope := ui.NewSignal(initial)
		ui.Row().Style(style.Padding(8, 10, 0, 10)).Children(func() { segmented(t, p, scope, "整个网盘", "「"+dirLabel(from)+"」").Style(style.Width(260)) })
		ui.Watch(scope.Get, func(i, _ int) {
			if i == initial {
				return
			}
			v := url.Values{"q": {q}, "from": {from}}
			if i == 1 {
				v.Set("in", from)
			}
			a.router.Replace("/search?" + v.Encode())
		})
	}
	ui.DynamicOn(func() bool { a.revision.Get(); return s.loading }, func(bool) {
		ui.Column().Style(style.Grow(1)).Children(func() {
			switch {
			case s.loading:
				skeletonRows(t, p)
			case s.err != "":
				emptyState(t, p, "triangle-alert", "搜索失败", s.err, nil)
			case len(s.results) == 0:
				emptyState(t, p, "search", "没有找到「"+q+"」", "换个关键词试试", nil)
			default:
				now := c.Now()
				list := ui.List(s.results, func(f baidu.File) int64 { return f.FsID }, func(f baidu.File, r ui.ListRow) {
					i := r.Index()
					row := stripe(ui.Row().Key(f.FsID).Style(style.Height(44), style.Padding(0, 10, 0, 10), style.Gap(10), style.Align(style.Center)), p, i)
					row.Children(func() {
						a.fileIcon(t, p, &f, 28)
						ui.Column().Style(style.Grow(1), style.Shrink(1), style.Gap(1)).Children(func() {
							wholeOnHover(ui.Text(f.Name).Style(style.SingleLine(true)).HighlightText(&ui.TextHighlight{Terms: func() []string { return []string{q} }, Color: t.Accent.Alpha(0.25)}), f.Name)
							wholeOnHover(ui.Text(path.Dir(f.Path)).Style(style.FontSize(11), style.TextColor(t.TextMuted), style.SingleLine(true)).TruncateStart(), path.Dir(f.Path))
						})
						if !f.IsDir {
							figure(humanSize(f.Size)).Style(style.Width(90), style.TextAlign(style.End), style.TextColor(t.TextMuted))
						}
						figure(humanTime(f.Mtime, now)).Style(style.Width(140), style.TextAlign(style.End), style.TextColor(t.TextMuted))
					})
					contextMenu(row, func(m *ui.Menu) {
						m.Item("打开").OnClick(func() {
							a.open(f)
						})
						m.Item("在所在文件夹中显示").OnClick(func() {
							a.router.Push(filesRoute(path.Dir(f.Path)))
						})
						m.Item("显示详情").OnClick(func() {
							a.showInfo(path.Dir(f.Path), []baidu.File{f})
						})
						m.Separator()
						m.Item("复制路径").OnClick(func() {
							a.copy(f.Path, "已复制路径")
						})
						if kindOf(&f) == kindImage {
							m.Item("复制图片").OnClick(func() { a.copyImage(f, nil) })
						}
					})
				})
				list.OnActivate(a.open).Style(style.Grow(1), style.Padding(4, 10, 20, 10))
			}
		})
	})
}

// Only show suggestions belonging to the active account.
func (a *App) searchHistory() []string {
	if a.sess == nil || a.sess.user == nil || a.sess.user.UK == 0 || a.sess.user.UK != a.settings.SearchUK {
		return nil
	}
	return a.settings.SearchHistory
}

func (a *App) rememberSearch(q string) {
	if a.sess == nil || a.sess.user == nil || a.sess.user.UK == 0 || len(q) > 512 {
		return
	}
	history := []string{q}
	for _, prev := range a.searchHistory() {
		if !strings.EqualFold(prev, q) {
			history = append(history, prev)
		}
		if len(history) >= 10 {
			break
		}
	}
	a.settings.SearchUK = a.sess.user.UK
	a.settings.SearchHistory = history
	if !a.fake {
		a.settings.save()
	}
}

func (a *App) suggestions() []string {
	words := slices.Clone(a.searchHistory())
	var recent []*listing
	for _, l := range a.listings {
		if l.dir != "/" && l.loaded {
			recent = append(recent, l)
		}
	}
	slices.SortFunc(recent, func(l, r *listing) int { return cmp.Compare(r.used, l.used) })
	for _, l := range recent[:min(len(recent), 5)] {
		name := path.Base(l.dir)
		if !slices.Contains(words, name) {
			words = append(words, name)
		}
	}
	return words
}

// searchWidth and searchFolded are how wide the search field is closed,
// in a wide title bar and folded into a button.
const searchWidth, searchFolded = 170, 28
const searchOpenWidth, searchOpenFolded = 240, 130

// The same field stays mounted when folded so Cmd-F can focus it.
func (a *App) searchField(t *ui.Theme, p *palette) {
	value := ui.NewSignal(a.query)
	in := ui.Autocomplete(value, func() []string { a.revision.Get(); return a.suggestions() }, ui.AutocompleteOptions{OpenOnClick: true})
	in.Label("搜索网盘")
	open := ui.NewMemo(func() bool { return value.Get() != "" || in.Focused() })
	fold := func() bool { return a.currentDir() != "" && a.folded.Get() && !open.Get() }
	in.Placeholder(func() string {
		if fold() {
			return ""
		}
		return "搜索"
	})
	ui.Effect(func() { a.query = value.Get(); a.searchOpen = open.Get() })
	in.OnSubmit(func() { a.search(value.Peek()) })
	in.OnShortcut(0, ui.KeyEscape, func() { value.Set("") })
	in.Style(style.MinWidth(0), style.Height(28), style.Radius(14), style.Padding(4, 0, 4, 26), style.PaddingEnd(func() float32 {
		if fold() {
			return 0
		}
		return 24
	}), style.BorderWidth(0), style.NoShrink(true), style.Background(p.Control), style.Hover(style.Background(t.SurfaceHover)), style.Width(func() float32 {
		if open.Get() {
			if a.folded.Get() && a.currentDir() != "" {
				return searchOpenFolded
			}
			return searchOpenWidth
		}
		if fold() {
			return searchFolded
		}
		return searchWidth
	}), ui.Animate(&ui.Transition{Animation: motionPanel, Width: true}))
	in.Children(func() {
		ui.Box().Style(style.Position(style.Absolute), style.Top(0), style.Bottom(0), style.Left(8), style.Justify(style.Center)).PassThrough(true).Children(func() {
			ui.Icon(icon("search")).Style(style.FontSize(13), style.TextColor(t.TextMuted))
		})
		ui.Show(func() bool { return value.Get() != "" }, func() {
			ui.ButtonBase().Label("清除").Style(style.Position(style.Absolute), style.Right(6), style.Top(6), style.Width(16), style.Height(16), style.Radius(8), style.Align(style.Center), style.Justify(style.Center), style.Background(t.TextMuted.Alpha(0.5)), style.TextColor(t.Background)).OnClick(func() { value.Set(""); in.Focus() }).Children(func() { ui.Icon(icon("x")).Style(style.FontSize(10)) })
		})
	})
	ui.Shortcut(ui.Cmd, ui.KeyF, func() {
		in.Focus()
		in.SetTextSelection(0, utf8.RuneCountInString(value.Peek()))
	})
}
