// Package app is BaiduNetGo's interface, drawn with MyGo's native ui
// package. Its state lives in App; views only read it, and work done on
// other goroutines writes back through App.update.
package app

import (
	"os"
	"sync"
	"sync/atomic"
	"time"

	"github.com/egoist/mygo"
	s "github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/auth"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/stream"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/transfer"
)

// App is the state of the window.
type App struct {
	folded          *ui.Signal[bool]
	CheckForUpdates func() // nil when running without the updater plugin

	win      *mygo.Window
	router   *ui.Router
	revision *ui.Signal[uint64]

	store *auth.Store
	// saveMu guards saving, the client whose session is kept, and saved,
	// what was last written.
	accounts []savedAccount // most recent first, guarded by saveMu
	saveMu   sync.Mutex
	saving   *baidu.Client
	saved    *baidu.Credentials
	phase    phase
	login    loginState
	sess     *session
	fake     bool // signed in to a pretend netdisk (BAIDUNETGO_FAKE)

	listings    map[string]*listing
	listingTick uint64
	order       baidu.Order
	gridView    bool
	tray        trayState
	askingQuit  bool              // the question whether to quit is showing
	quitOK      atomic.Bool       // the user said to quit while transfers go on
	tileNames   map[string]string // names laid out for grid tiles (tileName)
	gridSize    [2]float32        // the grid's tiles' width and its height, as last laid out
	thumbs      *thumbs
	dying       map[int64]*dying   // files deleted, dissolving (arrivals.go)
	gathers     map[string]*gather // uploads, by the entry of their folder they make
	passed      time.Time          // when passTime last moved them on
	gpu         bool               // the window draws on a GPU, so shaders draw at speed

	lastDir      string // last directory shown, even after leaving the browser
	restoringDir string // startup directory awaiting its first listing

	pv            *previewState
	dlg           dialog
	renaming      *renaming          // a name edited in place (rename.go)
	creating      *creating          // a folder named in the maker (newfolder.go)
	flights       map[string]*flight // files on their way into folders (landing.go)
	slow          slowClick
	recycle       recycleState
	recycleDirty  bool
	found         searchState
	xfer          *transfer.Manager
	stream        *stream.Server
	tuning        bool   // measuring download speeds
	tuneErr       string // why the last measurement failed
	tuneStage     string // what the measurement measures now
	tuneOpen      bool   // the measurement's details unfolded in settings
	transfers     transfersState
	sys           systemState
	shareForm     shareForm
	link          linkState // a share link opened to save (sharelink.go)
	clipCheck     bool      // look for a share link on the clipboard when free
	shares        sharesState
	sharesDirty   bool
	offline       offlineState
	copied        string // the toast after copying
	query         string
	copyText      string // to put on the clipboard in the next frame
	copyPNG       []byte // the same, for a picture
	settings      settings
	pendingToasts []ui.Toast

	sidebarCollapsed bool
	compact          bool // the title bar is narrow: choices fold into pop-up buttons
	// The folder's tools that fold, as wide as they were last shown open
	// [0] and folded [1], and which way they were built last frame; and
	// whether the search field was open then. They tell how much room
	// opening the tools would take from the path.
	toolsWidth  [2]float32
	toolsFolded bool
	searchOpen  bool

	queueMu sync.Mutex
	queued  []func()
}

// New makes the app's state; Attach gives it its window.
func New() *App {
	start := "/files"
	if r := os.Getenv("BAIDUNETGO_ROUTE"); r != "" {
		start = r // for looking at a page from scripts
	}
	r := ui.NewRouter(start)
	r.Animation = &motionPanel
	return &App{folded: ui.NewSignal(false), router: r, revision: ui.NewSignal(uint64(0)), order: baidu.Order{By: "name"}, gridView: os.Getenv("BAIDUNETGO_GRID") != ""}
}

// Attach gives the app the window that shows it.
func (a *App) Attach(win *mygo.Window) {
	a.win = win
	a.store = OpenStore()
	a.settings = loadSettings()
	a.useSettings()
	a.watchSystem()
	win.OnFocus(func() { a.update(a.refocused) })
	a.setupWindowClose()
	a.boot()
}

// askToQuit reports whether quitting must wait for the user, who is asked
// whether to quit while transfers go on; quitting goes on if they say so.
// It runs on the main thread.
func (a *App) askToQuit() bool {
	n := a.activeTransfers()
	switch {
	case n == 0 || a.quitOK.Load():
		return false
	case a.askingQuit:
		return true
	}
	a.askingQuit = true
	if !a.win.IsVisible() {
		a.ShowWindow() // the confirmation belongs to the main window
	}
	win := a.win
	go func() {
		r, err := mygo.Dialog.Message(mygo.MessageOptions{
			Parent: win, Type: mygo.MessageWarning,
			Message: "还有 " + itoa(n) + " 个传输在进行，要退出吗？",
			Detail:  "退出后它们会暂停，下次打开时接着传。",
			Buttons: []string{"退出", "取消"}, DefaultButton: 1, CancelButton: 1,
		})
		quit := err == nil && r.Button == 0
		a.quitOK.Store(quit)
		a.update(func() { a.askingQuit = false })
		if quit {
			mygo.App.Quit()
		}
	}()
	return true
}

// copy puts text on the clipboard in the next frame, saying msg.
func (a *App) copy(text, msg string) { a.copyText, a.copied = text, msg; a.refresh() }

// copyPicture puts a PNG picture on the clipboard in the next frame,
// saying msg.
func (a *App) copyPicture(png []byte, msg string) { a.copyPNG, a.copied = png, msg; a.refresh() }

// Shutdown saves what must outlast the app, as it quits.
func (a *App) Shutdown() {
	a.removeTray()
	if a.sess != nil {
		a.saveLastDir()
		a.persist(a.sess.client)
	}
	if a.xfer != nil {
		a.xfer.Close()
	}
}

// update runs fn on the UI thread and redraws, from any goroutine. Without
// a window, tests drain the queued callbacks on the tester clock.
func (a *App) update(fn func()) { a.post(func() { fn(); a.refresh() }) }

func (a *App) refresh() {
	if a.revision != nil {
		a.revision.Set(a.revision.Peek() + 1)
	}
}

func (a *App) post(fn func()) {
	if a.win == nil {
		a.queueMu.Lock()
		a.queued = append(a.queued, fn)
		a.queueMu.Unlock()
		return
	}
	a.win.Update(fn)
}

// runQueued runs the updates queued without a window, in tests, which
// build frames as a window would.
func (a *App) runQueued() {
	c := ui.Current()
	a.queueMu.Lock()
	q := a.queued
	a.queued = nil
	a.queueMu.Unlock()
	for _, fn := range q {
		fn()
	}
	c.After(16*time.Millisecond, a.runQueued)
}

// View builds the window's interface.
func (a *App) View() {
	c := ui.Current()
	if a.win == nil {
		a.runQueued()
	}
	c.SetThemes(lightTheme, darkTheme)
	c.SetMenuPresentation(ui.PopoverMenus)
	ui.DynamicOn(func() bool { return c.Theme().Dark }, func(dark bool) {
		t, p := lightTheme, &lightPalette
		if dark {
			t, p = darkTheme, &darkPalette
		}
		ui.DynamicOn(func() phase { a.revision.Get(); return a.phase }, func(ph phase) {
			switch ph {
			case phaseBooting:
				ui.Box().Style(s.Width(s.Fill), s.Height(s.Fill), s.Background(t.Background))
			case phaseLogin:
				ui.Dynamic(func() { a.revision.Get(); a.loginView(t, p) })
			default:
				ui.Box().Style(s.Width(s.Fill), s.Height(s.Fill), popIn).Children(func() { a.shell(t, p) })
				ui.DynamicOn(func() dialogKind {
					a.revision.Get()
					if a.dlg.open {
						return a.dlg.kind
					}
					return dlgNone
				}, func(k dialogKind) {
					if k != dlgNone {
						a.dialogs(t, p)
					}
				})
				a.previewOverlay(t, p)
			}
		})
		a.toasts(t, p)
	})
	ui.Watch(a.revision.Get, func(_, _ uint64) {
		if a.phase == phaseReady && a.clipCheck && !a.dlg.open && a.pv == nil && a.renaming == nil && a.creating == nil {
			a.clipCheck = false
			a.checkClipboard()
		}
		a.flushClipboard(c)
	})
}

func (a *App) flushClipboard(c *ui.Context) {
	if a.copyText != "" || a.copyPNG != nil {
		if a.copyText != "" {
			c.WriteClipboard(a.copyText)
			if link, pwd, ok := baidu.ParseShareLink(a.copyText); ok {
				a.seenShare(link, pwd) // the app's own, not to open
			}
		} else {
			writePNG(a.copyPNG)
		}
		msg := a.copied
		if msg == "" {
			msg = "已复制"
		}
		a.copyText, a.copyPNG, a.copied = "", nil, ""
		a.toast(msg, "success")
	}
}
