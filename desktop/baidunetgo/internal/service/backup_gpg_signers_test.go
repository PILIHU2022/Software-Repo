package service

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/pgp"
)

type backupSignerFixture struct {
	name        string
	email       string
	pass        string
	public      string
	private     string
	fingerprint string
}

var (
	backupSignerFixturesOnce sync.Once
	backupSignerFixtures     []backupSignerFixture
	backupSignerFixturesErr  error
)

func testBackupSignerFixtures(t *testing.T) []backupSignerFixture {
	t.Helper()
	backupSignerFixturesOnce.Do(func() {
		for _, spec := range []struct {
			name, email, pass string
		}{
			{"Alice Signer", "alice-signer@example.com", ""},
			{"Bob Signer", "bob-signer@example.com", "bob-signer-pass"},
		} {
			public, private, err := pgp.GenerateKeyPairWithAlgorithm(
				spec.name, spec.email, spec.pass, string(pgp.AlgorithmEd25519),
			)
			if err != nil {
				backupSignerFixturesErr = err
				return
			}
			keys, err := pgp.ReadPublicKeys(strings.NewReader(public))
			if err != nil {
				backupSignerFixturesErr = err
				return
			}
			backupSignerFixtures = append(backupSignerFixtures, backupSignerFixture{
				name:        spec.name,
				email:       spec.email,
				pass:        spec.pass,
				public:      public,
				private:     private,
				fingerprint: keyInfo(keys[0]).Fingerprint,
			})
		}
	})
	if backupSignerFixturesErr != nil {
		t.Fatalf("generate signer fixtures: %v", backupSignerFixturesErr)
	}
	return backupSignerFixtures
}

// signerNamed returns the first signer whose identity name equals name, the
// name alone as the service reports it (Email carries the address).
func signerNamed(t *testing.T, signers []BackupSigner, name string) BackupSigner {
	t.Helper()
	for _, signer := range signers {
		if signer.Name == name {
			return signer
		}
	}
	t.Fatalf("signer named %q not found in %+v", name, signers)
	return BackupSigner{}
}

func signerStatusFor(t *testing.T, signers []BackupSigner, fingerprint string) BackupSigner {
	t.Helper()
	for _, signer := range signers {
		if signer.Fingerprint == fingerprint {
			return signer
		}
	}
	t.Fatalf("signer %s not found in %+v", fingerprint, signers)
	return BackupSigner{}
}

func TestBackupGPGSignersPersistSelectionAndLabel(t *testing.T) {
	fixtures := testBackupSignerFixtures(t)
	dir := t.TempDir()
	s, err := New(Config{DataDir: dir})
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	if err := s.SetBackupPassphrase("backup-pass"); err != nil {
		t.Fatalf("set backup passphrase: %v", err)
	}
	if err := s.ImportBackupKeyWithLabel("signer", fixtures[0].private, fixtures[0].pass, "Alice Custom"); err != nil {
		t.Fatalf("import first signer: %v", err)
	}
	if err := s.ImportBackupKey("signer", fixtures[1].private, fixtures[1].pass); err != nil {
		t.Fatalf("import second signer: %v", err)
	}

	st := s.BackupStatus()
	if len(st.Signers) != 2 {
		t.Fatalf("signers = %d, want 2", len(st.Signers))
	}
	first := signerStatusFor(t, st.Signers, fixtures[0].fingerprint)
	// Name is the key's own User ID, the same "Name <email>" the 密钥 page
	// already shows for recipients (BackupKey is a single wire contract);
	// Email repeats the address on its own and Label is kept apart.
	wantName := fixtures[0].name + " <" + fixtures[0].email + ">"
	if first.Name != wantName || first.Email != fixtures[0].email {
		t.Fatalf("first key identity = %q <%q>, want %q <%q>", first.Name, first.Email, wantName, fixtures[0].email)
	}
	// A label is metadata: the identity still names the key on its own.
	if got := signerNamed(t, st.Signers, wantName); got.Fingerprint != fixtures[0].fingerprint {
		t.Fatalf("signer named %q is %s, want %s", wantName, got.Fingerprint, fixtures[0].fingerprint)
	}
	if first.Label != "Alice Custom" {
		t.Fatalf("first label = %q, want Alice Custom", first.Label)
	}
	if !first.Trusted || !first.CanSign || !first.Selected {
		t.Fatalf("first signer flags = trusted:%v canSign:%v selected:%v", first.Trusted, first.CanSign, first.Selected)
	}
	second := signerStatusFor(t, st.Signers, fixtures[1].fingerprint)
	if second.Selected {
		t.Fatal("second signer was selected while the first was active")
	}
	if st.Signer == nil || st.Signer.Fingerprint != fixtures[0].fingerprint {
		t.Fatalf("active signer = %+v, want first fixture", st.Signer)
	}

	// Every required field is present in the wire JSON.
	wire, err := json.Marshal(st)
	if err != nil {
		t.Fatalf("marshal status: %v", err)
	}
	var decoded struct {
		Signers []map[string]any `json:"signers"`
	}
	if err := json.Unmarshal(wire, &decoded); err != nil {
		t.Fatalf("unmarshal status: %v", err)
	}
	if len(decoded.Signers) != 2 {
		t.Fatalf("wire signers = %d, want 2", len(decoded.Signers))
	}
	for _, field := range []string{"id", "fingerprint", "name", "email", "label", "trusted", "canSign", "selected"} {
		if _, ok := decoded.Signers[0][field]; !ok {
			t.Errorf("signer JSON lacks %q: %s", field, wire)
		}
	}

	if err := s.SelectBackupSigner(second.ID); err != nil {
		t.Fatalf("select second signer by short ID: %v", err)
	}
	st = s.BackupStatus()
	second = signerStatusFor(t, st.Signers, fixtures[1].fingerprint)
	if !second.Selected || st.Signer == nil || st.Signer.Fingerprint != fixtures[1].fingerprint {
		t.Fatalf("selected signer = %+v, want second fixture", st.Signer)
	}

	// Full fingerprints are accepted case-insensitively and with spaces.
	spaced := strings.ToLower(fixtures[1].fingerprint)
	if len(spaced) > 16 {
		spaced = spaced[:8] + " " + spaced[8:16] + " " + spaced[16:]
	}
	if err := s.SetBackupSignerLabel(spaced, "  Bob Work Key  "); err != nil {
		t.Fatalf("set label by fingerprint: %v", err)
	}

	s2, err := New(Config{DataDir: dir})
	if err != nil {
		t.Fatalf("New after restart: %v", err)
	}
	st = s2.BackupStatus()
	second = signerStatusFor(t, st.Signers, fixtures[1].fingerprint)
	if !second.Selected || second.Label != "Bob Work Key" {
		t.Fatalf("restarted signer = %+v, want selected label Bob Work Key", second)
	}
	if want := fixtures[1].name + " <" + fixtures[1].email + ">"; second.Name != want {
		t.Fatalf("custom label changed the key name to %q, want %q", second.Name, want)
	}
	if st.Signer == nil || st.Signer.Fingerprint != fixtures[1].fingerprint {
		t.Fatalf("restarted active signer = %+v, want second fixture", st.Signer)
	}
	if pass, err := readBackupPass(dir); err != nil || pass != "backup-pass" {
		t.Fatalf("backup passphrase after signer updates = %q, err=%v", pass, err)
	}

	s2.backup.mu.Lock()
	signer, pass := s2.backup.signer, s2.backup.signerPass
	s2.backup.mu.Unlock()
	var output bytes.Buffer
	if err := pgp.EncryptKeys(&output, strings.NewReader("signed after restart"), "backup-pass", nil, signer, pass); err != nil {
		t.Fatalf("restarted signer cannot sign: %v", err)
	}
}

func TestBackupGPGSignerTrustControlsSelection(t *testing.T) {
	fixtures := testBackupSignerFixtures(t)
	s, err := New(Config{DataDir: t.TempDir()})
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	if err := s.ImportBackupKey("signer", fixtures[0].public, ""); err == nil || !strings.Contains(err.Error(), "签名密钥需要私钥") {
		t.Fatalf("public key as signer error = %v, want private-key error", err)
	}
	for _, fixture := range fixtures {
		if err := s.ImportBackupKey("signer", fixture.private, fixture.pass); err != nil {
			t.Fatalf("import %s: %v", fixture.name, err)
		}
	}

	if err := s.SetBackupSignerTrust(fixtures[0].fingerprint, false); err != nil {
		t.Fatalf("untrust first signer: %v", err)
	}
	st := s.BackupStatus()
	first := signerStatusFor(t, st.Signers, fixtures[0].fingerprint)
	if first.Trusted {
		t.Fatal("first signer is still trusted")
	}
	if first.Selected || st.Signer != nil {
		t.Fatalf("untrusted signer remained active: %+v", st.Signer)
	}
	if err := s.SelectBackupSigner(fixtures[0].fingerprint); err == nil || !strings.Contains(err.Error(), "不信任") {
		t.Fatalf("select untrusted signer error = %v, want trust error", err)
	}

	if err := s.SetBackupSignerTrust(fixtures[0].fingerprint, true); err != nil {
		t.Fatalf("restore trust: %v", err)
	}
	if err := s.SelectBackupSigner(fixtures[0].fingerprint); err != nil {
		t.Fatalf("select restored signer: %v", err)
	}
	if st := s.BackupStatus(); st.Signer == nil || st.Signer.Fingerprint != fixtures[0].fingerprint {
		t.Fatalf("active signer after restore = %+v, want first", st.Signer)
	}
}

func TestBackupGPGSignerRemoveOneAndSelected(t *testing.T) {
	fixtures := testBackupSignerFixtures(t)
	s, err := New(Config{DataDir: t.TempDir()})
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	for _, fixture := range fixtures {
		if err := s.ImportBackupKey("signer", fixture.private, fixture.pass); err != nil {
			t.Fatalf("import %s: %v", fixture.name, err)
		}
	}
	st := s.BackupStatus()
	if len(st.Signers) != 2 {
		t.Fatalf("signers after two imports = %d, want 2", len(st.Signers))
	}
	second := signerStatusFor(t, st.Signers, fixtures[1].fingerprint)
	if err := s.SelectBackupSigner(second.ID); err != nil {
		t.Fatalf("select second: %v", err)
	}

	first := signerStatusFor(t, s.BackupStatus().Signers, fixtures[0].fingerprint)
	if err := s.RemoveBackupKey("signer", first.ID); err != nil {
		t.Fatalf("remove non-selected signer: %v", err)
	}
	st = s.BackupStatus()
	if len(st.Signers) != 1 || st.Signers[0].Fingerprint != fixtures[1].fingerprint {
		t.Fatalf("signers after removing first = %+v", st.Signers)
	}
	if st.Signer == nil || st.Signer.Fingerprint != fixtures[1].fingerprint {
		t.Fatalf("removing another signer changed selection: %+v", st.Signer)
	}

	// Remove the selected signer by a spaced, lower-case full fingerprint.
	spaced := strings.ToLower(fixtures[1].fingerprint)
	if len(spaced) > 8 {
		spaced = spaced[:8] + " " + spaced[8:]
	}
	if err := s.RemoveBackupKey("signer", spaced); err != nil {
		t.Fatalf("remove selected signer by fingerprint: %v", err)
	}
	st = s.BackupStatus()
	if len(st.Signers) != 0 || st.Signer != nil {
		t.Fatalf("after removing selected signer: signers=%+v active=%+v", st.Signers, st.Signer)
	}
}

func TestLegacyBackupSignerMigratesToMultiStore(t *testing.T) {
	fixtures := testBackupSignerFixtures(t)
	fixture := fixtures[1]
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, backupSignerFile), []byte(fixture.private+"\n"), 0o600); err != nil {
		t.Fatalf("write legacy signer: %v", err)
	}
	if err := writeBackupSignerPass(dir, fixture.pass); err != nil {
		t.Fatalf("write legacy signer passphrase: %v", err)
	}

	s, err := New(Config{DataDir: dir})
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	st := s.BackupStatus()
	if len(st.Signers) != 1 || st.Signer == nil {
		t.Fatalf("legacy migration status: signers=%+v active=%+v", st.Signers, st.Signer)
	}
	if st.Signer.Fingerprint != fixture.fingerprint || !st.Signers[0].Selected {
		t.Fatalf("legacy signer was not selected: %+v", st.Signer)
	}
	if _, err := os.Stat(filepath.Join(dir, backupSignersFile)); err != nil {
		t.Fatalf("multi-signer file was not written: %v", err)
	}

	// A second boot reads the new store and keeps the same selected signer.
	s2, err := New(Config{DataDir: dir})
	if err != nil {
		t.Fatalf("New after migration: %v", err)
	}
	st = s2.BackupStatus()
	if len(st.Signers) != 1 || st.Signer == nil || st.Signer.Fingerprint != fixture.fingerprint {
		t.Fatalf("migrated signer after restart: signers=%+v active=%+v", st.Signers, st.Signer)
	}
}
