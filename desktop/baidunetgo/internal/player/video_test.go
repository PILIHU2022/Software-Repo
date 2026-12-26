package player

import (
	"encoding/json"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func testQualities() []Quality {
	return []Quality{
		{Type: "original", Label: "原画", URL: "http://127.0.0.1:4321/s/abc"},
		{Type: "M3U8_AUTO_720", Label: "高清 720P", URL: "http://127.0.0.1:4321/hls/tok/M3U8_AUTO_720.m3u8"},
		{Type: "M3U8_AUTO_480", Label: "标清 480P", URL: "http://127.0.0.1:4321/hls/tok/M3U8_AUTO_480.m3u8"},
	}
}

// argValue returns the value of the argument with the given prefix, or "".
func argValue(args []string, prefix string) string {
	for _, a := range args {
		if strings.HasPrefix(a, prefix) {
			return strings.TrimPrefix(a, prefix)
		}
	}
	return ""
}

// configPath returns the config path the command names, whichever of mpv's
// two script option forms it uses.
func configPath(args []string) string {
	for _, prefix := range []string{"--script-opts=baidunetgo-config=", "--script-opt=baidunetgo-config="} {
		if p := argValue(args, prefix); p != "" {
			return p
		}
	}
	return ""
}

// readCommandConfig reads the JSON config the command names, with the paths
// of both files the playback wrote.
func readCommandConfig(t *testing.T, cmd *exec.Cmd) (videoConfig, string, string) {
	t.Helper()
	cfgPath := configPath(cmd.Args)
	if cfgPath == "" {
		t.Fatalf("args %q name no config", cmd.Args)
	}
	luaPath := argValue(cmd.Args, "--script=")
	if luaPath == "" {
		t.Fatalf("args %q name no script", cmd.Args)
	}
	raw, err := os.ReadFile(cfgPath)
	if err != nil {
		t.Fatalf("read config: %v", err)
	}
	var cfg videoConfig
	if err := json.Unmarshal(raw, &cfg); err != nil {
		t.Fatalf("config %q is not JSON: %v", raw, err)
	}
	return cfg, cfgPath, luaPath
}

func TestArgsVideo(t *testing.T) {
	url := "http://127.0.0.1:4321/hls/tok/M3U8_AUTO_720.m3u8"
	args := ArgsVideo("电影.mkv", "/tmp/q.lua", "/tmp/c.json", url)
	// --idle=yes keeps a failed quality switch from ending the player: the
	// script puts the previous quality back.
	want := map[string]bool{
		"--force-window=immediate":                    true,
		"--keep-open=no":                              true,
		"--idle=yes":                                  true,
		"--force-media-title=电影.mkv":                  true,
		"--title=电影.mkv — BaiduNetGo":                 true,
		"--script=/tmp/q.lua":                         true,
		"--script-opts=baidunetgo-config=/tmp/c.json": true,
	}
	for _, a := range args {
		delete(want, a)
	}
	if len(want) > 0 {
		t.Errorf("args %q, missing %v", args, want)
	}
	if len(args) < 2 || args[len(args)-1] != url || args[len(args)-2] != "--" {
		t.Errorf("args %q, want the start address after -- at the end", args)
	}
}

// TestArgsVideoCommaPath: --script-opts is a comma-separated list and mpv
// cannot keep a comma in a value, so a path with one switches to the
// singular --script-opt, which takes its value whole.
func TestArgsVideoCommaPath(t *testing.T) {
	config := "/tmp/用户, 甲/quality.json"
	args := ArgsVideo("t", "/tmp/q.lua", config, "http://hls/x.m3u8")
	if got := configPath(args); got != config {
		t.Fatalf("config path = %q, want %q", got, config)
	}
	for _, a := range args {
		if strings.HasPrefix(a, "--script-opts=") {
			t.Errorf("args %q use --script-opts with a comma in the path", args)
		}
	}
	if got := configPath(ArgsVideo("t", "/tmp/q.lua", "/tmp/c.json", "u")); got != "/tmp/c.json" {
		t.Errorf("plain path = %q", got)
	}
}

func TestVideoCommand(t *testing.T) {
	cmd, cleanup, err := videoCommand("/usr/bin/mpv", "电影.mkv", testQualities(), "M3U8_AUTO_720")
	if err != nil {
		t.Fatalf("videoCommand: %v", err)
	}
	if cleanup == nil {
		t.Fatal("videoCommand returned no cleanup")
	}
	defer cleanup()
	if cmd.Path != "/usr/bin/mpv" {
		t.Errorf("command = %q, want /usr/bin/mpv", cmd.Path)
	}
	if cmd.Stdout != nil || cmd.Stderr != nil {
		t.Errorf("mpv would inherit the app's streams")
	}
	cfg, cfgPath, luaPath := readCommandConfig(t, cmd)
	if cfg.Title != "电影.mkv" {
		t.Errorf("config title = %q", cfg.Title)
	}
	if cfg.Start != "M3U8_AUTO_720" {
		t.Errorf("config start = %q, want M3U8_AUTO_720", cfg.Start)
	}
	if len(cfg.Qualities) != 3 || cfg.Qualities[0].Label != "原画" || cfg.Qualities[2].Label != "标清 480P" {
		t.Errorf("config qualities = %+v", cfg.Qualities)
	}
	// The start address is the chosen quality's URL, on the command line.
	if got := cmd.Args[len(cmd.Args)-1]; got != testQualities()[1].URL {
		t.Errorf("start address = %q, want %q", got, testQualities()[1].URL)
	}

	raw, err := os.ReadFile(cfgPath)
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{`"start":"M3U8_AUTO_720"`, `"label":"原画"`, `"type":"original"`, `"url":"http://127.0.0.1:4321/s/abc"`} {
		if !strings.Contains(string(raw), want) {
			t.Errorf("config %s lacks %s", raw, want)
		}
	}

	if filepath.Dir(cfgPath) != filepath.Dir(luaPath) {
		t.Errorf("script and config are in different directories: %q / %q", luaPath, cfgPath)
	}
	for _, p := range []string{cfgPath, luaPath} {
		info, err := os.Stat(p)
		if err != nil {
			t.Fatal(err)
		}
		if perm := info.Mode().Perm(); perm != 0o600 {
			t.Errorf("%s mode = %o, want 600", filepath.Base(p), perm)
		}
	}
	lua, err := os.ReadFile(luaPath)
	if err != nil {
		t.Fatal(err)
	}
	if string(lua) != string(qualityLua) {
		t.Error("the written script differs from the embedded one")
	}

	// cleanup removes the playback's directory, as the running mpv is done.
	dir := filepath.Dir(cfgPath)
	cleanup()
	cleanup() // safe twice
	if _, err := os.Stat(dir); !errors.Is(err, os.ErrNotExist) {
		t.Errorf("cleanup left %q behind", dir)
	}
}

func TestVideoCommandUnknownStartFallsBack(t *testing.T) {
	for _, start := range []string{"", "no-such-quality"} {
		cmd, cleanup, err := videoCommand("/usr/bin/mpv", "t", testQualities(), start)
		if err != nil {
			t.Fatalf("videoCommand(start=%q): %v", start, err)
		}
		cfg, _, _ := readCommandConfig(t, cmd)
		if cfg.Start != "original" {
			t.Errorf("start %q gave config start %q, want original", start, cfg.Start)
		}
		if got := cmd.Args[len(cmd.Args)-1]; got != testQualities()[0].URL {
			t.Errorf("start %q played %q, want the first quality", start, got)
		}
		cleanup()
	}
}

// TestVideoCommandUniquePerPlayback: mpv keeps running after the app quits,
// so a second playback must not rewrite the config the first one's script
// reads.
func TestVideoCommandUniquePerPlayback(t *testing.T) {
	cmd1, cleanup1, err := videoCommand("/usr/bin/mpv", "第一集", testQualities(), "original")
	if err != nil {
		t.Fatal(err)
	}
	defer cleanup1()
	cmd2, cleanup2, err := videoCommand("/usr/bin/mpv", "第二集", testQualities(), "M3U8_AUTO_480")
	if err != nil {
		t.Fatal(err)
	}
	defer cleanup2()

	cfg1, path1, lua1 := readCommandConfig(t, cmd1)
	cfg2, path2, lua2 := readCommandConfig(t, cmd2)
	if path1 == path2 {
		t.Fatalf("two playbacks share the config %q", path1)
	}
	if lua1 == lua2 {
		t.Fatalf("two playbacks share the script %q", lua1)
	}
	// Both files are still what their own playback wrote.
	if cfg1.Title != "第一集" || cfg1.Start != "original" {
		t.Errorf("first config = %+v", cfg1)
	}
	if cfg2.Title != "第二集" || cfg2.Start != "M3U8_AUTO_480" {
		t.Errorf("second config = %+v", cfg2)
	}
}

func TestVideoCommandNoQuality(t *testing.T) {
	cases := [][]Quality{
		nil,
		{{Type: "original", Label: "原画"}}, // no URL
		{{Type: "x", Label: "空", URL: ""}, {Type: "y", URL: ""}}, // none playable
	}
	for _, qs := range cases {
		cmd, cleanup, err := videoCommand("/usr/bin/mpv", "t", qs, "")
		if !errors.Is(err, ErrNoQuality) {
			t.Errorf("qualities %+v: error = %v, want ErrNoQuality", qs, err)
		}
		if cmd != nil {
			t.Errorf("qualities %+v: got a command %q", qs, cmd.Args)
		}
		if cleanup != nil {
			cleanup()
		}
	}
}

func TestCleanQualities(t *testing.T) {
	got := cleanQualities([]Quality{
		{Type: "original", URL: "u1"},    // label from type
		{Label: "原画", URL: "u2"},         // type from label
		{URL: "u3"},                      // unnamed, numbered
		{Type: "x", Label: "x", URL: ""}, // unplayable, dropped
	})
	if len(got) != 3 {
		t.Fatalf("cleanQualities = %+v", got)
	}
	if got[0].Label != "original" || got[1].Type != "原画" || got[2].Label != "画质 3" {
		t.Errorf("cleanQualities = %+v", got)
	}
	if got[2].Type != "画质 3" {
		t.Errorf("unnamed quality type = %q", got[2].Type)
	}
}

// TestQualityLuaContent checks the script's contract with the Go side
// without running a player: the option name, the menu API, the keys and the
// position restore must all be there.
func TestQualityLuaContent(t *testing.T) {
	lua := string(qualityLua)
	for _, want := range []string{
		`mp.get_opt("baidunetgo-config")`,
		`utils.read_file`,
		`utils.parse_json`,
		`mp.register_event("file-loaded"`,
		`mp.add_forced_key_binding("Ctrl+" .. i`,
		`"Ctrl+q"`,
		`pcall(require, "mp.input")`,
		`input.select`,
		`io.open`,
		`prompt = "画质"`,
		`default_item = current`,
		`items = items`,
		`mp.command_native({ "loadfile", url, "replace", -1, "start=" .. pos })`,
		`mp.commandv("loadfile", url, "replace")`,
		`mp.register_event("end-file"`,
		`mp.register_event("seek"`,
		`mp.observe_property("time-pos"`,
		`mp.add_timeout`,
		`"eof"`,
		`stalled`,
		`lower_quality`,
		`已切到`,
		`无法播放`,
		`跳转没有响应`,
		`播放中断`,
		`正在切换到`,
		`"time-pos"`,
		`"pause"`,
		`"speed"`,
		`mp.osd_message("画质：" .. p.label, 2)`,
		`"Ctrl+1…" .. n .. " 切换画质 · Ctrl+Q 画质菜单"`,
		`math.min(#qualities, 9)`,
		`tostring(i)`,
	} {
		if !strings.Contains(lua, want) {
			t.Errorf("quality.lua lacks %q", want)
		}
	}
	if strings.Contains(lua, "print(") {
		t.Errorf("quality.lua prints, which could log a stream address")
	}
}

// TestQualityLuaCompiles parses the script with the system's luac when there
// is one; it never runs the script, and no player is launched.
func TestQualityLuaCompiles(t *testing.T) {
	luac, err := exec.LookPath("luac")
	if err != nil {
		t.Skip("luac not installed")
	}
	path := filepath.Join(t.TempDir(), "quality.lua")
	if err := os.WriteFile(path, qualityLua, 0o600); err != nil {
		t.Fatal(err)
	}
	if out, err := exec.Command(luac, "-p", path).CombinedOutput(); err != nil {
		t.Fatalf("luac -p: %v\n%s", err, out)
	}
}
