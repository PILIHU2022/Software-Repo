package pgp

import (
	"bytes"
	"strings"
	"testing"

	"github.com/ProtonMail/go-crypto/openpgp/packet"
)

// TestParseKeyAlgorithm checks the algorithm names accepted by the API: an
// empty name defaults to PQC, as the HTTP handler's optional field does.
func TestParseKeyAlgorithm(t *testing.T) {
	for _, tc := range []struct {
		in   string
		want Algorithm
		ok   bool
	}{
		{"", AlgorithmPQC, true},
		{"pqc", AlgorithmPQC, true},
		{" PQC ", AlgorithmPQC, true},
		{"rsa3072", AlgorithmRSA3072, true},
		{"ed25519", AlgorithmEd25519, true},
		{"rsa4096", "", false},
		{"nope", "", false},
	} {
		got, err := ParseKeyAlgorithm(tc.in)
		if tc.ok {
			if err != nil || got != tc.want {
				t.Errorf("ParseKeyAlgorithm(%q) = %q, %v; want %q, nil", tc.in, got, err, tc.want)
			}
		} else if err == nil {
			t.Errorf("ParseKeyAlgorithm(%q) = %q, nil; want an error", tc.in, got)
		}
	}
}

// TestGenerateKeyAlgorithms checks the three profiles: the default pqc one
// produces v6 ML-DSA/ML-KEM keys, while rsa3072 and ed25519 produce the v4
// algorithms gpg 2.4 can import (RSA; EdDSA + ECDH on Curve25519).
func TestGenerateKeyAlgorithms(t *testing.T) {
	for _, tc := range []struct {
		algorithm Algorithm
		version   int
		primary   packet.PublicKeyAlgorithm
		subkey    packet.PublicKeyAlgorithm
	}{
		{AlgorithmPQC, 6, packet.PubKeyAlgoMldsa65Ed25519, packet.PubKeyAlgoMlkem768X25519},
		{AlgorithmRSA3072, 4, packet.PubKeyAlgoRSA, packet.PubKeyAlgoRSA},
		{AlgorithmEd25519, 4, packet.PubKeyAlgoEdDSA, packet.PubKeyAlgoECDH},
	} {
		t.Run(string(tc.algorithm), func(t *testing.T) {
			pub, priv, err := GenerateKeyPairWithAlgorithm("Algo Test", "algo@example.com", "algo pass", string(tc.algorithm))
			if err != nil {
				t.Fatalf("GenerateKeyPairWithAlgorithm: %v", err)
			}
			keys, err := ReadPublicKeys(strings.NewReader(pub))
			if err != nil {
				t.Fatalf("ReadPublicKeys: %v", err)
			}
			if len(keys) != 1 {
				t.Fatalf("got %d keys, want 1", len(keys))
			}
			k := keys[0]
			if k.PrimaryKey.Version != tc.version || k.PrimaryKey.PubKeyAlgo != tc.primary {
				t.Fatalf("primary version=%d algo=%v, want version=%d algo=%v",
					k.PrimaryKey.Version, k.PrimaryKey.PubKeyAlgo, tc.version, tc.primary)
			}
			found := false
			for _, s := range k.Subkeys {
				if s.PublicKey.PubKeyAlgo == tc.subkey {
					found = true
				}
			}
			if !found {
				t.Fatalf("no encryption subkey with algo %v", tc.subkey)
			}

			key, err := ReadPrivateKey(strings.NewReader(priv), "algo pass")
			if err != nil {
				t.Fatalf("ReadPrivateKey: %v", err)
			}
			var cipher bytes.Buffer
			if err := EncryptKeys(&cipher, strings.NewReader("one round trip"), "", keys, key, "algo pass"); err != nil {
				t.Fatalf("EncryptKeys: %v", err)
			}
			var got bytes.Buffer
			if _, err := DecryptAny(&got, bytes.NewReader(cipher.Bytes()), "", []Key{key}); err != nil {
				t.Fatalf("DecryptAny: %v", err)
			}
			if got.String() != "one round trip" {
				t.Fatalf("round trip = %q", got.String())
			}
		})
	}
}
