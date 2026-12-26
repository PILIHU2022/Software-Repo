package fakepan

import (
	"bytes"
	"encoding/json"
	"io"
	"mime/multipart"
	"net/http"
	"net/url"
	"testing"
)

// pcsCall posts a PCS file call, putting param in a multipart form field
// when it is not nil, and decodes the fake netdisk's JSON answer.
func pcsCall(t *testing.T, s *Server, method string, q url.Values, param any) map[string]any {
	t.Helper()
	if q == nil {
		q = url.Values{}
	}
	q.Set("method", method)
	var (
		body        io.Reader
		contentType string
	)
	if param != nil {
		data, err := json.Marshal(param)
		if err != nil {
			t.Fatalf("marshal param: %v", err)
		}
		var buf bytes.Buffer
		mw := multipart.NewWriter(&buf)
		fw, err := mw.CreateFormField("param")
		if err != nil {
			t.Fatalf("multipart field: %v", err)
		}
		if _, err := fw.Write(data); err != nil {
			t.Fatalf("multipart param: %v", err)
		}
		if err := mw.Close(); err != nil {
			t.Fatalf("multipart body: %v", err)
		}
		body, contentType = &buf, mw.FormDataContentType()
	}
	req, err := http.NewRequest(http.MethodPost, s.URL+"/rest/2.0/pcs/file?"+q.Encode(), body)
	if err != nil {
		t.Fatalf("POST PCS %s: %v", method, err)
	}
	if contentType != "" {
		req.Header.Set("Content-Type", contentType)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("POST PCS %s: %v", method, err)
	}
	defer resp.Body.Close()
	return decodeJSON(t, resp, "PCS "+method)
}

// TestPCSFileOps walks the PCS file calls over the same tree as the web
// API: mkdir, copy, move, rename, delete (to the recycle bin) and clearing
// the recycle bin.
func TestPCSFileOps(t *testing.T) {
	s := New()
	defer s.Close()
	s.Add(Node{Path: "/pcs/源.txt", Data: []byte("pcs")})

	out := pcsCall(t, s, "mkdir", url.Values{"path": {"/pcs/新"}}, nil)
	if out["error_code"] != float64(0) || !s.Exists("/pcs/新") {
		t.Fatalf("mkdir: %v", out)
	}
	if out = pcsCall(t, s, "mkdir", url.Values{"path": {"/pcs/新"}}, nil); out["error_code"] == float64(0) {
		t.Fatalf("mkdir over a name taken succeeded: %v", out)
	}

	cpmv := func(method, from, to string) {
		t.Helper()
		out := pcsCall(t, s, method, nil, map[string]any{
			"list": []map[string]string{{"from": from, "to": to}},
		})
		if out["error_code"] != float64(0) {
			t.Fatalf("%s %s -> %s: %v", method, from, to, out)
		}
	}
	cpmv("copy", "/pcs/源.txt", "/pcs/复制.txt")
	if !s.Exists("/pcs/源.txt") || !s.Exists("/pcs/复制.txt") {
		t.Fatal("copy lost or missed a file")
	}
	cpmv("move", "/pcs/复制.txt", "/pcs/移动.txt")
	if s.Exists("/pcs/复制.txt") || !s.Exists("/pcs/移动.txt") {
		t.Fatal("move did not move the file")
	}
	cpmv("rename", "/pcs/移动.txt", "/pcs/改名.txt")
	if s.Exists("/pcs/移动.txt") || !s.Exists("/pcs/改名.txt") {
		t.Fatal("rename did not rename the file")
	}

	// The web listing sees the same tree.
	listed := getJSON(t, s, "/api/list?dir=/pcs")
	if got := len(listed["list"].([]any)); got != 3 {
		t.Fatalf("web list has %d entries, want 3", got)
	}

	out = pcsCall(t, s, "delete", nil, map[string]any{
		"list": []map[string]string{{"path": "/pcs/改名.txt"}},
	})
	if out["error_code"] != float64(0) || s.Exists("/pcs/改名.txt") {
		t.Fatalf("delete: %v", out)
	}
	if got := len(getJSON(t, s, "/api/recycle/list")["list"].([]any)); got != 1 {
		t.Fatalf("recycle has %d entries after delete, want 1", got)
	}
	if out = pcsCall(t, s, "delete", url.Values{"type": {"recycle"}}, nil); out["error_code"] != float64(0) {
		t.Fatalf("clear recycle: %v", out)
	}
	if bin := getJSON(t, s, "/api/recycle/list"); bin["list"] != nil && len(bin["list"].([]any)) != 0 {
		t.Fatalf("recycle left %v", bin["list"])
	}
	if out = pcsCall(t, s, "delete", nil, map[string]any{
		"list": []map[string]string{{"path": "/pcs/没有.txt"}},
	}); out["error_code"] != float64(31066) {
		t.Fatalf("delete of a missing file: %v", out)
	}
}

// TestPCSSearch checks the PCS search response: files only, ctime/mtime
// and MD5 fields, and recursion controlled by re.
func TestPCSSearch(t *testing.T) {
	s := New()
	defer s.Close()
	s.Add(Node{Path: "/搜索/文件-1.txt", Data: []byte("x")})
	s.Add(Node{Path: "/搜索/子/文件-2.txt", Data: []byte("y")})
	s.Add(Node{Path: "/搜索/文件-目录", IsDir: true})
	q := url.Values{"path": {"/搜索"}, "wd": {"文件-"}, "re": {"1"}, "method": {"search"}}
	out := getJSON(t, s, "/rest/2.0/pcs/file?"+q.Encode())
	if out["error_code"] != float64(0) {
		t.Fatalf("search: %v", out)
	}
	list := out["list"].([]any)
	if len(list) != 2 {
		t.Fatalf("%d results, want 2 files and no directory", len(list))
	}
	for _, it := range list {
		m := it.(map[string]any)
		for _, key := range []string{"ctime", "mtime", "md5", "block_list"} {
			if m[key] == nil {
				t.Errorf("result lacks %s: %v", key, m)
			}
		}
	}
	q.Set("re", "0")
	if out = getJSON(t, s, "/rest/2.0/pcs/file?"+q.Encode()); len(out["list"].([]any)) != 1 {
		t.Fatalf("non-recursive search: %v", out["list"])
	}
}

// TestPCSQuota checks that the PCS quota call reports the same space as
// the web quota call.
func TestPCSQuota(t *testing.T) {
	s := New()
	defer s.Close()
	pcs := getJSON(t, s, "/rest/2.0/pcs/quota?method=info")
	web := getJSON(t, s, "/api/quota")
	if pcs["quota"] != web["total"] || pcs["used"] != web["used"] {
		t.Fatalf("PCS quota %v, web %v", pcs, web)
	}
}
