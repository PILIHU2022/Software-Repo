package service

import (
	"context"
	"encoding/json"
	"errors"
	"log"
	"os"
	"path"
	"path/filepath"
	"sync"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/dedup"
)

// Dedup files in the data directory.
const (
	dedupCacheName = "dedup.json"
	dedupGenName   = "dedup-gen.json"
	// dedupCacheAge is how long cached results still describe the netdisk
	// without being marked stale; an older cache is kept and flagged stale
	// rather than thrown away.
	dedupCacheAge = 7 * 24 * time.Hour
	dedupVersion  = 1
)

// dedupState is the 查重 page's state and the scan under way.
type dedupState struct {
	mu       sync.Mutex
	running  bool
	cancelFn context.CancelFunc
	progress dedup.Progress
	lastPub  time.Time

	loaded    bool
	loadedUID uint64 // account the cache was loaded for
	root      string
	scannedAt time.Time
	dirs      int
	files     int
	skipped   int
	failed    int
	truncated bool
	groups    []dedup.Group
	stale     bool // the netdisk changed since the scan, or the cache is old
	cached    bool // groups came from the saved cache, not a scan this session
	loadedGen uint64
}

// dedupCache is what a scan found, as it is kept: the groups only.
type dedupCache struct {
	Version   int               `json:"version"`
	UID       uint64            `json:"uid"`
	Gen       uint64            `json:"gen"`
	Root      string            `json:"root"`
	ScannedAt time.Time         `json:"scanned_at"`
	Dirs      int               `json:"dirs"`
	Files     int               `json:"files"`
	Skipped   int               `json:"skipped,omitempty"`
	Failed    int               `json:"failed,omitempty"`
	Truncated bool              `json:"truncated,omitempty"`
	Groups    []dedupCacheGroup `json:"groups"`
}

// dedupCacheGroup is one group as the cache keeps it.
type dedupCacheGroup struct {
	Size  int64            `json:"size"`
	MD5   string           `json:"md5"`
	Files []dedupCacheFile `json:"files"`
}

// dedupCacheFile is one file of a group as the cache keeps it.
type dedupCacheFile struct {
	FsID  int64  `json:"id"`
	Path  string `json:"path"`
	Name  string `json:"name"`
	Size  int64  `json:"size"`
	MD5   string `json:"md5"`
	Mtime int64  `json:"mtime"`
}

// dedupGen is the netdisk generation as kept.
type dedupGen struct {
	Version int    `json:"version"`
	UID     uint64 `json:"uid"`
	Gen     uint64 `json:"gen"`
}

// DedupProgress is how far a scan has got.
type DedupProgress struct {
	Dir   string `json:"dir,omitempty"`
	Dirs  int    `json:"dirs"`
	Files int    `json:"files"`
}

// DedupGroup is one group of duplicates.
type DedupGroup struct {
	Size    int64  `json:"size"`
	MD5     string `json:"md5"`
	Reclaim int64  `json:"reclaim"`
	Files   []File `json:"files"`
}

// DedupStatus is what the 查重 page draws.
type DedupStatus struct {
	Running   bool          `json:"running"`
	Progress  DedupProgress `json:"progress"`
	Root      string        `json:"root"`
	ScannedAt string        `json:"scannedAt,omitempty"`
	Dirs      int           `json:"dirs"`
	Files     int           `json:"files"`
	Skipped   int           `json:"skipped"`
	Failed    int           `json:"failed"`
	Truncated bool          `json:"truncated"`
	Stale     bool          `json:"stale"`
	Cached    bool          `json:"cached"`
	Groups    []DedupGroup  `json:"groups"`
	// Reclaim is what deleting every copy but one would free, in bytes.
	Reclaim int64 `json:"reclaim"`
}

// DedupStatus returns the page's state, loading the cache once per account.
func (s *Service) DedupStatus() DedupStatus {
	d := &s.dedup
	uid := s.accountUID()
	gen := s.netdiskGeneration()
	d.mu.Lock()
	s.loadDedupCacheLocked(uid, gen)
	out := DedupStatus{
		Running: d.running, Progress: DedupProgress{Dir: d.progress.Dir, Dirs: d.progress.Dirs, Files: d.progress.Files},
		Root: d.root, ScannedAt: timestamp(d.scannedAt), Dirs: d.dirs, Files: d.files,
		Skipped: d.skipped, Failed: d.failed, Truncated: d.truncated, Stale: d.stale,
		Cached: d.cached,
	}
	out.Groups = make([]DedupGroup, 0, len(d.groups))
	for _, g := range d.groups {
		files := make([]File, 0, len(g.Files))
		for _, f := range g.Files {
			files = append(files, fileDTO(f))
		}
		out.Groups = append(out.Groups, DedupGroup{Size: g.Key.Size, MD5: g.Key.MD5, Reclaim: g.Reclaim, Files: files})
		out.Reclaim += g.Reclaim
	}
	d.mu.Unlock()
	return out
}

// dedupCachePath is where the cache lives, "" for nowhere.
func (s *Service) dedupCachePath() string {
	if s.cfg.Fake {
		return ""
	}
	return filepath.Join(s.cfg.DataDir, dedupCacheName)
}

// dedupGenPath is where the generation lives, "" for nowhere.
func (s *Service) dedupGenPath() string {
	if s.cfg.Fake {
		return ""
	}
	return filepath.Join(s.cfg.DataDir, dedupGenName)
}

// loadDedupCacheLocked reads the cache once per account. The cache is kept
// even when the netdisk changed or it is old: a hit is marked stale (so the
// UI can suggest a manual refresh) instead of being thrown away and forcing
// another network scan. A different account never sees another's results.
func (s *Service) loadDedupCacheLocked(uid, gen uint64) {
	d := &s.dedup
	if d.loaded && d.loadedUID == uid {
		return
	}
	d.loaded = true
	d.loadedUID = uid
	d.root = "/"
	d.scannedAt = time.Time{}
	d.dirs, d.files, d.skipped, d.failed, d.truncated = 0, 0, 0, 0, false
	d.groups = nil
	d.stale = false
	d.cached = false
	d.loadedGen = 0
	if uid == 0 {
		return
	}
	p := s.dedupCachePath()
	if p == "" {
		return
	}
	data, err := os.ReadFile(p)
	if err != nil {
		return
	}
	var c dedupCache
	if err := json.Unmarshal(data, &c); err != nil || c.Version != dedupVersion || c.UID != uid {
		return
	}
	d.root = c.Root
	if d.root == "" {
		d.root = "/"
	}
	d.scannedAt = c.ScannedAt
	d.dirs, d.files, d.skipped, d.failed, d.truncated = c.Dirs, c.Files, c.Skipped, c.Failed, c.Truncated
	d.loadedGen = c.Gen
	d.groups = groupsOfCache(c)
	d.cached = true
	d.stale = c.Gen != gen || time.Since(c.ScannedAt) > dedupCacheAge
}

// saveDedupCacheLocked writes the cache atomically.
func (s *Service) saveDedupCacheLocked(uid, gen uint64) {
	p := s.dedupCachePath()
	if p == "" || s.dedup.groups == nil {
		return
	}
	d := &s.dedup
	c := dedupCache{
		Version: dedupVersion, UID: uid, Gen: gen, Root: d.root,
		ScannedAt: d.scannedAt, Dirs: d.dirs, Files: d.files, Skipped: d.skipped,
		Failed: d.failed, Truncated: d.truncated,
	}
	for _, g := range d.groups {
		if len(g.Files) < 2 {
			continue
		}
		cg := dedupCacheGroup{Size: g.Key.Size, MD5: g.Key.MD5, Files: make([]dedupCacheFile, 0, len(g.Files))}
		for _, f := range g.Files {
			cg.Files = append(cg.Files, dedupCacheFile{
				FsID: f.FsID, Path: f.Path, Name: f.Name, Size: f.Size, MD5: f.MD5, Mtime: f.Mtime,
			})
		}
		c.Groups = append(c.Groups, cg)
	}
	data, err := json.MarshalIndent(c, "", "  ")
	if err != nil {
		return
	}
	tmp := p + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		log.Printf("service: save dedup cache: %v", err)
		return
	}
	if err := os.Rename(tmp, p); err != nil {
		log.Printf("service: save dedup cache: %v", err)
	}
}

// groupsOfCache turns a cache back into groups, the most to free first.
func groupsOfCache(c dedupCache) []dedup.Group {
	out := make([]dedup.Group, 0, len(c.Groups))
	for _, cg := range c.Groups {
		if cg.Size <= 0 || len(cg.Files) < 2 {
			continue
		}
		g := dedup.Group{Key: dedup.Key{Size: cg.Size, MD5: cg.MD5}}
		for _, cf := range cg.Files {
			if cf.Path == "" || cf.Size != cg.Size || cf.MD5 != cg.MD5 {
				continue
			}
			name := cf.Name
			if name == "" {
				name = path.Base(cf.Path)
			}
			g.Files = append(g.Files, baidu.File{
				FsID: cf.FsID, Path: cf.Path, Name: name, Size: cf.Size, MD5: cf.MD5, Mtime: cf.Mtime,
			})
		}
		if len(g.Files) < 2 {
			continue
		}
		sortFilesByMtime(g.Files)
		g.Reclaim = g.Key.Size * int64(len(g.Files)-1)
		out = append(out, g)
	}
	sortGroupsByReclaim(out)
	return out
}

// sortFilesByMtime puts a group's earliest modified copy first.
func sortFilesByMtime(files []baidu.File) {
	for i := 1; i < len(files); i++ {
		for j := i; j > 0; j-- {
			a, b := files[j-1], files[j]
			if a.Mtime < b.Mtime || (a.Mtime == b.Mtime && a.Path <= b.Path) {
				break
			}
			files[j-1], files[j] = b, a
		}
	}
}

// sortGroupsByReclaim puts the groups freeing the most first.
func sortGroupsByReclaim(groups []dedup.Group) {
	for i := 1; i < len(groups); i++ {
		for j := i; j > 0; j-- {
			a, b := groups[j-1], groups[j]
			if a.Reclaim > b.Reclaim {
				break
			}
			if a.Reclaim == b.Reclaim {
				if a.Key.Size > b.Key.Size || (a.Key.Size == b.Key.Size && a.Key.MD5 < b.Key.MD5) {
					break
				}
			}
			groups[j-1], groups[j] = b, a
		}
	}
}

// ScanDuplicates starts a scan of root in the background.
func (s *Service) ScanDuplicates(root string) error {
	c, err := s.client()
	if err != nil {
		return err
	}
	root = cleanPath(root)
	if root == "" {
		root = "/"
	}
	d := &s.dedup
	gen := s.netdiskGeneration()
	uid := s.accountUID()
	d.mu.Lock()
	if d.running {
		d.mu.Unlock()
		return errors.New("查重正在进行")
	}
	ctx, cancel := context.WithCancel(context.Background())
	d.running = true
	d.cancelFn = cancel
	d.progress = dedup.Progress{}
	d.root = root
	d.mu.Unlock()
	s.publish("dedup", s.DedupStatus())

	go func() {
		report := func(p dedup.Progress) {
			d.mu.Lock()
			d.progress = p
			pub := time.Since(d.lastPub) > 180*time.Millisecond
			if pub {
				d.lastPub = time.Now()
			}
			d.mu.Unlock()
			if pub {
				s.publish("dedup", s.DedupStatus())
			}
		}
		res, err := dedup.Scan(ctx, c, dedup.Options{Root: root, Report: report})
		groups, skipped := dedup.Groups(res.Files)
		curGen, curUID := s.netdiskGeneration(), s.accountUID()
		d.mu.Lock()
		d.running = false
		d.cancelFn = nil
		changed := curGen != gen || curUID != uid
		d.stale = changed
		if err == nil || errors.Is(err, context.Canceled) && len(groups) > 0 {
			d.groups = groups
			d.skipped = skipped
			d.dirs = res.Dirs
			d.files = len(res.Files)
			d.failed = len(res.Failed)
			d.truncated = res.Truncated
			d.scannedAt = time.Now()
			d.loadedGen = gen
			d.loadedUID = uid
			d.cached = false
			if !changed {
				s.saveDedupCacheLocked(uid, gen)
			}
		}
		d.mu.Unlock()
		s.publish("dedup", s.DedupStatus())
		switch {
		case err != nil && !errors.Is(err, context.Canceled):
			s.notice("error", "查重失败："+err.Error())
		case changed:
			s.notice("warning", "扫描期间网盘有变动，建议重新扫描")
		default:
			s.notice("done", "查重完成")
		}
	}()
	return nil
}

// CancelDedup stops the scan under way.
func (s *Service) CancelDedup() {
	d := &s.dedup
	d.mu.Lock()
	cancel := d.cancelFn
	d.cancelFn = nil
	d.mu.Unlock()
	if cancel != nil {
		cancel()
	}
}

// DeleteDuplicates moves the chosen copies to the recycle bin, keeping at
// least one copy of every group and checking each file is still what the
// scan found.
func (s *Service) DeleteDuplicates(paths []string) (int, error) {
	c, err := s.client()
	if err != nil {
		return 0, err
	}
	d := &s.dedup
	uid, gen := s.accountUID(), s.netdiskGeneration()
	d.mu.Lock()
	s.loadDedupCacheLocked(uid, gen)
	wasStale := d.stale
	groups := make([]dedup.Group, len(d.groups))
	for i, g := range d.groups {
		g.Files = append([]baidu.File(nil), g.Files...)
		groups[i] = g
	}
	d.mu.Unlock()
	if len(groups) == 0 {
		return 0, errors.New("还没有查重结果")
	}
	chosen := map[string]bool{}
	for _, p := range paths {
		chosen[p] = true
	}
	for _, g := range groups {
		n := 0
		for _, f := range g.Files {
			if chosen[f.Path] {
				n++
			}
		}
		if n == len(g.Files) {
			return 0, errors.New("每组至少保留一份，请少选一些副本")
		}
	}
	safe := dedupStillThere(context.Background(), c, groups, chosen)
	if len(safe) == 0 {
		return 0, errors.New("这些文件已经变了，请重新扫描")
	}
	if err := c.Delete(context.Background(), safe); err != nil {
		return 0, wrapNetdisk("删除重复文件", err)
	}
	s.netdiskChanged()

	gone := map[string]bool{}
	for _, p := range safe {
		gone[p] = true
	}
	kept := dedup.Without(groups, gone)
	newUID, newGen := s.accountUID(), s.netdiskGeneration()
	d.mu.Lock()
	d.groups = kept
	d.scannedAt = time.Now()
	d.loadedGen = newGen
	// Deleting only trims the known groups; a result that was already stale
	// stays stale because the rest was not rescanned.
	d.stale = wasStale
	s.saveDedupCacheLocked(newUID, newGen)
	d.mu.Unlock()
	s.publish("dedup", s.DedupStatus())
	return len(safe), nil
}

// dedupStillThere re-reads each chosen file's folder and keeps the copies
// that are still the scan's; a group that would lose every copy keeps one.
func dedupStillThere(ctx context.Context, c *baidu.Client, groups []dedup.Group, chosen map[string]bool) (safe []string) {
	parents := map[string]map[string]baidu.File{}
	for _, g := range groups {
		for _, f := range g.Files {
			if !chosen[f.Path] {
				continue
			}
			dir := path.Dir(f.Path)
			list, ok := parents[dir]
			if !ok {
				files, err := c.List(ctx, dir, baidu.Order{By: "name"})
				if err != nil {
					continue
				}
				list = map[string]baidu.File{}
				for _, lf := range files {
					if lf.Path == "" {
						lf.Path = path.Join(dir, lf.Name)
					}
					list[lf.Path] = lf
				}
				parents[dir] = list
			}
			cur, ok := list[f.Path]
			if !ok || cur.FsID != f.FsID || cur.Size != f.Size || cur.MD5 != f.MD5 {
				continue
			}
			safe = append(safe, f.Path)
		}
	}
	return safe
}

// accountUID is the signed-in account's id, 0 before signing in.
func (s *Service) accountUID() uint64 {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.user == nil {
		return 0
	}
	return s.user.UID
}

// netdiskGeneration returns the current netdisk change counter.
func (s *Service) netdiskGeneration() uint64 {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.recycleGen
}

// loadNetdiskGen restores the generation counted for the account.
func (s *Service) loadNetdiskGen() {
	p := s.dedupGenPath()
	if p == "" {
		return
	}
	data, err := os.ReadFile(p)
	if err != nil {
		return
	}
	var g dedupGen
	if err := json.Unmarshal(data, &g); err != nil || g.Version != dedupVersion {
		return
	}
	if g.UID != s.accountUID() {
		return
	}
	s.mu.Lock()
	s.recycleGen = g.Gen
	s.mu.Unlock()
}

// saveNetdiskGen writes the generation.
func (s *Service) saveNetdiskGen() {
	p := s.dedupGenPath()
	if p == "" {
		return
	}
	g := dedupGen{Version: dedupVersion, UID: s.accountUID(), Gen: s.netdiskGeneration()}
	data, err := json.Marshal(g)
	if err != nil {
		return
	}
	if err := os.WriteFile(p, data, 0o600); err != nil {
		log.Printf("service: save dedup generation: %v", err)
	}
}

// markNetdiskChanged counts a change the app made, invalidating cached
// dedup results.
func (s *Service) markNetdiskChanged() {
	s.mu.Lock()
	s.recycleGen++
	s.mu.Unlock()
	s.saveNetdiskGen()
	s.dedup.mu.Lock()
	s.dedup.stale = true
	s.dedup.mu.Unlock()
}
