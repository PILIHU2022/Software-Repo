// Package pgp provides OpenPGP encryption and decryption for BaiduNetGo's
// encrypted backups. It speaks the RFC 9580 (crypto-refresh) format through
// github.com/ProtonMail/go-crypto's openpgp/v2 API, which also reads the
// classic RFC 4880 messages and keys written by earlier versions of the app
// and by gpg 2.4.
//
// Symmetric files are encrypted with a passphrase only (no public keys) using
// AES-256, AEAD (OCB) and an Argon2 S2K, with no compression. Because the
// profile is modern, tools that only implement RFC 4880 (gpg 2.4) cannot read
// those passphrase-only files; sq/Sequoia (or this package) can. Messages
// encrypted to a v4 key fall back to the classic profile (SEIPD v1 with MDC,
// Iterated+Salted S2K, no AEAD) so gpg 2.4 can still open them.
//
// The message is streamed from source to destination: no file is ever buffered
// in memory as a whole.
package pgp

import (
	"bufio"
	"bytes"
	"crypto"
	"errors"
	"fmt"
	"io"
	"os"

	"github.com/ProtonMail/go-crypto/openpgp/armor"
	pgperrors "github.com/ProtonMail/go-crypto/openpgp/errors"
	"github.com/ProtonMail/go-crypto/openpgp/packet"
	"github.com/ProtonMail/go-crypto/openpgp/s2k"
	"github.com/ProtonMail/go-crypto/openpgp/v2"
)

// Suffix is appended to the name of a file that has been encrypted with this
// package, e.g. "photo.jpg" becomes "photo.jpg.gpg".
const Suffix = ".gpg"

// s2kCount is the S2K iteration count used for the classic (v4) profile.
// It is a per-message constant cost of a few milliseconds and does not affect
// streaming throughput. 1<<22 is 64 times the RFC 4880 minimum of 65536: it
// slows a brute-force search over passphrases while keeping the fixed overhead
// small for backups that encrypt many small files.
const s2kCount = 1 << 22

// copyBufSize is the buffer used for streaming file contents.
const copyBufSize = 1 << 20

// armorBegin is the prefix shared by every ASCII-armored OpenPGP block.
const armorBegin = "-----BEGIN PGP "

// ErrPassphrase reports that the supplied passphrase did not decrypt the
// message, or that the message integrity check (MDC/AEAD tag) failed. The two
// cases are deliberately not distinguished: both mean this passphrase cannot
// produce the original plaintext.
var ErrPassphrase = errors.New("pgp: passphrase or integrity check failed")

// ErrNotEncrypted reports that the input is not a passphrase-encrypted OpenPGP
// message (it may be plain data, a public-key encrypted message, or not
// OpenPGP at all).
var ErrNotEncrypted = errors.New("pgp: input is not a passphrase-encrypted OpenPGP message")

// modernConfig is the RFC 9580 profile: v6 PQC keys when generating, AES-256
// with OCB AEAD and an Argon2 S2K for messages and private-key protection.
// It is used for new messages whenever no v4 recipient is involved, and for
// new PQC key pairs.
func modernConfig() *packet.Config {
	return &packet.Config{
		V6Keys:                 true,
		Algorithm:              packet.PubKeyAlgoMldsa65Ed25519,
		DefaultHash:            crypto.SHA256,
		DefaultCipher:          packet.CipherAES256,
		DefaultCompressionAlgo: packet.CompressionNone,
		AEADConfig:             &packet.AEADConfig{DefaultMode: packet.AEADModeOCB},
		S2KConfig: &s2k.Config{
			S2KMode: s2k.Argon2S2K,
			Argon2Config: &s2k.Argon2Config{
				NumberOfPasses:      3,
				DegreeOfParallelism: 4,
				Memory:              16 * 1024,
			},
		},
	}
}

// classicMessageConfig is the RFC 4880 profile used for messages that involve
// a v4 recipient: AES-256, an iterated+salted SHA-256 S2K, and no AEAD, so the
// result is a classic SEIPD v1 (MDC) message that gpg 2.4 can read.
func classicMessageConfig() *packet.Config {
	return &packet.Config{
		DefaultHash:            crypto.SHA256,
		DefaultCipher:          packet.CipherAES256,
		DefaultCompressionAlgo: packet.CompressionNone,
		S2KConfig: &s2k.Config{
			S2KMode:  s2k.IteratedSaltedS2K,
			Hash:     crypto.SHA256,
			S2KCount: s2kCount,
		},
	}
}

// readConfig is the packet configuration used to parse and verify messages
// and keys. It makes no choices about output formats; it only keeps the
// library's defaults (SHA-256, AES-256, no compression).
func readConfig() *packet.Config {
	return &packet.Config{
		DefaultHash:            crypto.SHA256,
		DefaultCipher:          packet.CipherAES256,
		DefaultCompressionAlgo: packet.CompressionNone,
	}
}

// Encrypt streams an OpenPGP symmetric message of src into dst. The message is
// passphrase-protected, uses AES-256 with OCB AEAD and an Argon2 S2K, and is
// left uncompressed. dst receives the binary (not ASCII-armored) OpenPGP
// message. gpg 2.4 cannot read this profile; sq and Decrypt can.
func Encrypt(dst io.Writer, src io.Reader, passphrase string) error {
	w, err := v2.SymmetricallyEncryptWithParams([]byte(passphrase), dst, &v2.EncryptParams{
		Config: modernConfig(),
	})
	if err != nil {
		return fmt.Errorf("pgp: start encryption: %w", err)
	}
	return finishMessage(src, w)
}

// finishMessage streams src through the message writer and closes it,
// reporting source and destination errors in the same style as before.
func finishMessage(src io.Reader, w io.WriteCloser) error {
	copyErr := copyStream(w, src)
	closeErr := w.Close()
	if copyErr != nil {
		if closeErr != nil {
			copyErr = errors.Join(copyErr, closeErr)
		}
		return fmt.Errorf("pgp: encrypt: %w", copyErr)
	}
	if closeErr != nil {
		return fmt.Errorf("pgp: finish encryption: %w", closeErr)
	}
	return nil
}

// messageBody returns a reader for the OpenPGP message in src, transparently
// decoding an ASCII-armored message (sq writes armor by default). Binary
// messages are passed through as a streaming reader.
func messageBody(src io.Reader) (io.Reader, error) {
	br := bufio.NewReaderSize(src, 4096)
	head, err := br.Peek(4096)
	if err != nil && err != bufio.ErrBufferFull && err != io.EOF {
		// Let the message reader deal with a broken source.
		return br, nil
	}
	if !bytes.HasPrefix(bytes.TrimLeft(head, " \t\r\n"), []byte(armorBegin)) {
		return br, nil
	}
	block, err := armor.Decode(br)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrNotEncrypted, err)
	}
	if block.Type != v2.MessageType {
		return nil, fmt.Errorf("%w: unexpected armor block type %q", ErrNotEncrypted, block.Type)
	}
	return block.Body, nil
}

// isIntegrityError reports whether err means the session key (passphrase) was
// wrong or the ciphertext was tampered with, rather than a format problem.
func isIntegrityError(err error) bool {
	var sessionKeyErr pgperrors.DecryptWithSessionKeyError
	if errors.As(err, &sessionKeyErr) {
		return true
	}
	var sessionKeyErrPtr *pgperrors.DecryptWithSessionKeyError
	if errors.As(err, &sessionKeyErrPtr) {
		return true
	}
	return errors.Is(err, pgperrors.ErrMDCHashMismatch) ||
		errors.Is(err, pgperrors.ErrKeyIncorrect) ||
		errors.Is(err, pgperrors.ErrAEADTagVerification) ||
		errors.Is(err, pgperrors.ErrDecryptSessionKeyParsing)
}

// Decrypt streams the plain text of an OpenPGP symmetric message src into dst.
// The message may be binary or ASCII-armored. It returns ErrPassphrase
// (possibly wrapped with more detail) when the passphrase is wrong or the
// message integrity check fails, and ErrNotEncrypted when src is not a
// passphrase-encrypted OpenPGP message.
func Decrypt(dst io.Writer, src io.Reader, passphrase string) error {
	body, err := messageBody(src)
	if err != nil {
		return err
	}

	// The OpenPGP reader asks for the passphrase again when the first attempt
	// did not produce a usable session key. Answer at most once; on a second
	// request report the failure instead of looping forever.
	prompted := false
	prompt := func(_ []v2.Key, symmetric bool) ([]byte, error) {
		if !symmetric || prompted {
			return nil, fmt.Errorf("%w: the passphrase did not decrypt the message", ErrPassphrase)
		}
		prompted = true
		return []byte(passphrase), nil
	}

	md, err := v2.ReadMessage(body, nil, prompt, readConfig())
	if err != nil {
		if errors.Is(err, ErrPassphrase) {
			return err // our own prompt error, already descriptive
		}
		if prompted {
			// A passphrase was tried, so anything that fails afterwards is a
			// passphrase (session key) or integrity problem, not a format one.
			return fmt.Errorf("%w: %v", ErrPassphrase, err)
		}
		return fmt.Errorf("%w: %v", ErrNotEncrypted, err)
	}
	if !md.IsEncrypted || !md.IsSymmetricallyEncrypted {
		return ErrNotEncrypted
	}

	if err := copyStream(dst, md.UnverifiedBody); err != nil {
		// A wrong passphrase or tampered ciphertext shows up as a failed MDC
		// or AEAD tag check once the body has been read.
		if isIntegrityError(err) {
			return fmt.Errorf("%w: %v", ErrPassphrase, err)
		}
		return fmt.Errorf("pgp: decrypt: %w", err)
	}
	return nil
}

// EncryptFile encrypts srcPath into dstPath with the given passphrase. The
// destination is created with mode 0600 and is removed again if encryption
// fails. It returns the number of bytes written to dstPath.
func EncryptFile(dstPath, srcPath, passphrase string) (int64, error) {
	return transformFile(dstPath, srcPath, passphrase, Encrypt)
}

// DecryptFile decrypts srcPath into dstPath with the given passphrase. The
// destination is created with mode 0600 and is removed again if decryption
// fails. It returns the number of bytes written to dstPath.
func DecryptFile(dstPath, srcPath, passphrase string) (int64, error) {
	return transformFile(dstPath, srcPath, passphrase, Decrypt)
}

// transformFile opens srcPath, runs fn from it into dstPath and reports how
// many bytes were written. On any error the partial destination is removed so
// callers never observe a truncated plaintext or ciphertext file.
func transformFile(dstPath, srcPath, passphrase string, fn func(io.Writer, io.Reader, string) error) (int64, error) {
	src, err := os.Open(srcPath)
	if err != nil {
		return 0, fmt.Errorf("pgp: open source %q: %w", srcPath, err)
	}
	defer src.Close()

	// Refuse to encrypt or decrypt a file onto itself: truncating the
	// destination would destroy the source before it has been read.
	if dstInfo, statErr := os.Stat(dstPath); statErr == nil {
		if srcInfo, srcErr := src.Stat(); srcErr == nil && os.SameFile(srcInfo, dstInfo) {
			return 0, fmt.Errorf("pgp: source and destination are the same file %q", dstPath)
		}
	}

	dst, err := os.OpenFile(dstPath, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o600)
	if err != nil {
		return 0, fmt.Errorf("pgp: create destination %q: %w", dstPath, err)
	}

	// O_CREATE only applies the mode to new files; enforce 0600 for reused
	// paths as well so secrets are never world-readable.
	if err := dst.Chmod(0o600); err != nil {
		dst.Close()
		os.Remove(dstPath)
		return 0, fmt.Errorf("pgp: set destination mode %q: %w", dstPath, err)
	}

	cw := &countingWriter{w: dst}
	err = fn(cw, src, passphrase)
	closeErr := dst.Close()

	if err != nil || closeErr != nil {
		err = errors.Join(err, closeErr)
		if removeErr := os.Remove(dstPath); removeErr != nil {
			err = errors.Join(err, fmt.Errorf("pgp: remove partial destination %q: %w", dstPath, removeErr))
		}
		return cw.n, err
	}
	return cw.n, nil
}

// copyStream copies src into dst through a single reusable buffer.
func copyStream(dst io.Writer, src io.Reader) error {
	buf := make([]byte, copyBufSize)
	_, err := io.CopyBuffer(dst, src, buf)
	return err
}

// countingWriter records how many bytes were successfully written.
type countingWriter struct {
	w io.Writer
	n int64
}

func (c *countingWriter) Write(p []byte) (int, error) {
	n, err := c.w.Write(p)
	c.n += int64(n)
	return n, err
}
