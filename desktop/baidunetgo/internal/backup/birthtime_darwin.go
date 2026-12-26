//go:build darwin

package backup

import (
	"io/fs"
	"syscall"
	"time"
)

// fileCreated returns the creation (birth) time of the file at path, and the
// zero time when it is not known. Darwin records it in its own stat struct,
// which the FileInfo already carries, so no second system call is needed.
func fileCreated(_ string, info fs.FileInfo) time.Time {
	st, ok := info.Sys().(*syscall.Stat_t)
	if !ok {
		return time.Time{}
	}
	return time.Unix(st.Birthtimespec.Sec, st.Birthtimespec.Nsec)
}
