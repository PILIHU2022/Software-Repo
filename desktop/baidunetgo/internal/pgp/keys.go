package pgp

import (
	"bytes"
	"crypto"
	"errors"
	"fmt"
	"io"
	"sort"
	"strings"
	"time"

	"github.com/ProtonMail/go-crypto/openpgp/armor"
	pgperrors "github.com/ProtonMail/go-crypto/openpgp/errors"
	"github.com/ProtonMail/go-crypto/openpgp/packet"
	"github.com/ProtonMail/go-crypto/openpgp/v2"
)

// Key is an OpenPGP key (entity): a recipient's public key, or the user's own
// key pair for signing and decrypting. It is a *v2.Entity from
// github.com/ProtonMail/go-crypto/openpgp/v2.
type Key = *v2.Entity

// ErrSignature reports that a message carries a signature that could not be
// verified: the signer's key was not among the keys given to DecryptAny, or
// the signed data does not match the signature (tampering).
var ErrSignature = errors.New("pgp: signature verification failed")

// ErrNoKey reports that neither the private keys nor the passphrase given to
// DecryptAny (or the EncryptKeys arguments) can produce a usable key.
var ErrNoKey = errors.New("pgp: no usable private key or passphrase")

// ErrNotPrivateKey reports that the armored data parsed fine but holds no
// private key material (a public key, a signature, or something else).
var ErrNotPrivateKey = errors.New("pgp: armored data contains no private key")

// ErrNoKeys reports that the input holds no OpenPGP key material at all.
var ErrNoKeys = errors.New("pgp: no OpenPGP keys found in input")

// Algorithm selects the key-generation profile. PQC is the default: v6 keys
// with ML-DSA-65+Ed25519 for signing and ML-KEM-768+X25519 for encryption
// (RFC 9580). The other profiles produce v4 keys for tools that predate
// RFC 9580, such as gpg 2.4.
type Algorithm string

const (
	// AlgorithmPQC generates a v6 post-quantum key pair.
	AlgorithmPQC Algorithm = "pqc"
	// AlgorithmRSA3072 generates a v4 RSA-3072 key pair for gpg compatibility.
	AlgorithmRSA3072 Algorithm = "rsa3072"
	// AlgorithmEd25519 generates a v4 EdDSA/Curve25519 key pair with an ECDH
	// encryption subkey for gpg compatibility.
	AlgorithmEd25519 Algorithm = "ed25519"
)

// ParseKeyAlgorithm validates an algorithm name. An empty name means PQC.
func ParseKeyAlgorithm(name string) (Algorithm, error) {
	switch strings.ToLower(strings.TrimSpace(name)) {
	case "", string(AlgorithmPQC):
		return AlgorithmPQC, nil
	case string(AlgorithmRSA3072):
		return AlgorithmRSA3072, nil
	case string(AlgorithmEd25519):
		return AlgorithmEd25519, nil
	}
	return "", fmt.Errorf("pgp: unknown key algorithm %q: want pqc, rsa3072 or ed25519", name)
}

// keyConfigForAlgorithm returns the generation and private-key-protection
// configuration of a profile.
func keyConfigForAlgorithm(algorithm Algorithm) (*packet.Config, error) {
	switch algorithm {
	case AlgorithmPQC:
		return modernConfig(), nil
	case AlgorithmRSA3072:
		// No AEAD and no S2K configuration here: the private key must stay in
		// the classic CFB/SHA-1 format that gpg 2.4 can unlock.
		return &packet.Config{
			V6Keys:                 false,
			Algorithm:              packet.PubKeyAlgoRSA,
			RSABits:                3072,
			DefaultHash:            crypto.SHA256,
			DefaultCipher:          packet.CipherAES256,
			DefaultCompressionAlgo: packet.CompressionNone,
		}, nil
	case AlgorithmEd25519:
		// Legacy EdDSA (algorithm 22) with an ECDH (algorithm 18) encryption
		// subkey on Curve25519. The newer Ed25519 algorithm 27 cannot be
		// imported by gpg 2.4.
		return &packet.Config{
			V6Keys:                 false,
			Algorithm:              packet.PubKeyAlgoEdDSA,
			Curve:                  packet.Curve25519,
			DefaultHash:            crypto.SHA256,
			DefaultCipher:          packet.CipherAES256,
			DefaultCompressionAlgo: packet.CompressionNone,
		}, nil
	}
	return nil, fmt.Errorf("pgp: unknown key algorithm %q", algorithm)
}

// VerifyResult describes who signed a decrypted message.
//
// Verified is true when the message carried no signature, or when the
// signature matched one of the keys given to DecryptAny. When a message is
// signed but Verified is false, DecryptAny also returns an error wrapping
// ErrSignature; the result fields still say who the signer claimed to be.
type VerifyResult struct {
	Verified      bool   // false when signed and not verified
	SignedByKeyID uint64 // 0 when unsigned
	SignedByName  string // key's primary identity, "" when unknown
}

// KeyName returns the primary identity name of a key, "" when it has none.
func KeyName(k Key) string {
	if identity := keyIdentity(k); identity != nil {
		return identity.Name
	}
	return ""
}

// KeyEmail returns the email address of a key's primary identity, "" when it
// has none.
func KeyEmail(k Key) string {
	if identity := keyIdentity(k); identity != nil && identity.UserId != nil {
		return identity.UserId.Email
	}
	return ""
}

// keyIdentity returns the primary identity of k. It prefers the library's
// validity-checked choice and falls back to the first identity in a stable
// order, so a key whose self-signature is unusual still names itself.
func keyIdentity(k Key) *v2.Identity {
	if k == nil {
		return nil
	}
	if _, identity := k.PrimaryIdentity(time.Now(), readConfig()); identity != nil {
		return identity
	}
	names := make([]string, 0, len(k.Identities))
	for name := range k.Identities {
		names = append(names, name)
	}
	sort.Strings(names)
	for _, name := range names {
		if identity := k.Identities[name]; identity != nil {
			return identity
		}
	}
	return nil
}

// ReadPublicKeys parses armored public keys: a single block or several
// concatenated blocks, as `gpg --armor --export` or `sq key export` produce.
// Binary keyrings are not supported.
func ReadPublicKeys(r io.Reader) ([]Key, error) {
	keys, err := readArmoredKeyRing(r)
	if err != nil {
		return nil, err
	}
	return keys, nil
}

// ArmorPublicKey returns the public half of k as an ASCII-armored block, the
// form ReadPublicKeys, gpg --import and the backup recipients file use.
func ArmorPublicKey(k Key) (string, error) {
	if k == nil {
		return "", errors.New("pgp: nil key")
	}
	var b bytes.Buffer
	if err := serializeArmored(&b, v2.PublicKeyType, k.Serialize); err != nil {
		return "", err
	}
	return b.String(), nil
}

// ReadPrivateKey parses an armored private key (surrounding signatures and
// subkey packets are fine) and unlocks it with the passphrase. A
// passphrase-less key takes "". The returned Key can sign and decrypt without
// further unlocking: the primary key and every subkey are decrypted. A wrong
// passphrase makes the error wrap ErrPassphrase; armor that holds no private
// key material gives ErrNotPrivateKey.
func ReadPrivateKey(r io.Reader, passphrase string) (Key, error) {
	keys, err := readArmoredKeyRing(r)
	if err != nil {
		return nil, err
	}
	for _, key := range keys {
		if key.PrivateKey == nil {
			continue
		}
		if err := key.DecryptPrivateKeys([]byte(passphrase)); err != nil {
			return nil, fmt.Errorf("%w: the passphrase does not unlock the private key", ErrPassphrase)
		}
		return key, nil
	}
	return nil, ErrNotPrivateKey
}

// GenerateKeyPair makes a fresh PQC (v6) key pair for the given name and
// email, protects the private half with the passphrase ("" leaves it
// passphrase-less), and returns both halves ASCII-armored. It is
// GenerateKeyPairWithAlgorithm with the default PQC profile, which is what the
// app generates for new backup keys.
func GenerateKeyPair(name, email, passphrase string) (public string, private string, err error) {
	return GenerateKeyPairWithAlgorithm(name, email, passphrase, string(AlgorithmPQC))
}

// GenerateKeyPairWithAlgorithm makes a fresh key pair with the chosen profile.
// "pqc" generates a v6 ML-DSA-65+Ed25519 / ML-KEM-768+X25519 key; "rsa3072"
// and "ed25519" generate v4 keys that gpg 2.4 can import, unlock and use. The
// private half round-trips through ReadPrivateKey with the same passphrase.
func GenerateKeyPairWithAlgorithm(name, email, passphrase, algorithm string) (public string, private string, err error) {
	alg, err := ParseKeyAlgorithm(algorithm)
	if err != nil {
		return "", "", err
	}
	cfg, err := keyConfigForAlgorithm(alg)
	if err != nil {
		return "", "", err
	}
	entity, err := v2.NewEntity(name, "", email, cfg)
	if err != nil {
		return "", "", fmt.Errorf("pgp: generate key pair: %w", err)
	}

	var publicBuf, privateBuf bytes.Buffer
	if err := serializeArmored(&publicBuf, v2.PublicKeyType, entity.Serialize); err != nil {
		return "", "", err
	}

	// Protect the primary key and every subkey before serializing the private
	// half. SerializePrivateWithoutSigning emits the already-made
	// self-signatures as they are, so the protected material needs no
	// re-signing pass (and re-signing an encrypted v6 key would fail).
	if passphrase != "" {
		if err := entity.EncryptPrivateKeys([]byte(passphrase), cfg); err != nil {
			return "", "", fmt.Errorf("pgp: protect private key: %w", err)
		}
	}
	err = serializeArmored(&privateBuf, v2.PrivateKeyType, func(w io.Writer) error {
		return entity.SerializePrivateWithoutSigning(w, cfg)
	})
	if err != nil {
		return "", "", err
	}
	return publicBuf.String(), privateBuf.String(), nil
}

// messageConfigFor picks the message profile: any recipient that is not a
// v6 key advertising SEIPD v2 (in practice every v4 key, including gpg's)
// forces the classic profile so gpg 2.4 can still open the message. With no
// recipients, or only v6/PQC recipients, the modern RFC 9580 profile is used.
func messageConfigFor(recipients []Key) *packet.Config {
	modern := modernConfig()
	for _, recipient := range recipients {
		if recipient == nil || recipient.PrimaryKey == nil {
			continue
		}
		if recipient.PrimaryKey.Version != 6 {
			return classicMessageConfig()
		}
		sig, err := recipient.PrimarySelfSignature(modern.Now(), modern)
		if err != nil || sig == nil || !sig.SEIPDv2 {
			return classicMessageConfig()
		}
	}
	return modern
}

// prepareSigner validates that the signing key exists, has a private half and
// is unlocked before any packet is written, so a bad signerPassphrase fails
// without leaving a partial message behind. Unlocking mutates the entity in
// place, as the v1 implementation did.
func prepareSigner(signer Key, signerPass string, cfg *packet.Config) error {
	if signer == nil {
		return nil
	}
	key, ok := signer.SigningKeyById(cfg.Now(), cfg.SigningKey(), cfg)
	if !ok {
		return fmt.Errorf("pgp: signer key has no valid signing key")
	}
	if key.PrivateKey == nil {
		return errors.New("pgp: signer key has no private half")
	}
	if key.PrivateKey.Encrypted {
		if err := key.PrivateKey.Decrypt([]byte(signerPass)); err != nil || key.PrivateKey.Encrypted {
			return fmt.Errorf("%w: the passphrase does not unlock the signing key", ErrPassphrase)
		}
	}
	return nil
}

// EncryptKeys streams an OpenPGP message of src into dst encrypted to every
// recipient's public key and — when passphrase != "" — also symmetrically to
// the passphrase, so the message carries both PKESK and SKESK packets and any
// one of the recipients' private keys or the passphrase alone can open it.
// When signer != nil the message is signed with that private key, which is
// unlocked with signerPass ("" for a passphrase-less key; a key that signerPass
// cannot open makes the error wrap ErrPassphrase).
//
// At least one of passphrase and recipients must be given. New messages use
// the modern RFC 9580 profile (AES-256/OCB, Argon2 S2K, SEIPD v2) unless a v4
// recipient is present, in which case they fall back to the classic AES-256,
// Iterated+Salted S2K, SEIPD v1/MDC profile that gpg 2.4 can read. The output
// is binary, uncompressed and streamed in both directions: no file is
// buffered whole.
func EncryptKeys(dst io.Writer, src io.Reader, passphrase string, recipients []Key, signer Key, signerPass string) error {
	if passphrase == "" && len(recipients) == 0 {
		return fmt.Errorf("%w: give a passphrase, at least one recipient, or both", ErrNoKey)
	}
	cfg := messageConfigFor(recipients)
	if err := prepareSigner(signer, signerPass, cfg); err != nil {
		return err
	}

	var signers []*v2.Entity
	if signer != nil {
		signers = []*v2.Entity{signer}
	}
	var passwords [][]byte
	if passphrase != "" {
		passwords = [][]byte{[]byte(passphrase)}
	}

	var w io.WriteCloser
	var err error
	if len(recipients) == 0 {
		w, err = v2.SymmetricallyEncryptWithParams([]byte(passphrase), dst, &v2.EncryptParams{
			Config:  cfg,
			Signers: signers,
		})
	} else {
		w, err = v2.EncryptWithParams(dst, recipients, nil, &v2.EncryptParams{
			Config:    cfg,
			Signers:   signers,
			Passwords: passwords,
		})
	}
	if err != nil {
		return fmt.Errorf("pgp: start encryption: %w", err)
	}
	return finishMessage(src, w)
}

// DecryptAny decrypts a message that is key-encrypted, passphrase-encrypted,
// or both, into dst. The message may be binary or ASCII-armored. Pass
// whichever secret material is available: passphrase and/or unlocked private
// keys (a locked private key is also tried with the passphrase). The result
// says who signed the message; VerifyResult.Verified is true for an unsigned
// message and for a signature that checked out against one of the keys given.
// A signed message whose signature fails to verify — tampered data, or a
// signer whose key is not among the keys given — makes the error wrap
// ErrSignature after the whole body has been consumed. A wrong passphrase or
// failing integrity check wraps ErrPassphrase; input that is neither encrypted
// nor signed OpenPGP data wraps ErrNotEncrypted. An unencrypted but signed
// message (gpg --sign) is accepted too: it is just copied through and verified.
func DecryptAny(dst io.Writer, src io.Reader, passphrase string, keys []Key) (VerifyResult, error) {
	result := VerifyResult{Verified: true}
	body, err := messageBody(src)
	if err != nil {
		return result, err
	}

	// The OpenPGP reader asks for secret material again when the first
	// attempt did not produce a usable session key. Answer at most once; a
	// second request means nothing the caller gave us can decrypt the message.
	prompted := false
	prompt := func(candidates []v2.Key, symmetric bool) ([]byte, error) {
		if prompted {
			return nil, fmt.Errorf("%w: the passphrase and keys did not decrypt the message", ErrPassphrase)
		}
		prompted = true
		// Try to unlock locked private keys with the passphrase first: a
		// message encrypted only to public keys never asks for a passphrase.
		if passphrase != "" && len(candidates) > 0 {
			unlocked := false
			for _, candidate := range candidates {
				if candidate.Entity == nil {
					continue
				}
				if err := candidate.Entity.DecryptPrivateKeys([]byte(passphrase)); err == nil {
					unlocked = true
				}
			}
			if unlocked {
				return nil, nil // the keys are unlocked now; ReadMessage retries them
			}
		}
		if symmetric {
			return []byte(passphrase), nil
		}
		return nil, fmt.Errorf("%w: the passphrase does not unlock any given private key", ErrPassphrase)
	}

	keyring := make(v2.EntityList, 0, len(keys))
	for _, key := range keys {
		if key != nil {
			keyring = append(keyring, key)
		}
	}

	md, err := v2.ReadMessage(body, keyring, prompt, readConfig())
	if err != nil {
		if errors.Is(err, ErrPassphrase) {
			return result, err // our own prompt error, already descriptive
		}
		if errors.Is(err, pgperrors.ErrKeyIncorrect) {
			// No SKESK packet to try the passphrase against, and no given key
			// holds a secret for any PKESK packet.
			return result, fmt.Errorf("%w: the message is not encrypted to any given key and no passphrase applies", ErrNoKey)
		}
		// A tampered AEAD message can fail as soon as the reader starts.
		if isIntegrityError(err) {
			return result, fmt.Errorf("%w: %v", ErrPassphrase, err)
		}
		if prompted {
			return result, fmt.Errorf("%w: %v", ErrPassphrase, err)
		}
		return result, fmt.Errorf("%w: %v", ErrNotEncrypted, err)
	}
	if !md.IsEncrypted && !md.IsSigned {
		return result, ErrNotEncrypted
	}

	if err := copyStream(dst, md.UnverifiedBody); err != nil {
		// A wrong passphrase or tampered ciphertext shows up as a failed MDC
		// or AEAD tag check once the body has been read.
		if isIntegrityError(err) {
			return result, fmt.Errorf("%w: %v", ErrPassphrase, err)
		}
		return result, fmt.Errorf("pgp: decrypt: %w", err)
	}

	if md.IsSigned {
		result.SignedByKeyID = signatureKeyID(md)
		entity := signedByEntity(md)
		if entity != nil {
			result.SignedByName = KeyName(entity)
		}
		if md.SignedBy == nil || md.SignatureError != nil || entity == nil || !md.IsVerified {
			result.Verified = false
			if entity != nil {
				if md.SignatureError != nil {
					return result, fmt.Errorf("%w: %v", ErrSignature, md.SignatureError)
				}
				return result, fmt.Errorf("%w: signature was not verified", ErrSignature)
			}
			// The message claims a signature by a key we were not given, so
			// there is no way to trust it.
			result.SignedByName = ""
			return result, fmt.Errorf("%w: signed by unknown key %08X", ErrSignature, result.SignedByKeyID)
		}
	}
	return result, nil
}

// signedByEntity returns the entity of the signer, whether the signature
// verified or not. The v2 library only fills md.SignedBy on success; the
// selected candidate still knows the signing entity when verification failed.
func signedByEntity(md *v2.MessageDetails) *v2.Entity {
	if md.SignedBy != nil {
		return md.SignedBy.Entity
	}
	if md.SelectedCandidate != nil && md.SelectedCandidate.SignedByEntity != nil {
		return md.SelectedCandidate.SignedByEntity
	}
	for _, candidate := range md.SignatureCandidates {
		if candidate != nil && candidate.SignedByEntity != nil {
			return candidate.SignedByEntity
		}
	}
	return nil
}

// signatureKeyID extracts the signing key id from the v2 message details. The
// verified key wins; otherwise the selected (or first) signature candidate
// carries the issuer key id, including for a signer we were not given.
func signatureKeyID(md *v2.MessageDetails) uint64 {
	if md.SignedBy != nil && md.SignedBy.PublicKey != nil {
		return md.SignedBy.PublicKey.KeyId
	}
	if md.SelectedCandidate != nil && md.SelectedCandidate.IssuerKeyId != 0 {
		return md.SelectedCandidate.IssuerKeyId
	}
	for _, candidate := range md.SignatureCandidates {
		if candidate != nil && candidate.IssuerKeyId != 0 {
			return candidate.IssuerKeyId
		}
	}
	if md.Signature != nil && md.Signature.IssuerKeyId != nil {
		return *md.Signature.IssuerKeyId
	}
	return 0
}

// EncryptKeysFile encrypts srcPath into dstPath with EncryptKeys: encrypted to
// the given recipients' public keys and, when passphrase != "", also to the
// passphrase, signed when signer != nil. The destination is created with mode
// 0600 and is removed again if encryption fails, so no partial ciphertext is
// ever left behind. It returns the number of bytes written to dstPath.
func EncryptKeysFile(dstPath, srcPath, passphrase string, recipients []Key, signer Key, signerPass string) (int64, error) {
	return transformFile(dstPath, srcPath, passphrase, func(dst io.Writer, src io.Reader, _ string) error {
		return EncryptKeys(dst, src, passphrase, recipients, signer, signerPass)
	})
}

// readArmoredKeyRing parses every armored block in r, as `gpg --armor
// --export` or `sq key export` writes them: concatenated, each block one or
// more keys.
func readArmoredKeyRing(r io.Reader) ([]Key, error) {
	var keys []Key
	for {
		block, err := armor.Decode(r)
		if err == io.EOF {
			break
		}
		if err != nil {
			if len(keys) > 0 {
				break // trailing junk after usable keys: ignore it
			}
			return nil, fmt.Errorf("%w: %v", ErrNoKeys, err)
		}
		if block.Type != v2.PublicKeyType && block.Type != v2.PrivateKeyType {
			return nil, fmt.Errorf("%w: unexpected armor block type %q", ErrNoKeys, block.Type)
		}
		el, err := v2.ReadKeyRing(block.Body)
		if err != nil && len(el) == 0 {
			return nil, fmt.Errorf("pgp: parse keys: %w", err)
		}
		keys = append(keys, el...)
	}
	if len(keys) == 0 {
		return nil, ErrNoKeys
	}
	return keys, nil
}

// serializeArmored writes fn's packets into an armored block of the given
// type.
func serializeArmored(w io.Writer, blockType string, fn func(io.Writer) error) error {
	armored, err := armor.Encode(w, blockType, nil)
	if err != nil {
		return fmt.Errorf("pgp: armor: %w", err)
	}
	if err := fn(armored); err != nil {
		return fmt.Errorf("pgp: serialize key: %w", err)
	}
	if err := armored.Close(); err != nil {
		return fmt.Errorf("pgp: armor: %w", err)
	}
	return nil
}
