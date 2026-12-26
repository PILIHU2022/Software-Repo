package transfer

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/rand"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/fakepan"
)

// counting wraps a client, counting its range requests and failing the
// first few as expired links.
type counting struct {
	*baidu.Client
	fetches atomic.Int32
	expire  atomic.Int32
	links   atomic.Int32
}

func (c *counting) DownloadURL(ctx context.Context, p string) (string, error) {
	c.links.Add(1)
	return c.Client.DownloadURL(ctx, p)
}

func (c *counting) Fetch(ctx context.Context, u string, off, n int64) (*http.Response, error) {
	c.fetches.Add(1)
	if c.expire.Add(-1) >= 0 {
		return nil, &baidu.HTTPError{Status: http.StatusForbidden}
	}
	return c.Client.Fetch(ctx, u, off, n)
}

func setup(t *testing.T) (*fakepan.Server, *counting, []byte) {
	srv := fakepan.New()
	t.Cleanup(srv.Close)
	data := make([]byte, 3*defaultBlock+12345)
	rand.New(rand.NewSource(1)).Read(data)
	srv.Add(fakepan.Node{Path: "/大文件.bin", Data: data})
	c := &counting{Client: baidu.OpenAt(baidu.Credentials{BDUSS: "x", UID: 1}, srv.URL)}
	return srv, c, data
}

func wait(t *testing.T, m *Manager, want State) Task {
	t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		ts := m.Tasks()
		all := len(ts) > 0
		for _, x := range ts {
			if x.State != want {
				all = false
			}
		}
		if all {
			return ts[0]
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("tasks never %v: %+v", want, m.Tasks())
	return Task{}
}

// taskByID returns the task with id, or a zero task.
func taskByID(ts []Task, id int64) Task {
	for _, x := range ts {
		if x.ID == id {
			return x
		}
	}
	return Task{}
}

// waitTask waits until the task with id is in want.
func waitTask(t *testing.T, m *Manager, id int64, want State) Task {
	t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		if x := taskByID(m.Tasks(), id); x.State == want {
			return x
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("task %d never %v: %+v", id, want, m.Tasks())
	return Task{}
}

// waitSaved reads the queue file until what it saved satisfies cond, and
// returns those bytes: the queue a hard kill would have left behind.
func waitSaved(t *testing.T, statePath string, cond func([]Task) bool) []byte {
	t.Helper()
	deadline := time.Now().Add(4 * time.Second)
	for time.Now().Before(deadline) {
		if data, err := os.ReadFile(statePath); err == nil {
			var tasks []Task
			if json.Unmarshal(data, &tasks) == nil && cond(tasks) {
				return data
			}
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatal("the queue was never saved mid-transfer")
	return nil
}

func TestDownloadRetriesExpiredLinks(t *testing.T) {
	_, c, data := setup(t)
	c.expire.Store(2)
	dir := t.TempDir()
	m := New(c, baidu.Expired, filepath.Join(dir, "tasks.json"))
	defer m.Close()
	var changes atomic.Int32
	m.OnChange = func() { m.Tasks(); changes.Add(1) } // listeners read the tasks
	m.AddDownloads([]baidu.File{{Path: "/大文件.bin", Name: "大文件.bin", Size: int64(len(data))}}, dir)
	task := wait(t, m, Done)
	got, err := os.ReadFile(task.Local)
	if err != nil || !bytes.Equal(got, data) {
		t.Fatalf("content differs (%d bytes, %v)", len(got), err)
	}
	if c.links.Load() < 2 {
		t.Errorf("expired link not renewed: %d links", c.links.Load())
	}
	if _, err := os.Stat(task.Local + partExt); !os.IsNotExist(err) {
		t.Error("part file left")
	}
}

func TestDownloadResumes(t *testing.T) {
	_, c, data := setup(t)
	dir := t.TempDir()
	local := filepath.Join(dir, "大文件.bin")
	// Two blocks were done before the app quit.
	part := make([]byte, len(data))
	copy(part[:2*defaultBlock], data[:2*defaultBlock])
	os.WriteFile(local+partExt, part, 0o644)
	meta, _ := json.Marshal(partMeta{Remote: "/大文件.bin", Size: int64(len(data)), Blocks: []bool{true, true, false, false}})
	os.WriteFile(local+partExt+metaExt, meta, 0o644)
	m := New(c, baidu.Expired, "")
	defer m.Close()
	m.Block = 1 << 20 // a new size since: the download keeps its own
	m.mu.Lock()
	m.add(&Task{Kind: Download, Name: "大文件.bin", Remote: "/大文件.bin", Local: local, Size: int64(len(data))})
	m.mu.Unlock()
	m.schedule()
	wait(t, m, Done)
	got, _ := os.ReadFile(local)
	if !bytes.Equal(got, data) {
		t.Fatal("resumed content differs")
	}
	if n := c.fetches.Load(); n != 2 {
		t.Errorf("fetched %d blocks, want the 2 left", n)
	}
}

// TestInterruptedDownloadResumes goes on by itself with a download the app
// was killed in the middle of, from the blocks its sidecar has, and leaves
// the tasks the user paused, done or failed alone.
func TestInterruptedDownloadResumes(t *testing.T) {
	_, c, data := setup(t)
	dir := t.TempDir()
	state := filepath.Join(dir, "tasks.json")
	local := filepath.Join(dir, "大文件.bin")
	// Two blocks were done when the app died: the part and its sidecar are
	// on the disk.
	part := make([]byte, len(data))
	copy(part[:2*defaultBlock], data[:2*defaultBlock])
	os.WriteFile(local+partExt, part, 0o644)
	meta, _ := json.Marshal(partMeta{Remote: "/大文件.bin", Size: int64(len(data)), Blocks: []bool{true, true, false, false}})
	os.WriteFile(local+partExt+metaExt, meta, 0o644)
	// The queue as the last save left it: one running when the app died, one
	// the user paused, one done and one failed.
	tasks := []Task{
		{ID: 1, Kind: Download, Name: "大文件.bin", Remote: "/大文件.bin", Local: local, Size: int64(len(data)), Done: 2 * defaultBlock, State: Running},
		{ID: 2, Kind: Download, Name: "停.bin", Remote: "/停.bin", Local: filepath.Join(dir, "停.bin"), Size: 10, State: Paused},
		{ID: 3, Kind: Download, Name: "好.bin", Remote: "/好.bin", Local: filepath.Join(dir, "好.bin"), Size: 10, Done: 10, State: Done},
		{ID: 4, Kind: Download, Name: "坏.bin", Remote: "/坏.bin", Local: filepath.Join(dir, "坏.bin"), Size: 10, State: Failed, Err: "网络错误"},
	}
	saved, _ := json.Marshal(tasks)
	os.WriteFile(state, saved, 0o600)

	m := New(c, baidu.Expired, state)
	defer m.Close()
	// Nothing goes on by itself: the interrupted one waits, paused, until it
	// is resumed.
	if x := taskByID(m.Tasks(), 1); x.State != Paused {
		t.Fatalf("an interrupted task loaded as %v, want paused", x.State)
	}
	time.Sleep(100 * time.Millisecond)
	if n := c.fetches.Load(); n != 0 {
		t.Fatalf("%d blocks fetched with nothing resumed", n)
	}

	if n := m.ResumeInterrupted(); n != 1 {
		t.Fatalf("ResumeInterrupted resumed %d tasks, want the 1 interrupted", n)
	}
	waitTask(t, m, 1, Done)
	if got, _ := os.ReadFile(local); !bytes.Equal(got, data) {
		t.Fatal("resumed content differs")
	}
	// It went on from the breakpoint: the two blocks the sidecar had were not
	// fetched again.
	if n := c.fetches.Load(); n != 2 {
		t.Errorf("fetched %d blocks, want the 2 left", n)
	}
	want := map[int64]State{1: Done, 2: Paused, 3: Done, 4: Failed}
	for _, x := range m.Tasks() {
		if x.State != want[x.ID] {
			t.Errorf("task %d (%s) is %v, want %v", x.ID, x.Name, x.State, want[x.ID])
		}
	}
	if n := m.ResumeInterrupted(); n != 0 {
		t.Errorf("a second ResumeInterrupted resumed %d tasks", n)
	}
}

func TestDownloadBlockSize(t *testing.T) {
	_, c, data := setup(t)
	dir := t.TempDir()
	m := New(c, baidu.Expired, "")
	defer m.Close()
	m.Block = 1 << 20
	m.AddDownloads([]baidu.File{{Path: "/大文件.bin", Name: "大文件.bin", Size: int64(len(data))}}, dir)
	task := wait(t, m, Done)
	got, _ := os.ReadFile(task.Local)
	if !bytes.Equal(got, data) {
		t.Fatal("content differs")
	}
	if want := int32((len(data) + 1<<20 - 1) / (1 << 20)); c.fetches.Load() != want {
		t.Errorf("fetched %d blocks, want %d of 1 MB", c.fetches.Load(), want)
	}
}

func TestFolderDownloadAndUpload(t *testing.T) {
	srv, c, _ := setup(t)
	dir := t.TempDir()
	m := New(c, baidu.Expired, filepath.Join(dir, "tasks.json"))
	defer m.Close()
	m.AddDownloads([]baidu.File{{Path: "/文档", Name: "文档", IsDir: true}}, dir)
	time.Sleep(200 * time.Millisecond)
	wait(t, m, Done)
	if _, err := os.Stat(filepath.Join(dir, "文档", "旅行计划.md")); err != nil {
		t.Fatalf("folder not downloaded: %v", err)
	}
	m.ClearFinished()

	up := filepath.Join(dir, "up")
	os.MkdirAll(filepath.Join(up, "sub"), 0o755)
	os.WriteFile(filepath.Join(up, "a.txt"), []byte("hello"), 0o644)
	os.WriteFile(filepath.Join(up, "sub", "b.txt"), []byte("world"), 0o644)
	m.AddUploads([]string{up}, "/备份", nil)
	time.Sleep(200 * time.Millisecond)
	wait(t, m, Done)
	if string(srv.Data("/备份/up/sub/b.txt")) != "world" {
		t.Error("folder not uploaded")
	}

	// The tasks are kept for the next launch.
	m2 := New(c, baidu.Expired, filepath.Join(dir, "tasks.json"))
	defer m2.Close()
	if len(m2.Tasks()) != 2 {
		t.Errorf("saved tasks %d", len(m2.Tasks()))
	}
}

// gated holds every range request until open is closed, or the request
// is cancelled.
type gated struct {
	*counting
	open chan struct{}
}

func (g *gated) Fetch(ctx context.Context, u string, off, n int64) (*http.Response, error) {
	select {
	case <-g.open:
	case <-ctx.Done():
		return nil, ctx.Err()
	}
	return g.counting.Fetch(ctx, u, off, n)
}

func TestHoldWaitsThenGoesOn(t *testing.T) {
	srv, c, data := setup(t)
	srv.Add(fakepan.Node{Path: "/小文件.bin", Data: data[:1000]})
	g := &gated{counting: c, open: make(chan struct{})}
	dir := t.TempDir()
	m := New(g, baidu.Expired, "")
	defer m.Close()
	m.AddDownloads([]baidu.File{{Path: "/大文件.bin", Name: "大文件.bin", Size: int64(len(data))}}, dir)
	wait(t, m, Running)
	m.Hold()
	m.AddDownloads([]baidu.File{{Path: "/小文件.bin", Name: "小文件.bin", Size: 1000}}, dir)
	close(g.open) // the network is back, but the queue holds
	time.Sleep(200 * time.Millisecond)
	for _, x := range m.Tasks() {
		if x.State != Queued {
			t.Fatalf("%s is %v while held, want queued", x.Name, x.State)
		}
	}
	if n := c.fetches.Load(); n != 0 {
		t.Fatalf("%d blocks fetched while held", n)
	}
	m.Unhold()
	wait(t, m, Done)
	got, _ := os.ReadFile(filepath.Join(dir, "大文件.bin"))
	if !bytes.Equal(got, data) {
		t.Fatal("content differs after the hold")
	}
}

// pausing stops an upload as its first part is in, and notes what each
// upload goes on from.
type pausing struct {
	*counting
	m     *Manager
	froms []*baidu.UploadState
	once  sync.Once
}

func (p *pausing) Upload(ctx context.Context, local, remote string, parallel int, progress func(done, total int64), from *baidu.UploadState, note func(baidu.UploadState)) error {
	p.froms = append(p.froms, from)
	return p.counting.Upload(ctx, local, remote, parallel, progress, from, func(s baidu.UploadState) {
		note(s)
		if slices.ContainsFunc(s.Parts, func(x string) bool { return x != "" }) {
			p.once.Do(func() {
				go p.m.PauseAll()
				<-ctx.Done()
			})
		}
	})
}

// TestUploadResumes goes on with an upload paused, and kept across a
// launch, from the parts it sent.
func TestUploadResumes(t *testing.T) {
	srv, c, _ := setup(t)
	dir := t.TempDir()
	data := make([]byte, 13<<20+5)
	rand.New(rand.NewSource(3)).Read(data)
	local := filepath.Join(dir, "大.bin")
	os.WriteFile(local, data, 0o644)
	state := filepath.Join(dir, "tasks.json")
	p := &pausing{counting: c}
	m := New(p, baidu.Expired, state)
	p.m = m
	m.AddUploads([]string{local}, "/", nil)
	time.Sleep(100 * time.Millisecond)
	paused := wait(t, m, Paused)
	if paused.Resume == nil || paused.Done == 0 {
		t.Fatalf("nothing kept to go on from: %+v", paused)
	}
	m.Close()

	m2 := New(p, baidu.Expired, state)
	defer m2.Close()
	m2.ResumeAll()
	wait(t, m2, Done)
	if !bytes.Equal(srv.Data("/大.bin"), data) {
		t.Fatal("content differs")
	}
	last := p.froms[len(p.froms)-1]
	if last == nil || last.Parts[0] == "" {
		t.Errorf("the second launch started afresh: %+v", last)
	}
	if m2.Tasks()[0].Resume != nil {
		t.Error("a finished upload keeps its parts")
	}
}

// TestUploadDropped starts afresh when the netdisk has let go of the
// parts sent.
func TestUploadDropped(t *testing.T) {
	srv, c, _ := setup(t)
	dir := t.TempDir()
	data := make([]byte, 9<<20)
	rand.New(rand.NewSource(4)).Read(data)
	local := filepath.Join(dir, "大.bin")
	os.WriteFile(local, data, 0o644)
	p := &pausing{counting: c}
	m := New(p, baidu.Expired, "")
	defer m.Close()
	p.m = m
	m.AddUploads([]string{local}, "/", nil)
	time.Sleep(100 * time.Millisecond)
	wait(t, m, Paused)
	srv.DropUploads()
	m.ResumeAll()
	wait(t, m, Done)
	if !bytes.Equal(srv.Data("/大.bin"), data) {
		t.Fatal("content differs")
	}
}

// slowUploads holds an upload once a part is in, so a test can catch the
// queue mid-flight, and records what each upload went on from.
type slowUploads struct {
	*counting
	gate  atomic.Bool   // hold an upload once a part of it is in
	part  chan struct{} // closed when the held upload has sent a part
	once  sync.Once
	mu    sync.Mutex
	froms []*baidu.UploadState
}

func (s *slowUploads) Upload(ctx context.Context, local, remote string, parallel int, progress func(done, total int64), from *baidu.UploadState, note func(baidu.UploadState)) error {
	s.mu.Lock()
	s.froms = append(s.froms, from)
	s.mu.Unlock()
	return s.counting.Upload(ctx, local, remote, parallel, progress, from, func(r baidu.UploadState) {
		note(r)
		if !s.gate.Load() || !slices.ContainsFunc(r.Parts, func(p string) bool { return p != "" }) {
			return
		}
		// A part of the upload is at the netdisk: hold it there until the
		// test's process is killed, which cancels it.
		s.once.Do(func() { close(s.part) })
		<-ctx.Done()
	})
}

// lastFrom is what the last upload started from.
func (s *slowUploads) lastFrom() *baidu.UploadState {
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.froms) == 0 {
		return nil
	}
	return s.froms[len(s.froms)-1]
}

// uploadsStarted is how many uploads began.
func (s *slowUploads) uploadsStarted() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return len(s.froms)
}

// TestInterruptedUploadResumesFromSavedParts starts an upload, reads the
// queue the running process wrote (what a hard kill leaves behind), and
// checks the next launch, once resumed, goes on from the parts the netdisk
// already has instead of sending them twice.
func TestInterruptedUploadResumesFromSavedParts(t *testing.T) {
	srv, c, _ := setup(t)
	dir := t.TempDir()
	data := make([]byte, 13<<20+5)
	rand.New(rand.NewSource(6)).Read(data)
	local := filepath.Join(dir, "大.bin")
	os.WriteFile(local, data, 0o644)
	// The queue of this launch, and the one the next launch finds.
	thisLaunch := filepath.Join(dir, "this.json")
	nextLaunch := filepath.Join(dir, "next.json")

	up := &slowUploads{counting: c, part: make(chan struct{})}
	up.gate.Store(true)
	m := New(up, baidu.Expired, thisLaunch)
	m.AddUploads([]string{local}, "/", nil)
	select {
	case <-up.part:
	case <-time.After(10 * time.Second):
		t.Fatal("no part went up")
	}
	// The queue is saved while the upload runs, with the part the netdisk
	// keeps: the process can be killed at any moment from here on.
	killed := waitSaved(t, thisLaunch, func(tasks []Task) bool {
		for _, x := range tasks {
			if x.Kind == Upload && x.State == Running && x.Resume != nil &&
				slices.ContainsFunc(x.Resume.Parts, func(p string) bool { return p != "" }) {
				return true
			}
		}
		return false
	})
	up.gate.Store(false)
	m.Close() // the kill
	if err := os.WriteFile(nextLaunch, killed, 0o600); err != nil {
		t.Fatal(err)
	}

	m2 := New(up, baidu.Expired, nextLaunch)
	defer m2.Close()
	var task Task
	for _, x := range m2.Tasks() {
		if x.Kind == Upload {
			task = x
		}
	}
	if task.State != Paused || task.Resume == nil {
		t.Fatalf("the interrupted upload loaded as %+v", task)
	}
	if n := m2.ResumeInterrupted(); n != 1 {
		t.Fatalf("ResumeInterrupted resumed %d tasks", n)
	}
	waitTask(t, m2, task.ID, Done)
	if !bytes.Equal(srv.Data("/大.bin"), data) {
		t.Fatal("content differs")
	}
	// The next launch went on from the saved part.
	if up.uploadsStarted() < 2 {
		t.Fatalf("%d uploads started, want the interrupted one and the one after it", up.uploadsStarted())
	}
	last := up.lastFrom()
	if last == nil || last.Parts[0] == "" {
		t.Fatalf("the next launch started afresh: %+v", last)
	}
}

// flaky fails the uploads it is given errors for, one error a try.
type flaky struct {
	*counting
	mu   sync.Mutex
	errs []error
	list map[string]error // folders that cannot be listed
}

func (f *flaky) Upload(ctx context.Context, local, remote string, parallel int, progress func(done, total int64), from *baidu.UploadState, note func(baidu.UploadState)) error {
	f.mu.Lock()
	var err error
	if len(f.errs) > 0 {
		err, f.errs = f.errs[0], f.errs[1:]
	}
	f.mu.Unlock()
	if err != nil {
		return err
	}
	return f.counting.Upload(ctx, local, remote, parallel, progress, from, note)
}

func (f *flaky) List(ctx context.Context, dir string, o baidu.Order) ([]baidu.File, error) {
	if err := f.list[dir]; err != nil {
		return nil, err
	}
	return f.counting.List(ctx, dir, o)
}

func TestRetriesByItself(t *testing.T) {
	defer func(d []time.Duration) { retryDelays = d }(retryDelays)
	retryDelays = []time.Duration{50 * time.Millisecond, 50 * time.Millisecond}
	srv, c, _ := setup(t)
	dir := t.TempDir()
	local := filepath.Join(dir, "a.txt")
	os.WriteFile(local, []byte("hello"), 0o644)
	f := &flaky{counting: c, errs: []error{errors.New("connection reset by peer")}}
	m := New(f, baidu.Expired, "")
	defer m.Close()
	m.AddUploads([]string{local}, "/", nil)
	task := wait(t, m, Done)
	if string(srv.Data("/a.txt")) != "hello" || task.Retries != 1 {
		t.Fatalf("retries %d, data %q", task.Retries, srv.Data("/a.txt"))
	}

	// What trying again cannot mend fails at once.
	f.errs = []error{baidu.ErrNoSpace}
	m.AddUploads([]string{local}, "/b", nil)
	time.Sleep(100 * time.Millisecond)
	for _, x := range m.Tasks() {
		if x.Remote == "/b/a.txt" && (x.State != Failed || x.Retries != 0) {
			t.Errorf("a full netdisk retried: %+v", x)
		}
	}
}

func TestFolderListFails(t *testing.T) {
	_, c, _ := setup(t)
	f := &flaky{counting: c, list: map[string]error{"/照片/京都": baidu.ErrNotLoggedIn}}
	m := New(f, baidu.Expired, "")
	defer m.Close()
	var skipped []string
	var mu sync.Mutex
	m.OnSkip = func(dir string, err error) { mu.Lock(); skipped = append(skipped, dir); mu.Unlock() }
	m.Hold() // queue only
	m.AddDownloads([]baidu.File{{Path: "/照片", Name: "照片", IsDir: true}}, t.TempDir())
	deadline := time.Now().Add(5 * time.Second)
	for (len(m.Tasks()) == 0 || m.Reading() > 0) && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	mu.Lock()
	defer mu.Unlock()
	if !slices.Equal(skipped, []string{"/照片/京都"}) || len(m.Tasks()) == 0 {
		t.Errorf("skipped %v, %d tasks", skipped, len(m.Tasks()))
	}
	for _, x := range m.Tasks() {
		if strings.HasPrefix(x.Remote, "/照片/京都/") {
			t.Errorf("queued from the folder that failed: %s", x.Remote)
		}
	}
}

// TestDownloadVerified checks a download against the MD5 the netdisk
// gives, downloading it afresh when it differs.
func TestDownloadVerified(t *testing.T) {
	defer func(d []time.Duration) { retryDelays = d }(retryDelays)
	retryDelays = []time.Duration{10 * time.Millisecond}
	srv, c, data := setup(t)
	files, _ := c.List(context.Background(), "/", baidu.Order{})
	i := slices.IndexFunc(files, func(f baidu.File) bool { return f.Name == "大文件.bin" })
	if files[i].MD5 == "" {
		t.Fatal("no MD5 listed")
	}
	dir := t.TempDir()
	m := New(c, baidu.Expired, "")
	defer m.Close()
	m.AddDownloads(files[i:i+1], dir)
	task := wait(t, m, Done)
	if got, _ := os.ReadFile(task.Local); !bytes.Equal(got, data) {
		t.Fatal("content differs")
	}

	// The netdisk's MD5 differs from what arrives: it fails, after trying
	// again, and leaves no part behind.
	srv.Add(fakepan.Node{Path: "/坏.bin", Data: data[:5<<20], MD5: "0123456789abcdef0123456789abcdef"})
	files, _ = c.List(context.Background(), "/", baidu.Order{})
	i = slices.IndexFunc(files, func(f baidu.File) bool { return f.Name == "坏.bin" })
	m.ClearFinished()
	m.AddDownloads(files[i:i+1], dir)
	task = wait(t, m, Failed)
	if task.Err != errCorrupt.Error() || task.Retries != maxRetries {
		t.Errorf("failed with %q after %d retries", task.Err, task.Retries)
	}
	if _, err := os.Stat(task.Local + partExt); !os.IsNotExist(err) {
		t.Error("the part is left")
	}
}

func TestDownloadDiskFull(t *testing.T) {
	defer func(f func(string) (int64, error)) { diskFree = f }(diskFree)
	diskFree = func(string) (int64, error) { return 1 << 20, nil }
	_, c, data := setup(t)
	m := New(c, baidu.Expired, "")
	defer m.Close()
	m.AddDownloads([]baidu.File{{Path: "/大文件.bin", Name: "大文件.bin", Size: int64(len(data))}}, t.TempDir())
	task := wait(t, m, Failed)
	if task.Retries != 0 || !strings.Contains(task.Err, "磁盘空间不足") {
		t.Errorf("%+v", task)
	}
}

// TestSpeedLimit holds a download to the speed set.
func TestSpeedLimit(t *testing.T) {
	_, c, data := setup(t)
	m := New(c, baidu.Expired, "")
	defer m.Close()
	m.Threads = 4
	rate := int64(len(data)) // the file in a second
	m.SetLimits(rate, 0)
	start := time.Now()
	m.AddDownloads([]baidu.File{{Path: "/大文件.bin", Name: "大文件.bin", Size: int64(len(data))}}, t.TempDir())
	wait(t, m, Done)
	if el := time.Since(start); el < 900*time.Millisecond {
		t.Errorf("took %v at %d B/s for %d bytes", el, rate, len(data))
	}
}

func TestLimiter(t *testing.T) {
	var l limiter
	l.set(1 << 20)
	start := time.Now()
	for range 8 {
		l.wait(context.Background(), 128<<10)
	}
	if el := time.Since(start); el < 900*time.Millisecond || el > 1500*time.Millisecond {
		t.Errorf("1 MB at 1 MB/s took %v", el)
	}
}

// TestUploadSpeedLimit holds an upload to the speed set.
func TestUploadSpeedLimit(t *testing.T) {
	srv, c, _ := setup(t)
	local := filepath.Join(t.TempDir(), "a.bin")
	data := make([]byte, 2<<20)
	os.WriteFile(local, data, 0o644)
	m := New(c, baidu.Expired, "")
	defer m.Close()
	m.SetLimits(0, 2<<20) // the file in a second
	start := time.Now()
	m.AddUploads([]string{local}, "/", nil)
	wait(t, m, Done)
	if el := time.Since(start); el < 900*time.Millisecond {
		t.Errorf("took %v", el)
	}
	if len(srv.Data("/a.bin")) != len(data) {
		t.Error("not uploaded")
	}
}

// limited is a netdisk whose downloads and uploads wait until their gate
// opens, counting how many of each ran together.
type limited struct {
	downGate, upGate chan struct{}

	mu             sync.Mutex
	down, up       int
	maxDown, maxUp int
}

func (n *limited) enter(upload bool) {
	n.mu.Lock()
	defer n.mu.Unlock()
	if upload {
		n.up++
		n.maxUp = max(n.maxUp, n.up)
		return
	}
	n.down++
	n.maxDown = max(n.maxDown, n.down)
}

func (n *limited) leave(upload bool) {
	n.mu.Lock()
	defer n.mu.Unlock()
	if upload {
		n.up--
	} else {
		n.down--
	}
}

func (n *limited) DownloadURL(ctx context.Context, p string) (string, error) {
	return "http://example.invalid" + p, nil
}

func (n *limited) Fetch(ctx context.Context, u string, off, size int64) (*http.Response, error) {
	n.enter(false)
	defer n.leave(false)
	select {
	case <-n.downGate:
	case <-ctx.Done():
		return nil, ctx.Err()
	}
	return &http.Response{
		StatusCode: http.StatusOK,
		Body:       io.NopCloser(bytes.NewReader(make([]byte, size))),
		Header:     http.Header{},
	}, nil
}

func (n *limited) List(ctx context.Context, dir string, o baidu.Order) ([]baidu.File, error) {
	return nil, nil
}

func (n *limited) Upload(ctx context.Context, local, remote string, parallel int, progress func(done, total int64), from *baidu.UploadState, note func(baidu.UploadState)) error {
	n.enter(true)
	defer n.leave(true)
	select {
	case <-n.upGate:
	case <-ctx.Done():
		return ctx.Err()
	}
	st, err := os.Stat(local)
	if err != nil {
		return err
	}
	progress(st.Size(), st.Size())
	return nil
}

// TestParallelLimitsByKind holds downloads and uploads of their own limits:
// two downloads and one upload run together while the rest wait, and the
// downloads' saturation never holds the upload back.
func TestParallelLimitsByKind(t *testing.T) {
	dir := t.TempDir()
	n := &limited{downGate: make(chan struct{}), upGate: make(chan struct{})}
	m := New(n, baidu.Expired, "")
	defer m.Close()
	m.Configure(1, 1, 2, 1)
	if info := m.Info(); info.Threads != 1 || info.Upload != 1 ||
		info.ParallelDown != 2 || info.ParallelUp != 1 || info.Shared {
		t.Fatalf("Info = %+v", info)
	}

	var files []baidu.File
	for i := range 4 {
		name := fmt.Sprintf("d%d.bin", i)
		files = append(files, baidu.File{Path: "/" + name, Name: name, Size: 1024})
	}
	m.AddDownloads(files, dir)
	var locals []string
	for i := range 3 {
		p := filepath.Join(dir, fmt.Sprintf("u%d.bin", i))
		if err := os.WriteFile(p, make([]byte, 2048), 0o644); err != nil {
			t.Fatal(err)
		}
		locals = append(locals, p)
	}
	m.AddUploads(locals, "/上传", nil)

	// Two downloads and one upload run; the other tasks wait in the queue.
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		down, up := 0, 0
		for _, x := range m.Tasks() {
			if x.State == Running {
				if x.Kind == Download {
					down++
				} else {
					up++
				}
			}
		}
		if down == 2 && up == 1 {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	down, up := 0, 0
	for _, x := range m.Tasks() {
		if x.State == Running {
			if x.Kind == Download {
				down++
			} else {
				up++
			}
		}
	}
	if down != 2 || up != 1 {
		t.Fatalf("%d downloads and %d uploads run, want 2 and 1", down, up)
	}
	n.mu.Lock()
	maxDown, maxUp := n.maxDown, n.maxUp
	n.mu.Unlock()
	if maxDown > 2 || maxUp > 1 {
		t.Fatalf("ran %d downloads and %d uploads at once, over the limits", maxDown, maxUp)
	}

	close(n.downGate)
	close(n.upGate)
	wait(t, m, Done)
}

// TestInfoSharesParallel keeps the desktop app's one shared cap: with only
// Parallel set, Info reports both directions at that number and shared.
func TestInfoSharesParallel(t *testing.T) {
	m := New(&limited{}, baidu.Expired, "")
	defer m.Close()
	m.mu.Lock()
	m.Parallel, m.ParallelDownload, m.ParallelUpload = 3, 0, 0
	m.mu.Unlock()
	if info := m.Info(); !info.Shared || info.ParallelDown != 3 || info.ParallelUp != 3 {
		t.Fatalf("Info = %+v", info)
	}
}
