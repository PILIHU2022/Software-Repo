package service

import "testing"

// TestImageMimeFor covers the picture types Preview can classify as images
// and the Content-Type it hands the front end.
func TestImageMimeFor(t *testing.T) {
	tests := []struct {
		ext  string
		want string
	}{
		{".jpg", "image/jpeg"},
		{".jpeg", "image/jpeg"},
		{".jpe", "image/jpeg"},
		{".jfif", "image/jpeg"},
		{".pjp", "image/jpeg"},
		{".png", "image/png"},
		{".gif", "image/gif"},
		{".webp", "image/webp"},
		{".bmp", "image/bmp"},
		{".avif", "image/avif"},
		{".heic", "image/heic"},
		{".heif", "image/heif"},
		{".tif", "image/tiff"},
		{".tiff", "image/tiff"},
		{".svg", "image/svg+xml"},
	}
	for _, tt := range tests {
		if !imageExtensions[tt.ext] {
			t.Errorf("imageExtensions[%q] = false, want true", tt.ext)
		}
		if got := mimeFor(tt.ext); got != tt.want {
			t.Errorf("mimeFor(%q) = %q, want %q", tt.ext, got, tt.want)
		}
	}
}

// TestEveryImageExtensionHasMime guards the two tables from drifting: an
// image Preview would otherwise return an empty MIME, which Flutter hands to
// Android's chooser as */*.
func TestEveryImageExtensionHasMime(t *testing.T) {
	for ext := range imageExtensions {
		if got := mimeFor(ext); got == "" {
			t.Errorf("imageExtensions has %q but mimeFor(%q) is empty", ext, ext)
		}
	}
}

func TestMimeForUnknown(t *testing.T) {
	if got := mimeFor(".unknownext"); got != "" {
		t.Errorf("mimeFor(.unknownext) = %q, want empty", got)
	}
}

// TestAudioMimeFor covers the audio types Preview classifies as audio and the
// MIME the in-app player is handed. .wav must stay audio/wav: ExoPlayer's
// WavExtractor answers to it, and the loopback stream server sends the same
// Content-Type.
func TestAudioMimeFor(t *testing.T) {
	tests := []struct {
		ext  string
		want string
	}{
		{".mp3", "audio/mpeg"},
		{".wav", "audio/wav"},
		{".flac", "audio/flac"},
		{".ogg", "audio/ogg"},
		{".opus", "audio/ogg"},
		{".m4a", "audio/mp4"},
		{".aac", "audio/aac"},
	}
	for _, tt := range tests {
		if !audioExtensions[tt.ext] {
			t.Errorf("audioExtensions[%q] = false, want true", tt.ext)
		}
		if got := mimeFor(tt.ext); got != tt.want {
			t.Errorf("mimeFor(%q) = %q, want %q", tt.ext, got, tt.want)
		}
	}
}

// TestEveryAudioExtensionHasMime guards the two tables from drifting: an audio
// Preview without a MIME would make ExoPlayer fall back to sniffing the
// extension alone.
func TestEveryAudioExtensionHasMime(t *testing.T) {
	for ext := range audioExtensions {
		if got := mimeFor(ext); got == "" {
			t.Errorf("audioExtensions has %q but mimeFor(%q) is empty", ext, ext)
		}
	}
}
