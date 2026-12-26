package pgp

import (
	"bytes"
	"crypto"
	"io"
	"testing"

	"github.com/ProtonMail/go-crypto/openpgp" // v1: the old implementation's package, used to make legacy fixtures
	"github.com/ProtonMail/go-crypto/openpgp/packet"
)

// TestDecryptReadsLegacyV1SymmetricMessage writes a file the way the previous
// version of the app did (go-crypto v1: SEIPD v1 with MDC, iterated+salted
// S2K) and checks the new reader still opens it.
func TestDecryptReadsLegacyV1SymmetricMessage(t *testing.T) {
	plain := randomBytes(t, 64<<10)
	const passphrase = "legacy passphrase"

	var cipher bytes.Buffer
	w, err := openpgp.SymmetricallyEncrypt(&cipher, []byte(passphrase), &openpgp.FileHints{IsBinary: true}, &packet.Config{
		DefaultCipher:          packet.CipherAES256,
		DefaultCompressionAlgo: packet.CompressionNone,
	})
	if err != nil {
		t.Fatalf("legacy SymmetricallyEncrypt: %v", err)
	}
	if _, err := w.Write(plain); err != nil {
		t.Fatal(err)
	}
	if err := w.Close(); err != nil {
		t.Fatal(err)
	}

	var got bytes.Buffer
	if err := Decrypt(&got, bytes.NewReader(cipher.Bytes()), passphrase); err != nil {
		t.Fatalf("Decrypt of a legacy v1 message: %v", err)
	}
	if !bytes.Equal(got.Bytes(), plain) {
		t.Fatal("legacy v1 symmetric round trip mismatch")
	}
}

// TestDecryptAnyReadsLegacyV1KeyMessage writes an old-style key pair and a
// message encrypted to it with the v1 package, then reads both with the new
// API: old keys and old key-encrypted .gpg files must keep working.
func TestDecryptAnyReadsLegacyV1KeyMessage(t *testing.T) {
	entity, err := openpgp.NewEntity("Legacy Backups", "", "legacy@example.com", &packet.Config{
		RSABits:     2048,
		DefaultHash: crypto.SHA256,
	})
	if err != nil {
		t.Fatalf("legacy NewEntity: %v", err)
	}
	var pub, priv bytes.Buffer
	if err := serializeArmored(&pub, "PGP PUBLIC KEY BLOCK", entity.Serialize); err != nil {
		t.Fatal(err)
	}
	if err := serializeArmored(&priv, "PGP PRIVATE KEY BLOCK", func(w io.Writer) error {
		return entity.SerializePrivateWithoutSigning(w, nil)
	}); err != nil {
		t.Fatal(err)
	}

	recipients, err := ReadPublicKeys(bytes.NewReader(pub.Bytes()))
	if err != nil {
		t.Fatalf("ReadPublicKeys of a legacy v1 key: %v", err)
	}
	key, err := ReadPrivateKey(bytes.NewReader(priv.Bytes()), "")
	if err != nil {
		t.Fatalf("ReadPrivateKey of a legacy v1 key: %v", err)
	}
	if got := KeyName(recipients[0]); got != "Legacy Backups <legacy@example.com>" {
		t.Fatalf("KeyName of a legacy v1 key = %q", got)
	}

	plain := randomBytes(t, 32<<10)
	var cipher bytes.Buffer
	w, err := openpgp.Encrypt(&cipher, []*openpgp.Entity{entity}, nil, nil, &packet.Config{
		DefaultCipher:          packet.CipherAES256,
		DefaultCompressionAlgo: packet.CompressionNone,
	})
	if err != nil {
		t.Fatalf("legacy Encrypt: %v", err)
	}
	if _, err := w.Write(plain); err != nil {
		t.Fatal(err)
	}
	if err := w.Close(); err != nil {
		t.Fatal(err)
	}

	var got bytes.Buffer
	if _, err := DecryptAny(&got, bytes.NewReader(cipher.Bytes()), "", []Key{key}); err != nil {
		t.Fatalf("DecryptAny of a legacy v1 key message: %v", err)
	}
	if !bytes.Equal(got.Bytes(), plain) {
		t.Fatal("legacy v1 key message round trip mismatch")
	}
}
