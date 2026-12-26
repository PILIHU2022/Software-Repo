package app

import (
	"context"
	"crypto/rand"
	"path"
	"slices"
	"strings"
	"time"

	"github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
)

// shareForm is the dialog sharing files.
type shareForm struct {
	period  int // 0 one day, 1 seven, 2 thirty, 3 for ever
	pwd     string
	link    string // made
	created bool
}

var sharePeriods = []int{1, 7, 30, 0}

// newPassword makes a share's 4-character password.
func newPassword() string {
	const chars = "abcdefghijkmnpqrstuvwxyz23456789"
	b := make([]byte, 4)
	rand.Read(b)
	for i := range b {
		b[i] = chars[int(b[i])%len(chars)]
	}
	return string(b)
}

// share asks how to share files.
func (a *App) share(files []baidu.File) {
	if len(files) == 0 {
		return
	}
	a.shareForm = shareForm{period: 1, pwd: newPassword()}
	a.ask(dlgShare, path.Dir(files[0].Path), files)
}

// shareText is what the clipboard holds for a link and its password.
func shareText(link, pwd string) string {
	if pwd == "" {
		return link
	}
	return "链接: " + link + "?pwd=" + pwd + " 提取码: " + pwd
}

func (a *App) shareDialog(t *ui.Theme, p *palette) {
	d, f := &a.dlg, &a.shareForm
	ui.DynamicOn(func() bool { a.revision.Get(); return f.created }, func(created bool) {
		if created {
			ui.Column().Key("made").Style(style.Gap(16)).Style(popIn).Children(func() {
				ui.Row().Style(style.Gap(12), style.Align(style.Center)).Children(func() {
					ui.Icon(icon("circle-check")).Style(style.FontSize(18), style.TextColor(t.Success))
					dialogTitle(t, "分享链接已创建", countLabel(d.files)+" · "+periodLabel(sharePeriods[f.period]))
				})
				ui.Column().Style(style.Padding(12), style.Gap(8), style.Radius(10), style.Background(p.Group)).Children(func() {
					ui.Text(f.link).Style(style.FontSize(t.Rem(0.95))).Selectable()
					ui.Row().Style(style.Gap(8), style.Align(style.Center)).Children(func() {
						ui.Text("提取码").Style(style.TextColor(t.TextMuted))
						ui.Text(f.pwd).Style(style.Font("monospace"), style.FontSize(18), style.FontWeight(600), style.LetterSpacing(4), style.TextColor(t.Accent)).Selectable()
					})
				})
				ui.Row().Style(style.Gap(8), style.Justify(style.End)).Children(func() {
					pill(t, p, "", "完成", false).OnClick(func() {
						a.cancelDialog()
					})
					pill(t, p, "copy", "复制链接和提取码", true).AutoFocus().OnClick(func() {
						a.copy(shareText(f.link, f.pwd), "已复制分享链接")
						a.cancelDialog()
					})
				})
			})
			return
		}
		period := ui.NewSignal(f.period)
		password := ui.NewSignal(f.pwd)
		ui.Column().Key("form").Style(style.Gap(16)).Style(popIn).Children(func() {
			dialogTitle(t, "分享"+countLabel(d.files), "")
			ui.Column().Style(style.Gap(8)).Children(func() {
				ui.Text("有效期").Style(style.TextColor(t.TextMuted), style.FontSize(t.Rem(0.9)))
				segmented(t, p, period, "1 天", "7 天", "30 天", "永久").Style(style.Width(style.Fill))
			})
			ui.Column().Style(style.Gap(8)).Children(func() {
				ui.Text("提取码").Style(style.TextColor(t.TextMuted), style.FontSize(t.Rem(0.9)))
				ui.Row().Style(style.Gap(8), style.Align(style.Center)).Children(func() {
					shareCode(password).Disabled(a.dialogBusy)
					iconButton(t, p, "refresh-cw", "换一个").OnClick(func() {
						password.Set(newPassword())
					})
					ui.Text("4 位字母或数字").Style(style.TextColor(t.TextMuted), style.FontSize(t.Rem(0.86)))
				})
			})
			a.dialogButtons(t, p, "创建链接", func() bool {
				pwd := password.Get()
				return len(pwd) != 4 || !isAlnum(pwd)
			}, func() {
				f.period, f.pwd = period.Peek(), password.Peek()
				files, pwd, days := d.files, f.pwd, sharePeriods[f.period]
				s := a.sess
				d.busy, d.err = true, ""
				a.refresh()
				go func() {
					link, err := s.client.CreateShare(context.Background(), paths(files), pwd, days)
					a.update(func() {
						d.busy = false
						if err != nil {
							d.err = err.Error()
							return
						}
						f.link, f.created = link, true
						a.sharesDirty = true
					})
				}()
			})
		})
	})
}

// shareCode accepts a whole pasted code or individual letters and digits.
// Keep the original case, including for a server-generated password.
func shareCode(code *ui.Signal[string]) ui.Element {
	return ui.OneTimeCodeInput(code).Length(4).Alphanumeric().Label("提取码").Style(style.Width(148), style.Height(36), style.Font("monospace"), style.FontSize(17), style.Gap(5))
}

func isAlnum(s string) bool {
	for _, r := range s {
		if !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9') {
			return false
		}
	}
	return true
}

func periodLabel(days int) string {
	if days == 0 {
		return "永久有效"
	}
	return itoa(days) + " 天有效"
}

// sharesState is the page of the account's shares.
type sharesState struct {
	items   []baidu.Share
	loaded  bool
	loading bool
	err     string
	version uint64 // changes only when the server response changes
	busy    map[int64]bool
}

func (a *App) loadShares() {
	s := &a.shares
	if a.sess == nil || s.loading {
		return
	}
	s.loading, s.err = true, ""
	c := a.sess.client
	go func() {
		items, err := c.Shares(context.Background())
		a.update(func() {
			s.version++
			s.loading = false
			if err != nil {
				s.err = err.Error()
				return
			}
			s.items, s.loaded = items, true
		})
	}()
}

func (a *App) sharesPage(t *ui.Theme, p *palette) {
	c := ui.Current()
	s := &a.shares
	if (!s.loaded || a.sharesDirty) && !s.loading {
		a.sharesDirty = false
		a.loadShares()
	}
	if s.busy == nil {
		s.busy = map[int64]bool{}
	}
	ui.Column().Style(style.Grow(1)).Children(func() {
		ui.DynamicOn(func() uint64 { a.revision.Get(); return s.version }, func(_ uint64) {
			switch {
			case !s.loaded && s.err != "":
				emptyState(t, p, "triangle-alert", "无法读取分享", s.err, a.loadShares)
			case !s.loaded:
				skeletonRows(t, p)
			case len(s.items) == 0:
				emptyState(t, p, "share-2", "还没有分享", "在文件上右键选择「分享」即可创建链接", nil)
			default:
				now := c.Now()
				ui.List(s.items, func(it baidu.Share) int64 { return it.ID }, func(it baidu.Share, index ui.ListRow) {
					i := index.Index()
					row := stripe(ui.Row().Key(it.ID).Style(style.Height(44), style.Padding(0, 10, 0, 10), style.Gap(10), style.Align(style.Center)), p, i)
					f := baidu.File{Name: path.Base(it.Path), Path: it.Path, IsDir: path.Ext(it.Path) == ""}
					row.Children(func() {
						a.fileIcon(t, p, &f, 28)
						ui.Column().Style(style.Grow(1), style.Shrink(1), style.Gap(1)).Children(func() {
							name := f.Name
							if len(it.FsIDs) > 1 {
								name += " 等 " + itoa(len(it.FsIDs)) + " 项"
							}
							wholeOnHover(ui.Text(name).Style(style.SingleLine(true)), name)
							figure(strings.TrimPrefix(it.Link, "https://")+" · "+itoa(it.Views)+" 次浏览").
								Style(style.FontSize(11), style.TextColor(t.TextMuted))
						})
						status, color := "永久有效", t.Success
						switch {
						case it.Expired(now):
							status, color = "已失效", t.TextMuted
						case it.Expires > 0:
							left := time.Unix(it.Expires, 0).Sub(now)
							status = itoa(int(left.Hours()/24)+1) + " 天后过期"
							if left < 48*time.Hour {
								color = t.Warning
							}
						}
						chip(status, color)
						ui.Show(func() bool { a.revision.Get(); return s.busy[it.ID] }, func() { ui.Spinner().Label("处理中") }, func() {
							iconButton(t, p, "copy", "复制链接和提取码").OnClick(func() {
								a.copyShare(it)
							})
							cancel := iconButton(t, p, "x", "取消分享")
							cancel.Style(style.Hover(style.TextColor(t.Danger)))
							cancel.OnClick(func() {
								a.cancelShare(it)
							})
						})
					})
				}).Style(style.Grow(1), style.Padding(4, 10, 20))
			}
		})
	})
}

func (a *App) copyShare(it baidu.Share) {
	s := &a.shares
	s.busy[it.ID] = true
	a.refresh()
	c := a.sess.client
	go func() {
		pwd, err := c.SharePassword(context.Background(), it.ID)
		a.update(func() {
			delete(s.busy, it.ID)
			if err != nil {
				a.toast(err.Error(), "error")
				return
			}
			a.copy(shareText(it.Link, pwd), "已复制分享链接")
		})
	}()
}

func (a *App) cancelShare(it baidu.Share) {
	s := &a.shares
	s.busy[it.ID] = true
	a.refresh()
	c := a.sess.client
	go func() {
		err := c.CancelShares(context.Background(), []int64{it.ID})
		a.update(func() {
			delete(s.busy, it.ID)
			if err != nil {
				a.toast(err.Error(), "error")
				return
			}
			s.version++
			s.items = slices.DeleteFunc(s.items, func(x baidu.Share) bool { return x.ID == it.ID })
			a.toast("已取消分享", "success")
		})
	}()
}

// sharesToolbar is the title bar's controls on the shares page.
func (a *App) sharesToolbar(t *ui.Theme, p *palette) {
	a.refreshButton(t, p, func() bool { return a.shares.loading }, a.loadShares)
	pill(t, p, "link", "转存链接", true).OnClick(func() {
		a.openLink("", false)
	})
}
