package selftest

import (
	"context"
	"testing"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/fakepan"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/player"
)

func TestAgainstFake(t *testing.T) {
	srv := fakepan.New()
	defer srv.Close()
	rep := Run(context.Background(), baidu.OpenAt(baidu.Credentials{BDUSS: "x", UID: 1}, srv.URL), false, t.Logf)
	// The fake knows one share of its own, not those it makes.
	// Nor can it play its videos, which are zeros. mpv is optional:
	// CI runners have none and report "未找到 mpv" for the stream check.
	_, mpvErr := player.MPV.Find("")
	for _, c := range rep.Checks {
		allowed := c.Name == "转存分享链接" || c.Name == "mpv 播放大文件（经本地串流）"
		if mpvErr != nil && c.Name == "mpv 播放（经本地串流）" {
			allowed = true
		}
		if !c.OK && !allowed {
			t.Errorf("%s: %s", c.Name, c.Detail)
		}
	}
}
