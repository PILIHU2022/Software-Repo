//go:build !linux && !darwin && !windows

package backup

import (
	"io/fs"
	"time"
)

// fileCreated returns the creation time of the file at path. The platforms
// this file is built for do not record one in a way the engine can read
// portably, so it is always unknown, which a Conflict says with the zero time.
func fileCreated(string, fs.FileInfo) time.Time {
	return time.Time{}
}
