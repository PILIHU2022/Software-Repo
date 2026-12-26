package webapi

import (
	"strings"
	"testing"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/service"
)

// POST /api/backup/run with "background": true is gated by the network state
// pushed through /api/network: on mobile data it answers the status (with
// autoBlocked) and starts nothing, without treating the skip as an error.
func TestBackupRunBackgroundIsGatedByNetwork(t *testing.T) {
	api, _, base := startTestCore(t)

	var net service.NetworkState
	if err := postJSON(t, api, base+"/api/network", map[string]bool{
		"metered": true, "powerSave": false,
	}, &net); err != nil {
		t.Fatalf("POST /api/network: %v", err)
	}

	var st service.BackupStatus
	if err := postJSON(t, api, base+"/api/backup/run", map[string]any{"background": true}, &st); err != nil {
		t.Fatalf("POST /api/backup/run background: %v", err)
	}
	if st.Running {
		t.Fatal("a background run started on mobile data")
	}
	if st.AutoBlocked != service.AutoBlockedMobile {
		t.Errorf("autoBlocked = %q, want %q", st.AutoBlocked, service.AutoBlockedMobile)
	}

	// Without the flag the request keeps the manual semantics: it is not
	// gated, so with no folders configured it gets as far as the folders
	// check and answers its error.
	var failed struct {
		Error string `json:"error"`
	}
	if err := postJSON(t, api, base+"/api/backup/run", map[string]any{}, &failed); err != nil {
		t.Fatalf("POST /api/backup/run manual: %v", err)
	}
	if !strings.Contains(failed.Error, "还没有选择要备份的文件夹") {
		t.Errorf("manual run error = %q, want the folders check", failed.Error)
	}

	// With the gate open the same background request gets past it and reaches
	// the same folders check.
	if err := postJSON(t, api, base+"/api/network", map[string]bool{
		"metered": false, "powerSave": false,
	}, &net); err != nil {
		t.Fatalf("POST /api/network (unmetered): %v", err)
	}
	failed.Error = ""
	if err := postJSON(t, api, base+"/api/backup/run", map[string]any{"background": true}, &failed); err != nil {
		t.Fatalf("POST /api/backup/run background (unmetered): %v", err)
	}
	if !strings.Contains(failed.Error, "还没有选择要备份的文件夹") {
		t.Errorf("background run on Wi-Fi error = %q, want the folders check", failed.Error)
	}
}
