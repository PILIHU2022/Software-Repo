// Package player launches external players with a loopback stream URL.
// Only the stream server handles netdisk links and credentials.
package player

import (
	"errors"
	"fmt"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"time"
)

type Kind string

const (
	MPV       Kind = "mpv"
	IINA      Kind = "IINA"
	VLC       Kind = "VLC"
	PotPlayer Kind = "PotPlayer"
)

func Choices() []Kind {
	if runtime.GOOS == "darwin" {
		return []Kind{MPV, IINA, VLC}
	}
	if runtime.GOOS == "windows" {
		return []Kind{MPV, VLC, PotPlayer}
	}
	return []Kind{MPV, VLC}
}

// Find respects an explicit path even when invalid, so we never quietly
// open a different player from the one the user selected.
func (k Kind) Find(custom string) (string, error) {
	if custom != "" {
		if runtime.GOOS == "darwin" && strings.EqualFold(filepath.Ext(custom), ".app") {
			custom = filepath.Join(custom, "Contents", "MacOS", k.binary())
		}
		p, err := exec.LookPath(custom)
		if err != nil {
			return "", fmt.Errorf("%s 路径无效，请重新选择或恢复自动查找", k)
		}
		return p, nil
	}
	name := k.binary()
	if k == IINA {
		name = "iina-cli"
	}
	if p, err := exec.LookPath(name); err == nil {
		return p, nil
	}
	for _, path := range k.candidates() {
		if p, err := exec.LookPath(path); err == nil {
			return p, nil
		}
	}
	if k == MPV {
		return "", errors.New("未找到 mpv，请安装或指定路径")
	}
	return "", fmt.Errorf("未找到 %s，请安装或切回 mpv", k)
}

func (k Kind) binary() string {
	if k == PotPlayer {
		return "PotPlayerMini64"
	}
	if k == VLC {
		return "vlc"
	}
	return string(k)
}

func (k Kind) candidates() []string {
	var paths []string
	home, _ := os.UserHomeDir()
	switch runtime.GOOS {
	case "darwin":
		app := filepath.Join(string(k)+".app", "Contents", "MacOS", k.binary())
		paths = append(paths, filepath.Join("/Applications", app))
		if home != "" {
			paths = append(paths, filepath.Join(home, "Applications", app))
		}
		if k == MPV {
			paths = append(paths, "/opt/homebrew/bin/mpv", "/usr/local/bin/mpv")
		}
	case "windows":
		if k == PotPlayer {
			paths = append(paths, "PotPlayerMini.exe")
			for _, env := range []string{"ProgramFiles", "ProgramFiles(x86)", "LOCALAPPDATA"} {
				if dir := os.Getenv(env); dir != "" {
					for _, exe := range []string{k.binary() + ".exe", "PotPlayerMini.exe"} {
						paths = append(paths, filepath.Join(dir, "DAUM", "PotPlayer", exe), filepath.Join(dir, "PotPlayer", exe))
					}
				}
			}
			return paths
		}
		rel := filepath.Join("mpv", "mpv.exe")
		if k == VLC {
			rel = filepath.Join("VideoLAN", "VLC", "vlc.exe")
		}
		for _, env := range []string{"ProgramFiles", "ProgramFiles(x86)", "LOCALAPPDATA"} {
			if dir := os.Getenv(env); dir != "" {
				paths = append(paths, filepath.Join(dir, rel))
			}
		}
		if home != "" {
			paths = append(paths, filepath.Join(home, "scoop", "shims", k.binary()+".exe"))
		}
	default:
		id := "io.mpv.Mpv"
		if k == VLC {
			id = "org.videolan.VLC"
		}
		for _, dir := range []string{"/usr/bin", "/usr/local/bin", "/snap/bin"} {
			paths = append(paths, filepath.Join(dir, k.binary()))
		}
		paths = append(paths, filepath.Join("/var/lib/flatpak/exports/bin", id))
		if home != "" {
			paths = append(paths, filepath.Join(home, ".local/share/flatpak/exports/bin", id))
		}
	}
	return paths
}

// Args takes the URL from stream.Server. An empty result rejects any other
// endpoint before it can reach the command line.
func (k Kind) Args(address, title string) []string {
	u, err := url.Parse(address)
	if err != nil || u.Scheme != "http" || u.Hostname() != "127.0.0.1" || u.Port() == "" || u.User != nil || u.RawQuery != "" {
		return nil
	}
	switch k {
	case VLC, PotPlayer:
		return []string{address}
	case IINA:
		return []string{"--mpv-demuxer-seekable-cache=no", address}
	case MPV:
		return []string{
			// Wait for media before creating a window to avoid a Wayland/Vulkan color-surface conflict.
			"--force-window=yes",
			"--keep-open=no",
			// Re-read on seeks to preserve PGS subtitles. Keep forward buffering.
			"--demuxer-seekable-cache=no",
			"--force-media-title=" + title,
			"--title=" + title + " — BaiduNetGo",
			"--", address,
		}
	}
	return nil
}

// Play also reports launchers that start but immediately exit with an
// error. A later exit may simply mean the user closed the player.
func (k Kind) Play(exe, address, title string, failed func(error)) error {
	args := k.Args(address, title)
	if args == nil {
		return errors.New("无效的本地串流地址或播放器")
	}
	cmd := exec.Command(exe, args...)
	start := time.Now()
	if err := cmd.Start(); err != nil {
		return err
	}
	go func() {
		if err := cmd.Wait(); err != nil && failed != nil && time.Since(start) < 5*time.Second {
			failed(err)
		}
	}()
	return nil
}
