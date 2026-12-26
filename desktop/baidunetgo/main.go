// BaiduNetGo is a desktop client for Baidu Netdisk, drawn natively with
// MyGo and talking to the netdisk through BaiduPCS-Go.
package main

import (
	"log"
	"math"
	"os"
	"path/filepath"
	"runtime"
	"strings"

	"github.com/egoist/mygo"
	_ "github.com/egoist/mygo/locales/zh-Hans" // MyGo's own strings in Chinese
	"github.com/egoist/mygo/plugins/updater"
	"github.com/egoist/mygo/ui"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/app"
)

func main() {
	// The interface is written in Chinese: MyGo's own controls and menus
	// speak it too.
	mygo.App.SetLanguages("zh-Hans")
	// One name however it is launched, so that go run, mygo dev and the
	// packaged app share the session and settings.
	mygo.App.SetName("BaiduNetGo")
	useProfile()
	if selfTest() {
		if err := mygo.App.Run(); err != nil {
			log.Fatal(err)
		}
		return
	}
	// One window at a time: two would run the same transfers into the
	// same files. A later launch brings the first forward instead. Runs
	// against the pretend netdisk, or capturing for scripts, may go
	// beside it.
	alone := os.Getenv("BAIDUNETGO_FAKE") != "" || os.Getenv("BAIDUNETGO_CAPTURE") != ""
	if !alone && !mygo.App.RequestSingleInstanceLock() {
		return
	}
	a := app.New()
	if !alone {
		// MyGo checks shortly after launch. Suppress its daily polling
		// after a successful check, leaving manual checks available.
		mygo.Use(updater.New(updater.Options{Language: "zh-Hans", Interval: math.MaxInt64}))
		a.CheckForUpdates = updater.CheckForUpdates
	}
	mygo.App.OnWillQuit(func(*mygo.QuitEvent) { a.Shutdown() })
	// Before Run, to hear of a click that launched the app.
	mygo.App.OnNotificationClick(a.Notification)
	mygo.App.WhenReady(func() {
		if !alone && runtime.GOOS == "darwin" {
			// Keep Check for Updates available before sign-in, too.
			mygo.App.SetMenu(mygo.NewMenu([]*mygo.MenuItem{
				{Role: mygo.RoleAppMenu, Submenu: []*mygo.MenuItem{
					{Role: mygo.RoleAbout}, updater.MenuItem(), mygo.Separator(),
					{Role: mygo.RoleServices}, mygo.Separator(),
					{Role: mygo.RoleHide}, {Role: mygo.RoleHideOthers}, {Role: mygo.RoleUnhide},
					mygo.Separator(), {Role: mygo.RoleQuit},
				}},
				{Role: mygo.RoleFileMenu}, {Role: mygo.RoleEditMenu},
				{Role: mygo.RoleViewMenu}, {Role: mygo.RoleWindowMenu},
			}))
		}
		win := mygo.NewWindow(mygo.WindowOptions{
			Title:     "BaiduNetGo",
			Width:     1180,
			Height:    760,
			MinWidth:  420,
			MinHeight: 300,
			StateKey:  "main",
			// A native window: the traffic lights inset over the sidebar,
			// which shows the window's translucent material (macOS,
			// Windows 11) where it draws no background.
			// macOS takes the traffic lights' place rather than the
			// height: 16 + 2×18 makes them a 52 DIP bar, centered in it.
			TitleBarStyle:        mygo.TitleBarHiddenInset,
			TrafficLightPosition: &mygo.Point{X: 20, Y: 18},
			TitleBarHeight:       52,
			Vibrancy:             mygo.VibrancySidebar,
			Content:              ui.View(a.View),
		})
		a.Attach(win)
		mygo.App.OnSecondInstance(func([]string, string) {
			a.ShowWindow()
		})
		captureOnStart(win)
	})
	if err := mygo.App.Run(); err != nil {
		log.Fatal(err)
	}
}

// useProfile gives this build the data and cache directory
// BAIDUNETGO_PROFILE names, so a local build can keep its own saved
// session, settings, transfers and caches beside an installed copy, as
// tools/install-patched-local.sh does for the patched build.
//
// It changes no XDG variable on purpose. XDG_CONFIG_HOME also tells
// fontconfig, GTK and dconf where their configuration is, so a launcher
// that pointed it at a profile directory made the interface lose the
// user's fonts.conf (falling back to Droid Sans here) along with the
// desktop's settings: the profile must cover this app's data only.
func useProfile() {
	dir := strings.TrimSpace(os.Getenv("BAIDUNETGO_PROFILE"))
	if dir == "" {
		return
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		log.Printf("profile %s: %v", dir, err)
		return
	}
	mygo.App.SetPath(mygo.PathUserData, dir)
	mygo.App.SetPath(mygo.PathCache, filepath.Join(dir, "cache"))
}
