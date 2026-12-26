package service

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/fakepan"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/transfer"
)

// TestAttachResumesInterruptedTransfers signs in over a queue the app was
// killed in the middle of: the task that was running goes on by itself and
// the core says so, while the one the user paused and the one already done
// stay as they were.
func TestAttachResumesInterruptedTransfers(t *testing.T) {
	dir := t.TempDir()
	// Measure the sample file with a fake netdisk of our own, so the task
	// says the size the core's fake netdisk will serve.
	sample := fakepan.New()
	data := append([]byte(nil), sample.Data("/文档/旅行计划.md")...)
	sample.Close()
	if len(data) == 0 {
		t.Fatal("the fake netdisk has no 旅行计划.md")
	}
	local := filepath.Join(dir, "旅行计划.md")
	// transfers.json as the last save left it: one running (the app died),
	// one paused (the user stopped it) and one done.
	tasks := []transfer.Task{
		{ID: 1, Kind: transfer.Download, Name: "旅行计划.md", Remote: "/文档/旅行计划.md",
			Local: local, Size: int64(len(data)), State: transfer.Running},
		{ID: 2, Kind: transfer.Download, Name: "停.bin", Remote: "/文档/停.bin",
			Local: filepath.Join(dir, "停.bin"), Size: 1024, State: transfer.Paused},
		{ID: 3, Kind: transfer.Download, Name: "好.bin", Remote: "/文档/好.bin",
			Local: filepath.Join(dir, "好.bin"), Size: 10, Done: 10, State: transfer.Done},
	}
	saved, err := json.Marshal(tasks)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "transfers.json"), saved, 0o600); err != nil {
		t.Fatal(err)
	}

	s, err := New(Config{DataDir: dir, Fake: true})
	if err != nil {
		t.Fatalf("service.New: %v", err)
	}
	t.Cleanup(s.Close)
	id, events := s.hub.Subscribe()
	defer s.hub.Unsubscribe(id)
	// SignInFake attaches the manager, exactly as a real sign-in does.
	if err := s.SignInFake(); err != nil {
		t.Fatalf("SignInFake: %v", err)
	}

	waitNotice(t, events, "已继续 1 个未完成的传输")
	deadline := time.Now().Add(10 * time.Second)
	for {
		states := map[string]string{}
		for _, x := range s.Transfers().Tasks {
			states[x.Name] = x.State
		}
		if states["旅行计划.md"] == "done" {
			if got := states["停.bin"]; got != "paused" {
				t.Errorf("「停.bin」is %q, want the user's paused task left alone", got)
			}
			if got := states["好.bin"]; got != "done" {
				t.Errorf("「好.bin」is %q, want the done task left alone", got)
			}
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("the resumed download never finished: %+v", s.Transfers().Tasks)
		}
		time.Sleep(10 * time.Millisecond)
	}
	got, err := os.ReadFile(local)
	if err != nil || !bytes.Equal(got, data) {
		t.Fatalf("the download's content differs (%d bytes, %v)", len(got), err)
	}
}
