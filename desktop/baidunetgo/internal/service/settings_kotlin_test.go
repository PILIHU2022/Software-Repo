package service

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// The Kotlin/Compose Android client keeps its settings in the same
// settings.json as the Flutter frontend. This checks that the new fields
// round-trip under the JSON names the Kotlin client reads and writes, and
// that Theme is written lower-case.
func TestKotlinSettingsFieldsRoundTrip(t *testing.T) {
	dir := t.TempDir()
	no, yes := false, true
	in := Settings{
		Theme:              "Dark",
		LauncherIcon:       "svip",
		NotificationAsked:  true,
		IgnoredVersionCode: 804,
		AutoCheckUpdates:   &no,
	}
	in.Backup = BackupSettings{
		Auto:                true,
		AutoAlbum:           &no,
		SelectedAlbums:      IDList{7, 42},
		AlbumDestDefault:    "/备份/相册",
		AlbumEncryptDefault: &yes,
		SafFolders: &[]SafFolder{
			{URI: "content://tree/a", Name: "相机", Dest: "/备份/照片", Encrypt: &yes},
			{URI: "content://tree/b", Name: "文档"},
		},
		EncryptedFolders: &[]string{"content://tree/a"},
		EncryptedAlbums:  &IDList{42},
	}
	if err := in.Save(dir); err != nil {
		t.Fatalf("Save: %v", err)
	}
	got := LoadSettings(dir)
	if got.Theme != ThemeDark {
		t.Errorf("Theme = %q, want lower-case %q", got.Theme, ThemeDark)
	}
	if got.ThemeOrDefault() != ThemeDark {
		t.Errorf("ThemeOrDefault = %q, want %q", got.ThemeOrDefault(), ThemeDark)
	}
	if got.LauncherIcon != "svip" || !got.NotificationAsked || got.IgnoredVersionCode != 804 {
		t.Errorf("top-level Kotlin fields = icon %q asked %v ignored %d",
			got.LauncherIcon, got.NotificationAsked, got.IgnoredVersionCode)
	}
	if got.AutoCheckUpdates == nil || *got.AutoCheckUpdates {
		t.Errorf("auto_check_updates = %v, want an explicit false", got.AutoCheckUpdates)
	}
	if got.AutoCheckUpdatesOrDefault() {
		t.Error("AutoCheckUpdatesOrDefault = true after an explicit false")
	}
	b := got.Backup
	if !b.Auto {
		t.Error("backup.auto (the shared folder auto-backup switch) was lost")
	}
	if b.AutoAlbum == nil || *b.AutoAlbum {
		t.Errorf("auto_album = %v, want an explicit false", b.AutoAlbum)
	}
	if b.AutoAlbumOrDefault() {
		t.Error("AutoAlbumOrDefault = true after an explicit false")
	}
	if len(b.SelectedAlbums) != 2 || b.SelectedAlbums[0] != 7 || b.SelectedAlbums[1] != 42 {
		t.Errorf("selected_albums = %+v, want [7 42]", b.SelectedAlbums)
	}
	if b.AlbumDestDefault != "/备份/相册" {
		t.Errorf("album_dest_default = %q, want /备份/相册", b.AlbumDestDefault)
	}
	if b.AlbumEncryptDefault == nil || !*b.AlbumEncryptDefault || !b.AlbumEncryptDefaultOrDefault() {
		t.Errorf("album_encrypt_default = %v, want true", b.AlbumEncryptDefault)
	}
	folders := b.SafFolderList()
	if len(folders) != 2 {
		t.Fatalf("saf_folders = %+v, want 2 entries", folders)
	}
	if folders[0].URI != "content://tree/a" || folders[0].Name != "相机" || folders[0].Dest != "/备份/照片" {
		t.Errorf("saf_folders[0] = %+v", folders[0])
	}
	if folders[0].Encrypt == nil || !*folders[0].Encrypt {
		t.Errorf("saf_folders[0].encrypt = %v, want true", folders[0].Encrypt)
	}
	if folders[1].URI != "content://tree/b" || folders[1].Encrypt != nil {
		t.Errorf("saf_folders[1] = %+v, want the doc tree with an inherit-encryption override", folders[1])
	}
	if b.EncryptedFolders == nil || len(*b.EncryptedFolders) != 1 || (*b.EncryptedFolders)[0] != "content://tree/a" {
		t.Errorf("encrypted_folders = %v, want [content://tree/a]", b.EncryptedFolders)
	}
	if b.EncryptedAlbums == nil || len(*b.EncryptedAlbums) != 1 || (*b.EncryptedAlbums)[0] != 42 {
		t.Errorf("encrypted_albums = %v, want [42]", b.EncryptedAlbums)
	}

	// The on-disk JSON uses the names the Kotlin client and other clients
	// read; Theme must be lower-case on disk too.
	data, err := os.ReadFile(filepath.Join(dir, settingsFile))
	if err != nil {
		t.Fatalf("read settings.json: %v", err)
	}
	text := string(data)
	for _, fragment := range []string{
		`"theme": "dark"`,
		`"launcher_icon": "svip"`,
		`"notification_asked": true`,
		`"ignored_version_code": 804`,
		`"auto_check_updates": false`,
		`"auto_album": false`,
		`"selected_albums": [`,
		`"album_dest_default": "/备份/相册"`,
		`"album_encrypt_default": true`,
		`"saf_folders": [`,
		`"encrypted_folders": [`,
		`"encrypted_albums": [`,
	} {
		if !strings.Contains(text, fragment) {
			t.Errorf("settings.json is missing %s:\n%s", fragment, text)
		}
	}
}

// An absent encryption scope means "everything", an explicit empty list means
// "nothing": a pointer is what tells the two apart in JSON, so both must
// survive a save and a reload.
func TestEncryptedScopeNullAndEmptyRoundTrip(t *testing.T) {
	dir := t.TempDir()
	if err := (Settings{Backup: BackupSettings{Auto: true}}).Save(dir); err != nil {
		t.Fatalf("Save without scopes: %v", err)
	}
	data, err := os.ReadFile(filepath.Join(dir, settingsFile))
	if err != nil {
		t.Fatalf("read settings.json: %v", err)
	}
	if strings.Contains(string(data), "encrypted_folders") || strings.Contains(string(data), "encrypted_albums") {
		t.Errorf("absent scopes were written to settings.json:\n%s", data)
	}
	got := LoadSettings(dir)
	if got.Backup.EncryptedFolders != nil || got.Backup.EncryptedAlbums != nil {
		t.Errorf("absent scopes loaded as %v / %v, want nil (everything)",
			got.Backup.EncryptedFolders, got.Backup.EncryptedAlbums)
	}

	emptyFolders := []string{}
	emptyAlbums := IDList{}
	in := Settings{Backup: BackupSettings{
		EncryptedFolders: &emptyFolders,
		EncryptedAlbums:  &emptyAlbums,
	}}
	if err := in.Save(dir); err != nil {
		t.Fatalf("Save with empty scopes: %v", err)
	}
	data, err = os.ReadFile(filepath.Join(dir, settingsFile))
	if err != nil {
		t.Fatalf("read settings.json: %v", err)
	}
	text := string(data)
	if !strings.Contains(text, `"encrypted_folders": []`) {
		t.Errorf("empty encrypted_folders scope was not written as []:\n%s", text)
	}
	if !strings.Contains(text, `"encrypted_albums": []`) {
		t.Errorf("empty encrypted_albums scope was not written as []:\n%s", text)
	}
	got = LoadSettings(dir)
	if got.Backup.EncryptedFolders == nil || len(*got.Backup.EncryptedFolders) != 0 {
		t.Errorf("empty encrypted_folders scope reloaded as %v, want a non-nil empty list",
			got.Backup.EncryptedFolders)
	}
	if got.Backup.EncryptedAlbums == nil || len(*got.Backup.EncryptedAlbums) != 0 {
		t.Errorf("empty encrypted_albums scope reloaded as %v, want a non-nil empty list",
			got.Backup.EncryptedAlbums)
	}
}

// A settings.json written by another client may carry keys this build does
// not know, at the top level and inside backup. Loading and saving must write
// them back instead of dropping them, while keeping the known fields intact.
func TestUnknownSettingsKeysSurviveLoadAndSave(t *testing.T) {
	dir := t.TempDir()
	original := `{
  "threads": 8,
  "wifi_only": false,
  "future_top": {"a": 1},
  "future_list": ["x", "y"],
  "backup": {
    "auto": true,
    "dest": "/备份",
    "future_backup": "keep me",
    "future_nested": {"b": true}
  }
}`
	if err := os.WriteFile(filepath.Join(dir, settingsFile), []byte(original), 0o600); err != nil {
		t.Fatalf("write settings.json: %v", err)
	}
	got := LoadSettings(dir)
	if got.Threads != 8 {
		t.Errorf("threads = %d, want 8", got.Threads)
	}
	if got.WifiOnly == nil || *got.WifiOnly {
		t.Errorf("wifi_only = %v, want an explicit false", got.WifiOnly)
	}
	if !got.Backup.Auto || got.Backup.Dest != "/备份" {
		t.Errorf("backup = %+v, want auto true and dest /备份", got.Backup)
	}
	if err := got.Save(dir); err != nil {
		t.Fatalf("Save: %v", err)
	}

	reloaded := LoadSettings(dir)
	if reloaded.Threads != 8 || reloaded.WifiOnly == nil || *reloaded.WifiOnly {
		t.Errorf("known fields after reload = threads %d wifi_only %v", reloaded.Threads, reloaded.WifiOnly)
	}
	if !reloaded.Backup.Auto || reloaded.Backup.Dest != "/备份" {
		t.Errorf("known backup fields after reload = %+v", reloaded.Backup)
	}

	data, err := os.ReadFile(filepath.Join(dir, settingsFile))
	if err != nil {
		t.Fatalf("read saved settings.json: %v", err)
	}
	var raw map[string]json.RawMessage
	if err := json.Unmarshal(data, &raw); err != nil {
		t.Fatalf("saved settings.json is not a JSON object: %v\n%s", err, data)
	}
	var top map[string]any
	if err := json.Unmarshal(raw["future_top"], &top); err != nil || top["a"] != float64(1) {
		t.Errorf("future_top did not survive: %s (err %v)", raw["future_top"], err)
	}
	var list []string
	if err := json.Unmarshal(raw["future_list"], &list); err != nil || len(list) != 2 || list[0] != "x" {
		t.Errorf("future_list did not survive: %s (err %v)", raw["future_list"], err)
	}
	var backupRaw map[string]json.RawMessage
	if err := json.Unmarshal(raw["backup"], &backupRaw); err != nil {
		t.Fatalf("saved backup is not a JSON object: %v", err)
	}
	if strings.TrimSpace(string(backupRaw["future_backup"])) != `"keep me"` {
		t.Errorf("backup.future_backup did not survive: %s", backupRaw["future_backup"])
	}
	var nested map[string]any
	if err := json.Unmarshal(backupRaw["future_nested"], &nested); err != nil || nested["b"] != true {
		t.Errorf("backup.future_nested did not survive: %s (err %v)", backupRaw["future_nested"], err)
	}
}

// Missing Kotlin fields read as that client's defaults; an explicit false is
// not mistaken for a missing key.
func TestKotlinSettingsDefaults(t *testing.T) {
	zero := Settings{}
	if !zero.AutoCheckUpdatesOrDefault() {
		t.Error("AutoCheckUpdatesOrDefault on a fresh Settings = false, want true")
	}
	if zero.ThemeOrDefault() != ThemeSystem {
		t.Errorf("ThemeOrDefault on a fresh Settings = %q, want %q", zero.ThemeOrDefault(), ThemeSystem)
	}
	if !zero.Backup.AutoAlbumOrDefault() {
		t.Error("AutoAlbumOrDefault on a fresh Settings = false, want true")
	}
	if zero.Backup.AlbumEncryptDefaultOrDefault() {
		t.Error("AlbumEncryptDefaultOrDefault on a fresh Settings = true, want false")
	}
	if zero.Backup.SafFolderList() != nil {
		t.Errorf("SafFolderList on a fresh Settings = %v, want nil", zero.Backup.SafFolderList())
	}

	// A Flutter profile has no album_encrypt_default: the Kotlin album switch
	// follows 加密备份 (backup.encrypt), which is what Flutter's album run does.
	encrypted := Settings{Backup: BackupSettings{Encrypt: true}}
	if !encrypted.Backup.AlbumEncryptDefaultOrDefault() {
		t.Error("AlbumEncryptDefaultOrDefault = false with 加密备份 on, want the Flutter fallback true")
	}
	no := false
	explicitOff := Settings{Backup: BackupSettings{Encrypt: true, AlbumEncryptDefault: &no}}
	if explicitOff.Backup.AlbumEncryptDefaultOrDefault() {
		t.Error("an explicit album_encrypt_default=false was read as true")
	}

	// Theme names are normalised regardless of case and surrounding spaces,
	// and an unknown value still reads as system.
	if got := (Settings{Theme: " Light "}).ThemeOrDefault(); got != ThemeLight {
		t.Errorf("ThemeOrDefault(\" Light \") = %q, want %q", got, ThemeLight)
	}
	if got := (Settings{Theme: "Dark"}).ThemeOrDefault(); got != ThemeDark {
		t.Errorf("ThemeOrDefault(\"Dark\") = %q, want %q", got, ThemeDark)
	}
	if got := (Settings{Theme: "amoled"}).ThemeOrDefault(); got != ThemeSystem {
		t.Errorf("ThemeOrDefault(\"amoled\") = %q, want %q", got, ThemeSystem)
	}
	// An unknown theme is kept (lower-cased) rather than dropped on save.
	data, err := (Settings{Theme: "AMOLED"}).MarshalJSON()
	if err != nil {
		t.Fatalf("MarshalJSON: %v", err)
	}
	if !strings.Contains(string(data), `"theme":"amoled"`) {
		t.Errorf("MarshalJSON = %s, want the unknown theme kept lower-cased", data)
	}
}

// The Kotlin client may carry a folder list from a Flutter profile: the list
// and its per-tree encrypt flag round-trip, and an explicit empty list stays
// distinguishable from a missing one.
func TestSafFolderListRoundTripAndEmpty(t *testing.T) {
	dir := t.TempDir()
	original := `{
  "backup": {
    "saf_folders": [
      {"uri": "content://tree/a", "name": "相机", "dest": "/备份", "encrypt": true, "future_field": 9}
    ]
  }
}`
	if err := os.WriteFile(filepath.Join(dir, settingsFile), []byte(original), 0o600); err != nil {
		t.Fatalf("write settings.json: %v", err)
	}
	got := LoadSettings(dir)
	folders := got.Backup.SafFolderList()
	if len(folders) != 1 || folders[0].URI != "content://tree/a" {
		t.Fatalf("saf_folders = %+v, want one tree", folders)
	}
	if err := got.Save(dir); err != nil {
		t.Fatalf("Save: %v", err)
	}
	data, err := os.ReadFile(filepath.Join(dir, settingsFile))
	if err != nil {
		t.Fatalf("read settings.json: %v", err)
	}
	// SafFolder has no custom JSON handling, so an unknown key inside one
	// entry is not promised to survive; the list itself and its encrypt flag
	// must.
	if !strings.Contains(string(data), `"encrypt": true`) {
		t.Errorf("saf_folders encrypt flag was lost:\n%s", data)
	}

	// An explicit empty list means "the Kotlin client has no trees"; nil
	// (absent) means a profile that predates the list and falls back to the
	// Flutter folders in backup.folders.
	empty := []SafFolder{}
	emptyProfile := Settings{Backup: BackupSettings{SafFolders: &empty}}
	if err := emptyProfile.Save(dir); err != nil {
		t.Fatalf("Save empty saf_folders: %v", err)
	}
	data, err = os.ReadFile(filepath.Join(dir, settingsFile))
	if err != nil {
		t.Fatalf("read settings.json: %v", err)
	}
	if !strings.Contains(string(data), `"saf_folders": []`) {
		t.Errorf("an explicit empty saf_folders list was not written as []:\n%s", data)
	}
	reloaded := LoadSettings(dir)
	if reloaded.Backup.SafFolders == nil || len(reloaded.Backup.SafFolderList()) != 0 {
		t.Errorf("empty saf_folders reloaded as %v, want a non-nil empty list", reloaded.Backup.SafFolders)
	}
}

// A Kotlin client that keys album ids by text (or an older document) still
// loads: numeric strings are accepted and written back as numbers.
func TestAlbumIDListAcceptsNumbersAndStrings(t *testing.T) {
	var ids IDList
	if err := json.Unmarshal([]byte(`["7", 42, "not-an-id", null]`), &ids); err != nil {
		t.Fatalf("Unmarshal: %v", err)
	}
	if len(ids) != 2 || ids[0] != 7 || ids[1] != 42 {
		t.Errorf("ids = %+v, want [7 42]", ids)
	}
	encoded, err := ids.MarshalJSON()
	if err != nil {
		t.Fatalf("MarshalJSON: %v", err)
	}
	if string(encoded) != "[7,42]" {
		t.Errorf("MarshalJSON = %s, want [7,42]", encoded)
	}
	// A value that is not a list at all is ignored instead of failing the
	// whole settings document.
	var bad IDList
	if err := json.Unmarshal([]byte(`"oops"`), &bad); err != nil {
		t.Fatalf("Unmarshal of a non-list returned an error: %v", err)
	}
	if len(bad) != 0 {
		t.Errorf("non-list decoded as %+v, want empty", bad)
	}
}
