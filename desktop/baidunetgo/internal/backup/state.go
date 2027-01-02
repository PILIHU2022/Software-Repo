package backup

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

// StateVersion is the version of the state file this package writes. A state
// of another version is discarded by LoadState, which costs one full run and
// never loses data.
const StateVersion = 1

// UploadState is the provider-side resume state of one upload, mirroring the
// upload session of a resumable client (see ResumableUploader): the checksums
// of the uploaded file and the parts the netdisk already has of it. Size and
// Mtime describe the file actually being uploaded (the staging ciphertext for
// an encrypted upload), so that a client can tell whether an earlier session
// is still about the same bytes.
type UploadState struct {
	Size   int64    `json:"size"`
	Mtime  int64    `json:"mtime"` // of the file the checksums are of, UnixNano
	MD5    string   `json:"md5"`
	Slice  string   `json:"slice"`
	CRC32  uint32   `json:"crc32"`
	Blocks []string `json:"blocks,omitempty"`
	// ID is the upload's at the netdisk, and Parts the MD5 it gave each part
	// sent, "" for those not sent yet.
	ID    string   `json:"id,omitempty"`
	Parts []string `json:"parts,omitempty"`
}

// UploadCheckpoint is one upload that did not finish, keyed by the absolute
// local path of its source file. It remembers the source file's plaintext
// size and modification time beside the client's UploadState, so that a
// changed file never resumes an old session. For an encrypted upload it also
// names the staging ciphertext the state belongs to: CipherSize and
// CipherMtime are the staging file's size and modification time, and a
// staging file that no longer matches them must not be resumed.
type UploadCheckpoint struct {
	Remote  string `json:"remote"`
	Size    int64  `json:"size"`     // local plaintext size
	ModNano int64  `json:"mod_nano"` // local plaintext mtime, UnixNano
	// CipherSize and CipherMtime are the staged ciphertext's size and mtime,
	// UnixNano, and are zero for a plain upload.
	CipherSize  int64       `json:"cipher_size,omitempty"`
	CipherMtime int64       `json:"cipher_mtime,omitempty"`
	State       UploadState `json:"state"`
}

// LocalMD5Entry is the cached plaintext MD5 of one local file. It is only
// trusted while the file's size and modification time still match, so a
// changed file hashes again.
type LocalMD5Entry struct {
	MD5     string    `json:"md5"`
	Size    int64     `json:"size"`
	ModNano int64     `json:"mod_nano"`
	At      time.Time `json:"at"`
}

// Entry is what the last successful upload of a file left behind, so that the
// next run can tell whether the file changed.
type Entry struct {
	Size    int64     `json:"size"`
	ModNano int64     `json:"mod_nano"` // modification time, UnixNano
	Remote  string    `json:"remote"`   // netdisk path uploaded to, .gpg suffix included
	At      time.Time `json:"at"`       // when it was uploaded
	// MD5 is the lowercase hex MD5 of the local plaintext file (never of the
	// encrypted .gpg copy). Empty means a state written before MD5 dedup; the
	// next run fills it in.
	MD5 string `json:"md5,omitempty"`
}

// WhitelistEntry is what the state knows about one file content that is
// confirmed backed up: which netdisk paths hold it and when it was last
// confirmed there. It is keyed by the lowercase hex MD5 of the plaintext, and
// the netdisk paths are kept per entry so that a content is only skipped for
// the paths it was really uploaded or compared to.
type WhitelistEntry struct {
	Size    int64     `json:"size,omitempty"`    // local plaintext size
	Remotes []string  `json:"remotes,omitempty"` // netdisk paths known to hold the content, ascending and unique
	Source  string    `json:"source,omitempty"`  // what the last confirmation was: "md5" (content compared) or "upload" (file uploaded)
	At      time.Time `json:"at"`                // when the content was last confirmed or written
}

// Decision is one conflict the caller chose to skip. It is remembered so that
// the same conflict is not put to the caller again, and it holds both sides as
// they were at that moment: as soon as either side changes, the conflict is a
// new one and the caller is asked again.
type Decision struct {
	Remote    string `json:"remote"`     // netdisk path the decision was made for
	LocalMD5  string `json:"local_md5"`  // the local plaintext MD5 then
	RemoteMD5 string `json:"remote_md5"` // the netdisk's MD5 then (.gpg ciphertext when encrypted)
	// RemoteSize and RemoteMTime are the netdisk's size and modification time
	// then, the time in Unix seconds as the netdisk reports it.
	RemoteSize  int64     `json:"remote_size"`
	RemoteMTime int64     `json:"remote_mtime"`
	Encrypted   bool      `json:"encrypted"` // whether the run encrypted then
	At          time.Time `json:"at"`        // when the decision was made
}

// State is the record of a run, keyed by absolute local path. It is a cache,
// not a source of truth: losing it only makes the next run upload everything
// again, and never deletes anything.
type State struct {
	Version int              `json:"version"`
	Entries map[string]Entry `json:"entries"`
	// RemoteMD5 caches the MD5 of every file under the netdisk backup
	// directories, keyed by its full netdisk path. A run refreshes it from a
	// fresh listing, so a change made from another device is noticed.
	RemoteMD5 map[string]string `json:"remote_md5,omitempty"`
	// Decisions holds the conflicts the caller chose to skip, keyed by absolute
	// local path. A run that finds the same conflict again (same remote file,
	// same local content) leaves the file alone without asking.
	Decisions map[string]Decision `json:"decisions,omitempty"`
	// Whitelist records the MD5s of file contents the run has confirmed are
	// already backed up, keyed by lowercase hex MD5. Each entry names the
	// netdisk paths that hold the content, so a file whose state entry was
	// lost or whose mtime changed is skipped without uploading it again, and
	// the same content uploaded to two paths is recorded for each of them.
	Whitelist map[string]WhitelistEntry `json:"whitelist,omitempty"`
	// Uploads holds the unfinished uploads of earlier runs, keyed by the
	// absolute local path of the source file, so that the next run goes on
	// where it stopped instead of sending the file again.
	Uploads map[string]UploadCheckpoint `json:"uploads,omitempty"`
	// LocalMD5 caches the plaintext MD5 of local files, keyed by absolute
	// local path, so that a file whose mtime changed but whose content did
	// not need not be read again just to hash it.
	LocalMD5 map[string]LocalMD5Entry `json:"local_md5,omitempty"`
}

// NewState returns an empty state.
func NewState() *State {
	return &State{
		Version:   StateVersion,
		Entries:   map[string]Entry{},
		RemoteMD5: map[string]string{},
		Decisions: map[string]Decision{},
		Whitelist: map[string]WhitelistEntry{},
		Uploads:   map[string]UploadCheckpoint{},
		LocalMD5:  map[string]LocalMD5Entry{},
	}
}

// LoadState reads a state file. A missing, unreadable, corrupt or
// version-mismatched file is not an error: the returned state is empty and the
// next run is a full one.
func LoadState(path string) *State {
	if path == "" {
		return NewState()
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return NewState()
	}
	var loaded State
	if err := json.Unmarshal(data, &loaded); err != nil || loaded.Version != StateVersion {
		return NewState()
	}
	s := NewState()
	if loaded.Entries != nil {
		// Copy, so that a caller holding the decoded struct cannot share the map.
		s.Entries = loaded.Entries
	}
	if loaded.RemoteMD5 != nil {
		s.RemoteMD5 = loaded.RemoteMD5
	}
	if loaded.Decisions != nil {
		s.Decisions = loaded.Decisions
	}
	if loaded.Whitelist != nil {
		s.Whitelist = loaded.Whitelist
	}
	if loaded.Uploads != nil {
		s.Uploads = loaded.Uploads
	}
	if loaded.LocalMD5 != nil {
		s.LocalMD5 = loaded.LocalMD5
	}
	return s
}

// Clone returns a deep copy of s, its maps and the slices inside them
// included, so a caller can keep the snapshot while the run keeps changing s.
func (s *State) Clone() *State {
	if s == nil {
		return nil
	}
	out := &State{
		Version:   s.Version,
		Entries:   make(map[string]Entry, len(s.Entries)),
		RemoteMD5: make(map[string]string, len(s.RemoteMD5)),
		Decisions: make(map[string]Decision, len(s.Decisions)),
		Whitelist: make(map[string]WhitelistEntry, len(s.Whitelist)),
		Uploads:   make(map[string]UploadCheckpoint, len(s.Uploads)),
		LocalMD5:  make(map[string]LocalMD5Entry, len(s.LocalMD5)),
	}
	for k, v := range s.Entries {
		out.Entries[k] = v
	}
	for k, v := range s.RemoteMD5 {
		out.RemoteMD5[k] = v
	}
	for k, v := range s.Decisions {
		out.Decisions[k] = v
	}
	for k, v := range s.Whitelist {
		v.Remotes = append([]string(nil), v.Remotes...)
		out.Whitelist[k] = v
	}
	for k, v := range s.Uploads {
		v.State.Blocks = append([]string(nil), v.State.Blocks...)
		v.State.Parts = append([]string(nil), v.State.Parts...)
		out.Uploads[k] = v
	}
	for k, v := range s.LocalMD5 {
		out.LocalMD5[k] = v
	}
	return out
}

// AddWhitelist records that the content whose lowercase hex MD5 is md5hex is
// backed up at the netdisk path remote. An empty md5hex or remote is ignored.
// Other paths already recorded for the content are kept, the paths stay unique
// and in ascending order, a non-zero size replaces the remembered one, and
// source and at describe the latest confirmation.
//
// Like the rest of State, it has no lock of its own: the runner calls it under
// its mutex, and a caller using it directly must not race a run on the state.
func (s *State) AddWhitelist(md5hex, remote string, size int64, source string, at time.Time) {
	if s == nil {
		return
	}
	md5hex = strings.ToLower(strings.TrimSpace(md5hex))
	if md5hex == "" || remote == "" {
		return
	}
	if s.Whitelist == nil {
		s.Whitelist = map[string]WhitelistEntry{}
	}
	e := s.Whitelist[md5hex]
	if size != 0 {
		e.Size = size
	}
	e.Remotes = addWhitelistRemote(e.Remotes, remote)
	if source != "" {
		e.Source = source
	}
	if !at.IsZero() {
		e.At = at
	}
	s.Whitelist[md5hex] = e
}

// addWhitelistRemote inserts remote into the ascending, unique remotes list.
func addWhitelistRemote(remotes []string, remote string) []string {
	i := sort.SearchStrings(remotes, remote)
	if i < len(remotes) && remotes[i] == remote {
		return remotes
	}
	remotes = append(remotes, "")
	copy(remotes[i+1:], remotes[i:])
	remotes[i] = remote
	return remotes
}

// RemoveWhitelistRemote forgets that any content is backed up at the netdisk
// path remote, after that copy was deleted from the netdisk. Other paths of a
// content are kept in their ascending, unique order, and a content left with
// no paths is removed from the whitelist altogether. An empty remote is
// ignored.
//
// Like AddWhitelist, it has no lock of its own: the runner calls it under its
// mutex, and a caller using it directly must not race a run on the state.
func (s *State) RemoveWhitelistRemote(remote string) {
	if s == nil || remote == "" || len(s.Whitelist) == 0 {
		return
	}
	for md5hex, e := range s.Whitelist {
		kept := e.Remotes[:0]
		for _, r := range e.Remotes {
			if r != remote {
				kept = append(kept, r)
			}
		}
		if len(kept) == len(e.Remotes) {
			continue
		}
		if len(kept) == 0 {
			delete(s.Whitelist, md5hex)
			continue
		}
		e.Remotes = kept
		s.Whitelist[md5hex] = e
	}
}

// whitelistCovers reports whether the state records the content md5hex as
// backed up at the netdisk path remote. A content confirmed at another path
// does not cover this one: the file still has to be uploaded there.
func (s *State) whitelistCovers(md5hex, remote string) bool {
	if s == nil || md5hex == "" || remote == "" {
		return false
	}
	e, ok := s.Whitelist[strings.ToLower(md5hex)]
	if !ok {
		return false
	}
	for _, r := range e.Remotes {
		if r == remote {
			return true
		}
	}
	return false
}

// Save writes the state to path atomically (a temporary file in the same
// directory, then a rename) with mode 0600, making the directory if needed.
// The caller's State is not modified beyond a version fixup.
func (s *State) Save(path string) error {
	if s == nil {
		return errors.New("backup: save: nil state")
	}
	if path == "" {
		return errors.New("backup: save: empty state path")
	}
	s.Version = StateVersion
	if s.Entries == nil {
		s.Entries = map[string]Entry{}
	}
	if s.RemoteMD5 == nil {
		s.RemoteMD5 = map[string]string{}
	}
	if s.Decisions == nil {
		s.Decisions = map[string]Decision{}
	}
	if s.Whitelist == nil {
		s.Whitelist = map[string]WhitelistEntry{}
	}
	if s.Uploads == nil {
		s.Uploads = map[string]UploadCheckpoint{}
	}
	if s.LocalMD5 == nil {
		s.LocalMD5 = map[string]LocalMD5Entry{}
	}
	data, err := json.MarshalIndent(s, "", "  ")
	if err != nil {
		return err
	}
	data = append(data, '\n')

	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, ".backup-state-*.tmp")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	// Remove the temporary file on every path that did not rename it into
	// place; after a successful rename this removes nothing.
	defer os.Remove(tmpName)

	if _, err := tmp.Write(data); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Chmod(0o600); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Sync(); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return os.Rename(tmpName, path)
}
