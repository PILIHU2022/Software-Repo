package service

import (
	"crypto/md5"
	"encoding/hex"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/dedup"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/fakepan"
)

func writeDedupTestCache(t *testing.T, dir string, c dedupCache) {
	t.Helper()
	data, err := json.MarshalIndent(c, "", "  ")
	if err != nil {
		t.Fatalf("marshal cache: %v", err)
	}
	if err := os.WriteFile(filepath.Join(dir, dedupCacheName), data, 0o600); err != nil {
		t.Fatalf("write cache: %v", err)
	}
}

func dedupTestCache(uid, gen uint64, scannedAt time.Time) dedupCache {
	return dedupCache{
		Version: dedupVersion, UID: uid, Gen: gen, Root: "/文档", ScannedAt: scannedAt,
		Dirs: 2, Files: 4, Skipped: 1,
		Groups: []dedupCacheGroup{{
			Size: 100, MD5: "abc",
			Files: []dedupCacheFile{
				{FsID: 1, Path: "/a/x.bin", Name: "x.bin", Size: 100, MD5: "abc", Mtime: 1},
				{FsID: 2, Path: "/b/y.bin", Name: "y.bin", Size: 100, MD5: "abc", Mtime: 2},
			},
		}},
	}
}

func newDedupTestService(t *testing.T, dir string, uid, gen uint64) *Service {
	t.Helper()
	s, err := New(Config{DataDir: dir})
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	s.mu.Lock()
	if uid != 0 {
		s.user = &baidu.User{UID: uid}
	}
	s.recycleGen = gen
	s.mu.Unlock()
	return s
}

// A cache that still describes the netdisk is used and marked cached.
func TestDedupStatusLoadsFreshCache(t *testing.T) {
	dir := t.TempDir()
	writeDedupTestCache(t, dir, dedupTestCache(42, 7, time.Now()))
	s := newDedupTestService(t, dir, 42, 7)

	st := s.DedupStatus()
	if !st.Cached {
		t.Fatal("Cached = false, want true for a cache hit")
	}
	if st.Stale {
		t.Error("Stale = true for a cache matching the netdisk generation")
	}
	if len(st.Groups) != 1 || len(st.Groups[0].Files) != 2 {
		t.Fatalf("groups = %+v, want one group with two files", st.Groups)
	}
	if st.Root != "/文档" || st.Dirs != 2 || st.Files != 4 || st.Skipped != 1 {
		t.Errorf("status = %+v, want the cached stats", st)
	}
}

// A cache whose generation or age no longer matches is still returned; it is
// only marked stale so the UI can suggest a manual refresh without forcing
// another network scan.
func TestDedupStatusKeepsStaleCache(t *testing.T) {
	t.Run("generation changed", func(t *testing.T) {
		dir := t.TempDir()
		writeDedupTestCache(t, dir, dedupTestCache(42, 7, time.Now()))
		s := newDedupTestService(t, dir, 42, 8)

		st := s.DedupStatus()
		if !st.Cached || !st.Stale {
			t.Errorf("Cached/Stale = %v/%v, want true/true", st.Cached, st.Stale)
		}
		if len(st.Groups) != 1 {
			t.Errorf("groups = %d, want the cached group to stay visible", len(st.Groups))
		}
	})

	t.Run("cache aged out", func(t *testing.T) {
		dir := t.TempDir()
		writeDedupTestCache(t, dir, dedupTestCache(42, 7, time.Now().Add(-dedupCacheAge-time.Hour)))
		s := newDedupTestService(t, dir, 42, 7)

		st := s.DedupStatus()
		if !st.Cached || !st.Stale {
			t.Errorf("Cached/Stale = %v/%v, want true/true", st.Cached, st.Stale)
		}
		if len(st.Groups) != 1 {
			t.Errorf("groups = %d, want the aged cache to stay visible", len(st.Groups))
		}
	})
}

// Another account's cache must never be shown.
func TestDedupStatusIgnoresOtherAccountsCache(t *testing.T) {
	dir := t.TempDir()
	writeDedupTestCache(t, dir, dedupTestCache(42, 7, time.Now()))
	s := newDedupTestService(t, dir, 99, 7)

	st := s.DedupStatus()
	if st.Cached || st.Stale || len(st.Groups) != 0 {
		t.Errorf("status = %+v, want no cached results for another account", st)
	}
}

// A status read before the account finishes signing in must not mark the
// cache check as done: signing in later still loads this account's cache.
func TestDedupStatusLoadsCacheAfterSignIn(t *testing.T) {
	dir := t.TempDir()
	writeDedupTestCache(t, dir, dedupTestCache(42, 7, time.Now()))
	s := newDedupTestService(t, dir, 0, 7)

	if st := s.DedupStatus(); st.Cached || len(st.Groups) != 0 {
		t.Fatalf("signed-out status = %+v, want no results", st)
	}
	s.mu.Lock()
	s.user = &baidu.User{UID: 42}
	s.mu.Unlock()

	st := s.DedupStatus()
	if !st.Cached || len(st.Groups) != 1 {
		t.Errorf("status after sign-in = %+v, want the account's cache", st)
	}
}

// Deleting duplicate copies only trims the known groups: a stale result stays
// stale, while a fresh result stays fresh.
func TestDedupDeletePreservesStale(t *testing.T) {
	for _, stale := range []bool{false, true} {
		name := "fresh"
		if stale {
			name = "stale"
		}
		t.Run(name, func(t *testing.T) {
			fake := fakepan.New()
			t.Cleanup(fake.Close)
			data := []byte("same duplicate content")
			n1 := fake.Add(fakepan.Node{Path: "/a/x.bin", Data: data, Mtime: 1})
			n2 := fake.Add(fakepan.Node{Path: "/b/y.bin", Data: data, Mtime: 2})
			sum := md5.Sum(data)
			digest := hex.EncodeToString(sum[:])

			s, err := New(Config{DataDir: t.TempDir()})
			if err != nil {
				t.Fatalf("New: %v", err)
			}
			s.mu.Lock()
			s.user = &baidu.User{UID: 42}
			s.recycleGen = 7
			s.nd = baidu.OpenAt(baidu.Credentials{BDUSS: "fake", UID: 42}, fake.URL)
			s.mu.Unlock()
			s.dedup.mu.Lock()
			s.dedup.loaded = true
			s.dedup.loadedUID = 42
			s.dedup.root = "/"
			s.dedup.scannedAt = time.Now()
			s.dedup.groups = []dedup.Group{{
				Key: dedup.Key{Size: n1.Size, MD5: digest},
				Files: []baidu.File{
					{FsID: n1.FsID, Path: n1.Path, Name: "x.bin", Size: n1.Size, MD5: digest, Mtime: n1.Mtime},
					{FsID: n2.FsID, Path: n2.Path, Name: "y.bin", Size: n2.Size, MD5: digest, Mtime: n2.Mtime},
				},
				Reclaim: n1.Size,
			}}
			s.dedup.stale = stale
			s.dedup.cached = true
			s.dedup.mu.Unlock()

			n, err := s.DeleteDuplicates([]string{"/b/y.bin"})
			if err != nil {
				t.Fatalf("DeleteDuplicates: %v", err)
			}
			if n != 1 {
				t.Fatalf("deleted = %d, want 1", n)
			}
			st := s.DedupStatus()
			if st.Stale != stale {
				t.Errorf("Stale = %v, want %v after deleting from a %s result", st.Stale, stale, name)
			}
			if len(st.Groups) != 0 {
				t.Errorf("groups = %+v, want the remaining single copy to form no group", st.Groups)
			}
		})
	}
}

// saveDedupCacheLocked + loadDedupCacheLocked round-trip the groups and mark
// the loaded status as cached.
func TestDedupCacheRoundTrip(t *testing.T) {
	dir := t.TempDir()
	s := newDedupTestService(t, dir, 42, 3)
	s.dedup.mu.Lock()
	s.dedup.root = "/"
	s.dedup.scannedAt = time.Now()
	s.dedup.dirs, s.dedup.files, s.dedup.skipped = 1, 2, 0
	s.dedup.groups = []dedup.Group{{
		Key: dedup.Key{Size: 10, MD5: "m"},
		Files: []baidu.File{
			{FsID: 1, Path: "/a/one", Name: "one", Size: 10, MD5: "m", Mtime: 1},
			{FsID: 2, Path: "/a/two", Name: "two", Size: 10, MD5: "m", Mtime: 2},
		},
		Reclaim: 10,
	}}
	s.saveDedupCacheLocked(42, 3)
	s.dedup.mu.Unlock()

	s2 := newDedupTestService(t, dir, 42, 3)
	st := s2.DedupStatus()
	if !st.Cached || st.Stale || len(st.Groups) != 1 || len(st.Groups[0].Files) != 2 {
		t.Errorf("reloaded status = %+v, want cached fresh group", st)
	}
}
