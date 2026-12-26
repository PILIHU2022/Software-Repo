package player

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"runtime"
)

// ErrNoImageViewer is what FindImage returns when imv is not installed.
var ErrNoImageViewer = errors.New("没有找到 imv，请安装 imv 或在设置中指定它的位置")

// FindImage returns the path of imv: custom when set and executable, else
// from PATH or where the platform's packages put it. imv is an X11/Wayland
// program, so Windows has nowhere to look and gets the same Chinese error.
func FindImage(custom string) (string, error) {
	if custom != "" {
		if executable(custom) {
			return custom, nil
		}
		return "", ErrNoImageViewer
	}
	if p, err := exec.LookPath("imv"); err == nil {
		return p, nil
	}
	for _, c := range imageCandidates(runtime.GOOS) {
		if executable(c) {
			return c, nil
		}
	}
	return "", ErrNoImageViewer
}

// imageCandidates is where each platform's packages put imv. Separate from
// FindImage so the list can be checked without an installed player.
func imageCandidates(goos string) []string {
	switch goos {
	case "darwin":
		return []string{"/opt/homebrew/bin/imv", "/usr/local/bin/imv"}
	case "windows":
		// Nothing to look for: imv has no Windows build.
		return nil
	default:
		return []string{"/usr/bin/imv", "/usr/local/bin/imv", "/snap/bin/imv"}
	}
}

// executable reports whether path names a program this machine can run.
// Windows keeps no execute bit, so existence alone decides.
func executable(path string) bool {
	info, err := os.Stat(path)
	if err != nil || info.IsDir() {
		return false
	}
	if runtime.GOOS == "windows" {
		return true
	}
	return info.Mode()&0o111 != 0
}

// ArgsImage returns imv's arguments to show file, whose window title is
// title. imv 5 takes a window title with -w; -t is its slideshow duration,
// not a title, so it must not be used here. The path goes after -- so a file
// named like an option is still opened as a file.
func ArgsImage(file, title string) []string {
	var args []string
	if title != "" {
		args = append(args, "-w", title)
	}
	return append(args, "--", file)
}

// OpenImage starts imv showing file. It takes ownership of file: the file
// must be a temporary copy the caller downloaded for imv, and OpenImage
// removes it once imv exits (or when imv cannot start), so a preview leaves
// nothing behind. It returns once imv has started; imv lives on after the
// app quits.
func OpenImage(imv, file, title string) error {
	cmd := exec.Command(imv, ArgsImage(file, title)...)
	cmd.Stdout, cmd.Stderr = nil, nil
	if err := cmd.Start(); err != nil {
		os.Remove(file)
		return fmt.Errorf("无法启动 imv：%w", err)
	}
	go func() {
		cmd.Wait()
		// imv may still be reading the picture until it exits, so the file
		// is removed only after Wait returns.
		os.Remove(file)
	}()
	return nil
}
