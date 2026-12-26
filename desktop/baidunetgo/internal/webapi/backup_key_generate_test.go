package webapi

import (
	"strings"
	"testing"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/pgp"
)

// TestBackupKeyGenerateAlgorithm covers the optional "algorithm" body field of
// POST /api/backup/keys/generate: absent means the PQC (v6) default, and the
// rsa3072/ed25519 v4 profiles are passed through to the core.
func TestBackupKeyGenerateAlgorithm(t *testing.T) {
	api, base, _ := startCoreOnly(t)

	var rsaResp struct {
		Public string `json:"public"`
		Error  string `json:"error"`
	}
	if err := postJSON(t, api, base+"/api/backup/keys/generate", map[string]any{
		"name": "Algo", "email": "algo@example.com", "passphrase": "algo-pass", "algorithm": "rsa3072",
	}, &rsaResp); err != nil {
		t.Fatalf("POST keys/generate (rsa3072): %v", err)
	}
	if rsaResp.Error != "" {
		t.Fatalf("rsa3072 generate answered %q", rsaResp.Error)
	}
	keys, err := pgp.ReadPublicKeys(strings.NewReader(rsaResp.Public))
	if err != nil || len(keys) == 0 {
		t.Fatalf("rsa3072 public key: %v", err)
	}
	if keys[0].PrimaryKey.Version != 4 {
		t.Fatalf("rsa3072 key version = %d, want 4", keys[0].PrimaryKey.Version)
	}

	// No algorithm field: the handler passes "" through and the core picks PQC.
	var defResp struct {
		Public string `json:"public"`
		Error  string `json:"error"`
	}
	if err := postJSON(t, api, base+"/api/backup/keys/generate", map[string]any{
		"name": "Algo", "email": "algo@example.com", "passphrase": "algo-pass",
	}, &defResp); err != nil {
		t.Fatalf("POST keys/generate (default): %v", err)
	}
	if defResp.Error != "" {
		t.Fatalf("default generate answered %q", defResp.Error)
	}
	keys, err = pgp.ReadPublicKeys(strings.NewReader(defResp.Public))
	if err != nil || len(keys) == 0 || keys[0].PrimaryKey.Version != 6 {
		t.Fatalf("default key is not PQC v6: err=%v", err)
	}

	var badResp struct {
		Error string `json:"error"`
	}
	if err := postJSON(t, api, base+"/api/backup/keys/generate", map[string]any{
		"name": "Algo", "email": "algo@example.com", "passphrase": "algo-pass", "algorithm": "rsa4096",
	}, &badResp); err != nil {
		t.Fatalf("POST keys/generate (bad algorithm): %v", err)
	}
	if !strings.Contains(badResp.Error, "algorithm") {
		t.Fatalf("unknown algorithm error = %q, want mention of the algorithm", badResp.Error)
	}
}
