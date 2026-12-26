package player

import (
	"bytes"
	_ "embed"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

// qualityLua is the mpv script that draws the quality menu and switches
// streams, written beside each playback's config.
//
//go:embed quality.lua
var qualityLua []byte

// ErrNoQuality is what PlayVideo returns when no quality can be played.
var ErrNoQuality = errors.New("没有可播放的画质")

// Quality is one playable stream of a video, as the app's loopback server
// offers it.
type Quality struct {
	// Type is the app's identifier for the stream, "original" or
	// "M3U8_AUTO_720" say. start is matched against it.
	Type string `json:"type"`
	// Label is how the menu names the stream, "原画" or "高清 720P" say.
	Label string `json:"label"`
	// URL is where mpv reads the stream: the loopback server's address,
	// never a netdisk link.
	URL string `json:"url"`
}

// videoConfig is what quality.lua reads: the title, the qualities in menu
// order and the one that should be playing.
type videoConfig struct {
	Title     string    `json:"title"`
	Start     string    `json:"start"`
	Qualities []Quality `json:"qualities"`
}

// PlayVideo starts mpv on the first quality, or on the one named by start
// (matched by Type), and loads the quality script that offers the others
// through a menu (Ctrl+Q) and hotkeys (Ctrl+1…9), keeping the position when
// it switches. It returns once mpv has started; mpv lives on after the app
// quits.
func PlayVideo(mpv, title string, qualities []Quality, start string) error {
	cmd, cleanup, err := videoCommand(mpv, title, qualities, start)
	if err != nil {
		return err
	}
	if err := cmd.Start(); err != nil {
		cleanup()
		return fmt.Errorf("无法启动 mpv：%w", err)
	}
	go func() {
		cmd.Wait()
		// The script reads the config when it loads, so both are only
		// needed while mpv runs: once it exits they can go.
		cleanup()
	}()
	return nil
}

// videoCommand prepares one playback without starting it: it writes the
// config and the quality script into a directory of their own and returns
// the command that runs mpv. cleanup removes that directory and is safe to
// call more than once.
//
// Every playback gets its own directory because two videos can play at once
// (mpv is left running after the app quits) and neither may overwrite the
// other's config while its script is reading it.
func videoCommand(mpv, title string, qualities []Quality, start string) (*exec.Cmd, func(), error) {
	qs := cleanQualities(qualities)
	if len(qs) == 0 {
		return nil, nil, ErrNoQuality
	}
	first := startIndex(qs, start)
	dir, err := os.MkdirTemp("", "baidunetgo-mpv-")
	if err != nil {
		return nil, nil, fmt.Errorf("无法创建播放配置目录：%w", err)
	}
	cleanup := func() { os.RemoveAll(dir) }

	cfg := videoConfig{Title: title, Start: qs[first].Type, Qualities: qs}
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	// Keep & in a stream address readable: the file is also there for a
	// person looking at why playback failed.
	enc.SetEscapeHTML(false)
	if err := enc.Encode(cfg); err != nil {
		cleanup()
		return nil, nil, fmt.Errorf("无法生成播放配置：%w", err)
	}
	cfgPath := filepath.Join(dir, "quality.json")
	luaPath := filepath.Join(dir, "quality.lua")
	if err := os.WriteFile(cfgPath, buf.Bytes(), 0o600); err != nil {
		cleanup()
		return nil, nil, fmt.Errorf("无法写入播放配置：%w", err)
	}
	if err := os.WriteFile(luaPath, qualityLua, 0o600); err != nil {
		cleanup()
		return nil, nil, fmt.Errorf("无法写入画质菜单脚本：%w", err)
	}
	cmd := exec.Command(mpv, ArgsVideo(title, luaPath, cfgPath, qs[first].URL)...)
	cmd.Stdout, cmd.Stderr = nil, nil
	return cmd, cleanup, nil
}

// ArgsVideo returns mpv's arguments to play url through the quality script.
// script is quality.lua; config is the JSON it reads, passed with
// --script-opts (the key/value list every mpv knows) when the path has no
// comma, else with --script-opt, which takes one value whole: --script-opts
// splits on commas and mpv does not keep a comma inside a value even escaped
// with \, (0.42 rejects it), while a temp path in this machine's TMPDIR may
// well have one.
func ArgsVideo(title, script, config, url string) []string {
	opt := "--script-opts=baidunetgo-config=" + config
	if strings.Contains(config, ",") {
		opt = "--script-opt=baidunetgo-config=" + config
	}
	args := []string{
		"--force-window=immediate",
		"--keep-open=no",
		// A quality switch replaces the playing file with loadfile, and mpv
		// quits when that file fails to open and the playlist is then empty.
		// idling keeps the player (and the previous quality the script puts
		// back) alive; quality.lua ends it when the film itself ends.
		"--idle=yes",
		"--force-media-title=" + title,
		"--title=" + title + " — BaiduNetGo",
		"--script=" + script,
		opt,
	}
	return append(args, "--", url)
}

// cleanQualities drops what mpv cannot load and fills a missing label or type
// from the other, so the menu always has something to name.
func cleanQualities(in []Quality) []Quality {
	out := make([]Quality, 0, len(in))
	for _, q := range in {
		if q.URL == "" {
			continue
		}
		if q.Label == "" {
			q.Label = q.Type
		}
		if q.Type == "" {
			q.Type = q.Label
		}
		if q.Label == "" {
			q.Label = fmt.Sprintf("画质 %d", len(out)+1)
			q.Type = q.Label
		}
		out = append(out, q)
	}
	return out
}

// startIndex returns the quality named by start, or the first when start is
// empty or names nothing the list has.
func startIndex(qs []Quality, start string) int {
	if start != "" {
		for i, q := range qs {
			if q.Type == start {
				return i
			}
		}
	}
	return 0
}
