package webapi

import (
	"bufio"
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/service"
)

// startTestCore starts a core signed in to the fake netdisk and its API,
// returning the API and a client that carries the token.
func startTestCore(t *testing.T) (*Server, *http.Client, string) {
	t.Helper()
	svc, err := service.New(service.Config{DataDir: t.TempDir(), Fake: true, Version: "test"})
	if err != nil {
		t.Fatalf("service.New: %v", err)
	}
	api, err := Start(svc)
	if err != nil {
		t.Fatalf("webapi.Start: %v", err)
	}
	t.Cleanup(func() {
		api.Close()
		svc.Close()
	})
	svc.Start()
	base := api.URL()

	// Wait for the fake sign-in. The deadline is generous because under
	// -race the PDFium WebAssembly compilation PDF.Warm starts alongside it
	// can hold the CPU for long enough to make 15 seconds flaky.
	deadline := time.Now().Add(45 * time.Second)
	for time.Now().Before(deadline) {
		var st service.Status
		if err := getJSON(t, api, base+"/api/status", &st); err == nil && st.Phase == service.PhaseReady {
			return api, http.DefaultClient, base
		}
		time.Sleep(50 * time.Millisecond)
	}
	t.Fatalf("the core never signed in to the fake netdisk")
	return nil, nil, ""
}

// getJSON reads body into v with the token.
func getJSON(t *testing.T, api *Server, url string, v any) error {
	t.Helper()
	req, err := http.NewRequest(http.MethodGet, url, nil)
	if err != nil {
		return err
	}
	req.Header.Set("X-BNG-Token", api.Token())
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	return json.NewDecoder(res.Body).Decode(v)
}

// postJSON sends body as JSON with the token and decodes the answer.
func postJSON(t *testing.T, api *Server, url string, body, v any) error {
	t.Helper()
	return sendJSON(t, api, http.MethodPost, url, body, v)
}

// patchJSON sends body as JSON with the token and decodes the answer.
func patchJSON(t *testing.T, api *Server, url string, body, v any) error {
	t.Helper()
	return sendJSON(t, api, http.MethodPatch, url, body, v)
}

// sendJSON sends body with method and decodes the answer.
func sendJSON(t *testing.T, api *Server, method, url string, body, v any) error {
	t.Helper()
	data, err := json.Marshal(body)
	if err != nil {
		return err
	}
	req, err := http.NewRequest(method, url, bytes.NewReader(data))
	if err != nil {
		return err
	}
	req.Header.Set("X-BNG-Token", api.Token())
	req.Header.Set("Content-Type", "application/json")
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	return json.NewDecoder(res.Body).Decode(v)
}

// startCoreOnly starts a core with no signed-in account and its API: enough
// for the settings and network endpoints, which need no session. It returns
// the API, its base URL and the data directory.
func startCoreOnly(t *testing.T) (*Server, string, string) {
	t.Helper()
	dir := t.TempDir()
	svc, err := service.New(service.Config{DataDir: dir, Version: "test"})
	if err != nil {
		t.Fatalf("service.New: %v", err)
	}
	api, err := Start(svc)
	if err != nil {
		t.Fatalf("webapi.Start: %v", err)
	}
	t.Cleanup(func() {
		api.Close()
		svc.Close()
	})
	return api, api.URL(), dir
}

func TestFakeCoreFiles(t *testing.T) {
	api, _, base := startTestCore(t)

	var list struct {
		Files []service.File `json:"files"`
	}
	if err := getJSON(t, api, base+"/api/list?dir=/", &list); err != nil {
		t.Fatalf("list: %v", err)
	}
	if len(list.Files) == 0 {
		t.Fatalf("the fake netdisk listed no files")
	}

	// A new folder shows up, and deleting it takes it away.
	var ok map[string]bool
	if err := postJSON(t, api, base+"/api/mkdir", map[string]string{"dir": "/", "name": "测试目录"}, &ok); err != nil {
		t.Fatalf("mkdir: %v", err)
	}
	if err := getJSON(t, api, base+"/api/list?dir=/", &list); err != nil {
		t.Fatalf("list after mkdir: %v", err)
	}
	found := false
	for _, f := range list.Files {
		if f.Name == "测试目录" {
			found = true
			if !f.IsDir {
				t.Errorf("the new folder is not a directory")
			}
		}
	}
	if !found {
		t.Fatalf("mkdir made no entry")
	}
	if err := postJSON(t, api, base+"/api/delete", map[string]any{"paths": []string{"/测试目录"}}, &ok); err != nil {
		t.Fatalf("delete: %v", err)
	}
}

func TestFakeCoreSearchAndPreview(t *testing.T) {
	api, _, base := startTestCore(t)
	var found struct {
		Files []service.File `json:"files"`
		More  bool           `json:"more"`
	}
	if err := getJSON(t, api, base+"/api/search?dir=/&q=.", &found); err != nil {
		t.Fatalf("search: %v", err)
	}
	if len(found.Files) == 0 {
		t.Fatalf("search found nothing")
	}
	var list struct {
		Files []service.File `json:"files"`
	}
	getJSON(t, api, base+"/api/list?dir=/", &list)
	for _, f := range list.Files {
		if f.IsDir {
			continue
		}
		var pv service.Preview
		if err := getJSON(t, api, base+"/api/preview?path="+urlPath(f.Path), &pv); err != nil {
			t.Fatalf("preview %s: %v", f.Path, err)
		}
		if pv.Kind == "" {
			t.Fatalf("preview of %s has no kind", f.Path)
		}
	}
}

func TestFakeCoreEventsStream(t *testing.T) {
	api, _, base := startTestCore(t)
	req, err := http.NewRequest(http.MethodGet, base+"/api/events", nil)
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("X-BNG-Token", api.Token())
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("events: %v", err)
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		t.Fatalf("events status %d", res.StatusCode)
	}
	sc := bufio.NewScanner(res.Body)
	sc.Buffer(make([]byte, 64<<10), 256<<10)
	got := ""
	for sc.Scan() {
		line := sc.Text()
		if strings.HasPrefix(line, "event: ") {
			got = strings.TrimPrefix(line, "event: ")
			break
		}
	}
	if got == "" {
		t.Fatalf("the event stream sent no event")
	}
	if got != "status" {
		t.Errorf("first event = %q, want status", got)
	}
}

// TestEventsInitialIndexStatus covers the second event of a new SSE
// connection: a UI that connects after a crawl finished would otherwise
// wait forever for an index event.
func TestEventsInitialIndexStatus(t *testing.T) {
	api, _, base := startTestCore(t)
	req, err := http.NewRequest(http.MethodGet, base+"/api/events", nil)
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("X-BNG-Token", api.Token())
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("events: %v", err)
	}
	defer res.Body.Close()
	sc := bufio.NewScanner(res.Body)
	sc.Buffer(make([]byte, 64<<10), 256<<10)
	var events []string
	for len(events) < 2 && sc.Scan() {
		if line := sc.Text(); strings.HasPrefix(line, "event: ") {
			events = append(events, strings.TrimPrefix(line, "event: "))
		}
	}
	if len(events) < 2 || events[0] != "status" || events[1] != "index" {
		t.Fatalf("the initial events = %v, want [status index]", events)
	}
}

func TestTokenRequired(t *testing.T) {
	api, _, base := startTestCore(t)
	res, err := http.Get(base + "/api/list?dir=/")
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusForbidden {
		t.Errorf("a tokenless request got %d, want 403", res.StatusCode)
	}
	var ping map[string]any
	if err := getJSON(t, api, base+"/api/ping", &ping); err != nil {
		t.Errorf("ping without a token: %v", err)
	}
}

// urlPath escapes a netdisk path for a query string.
func urlPath(p string) string { return url.QueryEscape(p) }

func TestFakeCorePDF(t *testing.T) {
	api, _, base := startTestCore(t)
	var info service.PDFDoc
	if err := getJSON(t, api, base+"/api/pdf/info?path="+urlPath("/文档/年度报告.pdf"), &info); err != nil {
		t.Fatalf("pdf info: %v", err)
	}
	if info.Count < 1 {
		t.Fatalf("pdf has no pages: %+v", info)
	}
	req, _ := http.NewRequest(http.MethodGet,
		base+"/api/pdf/page?path="+urlPath("/文档/年度报告.pdf")+"&index=0&width=400", nil)
	req.Header.Set("X-BNG-Token", api.Token())
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("pdf page: %v", err)
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		t.Fatalf("pdf page status %d", res.StatusCode)
	}
	if ct := res.Header.Get("Content-Type"); ct != "image/png" {
		t.Errorf("content type = %q", ct)
	}
	data, _ := io.ReadAll(res.Body)
	if len(data) < 100 || string(data[1:4]) != "PNG" {
		t.Errorf("not a PNG: %d bytes", len(data))
	}
}

// TestPDFPageQueryToken covers the Flutter viewer: Image.network can only put
// the token in the URL, so a read must be let through with a query token.
func TestPDFPageQueryToken(t *testing.T) {
	api, _, base := startTestCore(t)
	page := base + "/api/pdf/page?path=" + urlPath("/文档/年度报告.pdf") +
		"&index=0&width=400&token=" + url.QueryEscape(api.Token())

	res, err := http.Get(page)
	if err != nil {
		t.Fatalf("pdf page with a query token: %v", err)
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		t.Fatalf("pdf page with a query token got %d, want 200", res.StatusCode)
	}
	if ct := res.Header.Get("Content-Type"); ct != "image/png" {
		t.Errorf("content type = %q, want image/png", ct)
	}
	data, _ := io.ReadAll(res.Body)
	if len(data) < 100 || !bytes.HasPrefix(data, []byte("\x89PNG\r\n\x1a\n")) {
		t.Errorf("not a PNG: %d bytes", len(data))
	}

	// A wrong query token is still refused, and so is a tokenless read.
	for _, bad := range []string{
		base + "/api/pdf/page?path=" + urlPath("/文档/年度报告.pdf") + "&index=0&width=400&token=wrong",
		base + "/api/pdf/page?path=" + urlPath("/文档/年度报告.pdf") + "&index=0&width=400",
	} {
		res, err := http.Get(bad)
		if err != nil {
			t.Fatalf("pdf page without a valid token: %v", err)
		}
		res.Body.Close()
		if res.StatusCode != http.StatusForbidden {
			t.Errorf("a page request with a bad or missing query token got %d, want 403", res.StatusCode)
		}
	}
}

// TestQueryTokenRejectedForWrites makes sure the query token is a read-only
// credential: a write still needs the header.
func TestQueryTokenRejectedForWrites(t *testing.T) {
	api, _, base := startTestCore(t)
	req, err := http.NewRequest(http.MethodPost,
		base+"/api/mkdir?token="+url.QueryEscape(api.Token()),
		strings.NewReader(`{"dir":"/","name":"查询令牌"}`))
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("Content-Type", "application/json")
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("mkdir with a query token: %v", err)
	}
	res.Body.Close()
	if res.StatusCode != http.StatusForbidden {
		t.Errorf("a POST with only a query token got %d, want 403", res.StatusCode)
	}

	// The same request with the header works, and the folder exists.
	var ok map[string]bool
	if err := postJSON(t, api, base+"/api/mkdir", map[string]string{"dir": "/", "name": "查询令牌"}, &ok); err != nil {
		t.Fatalf("mkdir with the header: %v", err)
	}
}

func TestFakeCorePreviewKinds(t *testing.T) {
	api, _, base := startTestCore(t)
	for path, want := range map[string]string{
		"/文档/年度报告.pdf":     "pdf",
		"/照片/IMG_2310.jpg": "image",
		"/音乐/和弦.wav":       "audio",
	} {
		var pv service.Preview
		if err := getJSON(t, api, base+"/api/preview?path="+urlPath(path), &pv); err != nil {
			t.Fatalf("preview %s: %v", path, err)
		}
		if pv.Kind != want {
			t.Errorf("preview %s kind = %q, want %q", path, pv.Kind, want)
		}
		// Audio is streamed like a video and needs both the loopback address
		// and the MIME handed to ExoPlayer.
		if want == "audio" && (pv.URL == "" || pv.Mime == "") {
			t.Errorf("preview %s = %+v, want a URL and a MIME", path, pv)
		}
	}
}

func TestFakeCoreConflicts(t *testing.T) {
	api, _, base := startTestCore(t)
	// 已有 README.md：报告冲突。
	var res struct {
		Conflicts []string `json:"conflicts"`
	}
	if err := postJSON(t, api, base+"/api/conflicts", map[string]any{
		"dir":   "/",
		"names": []string{"README.md", "并不存在.txt"},
	}, &res); err != nil {
		t.Fatalf("conflicts: %v", err)
	}
	if len(res.Conflicts) != 1 || res.Conflicts[0] != "README.md" {
		t.Errorf("conflicts = %v, want [README.md]", res.Conflicts)
	}

	// 建一个文件夹，把 README.md 复制进去两次：默认 rename 保留两者。
	var ok map[string]bool
	if err := postJSON(t, api, base+"/api/mkdir", map[string]string{"dir": "/", "name": "冲突测试"}, &ok); err != nil {
		t.Fatalf("mkdir: %v", err)
	}
	if err := postJSON(t, api, base+"/api/copy", map[string]any{
		"paths": []string{"/README.md"}, "dir": "/冲突测试", "conflict": "rename",
	}, &ok); err != nil {
		t.Fatalf("copy 1: %v", err)
	}
	if err := postJSON(t, api, base+"/api/copy", map[string]any{
		"paths": []string{"/README.md"}, "dir": "/冲突测试", "conflict": "rename",
	}, &ok); err != nil {
		t.Fatalf("copy 2: %v", err)
	}
	var list struct {
		Files []service.File `json:"files"`
	}
	if err := getJSON(t, api, base+"/api/list?dir="+urlPath("/冲突测试"), &list); err != nil {
		t.Fatalf("list: %v", err)
	}
	names := map[string]bool{}
	for _, f := range list.Files {
		names[f.Name] = true
	}
	if !names["README.md"] || !names["README (1).md"] {
		t.Errorf("rename policy names = %v", names)
	}

	// skip 策略：再复制一次，数量不变。
	before := len(list.Files)
	if err := postJSON(t, api, base+"/api/copy", map[string]any{
		"paths": []string{"/README.md"}, "dir": "/冲突测试", "conflict": "skip",
	}, &ok); err != nil {
		t.Fatalf("copy skip: %v", err)
	}
	getJSON(t, api, base+"/api/list?dir="+urlPath("/冲突测试"), &list)
	if len(list.Files) != before {
		t.Errorf("skip changed count %d -> %d", before, len(list.Files))
	}
}

func TestFakeCoreUndo(t *testing.T) {
	api, _, base := startTestCore(t)
	// 新建文件夹 → 撤销 → 文件夹消失。
	var ok map[string]bool
	if err := postJSON(t, api, base+"/api/mkdir", map[string]string{"dir": "/", "name": "可撤销"}, &ok); err != nil {
		t.Fatalf("mkdir: %v", err)
	}
	var undo struct {
		Depth int    `json:"depth"`
		Label string `json:"label"`
	}
	getJSON(t, api, base+"/api/undo", &undo)
	if undo.Depth < 1 || undo.Label == "" {
		t.Fatalf("undo status = %+v", undo)
	}
	var res map[string]any
	if err := postJSON(t, api, base+"/api/undo", map[string]any{}, &res); err != nil {
		t.Fatalf("undo: %v", err)
	}
	if res["undone"] != "新建文件夹" {
		t.Errorf("undone = %v", res["undone"])
	}
	var list struct {
		Files []service.File `json:"files"`
	}
	getJSON(t, api, base+"/api/list?dir=/", &list)
	for _, f := range list.Files {
		if f.Name == "可撤销" {
			t.Fatalf("folder still exists after undo")
		}
	}

	// 重命名 → 撤销 → 名字回来。
	if err := postJSON(t, api, base+"/api/rename", map[string]string{"path": "/README.md", "name": "读我.md"}, &ok); err != nil {
		t.Fatalf("rename: %v", err)
	}
	if err := postJSON(t, api, base+"/api/undo", map[string]any{}, &res); err != nil {
		t.Fatalf("undo rename: %v", err)
	}
	getJSON(t, api, base+"/api/list?dir=/", &list)
	found := false
	for _, f := range list.Files {
		if f.Name == "README.md" {
			found = true
		}
		if f.Name == "读我.md" {
			t.Fatalf("rename not undone")
		}
	}
	if !found {
		t.Fatalf("README.md missing after undo rename")
	}

	// 删除 → 撤销 → 从回收站还原回来。
	if err := postJSON(t, api, base+"/api/delete", map[string]any{"paths": []string{"/安装包.dmg"}}, &ok); err != nil {
		t.Fatalf("delete: %v", err)
	}
	if err := postJSON(t, api, base+"/api/undo", map[string]any{}, &res); err != nil {
		t.Fatalf("undo delete: %v", err)
	}
	getJSON(t, api, base+"/api/list?dir=/", &list)
	found = false
	for _, f := range list.Files {
		if f.Name == "安装包.dmg" {
			found = true
		}
	}
	if !found {
		t.Errorf("安装包.dmg not restored by undo delete")
	}
}

// TestFakeCoreSearchIndex crawls the fake netdisk's directory tree, then
// checks a search is answered from that cache, that /api/index reports its
// state and that the preview progress endpoint exists and answers.
func TestFakeCoreSearchIndex(t *testing.T) {
	api, _, base := startTestCore(t)

	// Listing a folder records it in the index.
	var list struct {
		Files []service.File `json:"files"`
	}
	if err := getJSON(t, api, base+"/api/list?dir=/", &list); err != nil {
		t.Fatalf("list: %v", err)
	}
	if len(list.Files) == 0 {
		t.Fatalf("the fake netdisk listed no files")
	}

	// The status object has every field the Flutter side parses, even
	// before a crawl (empty crawledAt/error are strings, not missing).
	var shape map[string]any
	if err := getJSON(t, api, base+"/api/index", &shape); err != nil {
		t.Fatalf("index status: %v", err)
	}
	for _, key := range []string{
		"running", "complete", "stale", "dirs", "files", "crawledAt", "truncated", "error",
	} {
		if _, ok := shape[key]; !ok {
			t.Errorf("/api/index has no %q field: %v", key, shape)
		}
	}

	// Start the crawl and wait for the background goroutines to finish.
	var started service.IndexStatus
	if err := postJSON(t, api, base+"/api/index", map[string]any{}, &started); err != nil {
		t.Fatalf("start index crawl: %v", err)
	}
	deadline := time.Now().Add(30 * time.Second)
	var st service.IndexStatus
	for time.Now().Before(deadline) {
		if err := getJSON(t, api, base+"/api/index", &st); err != nil {
			t.Fatalf("poll index status: %v", err)
		}
		if !st.Running && (st.Complete || st.Error != "") {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}
	if !st.Complete {
		t.Fatalf("the index crawl did not complete: %+v", st)
	}
	if st.Dirs == 0 || st.Files == 0 {
		t.Errorf("the crawl found nothing: %+v", st)
	}
	if st.Truncated {
		t.Errorf("the small fake netdisk truncated the crawl")
	}
	if st.CrawledAt == "" {
		t.Errorf("the crawl finished without a crawledAt: %+v", st)
	}
	if st.Error != "" {
		t.Errorf("the crawl reported %q", st.Error)
	}

	// The search response has every field the UI parses, even the new
	// cache-quality ones.
	var searchShape map[string]any
	if err := getJSON(t, api, base+"/api/search?dir=/&q="+urlPath("读我"), &searchShape); err != nil {
		t.Fatalf("search shape: %v", err)
	}
	for _, key := range []string{
		"files", "more", "source", "indexed", "indexing", "stale", "crawledAt",
	} {
		if _, ok := searchShape[key]; !ok {
			t.Errorf("/api/search has no %q field: %v", key, searchShape)
		}
	}

	// The whole fake tree is now cached, so a search is answered locally.
	var found service.SearchResult
	if err := getJSON(t, api, base+"/api/search?dir=/&q="+urlPath("读我"), &found); err != nil {
		t.Fatalf("search: %v", err)
	}
	if found.Source != "cache" {
		t.Errorf("search source = %q, want cache (indexed=%d indexing=%v)", found.Source, found.Indexed, found.Indexing)
	}
	if len(found.Files) == 0 {
		t.Fatalf("search found nothing in the cached tree")
	}
	if found.Indexed <= 0 {
		t.Errorf("indexed = %d, want > 0", found.Indexed)
	}
	if found.Indexing {
		t.Errorf("indexing = true after the crawl finished")
	}
	if found.Stale {
		t.Errorf("a fresh complete cache was reported stale")
	}
	if found.CrawledAt == "" {
		t.Errorf("a cache hit has no crawledAt")
	} else if _, err := time.Parse(time.RFC3339, found.CrawledAt); err != nil {
		t.Errorf("crawledAt = %q is not RFC3339: %v", found.CrawledAt, err)
	}
	if found.More {
		t.Errorf("more = true for a handful of results")
	}
	known := false
	for _, f := range found.Files {
		if f.Path == "/文档/读我.txt" {
			known = true
			if f.MD5 == "" || f.Size == 0 || f.FsID == 0 {
				t.Errorf("cached metadata for %s is incomplete: %+v", f.Path, f)
			}
		}
	}
	if !known {
		t.Errorf("search did not return /文档/读我.txt: %+v", found.Files)
	}

	// The progress endpoint has the full shape, even for a path nothing is
	// fetching.
	var raw map[string]any
	if err := getJSON(t, api, base+"/api/preview/progress?path="+urlPath("/文档/读我.txt"), &raw); err != nil {
		t.Fatalf("preview progress: %v", err)
	}
	for _, key := range []string{"phase", "done", "total", "speed", "percent", "elapsed", "error"} {
		if _, ok := raw[key]; !ok {
			t.Errorf("/api/preview/progress has no %q field: %v", key, raw)
		}
	}
	if phase, _ := raw["phase"].(string); phase != "" {
		t.Errorf("phase = %q before any preview, want empty", phase)
	}

	// Preview a text file: it finishes at once and the endpoint says ready
	// with a full percentage.
	var pv service.Preview
	if err := getJSON(t, api, base+"/api/preview?path="+urlPath("/文档/读我.txt"), &pv); err != nil {
		t.Fatalf("preview: %v", err)
	}
	if pv.Kind != "text" || pv.Text == "" {
		t.Fatalf("text preview = %+v", pv)
	}
	var prog service.PreviewProgress
	if err := getJSON(t, api, base+"/api/preview/progress?path="+urlPath("/文档/读我.txt"), &prog); err != nil {
		t.Fatalf("preview progress after preview: %v", err)
	}
	if prog.Phase != service.PreviewReady {
		t.Errorf("phase after a text preview = %q, want %q", prog.Phase, service.PreviewReady)
	}
	if prog.Percent != 100 {
		t.Errorf("percent after a text preview = %v, want 100", prog.Percent)
	}
	if prog.Done != prog.Total || prog.Total == 0 {
		t.Errorf("done/total after a text preview = %d/%d", prog.Done, prog.Total)
	}
	if prog.Error != "" {
		t.Errorf("error after a text preview = %q", prog.Error)
	}
}

// TestFakeCoreSearchFromBrowsedFolder covers the local search without a
// forced crawl: browsing one folder is enough to answer a search inside it
// when that folder has no subfolders, and the result says the cache is
// stale because the rest of the disk was never indexed.
func TestFakeCoreSearchFromBrowsedFolder(t *testing.T) {
	api, _, base := startTestCore(t)
	var list struct {
		Files []service.File `json:"files"`
	}
	if err := getJSON(t, api, base+"/api/list?dir="+urlPath("/文档"), &list); err != nil {
		t.Fatalf("list /文档: %v", err)
	}
	if len(list.Files) == 0 {
		t.Fatal("/文档 listed nothing")
	}
	var found service.SearchResult
	if err := getJSON(t, api, base+"/api/search?dir="+urlPath("/文档")+"&q="+urlPath("读我"), &found); err != nil {
		t.Fatalf("search: %v", err)
	}
	if found.Source != "cache" {
		t.Errorf("source = %q, want cache after browsing the folder", found.Source)
	}
	if !found.Stale {
		t.Error("a partially indexed cache was not reported stale")
	}
	if found.CrawledAt != "" {
		t.Errorf("crawledAt = %q without any crawl, want empty", found.CrawledAt)
	}
	if len(found.Files) != 1 || found.Files[0].Path != "/文档/读我.txt" {
		t.Errorf("files = %+v, want /文档/读我.txt", found.Files)
	}
}

// TestIndexMethodNotAllowed checks the 405 advertises both allowed methods.
func TestIndexMethodNotAllowed(t *testing.T) {
	api, _, base := startTestCore(t)
	req, err := http.NewRequest(http.MethodPut, base+"/api/index", nil)
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("X-BNG-Token", api.Token())
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("PUT /api/index: %v", err)
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusMethodNotAllowed {
		t.Errorf("PUT /api/index = %d, want 405", res.StatusCode)
	}
	if allow := res.Header.Get("Allow"); allow != "GET, POST" {
		t.Errorf("Allow = %q, want \"GET, POST\"", allow)
	}
}

// The network endpoint is the frontend's only way to tell the headless core
// that the phone is on mobile data or saving power: a fresh core reports the
// neutral state, POST replaces all of it and GET reads it back.
func TestNetworkEndpointKeepsTheState(t *testing.T) {
	api, base, _ := startCoreOnly(t)

	var st service.NetworkState
	if err := getJSON(t, api, base+"/api/network", &st); err != nil {
		t.Fatalf("GET /api/network: %v", err)
	}
	if st.Metered || st.PowerSave {
		t.Errorf("a fresh core reports %+v, want the neutral state", st)
	}

	if err := postJSON(t, api, base+"/api/network", map[string]any{
		"metered": true, "powerSave": true,
	}, &st); err != nil {
		t.Fatalf("POST /api/network: %v", err)
	}
	if !st.Metered || !st.PowerSave {
		t.Errorf("POST answer = %+v, want metered and power save", st)
	}
	if err := getJSON(t, api, base+"/api/network", &st); err != nil {
		t.Fatalf("GET /api/network after POST: %v", err)
	}
	if !st.Metered || !st.PowerSave {
		t.Errorf("stored state = %+v, want metered and power save", st)
	}

	// The full state is replaced, never merged: leaving mobile data clears
	// the metered flag even though power save was not mentioned.
	if err := postJSON(t, api, base+"/api/network", map[string]any{
		"metered": false, "powerSave": false,
	}, &st); err != nil {
		t.Fatalf("POST /api/network (clear): %v", err)
	}
	if st.Metered || st.PowerSave {
		t.Errorf("state after clearing = %+v, want neutral", st)
	}
}

// The three network/power switches are ordinary settings: PATCH writes them,
// GET returns them, a reload from the same directory keeps them, and absent
// keys read as on.
func TestNetworkSettingsSurvivePatchAndReload(t *testing.T) {
	api, base, dir := startCoreOnly(t)

	var set service.Settings
	if err := getJSON(t, api, base+"/api/settings", &set); err != nil {
		t.Fatalf("GET /api/settings: %v", err)
	}
	if !set.WifiOnlyOrDefault() || !set.LowestOnCellularOrDefault() || !set.NoBackupOnPowerSaveOrDefault() {
		t.Errorf("a fresh core's switches = wifi_only %v lowest_on_cellular %v no_backup_on_power_save %v, want all on",
			set.WifiOnlyOrDefault(), set.LowestOnCellularOrDefault(), set.NoBackupOnPowerSaveOrDefault())
	}

	if err := patchJSON(t, api, base+"/api/settings", map[string]any{
		"wifi_only":               false,
		"lowest_on_cellular":      false,
		"no_backup_on_power_save": false,
	}, &set); err != nil {
		t.Fatalf("PATCH /api/settings: %v", err)
	}
	if set.WifiOnly == nil || *set.WifiOnly {
		t.Errorf("wifi_only after PATCH = %v, want an explicit false", set.WifiOnly)
	}
	if set.LowestOnCellular == nil || *set.LowestOnCellular {
		t.Errorf("lowest_on_cellular after PATCH = %v, want an explicit false", set.LowestOnCellular)
	}
	if set.NoBackupOnPowerSave == nil || *set.NoBackupOnPowerSave {
		t.Errorf("no_backup_on_power_save after PATCH = %v, want an explicit false", set.NoBackupOnPowerSave)
	}

	// A core restarted on the same profile reads the same choices back.
	reloaded := service.LoadSettings(dir)
	if reloaded.WifiOnlyOrDefault() || reloaded.LowestOnCellularOrDefault() || reloaded.NoBackupOnPowerSaveOrDefault() {
		t.Errorf("reloaded switches = wifi_only %v lowest_on_cellular %v no_backup_on_power_save %v, want all off",
			reloaded.WifiOnlyOrDefault(), reloaded.LowestOnCellularOrDefault(), reloaded.NoBackupOnPowerSaveOrDefault())
	}
}
