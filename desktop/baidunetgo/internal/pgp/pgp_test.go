package pgp

import (
	"bytes"
	"context"
	"crypto/rand"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
	"time"
)

// testSizes are the plaintext sizes used by the round-trip and interoperability
// tests: empty, one byte, and a few MiB (large enough to exercise streaming
// across many cipher blocks without making the tests slow).
var testSizes = [][2]any{
	{"empty", 0},
	{"one byte", 1},
	{"4 MiB", 4 << 20},
}

// randomBytes returns n cryptographically random bytes.
func randomBytes(tb testing.TB, n int) []byte {
	tb.Helper()
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		tb.Fatalf("rand.Read: %v", err)
	}
	return b
}

func TestSuffix(t *testing.T) {
	if Suffix != ".gpg" {
		t.Fatalf("Suffix = %q, want %q", Suffix, ".gpg")
	}
}

// TestRoundTrip encrypts random bytes and decrypts them again through the
// streaming API. Empty input must produce a valid message too.
func TestRoundTrip(t *testing.T) {
	const passphrase = "correct horse battery staple"
	for _, tc := range testSizes {
		name, size := tc[0].(string), tc[1].(int)
		t.Run(name, func(t *testing.T) {
			plain := randomBytes(t, size)

			var cipher bytes.Buffer
			if err := Encrypt(&cipher, bytes.NewReader(plain), passphrase); err != nil {
				t.Fatalf("Encrypt: %v", err)
			}
			if cipher.Len() == 0 {
				t.Fatal("Encrypt wrote nothing")
			}

			var got bytes.Buffer
			if err := Decrypt(&got, bytes.NewReader(cipher.Bytes()), passphrase); err != nil {
				t.Fatalf("Decrypt: %v", err)
			}
			if !bytes.Equal(got.Bytes(), plain) {
				t.Fatalf("round trip mismatch: got %d bytes, want %d", got.Len(), len(plain))
			}
		})
	}
}

// TestEncryptFileDecryptFile exercises the file helpers, including the
// reported byte count and the 0600 destination mode.
func TestEncryptFileDecryptFile(t *testing.T) {
	const passphrase = "file passphrase"
	dir := t.TempDir()
	plain := randomBytes(t, 1<<20)

	srcPath := filepath.Join(dir, "photo.jpg")
	if err := os.WriteFile(srcPath, plain, 0o644); err != nil {
		t.Fatal(err)
	}
	encPath := srcPath + Suffix

	encN, err := EncryptFile(encPath, srcPath, passphrase)
	if err != nil {
		t.Fatalf("EncryptFile: %v", err)
	}
	fi, err := os.Stat(encPath)
	if err != nil {
		t.Fatal(err)
	}
	if encN != fi.Size() {
		t.Fatalf("EncryptFile returned %d bytes, file has %d", encN, fi.Size())
	}
	if mode := fi.Mode().Perm(); mode != 0o600 {
		t.Fatalf("encrypted file mode = %04o, want 0600", mode)
	}

	decPath := filepath.Join(dir, "restored.jpg")
	decN, err := DecryptFile(decPath, encPath, passphrase)
	if err != nil {
		t.Fatalf("DecryptFile: %v", err)
	}
	restored, err := os.ReadFile(decPath)
	if err != nil {
		t.Fatal(err)
	}
	if decN != int64(len(plain)) || !bytes.Equal(restored, plain) {
		t.Fatalf("restored %d bytes (reported %d), want %d equal bytes", len(restored), decN, len(plain))
	}
	fi, err = os.Stat(decPath)
	if err != nil {
		t.Fatal(err)
	}
	if mode := fi.Mode().Perm(); mode != 0o600 {
		t.Fatalf("decrypted file mode = %04o, want 0600", mode)
	}
}

// TestFileHelpersRemovePartialDestination checks that a failed encryption or
// decryption leaves no destination file behind.
func TestFileHelpersRemovePartialDestination(t *testing.T) {
	const passphrase = "cleanup passphrase"
	dir := t.TempDir()

	// Refuse to overwrite the source with its own output.
	samePath := filepath.Join(dir, "same.bin")
	if err := os.WriteFile(samePath, []byte("must survive"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := EncryptFile(samePath, samePath, passphrase); err == nil {
		t.Fatal("EncryptFile with identical source and destination returned nil error")
	}
	if got, err := os.ReadFile(samePath); err != nil || string(got) != "must survive" {
		t.Fatalf("source was damaged: %q, %v", got, err)
	}

	// A missing source fails before anything is written.
	dstPath := filepath.Join(dir, "missing.jpg.gpg")
	if _, err := EncryptFile(dstPath, filepath.Join(dir, "does-not-exist"), passphrase); err == nil {
		t.Fatal("EncryptFile with a missing source returned nil error")
	}
	if _, err := os.Stat(dstPath); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("destination %q exists after failed EncryptFile (stat error: %v)", dstPath, err)
	}

	// Corrupt ciphertext: decryption must fail and remove the partial output.
	plain := randomBytes(t, 256<<10)
	srcPath := filepath.Join(dir, "src.bin")
	if err := os.WriteFile(srcPath, plain, 0o600); err != nil {
		t.Fatal(err)
	}
	encPath := filepath.Join(dir, "src.bin.gpg")
	if _, err := EncryptFile(encPath, srcPath, passphrase); err != nil {
		t.Fatalf("EncryptFile: %v", err)
	}
	corrupt, err := os.ReadFile(encPath)
	if err != nil {
		t.Fatal(err)
	}
	corrupt[len(corrupt)/2] ^= 0xff
	if err := os.WriteFile(encPath, corrupt, 0o600); err != nil {
		t.Fatal(err)
	}
	badDst := filepath.Join(dir, "corrupt.out")
	if _, err := DecryptFile(badDst, encPath, passphrase); err == nil {
		t.Fatal("DecryptFile of corrupted ciphertext returned nil error")
	}
	if _, err := os.Stat(badDst); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("destination %q exists after failed DecryptFile (stat error: %v)", badDst, err)
	}
}

// TestWrongPassphrase checks that a wrong passphrase produces a clear
// ErrPassphrase error instead of a panic, and no plaintext.
func TestWrongPassphrase(t *testing.T) {
	const right, wrong = "the right passphrase", "the wrong passphrase"
	for _, tc := range testSizes {
		name, size := tc[0].(string), tc[1].(int)
		t.Run(name, func(t *testing.T) {
			plain := randomBytes(t, size)
			var cipher bytes.Buffer
			if err := Encrypt(&cipher, bytes.NewReader(plain), right); err != nil {
				t.Fatalf("Encrypt: %v", err)
			}

			var got bytes.Buffer
			err := Decrypt(&got, bytes.NewReader(cipher.Bytes()), wrong)
			if err == nil {
				t.Fatal("Decrypt with a wrong passphrase returned nil error")
			}
			if !errors.Is(err, ErrPassphrase) {
				t.Fatalf("Decrypt error = %v, want ErrPassphrase", err)
			}
			if got.Len() != 0 {
				t.Fatalf("Decrypt wrote %d plaintext bytes despite the wrong passphrase", got.Len())
			}
			t.Logf("wrong passphrase error: %v", err)
		})
	}
}

// TestOtherPassphraseNotDecryptable encrypts a file with one passphrase and
// checks that DecryptFile with another one fails and leaves no output.
func TestOtherPassphraseNotDecryptable(t *testing.T) {
	dir := t.TempDir()
	srcPath := filepath.Join(dir, "note.txt")
	if err := os.WriteFile(srcPath, []byte("a secret backup"), 0o600); err != nil {
		t.Fatal(err)
	}
	encPath := filepath.Join(dir, "note.txt.gpg")
	if _, err := EncryptFile(encPath, srcPath, "passphrase A"); err != nil {
		t.Fatalf("EncryptFile: %v", err)
	}

	outPath := filepath.Join(dir, "note.out")
	_, err := DecryptFile(outPath, encPath, "passphrase B")
	if err == nil {
		t.Fatal("DecryptFile with a different passphrase returned nil error")
	}
	if !errors.Is(err, ErrPassphrase) {
		t.Fatalf("DecryptFile error = %v, want ErrPassphrase", err)
	}
	if _, statErr := os.Stat(outPath); !errors.Is(statErr, os.ErrNotExist) {
		t.Fatalf("output %q exists after failed DecryptFile (stat error: %v)", outPath, statErr)
	}
}

// TestNotEncryptedInput checks that plain or malformed input is reported as
// not being a passphrase-encrypted message.
func TestNotEncryptedInput(t *testing.T) {
	for _, tc := range []struct {
		name string
		data []byte
	}{
		{"empty", nil},
		{"plain text", []byte("this is not an OpenPGP message at all")},
		{"random garbage", randomBytes(t, 128)},
	} {
		t.Run(tc.name, func(t *testing.T) {
			var got bytes.Buffer
			err := Decrypt(&got, bytes.NewReader(tc.data), "some passphrase")
			if err == nil {
				t.Fatal("Decrypt of non-encrypted input returned nil error")
			}
			if !errors.Is(err, ErrNotEncrypted) {
				t.Fatalf("Decrypt error = %v, want ErrNotEncrypted", err)
			}
			if got.Len() != 0 {
				t.Fatalf("Decrypt wrote %d bytes for non-encrypted input", got.Len())
			}
		})
	}
}

// gpgEnv runs the installed gpg CLI against a throwaway GNUPGHOME so the
// user's real keyrings are never touched.
type gpgEnv struct {
	path string
	home string
}

// newGPGEnv locates gpg and creates a temporary GNUPGHOME, skipping the test
// when gpg is not installed. The gpg-agent started for the temporary home is
// stopped again when the test ends.
func newGPGEnv(t *testing.T) *gpgEnv {
	t.Helper()
	path, err := exec.LookPath("gpg")
	if err != nil {
		t.Skip("gpg CLI not installed; skipping OpenPGP CLI interoperability test")
	}
	home := filepath.Join(t.TempDir(), "gnupg")
	if err := os.Mkdir(home, 0o700); err != nil {
		t.Fatalf("create GNUPGHOME: %v", err)
	}
	e := &gpgEnv{path: path, home: home}
	t.Cleanup(func() {
		conf, err := exec.LookPath("gpgconf")
		if err != nil {
			return
		}
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		cmd := exec.CommandContext(ctx, conf, "--kill", "gpg-agent")
		cmd.Env = append(os.Environ(), "GNUPGHOME="+home)
		_ = cmd.Run()
	})
	return e
}

// command builds a gpg invocation with the temporary home and a timeout.
func (e *gpgEnv) command(t *testing.T, args ...string) *exec.Cmd {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	t.Cleanup(cancel)
	cmd := exec.CommandContext(ctx, e.path, args...)
	cmd.Env = append(os.Environ(), "GNUPGHOME="+e.home)
	return cmd
}

// decryptFile runs gpg --decrypt and returns the plaintext from stdout.
func (e *gpgEnv) decryptFile(t *testing.T, inPath, passphrase string) []byte {
	t.Helper()
	cmd := e.command(t,
		"--batch", "--yes", "--no-tty",
		"--pinentry-mode", "loopback",
		"--passphrase", passphrase,
		"--decrypt", inPath,
	)
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		t.Fatalf("gpg --decrypt %s: %v\n%s", inPath, err, stderr.String())
	}
	return stdout.Bytes()
}

// encryptFile runs gpg --symmetric on inPath and writes outPath.
func (e *gpgEnv) encryptFile(t *testing.T, inPath, outPath, passphrase string, extra ...string) {
	t.Helper()
	args := []string{
		"--batch", "--yes", "--no-tty",
		"--pinentry-mode", "loopback",
		"--passphrase", passphrase,
		"--symmetric", "--cipher-algo", "AES256",
		"--output", outPath,
	}
	args = append(args, extra...)
	args = append(args, inPath)
	cmd := e.command(t, args...)
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		t.Fatalf("gpg --symmetric %s: %v\n%s", inPath, err, stderr.String())
	}
}

// TestGoDecryptsGPGOutput verifies that Decrypt accepts messages produced by
// the real gpg CLI, both uncompressed and compressed inside the encryption.
func TestGoDecryptsGPGOutput(t *testing.T) {
	gpg := newGPGEnv(t)
	const passphrase = "gpg interop passphrase"
	dir := t.TempDir()

	variants := []struct {
		name  string
		extra []string
	}{
		{"uncompressed", []string{"--compress-algo", "none"}},
		{"gpg default", nil},
		{"zlib compressed", []string{"--compress-algo", "zlib"}},
		{"sha256 s2k", []string{"--compress-algo", "none", "--s2k-digest-algo", "SHA256"}},
	}
	for _, variant := range variants {
		for _, size := range []int{0, 1 << 20} {
			name := variant.name
			if size == 0 {
				name += "/empty"
			} else {
				name += "/1 MiB"
			}
			t.Run(name, func(t *testing.T) {
				plain := randomBytes(t, size)
				srcPath := filepath.Join(dir, "in.bin")
				if err := os.WriteFile(srcPath, plain, 0o600); err != nil {
					t.Fatal(err)
				}
				encPath := filepath.Join(dir, "in.gpg")
				gpg.encryptFile(t, srcPath, encPath, passphrase, variant.extra...)

				outPath := filepath.Join(dir, "out.bin")
				n, err := DecryptFile(outPath, encPath, passphrase)
				if err != nil {
					t.Fatalf("DecryptFile of gpg output: %v", err)
				}
				got, err := os.ReadFile(outPath)
				if err != nil {
					t.Fatal(err)
				}
				if n != int64(len(plain)) || !bytes.Equal(got, plain) {
					t.Fatalf("decrypted %d bytes (reported %d), want %d equal bytes", len(got), n, len(plain))
				}
			})
		}
	}
}

// TestGPGWrongPassphrase checks that gpg-produced ciphertext also fails with
// ErrPassphrase when decrypted with the wrong passphrase.
func TestGPGWrongPassphrase(t *testing.T) {
	gpg := newGPGEnv(t)
	dir := t.TempDir()
	plain := randomBytes(t, 64<<10)
	srcPath := filepath.Join(dir, "in.bin")
	if err := os.WriteFile(srcPath, plain, 0o600); err != nil {
		t.Fatal(err)
	}
	encPath := filepath.Join(dir, "in.gpg")
	gpg.encryptFile(t, srcPath, encPath, "gpg passphrase", "--compress-algo", "none")

	outPath := filepath.Join(dir, "out.bin")
	if _, err := DecryptFile(outPath, encPath, "not the gpg passphrase"); err == nil {
		t.Fatal("DecryptFile of gpg output with the wrong passphrase returned nil error")
	} else if !errors.Is(err, ErrPassphrase) {
		t.Fatalf("DecryptFile error = %v, want ErrPassphrase", err)
	}
	if _, err := os.Stat(outPath); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("output %q exists after failed DecryptFile (stat error: %v)", outPath, err)
	}
}

// listPackets returns gpg's packet dump of the encrypted file. It needs the
// passphrase because gpg decrypts the inner packets before dumping them.
func (e *gpgEnv) listPackets(t *testing.T, inPath, passphrase string) string {
	t.Helper()
	cmd := e.command(t,
		"--batch", "--no-tty",
		"--pinentry-mode", "loopback",
		"--passphrase", passphrase,
		"--list-packets", inPath,
	)
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		t.Fatalf("gpg --list-packets %s: %v\n%s", inPath, err, stderr.String())
	}
	return stdout.String()
}

// BenchmarkEncryptFile and BenchmarkDecryptFile report streaming throughput on
// a 32 MiB local file (the passphrase KDF cost is included once per call).
const benchFileSize = 32 << 20

func benchmarkInput(b *testing.B) string {
	b.Helper()
	srcPath := filepath.Join(b.TempDir(), "bench.bin")
	if err := os.WriteFile(srcPath, randomBytes(b, benchFileSize), 0o600); err != nil {
		b.Fatal(err)
	}
	return srcPath
}

func BenchmarkEncryptFile(b *testing.B) {
	srcPath := benchmarkInput(b)
	dstPath := filepath.Join(b.TempDir(), "bench.bin.gpg")
	b.SetBytes(benchFileSize)
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		if _, err := EncryptFile(dstPath, srcPath, "benchmark passphrase"); err != nil {
			b.Fatal(err)
		}
	}
}

func BenchmarkDecryptFile(b *testing.B) {
	srcPath := benchmarkInput(b)
	encPath := filepath.Join(b.TempDir(), "bench.bin.gpg")
	if _, err := EncryptFile(encPath, srcPath, "benchmark passphrase"); err != nil {
		b.Fatal(err)
	}
	dstPath := filepath.Join(b.TempDir(), "bench.out")
	b.SetBytes(benchFileSize)
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		if _, err := DecryptFile(dstPath, encPath, "benchmark passphrase"); err != nil {
			b.Fatal(err)
		}
	}
}
