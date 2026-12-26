//go:build windows

package backup

import (
	"io/fs"
	"syscall"
	"time"
)

// fileCreated returns the creation time of the file at path, and the zero time
// when it is not known. Windows records it in the file attributes the FileInfo
// already carries, so no second system call is needed.
func fileCreated(_ string, info fs.FileInfo) time.Time {
	a, ok := info.Sys().(*syscall.Win32FileAttributeData)
	if !ok || a.CreationTime == (syscall.Filetime{}) {
		return time.Time{}
	}
	// A 0 is Windows' "the file system does not record it".
	return time.Unix(0, a.CreationTime.Nanoseconds())
}
