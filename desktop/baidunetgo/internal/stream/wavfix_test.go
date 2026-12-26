package stream

import (
	"bytes"
	"encoding/binary"
	"io"
	"math/rand"
	"net/http"
	"testing"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/fakepan"
)

// wavBytes builds a one second PCM WAV with the given fmt fields and blockAlign
// as written (which may be the wrong value a broken encoder leaves).
func wavBytes(format, channels, bits, blockAlign uint16) []byte {
	const rate = 48000
	dataSize := uint32(rate * 1)
	var b bytes.Buffer
	write := func(v any) { binary.Write(&b, binary.LittleEndian, v) }
	b.WriteString("RIFF")
	write(uint32(36 + dataSize))
	b.WriteString("WAVE")
	b.WriteString("fmt ")
	write(uint32(16))
	write(format)
	write(channels)
	write(uint32(rate))
	write(uint32(rate * 2))
	write(blockAlign)
	write(bits)
	b.WriteString("data")
	write(dataSize)
	payload := make([]byte, dataSize)
	rand.New(rand.NewSource(3)).Read(payload)
	b.Write(payload)
	return b.Bytes()
}

func blockAlignAt(t *testing.T, data []byte) uint16 {
	t.Helper()
	// The fixture's fmt chunk starts at 12 and its blockAlign is the sixth
	// 16-bit field of its body.
	if len(data) < 36 {
		t.Fatalf("file too short: %d bytes", len(data))
	}
	return binary.LittleEndian.Uint16(data[32:34])
}

func TestFixWAVHeaderRepairsBlockAlign(t *testing.T) {
	broken := wavBytes(1, 2, 16, 2) // stereo 16-bit written with blockAlign 2
	if got := blockAlignAt(t, broken); got != 2 {
		t.Fatalf("fixture blockAlign = %d, want 2", got)
	}
	fixed := fixWAVHeader(broken, "/音乐/广播.wav")
	if got := blockAlignAt(t, fixed); got != 4 {
		t.Errorf("fixed blockAlign = %d, want 4", got)
	}
	if len(fixed) != len(broken) {
		t.Errorf("length changed: %d -> %d", len(broken), len(fixed))
	}
	want := append([]byte(nil), broken...)
	binary.LittleEndian.PutUint16(want[32:34], 4)
	if !bytes.Equal(fixed, want) {
		t.Error("bytes other than blockAlign changed")
	}
	if &fixed[0] == &broken[0] {
		t.Error("the caller's buffer was modified in place")
	}
}

func TestFixWAVHeaderLeavesGoodFilesAlone(t *testing.T) {
	cases := []struct {
		name string
		data []byte
	}{
		{"already right", wavBytes(1, 2, 16, 4)},
		{"mono 8-bit", wavBytes(1, 1, 8, 1)},
		{"24-bit stereo", wavBytes(1, 2, 24, 6)},
		{"float stereo", wavBytes(3, 2, 32, 8)},
		// ADPCM's blockAlign is the codec's packet size, not channels ×
		// bits / 8: 256 is legal and must not be "corrected".
		{"ima adpcm", wavBytes(0x11, 1, 4, 256)},
		{"not a wav", []byte("RIFF....WAVEfmt not really")},
		{"mp3 name", wavBytes(1, 2, 16, 2)},
	}
	for _, tc := range cases {
		name := "/音乐/a.wav"
		if tc.name == "mp3 name" {
			name = "/音乐/a.mp3"
		}
		got := fixWAVHeader(tc.data, name)
		if len(got) != len(tc.data) || !bytes.Equal(got, tc.data) {
			t.Errorf("%s: header was rewritten", tc.name)
		}
	}
}

// TestFixWAVHeaderSkipsLeadingChunks covers encoders that put a JUNK or fact
// chunk before fmt: the field is still found by walking the chunk list.
func TestFixWAVHeaderSkipsLeadingChunks(t *testing.T) {
	const rate = 48000
	dataSize := uint32(rate)
	var b bytes.Buffer
	write := func(v any) { binary.Write(&b, binary.LittleEndian, v) }
	b.WriteString("RIFF")
	write(uint32(4 + 16 + 8 + 36 + dataSize))
	b.WriteString("WAVE")
	b.WriteString("JUNK")
	write(uint32(4))
	b.WriteString("abcd")
	b.WriteString("fmt ")
	write(uint32(16))
	write(uint16(1))
	write(uint16(2))
	write(uint32(rate))
	write(uint32(rate))
	write(uint16(2)) // wrong blockAlign
	write(uint16(16))
	b.WriteString("data")
	write(dataSize)
	b.Write(make([]byte, dataSize))

	fixed := fixWAVHeader(b.Bytes(), "x.wav")
	if got := binary.LittleEndian.Uint16(fixed[44:46]); got != 4 {
		t.Errorf("blockAlign = %d, want 4", got)
	}
}

// TestServerServesFixedWAV checks the correction end to end through the
// loopback server: a broken WAV plays, a .wav-named file that is not a WAV is
// passed through untouched, and the length and rest of the bytes stay exact.
func TestServerServesFixedWAV(t *testing.T) {
	broken := wavBytes(1, 2, 16, 2)
	other := []byte("not a wave at all")
	srv := fakepan.New()
	defer srv.Close()
	srv.Add(fakepan.Node{Path: "/音乐/广播.wav", Data: broken, Category: 2})
	srv.Add(fakepan.Node{Path: "/音乐/假.wav", Data: other, Category: 2})
	c := baidu.OpenAt(baidu.Credentials{BDUSS: "x", UID: 1}, srv.URL)
	s, err := Start(c, baidu.Expired)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()

	get := func(u, rng string) []byte {
		req, _ := http.NewRequest("GET", u, nil)
		if rng != "" {
			req.Header.Set("Range", rng)
		}
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		data, err := io.ReadAll(resp.Body)
		if err != nil {
			t.Fatal(err)
		}
		return data
	}

	for _, rng := range []string{"", "bytes=0-"} {
		got := get(s.URL("/音乐/广播.wav", int64(len(broken))), rng)
		if len(got) != len(broken) {
			t.Fatalf("range %q: %d bytes, want %d", rng, len(got), len(broken))
		}
		if !bytes.Equal(got[36:], broken[36:]) {
			t.Errorf("range %q: samples differ", rng)
		}
		if align := binary.LittleEndian.Uint16(got[32:34]); align != 4 {
			t.Errorf("range %q: served blockAlign = %d, want 4", rng, align)
		}
	}

	got := get(s.URL("/音乐/假.wav", int64(len(other))), "")
	if !bytes.Equal(got, other) {
		t.Errorf("a non-WAV file under a .wav name was changed: %q", got)
	}
}
