package service

import (
	"errors"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"strings"
	"unicode"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/pgp"
)

const backupSignersFile = "backup-signers.asc"

// backupSignerEntry is one private signing key and its user metadata. Key is
// left locked when Passphrase is wrong or missing, so the key still appears in
// the list with CanSign false instead of disappearing.
type backupSignerEntry struct {
	Key         pgp.Key
	Armor       string
	Fingerprint string
	Passphrase  string
	Label       string
	Trusted     bool
	CanSign     bool
}

// ImportBackupKeyWithLabel imports a recipient or one or more private signing
// keys. A non-empty label names the first imported signing key; labels are
// user metadata and never replace the key's own User ID name.
func (s *Service) ImportBackupKeyWithLabel(kind, data, passphrase, label string) error {
	return s.importBackupKey(kind, data, passphrase, label)
}

// importBackupSigners adds or updates private signing keys. Existing labels
// and trust choices are kept when a key is imported again. forceSelect is used
// by key generation: a newly generated key becomes the selected signer even
// when another key was selected before.
func (s *Service) importBackupSigners(dir, data, passphrase, label string, forceSelect bool) error {
	parsed, err := pgp.ReadPrivateKeyEntries(strings.NewReader(data), passphrase)
	if err != nil {
		if errors.Is(err, pgp.ErrNotPrivateKey) {
			return errors.New("签名密钥需要私钥")
		}
		return fmt.Errorf("无法读取私钥：%w", err)
	}
	label = strings.TrimSpace(label)

	b := &s.backup
	b.mu.Lock()
	defer b.mu.Unlock()
	s.loadBackupKeysLocked()

	entries := append([]backupSignerEntry(nil), b.signers...)
	selected := b.selectedSigner
	firstImported := ""
	firstSelectable := ""
	for _, parsedKey := range parsed {
		fingerprint := backupKeyFingerprint(parsedKey.Key)
		if fingerprint == "" {
			continue
		}
		entry := backupSignerEntry{
			Key:         parsedKey.Key,
			Armor:       parsedKey.Armor,
			Fingerprint: fingerprint,
			Passphrase:  passphrase,
			Trusted:     true,
			CanSign:     pgp.CanSign(parsedKey.Key),
		}
		index := signerIndex(entries, fingerprint)
		if index >= 0 {
			// Re-importing updates the private key material and password but
			// keeps the user's label and trust choice.
			entry.Label = entries[index].Label
			entry.Trusted = entries[index].Trusted
			entries[index] = entry
		} else {
			entries = append(entries, entry)
			index = len(entries) - 1
		}
		if label != "" && firstImported == "" {
			entries[index].Label = label
		}
		if firstImported == "" {
			firstImported = fingerprint
		}
		if firstSelectable == "" && entries[index].Trusted && entries[index].CanSign {
			firstSelectable = fingerprint
		}
	}

	if forceSelect || b.signer == nil {
		if firstSelectable != "" {
			selected = firstSelectable
		} else if b.signer == nil {
			selected = ""
		}
	}
	selected = usableSignerFingerprint(entries, selected)
	if err := persistBackupSignerStateLocked(dir, entries, selected); err != nil {
		return err
	}
	b.signers = entries
	b.applySignerSelection(entries, selected)
	return nil
}

// SelectBackupSigner chooses a trusted, usable signing key by full fingerprint
// or by a unique short key ID.
func (s *Service) SelectBackupSigner(id string) error {
	b := &s.backup
	b.mu.Lock()
	defer b.mu.Unlock()
	s.loadBackupKeysLocked()

	index, err := resolveBackupSigner(b.signers, id)
	if err != nil {
		return err
	}
	entry := b.signers[index]
	if !entry.Trusted {
		return errors.New("该密钥已被标记为不信任，请先恢复信任")
	}
	if !entry.CanSign {
		return errors.New("该签名密钥无法解锁或没有可用的签名能力，请重新导入私钥")
	}
	if err := persistBackupSignerStateLocked(s.backupDir(), b.signers, entry.Fingerprint); err != nil {
		return err
	}
	b.applySignerSelection(b.signers, entry.Fingerprint)
	return nil
}

// SetBackupSignerLabel sets or clears (empty label) the user's name for a
// signing key. It does not change the key's own User ID name.
func (s *Service) SetBackupSignerLabel(id, label string) error {
	b := &s.backup
	b.mu.Lock()
	defer b.mu.Unlock()
	s.loadBackupKeysLocked()

	index, err := resolveBackupSigner(b.signers, id)
	if err != nil {
		return err
	}
	entries := append([]backupSignerEntry(nil), b.signers...)
	entries[index].Label = strings.TrimSpace(label)
	if err := persistBackupSignerStateLocked(s.backupDir(), entries, b.selectedSigner); err != nil {
		return err
	}
	b.signers = entries
	b.applySignerSelection(entries, b.selectedSigner)
	return nil
}

// SetBackupSignerTrust marks a signing key trusted or untrusted. Untrusting
// the selected key clears the selection; it never falls back silently, so the
// user has to choose another trusted key explicitly.
func (s *Service) SetBackupSignerTrust(id string, trusted bool) error {
	b := &s.backup
	b.mu.Lock()
	defer b.mu.Unlock()
	s.loadBackupKeysLocked()

	index, err := resolveBackupSigner(b.signers, id)
	if err != nil {
		return err
	}
	entries := append([]backupSignerEntry(nil), b.signers...)
	entries[index].Trusted = trusted
	selected := b.selectedSigner
	if !trusted && selected == entries[index].Fingerprint {
		selected = ""
	}
	if err := persistBackupSignerStateLocked(s.backupDir(), entries, selected); err != nil {
		return err
	}
	b.signers = entries
	b.applySignerSelection(entries, selected)
	return nil
}

// removeBackupSignerLocked removes one signing key by ID or fingerprint. An
// empty id keeps the old remove-all behavior. The caller holds b.mu.
func (s *Service) removeBackupSignerLocked(dir, id string) error {
	s.loadBackupKeysLocked()
	b := &s.backup
	entries := append([]backupSignerEntry(nil), b.signers...)
	selected := b.selectedSigner
	if strings.TrimSpace(id) == "" {
		entries = nil
		selected = ""
	} else {
		index, err := resolveBackupSigner(entries, id)
		if err != nil {
			return err
		}
		if selected == entries[index].Fingerprint {
			selected = ""
		}
		entries = append(entries[:index], entries[index+1:]...)
	}
	if err := persistBackupSignerStateLocked(dir, entries, selected); err != nil {
		return err
	}
	b.signers = entries
	b.applySignerSelection(entries, selected)
	return nil
}

// loadBackupSignersLocked loads all signing keys and the selected one. It
// migrates a legacy backup-signer.asc on first use and mirrors the effective
// selection into the old signer/signerPass fields used by backup runs.
func (s *Service) loadBackupSignersLocked(dir string) {
	entries, selected := loadBackupSignerStore(dir)
	b := &s.backup
	b.signers = entries
	b.applySignerSelection(entries, selected)
}

// applySignerSelection points the legacy signer fields at the selected key
// only while it is trusted and currently usable. The caller holds b.mu.
func (b *backupState) applySignerSelection(entries []backupSignerEntry, selected string) {
	b.signer, b.signerPass, b.selectedSigner = nil, "", ""
	for _, entry := range entries {
		if entry.Fingerprint != selected {
			continue
		}
		if !entry.Trusted || !entry.CanSign {
			return
		}
		b.signer, b.signerPass = entry.Key, entry.Passphrase
		b.selectedSigner = entry.Fingerprint
		return
	}
}

// signerStatusLocked makes the JSON view of every signing key. The selected
// flag never marks an untrusted or unusable key as active.
func (b *backupState) signerStatusLocked() ([]BackupSigner, *BackupSigner) {
	selected := ""
	if b.signer != nil {
		selected = backupKeyFingerprint(b.signer)
	}
	out := make([]BackupSigner, 0, len(b.signers))
	var current *BackupSigner
	for _, entry := range b.signers {
		info := signerInfo(entry)
		info.Selected = selected != "" && entry.Fingerprint == selected
		out = append(out, info)
		if info.Selected {
			selectedInfo := info
			current = &selectedInfo
		}
	}
	return out, current
}

// signerInfo converts one stored signer for the API.
func signerInfo(entry backupSignerEntry) BackupSigner {
	info := keyInfo(entry.Key)
	return BackupSigner{
		ID:          info.ID,
		Name:        info.Name,
		Email:       info.Email,
		Fingerprint: entry.Fingerprint,
		Label:       entry.Label,
		Trusted:     entry.Trusted,
		CanSign:     entry.CanSign,
	}
}

// loadBackupSignerStore reads the multi-signer file, or migrates the legacy
// single-signer file. Metadata lives in the sealed backup secret.
func loadBackupSignerStore(dir string) ([]backupSignerEntry, string) {
	secret, err := readBackupSecret(dir)
	if err != nil && !errors.Is(err, errNoBackupPass) {
		log.Printf("service: read backup signer metadata: %v", err)
	}
	secret = normalizeBackupSignerSecret(secret)
	selected := secret.SelectedSignerFingerprint

	if data, err := os.ReadFile(filepath.Join(dir, backupSignersFile)); err == nil {
		return parseBackupSignerFile(string(data), secret), selected
	} else if !errors.Is(err, os.ErrNotExist) {
		log.Printf("service: read backup signers: %v", err)
	}

	data, err := os.ReadFile(filepath.Join(dir, backupSignerFile))
	if err != nil {
		return nil, selected
	}
	entries := parseBackupSignerFile(string(data), secret)
	if len(entries) == 0 {
		return nil, ""
	}
	// The old format had exactly one signer and it was implicitly selected.
	selected = entries[0].Fingerprint
	selected = usableSignerFingerprint(entries, selected)
	if err := persistBackupSignerStateLocked(dir, entries, selected); err != nil {
		log.Printf("service: migrate backup signer: %v", err)
	}
	return entries, selected
}

// parseBackupSignerFile parses one armored private key per block. A block
// whose saved passphrase no longer unlocks it stays listed with CanSign false.
func parseBackupSignerFile(data string, secret backupSecret) []backupSignerEntry {
	var entries []backupSignerEntry
	seen := make(map[string]bool)
	for _, block := range pgp.SplitArmoredKeyBlocks(data, true) {
		keys, err := pgp.ReadPublicKeys(strings.NewReader(block))
		if err != nil || len(keys) == 0 {
			continue
		}
		meta := keys[0]
		if meta.PrivateKey == nil {
			continue
		}
		fingerprint := backupKeyFingerprint(meta)
		if fingerprint == "" {
			continue
		}
		if seen[fingerprint] {
			continue
		}
		seen[fingerprint] = true
		passphrase, ok := secret.SignerPassphrases[fingerprint]
		if !ok {
			passphrase = secret.SignerPassphrase
		}
		entry := backupSignerEntry{
			Key:         meta,
			Armor:       strings.TrimSpace(block) + "\n",
			Fingerprint: fingerprint,
			Passphrase:  passphrase,
			Label:       secret.SignerLabels[fingerprint],
			Trusted:     !secret.SignerUntrusted[fingerprint],
		}
		key, err := pgp.ReadPrivateKey(strings.NewReader(block), passphrase)
		if err == nil {
			entry.Key = key
			entry.CanSign = pgp.CanSign(key)
		}
		entries = append(entries, entry)
	}
	return entries
}

// persistBackupSignerStateLocked writes the private key blocks and merges
// their metadata into the sealed secret. The legacy backup-signer.asc is kept
// in sync with the active selection (and removed when nothing is selected) so
// older readers pairing backup-signer.asc with SignerPassphrase stay consistent.
// The sealed metadata is written last; key files are written atomically so a
// reader never sees a half-written keyring. The caller holds b.mu.
func persistBackupSignerStateLocked(dir string, entries []backupSignerEntry, selected string) error {
	if dir == "" {
		return errors.New("假网盘不保存任何文件")
	}
	secret, err := readBackupSecret(dir)
	if err != nil && !errors.Is(err, errNoBackupPass) {
		return err
	}
	secret.SignerPassphrases = nil
	secret.SignerLabels = nil
	secret.SignerUntrusted = nil
	secret.SelectedSignerFingerprint = selected
	secret.SignerPassphrase = ""

	selectedArmor := ""
	if len(entries) > 0 {
		secret.SignerPassphrases = make(map[string]string, len(entries))
		for _, entry := range entries {
			secret.SignerPassphrases[entry.Fingerprint] = entry.Passphrase
			if entry.Label != "" {
				if secret.SignerLabels == nil {
					secret.SignerLabels = make(map[string]string)
				}
				secret.SignerLabels[entry.Fingerprint] = entry.Label
			}
			if !entry.Trusted {
				if secret.SignerUntrusted == nil {
					secret.SignerUntrusted = make(map[string]bool)
				}
				secret.SignerUntrusted[entry.Fingerprint] = true
			}
			if entry.Fingerprint == selected {
				// Keep the old single-signer field pointing at the active key so
				// an older reader can still find its passphrase.
				secret.SignerPassphrase = entry.Passphrase
				selectedArmor = strings.TrimSpace(entry.Armor)
			}
		}
	}

	if selectedArmor != "" {
		if err := writePrivateKeyFileAtomic(filepath.Join(dir, backupSignerFile), selectedArmor+"\n"); err != nil {
			return err
		}
	} else if err := removeIfPresent(filepath.Join(dir, backupSignerFile)); err != nil {
		return err
	}

	if len(blocksForSigners(entries)) > 0 {
		content := strings.Join(blocksForSigners(entries), "\n\n") + "\n"
		if err := writePrivateKeyFileAtomic(filepath.Join(dir, backupSignersFile), content); err != nil {
			return err
		}
	} else if err := removeIfPresent(filepath.Join(dir, backupSignersFile)); err != nil {
		return err
	}
	return writeBackupSecret(dir, secret)
}

func blocksForSigners(entries []backupSignerEntry) []string {
	blocks := make([]string, 0, len(entries))
	for _, entry := range entries {
		if block := strings.TrimSpace(entry.Armor); block != "" {
			blocks = append(blocks, block)
		}
	}
	return blocks
}

// writePrivateKeyFileAtomic writes an armored private key file 0600 via a temp
// file and rename so readers never see a half-written keyring.
func writePrivateKeyFileAtomic(path, content string) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(filepath.Dir(path), ".backup-signer-*.tmp")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	defer os.Remove(tmpName)
	if _, err := tmp.WriteString(content); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Chmod(0o600); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return os.Rename(tmpName, path)
}

// normalizeBackupSignerSecret canonicalizes map keys read from JSON so short
// ID and fingerprint lookups are case- and whitespace-insensitive.
func normalizeBackupSignerSecret(secret backupSecret) backupSecret {
	secret.SelectedSignerFingerprint = normalizeKeyFingerprint(secret.SelectedSignerFingerprint)
	if len(secret.SignerPassphrases) > 0 {
		passphrases := make(map[string]string, len(secret.SignerPassphrases))
		for fingerprint, passphrase := range secret.SignerPassphrases {
			if key := normalizeKeyFingerprint(fingerprint); key != "" {
				passphrases[key] = passphrase
			}
		}
		secret.SignerPassphrases = passphrases
	}
	if len(secret.SignerLabels) > 0 {
		labels := make(map[string]string, len(secret.SignerLabels))
		for fingerprint, label := range secret.SignerLabels {
			if key := normalizeKeyFingerprint(fingerprint); key != "" {
				labels[key] = label
			}
		}
		secret.SignerLabels = labels
	}
	if len(secret.SignerUntrusted) > 0 {
		untrusted := make(map[string]bool, len(secret.SignerUntrusted))
		for fingerprint, deny := range secret.SignerUntrusted {
			if key := normalizeKeyFingerprint(fingerprint); key != "" {
				untrusted[key] = deny
			}
		}
		secret.SignerUntrusted = untrusted
	}
	return secret
}

// resolveBackupSigner accepts a full fingerprint (case-insensitive, optional
// whitespace) or a unique eight-digit short key ID.
func resolveBackupSigner(entries []backupSignerEntry, id string) (int, error) {
	query := normalizeKeyFingerprint(id)
	if query == "" {
		return -1, errors.New("请指定签名密钥")
	}
	for i, entry := range entries {
		if entry.Fingerprint == query {
			return i, nil
		}
	}
	if len(query) != 8 || !isHexString(query) {
		return -1, errors.New("没有这个签名密钥")
	}
	match := -1
	for i, entry := range entries {
		if signerShortID(entry) == query {
			if match >= 0 {
				return -1, errors.New("存在多个签名密钥使用相同的短 ID，请使用完整指纹")
			}
			match = i
		}
	}
	if match < 0 {
		return -1, errors.New("没有这个签名密钥")
	}
	return match, nil
}

// normalizeKeyFingerprint removes display whitespace and a 0x prefix, then
// upper-cases the value.
func normalizeKeyFingerprint(value string) string {
	value = strings.TrimSpace(value)
	value = strings.Map(func(r rune) rune {
		if unicode.IsSpace(r) {
			return -1
		}
		return r
	}, value)
	value = strings.ToUpper(value)
	value = strings.TrimPrefix(value, "0X")
	return value
}

func isHexString(value string) bool {
	for _, r := range value {
		if (r < '0' || r > '9') && (r < 'A' || r > 'F') {
			return false
		}
	}
	return true
}

func backupKeyFingerprint(key pgp.Key) string {
	if key == nil || key.PrimaryKey == nil {
		return ""
	}
	return keyInfo(key).Fingerprint
}

func signerIndex(entries []backupSignerEntry, fingerprint string) int {
	for i, entry := range entries {
		if entry.Fingerprint == fingerprint {
			return i
		}
	}
	return -1
}

func signerShortID(entry backupSignerEntry) string {
	if entry.Key == nil || entry.Key.PrimaryKey == nil {
		return ""
	}
	return shortKeyID(entry.Key.PrimaryKey.KeyId)
}

// usableSignerFingerprint keeps a selection only while that entry exists, is
// trusted and can actually sign.
func usableSignerFingerprint(entries []backupSignerEntry, selected string) string {
	if selected == "" {
		return ""
	}
	index := signerIndex(entries, selected)
	if index < 0 || !entries[index].Trusted || !entries[index].CanSign {
		return ""
	}
	return selected
}

func removeIfPresent(path string) error {
	if err := os.Remove(path); err != nil && !errors.Is(err, os.ErrNotExist) {
		log.Printf("service: remove %s: %v", path, err)
		return err
	}
	return nil
}
