// Package fontconfig reads the desktop's default sans-serif font chain
// from fontconfig, which on Linux is what the rest of the desktop draws
// with. MyGo only asks GTK for its gtk-font-name and takes no size, so on
// a desktop without XSettings (Hyprland, for one) it finds nothing and
// falls back to a built-in face; this package gives the app the family
// chain fontconfig itself resolves for sans-serif, fallbacks included,
// and the size it reports.
//
// The chain matters: a fonts.conf that prepends "LXGW WenKai Screen" to
// sans-serif and then lists Noto Sans and Twemoji means "this face first,
// those for the glyphs it lacks". Passing only the first family loses
// the fallbacks, so missing glyphs go wherever fontconfig's own default
// list happens to point.
//
// Detection runs once and is cached until Reset. On a platform without
// fontconfig, and when fc-match is missing, fails or prints nothing
// usable, the functions return empty results and the caller keeps its own
// font.
package fontconfig
