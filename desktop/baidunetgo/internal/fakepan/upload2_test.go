package fakepan

import (
	"bytes"
	"crypto/md5"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"mime/multipart"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"testing"
)

// postForm posts v to path and decodes the fake netdisk's JSON answer.
func postForm(t *testing.T, s *Server, p string, v url.Values) map[string]any {
	t.Helper()
	resp, err := http.PostForm(s.URL+p, v)
	if err != nil {
		t.Fatalf("POST %s: %v", p, err)
	}
	defer resp.Body.Close()
	return decodeJSON(t, resp, "POST "+p)
}

// getJSON fetches path and decodes the fake netdisk's JSON answer.
func getJSON(t *testing.T, s *Server, p string) map[string]any {
	t.Helper()
	resp, err := http.Get(s.URL + p)
	if err != nil {
		t.Fatalf("GET %s: %v", p, err)
	}
	defer resp.Body.Close()
	return decodeJSON(t, resp, "GET "+p)
}

func decodeJSON(t *testing.T, resp *http.Response, what string) map[string]any {
	t.Helper()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("%s: HTTP %d", what, resp.StatusCode)
	}
	var out map[string]any
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		t.Fatalf("%s: bad JSON: %v", what, err)
	}
	return out
}

// md5Hex is content's MD5, as the protocol's block lists carry it.
func md5Hex(b []byte) string {
	sum := md5.Sum(b)
	return hex.EncodeToString(sum[:])
}

// partURL is the superfile2 endpoint for one part of upload id.
func partURL(s *Server, id, target string, seq int) string {
	return s.URL + "/rest/2.0/pcs/superfile2?" + url.Values{
		"method": {"upload"}, "type": {"tmpfile"}, "path": {target},
		"partseq": {strconv.Itoa(seq)}, "uploadid": {id}, "vip": {"1"},
	}.Encode()
}

// sendPart sends part as the seq'th part of upload id, in a multipart form
// field when form is true and as the raw body otherwise, and returns the
// MD5 the netdisk answered.
func sendPart(t *testing.T, s *Server, id, target string, seq int, part []byte, form bool) string {
	t.Helper()
	var (
		body        bytes.Buffer
		contentType = "application/octet-stream"
	)
	if form {
		mw := multipart.NewWriter(&body)
		fw, err := mw.CreateFormFile("file", "")
		if err != nil {
			t.Fatalf("multipart field: %v", err)
		}
		if _, err := fw.Write(part); err != nil {
			t.Fatalf("multipart part: %v", err)
		}
		if err := mw.Close(); err != nil {
			t.Fatalf("multipart body: %v", err)
		}
		contentType = mw.FormDataContentType()
	} else {
		body.Write(part)
	}
	resp, err := http.Post(partURL(s, id, target, seq), contentType, &body)
	if err != nil {
		t.Fatalf("POST part %d: %v", seq, err)
	}
	defer resp.Body.Close()
	out := decodeJSON(t, resp, fmt.Sprintf("part %d", seq))
	if out["errno"] != float64(0) {
		t.Fatalf("part %d: errno %v, %v", seq, out["errno"], out["error_msg"])
	}
	if rid, ok := out["request_id"].(float64); !ok || rid <= 0 {
		t.Fatalf("part %d: request_id = %v", seq, out["request_id"])
	}
	md, _ := out["md5"].(string)
	return md
}

// precreate starts an upload of target with content and returns its id.
func precreate(t *testing.T, s *Server, target string, content []byte, blocks []string) string {
	t.Helper()
	bl, err := json.Marshal(blocks)
	if err != nil {
		t.Fatalf("block list: %v", err)
	}
	out := postForm(t, s, "/api/precreate", url.Values{
		"path": {target}, "size": {strconv.Itoa(len(content))}, "isdir": {"0"},
		"autoinit": {"1"}, "rtype": {"2"}, "block_list": {string(bl)},
	})
	if out["errno"] != float64(0) {
		t.Fatalf("precreate: errno %v, %v", out["errno"], out["error_msg"])
	}
	id, _ := out["uploadid"].(string)
	if id == "" {
		t.Fatalf("precreate gave no uploadid: %v", out)
	}
	return id
}

// TestChunkedUpload walks the real protocol — precreate, a superfile2 part
// each (one in a multipart "file" field as the real client sends it, one as
// the raw body), then create — and checks the joined file's bytes, its size
// in a listing and its scrambled MD5 there.
func TestChunkedUpload(t *testing.T) {
	s := New()
	defer s.Close()

	content := bytes.Repeat([]byte("BaiduNetGo 分片上传。"), 40000)
	half := len(content) / 2
	parts := [][]byte{content[:half], content[half:]}
	const target = "/上传/两段.bin"

	// locateupload names this fake netdisk, at the host the request came
	// in on.
	loc := getJSON(t, s, "/rest/2.0/pcs/file?method=locateupload&upload_version=2.0")
	if loc["errno"] != float64(0) {
		t.Fatalf("locateupload: errno %v, %v", loc["errno"], loc["error_msg"])
	}
	servers, _ := loc["servers"].([]any)
	if len(servers) != 1 {
		t.Fatalf("locateupload: servers = %v", loc["servers"])
	}
	if got := servers[0].(map[string]any)["server"]; got != s.URL {
		t.Fatalf("locateupload: server = %v, want %v", got, s.URL)
	}

	blocks := []string{md5Hex(parts[0]), md5Hex(parts[1])}
	id := precreate(t, s, target, content, blocks)
	if got := sendPart(t, s, id, target, 0, parts[0], true); got != blocks[0] {
		t.Fatalf("part 0 MD5 = %q, want %q", got, blocks[0])
	}
	if got := sendPart(t, s, id, target, 1, parts[1], false); got != blocks[1] {
		t.Fatalf("part 1 MD5 = %q, want %q", got, blocks[1])
	}

	bl, err := json.Marshal(blocks)
	if err != nil {
		t.Fatalf("block list: %v", err)
	}
	cr := postForm(t, s, "/api/create", url.Values{
		"path": {target}, "size": {strconv.Itoa(len(content))}, "isdir": {"0"},
		"block_list": {string(bl)}, "uploadid": {id}, "rtype": {"2"},
	})
	if cr["errno"] != float64(0) {
		t.Fatalf("create: errno %v, %v", cr["errno"], cr["error_msg"])
	}
	if cr["size"] != float64(len(content)) {
		t.Fatalf("create: size = %v, want %d", cr["size"], len(content))
	}
	if got := s.Data(target); !bytes.Equal(got, content) {
		t.Fatalf("Data(%q) = %d bytes, want the %d uploaded", target, len(got), len(content))
	}

	// A listing sees the file, the right size and a scrambled MD5.
	list := getJSON(t, s, "/api/list?dir="+url.QueryEscape("/上传"))
	if list["errno"] != float64(0) {
		t.Fatalf("list: errno %v, %v", list["errno"], list["error_msg"])
	}
	var entry map[string]any
	for _, it := range list["list"].([]any) {
		if m := it.(map[string]any); m["server_filename"] == "两段.bin" {
			entry = m
		}
	}
	if entry == nil {
		t.Fatalf("listing has no 两段.bin: %v", list["list"])
	}
	if entry["size"] != float64(len(content)) {
		t.Fatalf("listed size = %v, want %d", entry["size"], len(content))
	}
	if want := scramble(md5Hex(content)); entry["md5"] != want {
		t.Fatalf("listed md5 = %v, want the scrambled %v", entry["md5"], want)
	}

	// The parts are gone once joined.
	s.mu.Lock()
	left := len(s.chunked)
	s.mu.Unlock()
	if left != 0 {
		t.Fatalf("%d joined uploads still kept their parts", left)
	}
}

// TestChunkedUploadRefusesBadBlockList checks create refuses parts whose
// MD5 does not match the block list, and stores no file then.
func TestChunkedUploadRefusesBadBlockList(t *testing.T) {
	s := New()
	defer s.Close()

	content := []byte("only one part")
	const target = "/上传/坏哈希.txt"
	id := precreate(t, s, target, content, []string{md5Hex(content)})
	sendPart(t, s, id, target, 0, content, true)

	bl, err := json.Marshal([]string{md5Hex([]byte("something else"))})
	if err != nil {
		t.Fatalf("block list: %v", err)
	}
	cr := postForm(t, s, "/api/create", url.Values{
		"path": {target}, "size": {strconv.Itoa(len(content))}, "isdir": {"0"},
		"block_list": {string(bl)}, "uploadid": {id}, "rtype": {"2"},
	})
	if cr["errno"] == float64(0) {
		t.Fatalf("create accepted a block_list that does not match the part")
	}
	if s.Exists(target) {
		t.Fatalf("create of a mismatched block_list stored %q anyway", target)
	}
	if got := s.Data(target); got != nil {
		t.Fatalf("create of a mismatched block_list stored %d bytes", len(got))
	}
}

// TestChunkedUploadUnknownID checks superfile2 and create for an id the
// netdisk never gave answer an error instead of panicking.
func TestChunkedUploadUnknownID(t *testing.T) {
	s := New()
	defer s.Close()

	resp, err := http.Post(partURL(s, "no-such-upload", "/x.bin", 0), "application/octet-stream", strings.NewReader("part"))
	if err != nil {
		t.Fatalf("POST superfile2: %v", err)
	}
	out := decodeJSON(t, resp, "superfile2")
	resp.Body.Close()
	if out["errno"] == float64(0) {
		t.Fatalf("superfile2 accepted an unknown uploadid: %v", out)
	}

	bl, err := json.Marshal([]string{md5Hex([]byte("part"))})
	if err != nil {
		t.Fatalf("block list: %v", err)
	}
	cr := postForm(t, s, "/api/create", url.Values{
		"path": {"/x.bin"}, "size": {"4"}, "isdir": {"0"},
		"block_list": {string(bl)}, "uploadid": {"no-such-upload"},
	})
	if cr["errno"] == float64(0) {
		t.Fatalf("create accepted an unknown uploadid: %v", cr)
	}
	// The fake netdisk keeps answering.
	if st := getJSON(t, s, "/api/loginStatus"); st["errno"] != float64(0) {
		t.Fatalf("loginStatus after unknown uploads: %v", st)
	}
}
