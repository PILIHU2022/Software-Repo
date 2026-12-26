package service

import (
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"log"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/backup"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/pgp"
)

// Files the backup engine and its keys live in, in the data directory.
const (
	backupStateName      = "backup-state.json"
	backupTempPrefix     = ".backup-state-"
	backupKeyFile        = "backup-key.enc"
	backupKeyFallback    = "backup-key.key"
	backupKeyName        = "backup-key"
	backupRecipientsFile = "backup-recipients.asc"
	backupSignerFile     = "backup-signer.asc"
	// backupKeysPlaceholder stands in for the passphrase of a run that
	// encrypts to recipient keys only; the EncryptStream ignores it.
	backupKeysPlaceholder = "recipient-keys"
	// backupFirstDelay is how long after launch the first automatic run
	// waits, as the desktop app waited.
	backupFirstDelay = 4 * time.Second
)

// errNoBackupPass says no passphrase is saved.
var errNoBackupPass = errors.New("backup: no saved passphrase")

// backupSecret is what backup-key.enc holds.
type backupSecret struct {
	Passphrase       string `json:"passphrase"`
	SignerPassphrase string `json:"signer_passphrase,omitempty"`
}

// backupState is the 备份 page's state and the run under way.
type backupState struct {
	mu      sync.Mutex
	running bool
	// paused marks a run the user paused: its context was canceled, so the
	// goroutine ends with context.Canceled, and the flag is the user's until
	// a run starts again. Resuming starts a fresh run, which skips what the
	// stopped one already uploaded (the engine's state remembers it).
	paused   bool
	cancelFn context.CancelFunc
	// ctrl is the per-file control of the run under way — the 暂停 and 取消上传
	// buttons beside one file of the list — and nil when no run is going on.
	ctrl *backup.Control
	// done is closed by the goroutine of the run under way once it has
	// written everything the run leaves behind. A paused run may still be
	// winding down when the user resumes, and the two runs must not walk
	// the engine's state at once, so a resume waits for it.
	done     chan struct{}
	progress backup.Progress
	// phase, phaseNote and phaseAt are what the run is doing, how it is said
	// in words and when that phase began: the page shows the phase with how
	// long it has lasted, so that a run stuck reading the netdisk or hashing
	// files says so instead of sitting on a still file count. The file-level
	// phases "skip", "fail", "pause" and "cancel" change no phase: they only
	// say how one file ended.
	phase      string
	phaseNote  string
	phaseAt    time.Time
	lastPub    time.Time
	inflight   backupInFlight
	loaded     bool
	keysLoaded bool
	st         *backup.State
	lastRun    time.Time
	uploaded   int
	skipped    int
	failed     int
	bytes      int64
	// planned is how many files the run's walk found once it finished, and
	// canceled how many files the user dropped from the run: the status reads
	// its plan and remaining count from them.
	planned         int
	canceled        int
	errs            []string
	lastErr         string
	conflictCount   int
	conflictSkipped int

	pass    string
	passSet bool

	recipients []pgp.Key
	recRaw     string
	signer     pgp.Key
	signerPass string

	// The run's conflict question: the files it found, the channel the
	// answer goes back on, and a counter so a stale answer is ignored.
	conflicts []backup.Conflict
	answer    chan []backup.Action
	runID     uint64

	// runFolders is the folder list an explicit run was started with
	// (StartBackup/StartBackupBackground passed a list instead of nil), kept
	// in memory so ResumeBackup carries the paused run on over the same
	// folders. A nil list means the run uses the configured settings, which
	// ResumeBackup reads as before.
	runFolders []backup.Folder

	scheduler *time.Timer
	nextRun   time.Time
}

// backupStateFile is what backup-state.json holds: the engine's state plus
// what the page says about the last run, the same layout the desktop app
// wrote.
type backupStateFile struct {
	backup.State
	LastRun         time.Time                 `json:"last_run,omitempty"`
	Uploaded        int                       `json:"uploaded,omitempty"`
	Skipped         int                       `json:"skipped,omitempty"`
	Failed          int                       `json:"failed,omitempty"`
	Bytes           int64                     `json:"bytes,omitempty"`
	LastError       string                    `json:"last_error,omitempty"`
	Errors          []string                  `json:"errors,omitempty"`
	Folders         map[string]backupFolderAt `json:"folders,omitempty"`
	Conflicts       int                       `json:"conflicts,omitempty"`
	ConflictSkipped int                       `json:"conflict_skipped,omitempty"`
}

// backupFolderAt is what the state file keeps of one local folder.
type backupFolderAt struct {
	Files int       `json:"files"`
	At    time.Time `json:"at"`
}

// backupClient adapts the netdisk client to the engine's Client.
type backupClient struct {
	c        *baidu.Client
	parallel int
}

// List returns the entries of a netdisk directory.
func (b backupClient) List(ctx context.Context, dir string) ([]backup.RemoteFile, error) {
	files, err := b.c.List(ctx, dir, baidu.Order{By: "name"})
	if err != nil {
		return nil, err
	}
	out := make([]backup.RemoteFile, 0, len(files))
	for _, f := range files {
		out = append(out, backup.RemoteFile{
			Name: f.Name, Size: f.Size, MD5: f.MD5, IsDir: f.IsDir,
			CTime: f.Ctime, MTime: f.Mtime,
		})
	}
	return out, nil
}

// Mkdir makes one netdisk directory.
func (b backupClient) Mkdir(ctx context.Context, dir string) error {
	return b.c.Mkdir(ctx, dir)
}

// Upload sends a local file to a netdisk path, overwriting it.
func (b backupClient) Upload(ctx context.Context, local, remote string, progress func(done, total int64)) error {
	return b.c.Upload(ctx, local, remote, b.parallel, progress, nil, nil)
}

// backupDir is where backups keep what outlasts the app; "" writes nothing
// (the fake netdisk keeps no files on disk).
func (s *Service) backupDir() string {
	if s.cfg.Fake {
		return ""
	}
	return s.cfg.DataDir
}

// backupStatePath is where the state file goes, "" for nowhere.
func (s *Service) backupStatePath() string {
	if d := s.backupDir(); d != "" {
		return filepath.Join(d, backupStateName)
	}
	return ""
}

// BackupProgress is the run's latest report.
type BackupProgress struct {
	Folder    string `json:"folder,omitempty"`
	File      string `json:"file,omitempty"`
	Remote    string `json:"remote,omitempty"`
	Done      int64  `json:"done"`
	Total     int64  `json:"total"`
	Files     int    `json:"files"`
	Uploaded  int    `json:"uploaded"`
	Skipped   int    `json:"skipped"`
	Failed    int    `json:"failed"`
	Encrypted bool   `json:"encrypted"`
	// Phase is what the run is doing ("index", "scan", "hash", "upload",
	// "compare" or "wait"), and Note says it in words, for the 备份 page.
	Phase string `json:"phase,omitempty"`
	Note  string `json:"note,omitempty"`
}

// BackupKey is one key the backup can use.
type BackupKey struct {
	ID    string `json:"id"`
	Name  string `json:"name,omitempty"`
	Email string `json:"email,omitempty"`
	// Fingerprint is the full upper-case hex fingerprint. The Android client
	// shows its last 8 characters and offers the whole value for copying; the
	// Flutter client ignores this extra field.
	Fingerprint string `json:"fingerprint,omitempty"`
}

// BackupStatus is what the 备份 page draws.
type BackupStatus struct {
	Running bool `json:"running"`
	// Paused says the last run was paused and 继续 can carry it on: the
	// files it already uploaded are not sent again.
	Paused   bool           `json:"paused"`
	Progress BackupProgress `json:"progress"`
	Files    []BackupFile   `json:"files,omitempty"`
	// Phase, Note and PhaseSeconds are what the run is doing right now, said
	// in words, and how long it has been at it: a run that reads the netdisk,
	// hashes a big folder or waits for an answer otherwise looks stuck.
	Phase        string `json:"phase,omitempty"`
	Note         string `json:"note,omitempty"`
	PhaseSeconds int    `json:"phaseSeconds"`
	LastRun      string `json:"lastRun,omitempty"`
	Uploaded     int    `json:"uploaded"`
	Skipped      int    `json:"skipped"`
	Failed       int    `json:"failed"`
	// Bytes is how many local bytes the last run uploaded (the plaintext size,
	// not the encrypted copy), for the transfer history.
	Bytes int64 `json:"bytes"`
	// Plan is how many files the run's walk found, 0 until the walk has
	// finished; Remaining is how many of them the run has not finished yet, a
	// paused file counting as still to come and a canceled one as done. The 传输
	// page shows it as 剩余 N 项.
	Plan      int      `json:"plan"`
	Remaining int      `json:"remaining"`
	LastError string   `json:"lastError,omitempty"`
	Errors    []string `json:"errors,omitempty"`
	Conflicts int      `json:"conflicts,omitempty"`
	NextRun   string   `json:"nextRun,omitempty"`
	// AutoBlocked says why automatic runs are being skipped right now:
	// "mobile" (metered network and wifi_only on) or "power-save" (power
	// saving mode and no_backup_on_power_save on). "" means they may run, or
	// that no automatic run is configured at all. Manual downloads never
	// consult it.
	AutoBlocked string `json:"autoBlocked,omitempty"`
	// State sums what the engine has recorded, for the page's summary.
	Entries int `json:"entries"`
	// Keys the encrypted runs may use.
	PassSet    bool        `json:"passSet"`
	Recipients []BackupKey `json:"recipients"`
	Signer     *BackupKey  `json:"signer,omitempty"`
}

// BackupStatus returns the page's state, loading the state file and the
// keys once.
func (s *Service) BackupStatus() BackupStatus {
	// Why automatic runs are skipped comes from the settings and the network
	// state, not from the run: it is read before b.mu so no lock ordering
	// with mu has to be reasoned about here.
	set := s.Settings()
	blocked := ""
	if set.Backup.Auto && set.Backup.Interval > 0 {
		blocked = s.autoBackupBlocked(set)
	}
	b := &s.backup
	b.mu.Lock()
	s.loadBackupStateLocked()
	s.loadBackupKeysLocked()
	out := BackupStatus{
		Running:      b.running,
		Paused:       b.paused,
		Progress:     progressDTO(b.progress),
		Files:        b.inflight.snapshot(time.Now()),
		Phase:        b.phase,
		Note:         b.phaseNote,
		PhaseSeconds: b.phaseSeconds(time.Now()),
		LastRun:      timestamp(b.lastRun),
		Uploaded:     b.uploaded,
		Skipped:      b.skipped,
		Failed:       b.failed,
		Bytes:        b.bytes,
		LastError:    b.lastErr,
		Errors:       append([]string(nil), b.errs...),
		Conflicts:    b.conflictCount,
		AutoBlocked:  blocked,
		PassSet:      b.passSet,
		Recipients:   keyInfos(b.recipients),
	}
	// The plan is what the run's walk found, and what is left of it is everything
	// the plan counted that the run has not finished: a file it uploaded, skipped
	// or failed is done, a canceled one is done for this run, and a paused one is
	// still to come, so it counts as remaining.
	uploaded, skipped, failed := b.progress.Uploaded, b.progress.Skipped, b.progress.Failed
	if !b.running {
		uploaded, skipped, failed = b.uploaded, b.skipped, b.failed
	}
	out.Plan = b.planned
	out.Remaining = remainingBackupFiles(out.Plan, uploaded, skipped, failed, b.canceled)
	if b.st != nil {
		out.Entries = len(b.st.Entries)
	}
	if !b.nextRun.IsZero() {
		out.NextRun = timestamp(b.nextRun)
	}
	if b.signer != nil {
		k := keyInfo(b.signer)
		out.Signer = &k
	}
	b.mu.Unlock()
	return out
}

// progressDTO converts a report.
func progressDTO(p backup.Progress) BackupProgress {
	return BackupProgress{
		Folder: p.Folder, File: p.File, Remote: p.Remote, Done: p.Done, Total: p.Total,
		Files: p.Files, Uploaded: p.Uploaded, Skipped: p.Skipped, Failed: p.Failed, Encrypted: p.Encrypted,
		Phase: p.Phase, Note: p.Note,
	}
}

// remainingBackupFiles is how many files of a run's plan it has not finished:
// what the plan counted, less the files it uploaded, skipped, failed or
// canceled. The count never goes below zero (nothing is left of an empty plan,
// and the counters of a run caught by its own end can only overshoot a little).
func remainingBackupFiles(plan, uploaded, skipped, failed, canceled int) int {
	if plan <= 0 {
		return 0
	}
	left := plan - uploaded - skipped - failed - canceled
	if left < 0 {
		return 0
	}
	return left
}

// keyInfos converts keys for the UI.
func keyInfos(keys []pgp.Key) []BackupKey {
	out := make([]BackupKey, 0, len(keys))
	for _, k := range keys {
		out = append(out, keyInfo(k))
	}
	return out
}

// keyInfo names one key.
func keyInfo(k pgp.Key) BackupKey {
	return BackupKey{
		ID:          shortKeyID(k.PrimaryKey.KeyId),
		Fingerprint: strings.ToUpper(hex.EncodeToString(k.PrimaryKey.Fingerprint[:])),
		Name:        pgp.KeyName(k),
		Email:       pgp.KeyEmail(k),
	}
}

// shortKeyID formats the last 8 hex digits of a key's ID.
func shortKeyID(id uint64) string {
	return fmt.Sprintf("%08X", id&0xFFFFFFFF)
}

// loadBackupStateLocked reads backup-state.json once.
func (s *Service) loadBackupStateLocked() {
	b := &s.backup
	if b.loaded {
		return
	}
	b.loaded = true
	b.st = backup.NewState()
	p := s.backupStatePath()
	if p == "" {
		return
	}
	data, err := os.ReadFile(p)
	if err != nil {
		return
	}
	var f backupStateFile
	if err := json.Unmarshal(data, &f); err != nil {
		return
	}
	if f.State.Version == backup.StateVersion {
		st := backup.NewState()
		if f.State.Entries != nil {
			st.Entries = f.State.Entries
		}
		if f.State.RemoteMD5 != nil {
			st.RemoteMD5 = f.State.RemoteMD5
		}
		if f.State.Decisions != nil {
			st.Decisions = f.State.Decisions
		}
		b.st = st
	}
	b.lastRun = f.LastRun
	b.uploaded, b.skipped, b.failed = f.Uploaded, f.Skipped, f.Failed
	b.bytes = f.Bytes
	b.lastErr = f.LastError
	b.errs = f.Errors
	b.conflictCount = f.Conflicts
	b.conflictSkipped = f.ConflictSkipped
}

// saveBackupStateLocked writes backup-state.json atomically.
func (s *Service) saveBackupStateLocked() {
	p := s.backupStatePath()
	if p == "" || s.backup.st == nil {
		return
	}
	b := &s.backup
	f := backupStateFile{
		State:           *b.st,
		LastRun:         b.lastRun,
		Uploaded:        b.uploaded,
		Skipped:         b.skipped,
		Failed:          b.failed,
		Bytes:           b.bytes,
		LastError:       b.lastErr,
		Errors:          b.errs,
		Conflicts:       b.conflictCount,
		ConflictSkipped: b.conflictSkipped,
	}
	f.State.Version = backup.StateVersion
	data, err := json.MarshalIndent(f, "", "  ")
	if err != nil {
		return
	}
	tmp := filepath.Join(filepath.Dir(p), backupTempPrefix+fmt.Sprint(os.Getpid()))
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		log.Printf("service: save backup state: %v", err)
		return
	}
	if err := os.Rename(tmp, p); err != nil {
		log.Printf("service: save backup state: %v", err)
	}
}

// loadBackupKeysLocked reads the passphrase and the key files once.
func (s *Service) loadBackupKeysLocked() {
	b := &s.backup
	if b.keysLoaded {
		return
	}
	dir := s.backupDir()
	if dir == "" {
		return
	}
	b.keysLoaded = true
	if pass, err := readBackupPass(dir); err == nil {
		b.pass, b.passSet = pass, pass != ""
	}
	rec, raw := loadBackupRecipients(dir)
	b.recipients, b.recRaw = rec, raw
	b.signer = loadBackupSigner(dir)
	b.signerPass, _ = readBackupSignerPass(dir)
}

// StartBackup starts a run over folders (or the configured ones when empty)
// and returns once it is under way.
func (s *Service) StartBackup(folders []backup.Folder) error {
	return s.startBackup(folders, false, false)
}

// StartBackupBackground starts an automatic run over folders (or the
// configured ones when empty) for a platform scheduler such as Android's
// WorkManager. It first applies the same gate the Go core's own automatic
// timer uses (mobile data with 流量下不自动备份 on, or power saving with
// 省电下不自动备份 on): a blocked attempt starts nothing and returns the
// current status with AutoBlocked set. An allowed run asks nobody about
// conflicts — every conflict is skipped and nothing is remembered, so the
// next manual run still asks. The run shares the ordinary backup state, so
// pause, resume, cancel and the SSE events work the same.
func (s *Service) StartBackupBackground(folders []backup.Folder) (BackupStatus, error) {
	set := s.Settings()
	if reason := s.autoBackupBlocked(set); reason != "" {
		st := s.BackupStatus()
		if st.AutoBlocked == "" {
			// BackupStatus explains a block only while automatic backups are
			// configured; a background run is skipped either way, and the
			// caller still has to see why.
			st.AutoBlocked = reason
		}
		return st, nil
	}
	// A paused run stays paused: a platform scheduler must not silently
	// restart what the user paused. Nothing starts; the status says so.
	b := &s.backup
	b.mu.Lock()
	paused := b.paused
	b.mu.Unlock()
	if paused {
		return s.BackupStatus(), nil
	}
	if err := s.startBackup(folders, false, true); err != nil {
		return s.BackupStatus(), err
	}
	return s.BackupStatus(), nil
}

// ResumeBackup carries a paused run on: a fresh run over the configured
// folders, which the engine's state lets skip everything the stopped run
// already uploaded. Only the file in flight when the pause came is sent
// again.
func (s *Service) ResumeBackup() (BackupStatus, error) {
	if err := s.startBackup(nil, true, false); err != nil {
		return s.BackupStatus(), err
	}
	return s.BackupStatus(), nil
}

// PauseBackup stops the run under way without losing the pause: every file
// it already uploaded stays recorded, so ResumeBackup picks up from there.
// It is an error to pause when no run is going on.
func (s *Service) PauseBackup() (BackupStatus, error) {
	b := &s.backup
	b.mu.Lock()
	if !b.running {
		b.mu.Unlock()
		return s.BackupStatus(), errors.New("备份没有在运行")
	}
	cancel := b.cancelFn
	b.cancelFn = nil
	b.paused = true
	b.running = false
	b.ctrl = nil
	// Nothing of the stopped run is still on its way: what it was sending
	// goes again on 继续, and a conflict question it left open is dropped.
	b.inflight.reset()
	b.phase, b.phaseNote, b.phaseAt = "", "", time.Time{}
	b.conflicts = nil
	b.answer = nil
	// No automatic run is due while it stays paused.
	if b.scheduler != nil {
		b.scheduler.Stop()
		b.scheduler = nil
		b.nextRun = time.Time{}
	}
	b.mu.Unlock()
	if cancel != nil {
		cancel()
	}
	s.publish("backup", s.BackupStatus())
	return s.BackupStatus(), nil
}

// startBackup does the work of StartBackup, StartBackupBackground and
// ResumeBackup: resume says the call carries a paused run on, which makes a
// winding-down run be waited out and clears the pause flag; background says
// the run is automatic, so it resolves conflicts without asking the UI.
func (s *Service) startBackup(folders []backup.Folder, resume, background bool) error {
	c, err := s.client()
	if err != nil {
		return err
	}
	b := &s.backup
	// A paused run's goroutine may still be winding down after its context
	// was canceled. It is waited out before a new run starts: both walk the
	// engine's state, and the state file would be written twice at once.
	if resume {
		b.mu.Lock()
		running, prev := b.running, b.done
		b.mu.Unlock()
		if running {
			return errors.New("备份正在进行")
		}
		if prev != nil {
			<-prev
		}
	}
	b.mu.Lock()
	s.loadBackupStateLocked()
	s.loadBackupKeysLocked()
	if b.running {
		b.mu.Unlock()
		return errors.New("备份正在进行")
	}
	if b.paused && !resume {
		b.mu.Unlock()
		return errors.New("备份已暂停")
	}
	set := s.Settings()
	// Remember the folders a run was explicitly started with (the Android
	// client passes per-album and per-SAF-tree lists with their own dest and
	// encrypt flags). Resuming a paused run must walk the same folders, not
	// settings.Backup.Folders, which may be empty or describe other trees.
	// A run started without a list clears the memory and follows settings.
	explicit := len(folders) > 0
	if len(folders) == 0 {
		if resume {
			folders = b.runFolders
		}
	}
	if len(folders) == 0 {
		folders = set.Backup.Folders
	}
	if len(folders) == 0 {
		b.mu.Unlock()
		return errors.New("还没有选择要备份的文件夹")
	}
	if !resume {
		if explicit {
			b.runFolders = append([]backup.Folder(nil), folders...)
		} else {
			b.runFolders = nil
		}
	}
	if b.st == nil {
		b.st = backup.NewState()
	}
	mode := set.BackupConfiguredEncryptMode()
	// A folder may choose encryption for itself (the Flutter 相册备份 page
	// does, one album at a time), so the key requirements look at the
	// effective choice of every folder rather than only at the global switch.
	// A run with no encrypted folder touches no key and demands no passphrase.
	anyEncrypt := foldersNeedEncryption(set.Backup.Encrypt, folders)
	if anyEncrypt && b.pass == "" && (mode == BackupModePassphrase || mode == BackupModeBoth) {
		b.mu.Unlock()
		return errors.New("请先设置加密密码")
	}
	if anyEncrypt && (mode == BackupModeKeys || mode == BackupModeBoth) && len(b.recipients) == 0 {
		b.mu.Unlock()
		return errors.New("请先导入收件人公钥")
	}
	if anyEncrypt && set.Backup.Sign && b.signer == nil {
		b.mu.Unlock()
		return errors.New("请先导入签名私钥")
	}

	cfg := backup.Config{
		Dest:     set.BackupDest(),
		Folders:  append([]backup.Folder(nil), folders...),
		Encrypt:  set.Backup.Encrypt,
		Parallel: set.UploadOrDefault(),
	}
	pass := b.pass
	if mode == BackupModeKeys {
		pass = backupKeysPlaceholder
	}
	signOn := set.Backup.Sign
	if anyEncrypt && (mode == BackupModeKeys || mode == BackupModeBoth || signOn) {
		recipients := b.recipients
		signer := b.signer
		signerPass := b.signerPass
		streamPass := ""
		if mode != BackupModeKeys {
			streamPass = pass
		}
		cfg.EncryptStream = func(dst io.Writer, src io.Reader, _ string) error {
			return pgp.EncryptKeys(dst, src, streamPass, recipients, signer, signerPass)
		}
	}
	ctx, cancel := context.WithCancel(context.Background())
	b.running = true
	b.paused = false
	b.cancelFn = cancel
	b.ctrl = backup.NewControl()
	cfg.Control = b.ctrl
	done := make(chan struct{})
	b.done = done
	b.progress = backup.Progress{}
	b.inflight.reset()
	b.planned, b.canceled = 0, 0
	b.phase, b.phaseNote, b.phaseAt = "", "", time.Time{}
	b.runID++
	runID := b.runID
	if b.scheduler != nil {
		b.scheduler.Stop()
		b.scheduler = nil
		b.nextRun = time.Time{}
	}
	// The conflicts question belongs to this run.
	b.conflicts = nil
	b.answer = nil
	st := b.st
	b.mu.Unlock()

	s.publish("backup", s.BackupStatus())

	if !background {
		cfg.ResolveConflicts = func(ctx context.Context, cs []backup.Conflict) ([]backup.Action, error) {
			return s.askConflicts(ctx, runID, cs)
		}
	}

	cl := backupClient{c: c, parallel: cfg.Parallel}
	go func() {
		defer close(done)
		report := func(p backup.Progress) {
			now := time.Now()
			b.mu.Lock()
			b.progress = p
			if p.Planned > 0 {
				b.planned = p.Planned
			}
			b.canceled = p.Canceled
			b.notePhase(p, now)
			b.inflight.note(p, now)
			pub := time.Since(b.lastPub) > 150*time.Millisecond
			if pub {
				b.lastPub = now
			}
			b.mu.Unlock()
			if pub {
				s.publish("backup", s.BackupStatus())
			}
		}
		startSet := s.Settings()
		res, err := backup.Run(ctx, cl, cfg, st, pass, report)
		b.mu.Lock()
		paused := s.finishRunLocked(res, err)
		b.mu.Unlock()
		s.publish("backup", s.BackupStatus())
		switch {
		case errors.Is(err, context.Canceled):
			if paused {
				s.notice("done", "备份已暂停，已上传的文件不会重复")
			}
		case err != nil:
			s.notice("error", "备份失败："+err.Error())
		case res.Failed > 0:
			s.notice("warning", fmt.Sprintf("备份完成，%d 个文件失败", res.Failed))
		default:
			s.notice("done", fmt.Sprintf("备份完成：上传 %d，跳过 %d", res.Uploaded, res.Skipped))
		}
		// Arrange the next automatic run, if any.
		if !paused && startSet.Backup.Auto && startSet.Backup.Interval > 0 {
			s.scheduleBackup()
		}
	}()
	return nil
}

// finishRunLocked records what a run left behind and reports whether it was
// paused. The pause flag is the user's, set before the run's context was
// canceled, so the winding down never clears it: a paused run must still
// offer 继续 once its goroutine is gone. It runs with b.mu held.
func (s *Service) finishRunLocked(res backup.Result, err error) (paused bool) {
	b := &s.backup
	b.running = false
	b.cancelFn = nil
	b.ctrl = nil
	paused = b.paused
	b.lastRun = time.Now()
	b.uploaded, b.skipped, b.failed = res.Uploaded, res.Skipped, res.Failed
	b.bytes = res.Bytes
	b.canceled = res.Canceled
	b.conflictCount, b.conflictSkipped = res.Conflicts, res.ConflictSkipped
	b.errs = b.errs[:0]
	for _, fe := range res.Errors {
		b.errs = append(b.errs, fe.Error())
	}
	// A canceled run was stopped on purpose, by 停止 or by 暂停: neither is
	// the error the page reports.
	b.lastErr = ""
	if err != nil && !errors.Is(err, context.Canceled) {
		b.lastErr = err.Error()
	}
	b.conflicts = nil
	b.answer = nil
	// The files still moving are gone, and the ones that ended — skipped, failed,
	// canceled — stay for their usual window, so a canceled file of a run that
	// ended right after it is still on the page.
	b.inflight.finish()
	b.phase, b.phaseNote, b.phaseAt = "", "", time.Time{}
	s.saveBackupStateLocked()
	return paused
}

// foldersNeedEncryption says whether any folder of a run would actually be
// encrypted: a folder with its own choice uses it, one without follows the
// global backup switch. It decides whether the run needs the passphrase,
// recipient keys or signer at all, so a run of only regular albums neither
// loads nor demands them.
func foldersNeedEncryption(global bool, folders []backup.Folder) bool {
	for _, f := range folders {
		if f.Encrypt != nil {
			if *f.Encrypt {
				return true
			}
			continue
		}
		if global {
			return true
		}
	}
	return false
}

// askConflicts puts the run's conflicts to the UI and waits for its answer.
func (s *Service) askConflicts(ctx context.Context, runID uint64, cs []backup.Conflict) ([]backup.Action, error) {
	if len(cs) == 0 {
		return nil, nil
	}
	b := &s.backup
	ch := make(chan []backup.Action, 1)
	b.mu.Lock()
	if b.runID != runID || !b.running {
		b.mu.Unlock()
		return nil, errors.New("备份已停止")
	}
	b.conflicts = cs
	b.answer = ch
	dtos := make([]Conflict, 0, len(cs))
	for _, c := range cs {
		dtos = append(dtos, Conflict{
			Local: c.Local, Remote: c.Remote, Rel: c.Rel, Folder: c.Folder,
			LocalSize: c.LocalSize, RemoteSize: c.RemoteSize,
			LocalMod: now(c.LocalModTime), RemoteMod: now(c.RemoteModTime),
			LocalMD5: c.LocalMD5, RemoteMD5: c.RemoteMD5, Encrypted: c.Encrypted,
		})
	}
	b.mu.Unlock()
	s.publish("backup-conflicts", map[string]any{"runId": runID, "conflicts": dtos})
	select {
	case acts := <-ch:
		if len(acts) != len(cs) {
			return nil, errors.New("冲突选择数量不对")
		}
		return acts, nil
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

// Conflict is one file whose netdisk copy is not the app's last upload.
type Conflict struct {
	Folder     string `json:"folder"`
	Local      string `json:"local"`
	Rel        string `json:"rel"`
	Remote     string `json:"remote"`
	LocalSize  int64  `json:"localSize"`
	RemoteSize int64  `json:"remoteSize"`
	LocalMod   string `json:"localMod,omitempty"`
	RemoteMod  string `json:"remoteMod,omitempty"`
	// The two MD5s let the UI say when the copies are in fact identical: an
	// encrypted run's RemoteMD5 is the ciphertext's, so it cannot match the
	// plaintext's, and Encrypted tells the UI not to claim otherwise.
	LocalMD5  string `json:"localMd5,omitempty"`
	RemoteMD5 string `json:"remoteMd5,omitempty"`
	Encrypted bool   `json:"encrypted,omitempty"`
}

// ResolveBackupConflicts answers the run's conflict question. A decision of 0
// overwrites, 1 skips and remembers, and 2 skips without remembering (the
// answer a manual run gives when its UI cannot ask). Other values still skip
// and remember, matching the original two-value protocol.
func (s *Service) ResolveBackupConflicts(runID uint64, decisions []int) error {
	b := &s.backup
	b.mu.Lock()
	if b.runID != runID || b.answer == nil {
		b.mu.Unlock()
		return errors.New("这次备份已经没有在等待选择")
	}
	acts := make([]backup.Action, 0, len(decisions))
	for _, d := range decisions {
		switch d {
		case 0:
			acts = append(acts, backup.Overwrite)
		case 2:
			acts = append(acts, backup.SkipUnremembered)
		default:
			acts = append(acts, backup.Skip)
		}
	}
	ch := b.answer
	b.answer = nil
	b.mu.Unlock()
	select {
	case ch <- acts:
		return nil
	default:
		return errors.New("选择没有送出")
	}
}

// CancelBackup stops the run under way.
func (s *Service) CancelBackup() {
	b := &s.backup
	b.mu.Lock()
	cancel := b.cancelFn
	b.cancelFn = nil
	b.mu.Unlock()
	if cancel != nil {
		cancel()
	}
}

// fileControl is one of the per-file buttons beside a file of the backup list.
type fileControl int

// The per-file buttons: pause one file, resume it, or drop it from this run.
const (
	filePause fileControl = iota
	fileResume
	fileCancel
)

// PauseBackupFile holds one file of the run under way back, the 暂停 button
// beside it: its upload is stopped, or never starts, every other file keeps
// uploading, and the file stays in the list as 已暂停, counting as remaining,
// until it is resumed or canceled. It is an error when no run is going on, or
// when the run has no such file (it is over with it, or it was canceled).
func (s *Service) PauseBackupFile(remote string) (BackupStatus, error) {
	return s.backupFileControl(remote, filePause)
}

// ResumeBackupFile sends a paused file of the run under way again, the 继续
// button beside it. The backup client resumes no parts, so that file starts over
// from the beginning; everything the run uploaded before stays uploaded. It is
// an error when no run is going on, or when the file is not one the run has.
func (s *Service) ResumeBackupFile(remote string) (BackupStatus, error) {
	return s.backupFileControl(remote, fileResume)
}

// CancelBackupFile drops one file from the run under way, the 取消上传 button
// beside it: it is not uploaded and not counted as a failure, and it is left out
// of the engine's state, so the next run tries it again. The rest of the run
// goes on. It is an error when no run is going on, or when the run has no such
// file.
func (s *Service) CancelBackupFile(remote string) (BackupStatus, error) {
	return s.backupFileControl(remote, fileCancel)
}

// backupFileControl carries out one per-file button and answers with the status
// the page draws. The state the engine reports afterwards says the same, but the
// reply already carries it, so the list reacts at the click and not at the next
// report — a paused file sends nothing more, so its report may be long in coming.
func (s *Service) backupFileControl(remote string, action fileControl) (BackupStatus, error) {
	remote = strings.TrimSpace(remote)
	if remote == "" {
		return s.BackupStatus(), errors.New("请指定文件")
	}
	b := &s.backup
	b.mu.Lock()
	ctrl := b.ctrl
	if !b.running || ctrl == nil {
		b.mu.Unlock()
		return s.BackupStatus(), errors.New("备份没有在运行")
	}
	file, ok := b.inflight.file(remote)
	if !ok {
		b.mu.Unlock()
		return s.BackupStatus(), errors.New("这次备份里没有这个文件")
	}
	if err := fileActionAllowed(file.State, action); err != nil {
		b.mu.Unlock()
		return s.BackupStatus(), err
	}
	b.mu.Unlock()

	var err error
	switch action {
	case filePause:
		err = ctrl.Pause(remote)
	case fileResume:
		err = ctrl.Resume(remote)
	default:
		err = ctrl.Cancel(remote)
	}
	if err != nil {
		return s.BackupStatus(), err
	}
	b.mu.Lock()
	if b.inflight.apply(remote, action, time.Now()) {
		// The file is done for this run from now on: it is out of what remains.
		// The run's own report of the cancel carries the same count, so this only
		// makes the reply already right.
		b.canceled++
	}
	b.mu.Unlock()
	s.publish("backup", s.BackupStatus())
	return s.BackupStatus(), nil
}

// fileActionAllowed says whether a file in the given state can be paused,
// resumed or canceled: the files still moving and the paused ones can, the ones
// already over for this run cannot, and a canceled file is only canceled again.
func fileActionAllowed(state string, action fileControl) error {
	switch state {
	case backupFileSkipped, backupFileFailed:
		return errors.New("这个文件这次已经传完了")
	case backupFileCanceled:
		if action == fileCancel {
			return nil
		}
		return errors.New("这个文件已取消上传")
	}
	return nil
}

// cancel stops the run and any scheduled run, for sign-out and quit.
func (b *backupState) cancel() {
	b.mu.Lock()
	cancel := b.cancelFn
	b.cancelFn = nil
	b.ctrl = nil
	// Signing out or quitting gives up a paused run too: another account
	// must not inherit 继续 for a backup it never saw.
	b.paused = false
	if b.scheduler != nil {
		b.scheduler.Stop()
		b.scheduler = nil
		b.nextRun = time.Time{}
	}
	b.answer = nil
	b.mu.Unlock()
	if cancel != nil {
		cancel()
	}
}

// scheduleBackup arranges the next automatic run.
func (s *Service) scheduleBackup() {
	// A background core leaves automatic runs to the platform scheduler; its
	// own timer would run them a second time.
	if s.cfg.Background {
		return
	}
	set := s.Settings()
	if !set.Backup.Auto || set.Backup.Interval <= 0 {
		return
	}
	interval := time.Duration(set.Backup.Interval) * time.Minute
	b := &s.backup
	b.mu.Lock()
	if !b.loaded {
		s.loadBackupStateLocked()
	}
	delay := interval
	if b.lastRun.IsZero() || time.Since(b.lastRun) >= interval {
		delay = backupFirstDelay
	} else {
		delay = time.Until(b.lastRun.Add(interval))
	}
	b.mu.Unlock()
	s.scheduleBackupIn(delay)
}

// scheduleBackupIn arms the timer for one automatic attempt, a delay from
// now. A skipped attempt (mobile data, power saving) comes back through the
// same function with a whole interval, so it is not retried every few
// seconds while the phone stays on mobile data.
func (s *Service) scheduleBackupIn(delay time.Duration) {
	if s.cfg.Background {
		return
	}
	set := s.Settings()
	if !set.Backup.Auto || set.Backup.Interval <= 0 {
		return
	}
	b := &s.backup
	b.mu.Lock()
	if b.scheduler != nil {
		b.scheduler.Stop()
	}
	b.nextRun = time.Now().Add(delay)
	b.scheduler = time.AfterFunc(delay, s.runScheduledBackup)
	b.mu.Unlock()
}

// runScheduledBackup is what an armed timer does: start the run when the
// network and power state allow it, else tell the user why it was skipped and
// arrange the next attempt an interval from now.
func (s *Service) runScheduledBackup() {
	set := s.Settings()
	if !set.Backup.Auto || set.Backup.Interval <= 0 {
		return
	}
	if reason := s.autoBackupBlocked(set); reason != "" {
		s.notice("info", autoBlockedNotice(reason))
		s.scheduleBackupIn(time.Duration(set.Backup.Interval) * time.Minute)
		// The page's line about automatic backups being paused, and when the
		// next attempt is, come from the status.
		s.publish("backup", s.BackupStatus())
		return
	}
	if err := s.StartBackup(nil); err != nil {
		log.Printf("service: automatic backup: %v", err)
	}
}

// SetBackupPassphrase saves (or clears, when empty) the backup passphrase.
func (s *Service) SetBackupPassphrase(pass string) error {
	dir := s.backupDir()
	if dir == "" {
		return errors.New("假网盘不保存任何文件")
	}
	if err := writeBackupPass(dir, pass); err != nil {
		return err
	}
	s.backup.mu.Lock()
	s.backup.pass, s.backup.passSet = pass, pass != ""
	s.backup.mu.Unlock()
	return nil
}

// ImportBackupKey imports an armored public key (recipient) or private key
// (signer).
func (s *Service) ImportBackupKey(kind, data, passphrase string) error {
	dir := s.backupDir()
	if dir == "" {
		return errors.New("假网盘不保存任何文件")
	}
	data = strings.TrimSpace(data)
	switch kind {
	case "recipient":
		keys, _, err := recipientsFromArmored(data)
		if err != nil {
			return err
		}
		// The recipients file is the source of truth: read it back so an import
		// merges with what is persisted even when the in-memory key cache was
		// never loaded (for example right after a restart). Keys already present
		// are skipped, matching the old Kotlin client and the Android dialog,
		// which reports a duplicate instead of adding the same key twice.
		existing, _ := loadBackupRecipients(dir)
		seen := make(map[uint64]bool, len(existing)+len(keys))
		mergedKeys := make([]pgp.Key, 0, len(existing)+len(keys))
		blocks := make([]string, 0, len(existing)+len(keys))
		for _, k := range existing {
			if seen[k.PrimaryKey.KeyId] {
				continue
			}
			seen[k.PrimaryKey.KeyId] = true
			mergedKeys = append(mergedKeys, k)
			blocks = append(blocks, armoredPublicKey(k))
		}
		added := 0
		for _, k := range keys {
			if seen[k.PrimaryKey.KeyId] {
				continue
			}
			seen[k.PrimaryKey.KeyId] = true
			mergedKeys = append(mergedKeys, k)
			blocks = append(blocks, armoredPublicKey(k))
			added++
		}
		merged := strings.Join(blocks, "\n\n")
		if added == 0 && len(mergedKeys) == len(existing) {
			// Nothing new: leave the file alone but keep the in-memory cache in
			// step with what is persisted.
			b := &s.backup
			b.mu.Lock()
			b.recipients = mergedKeys
			b.recRaw = merged
			b.mu.Unlock()
			return nil
		}
		if err := os.WriteFile(filepath.Join(dir, backupRecipientsFile), []byte(merged), 0o600); err != nil {
			return err
		}
		b := &s.backup
		b.mu.Lock()
		b.recipients = mergedKeys
		b.recRaw = merged
		b.mu.Unlock()
		return nil
	case "signer":
		key, err := pgp.ReadPrivateKey(strings.NewReader(data), passphrase)
		if err != nil {
			return fmt.Errorf("无法读取私钥：%w", err)
		}
		if err := os.WriteFile(filepath.Join(dir, backupSignerFile), []byte(data+"\n"), 0o600); err != nil {
			return err
		}
		if err := writeBackupSignerPass(dir, passphrase); err != nil {
			return err
		}
		b := &s.backup
		b.mu.Lock()
		b.signer, b.signerPass = key, passphrase
		b.mu.Unlock()
		return nil
	}
	return errors.New("未知的密钥类型")
}

// RemoveBackupKey removes one recipient by short key ID, or the signer
// when kind is "signer".
func (s *Service) RemoveBackupKey(kind, id string) error {
	dir := s.backupDir()
	if dir == "" {
		return errors.New("假网盘不保存任何文件")
	}
	b := &s.backup
	b.mu.Lock()
	defer b.mu.Unlock()
	switch kind {
	case "recipient":
		// Read the persisted file rather than trusting a cache that may not
		// have been loaded yet, so removing a key works right after a restart.
		existing, _ := loadBackupRecipients(dir)
		kept := make([]pgp.Key, 0, len(existing))
		for _, k := range existing {
			if shortKeyID(k.PrimaryKey.KeyId) != id {
				kept = append(kept, k)
			}
		}
		if len(kept) == len(existing) {
			return errors.New("没有这个收件人")
		}
		b.recipients = kept
		var blocks []string
		for _, k := range kept {
			blocks = append(blocks, armoredPublicKey(k))
		}
		b.recRaw = strings.Join(blocks, "\n\n")
		if err := os.WriteFile(filepath.Join(dir, backupRecipientsFile), []byte(b.recRaw), 0o600); err != nil {
			return err
		}
		return nil
	case "signer":
		b.signer, b.signerPass = nil, ""
		os.Remove(filepath.Join(dir, backupSignerFile))
		writeBackupSignerPass(dir, "")
		return nil
	}
	return errors.New("未知的密钥类型")
}

// GenerateBackupKeyPair makes a new key pair, imports the private half as
// the signer and returns the public half. It generates the default PQC (v6)
// profile; GenerateBackupKeyPairWithAlgorithm picks another profile.
func (s *Service) GenerateBackupKeyPair(name, email, passphrase string) (string, error) {
	return s.GenerateBackupKeyPairWithAlgorithm(name, email, passphrase, string(pgp.AlgorithmPQC))
}

// GenerateBackupKeyPairWithAlgorithm makes a new key pair with the chosen
// profile ("pqc", "rsa3072" or "ed25519"; empty means pqc), imports the
// private half as the signer and returns the public half.
func (s *Service) GenerateBackupKeyPairWithAlgorithm(name, email, passphrase, algorithm string) (string, error) {
	if strings.TrimSpace(name) == "" {
		return "", errors.New("请输入名字")
	}
	alg, err := pgp.ParseKeyAlgorithm(algorithm)
	if err != nil {
		return "", err
	}
	pub, priv, err := pgp.GenerateKeyPairWithAlgorithm(name, email, passphrase, string(alg))
	if err != nil {
		return "", err
	}
	if err := s.ImportBackupKey("signer", priv, passphrase); err != nil {
		return "", err
	}
	return pub, nil
}

// armoredPublicKey exports a key's public half, armored.
func armoredPublicKey(k pgp.Key) string {
	out, err := pgp.ArmorPublicKey(k)
	if err != nil {
		return ""
	}
	return out
}

// recipientsFromArmored parses every armored public key block of text.
func recipientsFromArmored(text string) ([]pgp.Key, string, error) {
	if strings.Contains(text, "-----BEGIN PGP PRIVATE KEY BLOCK-----") {
		return nil, "", errors.New("这是私钥：收件人需要公钥，请用 sq key export 或 gpg --armor --export 导出后再添加")
	}
	keys, err := pgp.ReadPublicKeys(strings.NewReader(text))
	if err != nil {
		return nil, "", fmt.Errorf("无法识别的密钥：%w", err)
	}
	if len(keys) == 0 {
		return nil, "", errors.New("没有找到 OpenPGP 公钥块")
	}
	var blocks []string
	seen := map[uint64]bool{}
	kept := make([]pgp.Key, 0, len(keys))
	for _, k := range keys {
		if k.PrivateKey != nil {
			return nil, "", errors.New("这是私钥：收件人需要公钥")
		}
		if seen[k.PrimaryKey.KeyId] {
			continue
		}
		seen[k.PrimaryKey.KeyId] = true
		kept = append(kept, k)
		blocks = append(blocks, armoredPublicKey(k))
	}
	return kept, strings.Join(blocks, "\n\n"), nil
}

// loadBackupRecipients reads the recipients file.
func loadBackupRecipients(dir string) ([]pgp.Key, string) {
	data, err := os.ReadFile(filepath.Join(dir, backupRecipientsFile))
	if err != nil {
		return nil, ""
	}
	keys, raw, err := recipientsFromArmored(string(data))
	if err != nil {
		return nil, ""
	}
	return keys, raw
}

// loadBackupSigner reads the signer's private key and unlocks it with the
// saved signer passphrase. ImportBackupKey stores the armored key as the user
// supplied it, which is usually passphrase-protected; loading it with "" would
// make the signer disappear after a restart even though both files are there.
func loadBackupSigner(dir string) pgp.Key {
	data, err := os.ReadFile(filepath.Join(dir, backupSignerFile))
	if err != nil {
		return nil
	}
	pass, _ := readBackupSignerPass(dir)
	key, err := pgp.ReadPrivateKey(strings.NewReader(string(data)), pass)
	if err != nil {
		return nil
	}
	return key
}

// readBackupSecret decrypts the sealed secret file.
func readBackupSecret(dir string) (backupSecret, error) {
	data, err := os.ReadFile(filepath.Join(dir, backupKeyFile))
	if errors.Is(err, fs.ErrNotExist) {
		return backupSecret{}, errNoBackupPass
	}
	if err != nil {
		return backupSecret{}, err
	}
	key, err := backupKey(dir, false)
	if err != nil {
		return backupSecret{}, err
	}
	plain, err := openSealed(key, data)
	if err != nil {
		return backupSecret{}, err
	}
	var sec backupSecret
	if err := json.Unmarshal(plain, &sec); err != nil {
		return backupSecret{}, err
	}
	return sec, nil
}

// readBackupPass returns the saved passphrase.
func readBackupPass(dir string) (string, error) {
	sec, err := readBackupSecret(dir)
	return sec.Passphrase, err
}

// readBackupSignerPass returns the saved signer passphrase.
func readBackupSignerPass(dir string) (string, error) {
	sec, err := readBackupSecret(dir)
	return sec.SignerPassphrase, err
}

// writeBackupPass seals the passphrase, keeping the signer's beside it.
func writeBackupPass(dir, pass string) error {
	sec, err := readBackupSecret(dir)
	if err != nil {
		sec = backupSecret{}
	}
	sec.Passphrase = pass
	return writeBackupSecret(dir, sec)
}

// writeBackupSignerPass seals the signer passphrase, keeping the backup
// passphrase beside it.
func writeBackupSignerPass(dir, pass string) error {
	sec, err := readBackupSecret(dir)
	if err != nil {
		sec = backupSecret{}
	}
	sec.SignerPassphrase = pass
	return writeBackupSecret(dir, sec)
}

// writeBackupSecret seals sec into backup-key.enc, 0600.
func writeBackupSecret(dir string, sec backupSecret) error {
	key, err := backupKey(dir, true)
	if err != nil {
		return err
	}
	plain, err := json.Marshal(sec)
	if err != nil {
		return err
	}
	sealed, err := sealSecret(key, plain)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	p := filepath.Join(dir, backupKeyFile)
	tmp := p + ".tmp"
	if err := os.WriteFile(tmp, sealed, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, p)
}

// backupKey returns the key the secret is sealed with, making one when
// create is set.
func backupKey(dir string, create bool) ([]byte, error) {
	p := filepath.Join(dir, backupKeyFallback)
	k, err := os.ReadFile(p)
	if err == nil && len(k) == 32 {
		return k, nil
	}
	if !create {
		return nil, errNoBackupPass
	}
	k = make([]byte, 32)
	rand.Read(k)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	return k, os.WriteFile(p, k, 0o600)
}

// sealSecret encrypts plain with key, bound to backup-key.enc.
func sealSecret(key, plain []byte) ([]byte, error) {
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	nonce := make([]byte, gcm.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return nil, err
	}
	return gcm.Seal(nonce, nonce, plain, []byte(backupKeyFile)), nil
}

// openSealed decrypts what sealSecret sealed.
func openSealed(key, sealed []byte) ([]byte, error) {
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	if len(sealed) < gcm.NonceSize() {
		return nil, errors.New("备份密码文件太短")
	}
	return gcm.Open(nil, sealed[:gcm.NonceSize()], sealed[gcm.NonceSize():], []byte(backupKeyFile))
}

// backupFolderDirs lists the local folders the backup mirrors, for the
// summary the page shows.
func backupFolderDirs(folders []backup.Folder) []string {
	out := make([]string, 0, len(folders))
	for _, f := range folders {
		out = append(out, f.Local)
	}
	return out
}

// backupRemotePath joins a destination and a folder's relative path, for
// the UI's preview of where files land.
func backupRemotePath(dest, remote string) string {
	if strings.TrimSpace(remote) == "" {
		return dest
	}
	return path.Join(dest, remote)
}

// BackupFile is one file the run is uploading right now. The 传输 page lists
// these beside the queue: the backup's own uploads never enter the transfer
// manager, so without them only manual uploads would show up while a backup
// is sending several files at once.
type BackupFile struct {
	Folder    string  `json:"folder,omitempty"`
	File      string  `json:"file,omitempty"`
	Remote    string  `json:"remote"`
	Done      int64   `json:"done"`
	Total     int64   `json:"total"`
	Speed     float64 `json:"speed,omitempty"`
	Encrypted bool    `json:"encrypted,omitempty"`
	// State is what the file is doing: "hashing", "uploading", "skipped",
	// "failed", "paused" or "canceled"; Note says it in words, with the reason
	// for a failure. A paused file is still part of the run and counts as
	// remaining; a canceled one was dropped from this run and stays in the list
	// for the usual finished-file window.
	State string `json:"state,omitempty"`
	Note  string `json:"note,omitempty"`
}

// The states a BackupFile may be in, as the 传输 page draws them.
const (
	backupFileHashing   = "hashing"
	backupFileUploading = "uploading"
	backupFileSkipped   = "skipped"
	backupFileFailed    = "failed"
	backupFilePaused    = "paused"
	backupFileCanceled  = "canceled"
)

// inflightFile is the bookkeeping behind one BackupFile.
type inflightFile struct {
	bf   BackupFile
	at   time.Time // when Done last moved, for the speed
	seen time.Time // when the file was last reported at all
	// ended is when the file finished as skipped or failed: it stays in the
	// list for a while after that, so that the page has time to show it.
	ended time.Time
}

// inflightStaleAfter is how long a file that finished as skipped or failed
// stays in the list: long enough for the 传输 page to show it, short enough
// that it does not pile up.
const inflightStaleAfter = 60 * time.Second

// inflightActiveStaleAfter drops a file still in progress that nothing has
// reported for this long: an upload abandoned without a report would
// otherwise linger. The window is wide enough for a slow connection to chew
// through one 4 MB part.
const inflightActiveStaleAfter = 90 * time.Second

// The phases a run reports as its own: the file-level "skip" and "fail" say
// how one file ended, not what the run is doing.
func runPhase(phase string) bool {
	switch phase {
	case "index", "scan", "hash", "upload", "compare", "wait":
		return true
	}
	return false
}

// notePhase records what the run is doing and when that phase began, so that
// the status can say how long it has lasted. The phases that describe a
// single file do not move it: a skipped file found while hashing must not
// restart the clock on the hash phase.
func (b *backupState) notePhase(p backup.Progress, now time.Time) {
	if !runPhase(p.Phase) || p.Phase == b.phase {
		return
	}
	b.phase, b.phaseNote, b.phaseAt = p.Phase, p.Note, now
}

// phaseSeconds is how long the run has been in its phase, 0 when it has none.
func (b *backupState) phaseSeconds(now time.Time) int {
	if b.phase == "" || b.phaseAt.IsZero() {
		return 0
	}
	return int(now.Sub(b.phaseAt).Seconds())
}

// backupInFlight keeps the files a run is sending now, by netdisk path.
type backupInFlight struct{ files map[string]*inflightFile }

// reset forgets everything, for a run's start and end.
func (f *backupInFlight) reset() { f.files = nil }

// note folds one progress report in. A report whose Done reached Total means
// that file is uploaded, so it leaves the list at once; one that says the file
// was skipped or failed stays for inflightStaleAfter, so the page can show it.
func (f *backupInFlight) note(p backup.Progress, now time.Time) {
	state, note, ended := backupFileState(p)
	if p.Remote == "" {
		return
	}
	if p.Total <= 0 && !ended {
		return // no file (the walk reports the run), or an empty one
	}
	if f.files == nil {
		f.files = map[string]*inflightFile{}
	}
	rec := f.files[p.Remote]
	if rec == nil {
		rec = &inflightFile{bf: BackupFile{Folder: p.Folder, File: p.File, Remote: p.Remote}, at: now}
		f.files[p.Remote] = rec
	}
	if dt := now.Sub(rec.at).Seconds(); dt >= 0.2 && p.Done > rec.bf.Done {
		inst := float64(p.Done-rec.bf.Done) / dt
		if rec.bf.Speed <= 0 {
			rec.bf.Speed = inst
		} else {
			rec.bf.Speed = 0.5*rec.bf.Speed + 0.5*inst
		}
		rec.at = now
	}
	rec.seen = now
	rec.bf.Done, rec.bf.Total, rec.bf.Encrypted = p.Done, p.Total, p.Encrypted
	if rec.bf.File == "" {
		rec.bf.File = p.File
	}
	if rec.bf.Folder == "" {
		rec.bf.Folder = p.Folder
	}
	rec.bf.State, rec.bf.Note = state, note
	if ended {
		rec.ended = now
		return
	}
	rec.ended = time.Time{}
	if state == backupFilePaused {
		// A paused file sends nothing, so nothing reports it again: it stays in
		// the list however long the pause lasts (the snapshot keeps it), and the
		// end of the run takes it away like any other file still moving.
		return
	}
	if p.Done >= p.Total {
		delete(f.files, p.Remote)
	}
}

// file returns the row of one file, if the run has one.
func (f *backupInFlight) file(remote string) (BackupFile, bool) {
	rec := f.files[remote]
	if rec == nil {
		return BackupFile{}, false
	}
	return rec.bf, true
}

// apply sets what one of the per-file buttons did to a file, so that the reply
// to the button press already shows it instead of waiting for the run's own
// report — a paused file may never report again. It answers whether this call
// counted the file as canceled, which it does only if the run had not reported
// the cancel already.
func (f *backupInFlight) apply(remote string, action fileControl, now time.Time) (canceled bool) {
	rec := f.files[remote]
	if rec == nil {
		return false
	}
	switch action {
	case filePause:
		rec.bf.State, rec.bf.Note = backupFilePaused, "已暂停"
		rec.ended = time.Time{}
	case fileResume:
		if rec.bf.State != backupFilePaused {
			// Not paused any more (a second click on a slow connection, say):
			// the file is already going on, so there is nothing to reset.
			break
		}
		// Resuming starts that file over, so the bytes of the stopped upload are
		// gone: the row shows the file queued again rather than at the old
		// position.
		rec.bf.Done, rec.bf.Speed = 0, 0
		rec.bf.State, rec.bf.Note = backupFileUploading, "正在上传"
		rec.ended = time.Time{}
	default:
		canceled = rec.bf.State != backupFileCanceled
		rec.bf.State, rec.bf.Note = backupFileCanceled, "已取消上传"
		rec.ended = now
	}
	rec.at, rec.seen = now, now
	return canceled
}

// finish ends the list for a run that is over: the files still moving go, and
// the ones that ended — skipped, failed, canceled — stay for their usual window,
// so a canceled file of a run that ended right after it is still on the page.
func (f *backupInFlight) finish() {
	for key, rec := range f.files {
		if rec.ended.IsZero() {
			delete(f.files, key)
		}
	}
}

// backupFileState maps a report's phase to the state the page draws and the
// note it shows. ended says the file is over for this run.
func backupFileState(p backup.Progress) (state, note string, ended bool) {
	switch p.Phase {
	case "hash":
		return backupFileHashing, firstNote(p.Note, "正在算本机 MD5"), false
	case "skip":
		return backupFileSkipped, firstNote(p.Note, "已跳过"), true
	case "fail":
		note := firstNote(p.Note, "失败")
		if p.Err != "" {
			note += "：" + p.Err
		}
		return backupFileFailed, note, true
	case "pause":
		// A paused file is still part of the run: it stays in the list until it
		// is resumed or canceled, however long that is.
		return backupFilePaused, firstNote(p.Note, "已暂停"), false
	case "cancel":
		return backupFileCanceled, firstNote(p.Note, "已取消上传"), true
	default:
		// "upload", and a client that sends no phase at all: a file with
		// bytes moving is uploading.
		return backupFileUploading, firstNote(p.Note, "正在上传"), false
	}
}

// firstNote is the report's note, or what to say when it has none.
func firstNote(note, fallback string) string {
	if note != "" {
		return note
	}
	return fallback
}

// snapshot lists the files of the run: the ones still moving first, by
// netdisk path, then the ones that ended (skipped or failed), the most recent
// first. Stale entries are dropped on the way.
func (f *backupInFlight) snapshot(now time.Time) []BackupFile {
	if len(f.files) == 0 {
		return nil
	}
	recs := make([]*inflightFile, 0, len(f.files))
	for key, rec := range f.files {
		switch {
		case rec.ended.IsZero() && rec.bf.State == backupFilePaused:
			// A paused file is reported once and then stays quiet for as long as
			// the pause lasts, so the stale window does not apply to it: it is
			// still part of the run.
		case rec.ended.IsZero() && now.Sub(rec.seen) > inflightActiveStaleAfter:
			delete(f.files, key)
			continue
		case !rec.ended.IsZero() && now.Sub(rec.ended) > inflightStaleAfter:
			delete(f.files, key)
			continue
		}
		recs = append(recs, rec)
	}
	sort.Slice(recs, func(i, j int) bool {
		ri, rj := recs[i], recs[j]
		if ri.ended.IsZero() != rj.ended.IsZero() {
			return ri.ended.IsZero()
		}
		if ri.ended.IsZero() {
			return ri.bf.Remote < rj.bf.Remote
		}
		if !ri.ended.Equal(rj.ended) {
			return ri.ended.After(rj.ended)
		}
		return ri.bf.Remote < rj.bf.Remote
	})
	out := make([]BackupFile, len(recs))
	for i, rec := range recs {
		out[i] = rec.bf
	}
	return out
}
