package baidu

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"slices"
	"strconv"
	"strings"
	"sync"
	"testing"
)

func TestParseCredentials(t *testing.T) {
	cr, err := ParseCredentials("Cookie: BAIDUID=x; BDUSS=abc; STOKEN=def; PANWEB=1")
	if err != nil {
		t.Fatal(err)
	}
	if cr.BDUSS != "abc" || cr.STOKEN != "def" || cr.Cookies == "" {
		t.Errorf("got %+v", cr)
	}
	cr, err = ParseCredentials("  rawbduss  ")
	if err != nil || cr.BDUSS != "rawbduss" {
		t.Errorf("bare BDUSS: %+v %v", cr, err)
	}
	if _, err := ParseCredentials("STOKEN=only"); err == nil {
		t.Error("want an error without BDUSS")
	}
	got := Credentials{BDUSS: "a", Cookies: "BDUSS=old; X=1"}.cookieString()
	if got != "BDUSS=a; X=1" {
		t.Errorf("cookieString = %q", got)
	}
}

func TestJSONP(t *testing.T) {
	got := string(jsonp([]byte(`({"errno":0,"channel_v":"{\"status\":1}"})`)))
	if got != `{"errno":0,"channel_v":"{\"status\":1}"}` {
		t.Errorf("jsonp = %s", got)
	}
}

func TestList(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/list" || r.URL.Query().Get("dir") != "/photos" {
			http.NotFound(w, r)
			return
		}
		if r.Header.Get("User-Agent") != UserAgent {
			t.Errorf("User-Agent %q", r.Header.Get("User-Agent"))
		}
		q := r.URL.Query()
		if q.Get("order") != "name" || q.Get("desc") != "0" || q.Get("num") != strconv.Itoa(listPage) || q.Get("page") != "1" {
			t.Errorf("list query %v", q)
		}
		if q.Has("web") {
			t.Errorf("list asked for web=1: %v", q)
		}
		w.Write([]byte(`{"errno":0,"list":[
			{"fs_id":1,"path":"/photos/a.jpg","server_filename":"a.jpg","size":10,"isdir":0,"category":3,"server_ctime":11,"server_mtime":12,"md5":"0123456789abcdef0123456789abcdef","thumbs":{"url1":"s","url3":"l"}},
			{"fs_id":2,"path":"/photos/sub","server_filename":"sub","isdir":1}]}`))
	}))
	defer srv.Close()
	c := OpenAt(Credentials{BDUSS: "x", STOKEN: "y", UID: 1}, srv.URL)
	files, err := c.List(context.Background(), "/photos", Order{})
	if err != nil {
		t.Fatal(err)
	}
	if len(files) != 2 || files[0].Name != "a.jpg" || files[0].Path != "/photos/a.jpg" || files[0].Size != 10 ||
		files[0].Thumb != "l" || files[0].ThumbSmall != "s" || !files[1].IsDir ||
		files[0].Category != CategoryImage || files[0].Ctime != 11 || files[0].Mtime != 12 ||
		files[0].MD5 != "0123456789abcdef0123456789abcdef" {
		t.Errorf("files %+v", files)
	}
}

// TestListPages reads every page of a listing and skips entries a page
// repeats.
func TestListPages(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		if q.Get("order") != "time" || q.Get("desc") != "1" || q.Get("num") != strconv.Itoa(listPage) {
			t.Errorf("list query %v", q)
		}
		page, _ := strconv.Atoi(q.Get("page"))
		list := []map[string]any{}
		switch page {
		case 1:
			for i := 1; i <= listPage; i++ {
				id := i
				if i == listPage {
					id = 1 // a repeat of the first entry
				}
				list = append(list, map[string]any{
					"fs_id": id, "path": fmt.Sprintf("/many/f-%04d", id),
					"server_filename": fmt.Sprintf("f-%04d", id), "isdir": 0,
				})
			}
		case 2:
			list = append(list, map[string]any{
				"fs_id": 10000, "path": "/many/last", "server_filename": "last", "isdir": 0,
			})
		}
		json.NewEncoder(w).Encode(map[string]any{"errno": 0, "list": list})
	}))
	defer srv.Close()
	c := OpenAt(Credentials{BDUSS: "x", UID: 1}, srv.URL)
	files, err := c.List(context.Background(), "/many", Order{By: "time", Desc: true})
	if err != nil {
		t.Fatal(err)
	}
	if len(files) != listPage {
		t.Fatalf("%d files, want %d unique", len(files), listPage)
	}
	if files[len(files)-1].FsID != 10000 {
		t.Errorf("last entry %+v", files[len(files)-1])
	}
}

func TestErrno(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/list":
			w.Write([]byte(`{"errno":-6}`))
		default:
			w.Write([]byte(`{"errno":-9,"show_msg":""}`))
		}
	}))
	defer srv.Close()
	c := OpenAt(Credentials{BDUSS: "x", UID: 1}, srv.URL)
	if _, err := c.List(context.Background(), "/", Order{}); !errors.Is(err, ErrNotLoggedIn) {
		t.Errorf("errno -6: %v", err)
	}
	err := c.getJSON(context.Background(), "删除", "/api/other", nil, nil)
	var ae *APIError
	if !errors.As(err, &ae) || ae.Errno != -9 || ae.Error() != "删除失败：文件不存在 (-9)" {
		t.Errorf("errno -9: %v", err)
	}
}

func TestRankHosts(t *testing.T) {
	c := Open(Credentials{BDUSS: "x"})
	got := c.rank([]string{"https://nb.cache.x/1", "https://d.pcs.baidu.com/1", "https://b.baidupcs.com/1"})
	if Host(got[0]) != "d.pcs.baidu.com" || Host(got[2]) != "nb.cache.x" {
		t.Errorf("nb.cache not last: %v", got)
	}
	c.SetHosts([]string{"b.baidupcs.com"})
	if got := c.rank(got); Host(got[0]) != "b.baidupcs.com" {
		t.Errorf("ranked host not first: %v", got)
	}
}

// TestOpenAtRewritesHosts checks that the library's requests for the real
// pan and pcs hosts reach a fake netdisk, while its own web API does too.
func TestOpenAtRewritesHosts(t *testing.T) {
	var mu sync.Mutex
	var seen []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		seen = append(seen, r.Host+r.URL.Path)
		mu.Unlock()
		switch r.URL.Path {
		case "/api/recycle/list":
			w.Write([]byte(`{"errno":0,"list":[]}`))
		case "/rest/2.0/pcs/file":
			w.Write([]byte(`{"error_code":0}`))
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()
	c := OpenAt(Credentials{BDUSS: "x"}, srv.URL)
	if _, err := c.RecycleList(context.Background()); err != nil {
		t.Fatal(err)
	}
	if err := c.EmptyRecycle(context.Background()); err != nil {
		t.Fatal(err)
	}
	host := strings.TrimPrefix(srv.URL, "http://")
	want := []string{host + "/api/recycle/list", host + "/rest/2.0/pcs/file"}
	mu.Lock()
	defer mu.Unlock()
	if !slices.Equal(seen, want) {
		t.Errorf("requests %v, want %v", seen, want)
	}
}

// TestTransportVerifies checks that content reads and the library's own
// requests both check certificates, which the library's transport did not.
func TestTransportVerifies(t *testing.T) {
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {}))
	defer srv.Close()
	c := Open(Credentials{BDUSS: "x"})
	if _, err := c.Fetch(context.Background(), srv.URL, 0, 1); err == nil {
		t.Error("Fetch trusted a self-signed certificate")
	}
	if _, err := c.PCS().GetClient().Req(http.MethodGet, srv.URL, nil, nil); err == nil {
		t.Error("the library's client trusted a self-signed certificate")
	}
}
