package baidu

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
	"time"

	"github.com/qjfoidnh/BaiduPCS-Go/baidupcs/pcserror"
)

func TestPCSErrorMapping(t *testing.T) {
	pan := func(code int) pcserror.Error {
		e := pcserror.NewPanErrorInfo("op")
		e.ErrNo = code
		e.SetRemoteError()
		return e
	}
	for _, code := range []int{-6, -4, 111} {
		if err := pcsError("op", pan(code)); !errors.Is(err, ErrNotLoggedIn) {
			t.Errorf("errno %d: %v", code, err)
		}
	}
	pcs := pcserror.NewPCSErrorInfo("op")
	pcs.ErrCode, pcs.ErrMsg = 31045, "user not exists"
	pcs.SetRemoteError()
	if err := pcsError("op", pcs); !errors.Is(err, ErrNotLoggedIn) {
		t.Errorf("31045: %v", err)
	}

	var ae *APIError
	if err := pcsError("读取回收站", pan(-9)); !errors.As(err, &ae) || ae.Errno != -9 || ae.Msg != "文件不存在" {
		t.Errorf("errno -9: %v", err)
	}
	dl := pcserror.NewPCSErrorInfo("op")
	dl.ErrCode, dl.ErrMsg = 36016, "链接无效"
	dl.SetRemoteError()
	if err := pcsError("添加离线任务", dl); !errors.As(err, &ae) || ae.Errno != 36016 || ae.Msg != "链接无效" {
		t.Errorf("36016: %v", err)
	}

	raw := errors.New("connection refused")
	netErr := pcserror.NewPCSErrorInfo("op")
	netErr.SetNetError(raw)
	if err := pcsError("op", netErr); !errors.Is(err, raw) {
		t.Errorf("net error: %v", err)
	}
	if err := pcsError("op", nil); err != nil {
		t.Errorf("nil: %v", err)
	}
}

func TestCallPCSCancellation(t *testing.T) {
	release := make(chan struct{})
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		<-release
		w.Write([]byte(`{"errno":0,"list":[]}`))
	}))
	defer srv.Close()
	defer close(release)
	c := OpenAt(Credentials{BDUSS: "x"}, srv.URL)
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	done := make(chan error, 1)
	go func() {
		_, err := c.RecycleList(ctx)
		done <- err
	}()
	select {
	case err := <-done:
		if !errors.Is(err, context.Canceled) {
			t.Errorf("RecycleList error %v, want context.Canceled", err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("RecycleList ignored the canceled context")
	}
}

// TestRawPanErrno checks the errno of the raw recycle and share responses:
// a login error becomes ErrNotLoggedIn and others an *APIError with the
// response's message.
func TestRawPanErrno(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/recycle/list":
			w.Write([]byte(`{"errno":-6}`))
		case "/share/record":
			w.Write([]byte(`{"errno":-9,"errmsg":"文件不存在"}`))
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()
	c := OpenAt(Credentials{BDUSS: "x"}, srv.URL)
	if _, err := c.RecycleList(context.Background()); !errors.Is(err, ErrNotLoggedIn) {
		t.Errorf("recycle errno -6: %v", err)
	}
	var ae *APIError
	if _, err := c.Shares(context.Background()); !errors.As(err, &ae) || ae.Errno != -9 || ae.Msg != "文件不存在" {
		t.Errorf("share errno -9: %v", err)
	}
}

// TestFileOpsUsePCS checks the file operations go through the PCS file
// call, with the destinations Rename, MoveAs and CopyAs build.
func TestFileOpsUsePCS(t *testing.T) {
	type call struct{ method, path, param string }
	var mu sync.Mutex
	var calls []call
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/rest/2.0/pcs/file" {
			t.Errorf("unexpected request %s", r.URL.Path)
			http.NotFound(w, r)
			return
		}
		c := call{
			method: r.URL.Query().Get("method"),
			path:   r.URL.Query().Get("path"),
			param:  r.FormValue("param"),
		}
		mu.Lock()
		calls = append(calls, c)
		mu.Unlock()
		w.Write([]byte(`{"error_code":0}`))
	}))
	defer srv.Close()
	c := OpenAt(Credentials{BDUSS: "x", UID: 1}, srv.URL)
	ctx := context.Background()
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	must(c.Mkdir(ctx, "/new"))
	must(c.Rename(ctx, "/a/b.txt", "c.txt"))
	must(c.MoveAs(ctx, []string{"/a/b.txt"}, []string{"d.txt"}, "/new"))
	must(c.CopyAs(ctx, []string{"/a/b.txt"}, nil, "/new"))
	must(c.Delete(ctx, []string{"/a/b.txt"}))

	mu.Lock()
	defer mu.Unlock()
	wantMethods := []string{"mkdir", "move", "move", "copy", "delete"}
	if len(calls) != len(wantMethods) {
		t.Fatalf("calls %+v", calls)
	}
	for i, want := range wantMethods {
		if calls[i].method != want {
			t.Fatalf("call %d is %q, want %q (%+v)", i, calls[i].method, want, calls)
		}
	}
	if calls[0].path != "/new" {
		t.Errorf("mkdir path %q", calls[0].path)
	}
	cpmv := func(i int) (from, to string) {
		t.Helper()
		var p struct {
			List []struct {
				From string `json:"from"`
				To   string `json:"to"`
			} `json:"list"`
		}
		if err := json.Unmarshal([]byte(calls[i].param), &p); err != nil || len(p.List) != 1 {
			t.Fatalf("call %d param %q: %v", i, calls[i].param, err)
		}
		return p.List[0].From, p.List[0].To
	}
	for i, want := range []struct{ from, to string }{
		{"/a/b.txt", "/a/c.txt"},
		{"/a/b.txt", "/new/d.txt"},
		{"/a/b.txt", "/new/b.txt"},
	} {
		from, to := cpmv(i + 1)
		if from != want.from || to != want.to {
			t.Errorf("call %d moved %s -> %s, want %s -> %s", i+1, from, to, want.from, want.to)
		}
	}
	var del struct {
		List []struct {
			Path string `json:"path"`
		} `json:"list"`
	}
	if err := json.Unmarshal([]byte(calls[4].param), &del); err != nil || len(del.List) != 1 || del.List[0].Path != "/a/b.txt" {
		t.Errorf("delete param %q: %v", calls[4].param, err)
	}
}
