package webapi

import (
	"strings"
	"testing"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/pgp"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/service"
)

type backupSignerResponse struct {
	service.BackupStatus
	Error string `json:"error"`
}

// apiSignerByName returns the signer whose User ID names it. Name is the
// primary identity as the User ID writes it ("Name <email>"), matching what
// the 密钥 page shows as the key's own User ID.
func apiSignerByName(t *testing.T, signers []service.BackupSigner, name, email string) service.BackupSigner {
	t.Helper()
	for _, signer := range signers {
		if signer.Name == name+" <"+email+">" {
			return signer
		}
	}
	t.Fatalf("signer %s <%s> not found in %+v", name, email, signers)
	return service.BackupSigner{}
}

func TestBackupSignerManagementEndpoints(t *testing.T) {
	api, base, _ := startCoreOnly(t)

	_, firstPrivate, err := pgp.GenerateKeyPairWithAlgorithm(
		"Web Signer One", "web-signer-one@example.com", "", string(pgp.AlgorithmEd25519),
	)
	if err != nil {
		t.Fatalf("generate first signer: %v", err)
	}
	_, secondPrivate, err := pgp.GenerateKeyPairWithAlgorithm(
		"Web Signer Two", "web-signer-two@example.com", "second-pass", string(pgp.AlgorithmEd25519),
	)
	if err != nil {
		t.Fatalf("generate second signer: %v", err)
	}

	var imported backupSignerResponse
	if err := postJSON(t, api, base+"/api/backup/keys/import", map[string]any{
		"kind": "signer", "data": firstPrivate, "passphrase": "", "label": "First API Label",
	}, &imported); err != nil {
		t.Fatalf("import first signer: %v", err)
	}
	if imported.Error != "" {
		t.Fatalf("import first signer answered %q", imported.Error)
	}
	if len(imported.Signers) != 1 {
		t.Fatalf("signers after first import = %d, want 1", len(imported.Signers))
	}
	first := apiSignerByName(t, imported.Signers, "Web Signer One", "web-signer-one@example.com")
	if first.Label != "First API Label" || !first.Selected || imported.Signer == nil {
		t.Fatalf("first imported signer = %+v, active=%+v", first, imported.Signer)
	}

	var secondImport backupSignerResponse
	if err := postJSON(t, api, base+"/api/backup/keys/import", map[string]any{
		"kind": "signer", "data": secondPrivate, "passphrase": "second-pass",
	}, &secondImport); err != nil {
		t.Fatalf("import second signer: %v", err)
	}
	if secondImport.Error != "" {
		t.Fatalf("import second signer answered %q", secondImport.Error)
	}
	if len(secondImport.Signers) != 2 {
		t.Fatalf("signers after second import = %d, want 2", len(secondImport.Signers))
	}
	if secondImport.Signer == nil || secondImport.Signer.Fingerprint != first.Fingerprint {
		t.Fatalf("second import stole the selection: %+v", secondImport.Signer)
	}
	second := apiSignerByName(t, secondImport.Signers, "Web Signer Two", "web-signer-two@example.com")

	var selected backupSignerResponse
	if err := postJSON(t, api, base+"/api/backup/keys/select", map[string]any{
		"id": second.ID,
	}, &selected); err != nil {
		t.Fatalf("select second signer: %v", err)
	}
	if selected.Error != "" || selected.Signer == nil || selected.Signer.Fingerprint != second.Fingerprint {
		t.Fatalf("select answered signer=%+v error=%q", selected.Signer, selected.Error)
	}

	var labeled backupSignerResponse
	if err := postJSON(t, api, base+"/api/backup/keys/label", map[string]any{
		"id": first.Fingerprint, "label": "  Renamed Key  ",
	}, &labeled); err != nil {
		t.Fatalf("label signer: %v", err)
	}
	first = apiSignerByName(t, labeled.Signers, "Web Signer One", "web-signer-one@example.com")
	if first.Label != "Renamed Key" {
		t.Fatalf("label after update = %q, want Renamed Key", first.Label)
	}
	if err := postJSON(t, api, base+"/api/backup/keys/label", map[string]any{
		"id": first.ID, "label": "",
	}, &labeled); err != nil {
		t.Fatalf("clear signer label: %v", err)
	}
	first = apiSignerByName(t, labeled.Signers, "Web Signer One", "web-signer-one@example.com")
	if first.Label != "" {
		t.Fatalf("label after clear = %q, want empty", first.Label)
	}

	var untrusted backupSignerResponse
	if err := postJSON(t, api, base+"/api/backup/keys/trust", map[string]any{
		"id": second.Fingerprint, "trusted": false,
	}, &untrusted); err != nil {
		t.Fatalf("untrust selected signer: %v", err)
	}
	second = apiSignerByName(t, untrusted.Signers, "Web Signer Two", "web-signer-two@example.com")
	if second.Trusted || untrusted.Signer != nil {
		t.Fatalf("untrusted signer is still active: %+v", untrusted.Signer)
	}

	var denied backupSignerResponse
	if err := postJSON(t, api, base+"/api/backup/keys/select", map[string]any{
		"id": second.Fingerprint,
	}, &denied); err != nil {
		t.Fatalf("select untrusted signer request: %v", err)
	}
	if !strings.Contains(denied.Error, "不信任") {
		t.Fatalf("select untrusted signer error = %q, want trust error", denied.Error)
	}

	var trusted backupSignerResponse
	if err := postJSON(t, api, base+"/api/backup/keys/trust", map[string]any{
		"id": second.ID, "trusted": true,
	}, &trusted); err != nil {
		t.Fatalf("restore signer trust: %v", err)
	}
	if err := postJSON(t, api, base+"/api/backup/keys/select", map[string]any{
		"id": second.Fingerprint,
	}, &selected); err != nil {
		t.Fatalf("reselect trusted signer: %v", err)
	}
	if selected.Error != "" || selected.Signer == nil || selected.Signer.Fingerprint != second.Fingerprint {
		t.Fatalf("reselect answered signer=%+v error=%q", selected.Signer, selected.Error)
	}

	var removed backupSignerResponse
	if err := postJSON(t, api, base+"/api/backup/keys/remove", map[string]any{
		"kind": "signer", "id": second.ID,
	}, &removed); err != nil {
		t.Fatalf("remove selected signer: %v", err)
	}
	if len(removed.Signers) != 1 || removed.Signers[0].Fingerprint != first.Fingerprint {
		t.Fatalf("signers after remove = %+v, want the first signer", removed.Signers)
	}
	if removed.Signer != nil {
		t.Fatalf("removed selected signer is still active: %+v", removed.Signer)
	}
}
