package app

import (
	"time"

	s "github.com/egoist/mygo/style"
	"github.com/egoist/mygo/ui"
)

// The look is that of a native macOS app, as Pulse's: the sidebar over
// the window's translucent material, its pages marked by small tiles of
// color, the system's typeface and blue, content on white with rounded
// gray groups, and lists striped rather than ruled.

// palette holds the colors of the app beyond those of the theme.
type palette struct {
	Sidebar  s.Color // the sidebar's backdrop where the window has no material
	Card     s.Color // dialogs, menus and popovers
	Group    s.Color // rounded groups on the content: settings, summaries
	Control  s.Color // the face of quiet buttons, fields and segmented tracks
	Raised   s.Color // the thumb of segmented controls
	Hover    s.Color // rows under the pointer
	Stripe   s.Color // every other row of a list
	Selected s.Color // chosen rows while their list has not the focus
	Scrim    s.Color // behind dialogs and previews
	Hairline s.Color // separators and outlines
	Faint    s.Color // the quietest text: section titles, units, hints
	Shadow   s.Color // under dialogs, menus and thumbs
	Folder   s.Color
	VIP      s.Color // membership labels
}

var (
	lightTheme, darkTheme     *ui.Theme
	lightPalette, darkPalette palette
)

func init() {
	accentLight := s.Hex("#007aff")
	accentDark := s.Hex("#0a84ff")

	t := ui.LightTheme()
	t.Background = s.Hex("#ffffff")
	t.Surface = s.Hex("#f2f2f4")
	t.SurfaceHover = s.Hex("#e8e8eb")
	t.SurfacePressed = s.Hex("#dddde1")
	t.Border = s.Hex("#e3e3e6")
	t.Text = s.Hex("#1d1d1f")
	t.TextMuted = s.Hex("#6e6e73")
	t.Accent = accentLight
	t.AccentHover = s.Hex("#006ee6")
	t.AccentPressed = s.Hex("#0062cc")
	t.AccentText = s.Hex("#ffffff")
	t.Danger = s.Hex("#ff3b30")
	t.Success = s.Hex("#34c759")
	t.Warning = s.Hex("#ff9500")
	t.Selection = accentLight.Alpha(0.22)
	t.Focus = accentLight.Alpha(0.5)
	t.Radius = 6
	t.FontSize = 13
	lightTheme = t
	lightPalette = palette{
		Sidebar:  s.Hex("#ececee"),
		Card:     s.Hex("#ffffff"),
		Group:    s.Hex("#f5f5f7"),
		Control:  s.Hex("#ececef"),
		Raised:   s.Hex("#ffffff"),
		Hover:    s.RGBA(0, 0, 0, 0.045),
		Stripe:   s.RGBA(0, 0, 0, 0.028),
		Selected: s.RGBA(0, 0, 0, 0.09),
		Scrim:    s.RGBA(0, 0, 0, 0.28),
		Hairline: s.Hex("#e5e5ea"),
		Faint:    s.Hex("#a1a1a6"),
		Shadow:   s.RGBA(0, 0, 0, 0.16),
		Folder:   s.Hex("#4aa8f0"),
		VIP:      s.Hex("#c27c0e"),
	}

	d := ui.DarkTheme()
	d.Background = s.Hex("#1e1e1e")
	d.Surface = s.Hex("#2c2c2e")
	d.SurfaceHover = s.Hex("#353538")
	d.SurfacePressed = s.Hex("#3e3e41")
	d.Border = s.Hex("#3a3a3c")
	d.Text = s.Hex("#f5f5f7")
	d.TextMuted = s.Hex("#98989d")
	d.Accent = accentDark
	d.AccentHover = s.Hex("#2b95ff")
	d.AccentPressed = s.Hex("#0077e6")
	d.AccentText = s.Hex("#ffffff")
	d.Danger = s.Hex("#ff453a")
	d.Success = s.Hex("#30d158")
	d.Warning = s.Hex("#ff9f0a")
	d.Selection = accentDark.Alpha(0.35)
	d.Focus = accentDark.Alpha(0.6)
	d.Radius = 6
	d.FontSize = 13
	darkTheme = d
	darkPalette = palette{
		Sidebar:  s.Hex("#262628"),
		Card:     s.Hex("#2a2a2c"),
		Group:    s.Hex("#252527"),
		Control:  s.Hex("#323235"),
		Raised:   s.Hex("#5a5a5e"),
		Hover:    s.RGBA(255, 255, 255, 0.05),
		Stripe:   s.RGBA(255, 255, 255, 0.03),
		Selected: s.RGBA(255, 255, 255, 0.1),
		Scrim:    s.RGBA(0, 0, 0, 0.5),
		Hairline: s.Hex("#38383a"),
		Faint:    s.Hex("#6e6e73"),
		Shadow:   s.RGBA(0, 0, 0, 0.45),
		Folder:   s.Hex("#5ab4f5"),
		VIP:      s.Hex("#ffb340"),
	}
}

// Motion shared across the app: one curve, no bounce, and three lengths
// by what moves.
var (
	easeStandard = ui.CubicBezier(0.2, 0, 0, 1)

	motionHover = ui.Animation{Duration: 120 * time.Millisecond, Ease: easeStandard} // colors under the pointer
	motionFade  = ui.Animation{Duration: 160 * time.Millisecond, Ease: easeStandard} // menus, tips, dialogs
	motionPanel = ui.Animation{Duration: 180 * time.Millisecond, Ease: easeStandard} // panels, pages, shared elements

	// motionLand brings a file into the room the rows make for it, after
	// them: a folder made, a file dropped or picked. It is longer than the
	// others, as the way can be the whole window.
	motionLand = ui.Animation{Duration: 420 * time.Millisecond, Ease: easeStandard, Delay: 180 * time.Millisecond}

	// navIconRun is how long a sidebar icon's gesture takes, delays
	// included: the one motion over 180 ms, as it goes and comes back.
	navIconRun = 360 * time.Millisecond

	// rowEnter brings rows in faded, from a little below.
	rowEnter = s.Of(ui.Animate(&ui.Transition{Animation: motionPanel, Pose: true, Opacity: true}), s.Enter(s.Y(4), s.Opacity(0)), s.Exit(s.Opacity(0)))
	popIn    = s.Of(ui.Animate(&ui.Transition{Animation: motionFade, Pose: true, Opacity: true}), s.Enter(s.Scale(0.98), s.Opacity(0)), s.Exit(s.Opacity(0)))
)
