package app

import (
	"time"

	"github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"
	"github.com/egoist/mygo/ui/video"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
)

// videoCard keeps the decoder attached across loading and seek notifications.
// The returned controls go below the file's caption.
func (a *App) videoCard(f baidu.File, poster func()) func() {
	active := ui.NewSignal(false)
	failure := ui.NewSignal("")
	ready := ui.NewSignal(false)
	start := func() {
		failure.Set("")
		ready.Set(false)
		active.Set(true)
	}
	fail := func(message string) {
		failure.Set(message)
		active.Set(false)
	}
	ui.Show(active, func() {
		if a.stream == nil || f.Size <= 0 {
			fail("无法读取视频")
			return
		}
		url, release := a.stream.PreviewURL(f.Path, f.Size)
		p, err := video.OpenURL(url)
		if err != nil {
			release()
			fail("系统无法打开视频预览")
			return
		}
		p.SetMuted(true)
		ui.OnCleanup(func() {
			release()
			p.Close()
		})
		c := ui.Current()
		timeout := c.After(15*time.Second, func() { fail("读取视频超时") })
		ui.OnCleanup(timeout)
		// Let the native engine deliver its first frame before pausing.
		// Seeks during preroll can be ignored, so retain the latest target.
		var target float32
		var pending func()
		seek := func() {
			pending = nil
			p.Seek(time.Duration(float64(p.Duration()) * float64(target)))
		}
		v := ui.Video(p).Fit(ui.Contain).Style(style.Width(240), style.Height(150), style.Background(style.Hex("#111111")))
		v.Label("视频预览画面").OnPointerMove(func(x, _ float32) {
			target = min(max(x/240, 0), .999)
			if ready.Peek() && pending == nil {
				// Sample the last move in each interval, including the one
				// immediately before the pointer comes to rest.
				pending = c.After(60*time.Millisecond, seek)
			}
		})
		ui.OnCleanup(func() {
			if pending != nil {
				pending()
			}
		})
		ui.Watch(p.Ready, func(ok, _ bool) {
			if ok {
				p.Pause()
			}
		})
		ui.Watch(func() bool { return p.Ready() && p.Duration() > 0 }, func(ok, _ bool) {
			if ok && !ready.Peek() {
				timeout()
				ready.Set(true)
				seek()
			}
		})
		ui.Watch(func() bool { return p.Err() != nil }, func(failed, _ bool) {
			if failed {
				fail("视频读取失败或系统不支持此格式")
			}
		})
	}, func() { ui.Dynamic(poster) })
	return func() {
		ui.Dynamic(func() {
			switch {
			case failure.Get() != "":
				ui.Text(failure.Get())
				ui.Row().Style(style.Gap(8)).Children(func() {
					ui.Button("重试").OnClick(start)
					ui.Button("完整播放").OnClick(func() { a.playExternal(f) })
				})
			case !active.Get():
				ui.Button("预览视频画面").OnClick(start)
			case !ready.Get():
				ui.Text("正在读取视频…")
			default:
				ui.Text("左右移动指针预览画面")
			}
		})
	}
}
