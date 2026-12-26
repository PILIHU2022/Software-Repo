package pgp

import (
	"bytes"
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// sqEnv runs the sq (Sequoia) CLI against a throwaway home directory so the
// user's real Sequoia state is never touched. Tests skip when sq is missing.
type sqEnv struct {
	path string
	home string
}

// newSQEnv locates sq and creates a private home directory for it.
func newSQEnv(t *testing.T) *sqEnv {
	t.Helper()
	path, err := exec.LookPath("sq")
	if err != nil {
		t.Skip("sq CLI not installed; skipping Sequoia interoperability test")
	}
	home := filepath.Join(t.TempDir(), "sqhome")
	if err := os.MkdirAll(home, 0o700); err != nil {
		t.Fatalf("create sq home: %v", err)
	}
	return &sqEnv{path: path, home: home}
}

// run runs sq with the isolated home and the key/cert stores disabled: every
// key is passed explicitly as a file.
func (e *sqEnv) run(t *testing.T, args ...string) {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	t.Cleanup(cancel)
	full := append([]string{"--home", e.home, "--key-store=none", "--cert-store=none"}, args...)
	cmd := exec.CommandContext(ctx, e.path, full...)
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		t.Fatalf("sq %v: %v\nstderr: %s", args, err, stderr.String())
	}
}

// TestSQDecryptsGoSymmetric checks that sq opens the modern (v6 SKESK,
// Argon2 + OCB) passphrase message that Encrypt writes.
func TestSQDecryptsGoSymmetric(t *testing.T) {
	sq := newSQEnv(t)
	const passphrase = "sq interop passphrase"
	for _, tc := range []struct {
		name string
		size int
	}{
		{"empty", 0},
		{"1 MiB", 1 << 20},
	} {
		t.Run(tc.name, func(t *testing.T) {
			plain := randomBytes(t, tc.size)
			var cipher bytes.Buffer
			if err := Encrypt(&cipher, bytes.NewReader(plain), passphrase); err != nil {
				t.Fatalf("Encrypt: %v", err)
			}
			dir := t.TempDir()
			in := writeInput(t, dir, "in.gpg", cipher.Bytes())
			pwFile := writeInput(t, dir, "pass.txt", []byte(passphrase))
			out := filepath.Join(dir, "out.bin")
			sq.run(t, "--password-file", pwFile, "decrypt", "--output", out, in)
			got, err := os.ReadFile(out)
			if err != nil {
				t.Fatal(err)
			}
			if !bytes.Equal(got, plain) {
				t.Fatalf("sq decrypted %d bytes, want %d equal bytes", len(got), len(plain))
			}
		})
	}
}

// TestSQSeesModernSymmetricParameters inspects a message produced by Encrypt
// from sq's point of view: RFC 9580 v6 SKESK with Argon2 and a SEIPD v2 with
// AES-256/OCB, uncompressed.
func TestSQSeesModernSymmetricParameters(t *testing.T) {
	sq := newSQEnv(t)
	dir := t.TempDir()
	srcPath := writeInput(t, dir, "in.bin", []byte("photo bytes"))
	encPath := filepath.Join(dir, "in.bin.gpg")
	if _, err := EncryptFile(encPath, srcPath, "parameter check passphrase"); err != nil {
		t.Fatalf("EncryptFile: %v", err)
	}

	out := sqOutput(t, sq, "packet", "dump", encPath)
	t.Logf("sq packet dump:\n%s", out)
	for _, want := range []string{
		"Version: 6",
		"Symmetric algo: AES-256",
		"AEAD: OCB",
		"S2K: Argon2",
	} {
		if !strings.Contains(out, want) {
			t.Errorf("sq packet dump is missing %q", want)
		}
	}
}

// sqOutput is run but returns what sq wrote to stdout (for packet dump).
func sqOutput(t *testing.T, e *sqEnv, args ...string) string {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	t.Cleanup(cancel)
	full := append([]string{"--home", e.home, "--key-store=none", "--cert-store=none"}, args...)
	cmd := exec.CommandContext(ctx, e.path, full...)
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		t.Fatalf("sq %v: %v\nstderr: %s", args, err, stderr.String())
	}
	return stdout.String()
}

// TestSQDecryptsGoPQCKeyMessage has sq open a modern message encrypted to the
// default PQC (v6) recipient key and signed with it: sq reports an
// authenticated signature only when it verified, and exits non-zero otherwise.
func TestSQDecryptsGoPQCKeyMessage(t *testing.T) {
	sq := newSQEnv(t)
	alicePub, alicePriv, _, _ := testKeys(t)
	plain := randomBytes(t, 64<<10)

	var cipher bytes.Buffer
	if err := EncryptKeys(&cipher, bytes.NewReader(plain), "", mustParsePublic(t, alicePub), alice(t), ""); err != nil {
		t.Fatalf("EncryptKeys: %v", err)
	}

	dir := t.TempDir()
	privPath := writeInput(t, dir, "alice-priv.asc", []byte(alicePriv))
	pubPath := writeInput(t, dir, "alice-pub.asc", []byte(alicePub))
	in := writeInput(t, dir, "in.gpg", cipher.Bytes())
	out := filepath.Join(dir, "out.txt")
	sq.run(t, "decrypt", "--recipient-file", privPath, "--signer-file", pubPath, "--output", out, in)
	got, err := os.ReadFile(out)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(got, plain) {
		t.Fatalf("sq decrypted %d bytes, want %d equal bytes", len(got), len(plain))
	}
}

// TestSQEncryptsForGoPQCKey encrypts with sq to the Go PQC (v6) recipient key
// and decrypts with DecryptAny. sq emits armor by default (the reader must
// detect it) and a binary message with --binary.
func TestSQEncryptsForGoPQCKey(t *testing.T) {
	sq := newSQEnv(t)
	alicePub, alicePriv, _, _ := testKeys(t)
	dir := t.TempDir()
	pubPath := writeInput(t, dir, "alice-pub.asc", []byte(alicePub))
	privPath := writeInput(t, dir, "alice-priv.asc", []byte(alicePriv))
	plain := randomBytes(t, 64<<10)
	plainPath := writeInput(t, dir, "plain.bin", plain)

	for _, tc := range []struct {
		name string
		args []string
	}{
		{"armored", nil},
		{"binary", []string{"--binary"}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			out := filepath.Join(dir, "from-sq-"+tc.name+".gpg")
			args := []string{"encrypt", "--profile", "rfc9580", "--for-file", pubPath, "--signer-file", privPath, "--output", out}
			args = append(args, tc.args...)
			args = append(args, plainPath)
			sq.run(t, args...)

			data, err := os.ReadFile(out)
			if err != nil {
				t.Fatal(err)
			}
			if tc.name == "armored" && !bytes.HasPrefix(data, []byte("-----BEGIN PGP MESSAGE-----")) {
				t.Fatalf("sq armored output does not start with the armor header: %q", data[:min(40, len(data))])
			}
			var got bytes.Buffer
			res, err := DecryptAny(&got, bytes.NewReader(data), "", []Key{alice(t)})
			if err != nil {
				t.Fatalf("DecryptAny of sq output: %v", err)
			}
			if !res.Verified {
				t.Fatal("sq's signature did not verify")
			}
			if res.SignedByName != "Alice Backups <alice@example.com>" {
				t.Fatalf("SignedByName = %q", res.SignedByName)
			}
			if !bytes.Equal(got.Bytes(), plain) {
				t.Fatalf("sq encrypted %d bytes, got %d", len(plain), got.Len())
			}
		})
	}
}

// TestSQEncryptsForGoPassword has sq encrypt with a password only (armored and
// binary) and Decrypt open it.
func TestSQEncryptsForGoPassword(t *testing.T) {
	sq := newSQEnv(t)
	const passphrase = "sq password interop"
	dir := t.TempDir()
	plain := randomBytes(t, 64<<10)
	plainPath := writeInput(t, dir, "plain.bin", plain)
	pwFile := writeInput(t, dir, "pw.txt", []byte(passphrase))

	for _, tc := range []struct {
		name string
		args []string
	}{
		{"armored", nil},
		{"binary", []string{"--binary"}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			out := filepath.Join(dir, "pw-"+tc.name+".gpg")
			args := []string{"encrypt", "--profile", "rfc9580", "--with-password-file", pwFile, "--without-signature", "--output", out}
			args = append(args, tc.args...)
			args = append(args, plainPath)
			sq.run(t, args...)

			data, err := os.ReadFile(out)
			if err != nil {
				t.Fatal(err)
			}
			var got bytes.Buffer
			if err := Decrypt(&got, bytes.NewReader(data), passphrase); err != nil {
				t.Fatalf("Decrypt of sq output: %v", err)
			}
			if !bytes.Equal(got.Bytes(), plain) {
				t.Fatalf("sq password encrypted %d bytes, got %d", len(plain), got.Len())
			}
		})
	}
}

// TestSQInteropWithV4Key checks sq also handles the rsa3072 compatibility
// profile (v4 key, classic SEIPD v1 message Go writes for v4 recipients).
func TestSQInteropWithV4Key(t *testing.T) {
	sq := newSQEnv(t)
	rsaPub, rsaPriv, rsaKey := rsaTestKeys(t)
	dir := t.TempDir()
	pubPath := writeInput(t, dir, "rsa-pub.asc", []byte(rsaPub))
	privPath := writeInput(t, dir, "rsa-priv.asc", []byte(rsaPriv))
	plain := randomBytes(t, 32<<10)

	var cipher bytes.Buffer
	if err := EncryptKeys(&cipher, bytes.NewReader(plain), "", mustParsePublic(t, rsaPub), rsaKey, ""); err != nil {
		t.Fatalf("EncryptKeys: %v", err)
	}
	in := writeInput(t, dir, "in.gpg", cipher.Bytes())
	out := filepath.Join(dir, "out.txt")
	sq.run(t, "decrypt", "--recipient-file", privPath, "--signer-file", pubPath, "--output", out, in)
	got, err := os.ReadFile(out)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(got, plain) {
		t.Fatal("sq did not decrypt the v4 message")
	}
}
