//go:build !windows && !linux

package app

// The native menu bar item reports visibility directly.
func trayHost() bool { return true }
