package webapi

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/service"
)

// startCoreWithSettings starts a core over a data directory that already
// holds the given settings.json, the way a profile written by another
// frontend (Flutter, or an older Kotlin build) is opened.
func startCoreWithSettings(t *testing.T, settingsJSON string) (*Server, string, string) {
	t.Helper()
	dir := t.TempDir()
	if settingsJSON != "" {
		if err := os.WriteFile(filepath.Join(dir, "settings.json"), []byte(settingsJSON), 0o600); err != nil {
			t.Fatalf("write settings.json: %v", err)
		}
	}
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

// A PATCH overlays the keys it carries on the profile: the Flutter fields it
// does not mention (including the per-album maps) and keys this build does
// not know at all survive both the PATCH and a reload from disk.
func TestSettingsPatchMergesAndKeepsUnknownKeys(t *testing.T) {
	profile := `{
  "theme": "System",
  "wifi_only": false,
  "download_dir": "/storage/emulated/0/Download",
  "parallel": 3,
  "future_top": {"keep": true},
  "future_list": ["x", "y"],
  "backup": {
    "auto": true,
    "dest": "/我的备份",
    "interval": 60,
    "encrypt": true,
    "encrypt_mode": "both",
    "sign": true,
    "folders": [{"local": "/data/saf/相机", "remote": "相机", "dest": "/我的备份/相机", "encrypt": true}],
    "album_encrypt": {"7": false, "42": true},
    "album_dest": {"42": "/我的备份/旧照片"},
    "future_backup": "keep me",
    "future_nested": {"b": true}
  }
}`
	api, base, dir := startCoreWithSettings(t, profile)

	// The profile opens with its Flutter fields intact; Theme is normalised
	// to lower-case on the way in.
	var set service.Settings
	if err := getJSON(t, api, base+"/api/settings", &set); err != nil {
		t.Fatalf("GET /api/settings: %v", err)
	}
	if set.Theme != service.ThemeSystem {
		t.Errorf("theme = %q, want %q", set.Theme, service.ThemeSystem)
	}
	if set.WifiOnly == nil || *set.WifiOnly {
		t.Errorf("wifi_only = %v, want an explicit false", set.WifiOnly)
	}
	if set.DownloadDir != "/storage/emulated/0/Download" || set.Parallel != 3 {
		t.Errorf("Flutter download fields = download_dir %q parallel %d", set.DownloadDir, set.Parallel)
	}
	if !set.Backup.Auto || set.Backup.Dest != "/我的备份" || set.Backup.Interval != 60 ||
		!set.Backup.Encrypt || set.Backup.EncryptMode != service.BackupModeBoth || !set.Backup.Sign {
		t.Errorf("Flutter backup fields = %+v", set.Backup)
	}
	if len(set.Backup.Folders) != 1 || set.Backup.Folders[0].Local != "/data/saf/相机" ||
		set.Backup.Folders[0].Remote != "相机" || set.Backup.Folders[0].Dest != "/我的备份/相机" {
		t.Errorf("backup.folders = %+v", set.Backup.Folders)
	}
	if set.Backup.Folders[0].Encrypt == nil || !*set.Backup.Folders[0].Encrypt {
		t.Errorf("backup.folders[0].encrypt = %v, want true", set.Backup.Folders[0].Encrypt)
	}
	if set.Backup.AlbumEncrypt["7"] || !set.Backup.AlbumEncrypt["42"] {
		t.Errorf("album_encrypt = %+v", set.Backup.AlbumEncrypt)
	}
	if set.Backup.AlbumDest["42"] != "/我的备份/旧照片" {
		t.Errorf("album_dest = %+v", set.Backup.AlbumDest)
	}

	// A partial PATCH: only the keys it names change, the Kotlin client's
	// new fields are stored under their JSON names, and the Flutter fields
	// the body does not mention stay as they were.
	var patched service.Settings
	if err := patchJSON(t, api, base+"/api/settings", map[string]any{
		"theme":                "Dark",
		"launcher_icon":        "svip",
		"notification_asked":   true,
		"ignored_version_code": 804,
		"auto_check_updates":   false,
		"wifi_only":            true,
		"backup": map[string]any{
			"auto_album":            false,
			"selected_albums":       []int{42, 7},
			"album_dest_default":    "/备份/相册",
			"album_encrypt_default": true,
			"saf_folders": []map[string]any{
				{"uri": "content://tree/a", "name": "相机", "dest": "/备份/照片", "encrypt": true},
				{"uri": "content://tree/b", "name": "文档"},
			},
			"encrypted_folders": []string{"content://tree/a"},
			"encrypted_albums":  []int{42},
		},
	}, &patched); err != nil {
		t.Fatalf("PATCH /api/settings: %v", err)
	}
	if patched.Theme != service.ThemeDark {
		t.Errorf("theme = %q, want %q", patched.Theme, service.ThemeDark)
	}
	if patched.LauncherIcon != "svip" || !patched.NotificationAsked || patched.IgnoredVersionCode != 804 {
		t.Errorf("Kotlin top-level fields = icon %q asked %v ignored %d",
			patched.LauncherIcon, patched.NotificationAsked, patched.IgnoredVersionCode)
	}
	if patched.AutoCheckUpdates == nil || *patched.AutoCheckUpdates {
		t.Errorf("auto_check_updates = %v, want an explicit false", patched.AutoCheckUpdates)
	}
	if patched.WifiOnly == nil || !*patched.WifiOnly {
		t.Errorf("wifi_only after PATCH = %v, want true", patched.WifiOnly)
	}
	// Untouched Flutter fields survive the partial PATCH.
	if patched.DownloadDir != "/storage/emulated/0/Download" || patched.Parallel != 3 {
		t.Errorf("PATCH dropped Flutter download fields: download_dir %q parallel %d",
			patched.DownloadDir, patched.Parallel)
	}
	if patched.Backup.Dest != "/我的备份" || patched.Backup.Interval != 60 ||
		!patched.Backup.Auto || !patched.Backup.Encrypt || patched.Backup.EncryptMode != service.BackupModeBoth ||
		!patched.Backup.Sign {
		t.Errorf("PATCH dropped Flutter backup fields: %+v", patched.Backup)
	}
	if len(patched.Backup.Folders) != 1 || patched.Backup.Folders[0].Local != "/data/saf/相机" {
		t.Errorf("PATCH dropped backup.folders: %+v", patched.Backup.Folders)
	}
	// The album maps are replaced as a whole, never merged key by key: the
	// PATCH did not mention them, so they stay exactly as they were.
	if patched.Backup.AlbumEncrypt["7"] || !patched.Backup.AlbumEncrypt["42"] {
		t.Errorf("PATCH changed album_encrypt: %+v", patched.Backup.AlbumEncrypt)
	}
	if patched.Backup.AlbumDest["42"] != "/我的备份/旧照片" {
		t.Errorf("PATCH changed album_dest: %+v", patched.Backup.AlbumDest)
	}
	if patched.Backup.AutoAlbum == nil || *patched.Backup.AutoAlbum {
		t.Errorf("auto_album = %v, want an explicit false", patched.Backup.AutoAlbum)
	}
	if len(patched.Backup.SelectedAlbums) != 2 || patched.Backup.SelectedAlbums[0] != 42 ||
		patched.Backup.SelectedAlbums[1] != 7 {
		t.Errorf("selected_albums = %+v, want [42 7]", patched.Backup.SelectedAlbums)
	}
	if patched.Backup.AlbumDestDefault != "/备份/相册" {
		t.Errorf("album_dest_default = %q", patched.Backup.AlbumDestDefault)
	}
	if patched.Backup.AlbumEncryptDefault == nil || !*patched.Backup.AlbumEncryptDefault {
		t.Errorf("album_encrypt_default = %v, want true", patched.Backup.AlbumEncryptDefault)
	}
	folders := patched.Backup.SafFolderList()
	if len(folders) != 2 || folders[0].URI != "content://tree/a" || folders[0].Dest != "/备份/照片" {
		t.Fatalf("saf_folders = %+v", folders)
	}
	if folders[0].Encrypt == nil || !*folders[0].Encrypt || folders[1].Encrypt != nil {
		t.Errorf("saf_folders encrypt overrides = %v / %v, want true / inherit",
			folders[0].Encrypt, folders[1].Encrypt)
	}
	if patched.Backup.EncryptedFolders == nil || len(*patched.Backup.EncryptedFolders) != 1 ||
		(*patched.Backup.EncryptedFolders)[0] != "content://tree/a" {
		t.Errorf("encrypted_folders = %v", patched.Backup.EncryptedFolders)
	}
	if patched.Backup.EncryptedAlbums == nil || len(*patched.Backup.EncryptedAlbums) != 1 ||
		(*patched.Backup.EncryptedAlbums)[0] != 42 {
		t.Errorf("encrypted_albums = %v", patched.Backup.EncryptedAlbums)
	}

	// A key a newer client adds through PATCH is kept like one already in
	// the file.
	if err := patchJSON(t, api, base+"/api/settings", map[string]any{
		"future_patch": "added by a newer client",
	}, &patched); err != nil {
		t.Fatalf("PATCH unknown key: %v", err)
	}

	// An explicit empty scope means "encrypt nothing" and differs from an
	// absent one: it must stay an empty array in the file.
	if err := patchJSON(t, api, base+"/api/settings", map[string]any{
		"backup": map[string]any{
			"encrypted_folders": []string{},
			"encrypted_albums":  []int{},
		},
	}, &patched); err != nil {
		t.Fatalf("PATCH empty encryption scopes: %v", err)
	}
	if patched.Backup.EncryptedFolders == nil || len(*patched.Backup.EncryptedFolders) != 0 {
		t.Errorf("empty encrypted_folders scope = %v, want a non-nil empty list", patched.Backup.EncryptedFolders)
	}
	if patched.Backup.EncryptedAlbums == nil || len(*patched.Backup.EncryptedAlbums) != 0 {
		t.Errorf("empty encrypted_albums scope = %v, want a non-nil empty list", patched.Backup.EncryptedAlbums)
	}

	// Reloading the same profile from disk keeps everything: the Flutter
	// fields, the Kotlin fields and the unknown keys at both levels.
	data, err := os.ReadFile(filepath.Join(dir, "settings.json"))
	if err != nil {
		t.Fatalf("read settings.json: %v", err)
	}
	var raw map[string]json.RawMessage
	if err := json.Unmarshal(data, &raw); err != nil {
		t.Fatalf("saved settings.json is not a JSON object: %v\n%s", err, data)
	}
	var futureTop map[string]any
	if err := json.Unmarshal(raw["future_top"], &futureTop); err != nil || futureTop["keep"] != true {
		t.Errorf("future_top did not survive the PATCH: %s (err %v)", raw["future_top"], err)
	}
	var futureList []string
	if err := json.Unmarshal(raw["future_list"], &futureList); err != nil || len(futureList) != 2 ||
		futureList[0] != "x" || futureList[1] != "y" {
		t.Errorf("future_list did not survive the PATCH: %s (err %v)", raw["future_list"], err)
	}
	if string(raw["future_patch"]) != `"added by a newer client"` {
		t.Errorf("future_patch = %s, want the PATCHed value", raw["future_patch"])
	}
	var backupRaw map[string]json.RawMessage
	if err := json.Unmarshal(raw["backup"], &backupRaw); err != nil {
		t.Fatalf("saved backup is not a JSON object: %v", err)
	}
	if string(backupRaw["future_backup"]) != `"keep me"` {
		t.Errorf("backup.future_backup = %s, want \"keep me\"", backupRaw["future_backup"])
	}
	var futureNested map[string]any
	if err := json.Unmarshal(backupRaw["future_nested"], &futureNested); err != nil || futureNested["b"] != true {
		t.Errorf("backup.future_nested did not survive: %s (err %v)", backupRaw["future_nested"], err)
	}

	reloaded := service.LoadSettings(dir)
	if reloaded.Theme != service.ThemeDark || reloaded.LauncherIcon != "svip" ||
		!reloaded.NotificationAsked || reloaded.IgnoredVersionCode != 804 {
		t.Errorf("reloaded Kotlin top-level fields = theme %q icon %q asked %v ignored %d",
			reloaded.Theme, reloaded.LauncherIcon, reloaded.NotificationAsked, reloaded.IgnoredVersionCode)
	}
	if !reloaded.WifiOnlyOrDefault() || reloaded.DownloadDir != "/storage/emulated/0/Download" || reloaded.Parallel != 3 {
		t.Errorf("reloaded Flutter top-level fields changed: wifi_only %v download_dir %q parallel %d",
			reloaded.WifiOnlyOrDefault(), reloaded.DownloadDir, reloaded.Parallel)
	}
	if reloaded.Backup.Dest != "/我的备份" || reloaded.Backup.Interval != 60 ||
		!reloaded.Backup.Auto || !reloaded.Backup.Encrypt || reloaded.Backup.EncryptMode != service.BackupModeBoth ||
		!reloaded.Backup.Sign {
		t.Errorf("reloaded Flutter backup fields changed: %+v", reloaded.Backup)
	}
	if len(reloaded.Backup.Folders) != 1 || reloaded.Backup.Folders[0].Local != "/data/saf/相机" {
		t.Errorf("reloaded backup.folders = %+v", reloaded.Backup.Folders)
	}
	if reloaded.Backup.AlbumEncrypt["7"] || !reloaded.Backup.AlbumEncrypt["42"] ||
		reloaded.Backup.AlbumDest["42"] != "/我的备份/旧照片" {
		t.Errorf("reloaded album maps = encrypt %+v dest %+v",
			reloaded.Backup.AlbumEncrypt, reloaded.Backup.AlbumDest)
	}
	if reloaded.Backup.AutoAlbumOrDefault() || len(reloaded.Backup.SelectedAlbums) != 2 ||
		reloaded.Backup.AlbumDestDefault != "/备份/相册" || !reloaded.Backup.AlbumEncryptDefaultOrDefault() {
		t.Errorf("reloaded Kotlin backup fields = %+v", reloaded.Backup)
	}
	if len(reloaded.Backup.SafFolderList()) != 2 {
		t.Errorf("reloaded saf_folders = %+v", reloaded.Backup.SafFolderList())
	}
	if reloaded.Backup.EncryptedFolders == nil || len(*reloaded.Backup.EncryptedFolders) != 0 {
		t.Errorf("reloaded empty encrypted_folders scope = %v, want non-nil empty", reloaded.Backup.EncryptedFolders)
	}
	if reloaded.Backup.EncryptedAlbums == nil || len(*reloaded.Backup.EncryptedAlbums) != 0 {
		t.Errorf("reloaded empty encrypted_albums scope = %v, want non-nil empty", reloaded.Backup.EncryptedAlbums)
	}
}

// Flutter writes each per-album map (album_encrypt/album_dest) as a whole and
// relies on a removed entry staying removed. A PATCH merges the backup object
// key by key but must replace those maps wholesale, never deep-merge them.
func TestSettingsPatchReplacesAlbumMapsWholesale(t *testing.T) {
	profile := `{
  "backup": {
    "dest": "/备份",
    "album_encrypt": {"7": false, "42": true},
    "album_dest": {"42": "/旧相册"}
  }
}`
	api, base, _ := startCoreWithSettings(t, profile)

	var set service.Settings
	if err := patchJSON(t, api, base+"/api/settings", map[string]any{
		"backup": map[string]any{
			"album_encrypt": map[string]bool{"7": true},
			"album_dest":    map[string]string{},
		},
	}, &set); err != nil {
		t.Fatalf("PATCH /api/settings: %v", err)
	}
	if !set.Backup.AlbumEncrypt["7"] {
		t.Errorf("album_encrypt[7] = %v, want true", set.Backup.AlbumEncrypt["7"])
	}
	if _, ok := set.Backup.AlbumEncrypt["42"]; ok {
		t.Errorf("a removed album_encrypt entry was resurrected: %+v", set.Backup.AlbumEncrypt)
	}
	if len(set.Backup.AlbumDest) != 0 {
		t.Errorf("a removed album_dest entry was resurrected: %+v", set.Backup.AlbumDest)
	}
	// The other backup keys the PATCH did not mention are still there.
	if set.Backup.Dest != "/备份" {
		t.Errorf("backup.dest = %q, want /备份", set.Backup.Dest)
	}
}
