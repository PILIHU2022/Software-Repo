package service

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
)

// testIndex makes an index for uid 1 / gen 2 over dirs.
func testIndex(dirs map[string][]File, complete bool) *searchIndex {
	i := &searchIndex{
		uid: 1, gen: 2, dirs: dirs, loaded: true, complete: complete,
		crawledAt: time.Now(),
	}
	i.recountLocked()
	return i
}

// stopIndexTimer keeps a test from leaving the debounced save running.
func stopIndexTimer(s *Service) {
	s.index.mu.Lock()
	if s.index.saveTimer != nil {
		s.index.saveTimer.Stop()
		s.index.saveTimer = nil
	}
	s.index.mu.Unlock()
}

func TestIndexUsableNeedsCompleteSubtree(t *testing.T) {
	dirs := map[string][]File{
		"/": {
			{Name: "a", Path: "/a", IsDir: true},
			{Name: "b", Path: "/b", IsDir: true},
			{Name: "x.txt", Path: "/x.txt"},
		},
		"/a": {
			{Name: "deep", Path: "/a/deep", IsDir: true},
		},
		"/a/deep": {},
	}
	i := testIndex(dirs, false)
	if !i.indexUsableLocked("/a", 1, 2) {
		t.Error("a fully listed subtree was not usable")
	}
	if i.indexUsableLocked("/", 1, 2) {
		t.Error("a subtree with an unlisted folder was usable")
	}
	// The missing listing is /b: once it is there the root is usable.
	i.dirs["/b"] = nil
	i.dirCount++
	if !i.indexUsableLocked("/", 1, 2) {
		t.Error("the root was not usable after listing every folder")
	}
	// A different account or generation does not describe this disk.
	if i.indexUsableLocked("/", 2, 2) {
		t.Error("another account's index was usable")
	}
	if i.indexUsableLocked("/", 1, 3) {
		t.Error("an index of another generation was usable")
	}
	// A stale index is not usable.
	i.stale = true
	if i.indexUsableLocked("/", 1, 2) {
		t.Error("a stale index was usable")
	}
	i.stale = false
	// A crawl under way stages a new tree but the old one keeps answering.
	i.running = true
	if !i.indexUsableLocked("/a", 1, 2) {
		t.Error("the live tree stopped answering while a crawl ran")
	}
	i.running = false
	// A finished full crawl covers folders that the partial checks above
	// would reject, but not a folder it never saw.
	i.complete = true
	delete(i.dirs, "/b")
	if !i.indexUsableLocked("/", 1, 2) {
		t.Error("a complete crawl was not usable")
	}
	if i.indexUsableLocked("/没有这个目录", 1, 2) {
		t.Error("a complete crawl answered for a folder it never saw")
	}
}

func TestIndexDepthLimit(t *testing.T) {
	// A chain deeper than the walk cap cannot be proven complete, so a
	// search under it falls back rather than going silent.
	dirs := map[string][]File{}
	const depth = searchIndexMaxDepth + 3
	parent := "/"
	for d := 0; d < depth; d++ {
		child := cleanPath(parent + "/d" + itoa(d))
		dirs[parent] = []File{{Name: "d" + itoa(d), Path: child, IsDir: true}}
		dirs[child] = nil
		parent = child
	}
	i := testIndex(dirs, false)
	if i.indexUsableLocked("/", 1, 2) {
		t.Error("a tree deeper than the walk cap was usable")
	}
	if treeComplete(dirs) {
		t.Error("treeComplete accepted a tree deeper than the walk cap")
	}
}

func TestLocalSearchFiltersSortsAndIgnoresOrphans(t *testing.T) {
	dirs := map[string][]File{
		"/": {
			{Name: "读我.txt", Path: "/读我.txt"},
			{Name: "照片", Path: "/照片", IsDir: true},
			{Name: "旅行计划.md", Path: "/旅行计划.md"},
		},
		"/照片": {
			{Name: "读我.png", Path: "/照片/读我.png"},
			{Name: "其他.txt", Path: "/照片/其他.txt"},
		},
		// Not named by any listing: a deleted folder's old subtree must not
		// leak into results.
		"/孤儿": {
			{Name: "读我-old.md", Path: "/孤儿/读我-old.md"},
		},
	}
	s := &Service{user: &baidu.User{UID: 1}}
	s.recycleGen = 2
	s.index = *testIndex(dirs, true)

	hit := s.localSearch("/照片", "读我")
	if !hit.ok {
		t.Fatal("localSearch refused a complete index")
	}
	if hit.more {
		t.Error("more was set for a small result")
	}
	if len(hit.files) != 1 || hit.files[0].Path != "/照片/读我.png" {
		t.Errorf("localSearch(/照片) = %+v", hit.files)
	}
	if hit.stale {
		t.Error("a fresh complete cache was reported stale")
	}
	if hit.crawledAt.IsZero() {
		t.Error("a cache hit has no crawledAt")
	}

	hit = s.localSearch("/", "读我")
	if !hit.ok {
		t.Fatal("localSearch(/) refused a complete index")
	}
	// Two real results; the orphaned folder is not reachable from "/".
	if len(hit.files) != 2 {
		t.Fatalf("localSearch(/) = %+v", hit.files)
	}
	want := []string{"/照片/读我.png", "/读我.txt"}
	for i, w := range want {
		if hit.files[i].Path != w {
			t.Errorf("result %d = %q, want %q", i, hit.files[i].Path, w)
		}
	}

	// Matching is case-insensitive.
	if hit := s.localSearch("/", "TXT"); !hit.ok || len(hit.files) != 2 {
		t.Errorf("case-insensitive search = %+v", hit.files)
	}

	// The live tree answers while a crawl is staging a new one.
	s.index.running = true
	if hit := s.localSearch("/照片", "读我"); !hit.ok {
		t.Error("localSearch refused the live tree during a crawl")
	}
	s.index.running = false

	// A subtree the cache only knows partly is refused, so the caller asks
	// the netdisk instead.
	s.index.complete = false
	s.index.dirs["/照片"] = append(s.index.dirs["/照片"],
		File{Name: "子目录", Path: "/照片/子目录", IsDir: true})
	if hit := s.localSearch("/照片", "读我"); hit.ok {
		t.Error("localSearch used an incomplete subtree")
	}
}

func TestLocalSearchCapsResults(t *testing.T) {
	entries := make([]File, searchIndexResultLimit+7)
	for i := range entries {
		entries[i] = File{Name: "文件" + string(rune('a'+i%26)), Path: "/f" + itoa(i)}
	}
	s := &Service{user: &baidu.User{UID: 1}}
	s.index = searchIndex{uid: 1, gen: 0, loaded: true, complete: true, dirs: map[string][]File{"/": entries}}
	s.index.recountLocked()
	if s.index.files != len(entries) {
		t.Fatalf("indexed files = %d, want %d", s.index.files, len(entries))
	}
	hit := s.localSearch("/", "文件")
	if !hit.ok {
		t.Fatal("localSearch refused a complete index")
	}
	if len(hit.files) != searchIndexResultLimit {
		t.Errorf("returned %d files, want the cap %d", len(hit.files), searchIndexResultLimit)
	}
	if !hit.more {
		t.Error("more was not set when the cap was hit")
	}
}

func TestIndexPutDropsDeletedSubtree(t *testing.T) {
	s := &Service{user: &baidu.User{UID: 1}}
	s.index = searchIndex{uid: 1, loaded: true, complete: true, dirs: map[string][]File{
		"/":  {{Name: "a", Path: "/a", IsDir: true}},
		"/a": {{Name: "b", Path: "/a/b", IsDir: true}, {Name: "keep.txt", Path: "/a/keep.txt"}},
		"/a/b": {
			{Name: "deleted.txt", Path: "/a/b/deleted.txt"},
		},
	}}
	s.index.recountLocked()
	t.Cleanup(func() { stopIndexTimer(s) })

	// /a/b was deleted remotely; refreshing /a no longer names it.
	s.indexPut("/a", []File{{Name: "keep.txt", Path: "/a/keep.txt"}})
	if _, ok := s.index.dirs["/a/b"]; ok {
		t.Fatal("the deleted folder's listing survived the parent refresh")
	}
	if s.index.complete != true {
		t.Error("a deletion made the tree incomplete")
	}
	hit := s.localSearch("/a", "deleted")
	if !hit.ok {
		t.Fatal("the refreshed folder is not searchable")
	}
	if len(hit.files) != 0 {
		t.Errorf("a deleted file was returned: %+v", hit.files)
	}
	if s.index.files != 1 || s.index.dirCount != 2 {
		t.Errorf("counts after delete = dirs %d files %d", s.index.dirCount, s.index.files)
	}
}

func TestIndexPutNewChildMarksIncomplete(t *testing.T) {
	s := &Service{user: &baidu.User{UID: 1}}
	s.index = searchIndex{uid: 1, loaded: true, complete: true, dirs: map[string][]File{
		"/":  {{Name: "a", Path: "/a", IsDir: true}},
		"/a": {{Name: "keep.txt", Path: "/a/keep.txt"}},
	}}
	s.index.recountLocked()
	t.Cleanup(func() { stopIndexTimer(s) })

	// A folder appeared under /a after the crawl and has no listing yet, so
	// a search of /a would silently miss it: the cache is no longer
	// complete and the caller falls back to the netdisk.
	s.indexPut("/a", []File{
		{Name: "keep.txt", Path: "/a/keep.txt"},
		{Name: "new", Path: "/a/new", IsDir: true},
	})
	if s.index.complete {
		t.Fatal("a newly named, unlisted folder left the cache complete")
	}
	if hit := s.localSearch("/a", "keep"); hit.ok {
		t.Error("localSearch answered for a tree with an unlisted new folder")
	}

	// Listing the new folder makes /a's subtree complete again, but the
	// cache as a whole is still incomplete (stale for the UI).
	s.indexPut("/a/new", []File{{Name: "inside.txt", Path: "/a/new/inside.txt"}})
	hit := s.localSearch("/a", "keep")
	if !hit.ok {
		t.Fatal("the subtree is still not searchable after listing the new folder")
	}
	if !hit.stale {
		t.Error("an incomplete cache was not reported stale")
	}
}

func TestIndexPutCopiesAndCounts(t *testing.T) {
	s := &Service{user: &baidu.User{UID: 1}}
	s.index.uid = 1
	t.Cleanup(func() { stopIndexTimer(s) })

	files := []File{
		{Name: "a.txt", Path: "/a.txt"},
		{Name: "目录", Path: "/目录", IsDir: true},
	}
	s.indexPut("/", files)
	files[0].Name = "changed"
	got := s.index.dirs["/"]
	if len(got) != 2 || got[0].Name != "a.txt" {
		t.Fatalf("stored listing = %+v", got)
	}
	// dirs counts folders listed; files counts only files.
	if s.index.dirCount != 1 || s.index.files != 1 {
		t.Errorf("counts = dirs %d, files %d; want 1 and 1", s.index.dirCount, s.index.files)
	}
	// Replacing a listing updates the file count without double counting.
	s.indexPut("/", []File{{Name: "b.txt", Path: "/b.txt"}})
	if s.index.dirCount != 1 || s.index.files != 1 {
		t.Errorf("counts after replace = dirs %d, files %d", s.index.dirCount, s.index.files)
	}
	// A listing of another account is ignored.
	s.indexPut("/", files)
	s.user = &baidu.User{UID: 9}
	before := len(s.index.dirs["/"])
	s.indexPut("/", []File{{Name: "other", Path: "/other"}})
	if len(s.index.dirs["/"]) != before {
		t.Error("indexPut recorded another account's listing")
	}
}

func TestIndexPersistenceRoundTrip(t *testing.T) {
	dir := t.TempDir()
	now := time.Unix(1_700_000_000, 0).UTC()
	s := &Service{cfg: Config{DataDir: dir}}
	s.index.uid = 1
	s.index.gen = 7
	s.index.loaded = true
	s.index.complete = true
	s.index.crawledAt = now
	s.index.dirs = map[string][]File{
		"/": {
			{Name: "a.txt", Path: "/a.txt", Size: 12, MD5: "abc", FsID: 9, Thumb: "https://x/signed?e=1"},
			{Name: "目录", Path: "/目录", IsDir: true},
		},
		"/目录": {},
	}
	s.index.recountLocked()
	s.saveIndex()

	p := filepath.Join(dir, searchIndexFile)
	fi, err := os.Stat(p)
	if err != nil {
		t.Fatalf("the index file was not written: %v", err)
	}
	if perm := fi.Mode().Perm(); perm != 0o600 {
		t.Errorf("index file mode = %o, want 600", perm)
	}
	raw, err := os.ReadFile(p)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(raw), "signed?e=1") {
		t.Error("the cache file kept a signed thumbnail URL")
	}

	// The same account and generation gets the tree back, without the
	// thumbnail URL.
	s2 := &Service{cfg: Config{DataDir: dir}}
	s2.index.uid = 1
	s2.index.gen = 7
	s2.loadIndexLocked()
	if !s2.index.complete || s2.index.truncated || s2.index.dirCount != 2 || s2.index.files != 1 {
		t.Fatalf("loaded index: complete=%v truncated=%v dirs=%d files=%d",
			s2.index.complete, s2.index.truncated, s2.index.dirCount, s2.index.files)
	}
	got := s2.index.dirs["/"]
	if len(got) != 2 || got[0].MD5 != "abc" || got[0].FsID != 9 || !got[1].IsDir {
		t.Errorf("loaded listing = %+v", got)
	}
	if got[0].Thumb != "" {
		t.Error("a thumbnail URL was loaded from the cache file")
	}
	if !s2.index.crawledAt.Equal(now) {
		t.Errorf("crawledAt = %v, want %v", s2.index.crawledAt, now)
	}
	if !s2.index.indexUsableLocked("/", 1, 7) {
		t.Error("a loaded complete index was not usable")
	}

	// Another generation, or another account, discards the tree.
	for _, c := range []struct {
		name string
		uid  uint64
		gen  uint64
	}{
		{"generation", 1, 8},
		{"account", 2, 7},
	} {
		s3 := &Service{cfg: Config{DataDir: dir}}
		s3.index.uid = c.uid
		s3.index.gen = c.gen
		s3.loadIndexLocked()
		if len(s3.index.dirs) != 0 || s3.index.complete {
			t.Errorf("%s mismatch loaded the index: %d dirs, complete=%v",
				c.name, len(s3.index.dirs), s3.index.complete)
		}
	}
}

// TestIndexSaveSkipsLoadedAndCrawl guards a sign-in and a running crawl from
// replacing a good cache with an empty or unfinished tree.
func TestIndexSaveSkipsLoadedAndCrawl(t *testing.T) {
	dir := t.TempDir()
	s := &Service{cfg: Config{DataDir: dir}}
	s.index.uid = 1
	s.index.gen = 7
	s.index.loaded = true
	s.index.dirs = map[string][]File{"/": {{Name: "a", Path: "/a"}}}
	s.index.recountLocked()
	s.saveIndex()

	// Not loaded: no write.
	s2 := &Service{cfg: Config{DataDir: dir}}
	s2.index.uid = 1
	s2.index.gen = 7
	s2.saveIndex()
	// Crawling: no write while the staged tree is being built.
	s3 := &Service{cfg: Config{DataDir: dir}}
	s3.index.uid = 1
	s3.index.gen = 7
	s3.index.loaded = true
	s3.index.running = true
	s3.index.dirs = map[string][]File{"/": {{Name: "b", Path: "/b"}}}
	s3.saveIndex()

	loaded := &Service{cfg: Config{DataDir: dir}}
	loaded.index.uid = 1
	loaded.index.gen = 7
	loaded.loadIndexLocked()
	got := loaded.index.dirs["/"]
	if len(got) != 1 || got[0].Path != "/a" {
		t.Errorf("the cache file was replaced while unfinished: %+v", got)
	}
}

// TestIndexEpochRejectsStaleCrawl covers sign-out / sign-in: a crawl from
// the old session can neither stage nor finalize after the index is reset,
// and the saved tree is picked up again for the same account.
func TestIndexEpochRejectsStaleCrawl(t *testing.T) {
	dir := t.TempDir()
	s := &Service{cfg: Config{DataDir: dir}, user: &baidu.User{UID: 1}}
	s.index.uid = 1
	s.index.gen = 0
	s.index.loaded = true
	s.index.complete = true
	s.index.crawledAt = time.Now()
	s.index.dirs = map[string][]File{
		"/": {{Name: "a.txt", Path: "/a.txt"}},
	}
	s.index.recountLocked()
	s.saveIndex()
	oldEpoch := s.index.epoch

	// A crawl under way when the user signs out is cancelled and its epoch
	// invalidated.
	cancelled := false
	s.index.mu.Lock()
	s.index.running = true
	s.index.cancel = func() { cancelled = true }
	s.index.mu.Unlock()
	s.forgetIndex()
	if !cancelled {
		t.Error("sign-out did not cancel the crawl")
	}
	if s.index.uid != 0 || len(s.index.dirs) != 0 {
		t.Fatal("sign-out left the index in place")
	}
	// A late staging write from the old session is ignored, before and
	// after the next sign-in.
	s.indexStagePut("/late", []File{{Name: "x", Path: "/late/x"}}, 1, oldEpoch)
	if len(s.index.dirs) != 0 {
		t.Error("a stale staging write landed in the cache")
	}
	s.attachIndex() // same account: uid 1, gen 0
	s.index.mu.Lock()
	s.index.running = true
	s.index.mu.Unlock()
	s.indexStagePut("/late", []File{{Name: "x", Path: "/late/x"}}, 1, oldEpoch)
	if len(s.index.dirs) != 0 {
		t.Error("a stale staging write landed after re-attach")
	}
	s.index.mu.Lock()
	s.index.running = false
	s.index.mu.Unlock()

	// The same account's saved tree is loaded again lazily.
	s.loadIndexLocked()
	if len(s.index.dirs) != 1 || !s.index.complete {
		t.Fatalf("the saved tree was not restored: %+v", s.index.dirs)
	}
	if _, ok := s.index.dirs["/late"]; ok {
		t.Error("a stale crawl's folder is in the restored cache")
	}
}

func TestPreviewProgressRegistry(t *testing.T) {
	s := &Service{}
	if got := s.PreviewProgress("/文档/a.txt"); got.Phase != "" || got.Percent != 0 {
		t.Errorf("unknown path = %+v, want an empty phase", got)
	}

	// A download in progress reports bytes, a percentage and a speed.
	s.preview.begin("/文档/a.txt", 1000)
	s.preview.advance("/文档/a.txt", 250)
	s.preview.advance("/文档/a.txt", 200)  // callbacks may arrive out of order
	got := s.PreviewProgress("文档/a.txt") // cleanPath matches begin
	if got.Phase != PreviewFetching {
		t.Errorf("phase = %q, want %q", got.Phase, PreviewFetching)
	}
	if got.Done != 250 || got.Total != 1000 || got.Percent != 25 {
		t.Errorf("progress = %+v", got)
	}
	if got.Elapsed < 0 || got.Speed < 0 {
		t.Errorf("elapsed/speed = %v/%v", got.Elapsed, got.Speed)
	}

	// A stalled download is not evicted by the short terminal TTL: it is
	// still in flight and a later finish must be visible.
	s.preview.mu.Lock()
	s.preview.entries["/文档/a.txt"].touched = time.Now().Add(-2 * previewProgressTTL)
	s.preview.mu.Unlock()
	if got := s.PreviewProgress("/文档/a.txt"); got.Phase != PreviewFetching {
		t.Fatalf("a stalled in-flight download was evicted: %+v", got)
	}
	s.preview.finish("/文档/a.txt")
	if got := s.PreviewProgress("/文档/a.txt"); got.Phase != PreviewReady || got.Percent != 100 || got.Done != 1000 {
		t.Errorf("finishing a stalled download = %+v", got)
	}

	// Parsing is active too: a long PDF parse survives the terminal TTL.
	s.preview.begin("/文档/b.pdf", 5000)
	s.preview.setPhase("/文档/b.pdf", PreviewParsing)
	s.preview.mu.Lock()
	s.preview.entries["/文档/b.pdf"].touched = time.Now().Add(-2 * previewProgressTTL)
	s.preview.mu.Unlock()
	if got := s.PreviewProgress("/文档/b.pdf"); got.Phase != PreviewParsing {
		t.Errorf("a long parse was evicted: %+v", got)
	}
	s.preview.fail("/文档/b.pdf", errors.New("解析失败"))
	if got := s.PreviewProgress("/文档/b.pdf"); got.Phase != PreviewError || got.Error != "解析失败" {
		t.Errorf("error = %+v", got)
	}

	// A terminal entry expires after the short TTL and is pruned.
	s.preview.mu.Lock()
	s.preview.entries["/文档/a.txt"].touched = time.Now().Add(-previewProgressTTL - time.Second)
	s.preview.mu.Unlock()
	if got := s.PreviewProgress("/文档/a.txt"); got.Phase != "" {
		t.Errorf("an expired entry still reports %q", got.Phase)
	}
	s.preview.mu.Lock()
	_, still := s.preview.entries["/文档/a.txt"]
	s.preview.mu.Unlock()
	if still {
		t.Error("the expired entry was not pruned")
	}

	// An active entry has a much longer wall-clock cap.
	s.preview.begin("/文档/c.txt", 10)
	s.preview.mu.Lock()
	s.preview.entries["/文档/c.txt"].started = time.Now().Add(-previewProgressActiveMax - time.Second)
	s.preview.mu.Unlock()
	if got := s.PreviewProgress("/文档/c.txt"); got.Phase != "" {
		t.Errorf("an abandoned active entry still reports %q", got.Phase)
	}
}

// itoa is a tiny test helper so the test needs no strconv import for one
// index.
func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	var b [20]byte
	i := len(b)
	for n > 0 {
		i--
		b[i] = byte('0' + n%10)
		n /= 10
	}
	return string(b[i:])
}
