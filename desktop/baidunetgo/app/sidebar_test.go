package app

import (
	"testing"
	"time"

	"github.com/egoist/mygo/ui"
)

func TestSidebarButtonFeedback(t *testing.T) {
	_, tt, _ := signedIn(t)
	tt.Advance(time.Second)
	tt.SetReduceMotion(true)
	r, ok := tt.Find("隐藏侧栏")
	if !ok {
		t.Fatal("missing sidebar button")
	}
	center := ui.Point{X: r.X + r.W/2, Y: r.Y + r.H/2}
	tt.MoveTo(center)
	pixels := func() [16 * 16]uint8 {
		img := tt.Image()
		var out [16 * 16]uint8
		for i := range out {
			out[i] = img.RGBAAt(int(center.X)+i%16-8, int(center.Y)+i/16-8).R
		}
		return out
	}
	expanded := pixels()
	tt.Press(center, 0)
	if pixels() == expanded {
		t.Fatal("no immediate press feedback")
	}
	tt.Release(center)
	collapsed := pixels()
	if collapsed == expanded {
		t.Fatal("missing expand arrow")
	}
	tt.Advance(200 * time.Millisecond)
	if pixels() != collapsed {
		t.Fatal("icon animated despite reduced motion")
	}
	tt.Key(ui.Cmd|ui.Shift, ui.KeyS)
	if pixels() != expanded {
		t.Fatal("shortcut did not restore expanded icon")
	}

	tt.SetReduceMotion(false)
	toggle := func() { tt.Key(ui.Cmd|ui.Shift, ui.KeyS) }
	toggle()
	tt.Advance(45 * time.Millisecond)
	// The moving sidebar changes the backdrop. Compare the arrow tip
	// with the empty space to its left, allowing one frame on reversal.
	contrast := func() int {
		p := pixels()
		return int(p[7*16+7]) - int(p[7*16+10])
	}
	mid := contrast()
	toggle()
	back := contrast()
	if back <= 0 || back >= mid || mid >= int(collapsed[7*16+7])-int(collapsed[7*16+10]) {
		t.Fatalf("expected partial fade then reversal, got contrast %d -> %d", mid, back)
	}
	tt.Advance(200 * time.Millisecond)
	if pixels() != expanded {
		t.Fatal("arrow remained after reversal")
	}
}
