// Package backup mirrors local folders into a netdisk destination. It uploads
// only what changed since the last run, optionally encrypting every file on the
// way, creates the netdisk folders as they are needed, uploads several files at
// once, reports progress as it goes, and stops when its context is canceled.
// It never deletes anything locally. Netdisk files are removed only for a
// folder with Folder.DeleteRemoved, when their local file is gone and the
// netdisk copy is still the one this app uploaded.
//
// A netdisk copy that is not the one this app last uploaded (another device
// put it there) is not replaced silently: the run collects those conflicts and
// asks the caller once, before uploading anything (Config.ResolveConflicts).
// The caller's skips are remembered in the State, so they are not asked about
// again until one side changes; SkipUnremembered is the exception, for a run
// whose UI cannot ask and must not silently suppress the next question.
package backup

import (
	"context"
	"crypto/md5"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
)

// Defaults of a run.
const (
	// DefaultParallel is how many files are compared and uploaded at once when
	// Config.Parallel is zero or negative.
	DefaultParallel = 2
	// MaxParallel caps Config.Parallel.
	MaxParallel = 16
	// DefaultThreads is how many connections one file's upload uses when
	// Config.Threads is zero or negative.
	DefaultThreads = 4
	// MaxThreads caps Config.Threads.
	MaxThreads = 16
	// TempPrefix starts the name of the temporary files encrypted uploads are
	// staged in, under os.TempDir(). Each one also has a random suffix, so two
	// files in flight never share a name.
	TempPrefix = "baidunetgo-backup-"
)

// defaultExcludes are names never backed up, at any depth: version control and
// package data, caches, trash, and the lock and temporary files office
// programs leave beside a document. A name matching one of these is skipped
// even when Config.Exclude is set (which adds to them).
var defaultExcludes = []string{
	".git",
	"node_modules",
	".cache",
	".Trash",
	".DS_Store",
	"Thumbs.db",
}

// isTrashArtifact reports whether name is a recycled-media artifact rather
// than something the user meant to keep. Beyond the fixed ".Trash" name these
// are the platform trash families: Linux volume trash (".Trash-1000"), macOS
// ".trashes", and Android 11+'s ".trashed-<expiry>-<name>" files together with
// its ".mediaTrash" directory. The layout of the suffix differs by platform
// and Android version, so the whole family is skipped by prefix rather than by
// one exact spelling; a backup that walked into a trash directory would either
// upload deleted photos or fail on the provider's permission checks.
func isTrashArtifact(name string) bool {
	lower := strings.ToLower(name)
	return strings.HasPrefix(lower, ".trash") ||
		strings.HasPrefix(lower, ".mediatrash")
}

// DefaultExcludes returns the names skipped at any depth even when
// Config.Exclude is empty, so that a settings page can show them.
func DefaultExcludes() []string {
	return append([]string(nil), defaultExcludes...)
}

// RemoteFile is a file or directory of the netdisk, as the engine sees it.
type RemoteFile struct {
	Name string
	Size int64
	// MD5 is the netdisk's MD5 of the file's content, lowercase hex, empty when
	// the netdisk gives none. For an encrypted upload it is the MD5 of the
	// .gpg ciphertext, so the engine uses it to tell whether a file exists and,
	// for an unencrypted run, whether the content is the local file's.
	MD5 string
	// CTime and MTime are the netdisk's creation and modification times, in
	// Unix seconds, and zero when the netdisk gives none. The engine uses
	// MTime only to judge an encrypted copy that may be its own upload (see
	// runner.conflict), and passes both on to the caller in a Conflict.
	CTime int64
	MTime int64
	IsDir bool
}

// Client is the netdisk side the engine needs. The app adapts *baidu.Client to
// it (see the package's documentation).
type Client interface {
	// List returns the entries of the netdisk directory dir, a path like
	// "/备份". It may be called for a directory that does not exist yet, to
	// find out whether it does; an error then may be returned or an empty
	// listing.
	List(ctx context.Context, dir string) ([]RemoteFile, error)
	// Mkdir creates the one directory dir, whose parent exists.
	Mkdir(ctx context.Context, dir string) error
	// Upload sends the local file local to the full netdisk path remote,
	// overwriting what is there, and reports progress in bytes.
	Upload(ctx context.Context, local, remote string, progress func(done, total int64)) error
}

// Deleter is implemented by a Client that can remove netdisk files. A
// folder with DeleteRemoved needs it.
type Deleter interface {
	Delete(ctx context.Context, paths []string) error
}

// ResumableUploader is implemented by a Client that can go on with an upload
// an earlier run (or an earlier try in this run) stopped partway, instead of
// sending the whole file again. The engine uses it when the client has it and
// falls back to Client.Upload otherwise.
//
// from is nil for a fresh upload, or the checkpoint state of an upload of the
// very same file (same size and modification time, and the staging ciphertext
// included). note is told the state as the upload progresses, so the engine
// can save a checkpoint; it may be called from several goroutines at once, so
// an implementation must not call it while holding a lock the engine takes.
type ResumableUploader interface {
	UploadResumable(ctx context.Context, local, remote string, from *UploadState,
		progress func(done, total int64), note func(UploadState)) error
}

// Folder is one local directory to back up.
type Folder struct {
	Local  string `json:"local"`            // absolute local directory
	Remote string `json:"remote,omitempty"` // netdisk subfolder inside Dest; empty = base name of Local
	// Dest is this folder's own parent directory on the netdisk, which
	// overrides Config.Dest for the folder alone: the folder itself is
	// uploaded into it, so the files land at
	// "<Dest>/<Remote>/<relative path>". Empty means Config.Dest, so an
	// entry that never chose a directory follows the global one and a
	// changed destination carries it along.
	Dest string `json:"dest,omitempty"`
	// Encrypt overrides Config.Encrypt for this folder alone, so one run can
	// mix encrypted and plain folders (a chosen encrypted album next to a
	// regular one, say). nil follows Config.Encrypt.
	Encrypt *bool `json:"encrypt,omitempty"`
	// DeleteRemoved, when true, also deletes the netdisk copies of files that
	// were backed up from this folder and have since been deleted locally.
	DeleteRemoved bool `json:"delete_removed,omitempty"`
}

// Config is what a run backs up and how.
type Config struct {
	// Dest is the netdisk destination every folder without one of its own is
	// mirrored into, and each folder then lands at
	// "<Dest>/<folder name>/<relative path>". A Folder.Dest replaces it for
	// that folder only.
	Dest    string   `json:"dest"`
	Folders []Folder `json:"folders"` // the local folders to mirror
	// Encrypt makes every file of a folder without its own Folder.Encrypt be
	// encrypted before it is uploaded; the netdisk name then ends with
	// ".gpg". A folder's Encrypt overrides this either way.
	Encrypt bool `json:"encrypt"`
	// Exclude adds names skipped anywhere, on top of the default ones (see
	// defaultExcludes).
	Exclude []string `json:"exclude,omitempty"`
	// Parallel is how many files are compared (local MD5 against the state and
	// the fresh netdisk listing) and uploaded at once: 0 means DefaultParallel,
	// and values are clamped to 1..MaxParallel. It is separate from Threads,
	// which is about one file.
	Parallel int `json:"parallel,omitempty"`
	// Threads is how many connections a single file's upload uses: 0 means
	// DefaultThreads, and values are clamped to 1..MaxThreads. The caller's
	// Client adapter reads it when it is built (the service and the desktop app
	// pass it to their backupClient, which hands it to the netdisk's Upload);
	// it never decides how many files run at once.
	Threads int `json:"threads,omitempty"`
	// EncryptStream streams the symmetric encryption of src into dst; nil
	// means the internal/pgp package's Encrypt is used when it is wired in
	// (see the pgp bridge file in this package), else the run fails with a
	// clear error when Encrypt is set.
	EncryptStream func(dst io.Writer, src io.Reader, passphrase string) error `json:"-"`
	// ResolveConflicts is asked once per run, after the walk and before
	// anything is uploaded, what to do with the files whose netdisk target
	// holds a copy this app did not upload (see Conflict): it returns one
	// Overwrite or Skip per conflict, in the same order. A returned error (or
	// a wrong number of decisions) makes the run fail with it. nil means every
	// conflict is skipped, without remembering the skip, so a caller that
	// wires a resolver later is asked about them then.
	ResolveConflicts func(ctx context.Context, conflicts []Conflict) ([]Action, error) `json:"-"`
	// Control is the caller's hold on single files of this run: it may pause,
	// resume or cancel one file while the others keep uploading (see Control).
	// Make a fresh one per run with NewControl. nil means the caller cannot
	// stop a single file, and the run behaves as it always did.
	Control *Control `json:"-"`
	// OnCheckpoint, when set, is handed a deep copy of the state while the run
	// is in flight: about once a second when something changed, and once more
	// as the run ends, so that a caller that persists it (State.Save) keeps the
	// upload checkpoints and local MD5 cache of a long or interrupted run.
	// Calls are serialized; the snapshot is the caller's to keep and its own
	// copy to change. nil means the run persists no checkpoints by itself.
	OnCheckpoint func(*State) `json:"-"`
}

// Action is what the caller decided about one Conflict.
type Action int

// The answers Config.ResolveConflicts may give.
const (
	// Overwrite uploads the local file, replacing the netdisk copy.
	Overwrite Action = iota
	// Skip leaves the netdisk copy alone and uploads nothing for this file.
	// The decision is remembered in the State, so the same conflict is not
	// asked about again until the local file or the netdisk copy changes.
	Skip
	// SkipUnremembered leaves the netdisk copy alone for this run but does
	// not write a decision: the same conflict is asked about again next run.
	// It is what a manual run uses when the UI is not visible or does not
	// answer, so a hidden dialog can never permanently suppress a conflict.
	SkipUnremembered
)

// Conflict is one local file whose netdisk target holds a copy that is not the
// one this app last uploaded, so that replacing it would throw away what
// another device (or another person) put there. Both sides are described as
// the run sees them, so that the caller can show the user what would be lost.
type Conflict struct {
	Folder string // absolute local root of the folder being backed up
	Local  string // absolute local path of the file
	Rel    string // the file's path relative to Folder, "/"-separated
	Remote string // full netdisk path of the copy that is there

	LocalSize    int64     // the local file's size in bytes
	LocalModTime time.Time // the local file's modification time
	LocalCreated time.Time // the local file's creation time, zero when unknown
	LocalMD5     string    // lowercase hex MD5 of the local plaintext

	RemoteSize    int64     // the netdisk copy's size in bytes
	RemoteModTime time.Time // the netdisk copy's modification time, zero when unknown
	RemoteCreated time.Time // the netdisk copy's creation time, zero when unknown
	// RemoteMD5 is the netdisk's MD5 of the copy's content, empty when the
	// netdisk gives none.
	RemoteMD5 string
	// Encrypted says whether the run encrypts: the netdisk copy is then a
	// .gpg file and RemoteMD5 is the MD5 of its ciphertext.
	Encrypted bool
}

// FileError is one file or folder the run could not back up. Err is never nil.
// A failed file is not added to the state, so the next run tries it again.
type FileError struct {
	Local  string `json:"local"`
	Remote string `json:"remote,omitempty"`
	Err    error  `json:"-"`
}

// Error says what failed where.
func (e FileError) Error() string {
	if e.Remote != "" {
		return fmt.Sprintf("backup %s -> %s: %v", e.Local, e.Remote, e.Err)
	}
	return fmt.Sprintf("backup %s: %v", e.Local, e.Err)
}

// Unwrap is the error it wraps.
func (e FileError) Unwrap() error { return e.Err }

// Progress is one report of a run. It is called from worker goroutines as
// well as from the walk, so the app must make it safe for concurrent use (a
// mutex or a channel, and throttle it if it repaints).
type Progress struct {
	Folder string // absolute local root of the folder being backed up
	File   string // the file's path relative to Folder, "/"-separated
	Remote string // the file's full netdisk path
	// Done and Total are the bytes of the current file: Total is its size, and
	// Done the bytes of it the client has sent. Encrypted files are sent as
	// their (slightly larger) encrypted copy, so their Done grows to the
	// temporary file's size. A file's start is reported with Done 0, then its
	// bytes as the client sends them, and its end with Done equal to Total.
	Done  int64
	Total int64
	// Files is how many files the walk has found so far in the whole run;
	// Uploaded, Skipped and Failed count the files finished so far. The walk
	// only collects metadata: none of the finished counters move until the plan
	// below is known.
	Files     int
	Uploaded  int
	Skipped   int
	Failed    int
	Encrypted bool
	// Planned is how many files the run will process: 0 while the walk is still
	// collecting them, and the fixed size of the run from the moment the walk
	// ends. The caller counts its remaining files against it as the plan less
	// the finished files (uploaded + skipped + failed + canceled), so a
	// percentage derived from it starts at 0 and only ever grows. Paused and
	// Canceled count the files the user held back or dropped from this run (see
	// Control); a canceled file is not a failure, and a paused one is still to
	// come, so it is not among the finished files.
	Planned  int
	Paused   int
	Canceled int
	// Phase is what the run is doing: "index" (reading the netdisk's backup
	// folders), "scan" (walking the local folders), "hash" (computing a local
	// file's MD5), "upload", "compare" (conflicts found, the caller is about
	// to be asked) or "wait" (waiting for the caller's answer); for a single
	// file's report, "skip" and "fail" say how it ended, and "pause" and
	// "cancel" say the user stopped it (paused: still to come; canceled: out of
	// this run), so that the caller can list it too. Empty means a plain
	// report.
	Phase string
	// Note says in words what Phase says in a word, for the UI.
	Note string
	// Err is why a file failed, for a "fail" report.
	Err string
}

// The phases a run reports. The file-level ones, phaseSkip, phaseFail, phasePause
// and phaseCancel, say how one file ended rather than what the run is doing.
const (
	phaseIndex   = "index"
	phaseScan    = "scan"
	phaseHash    = "hash"
	phaseUpload  = "upload"
	phaseCompare = "compare"
	phaseWait    = "wait"
	phaseSkip    = "skip"
	phaseFail    = "fail"
	phasePause   = "pause"
	phaseCancel  = "cancel"
)

// The notes of the phases the user's per-file 暂停 and 取消上传 buttons report.
const (
	notePaused   = "已暂停"
	noteCanceled = "已取消上传"
)

// Result says what a run did.
type Result struct {
	Folders  int         // folders processed (configured entries reached)
	Uploaded int         // files sent
	Skipped  int         // files already backed up unchanged, and conflicts left alone
	Failed   int         // files that could not be backed up
	Deleted  int         // netdisk files removed because their local file was deleted
	Bytes    int64       // bytes of the uploaded files, as they are locally
	Errors   []FileError // what failed, in the order it failed
	// Conflicts is how many files the run found whose netdisk copy is not the
	// one it uploaded, the ones already decided in an earlier run included.
	Conflicts int
	// ConflictSkipped is how many of Conflicts were left alone: the skips the
	// caller chose this run, and the ones a remembered decision already covered.
	ConflictSkipped int
	// Canceled is how many files the user dropped from this run (see Control):
	// they are not failures, they are left out of the state, so the next run
	// tries them again.
	Canceled int
	// Paused is how many files were still paused when the run ended, which is
	// none unless the run was stopped or paused while files were held back.
	Paused int
}

// encryptFn is the signature of Config.EncryptStream.
type encryptFn func(dst io.Writer, src io.Reader, passphrase string) error

// pgpEncrypt is the internal/pgp fallback for a nil Config.EncryptStream. The
// pgp bridge file of this package sets it; it stays nil when internal/pgp is
// not part of the build.
var pgpEncrypt encryptFn

// Run mirrors cfg's folders into cfg.Dest, or into a folder's own Folder.Dest
// when it has one, sending only the files that changed since the last run
// recorded in st, which is updated as uploads succeed. When Encrypt is set,
// each file is encrypted into a staging file under os.TempDir() and uploaded
// with a ".gpg" suffix; the staging file is removed when the upload succeeds
// and kept when the upload is interrupted, so that the next run resumes it.
// A client implementing ResumableUploader resumes an unfinished upload from
// the checkpoint the last run left in st.Uploads; the local MD5 cache in
// st.LocalMD5 saves hashing unchanged files again. A staging file whose
// upload succeeded is removed; stale staging files older than a day are
// cleaned up when a run starts.
//
// The run has two phases: it walks every folder first, collecting the files to
// upload and the conflicts of what is already on the netdisk, then asks
// cfg.ResolveConflicts about all the conflicts at once, then makes the folders
// and uploads. Nothing is written to the netdisk before that answer, so a
// caller that cancels a dialog leaves both sides as they were. After the
// answer, the folders with DeleteRemoved remove the netdisk copies of locally
// deleted files whose cloud copy is still this app's upload, before uploading.
//
// A failure of one file does not abort the run: it is collected in Result and
// left out of the state, so the next run retries it. An error from
// cfg.ResolveConflicts (or a wrong number of decisions) does abort it.
// Cancellation by ctx stops promptly, keeps what was done, and returns ctx.Err()
// (context.Canceled), with the partial result.
//
// st is written from worker goroutines while Run is in flight: the caller must
// not touch it until Run returns, then save it (State.Save). A caller that
// wants durable checkpoints during a long run can pass cfg.OnCheckpoint
// instead, which receives snapshots to save.
func Run(ctx context.Context, cl Client, cfg Config, st *State, passphrase string, report func(Progress)) (Result, error) {
	if cl == nil {
		return Result{}, errors.New("backup: no client")
	}
	dest, err := cleanDest(cfg.Dest)
	if err != nil {
		return Result{}, err
	}
	if st == nil {
		st = NewState()
	}
	if st.Entries == nil {
		st.Entries = map[string]Entry{}
	}
	if st.Decisions == nil {
		st.Decisions = map[string]Decision{}
	}
	if st.Whitelist == nil {
		st.Whitelist = map[string]WhitelistEntry{}
	}
	if st.Uploads == nil {
		st.Uploads = map[string]UploadCheckpoint{}
	}
	if st.LocalMD5 == nil {
		st.LocalMD5 = map[string]LocalMD5Entry{}
	}
	anyEncrypt := false
	for _, f := range cfg.Folders {
		if cfg.encrypts(f) {
			anyEncrypt = true
			break
		}
	}
	enc := cfg.EncryptStream
	if anyEncrypt && enc == nil {
		enc = pgpEncrypt
	}
	if anyEncrypt && enc == nil {
		return Result{}, errors.New("backup: encryption requested but no EncryptStream and internal/pgp is not wired in")
	}
	if anyEncrypt && passphrase == "" {
		return Result{}, errors.New("backup: encryption needs a passphrase")
	}
	parallel := cfg.Parallel
	if parallel <= 0 {
		parallel = DefaultParallel
	}
	if parallel > MaxParallel {
		parallel = MaxParallel
	}

	r := &runner{
		cl:       cl,
		cfg:      cfg,
		dest:     dest,
		st:       st,
		pass:     passphrase,
		enc:      enc,
		report:   report,
		parallel: parallel,
		ctrl:     cfg.Control,
		excludes: excludeSet(cfg.Exclude),
		listings: map[string]map[string]bool{},
		made:     map[string]bool{},
		dirErr:   map[string]error{},
		listed:   map[string]bool{},
	}
	cleanupStaleStaging(time.Now())
	if cfg.OnCheckpoint != nil {
		stop := make(chan struct{})
		done := make(chan struct{})
		go r.checkpointLoop(stop, done)
		defer func() {
			close(stop)
			<-done
			r.flushCheckpoint(true)
		}()
	}
	return r.run(ctx)
}

// checkpointLoop hands the caller a snapshot of the state every second while
// the run goes on. It returns when stop is closed, and closes done so the run
// can wait for it before the final flush.
func (r *runner) checkpointLoop(stop <-chan struct{}, done chan<- struct{}) {
	defer close(done)
	t := time.NewTicker(time.Second)
	defer t.Stop()
	for {
		select {
		case <-stop:
			return
		case <-t.C:
			r.flushCheckpoint(false)
		}
	}
}

// flushCheckpoint gives cfg.OnCheckpoint a deep copy of the state when it
// changed since the last snapshot, or always when force is set. The copy is
// taken under the runner's lock and handed over under checkpointMu, without
// holding the runner's lock while the caller saves it.
func (r *runner) flushCheckpoint(force bool) {
	if r.cfg.OnCheckpoint == nil || r.st == nil {
		return
	}
	r.mu.Lock()
	if !force && !r.dirty {
		r.mu.Unlock()
		return
	}
	r.dirty = false
	snap := r.st.Clone()
	r.mu.Unlock()
	r.checkpointMu.Lock()
	defer r.checkpointMu.Unlock()
	r.cfg.OnCheckpoint(snap)
}

// cleanupStaleStaging removes staging files an interrupted encrypted upload
// left in os.TempDir() more than a day ago, and half-written temporary files
// of a re-encryption older than an hour. Anything newer may still be resumed
// by a run that is going on or about to start, so it is left alone. Errors
// are ignored: the cleanup is best effort.
func cleanupStaleStaging(now time.Time) {
	dir := os.TempDir()
	old := now.Add(-24 * time.Hour)
	if matches, err := filepath.Glob(filepath.Join(dir, TempPrefix+"*.gpg")); err == nil {
		for _, p := range matches {
			info, err := os.Stat(p)
			if err != nil || info.ModTime().After(old) {
				continue
			}
			os.Remove(p)
		}
	}
	old = now.Add(-time.Hour)
	if matches, err := filepath.Glob(filepath.Join(dir, TempPrefix+"*.part-*")); err == nil {
		for _, p := range matches {
			info, err := os.Stat(p)
			if err != nil || info.ModTime().After(old) {
				continue
			}
			os.Remove(p)
		}
	}
}

// stagingTag is the deterministic part of p's encrypted staging file name:
// the first 16 hex digits of the SHA-256 of the source path, the netdisk path
// and the source's size and modification time. A retry of the same file to the
// same name finds the staging an interrupted run left behind, while a changed
// file or destination never shares one.
func stagingTag(p pending) string {
	h := sha256.New()
	fmt.Fprintf(h, "%s\x00%s\x00%d\x00%d", p.local, p.remote, p.size, p.modNano)
	return hex.EncodeToString(h.Sum(nil))[:16]
}

// stagingPath is where p's encrypted staging file lives, in os.TempDir().
func stagingPath(p pending) string {
	return filepath.Join(os.TempDir(), TempPrefix+stagingTag(p)+".gpg")
}

// encrypts says whether f's files are encrypted: the folder's own choice when
// it has one, else the run's Config.Encrypt default.
func (cfg Config) encrypts(f Folder) bool {
	if f.Encrypt != nil {
		return *f.Encrypt
	}
	return cfg.Encrypt
}

// cleanDest normalizes the netdisk destination: an absolute path with no
// trailing slash.
func cleanDest(dest string) (string, error) {
	dest = strings.TrimSpace(dest)
	if dest == "" {
		return "", errors.New("backup: no destination")
	}
	if !strings.HasPrefix(dest, "/") {
		dest = "/" + dest
	}
	dest = path.Clean(dest)
	if dest == "/" {
		return "/", nil
	}
	return strings.TrimSuffix(dest, "/"), nil
}

// folderRemote is the netdisk subfolder a local directory is mirrored under,
// inside the destination the folder chose or the run's: the folder's own
// Remote when it has one, else the base name of its local path, cleaned so
// that no part of it can climb out of the destination.
//
// The whole local folder is uploaded into that destination directly — the
// subfolder is named after the folder, not a copy of its contents spread over
// the target — which is the layout every earlier build used and what the
// Android client shares.
func folderRemote(f Folder, abs string) (string, error) {
	remote := strings.Trim(strings.TrimSpace(f.Remote), "/")
	if remote == "" {
		remote = filepath.Base(abs)
	}
	remote = path.Clean(filepath.ToSlash(remote))
	switch {
	case remote == "" || remote == "." || remote == "/":
		return "", errors.New("backup: folder has no remote name")
	case strings.HasPrefix(remote, "../") || remote == "..":
		return "", errors.New("backup: folder's remote name climbs out of its destination")
	}
	return remote, nil
}

// excludeSet is the names skipped at any depth: the default ones plus extra.
func excludeSet(extra []string) map[string]bool {
	set := make(map[string]bool, len(defaultExcludes)+len(extra))
	for _, name := range defaultExcludes {
		set[name] = true
	}
	for _, name := range extra {
		if name = strings.TrimSpace(name); name != "" {
			set[name] = true
		}
	}
	return set
}

// excluded says whether a name is skipped: one of the excludes, or a "~$"
// temporary file of an office program.
func (r *runner) excluded(name string) bool {
	return r.excludes[name] || isTrashArtifact(name) || strings.HasPrefix(name, "~$")
}

// pending is one file the run may upload.
type pending struct {
	folder  string // absolute local root
	local   string // absolute local path
	rel     string // path relative to folder, "/"-separated
	remote  string // full netdisk path, ".gpg" suffix included when encrypting
	size    int64
	modNano int64
	md5     string // lowercase hex MD5 of the local plaintext, set before upload
	// encrypt says whether this file is uploaded as ciphertext under a
	// ".gpg" name; it is the folder's choice, not a run-wide one.
	encrypt bool
	// symlink marks a symbolic link: it is not followed and is skipped in the
	// compare phase, but it is counted in the plan so that the run reaches it.
	symlink bool
	// ask is the index of the file in the run's conflict list, or -1 when its
	// upload needs no decision. A conflict that is resolved to a skip is
	// dropped instead of uploaded (see runner.applyDecisions).
	ask  int
	drop bool
	// retry marks the copy of the file a manual retry uploads, so that the
	// cancel that stopped an earlier attempt cannot be counted twice.
	retry bool
}

// remoteMeta is what a fresh listing says of one file under the backup
// directories: its content MD5, size and times. MD5 is empty when the netdisk
// gave none, and the times are in Unix seconds, zero when it gave none.
type remoteMeta struct {
	md5   string
	size  int64
	ctime int64
	mtime int64
}

// runner is one run's state.
type runner struct {
	cl       Client
	cfg      Config
	dest     string
	st       *State
	pass     string
	enc      encryptFn
	report   func(Progress)
	parallel int
	// ctrl is the caller's per-file control, nil when the caller cannot stop a
	// single file.
	ctrl     *Control
	excludes map[string]bool
	// ctx is the run's own context, kept so that a file the user retries
	// uploads under the run's lifetime.
	ctx context.Context

	mu    sync.Mutex // guards st, res and the counters below
	res   Result
	files int // files the walk found so far, for Progress.Files
	// planned is files as it was when the walk finished, for Progress.Planned:
	// the fixed size of the run the caller counts remaining files against.
	planned int
	// held is the files the user paused, by netdisk path: they stay out of the
	// uploads until the user resumes or cancels them, in this same run.
	held map[string]pending
	// plans is what the run is uploading, folder by folder, as the walk found
	// it: a failed or canceled file is looked up here when the user retries it.
	// Guarded by mu.
	plans []folderPlan
	// failedRecords keeps what each netdisk path failed with, and
	// canceledCounts how often the user dropped it, so that a retry or a
	// cancel of a failed file can take the run's count back. Guarded by mu.
	failedRecords  map[string]*failedRecord
	canceledCounts map[string]int
	// retries is the files a manual retry is uploading right now, done says the
	// run is over, so that no retry can start into it, and retryWG lets Run wait
	// for the retries still uploading before it returns. Guarded by mu.
	retries map[string]bool
	done    bool
	retryWG sync.WaitGroup
	// dirty says the state gained something since the last checkpoint
	// snapshot; it is guarded by mu.
	dirty bool
	// checkpointMu serializes the OnCheckpoint calls, so that a caller that
	// saves each snapshot has no two writes in flight.
	checkpointMu sync.Mutex

	// The walk and the directory creation run in one goroutine, except for a
	// retried file, which makes its own directory on the retry's goroutine:
	// dirMu serializes the directory cache between them.
	dirMu    sync.Mutex
	listings map[string]map[string]bool // known entries of a listed parent
	made     map[string]bool            // netdisk directories the run knows exist
	dirErr   map[string]error           // directories whose creation failed
	// listed holds the netdisk directories whose listing this run got from the
	// netdisk rather than from the cache, so that a directory whose listing
	// failed is never judged for conflicts on what the cache remembers.
	listed map[string]bool

	// fresh is the netdisk backup directory's files, listed once at the start
	// of the run, keyed by full netdisk path. It is read-only after the build,
	// so the compare workers may read it without a lock.
	fresh map[string]remoteMeta

	// emitMu serializes the progress callbacks: a snapshot of the counters is
	// taken and reported while it is held, so reports reach the caller in the
	// order the counters grew and a percentage built from them can only stay
	// or grow, never go back when a slow worker reports late.
	emitMu sync.Mutex
}

// run walks and uploads every configured folder.
func (r *runner) run(ctx context.Context) (Result, error) {
	r.ctx = ctx
	if r.ctrl != nil {
		// The file buttons can act on a file no worker holds any more — trying
		// a failed or canceled one again, or dropping a failure — so the run
		// lends its control the two calls that carry those out.
		r.ctrl.setHandlers(r.retryFile, r.discardFailed)
		defer r.ctrl.setHandlers(nil, nil)
	}
	_, err := r.runFolders(ctx)
	// The run is over: no retry may start from here on, and the ones still
	// uploading are waited for, so that their outcome is part of the result
	// the caller gets and no goroutine outlives the run.
	r.mu.Lock()
	r.done = true
	r.mu.Unlock()
	r.retryWG.Wait()
	return r.result(), err
}

// runFolders is the walk and upload of run, without the per-file control's
// hooks and the wait for the retries still uploading.
func (r *runner) runFolders(ctx context.Context) (Result, error) {
	type job struct {
		local         string // absolute local root
		base          string // netdisk directory it mirrors into
		encrypt       bool   // whether this folder's files are encrypted
		deleteRemoved bool   // whether locally deleted files are deleted on the netdisk too
	}
	var jobs []job
	var bases []string
	for _, f := range r.cfg.Folders {
		local := strings.TrimSpace(f.Local)
		if local == "" {
			r.addError(FileError{Err: errors.New("backup: folder has no local path")})
			continue
		}
		abs, err := filepath.Abs(local)
		if err != nil {
			r.addError(FileError{Local: local, Err: err})
			continue
		}
		remote, err := folderRemote(f, abs)
		if err != nil {
			r.addError(FileError{Local: abs, Err: err})
			continue
		}
		root := r.dest
		if dir := strings.TrimSpace(f.Dest); dir != "" {
			if root, err = cleanDest(dir); err != nil {
				r.addError(FileError{Local: abs, Err: err})
				continue
			}
		}
		base := path.Join(root, remote)
		if base == root {
			r.addError(FileError{Local: abs, Err: errors.New("backup: folder has no remote name")})
			continue
		}
		jobs = append(jobs, job{local: abs, base: base, encrypt: r.cfg.encrypts(f), deleteRemoved: f.DeleteRemoved})
		bases = append(bases, base)
	}

	// List the netdisk backup directories once, before anything is uploaded, so
	// that every skip decision of the run (and a change made from another
	// device) is judged against one consistent picture. A directory that does
	// not exist counts as empty and never clears the cache on its own.
	if ctx.Err() == nil {
		r.emit(Progress{Phase: phaseIndex, Note: "正在读取云端备份目录"})
		r.fresh = r.buildFreshIndex(ctx, bases)
		r.refreshRemoteCache()
	} else {
		r.fresh = map[string]remoteMeta{}
	}
	r.emit(Progress{Phase: phaseScan, Note: "正在遍历本机文件"})

	// Phase one: walk every folder for its file metadata only. Nothing is read
	// or compared yet, and no file counts as finished, because the plan is not
	// known until the walk is over. Once it is, the plan below is fixed: the
	// finished files (uploaded + skipped + failed + canceled) can only grow
	// towards it, so the caller's percentage starts at 0 and never goes back.
	var candidates []pending
	for _, j := range jobs {
		if ctx.Err() != nil {
			break
		}
		r.mu.Lock()
		r.res.Folders++
		r.mu.Unlock()
		files, err := r.walk(ctx, j.local, j.base, j.encrypt)
		if err != nil {
			// Only cancellation stops the walk; file failures were collected
			// as they happened.
			break
		}
		candidates = append(candidates, files...)
	}
	if err := ctx.Err(); err != nil {
		return r.result(), err
	}
	// The walk is over, so the run now knows how many files it plans to
	// process. Every report from here on carries it, which is what the caller
	// counts its remaining files against (the conflict question included,
	// since it is asked after every file has been compared).
	r.mu.Lock()
	r.planned = r.files
	r.mu.Unlock()
	r.emit(Progress{Phase: phaseHash, Note: "正在并发比对文件"})

	// Phase two: compare every file against the state and the fresh listing at
	// once, collecting the files that need an upload and the conflicts of what
	// another device put on the netdisk. Uploading starts only after the caller
	// has answered about all the conflicts, so that the run makes the netdisk
	// change in one go (and files found in the last folder are not already
	// overwritten while the caller is still deciding about the first).
	uploads, conflicts, err := r.compareAll(ctx, candidates)
	if err != nil {
		return r.result(), err
	}
	if len(conflicts) > 0 {
		r.emit(Progress{Phase: phaseCompare, Note: fmt.Sprintf("发现 %d 个需要你确认的文件", len(conflicts))})
	}
	actions, remembered, err := r.resolve(ctx, conflicts)
	if err != nil {
		return r.result(), err
	}
	r.applyDecisions(uploads, conflicts, actions, remembered)
	r.mu.Lock()
	r.plans = []folderPlan{append(folderPlan(nil), uploads...)}
	r.mu.Unlock()
	// Folders that asked for it drop the netdisk copies of files deleted
	// locally since the last run, before anything is uploaded. The cloud copy
	// is compared first, so a copy another device changed is left alone.
	if err := ctx.Err(); err == nil {
		var folders []deleteFolder
		for _, j := range jobs {
			if j.deleteRemoved {
				folders = append(folders, deleteFolder{local: j.local, base: j.base})
			}
		}
		r.deleteRemovedFiles(ctx, folders)
	}
	// Whatever the answer was, what follows is the writing half of the run.
	// It is said before the netdisk folders are made, which can take a while
	// and would otherwise leave the last phase (waiting for the caller, or
	// hashing) on screen while nothing is hashed or asked any more.
	r.emit(Progress{Phase: phaseUpload, Note: "正在上传"})
	if err := r.uploadPending(ctx, uploads); err != nil && !errors.Is(err, context.Canceled) {
		return r.result(), err
	}
	// A file the user paused is still part of this run: the run is not over while
	// one is held back, and a resumed one is uploaded here, in the same run.
	if err := r.waitPaused(ctx); err != nil {
		return r.result(), err
	}
	res := r.result()
	if err := ctx.Err(); err != nil {
		return res, err
	}
	return res, nil
}

// result is a copy of the result counters as they are now.
func (r *runner) result() Result {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.res
}

// folderPlan groups a run's planned uploads for lookup by netdisk path when a
// failed file is retried.
type folderPlan []pending

// compareAll checks every candidate against the state and the fresh netdisk
// listing with Config.Parallel workers, so that a folder of thousands of files
// is not compared one at a time. A file leaves the compare phase as one of
// three things: already backed up (counted as skipped and reported as such),
// unreadable (counted as failed in path order below), or to be uploaded; the
// last kind may carry a conflict. The results are folded back in path order,
// so the conflicts the caller is asked about and the uploads that follow keep
// the deterministic order of the walk.
func (r *runner) compareAll(ctx context.Context, candidates []pending) ([]pending, []Conflict, error) {
	type candidateResult struct {
		skip        bool // already counted and reported as skipped
		md5         string
		err         error
		conflict    Conflict
		hasConflict bool
	}
	n := len(candidates)
	results := make([]candidateResult, n)
	workers := r.parallel
	if workers < 1 {
		workers = 1
	}
	if workers > n {
		workers = n
	}
	idx := make(chan int)
	var wg sync.WaitGroup
	for w := 0; w < workers; w++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for i := range idx {
				if ctx.Err() != nil {
					return
				}
				p := candidates[i]
				if p.symlink {
					// Symbolic links are not followed: what they point at is not
					// part of this tree, and their own size would never match the
					// upload. They still count in the plan, so the run reaches
					// 100% when the last one is skipped.
					r.mu.Lock()
					r.res.Skipped++
					r.mu.Unlock()
					r.emit(Progress{Folder: p.folder, File: p.rel, Remote: p.remote, Encrypted: p.encrypt,
						Phase: phaseSkip, Note: "符号链接，已跳过"})
					results[i].skip = true
					continue
				}
				// The cheap check (the state against the netdisk's listing) decides
				// most unchanged files without reading one, but a run that does have
				// to read them can take a long while: say so before each one, so that
				// the UI can show what it is waiting for instead of a still list.
				r.emit(Progress{Folder: p.folder, File: p.rel, Remote: p.remote, Total: p.size, Encrypted: p.encrypt,
					Phase: phaseHash, Note: "正在算本机 MD5"})
				skip, md5hex, err := r.checkFile(p)
				if err != nil {
					results[i].err = err
					continue
				}
				if skip {
					r.mu.Lock()
					r.res.Skipped++
					r.mu.Unlock()
					r.emit(Progress{Folder: p.folder, File: p.rel, Remote: p.remote, Done: p.size, Total: p.size, Encrypted: p.encrypt,
						Phase: phaseSkip, Note: "内容未变，跳过"})
					results[i].skip = true
					continue
				}
				p.md5 = md5hex
				// conflict only reads the fresh listing, the list of directories
				// this run could list, and the state under the mutex, so the
				// workers may judge their own files at once.
				if c, ok := r.conflict(p); ok {
					results[i].conflict, results[i].hasConflict = c, true
				}
				results[i].md5 = md5hex
			}
		}()
	}
feed:
	for i := 0; i < n; i++ {
		select {
		case <-ctx.Done():
			break feed
		case idx <- i:
		}
	}
	close(idx)
	wg.Wait()
	if err := ctx.Err(); err != nil {
		return nil, nil, err
	}
	var uploads []pending
	var conflicts []Conflict
	for i := range candidates {
		p, out := candidates[i], &results[i]
		if out.err != nil {
			// An unreadable local file: collected and left out of the state, so
			// the next run retries it. Folding the results in path order keeps the
			// error list stable however the workers happened to run.
			r.addError(FileError{Local: p.local, Remote: p.remote, Err: out.err})
			r.failedFile(p, "无法读取文件", out.err.Error())
			continue
		}
		if out.skip {
			continue
		}
		p.md5 = out.md5
		if out.hasConflict {
			r.countConflict()
			if r.decided(out.conflict) {
				// The caller's answer still stands: the local file and the
				// netdisk copy are both as they were when it was given.
				r.skipConflict(p, out.conflict, false)
				continue
			}
			p.ask = len(conflicts)
			conflicts = append(conflicts, out.conflict)
		}
		uploads = append(uploads, p)
	}
	return uploads, conflicts, nil
}

// resolve puts every conflict of the run to the caller at once and waits for
// the answer. remembered is false when there is no resolver, which means every
// conflict is skipped and nothing is written down. Cancellation while the
// caller is deciding is not waited for: the run gives up with ctx.Err(), and
// the answer's goroutine is free to finish into the buffered channel.
func (r *runner) resolve(ctx context.Context, conflicts []Conflict) (actions []Action, remembered bool, err error) {
	if len(conflicts) == 0 {
		return nil, false, nil
	}
	if r.cfg.ResolveConflicts == nil {
		return nil, false, nil
	}
	type answer struct {
		actions []Action
		err     error
	}
	ch := make(chan answer, 1) // buffered: a late answer must not block its goroutine
	go func() {
		actions, err := r.cfg.ResolveConflicts(ctx, conflicts)
		ch <- answer{actions: actions, err: err}
	}()
	r.emit(Progress{Phase: phaseWait, Note: "等待你选择冲突文件"})
	var got answer
	select {
	case <-ctx.Done():
		return nil, false, ctx.Err()
	case got = <-ch:
	}
	if got.err != nil {
		return nil, false, fmt.Errorf("backup: resolving %d conflicts: %w", len(conflicts), got.err)
	}
	if len(got.actions) != len(conflicts) {
		return nil, false, fmt.Errorf("backup: ResolveConflicts returned %d decisions for %d conflicts", len(got.actions), len(conflicts))
	}
	for i, a := range got.actions {
		if a != Overwrite && a != Skip && a != SkipUnremembered {
			return nil, false, fmt.Errorf("backup: ResolveConflicts returned action %d for %s, want Overwrite, Skip or SkipUnremembered", a, conflicts[i].Local)
		}
	}
	return got.actions, true, nil
}

// applyDecisions carries out the caller's answers: a skipped file is counted
// and left out of the uploads; Skip remembers the decision, SkipUnremembered
// does not, and an overwritten one forgets an earlier decision and stays in its
// uploads. Without a resolver every conflict is skipped, and nothing is
// remembered, so wiring one later asks again.
func (r *runner) applyDecisions(uploads []pending, conflicts []Conflict, actions []Action, remembered bool) {
	for i := range uploads {
		p := &uploads[i]
		if p.ask < 0 {
			continue
		}
		action := Skip
		if remembered {
			action = actions[p.ask]
		}
		switch action {
		case Skip:
			r.skipConflict(*p, conflicts[p.ask], remembered)
			p.drop = true
		case SkipUnremembered:
			r.skipConflict(*p, conflicts[p.ask], false)
			p.drop = true
		case Overwrite:
			r.clearDecision(p.local)
		}
	}
}

// deleteFolder is one folder whose locally deleted files the run may delete
// from the netdisk: its absolute local root and the netdisk directory it
// mirrors into.
type deleteFolder struct {
	local string
	base  string
}

// removedFile is one state entry of a locally deleted file that the run is
// about to forget or delete on the netdisk.
type removedFile struct {
	local  string
	remote string
	entry  Entry
}

// deleteRemovedFiles deletes the netdisk copies of files that were backed up
// from a folder with DeleteRemoved and have since been deleted locally. Only
// entries whose local path lies inside the folder's root and whose netdisk
// path lies under the folder's base are considered. A netdisk copy is deleted
// only while the fresh listing still shows the copy this app uploaded (see
// removableMismatch); a copy another device changed is left alone and reported
// as an error. A file whose netdisk copy is already gone is just forgotten. A
// failed delete keeps the entries, so the next run tries again.
func (r *runner) deleteRemovedFiles(ctx context.Context, folders []deleteFolder) {
	seen := map[string]bool{}
	for _, f := range folders {
		if ctx.Err() != nil {
			return
		}
		r.mu.Lock()
		prefix := f.base + "/"
		var cands []removedFile
		for local, entry := range r.st.Entries {
			if seen[local] {
				continue
			}
			rel, err := filepath.Rel(f.local, local)
			if err != nil || rel == "." || rel == ".." ||
				strings.HasPrefix(rel, ".."+string(filepath.Separator)) || filepath.IsAbs(rel) {
				continue
			}
			if !strings.HasPrefix(entry.Remote, prefix) {
				continue
			}
			seen[local] = true
			cands = append(cands, removedFile{local: local, remote: entry.Remote, entry: entry})
		}
		r.mu.Unlock()
		sort.Slice(cands, func(i, j int) bool {
			if cands[i].remote != cands[j].remote {
				return cands[i].remote < cands[j].remote
			}
			return cands[i].local < cands[j].local
		})

		var toDelete, alreadyGone []removedFile
		for _, c := range cands {
			if ctx.Err() != nil {
				return
			}
			if _, err := os.Lstat(c.local); err == nil {
				continue // the local file is still there
			} else if !errors.Is(err, fs.ErrNotExist) {
				r.addError(FileError{Local: c.local, Remote: c.remote, Err: err})
				continue
			}
			meta, present := r.fresh[c.remote]
			if !present {
				// The netdisk copy is gone already: nothing to delete, but the
				// state must not keep pointing at it.
				alreadyGone = append(alreadyGone, c)
				continue
			}
			if why := removableMismatch(c.entry, meta); why != "" {
				r.addError(FileError{Local: c.local, Remote: c.remote, Err: errors.New(why)})
				continue
			}
			toDelete = append(toDelete, c)
		}

		if len(toDelete) > 0 {
			d, ok := r.cl.(Deleter)
			if !ok {
				// One error for the folder; its entries stay for a run whose
				// client can delete.
				r.addError(FileError{Local: f.local, Err: errors.New("backup: 当前客户端不支持删除云端文件")})
				continue
			}
			paths := make([]string, 0, len(toDelete))
			unique := make(map[string]bool, len(toDelete))
			for _, c := range toDelete {
				if !unique[c.remote] {
					unique[c.remote] = true
					paths = append(paths, c.remote)
				}
			}
			// The netdisk call must not hold the state lock: the status reader
			// and the rest of the run take it too.
			if err := d.Delete(ctx, paths); err != nil {
				if ctx.Err() != nil {
					return
				}
				r.addError(FileError{Local: f.local, Err: fmt.Errorf("backup: 删除云端文件失败：%w", err)})
			} else {
				r.mu.Lock()
				for _, c := range toDelete {
					r.forgetEntryLocked(c.local, c.remote)
				}
				r.res.Deleted += len(paths)
				r.mu.Unlock()
			}
		}
		if len(alreadyGone) > 0 {
			r.mu.Lock()
			for _, c := range alreadyGone {
				r.forgetEntryLocked(c.local, c.remote)
			}
			r.mu.Unlock()
		}
	}
}

// removableMismatch says why the netdisk copy of a locally deleted file must
// not be deleted, or "" when the copy is still the one this app uploaded.
//
// A plain copy is compared by content: the netdisk's MD5 must equal the
// plaintext MD5 the state recorded at upload. A .gpg copy cannot be (its MD5
// is the ciphertext's), so only its size and modification time say whether it
// is still that upload: the time must not be later than the upload, with two
// seconds of slack for the netdisk's clock. The rule follows the netdisk name,
// not the folder's current encryption setting, so an entry left from when the
// folder encrypted differently is judged by what its copy actually is.
func removableMismatch(entry Entry, meta remoteMeta) string {
	if strings.HasSuffix(entry.Remote, ".gpg") {
		if meta.size <= 0 {
			return "云端加密文件为空或无法读取，跳过删除"
		}
		if entry.At.IsZero() || meta.mtime > entry.At.Unix()+2 {
			return "云端加密文件在上传后被修改，跳过删除"
		}
		return ""
	}
	entryMD5, metaMD5 := normMD5(entry.MD5), normMD5(meta.md5)
	if entryMD5 == "" {
		return "本机记录缺少 MD5，无法校验云端内容，跳过删除"
	}
	if metaMD5 == "" {
		return "云端未返回 MD5，无法校验内容，跳过删除"
	}
	if metaMD5 != entryMD5 {
		return "云端文件内容已变化，跳过删除"
	}
	return ""
}

// forgetEntryLocked removes everything the state remembers about a file that
// was backed up from local to remote: its entry, its remembered conflict
// decision, the cached netdisk MD5 of the copy and every whitelist reference
// to the netdisk path. The caller holds r.mu.
func (r *runner) forgetEntryLocked(local, remote string) {
	delete(r.st.Entries, local)
	delete(r.st.Decisions, local)
	delete(r.st.Uploads, local)
	delete(r.st.LocalMD5, local)
	if remote == "" {
		return
	}
	delete(r.st.RemoteMD5, remote)
	r.st.RemoveWhitelistRemote(remote)
}

// conflict says whether p's netdisk target holds a copy that is not the one
// this app uploaded, and describes both sides when it does.
//
// The judgement needs a listing of the file's netdisk directory that this run
// got from the netdisk: a directory whose listing failed is filled in from the
// cache, which says nothing about who wrote what there, so its files keep the
// old incremental behaviour and report no conflict.
//
// An unencrypted copy is somebody else's when its content MD5 is not the local
// file's and is not the MD5 the state recorded for this app's last upload of
// the file. An entry without an MD5 (a state written before MD5 dedup) cannot
// be compared, and counts as this app's own upload when it is for the same
// netdisk path: the alternative would report the user's own edit as a conflict,
// and the default answer to that (skip) would block the edit and be remembered.
// A netdisk copy without an MD5 cannot be compared either, and is left to the
// upload (it is older than the netdisk's MD5 support, not a conflict).
//
// An encrypted copy is the ciphertext of a file whose plaintext this run cannot
// see, so content cannot decide it. It counts as this app's own upload when the
// state recorded an upload of this file to this netdisk name and the copy is
// not newer than that upload (see encryptedCopyIsOurs, the same rule checkFile
// skips on). Anything else is somebody else's, even when the local file did not
// change: a .gpg file another device wrote must not be replaced without a
// question.
func (r *runner) conflict(p pending) (Conflict, bool) {
	// listed and fresh are built once before the compare workers start and are
	// read-only after that, so the workers may read them without a lock; the
	// state is read under the mutex the workers use.
	if !r.listed[path.Dir(p.remote)] {
		return Conflict{}, false
	}
	r.mu.Lock()
	entry, hasEntry := r.st.Entries[p.local]
	r.mu.Unlock()
	meta, present := r.fresh[p.remote]
	if !present {
		return Conflict{}, false
	}
	if !p.encrypt {
		localMD5, metaMD5 := normMD5(p.md5), normMD5(meta.md5)
		if metaMD5 == "" || metaMD5 == localMD5 {
			return Conflict{}, false
		}
		// The state's MD5 is this app's own upload: another device (or another
		// person) put the copy that is there now. An entry without an MD5 (a
		// state written before MD5 dedup) cannot say, and counts as ours when
		// it is for this same netdisk path: calling it somebody else's would
		// turn the user's own edit of the file into a conflict whose default
		// answer (skip) blocks the edit on every run and is remembered.
		entryMD5 := normMD5(entry.MD5)
		own := hasEntry && (entryMD5 == "" || entryMD5 == metaMD5) &&
			(entry.Remote == "" || entry.Remote == p.remote)
		if own {
			return Conflict{}, false
		}
	} else {
		own := hasEntry && entry.Remote == p.remote && encryptedCopyIsOurs(entry, meta.mtime)
		if own {
			return Conflict{}, false
		}
	}
	c := Conflict{
		Folder:        p.folder,
		Local:         p.local,
		Rel:           p.rel,
		Remote:        p.remote,
		LocalSize:     p.size,
		LocalModTime:  time.Unix(0, p.modNano),
		LocalMD5:      normMD5(p.md5),
		RemoteSize:    meta.size,
		RemoteModTime: unixTime(meta.mtime),
		RemoteCreated: unixTime(meta.ctime),
		RemoteMD5:     normMD5(meta.md5),
		Encrypted:     p.encrypt,
	}
	// The local creation time is only there to describe the file to the caller,
	// so only a conflict pays for the extra stat (an ordinary run never reads
	// it), and a platform that cannot say leaves it zero.
	if info, err := os.Stat(p.local); err == nil {
		c.LocalCreated = fileCreated(p.local, info)
	}
	return c, true
}

// encryptedOwnWindow is how much later than this app's recorded upload, in
// seconds, an encrypted netdisk copy may claim to be modified and still count
// as that upload: the netdisk's modification time is its own, and an upload
// takes a while, so an exact comparison would call every encrypted file a
// conflict.
const encryptedOwnWindow int64 = 10 * 60

// encryptedCopyIsOurs says whether a .gpg copy a fresh listing shows is
// plausibly the upload entry recorded: the netdisk gave no time the engine can
// read (zero), the state has no upload time (an entry older than that field),
// or the copy is not newer than the upload (plus encryptedOwnWindow of slack).
//
// This is the one rule the skip decisions of checkFile and the conflict check
// share, because ciphertext says nothing about its plaintext: an encrypted copy
// cannot be compared with the local file, so the netdisk's modification time is
// the only signal that the copy is not the one this app uploaded. A .gpg file
// written after the upload was written by somebody else, even when the local
// file has not changed since, and only the caller can say whether it may be
// replaced.
func encryptedCopyIsOurs(entry Entry, remoteMTime int64) bool {
	return remoteMTime == 0 || entry.At.IsZero() || remoteMTime <= entry.At.Unix()+encryptedOwnWindow
}

// unixTime turns a netdisk time in Unix seconds into a time, zero when the
// netdisk gave none.
func unixTime(sec int64) time.Time {
	if sec == 0 {
		return time.Time{}
	}
	return time.Unix(sec, 0)
}

// decided says whether the state holds the caller's last answer for exactly
// this conflict: same netdisk file, same local content, same netdisk copy. A
// change on either side makes it a new conflict, which is asked about again.
func (r *runner) decided(c Conflict) bool {
	r.mu.Lock()
	d, ok := r.st.Decisions[c.Local]
	r.mu.Unlock()
	if !ok {
		return false
	}
	return d.Remote == c.Remote &&
		normMD5(d.LocalMD5) == normMD5(c.LocalMD5) &&
		normMD5(d.RemoteMD5) == normMD5(c.RemoteMD5) &&
		d.RemoteSize == c.RemoteSize &&
		d.RemoteMTime == c.RemoteModTime.Unix() &&
		d.Encrypted == c.Encrypted
}

// countConflict counts one conflict the run found, whether it is going to be
// asked about or a remembered decision already covers it.
func (r *runner) countConflict() {
	r.mu.Lock()
	r.res.Conflicts++
	r.mu.Unlock()
}

// skipConflict counts one conflict left alone and reports the end of its file.
// When remember is set the caller's answer is written to the state, so the next
// run that finds the same conflict does not ask again; a conflict skipped
// without a resolver is deliberately not written down.
func (r *runner) skipConflict(p pending, c Conflict, remember bool) {
	r.mu.Lock()
	r.res.ConflictSkipped++
	r.res.Skipped++
	if remember {
		if r.st.Decisions == nil {
			r.st.Decisions = map[string]Decision{}
		}
		r.st.Decisions[p.local] = Decision{
			Remote:      c.Remote,
			LocalMD5:    c.LocalMD5,
			RemoteMD5:   c.RemoteMD5,
			RemoteSize:  c.RemoteSize,
			RemoteMTime: c.RemoteModTime.Unix(),
			Encrypted:   c.Encrypted,
			At:          time.Now(),
		}
	}
	r.mu.Unlock()
	r.emit(Progress{Folder: p.folder, File: p.rel, Remote: p.remote, Done: p.size, Total: p.size, Encrypted: p.encrypt,
		Phase: phaseSkip, Note: "冲突文件已跳过"})
}

// clearDecision forgets the caller's answer for a path, so that an overwrite
// leaves nothing behind that could silence a later conflict there.
func (r *runner) clearDecision(local string) {
	r.mu.Lock()
	delete(r.st.Decisions, local)
	r.mu.Unlock()
}

// buildFreshIndex lists every base directory and its subtree, returning the
// files it holds by full netdisk path. A directory that cannot be listed (it
// does not exist yet, or the netdisk refused) is treated as empty, but the
// cache's entries under it are carried over, so a failed listing never wipes
// what an earlier run learned.
func (r *runner) buildFreshIndex(ctx context.Context, bases []string) map[string]remoteMeta {
	out := make(map[string]remoteMeta)
	for _, base := range bases {
		if err := ctx.Err(); err != nil {
			return out
		}
		r.listRemoteTree(ctx, base, out)
	}
	return out
}

// listRemoteTree adds the files under dir to out, recursing into its
// subdirectories. On a listing error it keeps the cached MD5s under dir
// instead of dropping them, and leaves the directory out of r.listed, so that
// nothing under it is judged for conflicts on what the cache remembers.
func (r *runner) listRemoteTree(ctx context.Context, dir string, out map[string]remoteMeta) {
	if err := ctx.Err(); err != nil {
		return
	}
	files, err := r.cl.List(ctx, dir)
	if err != nil {
		r.mu.Lock()
		cached := r.st.RemoteMD5
		r.mu.Unlock()
		prefix := dir + "/"
		for p, md5 := range cached {
			if p == dir || strings.HasPrefix(p, prefix) {
				if _, ok := out[p]; !ok {
					out[p] = remoteMeta{md5: normMD5(md5)}
				}
			}
		}
		return
	}
	r.listed[dir] = true
	for _, f := range files {
		p := path.Join(dir, f.Name)
		if f.IsDir {
			r.listRemoteTree(ctx, p, out)
			continue
		}
		out[p] = remoteMeta{md5: normMD5(f.MD5), size: f.Size, ctime: f.CTime, mtime: f.MTime}
	}
}

// refreshRemoteCache replaces the cached remote MD5s with this run's fresh
// listing, but only when they differ: an added, removed or changed file on the
// netdisk resets the cache to what the listing now shows.
func (r *runner) refreshRemoteCache() {
	fresh := make(map[string]string, len(r.fresh))
	for p, meta := range r.fresh {
		fresh[p] = meta.md5
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if remoteMD5Equal(r.st.RemoteMD5, fresh) {
		return
	}
	r.st.RemoteMD5 = fresh
}

// remoteMD5Equal says whether two remote MD5 maps hold the same paths and MD5s.
func remoteMD5Equal(a, b map[string]string) bool {
	if len(a) != len(b) {
		return false
	}
	for p, md5 := range a {
		if other, ok := b[p]; !ok || other != md5 {
			return false
		}
	}
	return true
}

// uploadPending backs up what the run's plan has left after the decisions: the
// files no conflict was found for, and the ones the caller chose to overwrite.
// A conflict the caller chose to skip was dropped from the plan. The files of
// every folder share one pool of Config.Parallel workers, so several folders
// upload at once; their netdisk directories are made first, in path order, by
// this one goroutine (so ensureDir's caches need no lock).
func (r *runner) uploadPending(ctx context.Context, files []pending) error {
	// Make the remote folders first, in a fixed order, and only for the
	// directories that hold something to upload.
	var todo []pending
	for _, p := range files {
		if p.drop {
			continue
		}
		if err := ctx.Err(); err != nil {
			return err
		}
		dir := path.Dir(p.remote)
		if err := r.ensureDir(ctx, dir); err != nil {
			if ctx.Err() != nil {
				return ctx.Err()
			}
			// One error for the directory; the files in it count as failed
			// and are left out of the state, so the next run retries them.
			r.dirMu.Lock()
			_, seen := r.dirErr[dir]
			if !seen {
				r.dirErr[dir] = err
			}
			r.dirMu.Unlock()
			if !seen {
				r.addError(FileError{Local: p.local, Remote: dir, Err: err})
			}
			r.failedFile(p, "无法创建云端目录", err.Error())
			continue
		}
		todo = append(todo, p)
	}
	if len(todo) == 0 {
		return nil
	}
	return r.uploadAll(ctx, todo)
}

// walk collects the files under local, in sorted order, taking only their
// metadata: nothing is read or compared here. The comparison is compareAll's,
// with Config.Parallel workers, once the plan for the whole run is fixed. Scan
// progress is reported as files are found, but no file counts as finished yet
// (see Progress.Planned), so a caller's percentage starts at 0 and stays there
// until the compare phase has a plan to measure against.
func (r *runner) walk(ctx context.Context, local, base string, encrypt bool) ([]pending, error) {
	var out []pending
	err := filepath.WalkDir(local, func(p string, d fs.DirEntry, err error) error {
		if ctxErr := ctx.Err(); ctxErr != nil {
			return ctxErr
		}
		if err != nil {
			// A trash artifact may be unreadable at the stat level before its
			// name is even seen by the exclusion below (Android's FUSE layer
			// can refuse a recycled file), so skip it here too rather than
			// report a failure the user cannot act on.
			if isTrashArtifact(filepath.Base(p)) {
				if d != nil && d.IsDir() {
					return filepath.SkipDir
				}
				return nil
			}
			// An unreadable directory or file: collect it and go on with the
			// rest. The remote path is unknown here, so only the local one is
			// reported.
			r.addError(FileError{Local: p, Err: err})
			return nil
		}
		if p == local {
			return nil
		}
		if r.excluded(d.Name()) {
			if d.IsDir() {
				return filepath.SkipDir
			}
			return nil
		}
		if d.IsDir() {
			return nil
		}
		rel, err := filepath.Rel(local, p)
		if err != nil {
			r.addError(FileError{Local: p, Err: err})
			return nil
		}
		rel = filepath.ToSlash(rel)
		remote := path.Join(base, rel)
		if encrypt {
			remote += ".gpg"
		}
		if d.Type()&fs.ModeSymlink != 0 {
			// Symbolic links are not followed: what they point at is not part
			// of this tree, and their own size would never match the upload.
			// They are counted in the plan, and skipped in the compare phase so
			// that the run still reaches its last file.
			out = append(out, pending{
				folder:  local,
				local:   p,
				rel:     rel,
				remote:  remote,
				encrypt: encrypt,
				symlink: true,
				ask:     -1,
			})
			r.mu.Lock()
			r.files++
			r.mu.Unlock()
			r.emit(Progress{Phase: phaseScan, Note: "正在遍历本机文件"})
			return nil
		}
		info, err := d.Info()
		if err != nil {
			r.addError(FileError{Local: p, Remote: remote, Err: err})
			return nil
		}
		pd := pending{
			folder:  local,
			local:   p,
			rel:     rel,
			remote:  remote,
			size:    info.Size(),
			modNano: info.ModTime().UnixNano(),
			encrypt: encrypt,
			ask:     -1,
		}
		r.mu.Lock()
		r.files++
		r.mu.Unlock()
		out = append(out, pd)
		r.emit(Progress{Phase: phaseScan, Note: "正在遍历本机文件"})
		return nil
	})
	if err != nil {
		return nil, err
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].rel < out[j].rel })
	return out, nil
}

// checkFile decides whether p is already backed up as it is, using the state
// and the fresh netdisk listing. It returns skip true when the file needs no
// upload, and the local plaintext MD5 of the file, which it computes only when
// the cheap check cannot decide. On skip it also fills the entry's MD5 when
// that was missing (a state written before MD5 dedup), so the next run takes
// the cheap path.
func (r *runner) checkFile(p pending) (skip bool, md5hex string, err error) {
	r.mu.Lock()
	entry, hasEntry := r.st.Entries[p.local]
	r.mu.Unlock()
	entryMD5 := normMD5(entry.MD5)

	// Fast path: the state says the file is unchanged, and the netdisk agrees
	// it still has what was uploaded. No MD5 is computed here. An entry for a
	// different netdisk name (encryption turned on or off since) does not
	// count: that file goes to another name and is uploaded again.
	if hasEntry && entry.Size == p.size && entry.ModNano == p.modNano && entryMD5 != "" &&
		(entry.Remote == "" || entry.Remote == p.remote) {
		meta, present := r.fresh[p.remote]
		metaMD5 := normMD5(meta.md5)
		switch {
		case !present:
			// The netdisk gave no MD5 for this path at all, so trust the state.
			r.whitelistAdd(entryMD5, p.remote, p.size, whitelistSourceMD5)
			return true, "", nil
		case !p.encrypt:
			if metaMD5 == "" || metaMD5 == entryMD5 {
				r.whitelistAdd(entryMD5, p.remote, p.size, whitelistSourceMD5)
				return true, "", nil
			}
		case encryptedCopyIsOurs(entry, meta.mtime):
			// Encrypted: the netdisk's MD5 is of the ciphertext, so the copy
			// cannot be compared with the local file. It is the app's own
			// upload only while the netdisk's time does not say it was written
			// after that upload (see encryptedCopyIsOurs); a newer .gpg copy
			// falls through to the hash and from there to the conflict check,
			// so the caller decides instead of it being overwritten silently.
			r.whitelistAdd(entryMD5, p.remote, p.size, whitelistSourceMD5)
			return true, "", nil
		}
	}

	if cached, ok := r.cachedLocalMD5(p); ok {
		md5hex = cached
	} else {
		md5hex, err = md5File(p.local)
		if err != nil {
			return false, "", err
		}
		r.storeLocalMD5(p, md5hex)
	}
	md5hex = normMD5(md5hex)
	// The whitelist knows this content is backed up at this very netdisk path,
	// so a state entry that was lost, or a local file that was only touched,
	// still needs no upload. It is only trusted while the fresh listing does
	// not show a different copy at the target (see whitelistAllowsSkip); the
	// whitelist then counts as a content comparison and is refreshed here.
	if r.whitelistAllowsSkip(p, md5hex) {
		r.cacheSkip(p, md5hex)
		return true, md5hex, nil
	}
	if !p.encrypt {
		// The netdisk already has exactly this content under the target name
		// (another device uploaded it, or only the mtime changed locally).
		if meta, present := r.fresh[p.remote]; present && normMD5(meta.md5) != "" && normMD5(meta.md5) == md5hex {
			r.cacheSkip(p, md5hex)
			return true, md5hex, nil
		}
	} else if hasEntry && entryMD5 == md5hex {
		// Same plaintext as the recorded upload, and the .gpg copy is there.
		// The copy still has to be plausibly that upload: a .gpg file written
		// after it is somebody else's, even though the plaintext is the same,
		// and belongs to the conflict check that follows (a skip here would
		// hide a cloud copy another device replaced).
		if meta, present := r.fresh[p.remote]; present && encryptedCopyIsOurs(entry, meta.mtime) {
			r.whitelistAdd(md5hex, p.remote, p.size, whitelistSourceMD5)
			return true, md5hex, nil
		}
	}
	return false, md5hex, nil
}

// cachedLocalMD5 returns p's cached plaintext MD5 when the cache entry still
// describes the file as the walk saw it: same size and modification time. A
// changed file is not answered from the cache, so it is hashed again.
func (r *runner) cachedLocalMD5(p pending) (string, bool) {
	r.mu.Lock()
	defer r.mu.Unlock()
	e, ok := r.st.LocalMD5[p.local]
	if !ok || e.MD5 == "" || e.Size != p.size || e.ModNano != p.modNano {
		return "", false
	}
	return e.MD5, true
}

// storeLocalMD5 remembers the plaintext MD5 computed for p, so that the next
// run can skip hashing an unchanged file.
func (r *runner) storeLocalMD5(p pending, md5hex string) {
	if md5hex == "" {
		return
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.st.LocalMD5 == nil {
		r.st.LocalMD5 = map[string]LocalMD5Entry{}
	}
	r.st.LocalMD5[p.local] = LocalMD5Entry{MD5: md5hex, Size: p.size, ModNano: p.modNano, At: time.Now()}
	r.dirty = true
}

// cacheSkip records the MD5 of a file skipped by content comparison, so a state
// written before MD5 dedup (or lost) takes the cheap path next time. It never
// changes an MD5 already known. The content is also confirmed in the
// whitelist, since the skip rests on comparing it with what the netdisk has.
func (r *runner) cacheSkip(p pending, md5hex string) {
	md5hex = normMD5(md5hex)
	r.mu.Lock()
	defer r.mu.Unlock()
	e, ok := r.st.Entries[p.local]
	if !ok {
		e = Entry{At: time.Now()}
	}
	if e.MD5 == "" {
		e.MD5 = md5hex
	}
	e.Size = p.size
	e.ModNano = p.modNano
	e.Remote = p.remote
	r.st.Entries[p.local] = e
	r.whitelistAddLocked(md5hex, p.remote, p.size, whitelistSourceMD5)
}

// The sources a whitelist entry records: the content was confirmed by
// comparing MD5s ("md5"), or by uploading the file ("upload").
const (
	whitelistSourceMD5    = "md5"
	whitelistSourceUpload = "upload"
)

// whitelistAdd records a whitelist confirmation under the runner's lock.
func (r *runner) whitelistAdd(md5hex, remote string, size int64, source string) {
	r.mu.Lock()
	r.whitelistAddLocked(md5hex, remote, size, source)
	r.mu.Unlock()
}

// whitelistAddLocked records a whitelist confirmation. The caller holds r.mu,
// so the state is only ever touched under the same lock as its entries.
func (r *runner) whitelistAddLocked(md5hex, remote string, size int64, source string) {
	md5hex = normMD5(md5hex)
	if r.st == nil || md5hex == "" || remote == "" {
		return
	}
	r.st.AddWhitelist(md5hex, remote, size, source, time.Now())
}

// whitelistAllowsSkip says whether the whitelist lets p be skipped without an
// upload: the state knows p's content at p's very netdisk path, and the fresh
// listing does not contradict it.
//
// A content confirmed at another path never covers this one, or a file copied
// to a new folder would be left out of the backup. For an unencrypted run the
// netdisk's MD5 is the content's, so a different one there means the copy was
// changed or replaced and the file goes on to the upload and conflict checks.
// For an encrypted run the ciphertext cannot be compared; when a state entry
// for this file exists it must be for this content and path and the copy must
// still be plausibly ours (see encryptedCopyIsOurs), and without an entry the
// whitelist itself stands for the upload it recorded. A path the fresh listing
// does not show keeps the state's word, as the fast path of checkFile does.
func (r *runner) whitelistAllowsSkip(p pending, md5hex string) bool {
	md5hex = normMD5(md5hex)
	r.mu.Lock()
	entry, hasEntry := r.st.Entries[p.local]
	covered := r.st.whitelistCovers(md5hex, p.remote)
	r.mu.Unlock()
	if !covered {
		return false
	}
	meta, present := r.fresh[p.remote]
	if !present {
		return true
	}
	if !p.encrypt {
		metaMD5 := normMD5(meta.md5)
		return metaMD5 == "" || metaMD5 == md5hex
	}
	if hasEntry {
		return normMD5(entry.MD5) == md5hex && entry.Remote == p.remote && encryptedCopyIsOurs(entry, meta.mtime)
	}
	return true
}

// normMD5 is an MD5 as the engine compares it: lowercase hex with surrounding
// whitespace trimmed. The netdisk's listing and a state written by another
// client may carry upper-case hex or spaces, which is a spelling difference,
// not different content: comparing the raw strings turned such a file into a
// conflict whose two checksums looked the same when displayed.
func normMD5(s string) string { return strings.ToLower(strings.TrimSpace(s)) }

// md5File is the MD5 the engine computes for a local file. It is a variable so
// tests can make the compare phase's hashing slow or count how many files are
// hashed at once; the engine itself never changes it.
var md5File = fileMD5

// fileMD5 returns the lowercase hex MD5 of a file, streaming it rather than
// reading it whole into memory.
func fileMD5(p string) (string, error) {
	f, err := os.Open(p)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := md5.New()
	if _, err := io.Copy(h, f); err != nil {
		return "", err
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

// ensureDir makes the netdisk directory dir exist, creating each missing level
// once. The result is cached for the run, failures included.
func (r *runner) ensureDir(ctx context.Context, dir string) error {
	if dir == "" || dir == "/" {
		return nil
	}
	r.dirMu.Lock()
	defer r.dirMu.Unlock()
	if err, ok := r.dirErr[dir]; ok {
		return err
	}
	if r.made[dir] {
		return nil
	}
	for _, level := range levels(dir) {
		parent, name := path.Dir(level), path.Base(level)
		exists, err := r.has(ctx, parent, name)
		if err != nil {
			return err
		}
		if exists {
			continue
		}
		if err := r.cl.Mkdir(ctx, level); err != nil {
			return err
		}
		r.mark(parent, name)
	}
	r.made[dir] = true
	return nil
}

// levels lists the netdisk directories of dir, from its first level under the
// root down to dir itself: what ensureDir walks. It starts at the root rather
// than at the run's destination, since a folder may be given a directory of
// its own outside that destination, and each level is only made when a listing
// shows it missing.
func levels(dir string) []string {
	if dir == "" || dir == "/" {
		return nil
	}
	var out []string
	cur := "/"
	for _, part := range strings.Split(strings.TrimPrefix(dir, "/"), "/") {
		if part == "" {
			continue
		}
		cur = path.Join(cur, part)
		out = append(out, cur)
	}
	return out
}

// has says whether the netdisk directory parent has a child called name,
// listing parent once per run.
func (r *runner) has(ctx context.Context, parent, name string) (bool, error) {
	names, ok := r.listings[parent]
	if !ok {
		files, err := r.cl.List(ctx, parent)
		if err != nil {
			return false, err
		}
		names = make(map[string]bool, len(files))
		for _, f := range files {
			names[f.Name] = true
		}
		r.listings[parent] = names
	}
	return names[name], nil
}

// mark records that the netdisk directory parent now has the child name.
func (r *runner) mark(parent, name string) {
	names, ok := r.listings[parent]
	if !ok {
		names = map[string]bool{}
		r.listings[parent] = names
	}
	if name != "" {
		names[name] = true
	}
}

// uploadAll runs the uploads, up to parallel at once, feeding them in the order
// of jobs so that the netdisk sees a deterministic order of file starts.
func (r *runner) uploadAll(ctx context.Context, jobs []pending) error {
	ch := make(chan pending)
	var wg sync.WaitGroup
	for i := 0; i < r.parallel; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for p := range ch {
				if ctx.Err() != nil {
					return
				}
				r.work(ctx, p)
			}
		}()
	}
feed:
	for _, p := range jobs {
		// A file the user paused or canceled before it started is not handed to
		// a worker at all: it is reported as it is and kept, or dropped, for the
		// rest of the run.
		switch r.controlState(p.remote) {
		case filePaused:
			r.hold(p, 0, p.size)
			continue
		case fileCanceled:
			r.drop(p, 0, p.size)
			continue
		}
		// The start of a file is reported here, by the one goroutine that
		// hands the files out, so that the reports come in sorted order
		// however the workers happen to be scheduled.
		r.emit(Progress{Folder: p.folder, File: p.rel, Remote: p.remote, Total: p.size, Encrypted: p.encrypt,
			Phase: phaseUpload, Note: "正在上传"})
		select {
		case <-ctx.Done():
			break feed
		case ch <- p:
		}
	}
	close(ch)
	wg.Wait()
	return ctx.Err()
}

// work uploads one file with a context of its own, so that stopping this file
// (the user's per-file pause or cancel) leaves every other upload alone.
func (r *runner) work(ctx context.Context, p pending) {
	if r.ctrl == nil {
		r.upload(ctx, p, nil)
		return
	}
	fctx, cancel := context.WithCancel(ctx)
	defer cancel()
	state, u := r.ctrl.attach(p.remote, cancel)
	if state != "" {
		// Paused or canceled while it waited for a free worker.
		cancel()
	}
	r.upload(fctx, p, u)
	r.ctrl.detach(p.remote, u)
}

// upload sends one file, encrypting it first when the run encrypts. When the
// client can resume an upload (ResumableUploader) and the state holds a
// checkpoint of this very file, the upload goes on from it; otherwise it
// starts afresh. The checkpoint survives every way an upload can stop partway
// and is dropped only when the upload succeeds.
func (r *runner) upload(ctx context.Context, p pending, u *uploadControl) {
	if ctx.Err() != nil {
		r.stopped(p, 0, p.size, u)
		return
	}
	local := p.local
	var from *UploadState
	var staging string
	if p.encrypt {
		var err error
		staging, from, err = r.encrypted(ctx, p)
		if err != nil {
			if ctx.Err() != nil {
				r.stopped(p, 0, p.size, u)
			} else {
				r.fail(p, err)
			}
			return
		}
		local = staging
	} else {
		from = r.uploadFromState(p)
	}
	// The client reports the bytes of this file from its own goroutine, so the
	// last report is kept under a lock: a stopped upload reports how far it got.
	var mu sync.Mutex
	var done, total int64
	progress := func(d, t int64) {
		mu.Lock()
		done, total = d, t
		mu.Unlock()
		r.emit(Progress{Folder: p.folder, File: p.rel, Remote: p.remote, Done: d, Total: t, Encrypted: p.encrypt,
			Phase: phaseUpload, Note: "正在上传"})
	}
	var err error
	if ru, ok := r.cl.(ResumableUploader); ok {
		state := from
		err = ru.UploadResumable(ctx, local, p.remote, state, progress, func(u UploadState) {
			r.noteUpload(p, u)
		})
	} else {
		err = r.cl.Upload(ctx, local, p.remote, progress)
	}
	if err != nil {
		if ctx.Err() != nil {
			// Canceled: not a failure of this file. It is either the run that
			// was stopped, or this one file that the user paused or canceled.
			mu.Lock()
			d, t := done, total
			mu.Unlock()
			r.stopped(p, d, t, u)
			return
		}
		r.fail(p, err)
		return
	}
	if staging != "" {
		// The upload has the whole staging file: it is no longer needed, and
		// the checkpoint of this file goes with it.
		os.Remove(staging)
	}
	r.mu.Lock()
	r.st.Entries[p.local] = Entry{Size: p.size, ModNano: p.modNano, MD5: p.md5, Remote: p.remote, At: time.Now()}
	if r.st.RemoteMD5 == nil {
		r.st.RemoteMD5 = map[string]string{}
	}
	if p.encrypt {
		// The netdisk MD5 is of the ciphertext, which this run cannot know:
		// remember a placeholder and let the next listing fill it in.
		r.st.RemoteMD5[p.remote] = ""
	} else {
		r.st.RemoteMD5[p.remote] = p.md5
	}
	// An upload that just succeeded is the strongest confirmation there is:
	// the content is now on the netdisk under this path, whatever the state
	// entry or the file's mtime does on a later run.
	r.whitelistAddLocked(p.md5, p.remote, p.size, whitelistSourceUpload)
	delete(r.st.Uploads, p.local)
	if r.st.LocalMD5 == nil {
		r.st.LocalMD5 = map[string]LocalMD5Entry{}
	}
	r.st.LocalMD5[p.local] = LocalMD5Entry{MD5: p.md5, Size: p.size, ModNano: p.modNano, At: time.Now()}
	r.dirty = true
	r.res.Uploaded++
	r.res.Bytes += p.size
	r.mu.Unlock()
	r.emit(Progress{Folder: p.folder, File: p.rel, Remote: p.remote, Done: p.size, Total: p.size, Encrypted: p.encrypt,
		Phase: phaseUpload, Note: "正在上传"})
}

// uploadFromState returns the checkpoint state a plain upload of p may go on
// from, or nil when there is none for this very file, netdisk name and size.
func (r *runner) uploadFromState(p pending) *UploadState {
	r.mu.Lock()
	defer r.mu.Unlock()
	cp, ok := r.st.Uploads[p.local]
	if !ok || cp.Remote != p.remote || cp.Size != p.size || cp.ModNano != p.modNano {
		return nil
	}
	if !hasUploadSession(cp.State) {
		return nil
	}
	return cloneUploadState(cp.State)
}

// hasUploadSession says whether s names work the netdisk already has of the
// upload: an upload id, a part list or the file's blocks.
func hasUploadSession(s UploadState) bool {
	return s.ID != "" || len(s.Parts) > 0 || len(s.Blocks) > 0
}

// cloneUploadState returns a copy of s whose slices the caller owns.
func cloneUploadState(s UploadState) *UploadState {
	out := s
	out.Blocks = append([]string(nil), s.Blocks...)
	out.Parts = append([]string(nil), s.Parts...)
	return &out
}

// noteUpload records one progress report of a resumable upload: the
// checkpoint of p keeps its plaintext facts (remote, size, mtime, and the
// staged ciphertext's facts for an encrypted upload) and takes the client's
// state. note may be called from several goroutines at once.
func (r *runner) noteUpload(p pending, u UploadState) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.st == nil {
		return
	}
	if r.st.Uploads == nil {
		r.st.Uploads = map[string]UploadCheckpoint{}
	}
	cp := r.st.Uploads[p.local]
	if cp.Remote != p.remote {
		cp = UploadCheckpoint{}
	}
	cp.Remote = p.remote
	cp.Size = p.size
	cp.ModNano = p.modNano
	if !p.encrypt {
		cp.CipherSize, cp.CipherMtime = 0, 0
	}
	cp.State = *cloneUploadState(u)
	r.st.Uploads[p.local] = cp
	r.dirty = true
}

// encrypted prepares the staging file of p's encrypted upload. It reuses the
// staging of an interrupted run when the checkpoint still describes both p
// and that file exactly; otherwise it encrypts p into a new staging file and
// clears the checkpoint's upload session, since the ciphertext changed. The
// staging path is deterministic (see stagingPath) and 0600.
func (r *runner) encrypted(ctx context.Context, p pending) (string, *UploadState, error) {
	staging := stagingPath(p)
	if state, ok := r.reusableStaging(p, staging); ok {
		return staging, state, nil
	}
	tmp, err := os.CreateTemp("", TempPrefix+stagingTag(p)+".part-*")
	if err != nil {
		return "", nil, err
	}
	tmpName := tmp.Name()
	src, err := os.Open(p.local)
	if err != nil {
		tmp.Close()
		os.Remove(tmpName)
		return "", nil, err
	}
	err = r.enc(tmp, checkedReader{ctx: ctx, r: src}, r.pass)
	src.Close()
	if cerr := tmp.Close(); err == nil {
		err = cerr
	}
	if err != nil {
		os.Remove(tmpName)
		return "", nil, err
	}
	if err := os.Rename(tmpName, staging); err != nil {
		os.Remove(tmpName)
		return "", nil, err
	}
	info, err := os.Stat(staging)
	if err != nil {
		return "", nil, err
	}
	size, mtime := info.Size(), info.ModTime().UnixNano()
	r.mu.Lock()
	if r.st.Uploads == nil {
		r.st.Uploads = map[string]UploadCheckpoint{}
	}
	r.st.Uploads[p.local] = UploadCheckpoint{
		Remote:      p.remote,
		Size:        p.size,
		ModNano:     p.modNano,
		CipherSize:  size,
		CipherMtime: mtime,
		State:       UploadState{Size: size, Mtime: mtime},
	}
	r.dirty = true
	r.mu.Unlock()
	return staging, nil, nil
}

// reusableStaging says whether staging is the ciphertext p's checkpoint
// describes, and if so returns the upload state to go on from (nil when the
// checkpoint holds no session yet).
func (r *runner) reusableStaging(p pending, staging string) (*UploadState, bool) {
	r.mu.Lock()
	cp, ok := r.st.Uploads[p.local]
	var state *UploadState
	if ok && hasUploadSession(cp.State) {
		state = cloneUploadState(cp.State)
	}
	r.mu.Unlock()
	if !ok || cp.Remote != p.remote || cp.Size != p.size || cp.ModNano != p.modNano {
		return nil, false
	}
	info, err := os.Stat(staging)
	if err != nil || info.IsDir() {
		return nil, false
	}
	if info.Size() == 0 && cp.CipherSize == 0 {
		// An empty ciphertext has no size to compare; the checkpoint's record
		// of it stands.
	} else if info.Size() != cp.CipherSize || info.ModTime().UnixNano() != cp.CipherMtime {
		return nil, false
	}
	return state, true
}

// checkedReader stops reading when the context is canceled, so that encrypting
// a large file gives up promptly.
type checkedReader struct {
	ctx context.Context
	r   io.Reader
}

func (c checkedReader) Read(p []byte) (int, error) {
	if err := c.ctx.Err(); err != nil {
		return 0, err
	}
	return c.r.Read(p)
}

// fail records a file that could not be uploaded.
func (r *runner) fail(p pending, err error) {
	r.addError(FileError{Local: p.local, Remote: p.remote, Err: err})
	r.failedFile(p, "上传失败", err.Error())
}

// failedFile counts a file as failed and reports the end of it, with the note
// and reason the UI shows, without recording another error (the caller may
// have collected one already, as the files under a failed directory do).
func (r *runner) failedFile(p pending, note, why string) {
	r.mu.Lock()
	r.res.Failed++
	if r.failedRecords == nil {
		r.failedRecords = map[string]*failedRecord{}
	}
	rec := r.failedRecords[p.remote]
	if rec == nil {
		rec = &failedRecord{p: p}
		r.failedRecords[p.remote] = rec
	}
	rec.count++
	r.mu.Unlock()
	r.emit(Progress{Folder: p.folder, File: p.rel, Remote: p.remote, Total: p.size, Encrypted: p.encrypt,
		Phase: phaseFail, Note: note, Err: why})
}

// controlState is what the user asked about one file of the run: "" while it is
// to upload (or is uploading), filePaused, or fileCanceled. It is always "" when
// the run has no per-file control.
func (r *runner) controlState(remote string) string {
	if r.ctrl == nil {
		return ""
	}
	return r.ctrl.State(remote)
}

// stopReason says why this upload was stopped by the user's per-file control;
// "" means nothing of the sort stopped it, so the run itself was canceled. It
// reads u (this attempt's own registration), not whatever is registered under
// the netdisk path now: a retry started right after a cancel has its own entry
// there while the canceled attempt is still unwinding.
func (r *runner) stopReason(u *uploadControl) string {
	if r.ctrl == nil || u == nil {
		return ""
	}
	return r.ctrl.reason(u)
}

// stopped takes in an upload the user's per-file control stopped: a paused file
// is held for a resume, a canceled one is dropped from this run. It reports
// whether the user's buttons stopped it; false means the run itself was
// canceled, which is the run's business and not this file's.
func (r *runner) stopped(p pending, done, total int64, u *uploadControl) bool {
	switch r.stopReason(u) {
	case filePaused:
		r.hold(p, done, total)
		return true
	case fileCanceled:
		r.drop(p, done, total)
		return true
	}
	return false
}

// hold keeps a paused file in the run: it is reported as 已暂停, stays in the
// caller's list and counts as remaining, and waits for a resume or a cancel. The
// other files keep uploading meanwhile.
func (r *runner) hold(p pending, done, total int64) {
	if total <= 0 {
		total = p.size
	}
	if done > total {
		done = total
	}
	r.mu.Lock()
	if r.held == nil {
		r.held = map[string]pending{}
	}
	r.held[p.remote] = p
	r.mu.Unlock()
	r.emit(Progress{Folder: p.folder, File: p.rel, Remote: p.remote, Done: done, Total: total, Encrypted: p.encrypt,
		Phase: phasePause, Note: notePaused})
}

// release takes a file out of the held list, so that it is handed to a worker
// again.
func (r *runner) release(p pending) {
	r.mu.Lock()
	delete(r.held, p.remote)
	r.mu.Unlock()
}

// drop takes a canceled file out of this run: it is counted apart from the
// failures, reported as 已取消上传, and not written to the state, so the next run
// tries it again.
func (r *runner) drop(p pending, done, total int64) {
	if total <= 0 {
		total = p.size
	}
	if done > total {
		done = total
	}
	r.mu.Lock()
	delete(r.held, p.remote)
	if r.retries[p.remote] && !p.retry {
		// A retry of this file is already uploading it again: the cancel that
		// stopped the earlier attempt is superseded by the user's 继续上传.
		r.mu.Unlock()
		return
	}
	r.res.Canceled++
	if r.canceledCounts == nil {
		r.canceledCounts = map[string]int{}
	}
	r.canceledCounts[p.remote]++
	r.mu.Unlock()
	r.emit(Progress{Folder: p.folder, File: p.rel, Remote: p.remote, Done: done, Total: total, Encrypted: p.encrypt,
		Phase: phaseCancel, Note: noteCanceled})
}

// pendingHeld lists the files the run is holding back, by netdisk path, so that
// a wait does not depend on the order a map is walked in.
func (r *runner) pendingHeld() []pending {
	r.mu.Lock()
	defer r.mu.Unlock()
	if len(r.held) == 0 {
		return nil
	}
	out := make([]pending, 0, len(r.held))
	for _, p := range r.held {
		out = append(out, p)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].remote < out[j].remote })
	return out
}

// waitPaused keeps the run going for the files the user paused: a paused file is
// still part of this run, so the run does not end while one is held back. A
// resumed file is uploaded here in the same run (from its checkpoint when the
// client supports resuming), and a canceled one is dropped (its checkpoint
// stays for the next run). The run's own cancellation — the run-level 暂停 and
// 停止 — still ends it at once, with the paused files counted in Result.Paused.
func (r *runner) waitPaused(ctx context.Context) error {
	if r.ctrl == nil {
		return nil
	}
	defer func() {
		r.mu.Lock()
		r.res.Paused = len(r.held)
		r.mu.Unlock()
	}()
	for {
		if err := ctx.Err(); err != nil {
			return err
		}
		r.mu.Lock()
		if len(r.held) == 0 && len(r.retries) == 0 {
			// Nothing is waiting for the user any more, and no file the user
			// retried is still uploading: the run is over, and no retry may
			// start into it from here on.
			r.done = true
			r.mu.Unlock()
			return nil
		}
		r.mu.Unlock()
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-r.ctrl.changes():
			// Something happened to some file: look at all the held ones.
		}
		var again []pending
		for _, p := range r.pendingHeld() {
			switch r.controlState(p.remote) {
			case fileCanceled:
				r.drop(p, 0, p.size)
			case "":
				// Resumed: hand it to a worker again in this same run.
				r.release(p)
				again = append(again, p)
			}
		}
		if len(again) > 0 {
			if err := r.uploadAll(ctx, again); err != nil {
				return err
			}
		}
	}
}

// failedRecord is what the run remembers of one file's failures: how often it
// counted the file as failed, and the file itself, for the note and the error a
// retry or a cancel takes back.
type failedRecord struct {
	count int
	p     pending
}

// findPendingLocked looks a file of this run up by its netdisk path. The
// caller holds r.mu.
func (r *runner) findPendingLocked(remote string) (pending, bool) {
	for i := range r.plans {
		for j := range r.plans[i] {
			if r.plans[i][j].remote == remote {
				return r.plans[i][j], true
			}
		}
	}
	return pending{}, false
}

// unsayErrorLocked removes the errors of one local file from the run's errors,
// for failures a retry or a cancel took back. The caller holds r.mu.
func (r *runner) unsayErrorLocked(local string) {
	kept := r.res.Errors[:0]
	for _, fe := range r.res.Errors {
		if fe.Local == local {
			continue
		}
		kept = append(kept, fe)
	}
	r.res.Errors = kept
}

// retryFile puts a failed or canceled file back into the run, for the 继续上传
// button beside it: the count and the error the file ended in are taken back
// and the file is uploaded again in this same run, from its checkpoint when the
// client resumes parts. It returns at once: the upload runs on its own
// goroutine, and the run does not end before it is over.
func (r *runner) retryFile(remote string) error {
	r.mu.Lock()
	if r.ctx == nil || r.ctx.Err() != nil {
		r.mu.Unlock()
		return errors.New("备份已结束，无法继续上传这个文件")
	}
	if r.done {
		r.mu.Unlock()
		return errors.New("备份正在收尾，请稍后重新发起备份")
	}
	if r.retries[remote] {
		r.mu.Unlock()
		return errors.New("这个文件正在上传")
	}
	p, ok := r.findPendingLocked(remote)
	if !ok {
		r.mu.Unlock()
		return errors.New("这个文件这次没有上传计划，无法继续上传")
	}
	if _, held := r.held[remote]; held {
		// A paused file is uploaded by the run's own wait once its state
		// clears: there is nothing more to ask for.
		r.mu.Unlock()
		return nil
	}
	if p.drop {
		r.mu.Unlock()
		return errors.New("这个文件因冲突被跳过，无法继续上传")
	}
	if rec := r.failedRecords[remote]; rec != nil && rec.count > 0 {
		rec.count--
		if r.res.Failed > 0 {
			r.res.Failed--
		}
		r.unsayErrorLocked(rec.p.local)
	}
	if n := r.canceledCounts[remote]; n > 0 {
		r.canceledCounts[remote] = n - 1
		if r.res.Canceled > 0 {
			r.res.Canceled--
		}
	}
	if r.retries == nil {
		r.retries = map[string]bool{}
	}
	r.retries[remote] = true
	r.retryWG.Add(1)
	r.mu.Unlock()
	r.ctrl.signal()
	p.retry = true
	go func() {
		defer r.retryWG.Done()
		defer func() {
			r.mu.Lock()
			delete(r.retries, remote)
			r.mu.Unlock()
			r.ctrl.signal()
		}()
		r.emit(Progress{Folder: p.folder, File: p.rel, Remote: p.remote, Total: p.size, Encrypted: p.encrypt,
			Phase: phaseUpload, Note: "正在上传"})
		dir := path.Dir(p.remote)
		// The directory may have failed the first time round: forget that
		// failure, so that this try makes it again instead of reading the
		// cached one.
		r.dirMu.Lock()
		delete(r.dirErr, dir)
		r.dirMu.Unlock()
		if err := r.ensureDir(r.ctx, dir); err != nil {
			if r.ctx.Err() != nil {
				return
			}
			r.addError(FileError{Local: p.local, Remote: dir, Err: err})
			r.failedFile(p, "无法创建云端目录", err.Error())
			return
		}
		r.work(r.ctx, p)
	}()
	return nil
}

// discardFailed takes a failed file out of the run's failures, for the 取消上传
// button beside a failed row: it is no longer a failure of this run but a file
// the user dropped, its error goes with it, and nothing is written to the
// state, so the next run tries it again.
func (r *runner) discardFailed(remote string) error {
	r.mu.Lock()
	rec := r.failedRecords[remote]
	if rec == nil || rec.count == 0 {
		r.mu.Unlock()
		return nil
	}
	rec.count--
	if r.res.Failed > 0 {
		r.res.Failed--
	}
	r.unsayErrorLocked(rec.p.local)
	r.res.Canceled++
	if r.canceledCounts == nil {
		r.canceledCounts = map[string]int{}
	}
	r.canceledCounts[remote]++
	p := rec.p
	r.mu.Unlock()
	r.emit(Progress{Folder: p.folder, File: p.rel, Remote: p.remote, Total: p.size, Encrypted: p.encrypt,
		Phase: phaseCancel, Note: noteCanceled})
	return nil
}

// addError collects an error of the run.
func (r *runner) addError(e FileError) {
	if e.Err == nil {
		e.Err = errors.New("backup: unknown error")
	}
	r.mu.Lock()
	r.res.Errors = append(r.res.Errors, e)
	r.mu.Unlock()
}

// emit reports a progress event with the counters as they are now. It is
// called from worker goroutines; report must be safe for concurrent use. The
// snapshot and the callback happen under emitMu, so reports reach the caller in
// the order the counters grew: a caller that computes progress from them sees
// a value that only stays or grows, even when a slow worker reports late.
func (r *runner) emit(p Progress) {
	if r.report == nil {
		return
	}
	r.emitMu.Lock()
	defer r.emitMu.Unlock()
	r.mu.Lock()
	p.Files, p.Uploaded, p.Skipped, p.Failed = r.files, r.res.Uploaded, r.res.Skipped, r.res.Failed
	p.Planned, p.Paused, p.Canceled = r.planned, len(r.held), r.res.Canceled
	r.mu.Unlock()
	r.report(p)
}
