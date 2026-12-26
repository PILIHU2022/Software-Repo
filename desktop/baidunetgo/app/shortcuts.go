package app

import (
	"errors"

	"github.com/egoist/mygo/ui"
)

type keyBindings struct{ Settings, Sidebar ui.KeyShortcut }

func (s settings) keys() keyBindings {
	k := keyBindings{ui.KeyShortcut{Mods: ui.Cmd, Key: ui.KeyComma}, ui.KeyShortcut{Mods: ui.Cmd | ui.Shift, Key: ui.KeyS}}
	if s.SettingsKey != nil {
		k.Settings = *s.SettingsKey
	}
	if s.SidebarKey != nil {
		k.Sidebar = *s.SidebarKey
	}
	return k
}

func (a *App) openSettings() {
	if a.router.Path() != "/settings" {
		a.router.Push("/settings")
	}
}

func (a *App) bindShortcuts(toggle func()) {
	ui.DynamicOn(func() keyBindings { a.revision.Get(); return a.settings.keys() }, func(k keyBindings) {
		bind := func(key ui.KeyShortcut, fn func()) {
			if key.Key != ui.KeyUnknown {
				ui.Shortcut(key.Mods, key.Key, func() {
					if !a.dlg.open && a.pv == nil {
						fn()
					}
				})
			}
		}
		bind(k.Settings, a.openSettings)
		bind(k.Sidebar, toggle)
	})
}

func (a *App) shortcutSettings(t *ui.Theme, p *palette) {
	k := a.settings.keys()
	settingsKey, sidebarKey := ui.NewSignal(k.Settings), ui.NewSignal(k.Sidebar)
	section(t, p, "快捷键", func() {
		field := func(title string, key, other *ui.Signal[ui.KeyShortcut], dest **ui.KeyShortcut) {
			settingRow(t, p, title, "", "", func() {
				ui.ShortcutRecorder(key).Label(title + "快捷键").Validate(func(v ui.KeyShortcut) error {
					if v.Key == ui.KeyUnknown {
						return nil
					}
					if v == other.Peek() || v.Mods == ui.Cmd|ui.Shift && v.Key == ui.KeyN {
						return errors.New("快捷键已被占用")
					}
					if v.Mods == ui.Cmd {
						switch v.Key {
						case ui.KeyA, ui.KeyC, ui.KeyV, ui.KeyX, ui.KeyZ, ui.KeyF, ui.KeyR, ui.KeyI, ui.KeyQ, ui.KeyW, ui.Key1, ui.Key2, ui.KeyUp, ui.KeyDown, ui.KeyBackspace:
							return errors.New("请避开常用快捷键")
						}
					}
					return nil
				})
				initial := true
				ui.Watch(key.Get, func(v, _ ui.KeyShortcut) {
					if initial {
						initial = false
						return
					}
					*dest = &v
					if !a.fake {
						a.applySettings()
					} else {
						a.refresh()
					}
				})
			})
		}
		field("打开设置", settingsKey, sidebarKey, &a.settings.SettingsKey)
		field("显示或隐藏侧栏", sidebarKey, settingsKey, &a.settings.SidebarKey)
	})
}
