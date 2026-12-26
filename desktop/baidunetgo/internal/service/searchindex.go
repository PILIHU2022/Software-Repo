package service

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
)

// The search index caches the netdisk's directory tree and each entry's
// small metadata — name, path, size, MD5, times and fs_id — so a search can
// be answered without a netdisk round trip. It is kept in the data
// directory and lives for one account; the netdisk's change counter says
// when it no longer describes the disk.
const (
	searchIndexFile    = "search-index.json"
	searchIndexVersion = 1
	// Limits keep the cache (and the JSON file it is saved as) small enough
	// for a phone. A larger disk is indexed partially and the UI keeps
	// asking the netdisk for the rest.
	searchIndexMaxDirs  = 8000
	searchIndexMaxFiles = 50000
	// searchIndexMaxDepth bounds a search's walk of the cached tree.
	searchIndexMaxDepth = 100
	// searchIndexWorkers is how many directories are listed at once.
	searchIndexWorkers = 4
	// searchIndexFreshFor is how long a completed crawl is trusted without
	// being refreshed in the background.
	searchIndexFreshFor = 30 * time.Minute
	// searchIndexRetryAfter throttles a retried crawl, so a search on a
	// truncated or failed cache does not restart the crawl every time.
	searchIndexRetryAfter = time.Minute
	// searchIndexResultLimit caps the files one local search returns.
	searchIndexResultLimit = 3000
	// searchIndexSaveDelay debounces saving after listings.
	searchIndexSaveDelay = 3 * time.Second
)

// SearchResult is what a search returns: the files, and where they came
// from so the UI can say when it is reading the local cache. Stale warns
// that the cache answered but needs refreshing; CrawledAt is when it was
// built ("" when no cache was used).
type SearchResult struct {
	Files     []File `json:"files"`
	More      bool   `json:"more"`
	Source    string `json:"source"` // "cache" or "netdisk"
	Indexed   int    `json:"indexed"`
	Indexing  bool   `json:"indexing"`
	Stale     bool   `json:"stale"`
	CrawledAt string `json:"crawledAt"`
}

// IndexStatus says how far the directory cache has got.
type IndexStatus struct {
	Running   bool   `json:"running"`
	Complete  bool   `json:"complete"`
	Stale     bool   `json:"stale"`
	Dirs      int    `json:"dirs"`
	Files     int    `json:"files"`
	CrawledAt string `json:"crawledAt"`
	Truncated bool   `json:"truncated"`
	Error     string `json:"error"`
}

// searchIndexCache is the on-disk shape of the index.
type searchIndexCache struct {
	Version   int               `json:"version"`
	UID       uint64            `json:"uid"`
	Gen       uint64            `json:"gen"`
	CrawledAt time.Time         `json:"crawled_at"`
	Complete  bool              `json:"complete"`
	Truncated bool              `json:"truncated,omitempty"`
	Dirs      map[string][]File `json:"dirs"`
}

// searchIndex is the in-memory directory cache. Its mutex guards every
// field; the crawl goroutine writes through the same methods. epoch is
// bumped whenever the index is attached or forgotten, so a crawl that
// outlived its sign-in cannot write its results back.
//
// A crawl never touches dirs: it builds stage, which is swapped in whole
// when the crawl finishes, so searches keep using the previous tree while
// it runs. livePuts remembers listings made through List during the crawl
// (and their times), so the swap can overlay the folders the user just
// browsed over the staged ones.
type searchIndex struct {
	mu        sync.Mutex
	dirs      map[string][]File
	loaded    bool
	uid       uint64
	gen       uint64
	epoch     uint64
	stale     bool
	complete  bool
	truncated bool
	crawledAt time.Time
	startedAt time.Time
	// lastAttempt is when a crawl last started or finished; the throttle
	// uses it so a long crawl is not immediately retried when it ends.
	lastAttempt time.Time
	running     bool
	cancel      context.CancelFunc
	files       int
	dirCount    int
	lastErr     string
	saveTimer   *time.Timer
	// dirty is set by a listing that has not reached the cache file yet.
	dirty bool
	// saveMu serializes the atomic file replacements.
	saveMu sync.Mutex

	// stage is the tree a crawl under way is filling; stageDirs and
	// stageFiles count it for the progress the UI shows. Both are only
	// meaningful while running.
	stage      map[string][]File
	stageDirs  int
	stageFiles int
	// livePuts is the time of the last List listing per folder while a
	// crawl runs. Its nil-ness is not meaningful.
	livePuts map[string]time.Time
}

// indexCachePath is where the index is kept.
func (s *Service) indexCachePath() string {
	if s.cfg.DataDir == "" {
		return ""
	}
	return filepath.Join(s.cfg.DataDir, searchIndexFile)
}

// attachIndex prepares the index for the signed-in account. Loading the
// file itself is lazy: the first list or search reads it.
func (s *Service) attachIndex() {
	// accountUID and netdiskGeneration take s.mu. Read them before taking
	// the index's lock so the two locks are never held in the other order.
	uid, gen := s.accountUID(), s.netdiskGeneration()
	i := &s.index
	i.mu.Lock()
	i.epoch++
	if i.cancel != nil {
		i.cancel()
		i.cancel = nil
	}
	if i.saveTimer != nil {
		i.saveTimer.Stop()
		i.saveTimer = nil
	}
	i.dirs = nil
	i.stage = nil
	i.livePuts = nil
	i.stageDirs = 0
	i.stageFiles = 0
	i.loaded = false
	i.uid = uid
	i.gen = gen
	i.stale = false
	i.complete = false
	i.truncated = false
	i.crawledAt = time.Time{}
	i.startedAt = time.Time{}
	i.lastAttempt = time.Time{}
	i.running = false
	i.files = 0
	i.dirCount = 0
	i.lastErr = ""
	i.dirty = false
	i.mu.Unlock()
}

// forgetIndex drops the in-memory index (sign-out). The file stays so the
// same account can pick it up next time.
func (s *Service) forgetIndex() {
	i := &s.index
	i.mu.Lock()
	i.epoch++
	if i.cancel != nil {
		i.cancel()
		i.cancel = nil
	}
	if i.saveTimer != nil {
		i.saveTimer.Stop()
		i.saveTimer = nil
	}
	i.dirs = nil
	i.stage = nil
	i.livePuts = nil
	i.stageDirs = 0
	i.stageFiles = 0
	i.loaded = false
	i.uid = 0
	i.gen = 0
	i.stale = false
	i.complete = false
	i.truncated = false
	i.crawledAt = time.Time{}
	i.startedAt = time.Time{}
	i.lastAttempt = time.Time{}
	i.running = false
	i.files = 0
	i.dirCount = 0
	i.lastErr = ""
	i.dirty = false
	i.mu.Unlock()
}

// loadIndexLocked reads the saved index once, when it matches the account
// and netdisk generation. Thumbnail URLs are signed and expire, so they are
// dropped on the way in as well as on the way out. The caller holds i.mu.
func (s *Service) loadIndexLocked() {
	i := &s.index
	if i.loaded {
		return
	}
	i.loaded = true
	if i.uid == 0 || i.dirs != nil {
		return
	}
	p := s.indexCachePath()
	if p == "" {
		i.dirs = map[string][]File{}
		return
	}
	data, err := os.ReadFile(p)
	if err != nil {
		i.dirs = map[string][]File{}
		return
	}
	var c searchIndexCache
	if err := json.Unmarshal(data, &c); err != nil {
		i.dirs = map[string][]File{}
		return
	}
	if c.Version != searchIndexVersion || c.UID != i.uid || c.Gen != i.gen || len(c.Dirs) == 0 {
		i.dirs = map[string][]File{}
		return
	}
	for _, files := range c.Dirs {
		stripThumbs(files)
	}
	i.dirs = c.Dirs
	i.crawledAt = c.CrawledAt
	i.complete = c.Complete
	i.truncated = c.Truncated
	i.stale = false
	i.recountLocked()
}

// recountLocked recomputes the entry counts. It is O(directories) and only
// runs when an index is loaded or replaced.
func (i *searchIndex) recountLocked() {
	i.dirCount, i.files = countTree(i.dirs)
}

// countTree counts the listed folders and the non-directory entries.
func countTree(dirs map[string][]File) (folders, files int) {
	folders = len(dirs)
	for _, entries := range dirs {
		files += countFileEntries(entries)
	}
	return folders, files
}

// countFileEntries counts the non-directory entries of a listing; the
// directory limit counts listings instead.
func countFileEntries(files []File) int {
	n := 0
	for _, f := range files {
		if !f.IsDir {
			n++
		}
	}
	return n
}

// childPath returns a listing entry's full path, filling it from the
// parent's path and the entry's name when the netdisk left it empty.
func childPath(dir string, f File) string {
	if f.Path != "" {
		return cleanPath(f.Path)
	}
	if f.Name == "" {
		return ""
	}
	return cleanPath(path.Join(dir, f.Name))
}

// childDirsOf collects the folder paths a listing names.
func childDirsOf(dir string, files []File) map[string]bool {
	out := map[string]bool{}
	for _, f := range files {
		if !f.IsDir {
			continue
		}
		if p := childPath(dir, f); p != "" && p != dir {
			out[p] = true
		}
	}
	return out
}

// dropCachedSubtree forgets root and every folder below it.
func dropCachedSubtree(dirs map[string][]File, root string) {
	prefix := root + "/"
	for d := range dirs {
		if d == root || strings.HasPrefix(d, prefix) {
			delete(dirs, d)
		}
	}
}

// stripThumbs removes the signed, expiring thumbnail URLs from a listing.
func stripThumbs(files []File) {
	for j := range files {
		files[j].Thumb = ""
	}
}

// filesForDisk copies a listing without its thumbnail URLs, for the cache
// file. The in-memory listing keeps them.
func filesForDisk(files []File) []File {
	if files == nil {
		return nil
	}
	out := make([]File, len(files))
	copy(out, files)
	stripThumbs(out)
	return out
}

// reachableTree walks the tree from "/" through the listings themselves and
// removes entries no listing points at. It returns false when the root is
// missing, which a finished crawl never leaves out.
func reachableTree(dirs map[string][]File) (map[string]bool, bool) {
	if _, ok := dirs["/"]; !ok {
		return nil, false
	}
	seen := map[string]bool{"/": true}
	queue := []string{"/"}
	for len(queue) > 0 {
		d := queue[0]
		queue = queue[1:]
		for _, f := range dirs[d] {
			if !f.IsDir {
				continue
			}
			p := childPath(d, f)
			if p == "" || p == d || seen[p] {
				continue
			}
			seen[p] = true
			queue = append(queue, p)
		}
	}
	return seen, true
}

// pruneUnreachable drops cached listings a parent listing no longer points
// at, so a deleted folder's old subtree cannot leak back into a search.
func pruneUnreachable(dirs map[string][]File) {
	seen, ok := reachableTree(dirs)
	if !ok {
		return
	}
	for d := range dirs {
		if !seen[d] {
			delete(dirs, d)
		}
	}
}

// treeComplete reports whether every folder the listings name also has a
// listing, i.e. a search under any folder it contains sees the whole
// subtree.
func treeComplete(dirs map[string][]File) bool {
	if _, ok := dirs["/"]; !ok {
		return false
	}
	seen := map[string]bool{}
	var walk func(string, int) bool
	walk = func(d string, depth int) bool {
		if depth > searchIndexMaxDepth {
			return false
		}
		if seen[d] {
			return true
		}
		seen[d] = true
		entries, ok := dirs[d]
		if !ok {
			return false
		}
		for _, f := range entries {
			if !f.IsDir {
				continue
			}
			p := childPath(d, f)
			if p == "" || p == d {
				continue
			}
			if !walk(p, depth+1) {
				return false
			}
		}
		return true
	}
	return walk("/", 0)
}

// indexPut records one directory listing from List. It is a no-op before
// sign-in and for a different account than the index belongs to.
//
// Replacing a parent's listing also maintains the subtree below it: folders
// the new listing no longer names are dropped with their listings, and a
// folder the listing newly names without a cached listing of its own marks
// the tree incomplete, so a search falls back to the netdisk instead of
// answering with a silently partial result.
func (s *Service) indexPut(dir string, files []File) {
	uid := s.accountUID()
	i := &s.index
	i.mu.Lock()
	if i.uid == 0 || i.uid != uid {
		i.mu.Unlock()
		return
	}
	s.loadIndexLocked()
	if i.dirs == nil {
		i.dirs = map[string][]File{}
	}
	dir = cleanPath(dir)
	old := i.dirs[dir]
	oldDirs := childDirsOf(dir, old)
	newDirs := childDirsOf(dir, files)
	// A folder that is new to this listing and has never been listed makes
	// the cached tree partial: a search under dir would miss its contents.
	for child := range newDirs {
		if _, cached := i.dirs[child]; !cached {
			i.complete = false
		}
	}
	// A folder the listing no longer names was deleted or moved; its old
	// subtree must not survive in the cache.
	for child := range oldDirs {
		if !newDirs[child] {
			dropCachedSubtree(i.dirs, child)
		}
	}
	i.dirs[dir] = append([]File(nil), files...)
	i.recountLocked()
	i.dirty = true
	if i.running {
		// The crawl builds a separate tree; remember this newer listing so
		// the swap can overlay it.
		if i.livePuts == nil {
			i.livePuts = map[string]time.Time{}
		}
		i.livePuts[dir] = time.Now()
	}
	i.mu.Unlock()
	s.scheduleIndexSave()
}

// scheduleIndexSave writes the index a little after the last change, so
// browsing a deep folder does not rewrite the file for every listing. It
// never schedules a save while a crawl runs: the tree is not final until
// the crawl swaps its result in (or is discarded).
func (s *Service) scheduleIndexSave() {
	i := &s.index
	i.mu.Lock()
	if i.saveTimer != nil || i.uid == 0 || i.running {
		i.mu.Unlock()
		return
	}
	i.saveTimer = time.AfterFunc(searchIndexSaveDelay, func() {
		i.mu.Lock()
		i.saveTimer = nil
		i.mu.Unlock()
		s.saveIndex()
	})
	i.mu.Unlock()
}

// saveIndex writes the index atomically with 0600 permissions. It never
// writes while a crawl is staging a new tree, an index that was not loaded
// (that would replace a good file with an empty one right after sign-in),
// or an empty tree. Slices are copied and thumbnail URLs dropped, so a
// listing arriving meanwhile cannot change what is written and the file
// does not carry signed URLs that expire.
func (s *Service) saveIndex() {
	i := &s.index
	i.mu.Lock()
	uid, gen := i.uid, i.gen
	// An empty tree is not written: it would erase a good file when a crawl
	// failed before listing anything, and a missing file is the same empty
	// index on the next load.
	if uid == 0 || !i.loaded || i.running || i.dirs == nil || len(i.dirs) == 0 {
		i.mu.Unlock()
		return
	}
	dirs := make(map[string][]File, len(i.dirs))
	for dir, files := range i.dirs {
		dirs[dir] = filesForDisk(files)
	}
	c := searchIndexCache{
		Version: searchIndexVersion, UID: uid, Gen: gen,
		CrawledAt: i.crawledAt, Complete: i.complete, Truncated: i.truncated,
		Dirs: dirs,
	}
	i.dirty = false
	i.mu.Unlock()
	p := s.indexCachePath()
	if p == "" {
		i.markDirty()
		return
	}
	data, err := json.Marshal(c)
	if err != nil {
		i.markDirty()
		return
	}
	i.saveMu.Lock()
	defer i.saveMu.Unlock()
	tmp := p + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		i.markDirty()
		return
	}
	if err := os.Rename(tmp, p); err != nil {
		os.Remove(tmp)
		i.markDirty()
	}
}

// markDirty remembers that a listing did not reach the file, so a later
// save (or a failed crawl's cleanup) writes it.
func (i *searchIndex) markDirty() {
	i.mu.Lock()
	i.dirty = true
	i.mu.Unlock()
}

// indexSnapshot returns the cached file count and whether a crawl is
// running, read under one lock.
func (s *Service) indexSnapshot() (indexed int, indexing bool) {
	i := &s.index
	i.mu.Lock()
	defer i.mu.Unlock()
	return i.files, i.running
}

// IndexStatus returns the cache's state for the UI. While a crawl runs the
// counts describe its progress; Complete, Stale and Truncated still
// describe the tree searches are using until the staged one is swapped in.
func (s *Service) IndexStatus() IndexStatus {
	// accountUID and netdiskGeneration take s.mu; read them before taking
	// the index's lock.
	uid, gen := s.accountUID(), s.netdiskGeneration()
	i := &s.index
	i.mu.Lock()
	defer i.mu.Unlock()
	st := IndexStatus{
		Running: i.running, Complete: i.complete, Stale: i.stale,
		Truncated: i.truncated, Error: i.lastErr,
	}
	if i.running {
		st.Dirs = i.stageDirs
		st.Files = i.stageFiles
	} else if i.dirs != nil {
		st.Dirs = i.dirCount
		st.Files = i.files
	}
	if uid != 0 && i.uid != uid {
		st.Stale = true
	}
	if i.gen != gen {
		st.Stale = true
	}
	if !i.crawledAt.IsZero() {
		st.CrawledAt = i.crawledAt.Format(time.RFC3339)
	}
	return st
}

// indexUsableLocked reports whether local results for dir are complete
// enough to trust. A finished full crawl covers every folder; otherwise
// every folder the listings name under dir must have been listed already.
// The caller holds i.mu, so uid and gen are passed in rather than read
// from the service. A crawl under way does not disable the previous tree:
// it keeps answering until the staged tree is swapped in.
func (i *searchIndex) indexUsableLocked(dir string, uid, gen uint64) bool {
	if i.dirs == nil || i.uid == 0 || i.stale {
		return false
	}
	if i.uid != uid || i.gen != gen {
		return false
	}
	dir = cleanPath(dir)
	if _, ok := i.dirs[dir]; !ok {
		return false
	}
	if i.complete {
		return true
	}
	seen := map[string]bool{}
	var walk func(string, int) bool
	walk = func(d string, depth int) bool {
		if depth > searchIndexMaxDepth {
			return false
		}
		if seen[d] {
			return true
		}
		seen[d] = true
		entries, ok := i.dirs[d]
		if !ok {
			return false
		}
		for _, f := range entries {
			if !f.IsDir {
				continue
			}
			p := childPath(d, f)
			if p == "" || p == d {
				continue
			}
			if !walk(p, depth+1) {
				return false
			}
		}
		return true
	}
	return walk(dir, 0)
}

// localSearchResult is one cache attempt. ok is false when the cache cannot
// answer for dir and the caller must ask the netdisk.
type localSearchResult struct {
	files     []File
	more      bool
	stale     bool
	crawledAt time.Time
	ok        bool
}

// localSearch answers a search from the cache when its subtree is fully
// known. It walks only the folders reachable from dir through the cached
// listings, so an orphaned subtree a deleted folder left behind cannot
// leak deleted files into the result.
func (s *Service) localSearch(dir, q string) localSearchResult {
	uid, gen := s.accountUID(), s.netdiskGeneration()
	i := &s.index
	i.mu.Lock()
	defer i.mu.Unlock()
	s.loadIndexLocked()
	if !i.indexUsableLocked(dir, uid, gen) {
		return localSearchResult{}
	}
	dir = cleanPath(dir)
	needle := strings.ToLower(q)
	out := make([]File, 0, 64)
	visited := map[string]bool{dir: true}
	queue := []string{dir}
	for len(queue) > 0 {
		d := queue[0]
		queue = queue[1:]
		for _, f := range i.dirs[d] {
			if strings.Contains(strings.ToLower(f.Name), needle) {
				out = append(out, f)
			}
			if !f.IsDir {
				continue
			}
			p := childPath(d, f)
			if p == "" || p == d || visited[p] {
				continue
			}
			visited[p] = true
			queue = append(queue, p)
		}
	}
	sort.Slice(out, func(a, b int) bool {
		if out[a].Path != out[b].Path {
			return out[a].Path < out[b].Path
		}
		return out[a].Name < out[b].Name
	})
	more := false
	if len(out) > searchIndexResultLimit {
		out = out[:searchIndexResultLimit]
		more = true
	}
	stale := !i.complete || i.stale || i.crawledAt.IsZero() ||
		time.Since(i.crawledAt) > searchIndexFreshFor
	return localSearchResult{
		files: out, more: more, stale: stale, crawledAt: i.crawledAt, ok: true,
	}
}

// Search finds files whose names contain q under dir, using the local
// directory cache when it covers dir and the netdisk otherwise. A crawl is
// started in the background so later searches can be served from the cache.
// The cache counters are read before the crawl starts, so a cache hit does
// not report indexed:0 / indexing:true.
func (s *Service) Search(dir, q string) (*SearchResult, error) {
	c, err := s.client()
	if err != nil {
		return nil, err
	}
	q = strings.TrimSpace(q)
	if q == "" {
		return nil, errors.New("请输入搜索内容")
	}
	dir = cleanPath(dir)
	hit := s.localSearch(dir, q)
	indexed, indexing := s.indexSnapshot()
	if hit.ok {
		s.maybeCrawlIndex(c)
		return &SearchResult{
			Files: hit.files, More: hit.more, Source: "cache",
			Indexed: indexed, Indexing: indexing,
			Stale: hit.stale, CrawledAt: now(hit.crawledAt),
		}, nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancel()
	res, more, err := c.Search(ctx, dir, q)
	if err != nil {
		return nil, wrapNetdisk("搜索", err)
	}
	files := make([]File, 0, len(res))
	for _, f := range res {
		files = append(files, fileDTO(f))
	}
	s.maybeCrawlIndex(c)
	return &SearchResult{
		Files: files, More: more, Source: "netdisk",
		Indexed: indexed, Indexing: indexing,
	}, nil
}

// maybeCrawlIndex starts a background crawl when the cache is empty, old,
// or no longer describes the netdisk. A recent attempt is not repeated, so
// a truncated crawl is not retried on every search.
func (s *Service) maybeCrawlIndex(c *baidu.Client) {
	// Read the account and generation before taking the index lock.
	uid, gen := s.accountUID(), s.netdiskGeneration()
	i := &s.index
	i.mu.Lock()
	if i.running || i.uid == 0 || i.uid != uid {
		i.mu.Unlock()
		return
	}
	need := !i.complete || i.stale || i.gen != gen ||
		i.crawledAt.IsZero() || time.Since(i.crawledAt) > searchIndexFreshFor
	if !need || (!i.lastAttempt.IsZero() && time.Since(i.lastAttempt) < searchIndexRetryAfter) {
		i.mu.Unlock()
		return
	}
	i.mu.Unlock()
	s.startIndexCrawl(c)
}

// startIndexCrawl lists the whole netdisk in the background, four folders
// at a time, into a staging tree. Searches keep using the current tree
// while it runs; a finished crawl swaps the staged one in, while an error
// or cancel discards it and keeps the old cache. A crawl already running
// is left alone.
func (s *Service) startIndexCrawl(c *baidu.Client) {
	// Read the account and generation before taking the index lock.
	uid, gen := s.accountUID(), s.netdiskGeneration()
	i := &s.index
	i.mu.Lock()
	s.loadIndexLocked()
	if i.running || i.uid == 0 || i.uid != uid {
		i.mu.Unlock()
		return
	}
	ctx, cancel := context.WithCancel(context.Background())
	i.epoch++
	epoch := i.epoch
	i.running = true
	i.cancel = cancel
	i.startedAt = time.Now()
	i.lastAttempt = i.startedAt
	i.stage = map[string][]File{}
	i.stageDirs = 0
	i.stageFiles = 0
	i.livePuts = map[string]time.Time{}
	i.lastErr = ""
	i.mu.Unlock()

	s.publish("index", s.IndexStatus())
	go s.crawlIndex(ctx, c, uid, gen, epoch)
}

// crawlIndex walks the tree breadth first into the staging tree. It stands
// alone from the service's locks; results are written through
// indexStagePut.
func (s *Service) crawlIndex(ctx context.Context, c *baidu.Client, uid, startGen, epoch uint64) {
	type result struct {
		dir   string
		files []File
		err   error
	}
	workers := searchIndexWorkers
	queue := []string{"/"}
	seen := map[string]bool{"/": true}
	results := make(chan result, workers)
	running := 0
	var dirs, files int
	var firstErr string
	truncated := false
	lastPub := time.Now()

	launch := func(dir string) {
		running++
		go func() {
			lctx, cancel := context.WithTimeout(ctx, 60*time.Second)
			defer cancel()
			entries, err := c.List(lctx, dir, baidu.Order{By: "name"})
			if err != nil {
				results <- result{dir: dir, err: wrapNetdisk("读取目录", err)}
				return
			}
			out := make([]File, 0, len(entries))
			for _, f := range entries {
				if f.Path == "" {
					f.Path = path.Join(dir, f.Name)
				}
				out = append(out, fileDTO(f))
			}
			results <- result{dir: dir, files: out}
		}()
	}

	for {
		for running < workers && len(queue) > 0 && !truncated {
			if ctx.Err() != nil {
				queue = nil
				break
			}
			dir := queue[0]
			queue = queue[1:]
			launch(dir)
		}
		if running == 0 {
			break
		}
		select {
		case <-ctx.Done():
			for running > 0 {
				<-results
				running--
			}
		case res := <-results:
			running--
			if ctx.Err() != nil {
				continue
			}
			if res.err != nil {
				if firstErr == "" {
					firstErr = res.err.Error()
				}
				continue
			}
			dirs++
			files += countFileEntries(res.files)
			s.indexStagePut(res.dir, res.files, uid, epoch)
			for _, f := range res.files {
				if !f.IsDir {
					continue
				}
				p := cleanPath(f.Path)
				if seen[p] {
					continue
				}
				seen[p] = true
				queue = append(queue, p)
			}
			if dirs >= searchIndexMaxDirs || files >= searchIndexMaxFiles {
				truncated = true
			}
			if time.Since(lastPub) > 400*time.Millisecond {
				lastPub = time.Now()
				s.publish("index", s.IndexStatus())
			}
		}
	}

	// Read the current generation before taking the index lock: the
	// generation comes from the service's mutex, which must never be taken
	// while the index's is held.
	curGen := s.netdiskGeneration()
	changed := curGen != startGen
	// A crawl that hit a listing error or lost the generation is discarded;
	// one that merely hit the size limits is still a valid partial tree and
	// is swapped in with Complete false.
	finished := firstErr == "" && ctx.Err() == nil && !changed

	i := &s.index
	i.mu.Lock()
	if i.epoch != epoch || i.uid != uid {
		// The index was attached or forgotten while this crawl ran; its
		// results describe a session that is gone.
		i.mu.Unlock()
		return
	}
	hadLivePuts := len(i.livePuts) > 0
	dirty := i.dirty
	if finished {
		stage := i.stage
		// Overlay the folders the user listed while the crawl ran: those
		// listings are newer than what the crawl saw.
		for dir, when := range i.livePuts {
			if when.Before(i.startedAt) {
				continue
			}
			if files, ok := i.dirs[dir]; ok {
				stage[dir] = append([]File(nil), files...)
			}
		}
		pruneUnreachable(stage)
		i.dirs = stage
		i.dirCount, i.files = countTree(stage)
		i.complete = !truncated && treeComplete(stage)
		i.stale = false
		i.truncated = truncated
		i.lastErr = ""
		i.crawledAt = time.Now()
		i.gen = startGen
	} else {
		// Keep the old tree; say why the refresh did not replace it.
		if firstErr != "" {
			i.lastErr = firstErr
		}
		if changed {
			i.stale = true
		}
	}
	i.running = false
	i.cancel = nil
	i.lastAttempt = time.Now()
	i.stage = nil
	i.stageDirs = 0
	i.stageFiles = 0
	i.livePuts = nil
	status := IndexStatus{
		Running: false, Complete: i.complete, Stale: i.stale,
		Dirs: i.dirCount, Files: i.files, Truncated: i.truncated, Error: i.lastErr,
		CrawledAt: now(i.crawledAt),
	}
	i.mu.Unlock()
	if finished {
		// The old tree is replaced now, so this is the moment to persist it.
		s.saveIndex()
	} else if hadLivePuts || dirty {
		// Listings made during the discarded crawl belong to the tree that
		// stayed; save them unless a new crawl has started meanwhile.
		s.scheduleIndexSave()
	}
	s.publish("index", status)
}

// indexStagePut records one listing of a crawl in the staging tree; it
// never touches the tree searches use. It ignores a sign-out or re-attach
// that happened meanwhile.
func (s *Service) indexStagePut(dir string, files []File, uid, epoch uint64) {
	i := &s.index
	i.mu.Lock()
	if i.uid != uid || i.epoch != epoch || !i.running {
		i.mu.Unlock()
		return
	}
	if i.stage == nil {
		i.stage = map[string][]File{}
	}
	dir = cleanPath(dir)
	old, ok := i.stage[dir]
	if !ok {
		i.stageDirs++
	}
	i.stageFiles += countFileEntries(files) - countFileEntries(old)
	i.stage[dir] = files
	i.mu.Unlock()
}

// StartIndexCrawl starts a crawl on request (the UI's refresh action).
// force ignores the recently-attempted throttle; a crawl already running is
// left to finish. Without force it only crawls when the cache needs it.
func (s *Service) StartIndexCrawl(force bool) error {
	c, err := s.client()
	if err != nil {
		return err
	}
	if force {
		s.startIndexCrawl(c)
		return nil
	}
	s.maybeCrawlIndex(c)
	return nil
}
