package service

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/backup"
)

func TestUniqueName(t *testing.T) {
	taken := map[string]bool{"a.txt": true, "a (1).txt": true}
	if got := uniqueName("a.txt", taken); got != "a (2).txt" {
		t.Errorf("uniqueName = %q, want a (2).txt", got)
	}
	taken = map[string]bool{"报告.pdf": true}
	if got := uniqueName("报告.pdf", taken); got != "报告 (1).pdf" {
		t.Errorf("uniqueName = %q, want 报告 (1).pdf", got)
	}
	taken = map[string]bool{"README": true}
	if got := uniqueName("README", taken); got != "README (1)" {
		t.Errorf("uniqueName = %q, want README (1)", got)
	}
}

func TestSettingsRoundTrip(t *testing.T) {
	dir := t.TempDir()
	in := Settings{Threads: 8, Parallel: 3, ParallelDownload: 5, ParallelUpload: 4, Upload: 2, AccentColor: "#abcdef"}
	in.Backup = BackupSettings{Auto: true, Interval: 60, Encrypt: true, EncryptMode: BackupModeBoth, Parallel: 6, Threads: 2}
	in.Backup.Folders = append(in.Backup.Folders, backup.Folder{Local: filepath.Join(dir, "docs")})
	in.Backup.AlbumEncrypt = map[string]bool{"42": false, "43": true}
	in.Backup.AlbumDest = map[string]string{"42": "/备份/相册", "43": "/备份/旧照片"}
	if err := in.Save(dir); err != nil {
		t.Fatalf("Save: %v", err)
	}
	got := LoadSettings(dir)
	if got.Threads != 8 || got.Parallel != 3 || got.ParallelDownload != 5 || got.ParallelUpload != 4 ||
		got.Upload != 2 || got.AccentColor != "#abcdef" {
		t.Errorf("settings round trip = %+v", got)
	}
	if !got.Backup.Auto || got.Backup.Interval != 60 || !got.Backup.Encrypt || got.Backup.EncryptMode != BackupModeBoth ||
		got.Backup.Parallel != 6 || got.Backup.Threads != 2 {
		t.Errorf("backup settings round trip = %+v", got.Backup)
	}
	if len(got.Backup.Folders) != 1 || got.Backup.Folders[0].Local != filepath.Join(dir, "docs") {
		t.Errorf("backup folders = %+v", got.Backup.Folders)
	}
	if got.Backup.AlbumEncrypt["42"] || !got.Backup.AlbumEncrypt["43"] {
		t.Errorf("per-album encryption choices did not round-trip: %+v", got.Backup.AlbumEncrypt)
	}
	if got.Backup.AlbumDest["42"] != "/备份/相册" || got.Backup.AlbumDest["43"] != "/备份/旧照片" {
		t.Errorf("per-album destinations did not round-trip: %+v", got.Backup.AlbumDest)
	}
	if got.ThreadsOrDefault() != 8 || got.ParallelOrDefault() != 3 || got.UploadOrDefault() != 2 ||
		got.ParallelDownloadOrDefault() != 5 || got.ParallelUploadOrDefault() != 4 {
		t.Errorf("defaults apply over set values")
	}
	// 缺省值。
	zero := Settings{}
	if zero.ThreadsOrDefault() != DefaultThreads || zero.ParallelOrDefault() != DefaultParallel ||
		zero.UploadOrDefault() != DefaultUpload || zero.PreviewMBOrDefault() != DefaultPreviewMB {
		t.Errorf("defaults = %d/%d/%d/%d", zero.ThreadsOrDefault(), zero.ParallelOrDefault(), zero.UploadOrDefault(), zero.PreviewMBOrDefault())
	}
	// 旧配置只有 parallel：两个方向各自回落到它，而不是共用一份。
	if legacy := (Settings{Parallel: 6}); legacy.ParallelDownloadOrDefault() != 6 ||
		legacy.ParallelUploadOrDefault() != 6 {
		t.Errorf("legacy parallel fallback = %d/%d",
			legacy.ParallelDownloadOrDefault(), legacy.ParallelUploadOrDefault())
	}
	if zero.ParallelDownloadOrDefault() != DefaultParallel || zero.ParallelUploadOrDefault() != DefaultParallel {
		t.Errorf("per-direction defaults = %d/%d",
			zero.ParallelDownloadOrDefault(), zero.ParallelUploadOrDefault())
	}
	if got := (Settings{}).BackupDest(); got != DefaultBackupDest {
		t.Errorf("BackupDest = %q, want %q", got, DefaultBackupDest)
	}
}

// TestFoldersNeedEncryption checks when a run has to load (and demand) key
// material: only when at least one folder is effectively encrypted.
func TestFoldersNeedEncryption(t *testing.T) {
	yes, no := true, false
	cases := []struct {
		name   string
		global bool
		folder *bool
		want   bool
	}{
		{"inherit global off", false, nil, false},
		{"inherit global on", true, nil, true},
		{"folder opts in", false, &yes, true},
		{"folder opts out", true, &no, false},
	}
	for _, c := range cases {
		folders := []backup.Folder{{Local: "/photos", Encrypt: c.folder}}
		if got := foldersNeedEncryption(c.global, folders); got != c.want {
			t.Errorf("%s: foldersNeedEncryption(%v) = %v, want %v", c.name, c.global, got, c.want)
		}
	}
	// A regular folder cannot hide an encrypted one later in the list.
	folders := []backup.Folder{{Local: "/plain", Encrypt: &no}, {Local: "/secret", Encrypt: &yes}}
	if !foldersNeedEncryption(false, folders) {
		t.Error("a later encrypted folder was ignored")
	}
}

func TestCleanPath(t *testing.T) {
	cases := map[string]string{
		"":          "/",
		"/":         "/",
		"a/b":       "/a/b",
		"/a//b/":    "/a/b",
		"/照片/2024/": "/照片/2024",
	}
	for in, want := range cases {
		if got := cleanPath(in); got != want {
			t.Errorf("cleanPath(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestLoadMissingSettings(t *testing.T) {
	if got := LoadSettings(""); got.Threads != 0 {
		t.Errorf("LoadSettings(\"\") = %+v", got)
	}
	dir := t.TempDir()
	os.RemoveAll(dir)
	if got := LoadSettings(dir); got.Threads != 0 {
		t.Errorf("LoadSettings(missing) = %+v", got)
	}
}

// The network/power switches default to on: a settings file written by an
// older build has none of the keys and must get the restrictive behaviour,
// while an explicit off survives a save and a reload.
func TestNetworkSettingsDefaults(t *testing.T) {
	zero := Settings{}
	if !zero.WifiOnlyOrDefault() || !zero.LowestOnCellularOrDefault() || !zero.NoBackupOnPowerSaveOrDefault() {
		t.Errorf("defaults = wifi_only %v lowest_on_cellular %v no_backup_on_power_save %v, want all true",
			zero.WifiOnlyOrDefault(), zero.LowestOnCellularOrDefault(), zero.NoBackupOnPowerSaveOrDefault())
	}
	dir := t.TempDir()
	off := false
	in := Settings{WifiOnly: &off, LowestOnCellular: &off, NoBackupOnPowerSave: &off}
	if err := in.Save(dir); err != nil {
		t.Fatalf("Save: %v", err)
	}
	got := LoadSettings(dir)
	if got.WifiOnly == nil || *got.WifiOnly {
		t.Errorf("wifi_only did not round-trip as false: %+v", got.WifiOnly)
	}
	if got.LowestOnCellular == nil || *got.LowestOnCellular {
		t.Errorf("lowest_on_cellular did not round-trip as false: %+v", got.LowestOnCellular)
	}
	if got.NoBackupOnPowerSave == nil || *got.NoBackupOnPowerSave {
		t.Errorf("no_backup_on_power_save did not round-trip as false: %+v", got.NoBackupOnPowerSave)
	}
	if got.WifiOnlyOrDefault() || got.LowestOnCellularOrDefault() || got.NoBackupOnPowerSaveOrDefault() {
		t.Error("an explicit off was read back as on")
	}
}
