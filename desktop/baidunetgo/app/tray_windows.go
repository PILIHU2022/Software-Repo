package app

import (
	"unsafe"

	"golang.org/x/sys/windows"
)

// An empty Tray.Bounds also describes a perfectly usable overflow icon.
var findTrayWindow = windows.NewLazySystemDLL("user32.dll").NewProc("FindWindowW")

func trayHost() bool {
	class, _ := windows.UTF16PtrFromString("Shell_TrayWnd")
	hwnd, _, _ := findTrayWindow.Call(uintptr(unsafe.Pointer(class)), 0)
	return hwnd != 0
}
