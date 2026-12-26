//go:build linux

package backup

import (
	"io/fs"
	"time"

	"golang.org/x/sys/unix"
)

// fileCreated returns the creation (birth) time of the file at path, and the
// zero time when the kernel or the file system does not record one. Linux
// keeps it out of stat(2), so this asks statx(2) for it, which is why a path is
// needed beside the FileInfo; the engine calls it only for a conflict, so the
// extra system call costs an ordinary run nothing.
func fileCreated(path string, _ fs.FileInfo) time.Time {
	var stx unix.Statx_t
	// AT_STATX_SYNC_AS_STAT: do not force the server to sync, the times this
	// file has now are what the caller is told.
	if err := unix.Statx(unix.AT_FDCWD, path, unix.AT_STATX_SYNC_AS_STAT, unix.STATX_BTIME, &stx); err != nil {
		return time.Time{}
	}
	if stx.Mask&unix.STATX_BTIME == 0 {
		// The file system has no birth time (an ext4 without it, an older
		// kernel, tmpfs on some versions): better unknown than a made-up one.
		return time.Time{}
	}
	return time.Unix(stx.Btime.Sec, int64(stx.Btime.Nsec))
}
