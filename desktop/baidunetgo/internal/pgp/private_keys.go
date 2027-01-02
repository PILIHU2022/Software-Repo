package pgp

import (
	"fmt"
	"io"
	"strings"
)

// PrivateKeyEntry is one private key parsed from an armored input, together
// with its original armored block before unlocking. Keeping the original block
// preserves the exact on-disk protection format (including v6/PQC S2K and
// symmetric packets) when several protected keys are persisted together.
type PrivateKeyEntry struct {
	Key   Key
	Armor string
}

// ReadPrivateKeys parses every private key in r and unlocks each one with
// passphrase. Public keys in the same input are ignored. Armor that has no
// private key material gives ErrNotPrivateKey.
func ReadPrivateKeys(r io.Reader, passphrase string) ([]Key, error) {
	entries, err := ReadPrivateKeyEntries(r, passphrase)
	if err != nil {
		return nil, err
	}
	keys := make([]Key, 0, len(entries))
	for _, entry := range entries {
		keys = append(keys, entry.Key)
	}
	return keys, nil
}

// ReadPrivateKeyEntries parses and unlocks every private key in r, returning
// one entry per armored private-key block. Each entry's Armor is the original
// block text as supplied, so its private-key protection is never re-encoded or
// weakened. All private keys in the input must share passphrase.
func ReadPrivateKeyEntries(r io.Reader, passphrase string) ([]PrivateKeyEntry, error) {
	raw, err := io.ReadAll(r)
	if err != nil {
		return nil, err
	}
	blocks := SplitArmoredKeyBlocks(string(raw), true)
	entries := make([]PrivateKeyEntry, 0, len(blocks))
	for _, block := range blocks {
		keys, err := readArmoredKeyRing(strings.NewReader(block))
		if err != nil {
			return nil, fmt.Errorf("%w: %v", ErrNoKeys, err)
		}
		for _, key := range keys {
			if key.PrivateKey == nil {
				continue
			}
			if err := key.DecryptPrivateKeys([]byte(passphrase)); err != nil {
				return nil, fmt.Errorf("%w: the passphrase does not unlock the private key", ErrPassphrase)
			}
			entries = append(entries, PrivateKeyEntry{Key: key, Armor: block})
		}
	}
	if len(entries) == 0 {
		return nil, ErrNotPrivateKey
	}
	return entries, nil
}

// SplitArmoredKeyBlocks splits concatenated ASCII-armored key blocks into
// standalone blocks, ignoring surrounding whitespace or prose. When privateOnly
// is true only private-key blocks are returned; otherwise public-key blocks are
// included too.
func SplitArmoredKeyBlocks(data string, privateOnly bool) []string {
	const (
		privBegin = "-----BEGIN PGP PRIVATE KEY BLOCK-----"
		privEnd   = "-----END PGP PRIVATE KEY BLOCK-----"
		pubBegin  = "-----BEGIN PGP PUBLIC KEY BLOCK-----"
		pubEnd    = "-----END PGP PUBLIC KEY BLOCK-----"
	)
	text := strings.ReplaceAll(data, "\r\n", "\n")
	var out []string
	for len(text) > 0 {
		privIdx := strings.Index(text, privBegin)
		pubIdx := -1
		if !privateOnly {
			pubIdx = strings.Index(text, pubBegin)
		}
		start, endTag := -1, ""
		switch {
		case privIdx >= 0 && (pubIdx < 0 || privIdx < pubIdx):
			start, endTag = privIdx, privEnd
		case pubIdx >= 0:
			start, endTag = pubIdx, pubEnd
		default:
			return out
		}
		relEnd := strings.Index(text[start:], endTag)
		if relEnd < 0 {
			return out
		}
		stop := start + relEnd + len(endTag)
		out = append(out, strings.TrimSpace(text[start:stop]))
		text = text[stop:]
	}
	return out
}

// CanSign reports whether k has a usable, unlocked signing key. A key whose
// passphrase did not unlock it, or one with no valid signing primary key or
// subkey, is not suitable as a backup signer.
func CanSign(k Key) bool {
	if k == nil {
		return false
	}
	cfg := readConfig()
	signingKey, ok := k.SigningKeyById(cfg.Now(), cfg.SigningKey(), cfg)
	return ok && signingKey.PrivateKey != nil && !signingKey.PrivateKey.Encrypted
}
