package app

import (
	"context"
	"os"
	"strings"
	"time"

	"github.com/godbus/dbus/v5"
)

// MyGo exports its StatusNotifierItem even on desktops with no panel.
// Require a host and an item owned by this process. Watchers can
// report a unique bus name (:1.42), a service name, or either plus a path.
func trayHost() bool {
	bus, err := dbus.SessionBus()
	if err != nil {
		return false
	}
	const watcher = "org.kde.StatusNotifierWatcher"
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	var props map[string]dbus.Variant
	obj := bus.Object(watcher, "/StatusNotifierWatcher")
	if err := obj.CallWithContext(ctx, "org.freedesktop.DBus.Properties.GetAll", dbus.FlagNoAutoStart, watcher).Store(&props); err != nil {
		return false
	}
	items, _ := props["RegisteredStatusNotifierItems"].Value().([]string)
	if props["IsStatusNotifierHostRegistered"].Value() != true {
		return false
	}
	return hasTrayItem(items, uint32(os.Getpid()), func(name string) (uint32, error) {
		var pid uint32
		err := bus.BusObject().CallWithContext(ctx, "org.freedesktop.DBus.GetConnectionUnixProcessID", 0, name).Store(&pid)
		return pid, err
	})
}

func hasTrayItem(items []string, pid uint32, owner func(string) (uint32, error)) bool {
	for _, item := range items {
		name, _, _ := strings.Cut(item, "/")
		if id, err := owner(name); err == nil && id == pid {
			return true
		}
	}
	return false
}
