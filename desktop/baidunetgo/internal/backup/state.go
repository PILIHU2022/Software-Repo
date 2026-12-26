package backup

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"time"
)

// StateVersion is the version of the state file this package writes. A state
// of another version is discarded by LoadState, which costs one full run and
// never loses data.
const StateVersion = 1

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
}

// NewState returns an empty state.
func NewState() *State {
	return &State{
		Version:   StateVersion,
		Entries:   map[string]Entry{},
		RemoteMD5: map[string]string{},
		Decisions: map[string]Decision{},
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
	return s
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
