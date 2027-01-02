package selftest

import (
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"math"
)

// wavPCM decodes uncompressed PCM (8/16/24/32-bit int) or IEEE float32 RIFF
// WAVE data incrementally from r. It exists so the desktop self-test can keep
// exercising streaming audio playback without linking a UI toolkit's audio
// package.
type wavPCM struct {
	r             io.Reader
	formatTag     uint16
	channels      int
	sampleRate    int
	bits          int
	blockAlign    int
	remaining     int64
	consumedBytes int64
	err           error
}

func newWAVPCM(r io.Reader) (*wavPCM, error) {
	hdr := make([]byte, 12)
	if _, err := io.ReadFull(r, hdr); err != nil {
		return nil, fmt.Errorf("读取 WAV 头失败：%w", err)
	}
	if string(hdr[0:4]) != "RIFF" || string(hdr[8:12]) != "WAVE" {
		return nil, errors.New("不是 RIFF/WAVE 音频")
	}
	d := &wavPCM{r: r}
	haveFmt, haveData := false, false
	chunkHdr := make([]byte, 8)
	for !(haveFmt && haveData) {
		if _, err := io.ReadFull(r, chunkHdr); err != nil {
			return nil, fmt.Errorf("读取 WAV 数据块失败：%w", err)
		}
		id := string(chunkHdr[0:4])
		size := int64(binary.LittleEndian.Uint32(chunkHdr[4:8]))
		body := make([]byte, size)
		if id == "data" {
			if !haveFmt {
				return nil, errors.New("WAV data 块出现在 fmt 之前")
			}
			d.remaining = size
			haveData = true
			break
		}
		if _, err := io.ReadFull(r, body); err != nil {
			return nil, fmt.Errorf("读取 WAV %s 块失败：%w", id, err)
		}
		if size%2 == 1 {
			if _, err := io.CopyN(io.Discard, r, 1); err != nil {
				return nil, fmt.Errorf("读取 WAV 对齐字节失败：%w", err)
			}
		}
		if id == "fmt " {
			if len(body) < 16 {
				return nil, errors.New("WAV fmt 块太短")
			}
			d.formatTag = binary.LittleEndian.Uint16(body[0:2])
			d.channels = int(binary.LittleEndian.Uint16(body[2:4]))
			d.sampleRate = int(binary.LittleEndian.Uint32(body[4:8]))
			d.bits = int(binary.LittleEndian.Uint16(body[14:16]))
			d.blockAlign = int(binary.LittleEndian.Uint16(body[12:14]))
			haveFmt = true
		}
	}
	if d.channels < 1 || d.sampleRate < 1 {
		return nil, errors.New("WAV 声道数或采样率无效")
	}
	bytesPerSample := d.bits / 8
	if d.bits%8 != 0 || bytesPerSample < 1 || d.bits > 32 {
		return nil, fmt.Errorf("不支持的 WAV 位深：%d", d.bits)
	}
	if d.formatTag != 1 && !(d.formatTag == 3 && d.bits == 32) {
		return nil, fmt.Errorf("不支持的 WAV 编码格式：0x%x", d.formatTag)
	}
	wantAlign := d.channels * bytesPerSample
	if d.blockAlign != wantAlign {
		// Match the loopback server's lenient fix for broken blockAlign fields.
		d.blockAlign = wantAlign
	}
	return d, nil
}

func (d *wavPCM) SampleRate() int { return d.sampleRate }

// Len returns the total number of sample frames in the stream.
func (d *wavPCM) Len() int64 {
	if d.blockAlign <= 0 {
		return 0
	}
	return (d.remaining + d.consumedBytes) / int64(d.blockAlign)
}

func (d *wavPCM) Format() string {
	switch d.formatTag {
	case 3:
		return fmt.Sprintf("WAV 浮点 %d-bit %d Hz", d.bits, d.sampleRate)
	default:
		return fmt.Sprintf("WAV PCM %d-bit %d Hz", d.bits, d.sampleRate)
	}
}

// Read fills dst with mono samples (channel 0 of each frame) in [-1, 1].
func (d *wavPCM) Read(dst []float32) (int, error) {
	if len(dst) == 0 {
		return 0, nil
	}
	frame := make([]byte, d.blockAlign)
	n := 0
	for n < len(dst) {
		if d.err != nil {
			return n, d.err
		}
		if d.remaining < int64(d.blockAlign) {
			d.err = io.EOF
			return n, io.EOF
		}
		if _, err := io.ReadFull(d.r, frame); err != nil {
			d.err = err
			if n > 0 {
				return n, nil
			}
			return 0, err
		}
		d.remaining -= int64(d.blockAlign)
		d.consumedBytes += int64(d.blockAlign)
		dst[n] = d.decodeSample(frame)
		n++
	}
	return n, nil
}

func (d *wavPCM) decodeSample(frame []byte) float32 {
	bps := d.bits / 8
	if d.formatTag == 3 {
		bits := binary.LittleEndian.Uint32(frame[:4])
		return math.Float32frombits(bits)
	}
	switch bps {
	case 1:
		return (float32(frame[0]) - 128) / 128
	case 2:
		v := int16(binary.LittleEndian.Uint16(frame[:2]))
		return float32(v) / 32768
	case 3:
		v := int32(frame[0]) | int32(frame[1])<<8 | int32(frame[2])<<16
		if v&0x800000 != 0 {
			v |= ^0xFFFFFF
		}
		return float32(v) / 8388608
	case 4:
		v := int32(binary.LittleEndian.Uint32(frame[:4]))
		return float32(v) / 2147483648.0
	}
	return 0
}
