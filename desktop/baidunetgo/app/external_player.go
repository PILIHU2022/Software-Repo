package app

import (
	"slices"

	"github.com/egoist/mygo"
	"github.com/egoist/mygo/ui"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/player"
)

type playerSettings struct {
	PotPlayer string      `json:"potplayer,omitempty"`
	Player    player.Kind `json:"player,omitempty"`
	MPV       string      `json:"mpv,omitempty"` // Keep the original path key for existing installations.
	IINA      string      `json:"iina,omitempty"`
	VLC       string      `json:"vlc,omitempty"`
}

func (s *playerSettings) selectedPlayer() player.Kind {
	if slices.Contains(player.Choices(), s.Player) {
		return s.Player
	}
	return player.MPV
}

func (s *playerSettings) playerPath(k player.Kind) *string {
	switch k {
	case player.PotPlayer:
		return &s.PotPlayer
	case player.VLC:
		return &s.VLC
	case player.IINA:
		return &s.IINA
	default:
		return &s.MPV
	}
}

func (a *App) playerRows(t *ui.Theme, p *palette) {
	s := &a.settings
	k := s.selectedPlayer()
	choices := player.Choices()
	chosen := slices.Index(choices, k)
	labels := make([]string, len(choices))
	for i, choice := range choices {
		labels[i] = string(choice)
	}
	settingRow(t, p, "外部播放器", "", "播放视频和无法在应用内播放的音频", func() {
		popUp(t, p, &chosen, labels, nil, func() {
			s.Player = choices[chosen]
			a.applySettings()
		}).Label("外部播放器")
	})
	custom := s.playerPath(k)
	path, err := k.Find(*custom)
	detail := tildePath(path)
	if err != nil {
		detail = err.Error()
	}
	settingRow(t, p, string(k)+" 路径", "", detail, func() {
		if *custom != "" {
			pill(t, p, "", "自动查找", false).OnClick(func() {
				*custom = ""
				a.applySettings()
			})
		}
		pill(t, p, "", "选择…", false).OnClick(func() { a.pickPlayer(k) })
	})
}

func (a *App) pickPlayer(k player.Kind) {
	win := a.win
	go func() {
		files, err := mygo.Dialog.Open(mygo.OpenDialogOptions{Parent: win, Title: "选择 " + string(k)})
		if err != nil || len(files) == 0 {
			return
		}
		a.update(func() {
			if _, err := k.Find(files[0]); err != nil {
				a.toast(err.Error(), "error")
				return
			}
			*a.settings.playerPath(k) = files[0]
			a.applySettings()
		})
	}()
}

func (a *App) playExternal(f baidu.File) {
	s := a.sess
	if s == nil {
		return
	}
	k := a.settings.selectedPlayer()
	exe, err := k.Find(*a.settings.playerPath(k))
	if err != nil {
		a.toast(err.Error(), "error")
		return
	}
	if a.stream == nil {
		a.toast("本地串流服务没有启动", "error")
		return
	}
	if err := k.Play(exe, a.stream.URL(f.Path, f.Size), f.Name, func(err error) {
		a.update(func() {
			if a.sess == s {
				a.toast(string(k)+" 异常退出，请检查播放器和文件格式："+err.Error(), "error")
			}
		})
	}); err != nil {
		a.toast("无法启动 "+string(k)+"："+err.Error(), "error")
		return
	}
	a.toast("正在用 "+string(k)+" 播放「"+f.Name+"」", "")
}
