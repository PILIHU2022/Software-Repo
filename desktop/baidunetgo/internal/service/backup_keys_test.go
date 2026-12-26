package service

import (
	"strings"
	"testing"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/pgp"
)

// TestSignerSurvivesRestartWithSavedPassphrase guards the persisted signer key:
// ImportBackupKey stores the armored private key as supplied (usually protected
// by a passphrase) and seals the passphrase beside it. A new core must unlock
// the key with that saved passphrase, otherwise the signer silently disappears
// after every restart and signing backups fail until it is imported again.
func TestSignerSurvivesRestartWithSavedPassphrase(t *testing.T) {
	dir := t.TempDir()
	s, err := New(Config{DataDir: dir})
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	if _, err := s.GenerateBackupKeyPair("Signer", "signer@example.com", "signer-pass"); err != nil {
		t.Fatalf("GenerateBackupKeyPair: %v", err)
	}
	if st := s.BackupStatus(); st.Signer == nil {
		t.Fatal("signer missing before restart")
	}

	s2, err := New(Config{DataDir: dir})
	if err != nil {
		t.Fatalf("New after restart: %v", err)
	}
	st := s2.BackupStatus()
	if st.Signer == nil {
		t.Fatal("signer missing after restart; the saved passphrase did not unlock it")
	}
	if st.Signer.Fingerprint == "" {
		t.Error("restarted signer has no fingerprint")
	}
}

// TestImportRecipientDeduplicates checks that importing the same public key
// twice does not add a second copy to the recipients file or the status, so
// the Android dialog can report a duplicate instead of growing the list.
func TestImportRecipientDeduplicates(t *testing.T) {
	dir := t.TempDir()
	s, err := New(Config{DataDir: dir})
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	pub, err := s.GenerateBackupKeyPair("Recipient", "recipient@example.com", "")
	if err != nil {
		t.Fatalf("GenerateBackupKeyPair: %v", err)
	}
	if err := s.ImportBackupKey("recipient", pub, ""); err != nil {
		t.Fatalf("first ImportBackupKey: %v", err)
	}
	if st := s.BackupStatus(); len(st.Recipients) != 1 {
		t.Fatalf("recipients after first import = %d, want 1", len(st.Recipients))
	}
	if err := s.ImportBackupKey("recipient", pub, ""); err != nil {
		t.Fatalf("duplicate ImportBackupKey: %v", err)
	}
	st := s.BackupStatus()
	if len(st.Recipients) != 1 {
		t.Fatalf("recipients after duplicate import = %d, want 1", len(st.Recipients))
	}
	if st.Recipients[0].Fingerprint == "" {
		t.Error("recipient has no fingerprint")
	}

	// Removing by short key ID works on a fresh service too, without relying
	// on a key cache loaded by an earlier status call.
	s2, err := New(Config{DataDir: dir})
	if err != nil {
		t.Fatalf("New after restart: %v", err)
	}
	if err := s2.RemoveBackupKey("recipient", st.Recipients[0].ID); err != nil {
		t.Fatalf("RemoveBackupKey on fresh service: %v", err)
	}
	if st := s2.BackupStatus(); len(st.Recipients) != 0 {
		t.Fatalf("recipients after remove = %d, want 0", len(st.Recipients))
	}
}

// TestGenerateBackupKeyPairWithAlgorithm covers the optional algorithm field:
// absent/empty means the PQC (v6) default, rsa3072 and ed25519 are the v4
// profiles for tools that predate RFC 9580, and an unknown name is refused.
func TestGenerateBackupKeyPairWithAlgorithm(t *testing.T) {
	for _, tc := range []struct {
		algorithm string
		version   int
	}{
		{"", 6},
		{"pqc", 6},
		{"rsa3072", 4},
		{"ed25519", 4},
	} {
		t.Run("algorithm="+tc.algorithm, func(t *testing.T) {
			dir := t.TempDir()
			s, err := New(Config{DataDir: dir})
			if err != nil {
				t.Fatalf("New: %v", err)
			}
			pub, err := s.GenerateBackupKeyPairWithAlgorithm("Algo Signer", "algo@example.com", "algo-pass", tc.algorithm)
			if err != nil {
				t.Fatalf("GenerateBackupKeyPairWithAlgorithm: %v", err)
			}
			keys, err := pgp.ReadPublicKeys(strings.NewReader(pub))
			if err != nil {
				t.Fatalf("ReadPublicKeys: %v", err)
			}
			if got := keys[0].PrimaryKey.Version; got != tc.version {
				t.Fatalf("public key version = %d, want %d", got, tc.version)
			}
			if st := s.BackupStatus(); st.Signer == nil {
				t.Fatal("algorithm selection did not import the signer")
			}
		})
	}

	// The three-argument entry point keeps the PQC default.
	s, err := New(Config{DataDir: t.TempDir()})
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	pub, err := s.GenerateBackupKeyPair("Default Signer", "default@example.com", "default-pass")
	if err != nil {
		t.Fatalf("GenerateBackupKeyPair: %v", err)
	}
	if keys, err := pgp.ReadPublicKeys(strings.NewReader(pub)); err != nil || keys[0].PrimaryKey.Version != 6 {
		t.Fatalf("GenerateBackupKeyPair default is not PQC v6: keys=%v err=%v", keys, err)
	}

	if _, err := s.GenerateBackupKeyPairWithAlgorithm("Bad", "bad@example.com", "bad-pass", "rsa4096"); err == nil {
		t.Fatal("unknown algorithm name was accepted")
	}
}
