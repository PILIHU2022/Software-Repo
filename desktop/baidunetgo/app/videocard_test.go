//go:build videocard

package app

import (
	"os"
	"runtime"
	"testing"
	"time"

	"github.com/egoist/mygo/ui"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/fakepan"
)

// Run with -tags videocard on a desktop with an H.264 decoder. Both
// fixtures are the same silent 64x48 H.264 stream at 10 fps, made with
// FFmpeg's color source (one second red, then one blue, -bf 0 -g 10).
func TestVideoCard(t *testing.T) {
	for _, name := range []string{"card.mp4", "card.mkv", "broken.mp4"} {
		for _, view := range []string{"list", "grid"} {
			t.Run(view+"/"+name, func(t *testing.T) {
				data := []byte("not a video")
				if name != "broken.mp4" {
					var err error
					data, err = os.ReadFile("testdata/" + name)
					if err != nil {
						t.Fatal(err)
					}
				}
				a, tt, srv := signedIn(t)
				defer tt.Close()
				defer a.stream.Close()
				srv.Add(fakepan.Node{Path: "/视频/" + name, Category: 1, Data: data})
				a.gridView = view == "grid"
				a.refresh()
				a.router.Push(filesRoute("/视频"))
				waitFor(t, tt, name)
				tt.Advance(time.Second)
				r, _ := tt.Find(name)
				at := r.Center()
				if a.gridView && r.H > 100 {
					at.Y = r.Y + 138
				} else if r.W > 300 {
					at.X = r.X + 60
				}
				tt.MoveTo(at)
				tt.Advance(1200 * time.Millisecond)
				if err := tt.Click("预览视频画面"); err != nil {
					t.Fatalf("%v, hovered %v in %v, got %q", err, at, r, tt.Texts())
				}
				if name == "broken.mp4" || name == "card.mkv" && runtime.GOOS == "darwin" {
					waitFor(t, tt, "完整播放")
					return
				}
				waitFor(t, tt, "左右移动指针预览画面")
				frame, ok := tt.Find("视频预览画面")
				if !ok {
					t.Fatal("missing video")
				}
				center := frame.Center()
				waitColor := func(red bool) {
					t.Helper()
					deadline := time.Now().Add(5 * time.Second)
					for {
						tt.Frame()
						c := tt.Image().RGBAAt(int(center.X), int(center.Y))
						if red && c.R > 180 && c.B < 80 || !red && c.B > 180 && c.R < 80 {
							return
						}
						if time.Now().After(deadline) {
							t.Fatalf("red=%v, got %v in %v, texts %q", red, c, frame, tt.Texts())
						}
						time.Sleep(15 * time.Millisecond)
					}
				}
				waitColor(true)
				move := func(x float32) { tt.MoveTo(ui.Point{X: frame.X + x*frame.W, Y: center.Y}) }
				move(.1)
				move(.8)
				waitColor(false)
				move(.2)
				waitColor(true)
				move(.9)
				tt.MoveTo(ui.Point{X: 5, Y: 5})
				tt.Advance(time.Second)
				if _, found := tt.Find("视频预览画面"); found {
					t.Fatal("video still mounted after leaving the card")
				}
			})
		}
	}
}
