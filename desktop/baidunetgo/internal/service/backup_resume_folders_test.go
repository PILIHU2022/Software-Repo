package service

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/backup"
)

// An Android run passes its own folder list (per-album or per-SAF-tree
// entries with their own destination and encrypt flags). Resuming a paused
// run must carry on over that same list, not over settings.Backup.Folders,
// which may be empty or describe different trees. A later run started
// without a list follows the configured settings again.
func TestResumeBackupUsesExplicitFolders(t *testing.T) {
	dir := t.TempDir()
	configured := filepath.Join(dir, "配置")
	explicit := filepath.Join(dir, "相册")
	for _, folder := range []string{configured, explicit} {
		if err := os.MkdirAll(folder, 0o700); err != nil {
			t.Fatalf("mkdir %s: %v", folder, err)
		}
	}
	if err := os.WriteFile(filepath.Join(configured, "configured.txt"), []byte("configured"), 0o600); err != nil {
		t.Fatalf("write configured.txt: %v", err)
	}
	if err := os.WriteFile(filepath.Join(explicit, "album.txt"), []byte("album"), 0o600); err != nil {
		t.Fatalf("write album.txt: %v", err)
	}

	set := Settings{Backup: BackupSettings{Auto: false}}
	set.Backup.Folders = []backup.Folder{{Local: configured, Remote: "配置"}}
	if err := set.Save(dir); err != nil {
		t.Fatalf("save settings: %v", err)
	}
	// Background: a phone core. The Go timer stays off; the run is started
	// explicitly, the way Android's WorkManager / the Kotlin client does.
	s, err := New(Config{DataDir: dir, Background: true})
	if err != nil {
		t.Fatalf("service.New: %v", err)
	}
	t.Cleanup(s.Close)
	if err := s.SignInFake(); err != nil {
		t.Fatalf("SignInFake: %v", err)
	}

	// The explicit run: only the album folder is in its list.
	explicitFolders := []backup.Folder{{Local: explicit, Remote: "相册"}}
	if err := s.StartBackup(explicitFolders); err != nil {
		t.Fatalf("StartBackup with explicit folders: %v", err)
	}
	st := waitBackupIdle(t, s)
	if st.Uploaded != 1 || st.Skipped != 0 {
		t.Fatalf("explicit run uploaded %d skipped %d, want 1/0; status %+v", st.Uploaded, st.Skipped, st)
	}
	s.backup.mu.Lock()
	remembered := len(s.backup.runFolders)
	s.backup.mu.Unlock()
	if remembered != 1 {
		t.Errorf("runFolders has %d entries after an explicit run, want 1", remembered)
	}

	// 继续 (ResumeBackup) walks the remembered explicit list. Were it to use
	// settings.Backup.Folders, the configured folder's file would be new and
	// uploaded here instead.
	s.backup.mu.Lock()
	s.backup.paused = true
	s.backup.mu.Unlock()
	if _, err := s.ResumeBackup(); err != nil {
		t.Fatalf("ResumeBackup: %v", err)
	}
	st = waitBackupIdle(t, s)
	if st.Uploaded != 0 || st.Skipped != 1 {
		t.Errorf("resumed run uploaded %d skipped %d, want 0/1: it must walk the explicit folders of the paused run, not the configured ones; status %+v",
			st.Uploaded, st.Skipped, st)
	}
	if st.Paused {
		t.Error("a resumed run left the pause flag set")
	}

	// A new run without a list forgets the explicit list and follows the
	// configured settings again.
	if err := s.StartBackup(nil); err != nil {
		t.Fatalf("StartBackup without folders: %v", err)
	}
	st = waitBackupIdle(t, s)
	if st.Uploaded != 1 || st.Skipped != 0 {
		t.Errorf("configured run uploaded %d skipped %d, want 1/0 (the configured folder); status %+v",
			st.Uploaded, st.Skipped, st)
	}
	s.backup.mu.Lock()
	remembered = len(s.backup.runFolders)
	s.backup.mu.Unlock()
	if remembered != 0 {
		t.Errorf("runFolders has %d entries after a configured run, want 0", remembered)
	}
}

// A background run with an explicit list remembers it too, and the gate that
// skips a blocked run does not touch the memory.
func TestBackgroundBackupRemembersExplicitFolders(t *testing.T) {
	dir := t.TempDir()
	folder := filepath.Join(dir, "相册")
	if err := os.MkdirAll(folder, 0o700); err != nil {
		t.Fatalf("mkdir: %v", err)
	}
	if err := os.WriteFile(filepath.Join(folder, "a.txt"), []byte("hello"), 0o600); err != nil {
		t.Fatalf("write: %v", err)
	}
	set := Settings{Backup: BackupSettings{Auto: false}}
	if err := set.Save(dir); err != nil {
		t.Fatalf("save settings: %v", err)
	}
	s, err := New(Config{DataDir: dir, Background: true})
	if err != nil {
		t.Fatalf("service.New: %v", err)
	}
	t.Cleanup(s.Close)
	if err := s.SignInFake(); err != nil {
		t.Fatalf("SignInFake: %v", err)
	}
	s.SetNetworkState(false, false)

	explicitFolders := []backup.Folder{{Local: folder, Remote: "相册"}}
	if _, err := s.StartBackupBackground(explicitFolders); err != nil {
		t.Fatalf("StartBackupBackground: %v", err)
	}
	st := waitBackupIdle(t, s)
	if st.Uploaded != 1 {
		t.Errorf("background explicit run uploaded %d, want 1; status %+v", st.Uploaded, st)
	}
	// The configured list is empty, so only the remembered explicit list can
	// let 继续 start anything at all.
	s.backup.mu.Lock()
	remembered := append([]backup.Folder(nil), s.backup.runFolders...)
	s.backup.mu.Unlock()
	if len(remembered) != 1 || remembered[0].Local != folder {
		t.Errorf("runFolders = %+v, want the explicit folder %q", remembered, folder)
	}
	if _, err := s.ResumeBackup(); err != nil {
		t.Fatalf("ResumeBackup after a background run: %v (configured folders are empty)", err)
	}
	st = waitBackupIdle(t, s)
	if st.Uploaded != 0 || st.Skipped != 1 {
		t.Errorf("resumed background run uploaded %d skipped %d, want 0/1; status %+v", st.Uploaded, st.Skipped, st)
	}
}

// Pausing keeps the remembered explicit list: it is what 继续 walks once the
// run's goroutine has wound down, so the pause must not clear it.
func TestPauseBackupKeepsExplicitFolders(t *testing.T) {
	s := pauseTestService(t)
	b := &s.backup
	b.running = true
	b.cancelFn = func() {}
	b.runFolders = []backup.Folder{{Local: "/sdcard/DCIM", Remote: "相册"}}

	if _, err := s.PauseBackup(); err != nil {
		t.Fatalf("PauseBackup: %v", err)
	}
	b.mu.Lock()
	remembered := append([]backup.Folder(nil), b.runFolders...)
	paused := b.paused
	b.mu.Unlock()
	if !paused {
		t.Fatal("PauseBackup did not set the pause flag")
	}
	if len(remembered) != 1 || remembered[0].Local != "/sdcard/DCIM" || remembered[0].Remote != "相册" {
		t.Errorf("runFolders after pausing = %+v, want the explicit folder kept for 继续", remembered)
	}
}
