// Command appicon composes the app icon, resources/icon.png: the Baidu
// Netdisk cloud logo (tools/appicon/assets/netdisk_logo.png) centered on a
// white rounded square laid out on macOS's icon grid (an 824 px body in a
// 1024 px canvas, with its shadow). Run it from the repository root after
// changing the drawing.
package main

import (
	"bytes"
	_ "embed"
	"image"
	"image/png"
	"log"
	"math"
	"os"
)

//go:embed assets/netdisk_logo.png
var logoPNG []byte

const (
	size = 1024
	body = 412 // half the white square's side
	ss   = 4   // samples per pixel along each axis

	// The logo's place on the square: its width, about 58 % of the
	// canvas, centered a little above the middle so that its shadow
	// leaves room below it.
	logoW      = 594
	logoCx     = 512
	logoCy     = 504
	shadowDy   = 16   // the logo's shadow falls this far below it
	shadowBlur = 10   // the shadow's gaussian sigma, in pixels
	shadowA    = 0.16 // the shadow's strongest alpha
)

// Colors of the white square from top to bottom, faintly blue at the foot
// so that the cloud reads against it.
var top, bottom = rgb(255, 255, 255), rgb(0xf1, 0xf5, 0xfa)

// shadowTint is the color of the logo's drop shadow, a deep blue-gray.
var shadowTint = rgb(0x25, 0x3d, 0x5c)

type vec struct{ r, g, b float64 }

func rgb(r, g, b float64) vec { return vec{r / 255, g / 255, b / 255} }

func mix(a, b vec, t float64) vec {
	return vec{a.r + (b.r-a.r)*t, a.g + (b.g-a.g)*t, a.b + (b.b-a.b)*t}
}

// squircle is the signed distance, roughly, to the icon's body.
func squircle(x, y float64) float64 {
	const n = 5.0
	x, y = math.Abs(x-512), math.Abs(y-512)
	return math.Pow(math.Pow(x, n)+math.Pow(y, n), 1/n) - body
}

func smoothstep(a, b, x float64) float64 {
	t := math.Max(0, math.Min(1, (x-a)/(b-a)))
	return t * t * (3 - 2*t)
}

// paint composites color c with alpha a over the premultiplied pixel p.
func paint(p *[4]float64, c vec, a float64) {
	p[0] = c.r*a + p[0]*(1-a)
	p[1] = c.g*a + p[1]*(1-a)
	p[2] = c.b*a + p[2]*(1-a)
	p[3] = a + p[3]*(1-a)
}

// sample is the premultiplied color of the white square at a point.
func sample(x, y float64) [4]float64 {
	var p [4]float64
	// The body's shadow, soft and a little below it.
	if a := 0.30 * (1 - smoothstep(-24, 36, squircle(x, y-14))); a > 0 {
		paint(&p, vec{}, a)
	}
	if squircle(x, y) > 0 {
		return p
	}
	paint(&p, mix(top, bottom, smoothstep(100, 924, y)), 1)
	return p
}

// renderBody renders the white square, supersampled ss times per axis, as
// premultiplied RGBA.
func renderBody() *image.RGBA {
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

// catmullRom is the cubic Catmull-Rom kernel, for the logo's resampling.
func catmullRom(t float64) float64 {
	t = math.Abs(t)
	if t < 1 {
		return 1.5*t*t*t - 2.5*t*t + 1
	}
	if t < 2 {
		return -0.5*t*t*t + 2.5*t*t - 4*t + 2
	}
	return 0
}

// premultiply turns src's straight RGBA premultiplied, so that resampling
// a translucent edge cannot bleed its unused color into its neighbours.
func premultiply(src *image.NRGBA) *image.NRGBA {
	out := image.NewNRGBA(src.Rect)
	for y := src.Rect.Min.Y; y < src.Rect.Max.Y; y++ {
		for x := src.Rect.Min.X; x < src.Rect.Max.X; x++ {
			o := y*src.Stride + x*4
			a := float64(src.Pix[o+3]) / 255
			for c := range 3 {
				out.Pix[o+c] = uint8(math.Round(float64(src.Pix[o+c]) * a))
			}
			out.Pix[o+3] = src.Pix[o+3]
		}
	}
	return out
}

// resample scales src to dw × dh with the Catmull-Rom filter in
// premultiplied space, so that translucent edges keep no halo. It returns
// premultiplied RGBA.
func resample(src *image.NRGBA, dw, dh int) *image.RGBA {
	sw, sh := src.Rect.Dx(), src.Rect.Dy()
	// A row of premultiplied samples.
	line := func(src *image.NRGBA, y int) []float64 {
		px := src.Pix[y*src.Stride : y*src.Stride+sw*4]
		out := make([]float64, dw*4)
		for dx := range dw {
			// The source coordinate this destination pixel samples
			// around, and the four taps the kernel weighs.
			sx := (float64(dx)+0.5)*float64(sw)/float64(dw) - 0.5
			base := int(math.Floor(sx))
			var acc [4]float64
			for i := base - 1; i <= base+2; i++ {
				ci := min(max(i, 0), sw-1)
				w := catmullRom(sx - float64(i))
				acc[0] += float64(px[ci*4+0]) * w
				acc[1] += float64(px[ci*4+1]) * w
				acc[2] += float64(px[ci*4+2]) * w
				acc[3] += float64(px[ci*4+3]) * w
			}
			for c := range acc {
				out[dx*4+c] = acc[c]
			}
		}
		return out
	}
	tmp := make([][]float64, dh)
	for dy := range dh {
		sy := (float64(dy)+0.5)*float64(sh)/float64(dh) - 0.5
		base := int(math.Floor(sy))
		rows := [4][]float64{
			line(src, min(max(base-1, 0), sh-1)),
			line(src, min(max(base, 0), sh-1)),
			line(src, min(max(base+1, 0), sh-1)),
			line(src, min(max(base+2, 0), sh-1)),
		}
		tmp[dy] = make([]float64, dw*4)
		for dx := range dw {
			var acc [4]float64
			for r := range 4 {
				w := catmullRom(sy - float64(base-1+r))
				for c := range 4 {
					acc[c] += rows[r][dx*4+c] * w
				}
			}
			copy(tmp[dy][dx*4:dx*4+4], acc[:])
		}
	}
	out := image.NewRGBA(image.Rect(0, 0, dw, dh))
	for dy := range dh {
		for dx := range dw {
			o := dy*out.Stride + dx*4
			for c := range 4 {
				out.Pix[o+c] = clamp8(tmp[dy][dx*4+c])
			}
		}
	}
	return out
}

// clamp8 rounds a premultiplied channel to a byte, catching the filter's
// overshoot on the hard edges of the source logo.
func clamp8(v float64) uint8 { return uint8(math.Round(math.Min(255, math.Max(0, v)))) }

// blur returns the alpha channel of src blurred with a gaussian of sigma
// sigma, as floats.
func blur(src *image.RGBA, sigma float64) []float64 {
	w, h := src.Rect.Dx(), src.Rect.Dy()
	a := make([]float64, w*h)
	for y := range h {
		for x := range w {
			a[y*w+x] = float64(src.Pix[y*src.Stride+x*4+3])
		}
	}
	r := int(math.Ceil(sigma * 3))
	var k []float64
	for i := -r; i <= r; i++ {
		k = append(k, math.Exp(-float64(i*i)/(2*sigma*sigma)))
	}
	var sum float64
	for _, v := range k {
		sum += v
	}
	tmp := make([]float64, w*h)
	for y := range h {
		for x := range w {
			var acc float64
			for i := -r; i <= r; i++ {
				ci := min(max(x+i, 0), w-1)
				acc += a[y*w+ci] * k[i+r]
			}
			tmp[y*w+x] = acc / sum
		}
	}
	out := make([]float64, w*h)
	for y := range h {
		for x := range w {
			var acc float64
			for i := -r; i <= r; i++ {
				ri := min(max(y+i, 0), h-1)
				acc += tmp[ri*w+x] * k[i+r]
			}
			out[y*w+x] = acc / sum
		}
	}
	return out
}

func main() {
	logo, err := png.Decode(bytes.NewReader(logoPNG))
	if err != nil {
		log.Fatal(err)
	}
	src := logo.(*image.NRGBA)
	h := int(math.Round(float64(logoW) * float64(src.Rect.Dy()) / float64(src.Rect.Dx())))
	cloud := resample(premultiply(src), logoW, h)

	// The logo's drop shadow: its alpha, blurred and pushed down a
	// little, tinted, then the logo itself over the white square.
	img := renderBody()
	sa := blur(cloud, shadowBlur)
	drop := image.NewRGBA(image.Rect(0, 0, logoW, h))
	for y := range h {
		for x := range logoW {
			// Keep the shadow outside the logo: subtract its own
			// alpha from the blurred mask, so that it never bleeds
			// through a translucent edge pixel.
			a := max(sa[y*logoW+x]/255-float64(cloud.Pix[y*cloud.Stride+x*4+3])/255, 0) * shadowA
			if a > 0 {
				drop.Pix[y*drop.Stride+x*4+0] = uint8(math.Round(shadowTint.r * a * 255))
				drop.Pix[y*drop.Stride+x*4+1] = uint8(math.Round(shadowTint.g * a * 255))
				drop.Pix[y*drop.Stride+x*4+2] = uint8(math.Round(shadowTint.b * a * 255))
				drop.Pix[y*drop.Stride+x*4+3] = uint8(math.Round(a * 255))
			}
		}
	}
	over(img, drop, logoCx-logoW/2, logoCy-h/2+shadowDy)
	over(img, cloud, logoCx-logoW/2, logoCy-h/2)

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

// over composites premultiplied src onto dst, its top left corner at dx, dy.
func over(dst, src *image.RGBA, dx, dy int) {
	for y := range src.Rect.Dy() {
		py := dy + y
		if py < 0 || py >= size {
			continue
		}
		for x := range src.Rect.Dx() {
			px := dx + x
			if px < 0 || px >= size {
				continue
			}
			s := src.Pix[y*src.Stride+x*4:]
			sa := float64(s[3]) / 255
			if sa == 0 {
				continue
			}
			o := py*dst.Stride + px*4
			for c := range 3 {
				dst.Pix[o+c] = clamp8(float64(s[c]) + float64(dst.Pix[o+c])*(1-sa))
			}
			dst.Pix[o+3] = clamp8(sa*255 + float64(dst.Pix[o+3])*(1-sa))
		}
	}
}
