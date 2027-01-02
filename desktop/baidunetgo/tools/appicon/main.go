// Command appicon draws the app icon, resources/icon.png: a white cloud with
// a downward arrow on a blue squircle in the accent's colours, laid out on
// macOS's icon grid (an 824 px body in a 1024 px canvas, with its shadow).
//
// Everything is drawn from signed distance fields in code, so the mark is
// razor sharp at every size and no bitmap is upscaled: the cloud is a smooth
// union of three circles and a rounded base, the arrow is a rounded shaft and
// a triangle carved out in the mid-tone blue of the tile. Run it from the
// repository root after changing the drawing:
//
//	go run ./tools/appicon
//
// The old tools/appicon/assets/netdisk_logo.png is kept as the source art for
// the Android classic launcher icon (see android/tools/gen-launcher-icons.sh);
// this tool no longer embeds it.
package main

import (
	"image"
	"image/png"
	"log"
	"math"
	"os"
)

const (
	size = 1024
	body = 412 // half the blue squircle's side
	ss   = 4   // samples per pixel along each axis
)

// Colours of the blue tile from top to bottom (the accent of the app), and the
// mid-tone the arrow is cut in so it reads as a hole through the cloud.
var (
	top, bottom = rgb(0x3d, 0x9b, 0xff), rgb(0x00, 0x62, 0xe0)
	arrowBlue   = rgb(0x1e, 0x84, 0xf2)
)

// The cloud and arrow, in the icon's 1024 px space, centred in the body.
// They are the same proportions the Android 原版云朵 foreground uses (a big
// white cloud with a downward arrow), drawn large so the mark still reads at
// 16 px in a taskbar or title bar.
const (
	cloudLeftX, cloudLeftY, cloudLeftR    = 382.4, 524.0, 131.76
	cloudRightX, cloudRightY, cloudRightR = 654.56, 531.56, 127.44
	cloudTopX, cloudTopY, cloudTopR       = 512.0, 437.6, 162.0
	cloudBaseX0, cloudBaseY0              = 283.04, 524.0
	cloudBaseX1, cloudBaseY1, cloudBaseR  = 740.96, 675.2, 77.76
)

const (
	arrowShaftX0, arrowShaftY0              = 481.76, 439.76
	arrowShaftX1, arrowShaftY1, arrowShaftR = 542.24, 540.2, 15.0
	arrowHeadX0, arrowHeadX1, arrowHeadY    = 429.92, 594.08, 529.4
	arrowTipX, arrowTipY                    = 512.0, 642.8
)

type vec struct{ r, g, b float64 }

func rgb(r, g, b float64) vec { return vec{r / 255, g / 255, b / 255} }

func mix(a, b vec, t float64) vec {
	return vec{a.r + (b.r-a.r)*t, a.g + (b.g-a.g)*t, a.b + (b.b-a.b)*t}
}

// squircle is the signed distance, roughly, to the tile's body.
func squircle(x, y float64) float64 {
	const n = 5.0
	x, y = math.Abs(x-512), math.Abs(y-512)
	return math.Pow(math.Pow(x, n)+math.Pow(y, n), 1/n) - body
}

func smoothstep(a, b, x float64) float64 {
	t := math.Max(0, math.Min(1, (x-a)/(b-a)))
	return t * t * (3 - 2*t)
}

func clamp(v, lo, hi float64) float64 { return math.Max(lo, math.Min(hi, v)) }

// smin is the polynomial smooth minimum: it joins two distance fields with a
// fillet of radius k instead of a hard crease, so the cloud's lobes meet in
// soft curves.
func smin(a, b, k float64) float64 {
	h := clamp(0.5+0.5*(b-a)/k, 0, 1)
	return b*(1-h) + a*h - k*h*(1-h)
}

func sdCircle(x, y, cx, cy, r float64) float64 { return math.Hypot(x-cx, y-cy) - r }

// sdRoundBox is the signed distance to an axis-aligned rounded rectangle.
func sdRoundBox(x, y, x0, y0, x1, y1, r float64) float64 {
	cx, cy := (x0+x1)/2, (y0+y1)/2
	hx, hy := (x1-x0)/2-r, (y1-y0)/2-r
	dx := math.Max(math.Abs(x-cx)-hx, 0)
	dy := math.Max(math.Abs(y-cy)-hy, 0)
	return math.Hypot(dx, dy) - r
}

func sdSegment(x, y, ax, ay, bx, by float64) float64 {
	pax, pay := x-ax, y-ay
	bax, bay := bx-ax, by-ay
	h := clamp((pax*bax+pay*bay)/(bax*bax+bay*bay), 0, 1)
	return math.Hypot(pax-bax*h, pay-bay*h)
}

// sdTriangle is the exact distance to a triangle, negative inside.
func sdTriangle(x, y, ax, ay, bx, by, cx, cy float64) float64 {
	d := math.Min(
		sdSegment(x, y, ax, ay, bx, by),
		math.Min(sdSegment(x, y, bx, by, cx, cy), sdSegment(x, y, cx, cy, ax, ay)),
	)
	c1 := (bx-ax)*(y-ay) - (by-ay)*(x-ax)
	c2 := (cx-bx)*(y-by) - (cy-by)*(x-bx)
	c3 := (ax-cx)*(y-cy) - (ay-cy)*(x-cx)
	if (c1 >= 0 && c2 >= 0 && c3 >= 0) || (c1 <= 0 && c2 <= 0 && c3 <= 0) {
		return -d
	}
	return d
}

// sdCloud is the positive-outside distance to the cloud: three circles and a
// rounded base merged with smooth unions.
func sdCloud(x, y float64) float64 {
	d := sdCircle(x, y, cloudLeftX, cloudLeftY, cloudLeftR)
	d = smin(d, sdCircle(x, y, cloudRightX, cloudRightY, cloudRightR), 26)
	d = smin(d, sdCircle(x, y, cloudTopX, cloudTopY, cloudTopR), 26)
	d = smin(d, sdRoundBox(x, y, cloudBaseX0, cloudBaseY0, cloudBaseX1, cloudBaseY1, cloudBaseR), 20)
	return d
}

// sdArrow is the positive-outside distance to the downward arrow: a rounded
// shaft smoothly joined to the head triangle.
func sdArrow(x, y float64) float64 {
	shaft := sdRoundBox(x, y, arrowShaftX0, arrowShaftY0, arrowShaftX1, arrowShaftY1, arrowShaftR)
	head := sdTriangle(x, y, arrowHeadX0, arrowHeadY, arrowHeadX1, arrowHeadY, arrowTipX, arrowTipY)
	return smin(shaft, head, 7)
}

// paint composites colour c with alpha a over the premultiplied pixel p.
func paint(p *[4]float64, c vec, a float64) {
	p[0] = c.r*a + p[0]*(1-a)
	p[1] = c.g*a + p[1]*(1-a)
	p[2] = c.b*a + p[2]*(1-a)
	p[3] = a + p[3]*(1-a)
}

// sample is the premultiplied colour of the icon at a point.
func sample(x, y float64) [4]float64 {
	var p [4]float64
	// The body's shadow, soft and a little below it.
	if a := 0.30 * (1 - smoothstep(-24, 36, squircle(x, y-14))); a > 0 {
		paint(&p, vec{}, a)
	}
	if squircle(x, y) > 0 {
		return p
	}
	// The blue tile, its accent gradient running top to bottom.
	paint(&p, mix(top, bottom, smoothstep(100, 924, y)), 1)
	// The white cloud, with the arrow cut in the tile's mid-tone.
	if cloud := 1 - smoothstep(-0.75, 0.75, sdCloud(x, y)); cloud > 0 {
		arrow := 1 - smoothstep(-0.6, 0.6, sdArrow(x, y))
		paint(&p, mix(vec{1, 1, 1}, arrowBlue, arrow), cloud)
	}
	return p
}

// render draws the icon, supersampled ss times per axis, as premultiplied
// RGBA.
func render() *image.RGBA {
	img := image.NewRGBA(image.Rect(0, 0, size, size))
	for py := range size {
		for px := range size {
			var acc [4]float64
			for sy := range ss {
				for sx := range ss {
					s := sample(float64(px)+(float64(sx)+0.5)/ss, float64(py)+(float64(sy)+0.5)/ss)
					for i := range acc {
						acc[i] += s[i]
					}
				}
			}
			o := py*img.Stride + px*4
			for c := range acc {
				img.Pix[o+c] = clamp8(acc[c] / (ss * ss) * 255)
			}
		}
	}
	return img
}

// clamp8 rounds a channel to a byte.
func clamp8(v float64) uint8 { return uint8(math.Round(math.Min(255, math.Max(0, v)))) }

func main() {
	img := render()

	// PNG stores straight alpha, so undo the premultiplication.
	out := image.NewNRGBA(image.Rect(0, 0, size, size))
	for y := range size {
		for x := range size {
			o := y*img.Stride + x*4
			n := y*out.Stride + x*4
			a := img.Pix[o+3]
			out.Pix[n+3] = a
			if a == 0 {
				continue
			}
			for c := range 3 {
				out.Pix[n+c] = uint8(math.Round(float64(img.Pix[o+c]) * 255 / float64(a)))
			}
		}
	}

	if err := os.MkdirAll("resources", 0o755); err != nil {
		log.Fatal(err)
	}
	f, err := os.Create("resources/icon.png")
	if err != nil {
		log.Fatal(err)
	}
	defer f.Close()
	if err := png.Encode(f, out); err != nil {
		log.Fatal(err)
	}
}
