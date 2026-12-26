package service

import (
	"bytes"
	"context"
	"errors"
	"image/png"
	"path"
	"strings"
	"sync"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/pdf"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/remote"
)

// pdfCache keeps the last opened document so paging through a preview does
// not re-download and re-parse it for every page.
var pdfCache = struct {
	mu   sync.Mutex
	path string
	doc  *pdf.Doc
	at   time.Time
}{}

// pdfCacheAge is how long the cached document is reused.
const pdfCacheAge = 5 * time.Minute

// PDFDoc is what a PDF preview shows first.
type PDFDoc struct {
	Pages [][2]float64 `json:"pages"` // each page's width and height in points
	Count int          `json:"count"`
}

// openPDF fetches the file into memory and opens it with PDFium, reusing
// the cached document when it is the same file.
func (s *Service) openPDF(p string) (*pdf.Doc, error) {
	p = cleanPath(p)
	pdfCache.mu.Lock()
	defer pdfCache.mu.Unlock()
	if pdfCache.doc != nil && pdfCache.path == p && time.Since(pdfCache.at) < pdfCacheAge {
		return pdfCache.doc, nil
	}
	if pdfCache.doc != nil {
		pdfCache.doc.Close()
		pdfCache.doc = nil
	}
	c, err := s.client()
	if err != nil {
		s.preview.begin(p, 0)
		s.preview.fail(p, err)
		return nil, err
	}
	f, err := s.fileAt(p)
	if err != nil {
		s.preview.begin(p, 0)
		s.preview.fail(p, err)
		return nil, err
	}
	limit := int64(200) << 20 // 200 MiB is plenty for a PDF to preview
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	data, err := s.readPreview("读取 PDF", p, f.Size, func(report func(done int64)) ([]byte, error) {
		return remote.ReadAll(ctx, c, func(err error) bool {
			return errors.Is(err, baidu.ErrNotLoggedIn)
		}, p, f.Size, limit, report)
	})
	if err != nil {
		return nil, err
	}
	s.preview.setPhase(p, PreviewParsing)
	doc, err := pdf.Open(ctx, data)
	if err != nil {
		s.preview.fail(p, err)
		return nil, err
	}
	s.preview.finish(p)
	pdfCache.path, pdfCache.doc, pdfCache.at = p, doc, time.Now()
	return doc, nil
}

// PDFInfo returns a PDF's page count and sizes.
func (s *Service) PDFInfo(p string) (*PDFDoc, error) {
	doc, err := s.openPDF(p)
	if err != nil {
		return nil, err
	}
	out := &PDFDoc{Count: len(doc.Pages), Pages: make([][2]float64, 0, len(doc.Pages))}
	for _, pg := range doc.Pages {
		out.Pages = append(out.Pages, [2]float64{pg.Width, pg.Height})
	}
	return out, nil
}

// PDFPage renders page index (from 0) width pixels wide as a PNG.
func (s *Service) PDFPage(p string, index, width int) ([]byte, error) {
	if width <= 0 {
		width = 1200
	}
	if width > 3000 {
		width = 3000
	}
	doc, err := s.openPDF(p)
	if err != nil {
		return nil, err
	}
	if index < 0 || index >= len(doc.Pages) {
		return nil, errors.New("没有这一页")
	}
	img, err := doc.Render(index, width)
	if err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	if err := png.Encode(&buf, img); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

// isPDF reports whether a name is a PDF.
func isPDF(name string) bool {
	return strings.EqualFold(path.Ext(name), ".pdf")
}
