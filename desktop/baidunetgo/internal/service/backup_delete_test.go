package service

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/backup"
)

// The backup adapter must be able to delete netdisk files, or a folder with
// DeleteRemoved could never remove anything.
var _ backup.Deleter = backupClient{}

// TestBackupStatusReportsDeleted checks that a finished run's deleted count is
// kept on the backup state, written to backup-state.json and reported in the
// status JSON under the name the clients read.
func TestBackupStatusReportsDeleted(t *testing.T) {
	s := &Service{cfg: Config{DataDir: t.TempDir()}, hub: NewHub()}
	b := &s.backup
	b.st = backup.NewState()
	b.loaded = true
	b.running = true
	b.mu.Lock()
	s.finishRunLocked(backup.Result{Uploaded: 1, Deleted: 3}, nil)
	b.mu.Unlock()

	st := s.BackupStatus()
	if st.Deleted != 3 {
		t.Fatalf("BackupStatus().Deleted = %d, want 3", st.Deleted)
	}
	data, err := json.Marshal(st)
	if err != nil {
		t.Fatalf("marshal status: %v", err)
	}
	if !strings.Contains(string(data), `"deleted":3`) {
		t.Errorf("status JSON %s does not contain \"deleted\":3", data)
	}
	// A fresh core reads the count back from backup-state.json, like the other
	// counters of the last run.
	s2 := &Service{cfg: Config{DataDir: s.cfg.DataDir}, hub: NewHub()}
	if got := s2.BackupStatus().Deleted; got != 3 {
		t.Errorf("BackupStatus().Deleted after reload = %d, want 3", got)
	}
}

// TestSafFolderDeleteRemovedJSON checks the JSON round-trip of the Kotlin
// client's per-folder delete flag: absent when off, delete_removed when on,
// and preserved through the settings file.
func TestSafFolderDeleteRemovedJSON(t *testing.T) {
	off, err := json.Marshal(SafFolder{URI: "content://tree/a"})
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	if strings.Contains(string(off), "delete_removed") {
		t.Errorf("SafFolder JSON with the flag off = %s, want no delete_removed key", off)
	}
	var back SafFolder
	if err := json.Unmarshal([]byte(`{"uri":"content://tree/a","delete_removed":true}`), &back); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if !back.DeleteRemoved || back.URI != "content://tree/a" {
		t.Errorf("SafFolder = %+v, want delete_removed true", back)
	}

	dir := t.TempDir()
	folders := []SafFolder{
		{URI: "content://tree/a", Name: "相机", DeleteRemoved: true},
		{URI: "content://tree/b", Name: "文档"},
	}
	in := Settings{Backup: BackupSettings{SafFolders: &folders}}
	if err := in.Save(dir); err != nil {
		t.Fatalf("Save: %v", err)
	}
	data, err := os.ReadFile(filepath.Join(dir, settingsFile))
	if err != nil {
		t.Fatalf("read settings.json: %v", err)
	}
	if strings.Count(string(data), "delete_removed") != 1 {
		t.Errorf("settings.json should hold delete_removed only for the flagged folder:\n%s", data)
	}
	if !strings.Contains(string(data), `"delete_removed": true`) {
		t.Errorf("settings.json is missing the delete flag:\n%s", data)
	}
	got := LoadSettings(dir).Backup.SafFolderList()
	if len(got) != 2 || !got[0].DeleteRemoved || got[1].DeleteRemoved {
		t.Errorf("saf_folders after reload = %+v, want only the first with delete_removed", got)
	}
	if got[0].URI != "content://tree/a" || got[1].URI != "content://tree/b" {
		t.Errorf("saf_folders uris after reload = %+v", got)
	}
}
