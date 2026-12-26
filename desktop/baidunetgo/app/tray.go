package app

import (
	"bytes"
	"image/color"
	"image/png"
	"runtime"
	"time"

	"github.com/egoist/mygo"
	"github.com/egoist/mygo/ui"
)

type trayState struct {
	icon  *mygo.Tray
	check uint64 // invalidate a pending host check when the user shows the window
}

func trayName() string {
	if runtime.GOOS == "darwin" {
		return "菜单栏"
	}
	return "系统托盘"
}

func (a *App) traySetting(t *ui.Theme, p *palette) {
	s := &a.settings
	row := func(label, detail string, value *bool, change func(bool)) {
		settingRow(t, p, label, "", detail, func() {
			ui.DynamicOn(func() bool { a.revision.Get(); return *value }, func(on bool) {
				enabled := ui.NewSignal(on)
				ui.Switch(enabled, "").Label(label).OnChange(func() {
					change(enabled.Peek())
					a.updateTray()
					enabled.Set(*value)
					a.applySettings()
				})
			})
		})
	}
	row("在"+trayName()+"显示图标", "可从图标打开主窗口或退出应用。关闭图标后，关窗将退出应用", &s.ShowTray, func(on bool) {
		s.ShowTray = on
		if !on {
			s.CloseToTray = false
		}
	})
	row("关闭窗口时隐藏到"+trayName(), "开启后自动显示图标，关窗后继续传输。关闭后，关窗将退出应用", &s.CloseToTray, func(on bool) {
		s.CloseToTray = on
		if on {
			s.ShowTray = true
		}
	})
}

// An application quit also sends OnClose. Only an ordinary window close
// may hide it. A canceled quit leaves the preference in effect.
func (a *App) setupWindowClose() {
	a.updateTray()
	quitting := false // OnActivate has no CloseEvent and must not reopen a quitting window.
	mygo.App.OnBeforeQuit(func(e *mygo.QuitEvent) {
		quitting = true
		a.tray.check++ // a close already in flight must not hide a confirmation
		if !e.SessionEnding && a.askToQuit() {
			e.PreventDefault()
		}
	})
	mygo.App.OnQuitCanceled(func() { quitting = false })
	a.win.OnClose(func(e *mygo.CloseEvent) {
		switch {
		case e.Quitting:
			return
		case a.askingQuit:
			e.PreventDefault()
		case a.settings.CloseToTray && a.tray.icon != nil:
			e.PreventDefault()
			a.checkTray(true)
		case a.askToQuit():
			e.PreventDefault()
		}
	})
	mygo.App.OnActivate(func(visible bool) {
		if !visible && !quitting && a.tray.icon != nil {
			a.ShowWindow()
		}
	})
}

// ShowWindow restores the existing window, including for a second launch.
func (a *App) ShowWindow() {
	a.tray.check++
	if a.win.IsMinimized() {
		a.win.Restore()
	}
	a.win.Show()
}

func (a *App) removeTray() {
	a.tray.check++
	if a.tray.icon != nil {
		a.tray.icon.Destroy()
		a.tray.icon = nil
	}
}

func (a *App) updateTray() {
	if a.win == nil {
		return
	}
	if !a.settings.ShowTray {
		a.removeTray()
		return
	}
	if a.tray.icon != nil {
		return
	}
	var b bytes.Buffer
	if err := png.Encode(&b, icon("cloud-download").Image(36, 36, color.Black)); err != nil {
		a.trayUnavailable()
		return
	}
	tray, err := mygo.NewTray(mygo.TrayOptions{
		ID: "main", Icon: b.Bytes(), IconIsTemplate: true, ToolTip: "BaiduNetGo",
		Menu: mygo.NewMenu([]*mygo.MenuItem{
			{Label: "显示主窗口", Click: func(*mygo.MenuItem, *mygo.Window) { a.ShowWindow() }},
			mygo.Separator(),
			{Label: "退出", Click: func(*mygo.MenuItem, *mygo.Window) { mygo.App.Quit() }},
		}),
	})
	if err != nil {
		a.trayUnavailable()
		return
	}
	tray.OnClick(a.ShowWindow)
	a.tray.icon = tray
	a.checkTray(false)
}

func (a *App) trayUnavailable() {
	a.removeTray()
	if !a.win.IsVisible() {
		a.ShowWindow()
	}
	a.settings.ShowTray = false
	a.settings.CloseToTray = false
	_ = a.settings.save()
	a.toast(trayName()+"不可用，关闭窗口将退出应用", "error")
}

// Visible only describes the icon on Linux and Windows. Check the shell
// off the UI thread before hiding, and recover if the panel later goes away.
func (a *App) checkTray(hide bool) {
	a.tray.check++
	check := a.tray.check
	go func() {
		ok := trayHost()
		if !ok { // tray registration and panel restarts are asynchronous
			time.Sleep(500 * time.Millisecond)
			ok = trayHost()
		}
		a.post(func() { a.trayChecked(check, ok, hide) })
	}()
}

func (a *App) trayChecked(check uint64, ok, hide bool) {
	if check != a.tray.check {
		return
	}
	if !ok || !a.tray.icon.Visible() {
		a.trayUnavailable()
		return
	}
	if hide {
		a.win.Hide()
	}
	if !a.win.IsVisible() && runtime.GOOS != "darwin" {
		time.AfterFunc(10*time.Second, func() {
			a.post(func() {
				if check == a.tray.check {
					a.checkTray(false)
				}
			})
		})
	}
}
