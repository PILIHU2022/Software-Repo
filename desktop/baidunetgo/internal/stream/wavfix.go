package stream

import (
	"encoding/binary"
	"path"
	"strings"
)

// fixWAVHeader repairs the one inconsistency some WAV encoders leave in their
// `fmt ` chunk: a blockAlign (bytes a frame) that does not match
// channels × bitsPerSample / 8, even though the same chunk's byteRate is
// computed as if it did. Strict readers reject such a file as a malformed
// container — Media3's WavExtractor says "Expected block size: 4; got: 2" and
// ExoPlayer then reports ERROR_CODE_PARSING_CONTAINER_MALFORMED — while most
// players ignore the field and play it fine.
//
// The loopback server rewrites that one field on the way out (the file on the
// netdisk is never touched, and the length does not change), so a phone can
// play a recording that a broadcast system, an older encoder or a trimming
// tool wrote this way. Only PCM, IEEE float and WAVE_FORMAT_EXTENSIBLE files
// are touched: other formats' blockAlign (ADPCM's, say) is a codec's own
// packet size, not channels × bits / 8.
//
// data is the first chunk of the file, header included; it is returned as is
// when nothing needs fixing, otherwise a fixed copy is returned.
func fixWAVHeader(data []byte, name string) []byte {
	if !strings.EqualFold(path.Ext(name), ".wav") {
		return data
	}
	if len(data) < 12 || string(data[0:4]) != "RIFF" || string(data[8:12]) != "WAVE" {
		return data
	}
	for off := 12; off+8 <= len(data); {
		id := string(data[off : off+4])
		size := int64(binary.LittleEndian.Uint32(data[off+4 : off+8]))
		body := off + 8
		switch id {
		case "fmt ":
			if size < 16 || body+16 > len(data) {
				return data
			}
			format := binary.LittleEndian.Uint16(data[body:])
			channels := int(binary.LittleEndian.Uint16(data[body+2:]))
			bits := int(binary.LittleEndian.Uint16(data[body+14:]))
			blockAlign := binary.LittleEndian.Uint16(data[body+12:])
			// 1 = PCM, 3 = IEEE float, 0xFFFE = WAVE_FORMAT_EXTENSIBLE
			// (whose own sub-format is PCM or float in practice).
			if format != 1 && format != 3 && format != 0xFFFE {
				return data
			}
			if channels < 1 || channels > 8 || (bits != 8 && bits != 16 && bits != 24 && bits != 32) {
				return data
			}
			want := channels * bits / 8
			if int(blockAlign) == want {
				return data
			}
			out := make([]byte, len(data))
			copy(out, data)
			binary.LittleEndian.PutUint16(out[body+12:], uint16(want))
			return out
		case "data":
			// No `fmt ` before the samples: nothing safe to correct.
			return data
		}
		if size < 0 {
			return data
		}
		off = body + int(size)
		if size%2 == 1 {
			off++ // chunks are word aligned
		}
	}
	return data
}
