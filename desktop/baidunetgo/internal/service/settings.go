// Package service is BaiduNetGo's headless core: it holds the business state
// the old MyGo UI kept in package app (session, settings, transfers, backup
// runs, dedup scans, update checks) and exposes it to a UI over plain Go
// values. internal/webapi turns those values into HTTP/JSON + SSE for the
// Flutter frontend; nothing here imports a UI toolkit.
package service

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"strconv"
	"strings"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/backup"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/tune"
)

// Settings is the user's choices, kept as JSON in the data directory with
// exactly the field names app/settings.go wrote, so a profile keeps its
// settings whichever UI opened it last.
type Settings struct {
	MPV          string `json:"mpv,omitempty"`
	VideoApp     string `json:"video_app,omitempty"`
	ImageApp     string `json:"image_app,omitempty"`
	VideoQuality string `json:"video_quality,omitempty"`
	DownloadDir  string `json:"download_dir,omitempty"`
	// DownloadTreeURI is an Android SAF folder picked as the download
	// destination. Downloads still land in DownloadDir (the Go core cannot
	// write a content:// tree), and the Flutter side copies each finished
	// file into this tree; DownloadTreeName is what the settings row shows.
	DownloadTreeURI  string `json:"download_tree_uri,omitempty"`
	DownloadTreeName string `json:"download_tree_name,omitempty"`
	Threads          int    `json:"threads,omitempty"`
	Parallel         int    `json:"parallel,omitempty"`
	// ParallelDownload and ParallelUpload cap the running tasks of each
	// direction. 0 follows Parallel, which the desktop app tunes; the
	// Flutter settings set both so a queue of downloads does not hold
	// uploads behind it.
	ParallelDownload int         `json:"parallel_download,omitempty"`
	ParallelUpload   int         `json:"parallel_upload,omitempty"`
	Upload           int         `json:"upload,omitempty"`
	PreviewMB        int         `json:"preview_mb,omitempty"`
	DownLimit        int         `json:"down_limit,omitempty"`
	UpLimit          int         `json:"up_limit,omitempty"`
	Manual           bool        `json:"manual_transfer,omitempty"`
	Tune             *TuneRecord `json:"tune,omitempty"`
	// AutoTune is the Kotlin client's 自动优化传输 switch. nil (key absent)
	// keeps the old behaviour unless a MyGo-style measurement says otherwise:
	// see AutoTuneEnabled. Explicit true/false always wins, so a later MyGo
	// write of manual_transfer cannot silently flip the Android choice.
	AutoTune *bool `json:"auto_tune,omitempty"`
	// AutoTuneStarted records that the one automatic probe has run, so an
	// interrupted probe is not retried at every sign-in (MyGo's key).
	AutoTuneStarted bool `json:"auto_tune_started,omitempty"`
	// TuneAttempts is MyGo's older per-membership attempt record; kept so a
	// profile written by that build does not auto-probe again.
	TuneAttempts map[int]time.Time `json:"tune_attempts,omitempty"`
	SkipImport   bool              `json:"skip_pcs_import,omitempty"`
	ShareDest    string            `json:"share_dest,omitempty"`
	// FollowSystemFont, AutoUpdate: nil means yes, as the desktop app read
	// them; kept so a profile round-trips unchanged.
	FollowSystemFont *bool          `json:"follow_system_font,omitempty"`
	AutoUpdate       *bool          `json:"auto_update,omitempty"`
	UpdateURL        string         `json:"update_url,omitempty"`
	UpdateChannel    string         `json:"update_channel,omitempty"`
	AccentColor      string         `json:"accent_color,omitempty"`
	Backup           BackupSettings `json:"backup,omitempty"`

	// Keys the Android client keeps in the same file; the desktop app
	// ignored unknown keys and so does this layer.
	//
	// The network/power switches (wifi_only, lowest_on_cellular,
	// no_backup_on_power_save) are nil when the settings file predates them,
	// which reads as on: a profile opened by an old build keeps the
	// restrictive behaviour.
	WifiOnly            *bool    `json:"wifi_only,omitempty"`
	LowestOnCellular    *bool    `json:"lowest_on_cellular,omitempty"`
	NoBackupOnPowerSave *bool    `json:"no_backup_on_power_save,omitempty"`
	GalleryAuto         *bool    `json:"gallery_auto,omitempty"`
	GalleryAlbums       []string `json:"gallery_albums,omitempty"`
	GalleryEncrypt      *bool    `json:"gallery_encrypt,omitempty"`

	// The Kotlin/Compose Android client's own settings live in the same
	// file; the Flutter frontend ignores keys it does not know. Missing
	// keys read as that client's defaults (see the *OrDefault helpers).
	//
	// Theme is written lower-case: system / light / dark.
	Theme              string `json:"theme,omitempty"`
	LauncherIcon       string `json:"launcher_icon,omitempty"`
	NotificationAsked  bool   `json:"notification_asked,omitempty"`
	IgnoredVersionCode int    `json:"ignored_version_code,omitempty"`
	// AutoCheckUpdates: nil means yes, the Kotlin client's default.
	AutoCheckUpdates *bool `json:"auto_check_updates,omitempty"`

	// extra holds top-level keys this struct does not know, so a save writes
	// them back unchanged: an older or newer client's keys in the same
	// profile are never lost to a Go settings update.
	extra map[string]json.RawMessage
}

// TuneRecord is the last measurement of download speeds.
type TuneRecord struct {
	VIP    int          `json:"vip"`
	Result *tune.Result `json:"result"`
}

// BackupSettings is the automatic folder backup's settings. The passphrase
// is not here: it lives in backup-key.enc.
type BackupSettings struct {
	Auto        bool   `json:"auto,omitempty"`
	Dest        string `json:"dest,omitempty"`
	Interval    int    `json:"interval,omitempty"`
	Encrypt     bool   `json:"encrypt,omitempty"`
	EncryptMode string `json:"encrypt_mode,omitempty"`
	Sign        bool   `json:"sign,omitempty"`
	// Parallel is how many files a backup run compares and uploads at once,
	// and Threads is how many connections one file's upload uses. They are
	// separate settings: 0 follows DefaultParallel / DefaultThreads, and both
	// are clamped to 1..16. They are the backup's own counts, independent of
	// the manual transfer settings (Parallel/Upload) above.
	Parallel int             `json:"parallel,omitempty"`
	Threads  int             `json:"threads,omitempty"`
	Folders  []backup.Folder `json:"folders,omitempty"`
	// AlbumEncrypt is the Flutter frontend's per-album choice for 相册备份,
	// keyed by MediaStore bucket id as text. A missing id follows Encrypt (the
	// page's 加密备份 switch), so settings written before this field keep
	// encrypting every selected album; an explicit false makes that one album
	// a regular upload. The setting lives here rather than in a separate file
	// so it survives restarts and is shared with the album run it describes.
	AlbumEncrypt map[string]bool `json:"album_encrypt,omitempty"`
	// AlbumDest is the Flutter frontend's per-album upload path for 相册备份,
	// keyed by MediaStore bucket id as text: the album's files land at
	// "<AlbumDest>/<album>/<relative path>" instead of under Dest. A missing
	// id follows Dest, so the map survives a settings round-trip for the
	// 更改 dialog that writes it; the run itself receives the path in each
	// backup.Folder's Dest.
	AlbumDest map[string]string `json:"album_dest,omitempty"`

	// The Kotlin/Compose Android client's backup settings. The existing
	// Flutter keys keep their meaning: Auto is the folder auto-backup switch
	// both UIs edit (the Kotlin client calls it autoFolder), Dest is 备份到,
	// Interval is 备份间隔, Encrypt is the folder encryption switch, and
	// AlbumEncrypt/AlbumDest are Flutter's per-album overrides.
	//
	// AutoAlbum: nil means yes, the Kotlin default. The Go core's own timer
	// only schedules folder runs; Android's WorkManager schedules albums.
	AutoAlbum *bool `json:"auto_album,omitempty"`
	// SelectedAlbums are the MediaStore bucket ids chosen for album backup.
	SelectedAlbums IDList `json:"selected_albums,omitempty"`
	// AlbumDestDefault is the Kotlin client's parent directory for album
	// backup; empty keeps the legacy <dest>/相册 layout.
	AlbumDestDefault string `json:"album_dest_default,omitempty"`
	// AlbumEncryptDefault is the Kotlin client's album encryption switch.
	// nil follows Encrypt, which is what settings written by the Flutter
	// frontend mean (it encrypts an album whenever 加密备份 is on).
	AlbumEncryptDefault *bool `json:"album_encrypt_default,omitempty"`
	// SafFolders are the Android SAF trees in the Kotlin client's 文件夹备份
	// list. The Go core cannot read content:// trees, but keeping the list
	// lets the profile round-trip; a nil pointer (key absent) means a profile
	// written before the Kotlin client kept one there, while an explicit
	// empty list means it has no trees. Encrypt overrides Encrypt for one
	// tree, like backup.Folder.Encrypt does for a Flutter folder.
	SafFolders *[]SafFolder `json:"saf_folders,omitempty"`
	// EncryptedFolders/EncryptedAlbums are the Kotlin client's per-item
	// encryption scopes: absent means everything configured, an explicit
	// empty list means nothing, any other list means exactly the items it
	// names. A pointer is what tells absent from empty.
	EncryptedFolders *[]string `json:"encrypted_folders,omitempty"`
	EncryptedAlbums  *IDList   `json:"encrypted_albums,omitempty"`

	// extra holds keys of the backup object this struct does not know.
	extra map[string]json.RawMessage
}

// SafFolder is one Android SAF tree from the Kotlin client's folder backup
// list. URI is the persisted tree URI (or, for a folder carried over from a
// Flutter profile, the staged local path); Name is what the UI shows and Dest
// is the netdisk parent directory (empty follows the global dest). Encrypt is
// a per-tree override, nil following the global switch, and DeleteRemoved
// asks for the netdisk copies of locally deleted files to be deleted too.
type SafFolder struct {
	URI     string `json:"uri"`
	Name    string `json:"name,omitempty"`
	Dest    string `json:"dest,omitempty"`
	Encrypt *bool  `json:"encrypt,omitempty"`
	// DeleteRemoved mirrors backup.Folder.DeleteRemoved, so the folder list
	// round-trips; the run itself receives the flag in backup.Folder.
	DeleteRemoved bool `json:"delete_removed,omitempty"`
}

// IDList is a list of numeric ids (MediaStore album bucket ids). The Kotlin
// client writes JSON numbers; numeric strings are accepted too so a document
// keyed by text ids still loads. It always marshals as numbers.
type IDList []int64

// UnmarshalJSON accepts numbers and numeric strings, skipping entries that
// are neither rather than failing the whole settings document.
func (l *IDList) UnmarshalJSON(data []byte) error {
	var raw []json.RawMessage
	if err := json.Unmarshal(data, &raw); err != nil {
		*l = nil
		return nil
	}
	ids := make(IDList, 0, len(raw))
	for _, item := range raw {
		text := strings.TrimSpace(string(item))
		if text == "" || text == "null" {
			continue
		}
		if n, err := strconv.ParseInt(text, 10, 64); err == nil {
			ids = append(ids, n)
			continue
		}
		if unquoted, err := strconv.Unquote(text); err == nil {
			if n, err := strconv.ParseInt(strings.TrimSpace(unquoted), 10, 64); err == nil {
				ids = append(ids, n)
			}
		}
	}
	*l = ids
	return nil
}

// MarshalJSON writes the ids as a JSON array of numbers (never strings).
func (l IDList) MarshalJSON() ([]byte, error) {
	if l == nil {
		return []byte("null"), nil
	}
	return json.Marshal([]int64(l))
}

// JSON key sets are read from the struct tags so a new field can never be
// mistaken for an unknown key.
var (
	settingsJSONKeys = jsonKeysOf(reflect.TypeOf(Settings{}))
	backupJSONKeys   = jsonKeysOf(reflect.TypeOf(BackupSettings{}))
)

// jsonKeysOf is the set of JSON names a struct's fields claim.
func jsonKeysOf(t reflect.Type) map[string]bool {
	keys := make(map[string]bool, t.NumField())
	for i := 0; i < t.NumField(); i++ {
		name, _, _ := strings.Cut(t.Field(i).Tag.Get("json"), ",")
		if name == "" || name == "-" {
			continue
		}
		keys[name] = true
	}
	return keys
}

// The values settings.Theme writes; missing or unknown reads as system.
const (
	ThemeSystem = "system"
	ThemeLight  = "light"
	ThemeDark   = "dark"
)

// normalizeTheme lower-cases a theme name (the Kotlin client writes
// system/light/dark) and keeps an unknown value lower-cased for forward
// compatibility instead of silently dropping it.
func normalizeTheme(theme string) string {
	return strings.ToLower(strings.TrimSpace(theme))
}

// UnmarshalJSON decodes the known fields, normalises Theme and keeps every
// unknown top-level key in extra so a save can write it back.
func (s *Settings) UnmarshalJSON(data []byte) error {
	type plain Settings
	var p plain
	if err := json.Unmarshal(data, &p); err != nil {
		return err
	}
	*s = Settings(p)
	s.Theme = normalizeTheme(s.Theme)
	s.extra = nil
	var raw map[string]json.RawMessage
	if err := json.Unmarshal(data, &raw); err != nil {
		return err
	}
	for key, value := range raw {
		if settingsJSONKeys[key] {
			continue
		}
		if s.extra == nil {
			s.extra = make(map[string]json.RawMessage)
		}
		s.extra[key] = value
	}
	return nil
}

// MarshalJSON writes the known fields plus the unknown keys loaded earlier,
// with Theme lower-cased.
func (s Settings) MarshalJSON() ([]byte, error) {
	type plain Settings
	encoded, err := json.Marshal(plain(s))
	if err != nil {
		return nil, err
	}
	var obj map[string]json.RawMessage
	if err := json.Unmarshal(encoded, &obj); err != nil {
		return nil, err
	}
	for key, value := range s.extra {
		if _, known := obj[key]; !known {
			obj[key] = value
		}
	}
	if theme := normalizeTheme(s.Theme); theme != "" {
		obj["theme"], _ = json.Marshal(theme)
	}
	return json.Marshal(obj)
}

// UnmarshalJSON decodes the known backup fields and keeps unknown keys in
// extra, the way Settings does at the top level.
func (b *BackupSettings) UnmarshalJSON(data []byte) error {
	type plain BackupSettings
	var p plain
	if err := json.Unmarshal(data, &p); err != nil {
		return err
	}
	*b = BackupSettings(p)
	b.extra = nil
	var raw map[string]json.RawMessage
	if err := json.Unmarshal(data, &raw); err != nil {
		return err
	}
	for key, value := range raw {
		if backupJSONKeys[key] {
			continue
		}
		if b.extra == nil {
			b.extra = make(map[string]json.RawMessage)
		}
		b.extra[key] = value
	}
	return nil
}

// MarshalJSON writes the known backup fields plus the unknown keys loaded
// earlier.
func (b BackupSettings) MarshalJSON() ([]byte, error) {
	type plain BackupSettings
	encoded, err := json.Marshal(plain(b))
	if err != nil {
		return nil, err
	}
	if len(b.extra) == 0 {
		return encoded, nil
	}
	var obj map[string]json.RawMessage
	if err := json.Unmarshal(encoded, &obj); err != nil {
		return nil, err
	}
	for key, value := range b.extra {
		if _, known := obj[key]; !known {
			obj[key] = value
		}
	}
	return json.Marshal(obj)
}

// How an encrypted run encrypts; "" on an older settings file reads as the
// passphrase-only mode.
const (
	BackupModePassphrase = "passphrase"
	BackupModeKeys       = "keys"
	BackupModeBoth       = "both"
)

// DefaultBackupDest is the netdisk folder backups go to when none was
// chosen.
const DefaultBackupDest = "/备份"

// Defaults of the transfer settings, the same values app/settings.go used.
const (
	DefaultThreads   = 4
	DefaultParallel  = 2
	DefaultUpload    = 4
	DefaultPreviewMB = 50
)

// settingsFile is where the JSON lives under the data directory.
const settingsFile = "settings.json"

// LoadSettings reads the settings file; a missing or corrupt file is the
// zero Settings, as the desktop app read it.
func LoadSettings(dataDir string) Settings {
	var s Settings
	if dataDir == "" {
		return s
	}
	data, err := os.ReadFile(filepath.Join(dataDir, settingsFile))
	if err != nil {
		return s
	}
	_ = json.Unmarshal(data, &s)
	return s
}

// Save writes the settings to the data directory atomically, 0600 like the
// desktop app's file.
func (s Settings) Save(dataDir string) error {
	if dataDir == "" {
		return errors.New("service: no data directory")
	}
	if err := os.MkdirAll(dataDir, 0o700); err != nil {
		return err
	}
	data, err := json.MarshalIndent(s, "", "  ")
	if err != nil {
		return err
	}
	tmp := filepath.Join(dataDir, settingsFile+".tmp")
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, filepath.Join(dataDir, settingsFile))
}

// ThreadsOrDefault is the connections a download uses.
func (s Settings) ThreadsOrDefault() int {
	if s.Threads <= 0 {
		return DefaultThreads
	}
	return s.Threads
}

// ParallelOrDefault is how many transfers run at once.
func (s Settings) ParallelOrDefault() int {
	if s.Parallel <= 0 {
		return DefaultParallel
	}
	return s.Parallel
}

// ParallelDownloadOrDefault is how many downloads run at once: its own
// setting, else the shared Parallel, else the default.
func (s Settings) ParallelDownloadOrDefault() int {
	if s.ParallelDownload > 0 {
		return s.ParallelDownload
	}
	return s.ParallelOrDefault()
}

// ParallelUploadOrDefault is how many uploads run at once, with the same
// fallback chain.
func (s Settings) ParallelUploadOrDefault() int {
	if s.ParallelUpload > 0 {
		return s.ParallelUpload
	}
	return s.ParallelOrDefault()
}

// UploadOrDefault is the connections an upload uses.
func (s Settings) UploadOrDefault() int {
	if s.Upload <= 0 {
		return DefaultUpload
	}
	return s.Upload
}

// BackupParallelOrDefault is how many files a backup run compares and uploads
// at once: backup.parallel, clamped to 1..backup.MaxParallel, and
// DefaultParallel when unset or invalid. It is the backup's own setting and
// does not follow the manual transfer counts.
func (s Settings) BackupParallelOrDefault() int {
	return backupCountOrDefault(s.Backup.Parallel, DefaultParallel, backup.MaxParallel)
}

// BackupThreadsOrDefault is how many connections one file's backup upload
// uses: backup.threads, clamped to 1..backup.MaxThreads, and DefaultThreads
// when unset or invalid. It is separate from BackupParallelOrDefault, which
// decides how many files run at once.
func (s Settings) BackupThreadsOrDefault() int {
	return backupCountOrDefault(s.Backup.Threads, DefaultThreads, backup.MaxThreads)
}

// backupCountOrDefault clamps one of the backup's counts: unset or negative
// reads as def, anything over max is capped.
func backupCountOrDefault(v, def, max int) int {
	switch {
	case v <= 0:
		return def
	case v > max:
		return max
	default:
		return v
	}
}

// PreviewMBOrDefault bounds the text and pictures previewed in memory.
func (s Settings) PreviewMBOrDefault() int {
	if s.PreviewMB <= 0 {
		return DefaultPreviewMB
	}
	return s.PreviewMB
}

// boolOr reads a *bool setting whose missing value means yes, the way the
// desktop app read its own *bool settings.
func boolOr(v *bool, def bool) bool {
	if v == nil {
		return def
	}
	return *v
}

// WifiOnlyOrDefault says whether automatic backups run only on an unmetered
// network: mobile data skips them, by hand they still run. Missing reads as
// yes.
func (s Settings) WifiOnlyOrDefault() bool { return boolOr(s.WifiOnly, true) }

// LowestOnCellularOrDefault says whether a video opened on mobile data starts
// at the lowest quality instead of 原画. Missing reads as yes.
func (s Settings) LowestOnCellularOrDefault() bool { return boolOr(s.LowestOnCellular, true) }

// NoBackupOnPowerSaveOrDefault says whether automatic backups are skipped
// while the device is in the system's power saving mode. Missing reads as
// yes.
func (s Settings) NoBackupOnPowerSaveOrDefault() bool {
	return boolOr(s.NoBackupOnPowerSave, true)
}

// DownloadDirOrDefault is where downloads go when the user named none.
func (s Settings) DownloadDirOrDefault() string {
	if d := strings.TrimSpace(s.DownloadDir); d != "" {
		return d
	}
	if home, err := os.UserHomeDir(); err == nil {
		return filepath.Join(home, "Downloads")
	}
	return "."
}

// BackupDest is the netdisk destination, an absolute path.
func (s Settings) BackupDest() string {
	d := strings.TrimSpace(s.Backup.Dest)
	if d == "" {
		return DefaultBackupDest
	}
	if !strings.HasPrefix(d, "/") {
		d = "/" + d
	}
	return d
}

// BackupFolderDest is where folder i is mirrored into: its own directory
// when it has one, else the shared destination.
func (s Settings) BackupFolderDest(i int) string {
	if i < 0 || i >= len(s.Backup.Folders) {
		return s.BackupDest()
	}
	d := strings.TrimSpace(s.Backup.Folders[i].Dest)
	if d == "" {
		return s.BackupDest()
	}
	if !strings.HasPrefix(d, "/") {
		d = "/" + d
	}
	return d
}

// BackupConfiguredEncryptMode is the mode the user chose, whether or not
// encryption is on; "" reads as passphrase-only.
func (s Settings) BackupConfiguredEncryptMode() string {
	switch s.Backup.EncryptMode {
	case BackupModeKeys, BackupModeBoth:
		return s.Backup.EncryptMode
	default:
		return BackupModePassphrase
	}
}

// BackupEncryptMode is how runs encrypt now, "" for none.
func (s Settings) BackupEncryptMode() string {
	if !s.Backup.Encrypt {
		return ""
	}
	return s.BackupConfiguredEncryptMode()
}

// AutoCheckUpdatesOrDefault says whether the Kotlin client checks the update
// feed once after signing in. Missing reads as yes.
func (s Settings) AutoCheckUpdatesOrDefault() bool { return boolOr(s.AutoCheckUpdates, true) }

// ThemeOrDefault is the theme the Kotlin client draws: missing or unknown
// reads as system.
func (s Settings) ThemeOrDefault() string {
	switch normalizeTheme(s.Theme) {
	case ThemeLight:
		return ThemeLight
	case ThemeDark:
		return ThemeDark
	default:
		return ThemeSystem
	}
}

// AutoAlbumOrDefault says whether the Kotlin client may back albums up
// automatically. Missing reads as yes.
func (b BackupSettings) AutoAlbumOrDefault() bool { return boolOr(b.AutoAlbum, true) }

// AlbumEncryptDefaultOrDefault is the Kotlin client's album encryption
// switch. Missing follows Encrypt, which is what a Flutter profile means: it
// encrypts an album whenever 加密备份 is on.
func (b BackupSettings) AlbumEncryptDefaultOrDefault() bool {
	if b.AlbumEncryptDefault == nil {
		return b.Encrypt
	}
	return *b.AlbumEncryptDefault
}

// SafFolderList returns the Kotlin client's SAF trees. nil means the profile
// has no saf_folders key at all (a Flutter profile, or one written before
// the Kotlin client kept the list), as opposed to an explicit empty list.
func (b BackupSettings) SafFolderList() []SafFolder {
	if b.SafFolders == nil {
		return nil
	}
	return *b.SafFolders
}

// BackupIntervals are the 间隔 choices, in minutes; 0 is only by hand.
var BackupIntervals = []int{0, 15, 30, 60, 360, 1440}

// BackupIntervalLabels name them for the UI.
var BackupIntervalLabels = []string{"仅手动", "15 分钟", "30 分钟", "1 小时", "6 小时", "24 小时"}
