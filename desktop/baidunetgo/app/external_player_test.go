package app

import (
	"encoding/json"
	"testing"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/player"
)

func TestPlayerSettings(t *testing.T) {
	var s settings
	if err := json.Unmarshal([]byte(`{"mpv":"my old mpv"}`), &s); err != nil {
		t.Fatal(err)
	}
	if s.selectedPlayer() != player.MPV || *s.playerPath(player.MPV) != "my old mpv" {
		t.Fatal("lost legacy mpv choice")
	}
	s.Player = player.VLC
	*s.playerPath(s.Player) = "my vlc"
	b, err := json.Marshal(s)
	if err != nil {
		t.Fatal(err)
	}
	var restored settings
	if err := json.Unmarshal(b, &restored); err != nil {
		t.Fatal(err)
	}
	if restored.selectedPlayer() != player.VLC || restored.MPV != "my old mpv" || restored.VLC != "my vlc" {
		t.Fatal("player paths not retained independently")
	}
	restored.Player = "unknown"
	if restored.selectedPlayer() != player.MPV {
		t.Fatal("expected mpv fallback")
	}
}
