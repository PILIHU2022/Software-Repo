package selftest

import (
	"bytes"
	"encoding/binary"
	"io"
	"math"
	"testing"
)

func testWAVData(rate, channels, frames int) []byte {
	var b bytes.Buffer
	blockAlign := channels * 2
	dataSize := frames * blockAlign
	w := func(v any) { _ = binary.Write(&b, binary.LittleEndian, v) }
	b.WriteString("RIFF")
	w(uint32(36 + dataSize))
	b.WriteString("WAVEfmt ")
	w(uint32(16))
	w(uint16(1))
	w(uint16(channels))
	w(uint32(rate))
	w(uint32(rate * blockAlign))
	w(uint16(blockAlign))
	w(uint16(16))
	b.WriteString("data")
	w(uint32(dataSize))
	for i := 0; i < frames; i++ {
		for c := 0; c < channels; c++ {
			w(int16(1000 + i*10 + c*500))
		}
	}
	return b.Bytes()
}

func TestWAVPCMDecode(t *testing.T) {
	raw := testWAVData(22050, 2, 5000)
	dec, err := newWAVPCM(bytes.NewReader(raw))
	if err != nil {
		t.Fatal(err)
	}
	if dec.SampleRate() != 22050 || dec.Len() != 5000 {
		t.Fatalf("rate=%d len=%d", dec.SampleRate(), dec.Len())
	}
	buf := make([]float32, 4096)
	n, err := dec.Read(buf)
	if err != nil || n != 4096 {
		t.Fatalf("read n=%d err=%v", n, err)
	}
	if math.Abs(float64(buf[0]-float32(1000)/32768)) > 1e-5 {
		t.Fatalf("sample[0] = %f", buf[0])
	}
	// Remaining 904 frames must be delivered on the next call, then io.EOF.
	n, err = dec.Read(buf)
	if n != 904 {
		t.Fatalf("tail read n=%d, want 904 (err=%v)", n, err)
	}
	if _, err = dec.Read(buf); err != io.EOF {
		t.Fatalf("expected EOF after full stream, got %v", err)
	}
}

func TestWAVPCMRejectsNonWave(t *testing.T) {
	if _, err := newWAVPCM(bytes.NewReader([]byte("not a wav file at all"))); err == nil {
		t.Fatal("expected error for non-WAV input")
	}
}
