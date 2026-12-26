package tune

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
)

// assertNoAddress fails when a message still carries a netdisk address or
// one of the signed query parameters a download link has.
func assertNoAddress(t *testing.T, msg string) {
	t.Helper()
	for _, bad := range []string{
		"http://", "https://", "pan.baidu.com", "baidupcs.com",
		"sign=", "token=", "access_token=", "bduss=", "stoken=", "SECRET",
	} {
		if strings.Contains(msg, bad) {
			t.Errorf("message still carries %q: %q", bad, msg)
		}
	}
}

func TestRedactURLs(t *testing.T) {
	signed := `Get "https://d.pcs.baidu.com/file/abc?fid=1&sign=SECRET_SIGN&token=SECRET_TOKEN&access_token=SECRET_ACCESS": dial tcp 127.0.0.1:1: connect: connection refused`
	got := RedactURLs(signed)
	assertNoAddress(t, got)
	if !strings.Contains(got, "网盘") || !strings.Contains(got, "dial tcp") {
		t.Errorf("redaction lost the useful part: %q", got)
	}

	// A refusal keeps its status text, which is what the probe's link refresh
	// looks at.
	refusal := "下载被拒绝 (403)，链接可能已过期"
	if got := RedactURLs(refusal); got != refusal {
		t.Errorf("refusal text changed: %q", got)
	}

	// A host without a scheme and a query fragment left after a cut-off URL
	// are redacted too.
	for _, raw := range []string{
		"failed to connect to pan.baidu.com/rest/2.0/x?sign=SECRET_SIGN&fid=1",
		"request failed: /rest/2.0/pcs/file?sign=SECRET_SIGN&token=SECRET_TOKEN",
		`Get "http://d.pcs.baidu.com/file?sign=SECRET_SIGN&token=SECRET_TOKEN": EOF`,
	} {
		got := RedactURLs(raw)
		assertNoAddress(t, got)
		if !strings.Contains(got, "网盘") {
			t.Errorf("redaction of %q = %q, want a 网盘 placeholder", raw, got)
		}
	}

	if RedactURLs("") != "" {
		t.Errorf("empty message must stay empty")
	}
}

func TestRedactResult(t *testing.T) {
	signed := `Get "https://d.pcs.baidu.com/file?fid=1&sign=SECRET_SIGN&token=SECRET_TOKEN": dial tcp: i/o timeout`
	r := &Result{
		Version:   Version,
		Hosts:     []Sample{{Host: "fast.example", Speed: 9e6, Err: signed}},
		Threads:   []Sample{{Value: 8, Speed: 9e6, Err: signed}},
		Blocks:    []Sample{{Value: 4 << 20, Speed: 9e6, Err: signed}},
		Files:     []Sample{{Value: 2, Speed: 9e6, Err: signed}},
		Upload:    []Sample{{Value: 8, Speed: 5e6, Err: signed}},
		UploadErr: signed,
	}
	got := RedactResult(r)
	if got == nil || got == r {
		t.Fatalf("RedactResult must return a copy, got %p (input %p)", got, r)
	}
	if r.UploadErr != signed || r.Threads[0].Err != signed {
		t.Errorf("RedactResult modified its input")
	}
	msgs := []string{got.UploadErr}
	for _, group := range [][]Sample{got.Hosts, got.Threads, got.Blocks, got.Files, got.Upload} {
		for _, s := range group {
			msgs = append(msgs, s.Err)
		}
	}
	for _, msg := range msgs {
		assertNoAddress(t, msg)
		if !strings.Contains(msg, "网盘") {
			t.Errorf("sample error lost the redaction placeholder: %q", msg)
		}
	}
	if got.Version != r.Version || got.Threads[0].Value != 8 || got.Upload[0].Speed != 5e6 {
		t.Errorf("RedactResult changed measurement fields: %+v", got)
	}
	if RedactResult(nil) != nil {
		t.Errorf("RedactResult(nil) must stay nil")
	}
}

func TestRedactErrorKeepsTheChain(t *testing.T) {
	sentinel := errors.New("expired")
	err := redactError(fmt.Errorf(`Get "https://d.pcs.baidu.com/file?sign=SECRET_SIGN&token=SECRET_TOKEN": %w`, sentinel))
	assertNoAddress(t, err.Error())
	if !errors.Is(err, sentinel) {
		t.Errorf("redactError broke errors.Is: %v", err)
	}
	if !strings.Contains(err.Error(), "网盘") {
		t.Errorf("redactError lost the placeholder: %q", err)
	}
	if redactError(nil) != nil {
		t.Errorf("redactError(nil) must stay nil")
	}
	plain := errors.New("测速已取消")
	if got := redactError(plain); got != plain {
		t.Errorf("an unchanged error must be returned as is: %v", got)
	}
}

// TestMeasureRedactsSignedURL drives a real failed Fetch against a closed
// local port: its *url.Error carries the whole signed link, and measure must
// keep only the address-free text in the Sample.
func TestMeasureRedactsSignedURL(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("listen: %v", err)
	}
	addr := ln.Addr().String()
	ln.Close()

	c := baidu.Open(baidu.Credentials{BDUSS: "x", UID: 1})
	link := fmt.Sprintf("http://%s/file?fid=1&sign=SECRET_SIGN&token=SECRET_TOKEN", addr)
	s := measure(context.Background(), c, []string{link}, []int64{1 << 20}, 1, 64<<10, 300*time.Millisecond, 1<<20)
	if s.Errors == 0 || s.Err == "" {
		t.Fatalf("the failed request left no error text: %+v", s)
	}
	assertNoAddress(t, s.Err)
	if !strings.Contains(s.Err, "网盘") {
		t.Errorf("sample error = %q, want the redaction placeholder", s.Err)
	}
	if !strings.Contains(s.Err, "dial") && !strings.Contains(s.Err, "connect") {
		t.Errorf("sample error lost what went wrong: %q", s.Err)
	}
}

// TestProbeRedactsSignedURLFromFetch returns the failure of the probe's first
// Fetch to the caller: the error must not carry the signed link.
func TestProbeRedactsSignedURLFromFetch(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("listen: %v", err)
	}
	addr := ln.Addr().String()
	ln.Close()
	signed := fmt.Sprintf("http://%s/file?fid=1&sign=SECRET_SIGN&token=SECRET_TOKEN", addr)

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/locatedownload" {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]any{
			"urls": []map[string]string{{"url": signed}},
		})
	}))
	defer srv.Close()

	c := baidu.OpenAt(baidu.Credentials{BDUSS: "x", UID: 1}, srv.URL)
	files := []baidu.File{{Path: "/测速.mkv", Size: 1 << 20}}
	_, err = Probe(context.Background(), c, files, Options{VIP: 0, Per: 50 * time.Millisecond, Budget: 1 << 20})
	if err == nil {
		t.Fatalf("Probe should fail on the unreachable signed link")
	}
	assertNoAddress(t, err.Error())
	if !strings.Contains(err.Error(), "网盘") {
		t.Errorf("probe error = %q, want the redaction placeholder", err)
	}
}
