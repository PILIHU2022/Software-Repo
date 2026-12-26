package webapi

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"
)

// backupFileRoutes are the three per-file buttons of the upload list.
var backupFileRoutes = []string{
	"/api/backup/file/pause",
	"/api/backup/file/resume",
	"/api/backup/file/cancel",
}

// The routes are POSTs that carry the file's full netdisk path and answer with
// the 备份 status; a body without a file is a bad request through fail().
func TestBackupFileRoutesCheckTheirBody(t *testing.T) {
	api, base, _ := startCoreOnly(t)
	for _, route := range backupFileRoutes {
		var st struct {
			Error string `json:"error"`
		}
		if err := postJSON(t, api, base+route, map[string]any{}, &st); err != nil {
			t.Fatalf("%s: %v", route, err)
		}
		if !strings.Contains(st.Error, "请指定文件") {
			t.Errorf("%s with no remote answered %q, want 请指定文件", route, st.Error)
		}
		// An explicit empty path is the same thing.
		if err := postJSON(t, api, base+route, map[string]any{"remote": "  "}, &st); err != nil {
			t.Fatalf("%s: %v", route, err)
		}
		if !strings.Contains(st.Error, "请指定文件") {
			t.Errorf("%s with an empty remote answered %q, want 请指定文件", route, st.Error)
		}
	}
}

// The routes are POST only.
func TestBackupFileRoutesArePosts(t *testing.T) {
	api, base, _ := startCoreOnly(t)
	for _, route := range backupFileRoutes {
		res, err := http.Get(base + route + "?token=" + api.Token())
		if err != nil {
			t.Fatalf("%s: %v", route, err)
		}
		res.Body.Close()
		if res.StatusCode != http.StatusMethodNotAllowed {
			t.Errorf("%s GET answered %d, want 405", route, res.StatusCode)
		}
	}
}

// Without a run there is no file to pause: the call is an error the page shows,
// and the answer is the JSON error fail() writes.
func TestBackupFileRoutesNeedARun(t *testing.T) {
	api, base, _ := startCoreOnly(t)
	for _, route := range backupFileRoutes {
		var st struct {
			Error string `json:"error"`
		}
		if err := postJSON(t, api, base+route, map[string]any{"remote": "/备份/a.heic"}, &st); err != nil {
			t.Fatalf("%s: %v", route, err)
		}
		if !strings.Contains(st.Error, "备份没有在运行") {
			t.Errorf("%s without a run answered %q, want 备份没有在运行", route, st.Error)
		}
	}
}

// The status the routes answer with is a 备份 status, and it carries the plan and
// the remaining count under the names the page decodes.
func TestBackupStatusJSONCarriesPlanAndRemaining(t *testing.T) {
	api, base, _ := startCoreOnly(t)
	var raw map[string]any
	if err := getJSON(t, api, base+"/api/backup", &raw); err != nil {
		t.Fatalf("GET /api/backup: %v", err)
	}
	for _, key := range []string{"plan", "remaining", "running"} {
		if _, ok := raw[key]; !ok {
			t.Errorf("status JSON has no %q: %v", key, raw)
		}
	}
	if v, ok := raw["plan"].(float64); !ok || v != 0 {
		t.Errorf("plan = %v, want 0 before any run", raw["plan"])
	}
	if v, ok := raw["remaining"].(float64); !ok || v != 0 {
		t.Errorf("remaining = %v, want 0 before any run", raw["remaining"])
	}
	data, _ := json.Marshal(raw)
	if !strings.Contains(string(data), `"plan":0`) {
		t.Errorf("status JSON %s does not spell out plan:0", data)
	}
}
