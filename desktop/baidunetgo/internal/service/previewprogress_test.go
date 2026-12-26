package service

import (
	"errors"
	"strings"
	"testing"
	"time"
)

// TestReadPreviewReportsPartialBytes exercises the wiring Preview and
// openPDF use: a source that reports bytes in pieces is seen mid-download
// by the progress endpoint, not only once the preview is ready.
func TestReadPreviewReportsPartialBytes(t *testing.T) {
	s := &Service{}
	var midway []PreviewProgress
	data, err := s.readPreview("预览", "/文档/x.txt", 1000, func(report func(done int64)) ([]byte, error) {
		report(250)
		midway = append(midway, s.PreviewProgress("/文档/x.txt"))
		time.Sleep(2 * time.Millisecond) // a slow read, not an instant one
		report(700)
		midway = append(midway, s.PreviewProgress("/文档/x.txt"))
		return []byte("body"), nil
	})
	if err != nil {
		t.Fatalf("readPreview: %v", err)
	}
	if string(data) != "body" {
		t.Errorf("data = %q", data)
	}
	if len(midway) != 2 {
		t.Fatalf("mid-download polls = %d", len(midway))
	}
	if midway[0].Phase != PreviewFetching || midway[0].Done != 250 || midway[0].Percent != 25 {
		t.Errorf("first partial poll = %+v", midway[0])
	}
	if midway[1].Done != 700 || midway[1].Percent != 70 {
		t.Errorf("second partial poll = %+v", midway[1])
	}
	if midway[1].Total != 1000 {
		t.Errorf("total = %d, want 1000", midway[1].Total)
	}
	// The helper leaves a successful download in fetching; Preview finishes
	// text at once and openPDF marks parsing first.
	if got := s.PreviewProgress("/文档/x.txt"); got.Phase != PreviewFetching {
		t.Errorf("phase after readPreview = %q, want %q", got.Phase, PreviewFetching)
	}
	s.preview.finish("/文档/x.txt")
	if got := s.PreviewProgress("/文档/x.txt"); got.Phase != PreviewReady || got.Percent != 100 {
		t.Errorf("ready = %+v", got)
	}

	// A failed download is recorded with the wrapped message.
	_, err = s.readPreview("预览", "/文档/y.txt", 10, func(report func(done int64)) ([]byte, error) {
		report(5)
		return nil, errors.New("网络断了")
	})
	if err == nil || !strings.Contains(err.Error(), "预览失败") {
		t.Fatalf("error = %v, want a wrapped preview failure", err)
	}
	got := s.PreviewProgress("/文档/y.txt")
	if got.Phase != PreviewError || got.Done != 5 || got.Percent != 50 {
		t.Errorf("failed progress = %+v", got)
	}
	if !strings.Contains(got.Error, "网络断了") {
		t.Errorf("failure message = %q, want the cause", got.Error)
	}
}
