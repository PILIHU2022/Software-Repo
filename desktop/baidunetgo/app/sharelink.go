package app

import (
	"context"
	"errors"
	"path"
	"strings"
	"time"

	"github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
)

// linkState is a share link someone gave, opened to show what it shares
// before any of it is saved: the dlgSaveLink dialog.
type linkState struct {
	text    string // what was pasted or typed
	pwd     string // the password typed, when the text's is missing or wrong
	key     string // the link and password opened, or being opened
	clip    bool   // it came from the clipboard by itself
	opening bool
	err     error
	shared  *baidu.Shared
	avatar  *ui.Bitmap
	dir     string                  // the share's folder showing, "" for its top
	back    bool                    // the folder showing was gone up to
	dirs    map[string][]baidu.File // the share's folders read, by path
	reading map[string]bool
	dirErr  map[string]string
	chosen  *ui.Set[int64]
	dest    picker
	moving  bool // the destination's folders show
}

const (
	shareRowHeight = 40
	shareListMax   = 6.5 * shareRowHeight
)

// openLink shows what a share link in text shares, from the clipboard by
// itself when clip.
func (a *App) openLink(text string, clip bool) {
	dest := a.settings.ShareDest
	if dest == "" {
		dest = "/"
	}
	a.link = linkState{text: strings.TrimSpace(text), clip: clip, dest: picker{dir: dest}}
	a.ask(dlgSaveLink, "/", nil)
}

// checkClipboard opens a share link the clipboard holds, once for each
// link, as the window comes to the front.
func (a *App) checkClipboard() {
	c := ui.Current()
	text := c.Clipboard().Text()
	if len(text) > 4096 {
		return
	}
	link, pwd, ok := baidu.ParseShareLink(text)
	if !ok || a.seenShare(link, pwd) {
		return
	}
	a.openLink(text, true)
}

// seenShare reports whether the clipboard showed a link already, and
// remembers that it has, across launches; links the app copied itself
// count as seen.
func (a *App) seenShare(link, pwd string) bool {
	key := link + "#" + pwd
	if a.settings.SeenShare == key {
		return true
	}
	a.settings.SeenShare = key
	if !a.fake {
		a.settings.save()
	}
	return false
}

// linkPassword is the password the link is opened with: the one typed,
// else the text's.
func (l *linkState) password(parsed string) string {
	if len(l.pwd) == 4 {
		return l.pwd
	}
	if l.pwd != "" {
		return ""
	}
	return parsed
}

// openShare opens the link the text names, when it changed.
func (a *App) openShare(link, pwd string) {
	l := &a.link
	key := link + "#" + pwd
	if key == l.key || a.sess == nil {
		return
	}
	l.key, l.opening, l.err, l.shared, l.avatar = key, true, nil, nil, nil
	l.dir, l.dirs, l.reading, l.dirErr, l.chosen = "", map[string][]baidu.File{}, map[string]bool{}, map[string]string{}, ui.NewSet[int64]()
	c := a.sess.client
	go func() {
		s, err := c.OpenShare(context.Background(), link, pwd)
		a.update(func() {
			if l.key != key {
				return
			}
			l.opening, l.shared, l.err = false, s, err
			if s != nil {
				l.dirs[""] = s.Files
			}
		})
		if s == nil || s.Avatar == "" {
			return
		}
		data, err := fetchSmall(c, s.Avatar)
		if err != nil {
			return
		}
		bmp, err := ui.DecodeBitmap(data)
		a.update(func() {
			if l.key == key && err == nil {
				l.avatar = bmp
			}
		})
	}()
}

// fetchSmall reads a small file of the web, as a photo.
func fetchSmall(c *baidu.Client, u string) ([]byte, error) {
	resp, err := c.Fetch(context.Background(), u, 0, 0)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	return readAll(resp.Body, 4<<20)
}

// sharedFiles returns what a folder of the share holds, reading it the
// first time.
func (a *App) sharedFiles(dir string) ([]baidu.File, bool) {
	l := &a.link
	if fs, ok := l.dirs[dir]; ok {
		return fs, true
	}
	if !l.reading[dir] && l.dirErr[dir] == "" && a.sess != nil {
		l.reading[dir] = true
		c, s, key := a.sess.client, l.shared, l.key
		go func() {
			fs, err := c.SharedDir(context.Background(), s, dir)
			a.update(func() {
				if l.key != key {
					return
				}
				l.reading[dir] = false
				if err != nil {
					l.dirErr[dir] = err.Error()
					return
				}
				l.dirs[dir] = fs
			})
		}()
	}
	return nil, false
}

// saveLinkDialog shows what a share link shares, lets the user go through
// its folders and choose some of it, and saves that, or all of it, into a
// folder of the netdisk.
func (a *App) saveLinkDialog(t *ui.Theme, p *palette) {
	l := &a.link
	text := ui.NewSignal(l.text)
	pwd := ui.NewSignal(l.pwd)
	type request struct {
		link, parsed string
		ok           bool
	}
	requestOf := ui.NewMemo(func() request {
		link, parsed, ok := baidu.ParseShareLink(text.Get())
		return request{link, parsed, ok}
	})
	ui.Watch(text.Get, func(v, prev string) {
		l.text = v
		if v != prev && prev != "" {
			pwd.Set("")
			l.pwd = ""
		}
		req := requestOf.Peek()
		if req.ok {
			a.openShare(req.link, l.password(req.parsed))
		} else {
			l.key, l.opening, l.err, l.shared = "", false, nil, nil
		}
		a.refresh()
	})
	ui.DynamicOn(func() *baidu.Shared { a.revision.Get(); return l.shared }, func(shared *baidu.Shared) {
		if shared != nil {
			a.sharerHeader(t, p, shared)
			a.sharedBrowser(t, p)
			a.destRow(t, p)
			ui.DynamicOn(l.chosen.Len, func(n int) {
				label := "全部保存"
				if n > 0 {
					label = "保存所选 " + itoa(n) + " 项"
				}
				a.dialogButtons(t, p, label, func() bool { return false }, a.saveShared)
			})
			return
		}
		ui.DynamicOn(func() bool { a.revision.Get(); return errors.Is(l.err, baidu.ErrSharePassword) }, func(required bool) {
			title, detail := "打开分享链接", "粘贴链接，提取码会自动识别"
			if l.clip {
				title, detail = "剪贴板里有分享链接", "正在看看里面有什么"
			}
			if required {
				detail = "填上提取码，就能看到里面的文件"
			}
			dialogTitle(t, title, detail)
		})
		if !l.clip {
			ui.TextArea(text).Lines(2, 4).Placeholder("https://pan.baidu.com/s/1… 提取码: abcd").AutoFocus().Label("分享链接")
		}
		ui.DynamicOn(requestOf.Get, func(req request) {
			if req.ok {
				linkChip(t, req.link, req.parsed)
			}
		})
		ui.Show(func() bool {
			a.revision.Get()
			return requestOf.Get().ok && (errors.Is(l.err, baidu.ErrSharePassword) || pwd.Get() != "")
		}, func() { a.passwordRow(t, p, pwd) })
		ui.Show(func() bool { return !requestOf.Get().ok && strings.TrimSpace(text.Get()) != "" }, func() {
			ui.Text("没有找到 pan.baidu.com 的分享链接").Style(style.TextColor(t.Warning), style.FontSize(t.Rem(0.88)))
		})
		ui.Show(func() bool { a.revision.Get(); return l.opening && pwd.Get() == "" }, func() { shareSkeleton(p) })
		ui.DynamicOn(func() string {
			a.revision.Get()
			if l.err != nil && !errors.Is(l.err, baidu.ErrSharePassword) {
				return l.err.Error()
			}
			return ""
		}, func(msg string) {
			if msg != "" {
				shareProblem(t, p, msg, func() {
					l.key = ""
					req := requestOf.Peek()
					a.openShare(req.link, l.password(req.parsed))
					a.refresh()
				})
			}
		})
		a.dialogButtons(t, p, "全部保存", func() bool { return true }, func() {})
	})
}

// sharerHeader says who shared the link, when, and for how long.
func (a *App) sharerHeader(t *ui.Theme, p *palette, s *baidu.Shared) {
	c := ui.Current()
	l := &a.link
	owner := s.Owner
	if owner == "" {
		owner = "百度网盘用户"
	}
	ui.Row().Key("sharer").Style(style.Gap(12), style.Align(style.Center)).Style(popIn).Children(func() {
		ui.Box().Style(style.Width(38), style.Height(38), style.Radius(19), style.Align(style.Center), style.Justify(style.Center), style.NoShrink(true), style.Overflow(style.Clip), style.Background(t.Accent.Alpha(0.14))).Children(func() {
			ui.DynamicOn(func() *ui.Bitmap { a.revision.Get(); return l.avatar }, func(avatar *ui.Bitmap) {
				if avatar != nil {
					ui.Image(avatar).Fit(ui.Cover).Style(style.Width(style.Fill), style.Height(style.Fill)).Style(style.Enter(style.Opacity(0)), ui.Animate(&ui.Transition{Animation: motionFade}))
					return
				}
				ui.Text(string([]rune(owner)[:1])).Style(style.FontSize(16), style.FontWeight(600), style.TextColor(t.Accent))
			})
		})
		ui.Column().Style(style.Grow(1), style.Shrink(1), style.Gap(3)).Children(func() {
			ui.Row().Style(style.Gap(6), style.Align(style.Center)).Children(func() {
				ui.Text(owner+" 的分享").Style(style.FontSize(15), style.FontWeight(600), style.SingleLine(true), style.Shrink(1))
				if s.Mine {
					chip("我的分享", t.Accent)
				}
			})
			var parts []string
			if s.Created > 0 {
				parts = append(parts, time.Unix(s.Created, 0).Format("2006年1月2日")+"分享")
			}
			parts = append(parts, expiryLabel(s.Expires, c.Now()))
			figure(strings.Join(parts, " · ")).Style(style.FontSize(t.Rem(0.86)), style.TextColor(t.TextMuted))
		})
		if l.clip {
			ui.Row().Style(style.Gap(4), style.Align(style.Center), style.NoShrink(true)).Children(func() {
				ui.Icon(icon("copy")).Style(style.FontSize(11), style.TextColor(p.Faint))
				ui.Text("来自剪贴板").Style(style.FontSize(11), style.TextColor(p.Faint))
			})
		}
	})
}

func expiryLabel(expires int64, now time.Time) string {
	if expires == 0 {
		return "永久有效"
	}
	left := time.Unix(expires, 0).Sub(now)
	if left < 24*time.Hour {
		return "今天过期"
	}
	return itoa(int(left.Hours()/24)) + " 天后过期"
}

// linkChip is the link found in the text, and its password.
func linkChip(t *ui.Theme, link, pwd string) {
	ui.Row().Key("chip").Style(style.Gap(8), style.Align(style.Center), style.Padding(8, 12), style.Radius(10), style.Background(t.Accent.Alpha(0.1))).Style(rowEnter).Children(func() {
		ui.Icon(icon("link")).Style(style.FontSize(15), style.TextColor(t.Accent))
		ui.Text(strings.TrimPrefix(link, "https://")).Style(style.SingleLine(true), style.Shrink(1))
		ui.Spacer()
		if pwd != "" {
			ui.Text("提取码 "+pwd).Style(style.FontWeight(600), style.TextColor(t.Accent), style.SingleLine(true))
		}
	})
}

// passwordRow asks for the share's password, opening it as the fourth
// character is typed.
func (a *App) passwordRow(t *ui.Theme, p *palette, pwd *ui.Signal[string]) {
	l := &a.link
	ui.Row().Key("pwd").Style(style.Gap(10), style.Align(style.Center), style.Padding(10, 12), style.Radius(10), style.Background(p.Group), rowEnter).Children(func() {
		ui.DynamicOn(func() bool {
			a.revision.Get()
			_, parsed, _ := baidu.ParseShareLink(l.text)
			return errors.Is(l.err, baidu.ErrSharePassword) && (parsed != "" || len(l.pwd) == 4)
		}, func(wrong bool) {
			msg, color := "这个分享需要提取码", t.TextMuted
			if wrong {
				msg, color = "提取码不对，再试一次", t.Warning
			}
			ui.Text(msg).Style(style.TextColor(color), style.Grow(1), style.Shrink(1))
		})
		code := shareCode(pwd)
		code.OnChange(func() {
			l.pwd = pwd.Peek()
			if len(l.pwd) == 4 {
				link, _, _ := baidu.ParseShareLink(l.text)
				a.openShare(link, l.pwd)
			} else {
				// Discard late answers for a code the user already edited.
				l.key, l.opening, l.err = "", false, baidu.ErrSharePassword
			}
			a.refresh()
		})
		code.Focus()
		ui.Show(func() bool { a.revision.Get(); return l.opening }, func() { ui.Spinner().Label("正在验证") })
	})
}

// sharedBrowser lists the folder of the share showing, with a way back up
// and a mark on each entry to choose it.
func (a *App) sharedBrowser(t *ui.Theme, p *palette) {
	l := &a.link
	s := l.shared
	top := "/" // the sharer's folder the share's paths start in
	if len(s.Files) > 0 {
		top = path.Dir(s.Files[0].Path)
	}
	type dirState struct {
		dir, err string
		ready    bool
	}
	ui.DynamicOn(func() dirState {
		a.revision.Get()
		_, ready := l.dirs[l.dir]
		return dirState{l.dir, l.dirErr[l.dir], ready}
	}, func(_ dirState) {
		files, ok := a.sharedFiles(l.dir)
		ui.Row().Style(style.Gap(6), style.Align(style.Center), style.Height(28)).Children(func() {
			if l.dir != "" {
				iconButton(t, p, "arrow-left", "上一级").OnClick(func() {
					defer a.refresh()
					l.back = true
					if up := path.Dir(l.dir); up == top || up == "/" {
						l.dir = ""
					} else {
						l.dir = up
					}
				})
			}
			crumbs := []string{"全部文件"}
			if l.dir != "" {
				crumbs = append(crumbs, strings.Split(strings.Trim(strings.TrimPrefix(l.dir, top), "/"), "/")...)
			}
			ui.Row().Style(style.Grow(1), style.Shrink(1), style.Gap(4), style.Align(style.Center)).Children(func() {
				for i, name := range crumbs {
					last := i == len(crumbs)-1
					if i > 0 {
						ui.Icon(icon("chevron-right")).Style(style.FontSize(11), style.TextColor(p.Faint))
					}
					txt := ui.Text(name).Style(style.SingleLine(true))
					if last {
						txt.Style(style.FontWeight(600), style.Shrink(1))
					} else {
						txt.Style(style.TextColor(t.TextMuted), style.Shrink(4))
					}
				}
			})
			if ok && len(files) > 0 {
				ui.DynamicOn(func() bool {
					for _, f := range files {
						if !l.chosen.Has(f.FsID) {
							return false
						}
					}
					return true
				}, func(all bool) {
					label := "全选"
					if all {
						label = "取消全选"
					}
					b := ui.ButtonBase().Label(label).Style(style.PaddingX(6), style.Height(24), style.Radius(6), style.TextColor(t.Accent), style.Hover(style.Background(t.Accent.Alpha(0.1))))
					b.Children(func() { ui.Text(label).Style(style.FontSize(t.Rem(0.88)), style.FontWeight(500)) })
					b.OnClick(func() {
						for _, f := range files {
							l.chosen.Set(f.FsID, !all)
						}
					})
				})
			}
		})
		dx := float32(10)
		if l.back {
			dx = -10
		}
		box := ui.Column().Key("dir:"+l.dir).Style(style.Radius(10), style.Background(p.Group), style.Overflow(style.Clip), style.Enter(style.X(dx), style.Opacity(0)), ui.Animate(&ui.Transition{Animation: motionPanel}))
		box.Children(func() {
			switch {
			case l.dirErr[l.dir] != "":
				dir := l.dir
				shareProblem(t, p, l.dirErr[dir], func() { delete(l.dirErr, dir); a.refresh() })
			case !ok:
				shareSkeleton(p)
			case len(files) == 0:
				ui.Column().Style(style.Height(2*shareRowHeight), style.Align(style.Center), style.Justify(style.Center)).Children(func() {
					ui.Text("空文件夹").Style(style.TextColor(t.TextMuted))
				})
			default:
				ui.List(files, func(f baidu.File) int64 { return f.FsID }, func(f baidu.File, row ui.ListRow) {
					a.sharedRow(t, p, f, row.Index())
				}).RowHeight(shareRowHeight).Style(style.Height(min(shareListMax, float32(len(files)*shareRowHeight+8))), style.Padding(4))
			}
		})
	})
}

// sharedRow is an entry of the share: a folder opens as it is clicked, a
// file is chosen; the mark at its start chooses either.
func (a *App) sharedRow(t *ui.Theme, p *palette, f baidu.File, i int) {
	l := &a.link
	chosen := l.chosen
	row := ui.ButtonBase().Key(f.FsID).Label(f.Name).Style(style.Height(shareRowHeight), style.Padding(0, 8, 0, 8), style.Gap(10), style.Align(style.Center), style.Radius(7))
	in := ui.Keyframes([]ui.Keyframe{{At: 0, Value: 0}, {At: entranceFor, Value: 1, Ease: easeStandard}}, ui.KeyframeOptions{Delay: time.Duration(min(i, 12)) * 18 * time.Millisecond})
	row.Style(style.Hover(style.Background(p.Hover)), ui.LiveOpacity(in), ui.LivePose(func() style.Transform { return style.Transform{Y: (1 - in.Get()) * 8} }))
	row.Children(func() {
		mark := ui.ButtonBase().Label("选择「"+f.Name+"」").Style(style.Width(20), style.Height(20), style.Radius(10), style.Align(style.Center), style.Justify(style.Center), style.NoShrink(true))
		mark.Style(style.Dynamic(func() style.Attr {
			if chosen.Has(f.FsID) {
				return style.Background(t.Accent)
			}
			return style.Of(style.BorderWidth(1.5), style.BorderColor(p.Faint), style.Hover(style.BorderColor(t.Accent)))
		}))
		mark.Children(func() {
			ui.Show(func() bool { return chosen.Has(f.FsID) }, func() { ui.Icon(icon("check")).Style(style.FontSize(12), style.TextColor(t.AccentText)) })
		})
		mark.OnClick(func() { chosen.Toggle(f.FsID) })
		a.fileIcon(t, p, &f, 26)
		ui.Column().Style(style.Grow(1), style.Shrink(1), style.Gap(1)).Children(func() {
			wholeOnHover(ui.Text(f.Name).Style(style.SingleLine(true)), f.Name)
			detail := humanSize(f.Size)
			if f.IsDir {
				detail = "文件夹"
			}
			figure(detail).Style(style.FontSize(11), style.TextColor(t.TextMuted))
		})
		if f.IsDir {
			ui.Icon(icon("chevron-right")).Style(style.FontSize(13), style.TextColor(p.Faint))
		}
	})
	row.OnClick(func() {
		if f.IsDir {
			l.dir, l.back = f.Path, false
			a.refresh()
		} else {
			chosen.Toggle(f.FsID)
		}
	})
}

// destRow says where the share goes, and opens the folders to choose
// another.
func (a *App) destRow(t *ui.Theme, p *palette) {
	l := &a.link
	ui.Row().Style(style.Gap(8), style.Align(style.Center)).Children(func() {
		ui.Text("保存到").Style(style.TextColor(t.TextMuted))
		folderGlyph(p, 16)
		ui.Text(func() string { a.revision.Get(); return dirLabel(l.dest.dir) }).Style(style.FontWeight(600), style.SingleLine(true), style.Shrink(1)).ContentTransition(ui.ContentTransition{})
		ui.Spacer()
		ui.DynamicOn(func() bool { a.revision.Get(); return l.moving }, func(_ bool) {
			label, ic := "更改", "chevron-down"
			if l.moving {
				label, ic = "收起", "chevron-up"
			}
			b := ui.ButtonBase().Label(label).Style(style.Gap(3), style.Padding(0, 8, 0, 8), style.Height(24), style.Radius(6), style.Align(style.Center), style.TextColor(t.Accent))
			b.Style(style.Hover(style.Background(t.Accent.Alpha(0.1))))
			b.Children(func() {
				ui.Text(label).Style(style.FontSize(t.Rem(0.88)), style.FontWeight(500))
				ui.Icon(icon(ic)).Style(style.FontSize(11))
			})
			b.OnClick(func() {
				l.moving = !l.moving
				a.refresh()
			})
		})
	})
	ui.Show(func() bool { a.revision.Get(); return l.moving }, func() {
		ui.Column().Key("dest").Style(style.Gap(8)).Style(rowEnter).Children(func() {
			a.folderChooser(t, p, &l.dest, 150, nil)
		})
	})
}

// shareSkeleton holds the list's place while the share opens.
func shareSkeleton(p *palette) {
	ui.Column().Key("skeleton").Style(style.Padding(4), style.Radius(10), style.Background(p.Group)).Children(func() {
		for i := range 3 {
			row := ui.Row().Style(style.Height(shareRowHeight), style.Padding(0, 8, 0, 8), style.Gap(10), style.Align(style.Center))
			pulse := ui.Loop(1400*time.Millisecond, ui.Bounce(ui.EaseInOut))
			row.Style(ui.LiveOpacity(func() float32 { return 0.5 + 0.5*pulse.Get() - float32(i)*0.1 }))
			row.Children(func() {
				ui.Box().Style(style.Width(20), style.Height(20), style.Radius(10), style.Background(p.Control))
				ui.Box().Style(style.Width(26), style.Height(26), style.Radius(5), style.Background(p.Control))
				ui.Column().Style(style.Gap(5)).Children(func() {
					ui.Box().Style(style.Width(float32(150+i*47%90)), style.Height(9), style.Radius(4), style.Background(p.Control))
					ui.Box().Style(style.Width(48), style.Height(7), style.Radius(3), style.Background(p.Control))
				})
			})
		}
	})
}

// shareProblem says why the share or a folder of it could not be read.
func shareProblem(t *ui.Theme, p *palette, msg string, retry func()) {
	ui.Column().Key("problem").Style(style.Padding(18), style.Gap(8), style.Align(style.Center), style.Radius(10), style.Background(p.Group)).Style(popIn).Children(func() {
		ui.Icon(icon("circle-x")).Style(style.FontSize(22), style.TextColor(p.Faint))
		ui.Text(msg).Style(style.TextColor(t.TextMuted), style.TextAlign(style.Center))
		pill(t, p, "refresh-cw", "重试", false).OnClick(func() {
			retry()
		})
	})
}

// saveShared saves what was chosen of the share, or all of it, and offers
// to go to where it went.
func (a *App) saveShared() {
	l := &a.link
	s, dest := l.shared, l.dest.dir
	ids := l.chosen.PeekKeys()
	a.settings.ShareDest = dest
	if !a.fake {
		a.settings.save()
	}
	a.run(func(ctx context.Context, c *baidu.Client) error {
		_, err := c.SaveShared(ctx, s, ids, dest)
		return err
	}, []string{dest}, "", func() {
		a.pendingToasts = append(a.pendingToasts, ui.Toast{
			Title: "已保存到「" + dirLabel(dest) + "」", Type: "success", Action: "前往",
			OnAction: func() { a.router.Push(filesRoute(dest)) },
		})
	})
}
