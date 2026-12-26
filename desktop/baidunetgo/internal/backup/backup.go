// Package backup mirrors local folders into a netdisk destination. It uploads
// only what changed since the last run, optionally encrypting every file on the
// way, creates the netdisk folders as they are needed, uploads several files at
// once, reports progress as it goes, and stops when its context is canceled.
// It never deletes anything, locally or on the netdisk.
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
	// DefaultParallel is how many uploads run at once when Config.Parallel is
	// zero or negative.
	DefaultParallel = 2
	// MaxParallel caps Config.Parallel.
	MaxParallel = 4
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
	// Parallel is how many uploads run at once: 0 means DefaultParallel, and
	// values are clamped to 1..MaxParallel.
	Parallel int `json:"parallel,omitempty"`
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
	// Uploaded, Skipped and Failed count the files finished so far.
	Files     int
	Uploaded  int
	Skipped   int
	Failed    int
	Encrypted bool
	// Planned is how many files the run's walk found, once it has finished: 0
	// while the walk still runs, and the number the caller counts its remaining
	// files against. Paused and Canceled count the files the user held back or
	// dropped from this run (see Control); a canceled file is not a failure,
	// and a paused one is still to come.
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
// each file is encrypted into a temporary file under os.TempDir() and uploaded
// with a ".gpg" suffix, and the temporary file is removed whether the upload
// worked or not.
//
// The run has two phases: it walks every folder first, collecting the files to
// upload and the conflicts of what is already on the netdisk, then asks
// cfg.ResolveConflicts about all the conflicts at once, then makes the folders
// and uploads. Nothing is written to the netdisk before that answer, so a
// caller that cancels a dialog leaves both sides as they were.
//
// A failure of one file does not abort the run: it is collected in Result and
// left out of the state, so the next run retries it. An error from
// cfg.ResolveConflicts (or a wrong number of decisions) does abort it.
// Cancellation by ctx stops promptly, keeps what was done, and returns ctx.Err()
// (context.Canceled), with the partial result.
//
// st is written from worker goroutines while Run is in flight: the caller must
// not touch it until Run returns, then save it (State.Save).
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
	return r.run(ctx)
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
	// ask is the index of the file in the run's conflict list, or -1 when its
	// upload needs no decision. A conflict that is resolved to a skip is
	// dropped instead of uploaded (see runner.applyDecisions).
	ask  int
	drop bool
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

	mu    sync.Mutex // guards st, res and the counters below
	res   Result
	files int // files the walk found so far, for Progress.Files
	// planned is files as it was when the walk finished, for Progress.Planned:
	// the size of the run the caller counts remaining files against.
	planned int
	// held is the files the user paused, by netdisk path: they stay out of the
	// uploads until the user resumes or cancels them, in this same run.
	held map[string]pending

	// The walk and the directory creation run in one goroutine.
	listings map[string]map[string]bool // known entries of a listed parent
	made     map[string]bool            // netdisk directories the run knows exist
	dirErr   map[string]error           // directories whose creation failed
	// listed holds the netdisk directories whose listing this run got from the
	// netdisk rather than from the cache, so that a directory whose listing
	// failed is never judged for conflicts on what the cache remembers.
	listed map[string]bool

	// fresh is the netdisk backup directory's files, listed once at the start
	// of the run, keyed by full netdisk path. It is read-only after the build.
	fresh map[string]remoteMeta
}

// run walks and uploads every configured folder.
func (r *runner) run(ctx context.Context) (Result, error) {
	type job struct {
		local   string // absolute local root
		base    string // netdisk directory it mirrors into
		encrypt bool   // whether this folder's files are encrypted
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
		jobs = append(jobs, job{local: abs, base: base, encrypt: r.cfg.encrypts(f)})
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

	// Phase one: walk every folder and collect what is to be uploaded, with the
	// conflicts of what another device put on the netdisk kept apart. Uploading
	// starts only after the caller has answered about all of them, so that the
	// run makes the netdisk change in one go (and files found in the last
	// folder are not already overwritten while the caller is still deciding
	// about the first).
	var plans []folderPlan
	var conflicts []Conflict
	for _, j := range jobs {
		if ctx.Err() != nil {
			break
		}
		r.mu.Lock()
		r.res.Folders++
		r.mu.Unlock()
		plan, err := r.scan(ctx, j.local, j.base, j.encrypt, &conflicts)
		if err != nil {
			// Only cancellation stops the walk; file failures were collected
			// as they happened.
			break
		}
		plans = append(plans, plan)
	}
	if err := ctx.Err(); err != nil {
		return r.result(), err
	}
	// The walk is over, so the run now knows how many files it found: from here
	// on every report carries it, which is what the caller counts its remaining
	// files against (the conflict question included, since it is asked after the
	// whole walk).
	r.mu.Lock()
	r.planned = r.files
	r.mu.Unlock()

	// Phase two: one answer for all the conflicts, then the uploads.
	if len(conflicts) > 0 {
		r.emit(Progress{Phase: phaseCompare, Note: fmt.Sprintf("发现 %d 个需要你确认的文件", len(conflicts))})
	}
	actions, remembered, err := r.resolve(ctx, conflicts)
	if err != nil {
		return r.result(), err
	}
	r.applyDecisions(plans, conflicts, actions, remembered)
	// Whatever the answer was, what follows is the writing half of the run.
	// It is said before the netdisk folders are made, which can take a while
	// and would otherwise leave the last phase (waiting for the caller, or
	// hashing) on screen while nothing is hashed or asked any more.
	r.emit(Progress{Phase: phaseUpload, Note: "正在上传"})
	for i := range plans {
		if err := ctx.Err(); err != nil {
			return r.result(), err
		}
		if err := r.uploadFolder(ctx, plans[i]); err != nil {
			// Only cancellation stops the run; file and folder failures were
			// collected as they happened.
			break
		}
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

// folderPlan is one folder's share of a run as the walk found it: the files it
// wants to upload, the conflicts among them included once the caller has
// decided about them.
type folderPlan []pending

// scan walks one folder, sorting its files into the ones the run uploads on its
// own and the ones whose netdisk copy is somebody else's, which are appended to
// conflicts (and asked about once all folders are walked). A conflict the
// caller already decided in an earlier run, unchanged on both sides, is skipped
// here and never reaches the conflict list.
func (r *runner) scan(ctx context.Context, local, base string, encrypt bool, conflicts *[]Conflict) (folderPlan, error) {
	files, err := r.walk(ctx, local, base, encrypt)
	if err != nil {
		return nil, err
	}
	for i := range files {
		p := &files[i]
		c, ok := r.conflict(*p)
		if !ok {
			continue
		}
		r.countConflict()
		if r.decided(c) {
			// The caller's answer still stands: the local file and the
			// netdisk copy are both as they were when it was given.
			r.skipConflict(*p, c, false)
			p.drop = true
			continue
		}
		p.ask = len(*conflicts)
		*conflicts = append(*conflicts, c)
	}
	return files, nil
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
// folder's uploads. Without a resolver every conflict is skipped, and nothing
// is remembered, so wiring one later asks again.
func (r *runner) applyDecisions(plans []folderPlan, conflicts []Conflict, actions []Action, remembered bool) {
	for pi := range plans {
		for fi := range plans[pi] {
			p := &plans[pi][fi]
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
	// listed and fresh belong to the goroutine that walks the folders (see the
	// runner's fields); the state is read under the mutex the workers use.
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
		if meta.md5 == "" || meta.md5 == p.md5 {
			return Conflict{}, false
		}
		// The state's MD5 is this app's own upload: another device (or another
		// person) put the copy that is there now. An entry without an MD5 (a
		// state written before MD5 dedup) cannot say, and counts as ours when
		// it is for this same netdisk path: calling it somebody else's would
		// turn the user's own edit of the file into a conflict whose default
		// answer (skip) blocks the edit on every run and is remembered.
		own := hasEntry && (entry.MD5 == "" || entry.MD5 == meta.md5) &&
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
		LocalMD5:      p.md5,
		RemoteSize:    meta.size,
		RemoteModTime: unixTime(meta.mtime),
		RemoteCreated: unixTime(meta.ctime),
		RemoteMD5:     meta.md5,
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
		d.LocalMD5 == c.LocalMD5 &&
		d.RemoteMD5 == c.RemoteMD5 &&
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
					out[p] = remoteMeta{md5: md5}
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
		out[p] = remoteMeta{md5: f.MD5, size: f.Size, ctime: f.CTime, mtime: f.MTime}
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

// uploadFolder backs up what a folder's plan has left after the decisions:
// the files no conflict was found for, and the ones the caller chose to
// overwrite. A conflict the caller chose to skip was dropped from the plan.
func (r *runner) uploadFolder(ctx context.Context, plan folderPlan) error {
	// Make the remote folders first, in a fixed order, and only for the
	// directories that hold something to upload.
	var todo []pending
	for _, p := range plan {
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
			if _, seen := r.dirErr[dir]; !seen {
				r.dirErr[dir] = err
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

// walk collects the files under local, in sorted order, reporting the ones
// already backed up unchanged and leaving those out.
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
			r.mu.Lock()
			r.files++
			r.res.Skipped++
			r.mu.Unlock()
			r.emit(Progress{Folder: local, File: rel, Remote: remote, Encrypted: encrypt,
				Phase: phaseSkip, Note: "符号链接，已跳过"})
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
		// The cheap check (the state against the netdisk's listing) decides
		// most unchanged files without reading one, but a run that does have
		// to read them can take a long while: say so before each one, so that
		// the UI can show what it is waiting for instead of a still list.
		r.emit(Progress{Folder: local, File: rel, Remote: remote, Total: pd.size, Encrypted: encrypt,
			Phase: phaseHash, Note: "正在算本机 MD5"})
		skip, md5hex, cerr := r.checkFile(pd)
		if cerr != nil {
			if ctx.Err() != nil {
				return ctx.Err()
			}
			// An unreadable local file: collect it and leave it out of the
			// state, so the next run retries it.
			r.addError(FileError{Local: p, Remote: remote, Err: cerr})
			r.failedFile(pd, "无法读取文件", cerr.Error())
			return nil
		}
		if skip {
			r.mu.Lock()
			r.res.Skipped++
			r.mu.Unlock()
			r.emit(Progress{Folder: local, File: rel, Remote: remote, Done: pd.size, Total: pd.size, Encrypted: encrypt,
				Phase: phaseSkip, Note: "内容未变，跳过"})
			return nil
		}
		pd.md5 = md5hex
		out = append(out, pd)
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

	// Fast path: the state says the file is unchanged, and the netdisk agrees
	// it still has what was uploaded. No MD5 is computed here. An entry for a
	// different netdisk name (encryption turned on or off since) does not
	// count: that file goes to another name and is uploaded again.
	if hasEntry && entry.Size == p.size && entry.ModNano == p.modNano && entry.MD5 != "" &&
		(entry.Remote == "" || entry.Remote == p.remote) {
		meta, present := r.fresh[p.remote]
		switch {
		case !present:
			// The netdisk gave no MD5 for this path at all, so trust the state.
			return true, "", nil
		case !p.encrypt:
			if meta.md5 == "" || meta.md5 == entry.MD5 {
				return true, "", nil
			}
		case encryptedCopyIsOurs(entry, meta.mtime):
			// Encrypted: the netdisk's MD5 is of the ciphertext, so the copy
			// cannot be compared with the local file. It is the app's own
			// upload only while the netdisk's time does not say it was written
			// after that upload (see encryptedCopyIsOurs); a newer .gpg copy
			// falls through to the hash and from there to the conflict check,
			// so the caller decides instead of it being overwritten silently.
			return true, "", nil
		}
	}

	md5hex, err = fileMD5(p.local)
	if err != nil {
		return false, "", err
	}
	if !p.encrypt {
		// The netdisk already has exactly this content under the target name
		// (another device uploaded it, or only the mtime changed locally).
		if meta, present := r.fresh[p.remote]; present && meta.md5 != "" && meta.md5 == md5hex {
			r.cacheSkip(p, md5hex)
			return true, md5hex, nil
		}
	} else if hasEntry && entry.MD5 == md5hex {
		// Same plaintext as the recorded upload, and the .gpg copy is there.
		// The copy still has to be plausibly that upload: a .gpg file written
		// after it is somebody else's, even though the plaintext is the same,
		// and belongs to the conflict check that follows (a skip here would
		// hide a cloud copy another device replaced).
		if meta, present := r.fresh[p.remote]; present && encryptedCopyIsOurs(entry, meta.mtime) {
			return true, md5hex, nil
		}
	}
	return false, md5hex, nil
}

// cacheSkip records the MD5 of a file skipped by content comparison, so a state
// written before MD5 dedup (or lost) takes the cheap path next time. It never
// changes an MD5 already known.
func (r *runner) cacheSkip(p pending, md5hex string) {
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
}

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
		r.upload(ctx, p)
		return
	}
	fctx, cancel := context.WithCancel(ctx)
	defer cancel()
	if state := r.ctrl.attach(p.remote, cancel); state != "" {
		// Paused or canceled while it waited for a free worker.
		cancel()
	}
	r.upload(fctx, p)
	r.ctrl.detach(p.remote)
}

// upload sends one file, encrypting it first when the run encrypts.
func (r *runner) upload(ctx context.Context, p pending) {
	if ctx.Err() != nil {
		r.stopped(p, 0, p.size)
		return
	}
	local := p.local
	var temp string
	if p.encrypt {
		var err error
		temp, err = r.encrypted(ctx, p)
		if err != nil {
			if ctx.Err() != nil {
				r.stopped(p, 0, p.size)
			} else {
				r.fail(p, err)
			}
			return
		}
		defer os.Remove(temp) // whether the upload works or not
		local = temp
	}
	// The client reports the bytes of this file from its own goroutine, so the
	// last report is kept under a lock: a stopped upload reports how far it got.
	var mu sync.Mutex
	var done, total int64
	err := r.cl.Upload(ctx, local, p.remote, func(d, t int64) {
		mu.Lock()
		done, total = d, t
		mu.Unlock()
		r.emit(Progress{Folder: p.folder, File: p.rel, Remote: p.remote, Done: d, Total: t, Encrypted: p.encrypt,
			Phase: phaseUpload, Note: "正在上传"})
	})
	if err != nil {
		if ctx.Err() != nil {
			// Canceled: not a failure of this file. It is either the run that
			// was stopped, or this one file that the user paused or canceled.
			mu.Lock()
			d, t := done, total
			mu.Unlock()
			r.stopped(p, d, t)
			return
		}
		r.fail(p, err)
		return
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
	r.res.Uploaded++
	r.res.Bytes += p.size
	r.mu.Unlock()
	r.emit(Progress{Folder: p.folder, File: p.rel, Remote: p.remote, Done: p.size, Total: p.size, Encrypted: p.encrypt,
		Phase: phaseUpload, Note: "正在上传"})
}

// encrypted writes p's file encrypted into a new temporary file in os.TempDir
// and returns its path. The file is unique to this upload and 0600.
func (r *runner) encrypted(ctx context.Context, p pending) (string, error) {
	tmp, err := os.CreateTemp("", TempPrefix+"*.gpg")
	if err != nil {
		return "", err
	}
	name := tmp.Name()
	src, err := os.Open(p.local)
	if err != nil {
		tmp.Close()
		os.Remove(name)
		return "", err
	}
	defer src.Close()
	err = r.enc(tmp, checkedReader{ctx: ctx, r: src}, r.pass)
	if cerr := tmp.Close(); err == nil {
		err = cerr
	}
	if err != nil {
		os.Remove(name)
		return "", err
	}
	return name, nil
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

// stopReason says why this file's upload was stopped by the user's per-file
// control; "" means nothing of the sort stopped it, so the run itself was
// canceled.
func (r *runner) stopReason(remote string) string {
	if r.ctrl == nil {
		return ""
	}
	return r.ctrl.reason(remote)
}

// stopped takes in an upload the user's per-file control stopped: a paused file
// is held for a resume, a canceled one is dropped from this run. It reports
// whether the user's buttons stopped it; false means the run itself was
// canceled, which is the run's business and not this file's.
func (r *runner) stopped(p pending, done, total int64) bool {
	switch r.stopReason(p.remote) {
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
	r.res.Canceled++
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
// resumed file is uploaded here, in the same run and from the beginning (the
// backup client has no part-level resume), and a canceled one is dropped. The
// run's own cancellation — the run-level 暂停 and 停止 — still ends it at once,
// with the paused files counted in Result.Paused.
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
		if len(r.pendingHeld()) == 0 {
			return nil
		}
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
// called from worker goroutines; report must be safe for concurrent use.
func (r *runner) emit(p Progress) {
	if r.report == nil {
		return
	}
	r.mu.Lock()
	p.Files, p.Uploaded, p.Skipped, p.Failed = r.files, r.res.Uploaded, r.res.Skipped, r.res.Failed
	p.Planned, p.Paused, p.Canceled = r.planned, len(r.held), r.res.Canceled
	r.mu.Unlock()
	r.report(p)
}
