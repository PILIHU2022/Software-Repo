package service

import (
	"context"
	"encoding/json"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/backup"
)

// openConflictQuestion starts askConflicts on a goroutine and waits until the
// run has put the question to the UI, answering with the result channel.
func openConflictQuestion(t *testing.T, s *Service, runID uint64, cs []backup.Conflict) (done chan error, cancel context.CancelFunc) {
	t.Helper()
	ctx, cancel := context.WithCancel(context.Background())
	done = make(chan error, 1)
	go func() {
		_, err := s.askConflicts(ctx, runID, cs)
		done <- err
	}()
	b := &s.backup
	deadline := time.Now().Add(5 * time.Second)
	for {
		b.mu.Lock()
		open := b.answer != nil && len(b.conflicts) > 0
		b.mu.Unlock()
		if open {
			return done, cancel
		}
		if time.Now().After(deadline) {
			t.Fatal("askConflicts never put the question to the UI")
		}
		time.Sleep(time.Millisecond)
	}
}

// TestPendingConflictsInStatusAndCache checks the whole life of the local
// conflict cache of a manual run: while the run waits on the user the status
// carries the pending conflicts and their run id (with both sides' creation
// times), the cache file holds the same question, and answering removes the
// file and empties the status fields.
func TestPendingConflictsInStatusAndCache(t *testing.T) {
	dir := t.TempDir()
	s := &Service{cfg: Config{DataDir: dir}, hub: NewHub()}
	b := &s.backup
	b.running = true
	b.runID = 9
	localCreated := time.Date(2025, 3, 4, 5, 6, 7, 0, time.UTC)
	remoteCreated := time.Date(2026, 5, 6, 7, 8, 9, 0, time.UTC)
	localMod := time.Date(2025, 4, 4, 5, 6, 7, 0, time.UTC)
	remoteMod := time.Date(2026, 6, 6, 7, 8, 9, 0, time.UTC)
	c := backup.Conflict{
		Folder: "/local", Local: "/local/a.txt", Rel: "a.txt", Remote: "/备份/照片/a.txt",
		LocalSize: 5, RemoteSize: 6,
		LocalModTime: localMod, RemoteModTime: remoteMod,
		LocalCreated: localCreated, RemoteCreated: remoteCreated,
		LocalMD5: "abc", RemoteMD5: "def",
	}
	id, events := s.hub.Subscribe()
	defer s.hub.Unsubscribe(id)
	done, cancel := openConflictQuestion(t, s, 9, []backup.Conflict{c})
	defer cancel()
	waitEvent := func(what string, ok func(Event) bool) {
		t.Helper()
		deadline := time.Now().Add(5 * time.Second)
		for time.Now().Before(deadline) {
			select {
			case e := <-events:
				if ok(e) {
					return
				}
			case <-time.After(time.Millisecond):
			}
		}
		t.Fatalf("no %s event", what)
	}
	// The SSE backup event carries the open question too, so a page that only
	// watches status events does not miss it.
	waitEvent("backup status with the pending conflicts", func(e Event) bool {
		if e.Type != "backup" {
			return false
		}
		st, ok := e.Data.(BackupStatus)
		return ok && st.ConflictRunID == 9 && len(st.PendingConflicts) == 1
	})

	st := s.BackupStatus()
	if st.ConflictRunID != 9 || len(st.PendingConflicts) != 1 {
		t.Fatalf("status while waiting = runId %d pending %d, want 9 and 1", st.ConflictRunID, len(st.PendingConflicts))
	}
	got := st.PendingConflicts[0]
	if got.LocalCreated != now(localCreated) || got.RemoteCreated != now(remoteCreated) {
		t.Errorf("created times = local %q remote %q, want %q and %q", got.LocalCreated, got.RemoteCreated, now(localCreated), now(remoteCreated))
	}
	if got.LocalMod != now(localMod) || got.RemoteMod != now(remoteMod) {
		t.Errorf("modified times = local %q remote %q, want %q and %q", got.LocalMod, got.RemoteMod, now(localMod), now(remoteMod))
	}
	if got.LocalMD5 != "abc" || got.RemoteMD5 != "def" {
		t.Errorf("MD5s = local %q remote %q, want abc and def", got.LocalMD5, got.RemoteMD5)
	}
	data, err := json.Marshal(st)
	if err != nil {
		t.Fatalf("marshal status: %v", err)
	}
	for _, want := range []string{`"pendingConflicts"`, `"conflictRunId":9`, `"localCreated"`, `"remoteCreated"`} {
		if !strings.Contains(string(data), want) {
			t.Errorf("status JSON %s does not contain %s", data, want)
		}
	}

	// The local cache holds the same open question beside the state file.
	cachePath := s.conflictCachePath()
	if cachePath != filepath.Join(dir, backupConflictCacheName) {
		t.Fatalf("conflict cache path = %q, want %q", cachePath, filepath.Join(dir, backupConflictCacheName))
	}
	cacheData, err := os.ReadFile(cachePath)
	if err != nil {
		t.Fatalf("read conflict cache: %v", err)
	}
	var cache backupConflictCache
	if err := json.Unmarshal(cacheData, &cache); err != nil {
		t.Fatalf("unmarshal conflict cache: %v", err)
	}
	if cache.RunID != 9 || cache.SavedAt.IsZero() || len(cache.Conflicts) != 1 {
		t.Errorf("conflict cache = runId %d savedAt %v conflicts %d, want 9, a time and 1", cache.RunID, cache.SavedAt, len(cache.Conflicts))
	}
	if c := cache.Conflicts[0]; c.Local != "/local/a.txt" || c.Remote != "/备份/照片/a.txt" || c.LocalCreated != now(localCreated) {
		t.Errorf("cached conflict = %+v, want the open question with its created times", c)
	}

	// Answering 1 means skip and remember: the cache goes and the status no
	// longer carries the question.
	if err := s.ResolveBackupConflicts(9, []int{1}); err != nil {
		t.Fatalf("ResolveBackupConflicts: %v", err)
	}
	if err := <-done; err != nil {
		t.Fatalf("askConflicts: %v", err)
	}
	waitEvent("backup status without the pending conflicts", func(e Event) bool {
		if e.Type != "backup" {
			return false
		}
		st, ok := e.Data.(BackupStatus)
		return ok && st.ConflictRunID == 0 && len(st.PendingConflicts) == 0
	})
	if _, err := os.Stat(cachePath); !errors.Is(err, fs.ErrNotExist) {
		t.Errorf("conflict cache after the answer: stat err = %v, want the file removed", err)
	}
	st = s.BackupStatus()
	if len(st.PendingConflicts) != 0 || st.ConflictRunID != 0 {
		t.Errorf("status after the answer = runId %d pending %d, want none", st.ConflictRunID, len(st.PendingConflicts))
	}
	data, err = json.Marshal(st)
	if err != nil {
		t.Fatalf("marshal status after the answer: %v", err)
	}
	if strings.Contains(string(data), `"pendingConflicts"`) || strings.Contains(string(data), `"conflictRunId"`) {
		t.Errorf("status JSON %s still carries the pending conflicts after the answer", data)
	}
}

// TestFinishRunClearsConflictCache checks that the end of a run (finished,
// stopped, canceled or paused) empties the pending conflicts in the status and
// removes the local cache file, even though the question was never answered.
func TestFinishRunClearsConflictCache(t *testing.T) {
	dir := t.TempDir()
	s := &Service{cfg: Config{DataDir: dir}, hub: NewHub()}
	b := &s.backup
	b.mu.Lock()
	b.running = true
	b.runID = 4
	b.answer = make(chan []backup.Action, 1)
	b.conflicts = []backup.Conflict{{Folder: "/local", Local: "/local/a.txt", Rel: "a.txt", Remote: "/备份/a.txt"}}
	s.saveConflictCacheLocked(4, conflictDTOs(b.conflicts))
	b.mu.Unlock()
	cachePath := s.conflictCachePath()
	if _, err := os.Stat(cachePath); err != nil {
		t.Fatalf("conflict cache was not written: %v", err)
	}
	if st := s.BackupStatus(); len(st.PendingConflicts) != 1 || st.ConflictRunID != 4 {
		t.Fatalf("status while waiting = runId %d pending %d, want 4 and 1", st.ConflictRunID, len(st.PendingConflicts))
	}
	b.mu.Lock()
	paused := s.finishRunLocked(backup.Result{}, nil)
	b.mu.Unlock()
	if paused {
		t.Error("a run that ended without a pause reported itself paused")
	}
	if _, err := os.Stat(cachePath); !errors.Is(err, fs.ErrNotExist) {
		t.Errorf("conflict cache after the run ended: stat err = %v, want the file removed", err)
	}
	b.mu.Lock()
	answer, conflicts := b.answer, b.conflicts
	b.mu.Unlock()
	if answer != nil || conflicts != nil {
		t.Errorf("run state after the end = answer %v conflicts %v, want both nil", answer, conflicts)
	}
	if st := s.BackupStatus(); len(st.PendingConflicts) != 0 || st.ConflictRunID != 0 {
		t.Errorf("status after the run ended = runId %d pending %d, want none", st.ConflictRunID, len(st.PendingConflicts))
	}
}

// TestOrphanConflictCacheRemovedOnLoad checks that a cache file left by an
// earlier process (whose answer channel is gone) is removed when the state
// loads and is never shown as a pending conflict.
func TestOrphanConflictCacheRemovedOnLoad(t *testing.T) {
	dir := t.TempDir()
	orphan := backupConflictCache{
		RunID:     3,
		SavedAt:   time.Now(),
		Conflicts: []Conflict{{Local: "/local/a.txt", Rel: "a.txt", Remote: "/备份/a.txt"}},
	}
	data, err := json.Marshal(orphan)
	if err != nil {
		t.Fatalf("marshal orphan: %v", err)
	}
	p := filepath.Join(dir, backupConflictCacheName)
	if err := os.WriteFile(p, data, 0o600); err != nil {
		t.Fatalf("write orphan: %v", err)
	}
	s := &Service{cfg: Config{DataDir: dir}, hub: NewHub()}
	st := s.BackupStatus()
	if len(st.PendingConflicts) != 0 || st.ConflictRunID != 0 {
		t.Errorf("orphan conflict shown as pending: runId %d pending %d", st.ConflictRunID, len(st.PendingConflicts))
	}
	if _, err := os.Stat(p); !errors.Is(err, fs.ErrNotExist) {
		t.Errorf("orphan conflict cache: stat err = %v, want the file removed", err)
	}
}

// TestConflictCacheKeptInMemoryForFakeNetdisk checks that a fake profile keeps
// the pending conflicts in memory (the status still carries them) without
// writing a cache file anywhere.
func TestConflictCacheKeptInMemoryForFakeNetdisk(t *testing.T) {
	dir := t.TempDir()
	s := &Service{cfg: Config{DataDir: dir, Fake: true}, hub: NewHub()}
	if p := s.conflictCachePath(); p != "" {
		t.Fatalf("fake netdisk conflict cache path = %q, want none", p)
	}
	b := &s.backup
	b.running = true
	b.runID = 5
	done, cancel := openConflictQuestion(t, s, 5, []backup.Conflict{{Local: "/local/a.txt", Rel: "a.txt", Remote: "/备份/a.txt"}})
	defer cancel()
	if st := s.BackupStatus(); len(st.PendingConflicts) != 1 || st.ConflictRunID != 5 {
		t.Errorf("fake status while waiting = runId %d pending %d, want 5 and 1", st.ConflictRunID, len(st.PendingConflicts))
	}
	if err := s.ResolveBackupConflicts(5, []int{1}); err != nil {
		t.Fatalf("ResolveBackupConflicts: %v", err)
	}
	if err := <-done; err != nil {
		t.Fatalf("askConflicts: %v", err)
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatalf("read data dir: %v", err)
	}
	if len(entries) != 0 {
		t.Errorf("fake netdisk wrote %d files to the data dir, want none", len(entries))
	}
}
