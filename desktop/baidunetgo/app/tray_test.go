package app

import (
	"testing"
	"time"

	"github.com/egoist/mygo"
	"github.com/egoist/mygo/ui"
)

func TestCloseToTraySetting(t *testing.T) {
	mygo.App.SetPath(mygo.PathUserData, t.TempDir())
	t.Cleanup(func() { mygo.App.SetPath(mygo.PathUserData, "") })
	a, tt, _ := signedIn(t)
	if a.settings.CloseToTray {
		t.Fatal("closing to tray must be opt-in")
	}
	a.router.Push("/settings")
	label := "关闭窗口时隐藏到" + trayName()
	waitFor(t, tt, label)
	toggle := func(label string, show, hide bool) {
		t.Helper()
		tt.Advance(time.Second)
		sw, ok := tt.AccessByRole(ui.RoleSwitch, label)
		if !ok || sw.Offscreen {
			t.Fatal("missing tray switch")
		}
		r := sw.Bounds
		tt.ClickAt(ui.Point{X: r.X + r.W/2, Y: r.Y + r.H/2})
		for _, s := range []settings{a.settings, loadSettings()} {
			if s.ShowTray != show || s.CloseToTray != hide {
				t.Fatalf("%s: got ShowTray=%t CloseToTray=%t", label, s.ShowTray, s.CloseToTray)
			}
		}
	}
	iconLabel := "在" + trayName() + "显示图标"
	toggle(label, true, true)
	toggle(label, true, false)
	toggle(iconLabel, false, false)
	toggle(iconLabel, true, false)
	toggle(label, true, true)
	toggle(iconLabel, false, false)
}
