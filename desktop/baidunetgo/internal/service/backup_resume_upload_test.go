package service

import (
	"bytes"
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/backup"
)

// The engine's upload checkpoints and local MD5 cache must survive a restart
// through backup-state.json: without them a resumed run sends the file from
// its first part again and hashes every file anew.
func TestBackupStatePersistsUploadsAndLocalMD5(t *testing.T) {
	dir := t.TempDir()
	s := &Service{cfg: Config{DataDir: dir}, hub: NewHub()}
	s.backup.mu.Lock()
	s.loadBackupStateLocked()
	st := s.backup.st
	if st.Uploads == nil {
		st.Uploads = map[string]backup.UploadCheckpoint{}
	}
	if st.LocalMD5 == nil {
		st.LocalMD5 = map[string]backup.LocalMD5Entry{}
	}
	want := backup.UploadCheckpoint{
		Remote:  "/备份/a.bin",
		Size:    10,
		ModNano: 123,
		State:   backup.UploadState{Size: 10, Mtime: 123, MD5: "abc", ID: "up1", Parts: []string{"p1", ""}},
	}
	st.Uploads["/sdcard/a.bin"] = want
	st.LocalMD5["/sdcard/a.bin"] = backup.LocalMD5Entry{MD5: "abc", Size: 10, ModNano: 123}
	s.saveBackupStateLocked()
	s.backup.mu.Unlock()

	s2 := &Service{cfg: Config{DataDir: dir}, hub: NewHub()}
	s2.backup.mu.Lock()
	s2.loadBackupStateLocked()
	gotSt := s2.backup.st
	s2.backup.mu.Unlock()
	got, ok := gotSt.Uploads["/sdcard/a.bin"]
	if !ok {
		t.Fatalf("Uploads lost after reload: %+v", gotSt.Uploads)
	}
	if got.Remote != want.Remote || got.Size != want.Size || got.ModNano != want.ModNano ||
		got.State.ID != want.State.ID || got.State.MD5 != want.State.MD5 ||
		len(got.State.Parts) != 2 || got.State.Parts[0] != "p1" {
		t.Errorf("Uploads[/sdcard/a.bin] = %+v, want %+v", got, want)
	}
	md, ok := gotSt.LocalMD5["/sdcard/a.bin"]
	if !ok || md.MD5 != "abc" || md.Size != 10 || md.ModNano != 123 {
		t.Errorf("LocalMD5[/sdcard/a.bin] = %+v (ok %v), want abc / 10 / 123", md, ok)
	}
}

// The page shows the speed of the uploads under way as one number: the sum of
// the uploading files' speeds, leaving out paused or quiet files. It is 0
// when no run is uploading.
func TestBackupStatusReportsUploadSpeed(t *testing.T) {
	s := pauseTestService(t)
	b := &s.backup
	now := time.Now()
	b.mu.Lock()
	b.loaded = true
	b.st = backup.NewState()
	b.running = true
	b.paused = false
	b.inflight.files = map[string]*inflightFile{
		"/备份/a.bin": {bf: BackupFile{Remote: "/备份/a.bin", State: backupFileUploading, Speed: 100}, at: now, seen: now},
		"/备份/b.bin": {bf: BackupFile{Remote: "/备份/b.bin", State: backupFileUploading, Speed: 200}, at: now, seen: now},
		"/备份/c.bin": {bf: BackupFile{Remote: "/备份/c.bin", State: backupFilePaused, Speed: 99}, at: now, seen: now},
	}
	b.mu.Unlock()

	st := s.BackupStatus()
	if st.UploadSpeed != 300 {
		t.Fatalf("UploadSpeed = %v, want 300 (100 + 200, the paused file's 99 left out)", st.UploadSpeed)
	}
	data, err := json.Marshal(st)
	if err != nil {
		t.Fatalf("marshal status: %v", err)
	}
	if !strings.Contains(string(data), `"uploadSpeed":300`) {
		t.Errorf("status JSON %s does not contain \"uploadSpeed\":300", data)
	}

	b.mu.Lock()
	b.paused = true
	b.mu.Unlock()
	if got := s.BackupStatus().UploadSpeed; got != 0 {
		t.Errorf("upload speed of a paused run = %v, want 0", got)
	}

	// A quiet file leaves the total and its row's speed, and a run that is
	// over reports no speed at all.
	b.mu.Lock()
	b.paused = false
	old := now.Add(-10 * time.Second)
	b.inflight.files["/备份/a.bin"].at = old
	b.inflight.files["/备份/a.bin"].seen = old
	b.mu.Unlock()
	st = s.BackupStatus()
	if st.UploadSpeed != 200 {
		t.Errorf("UploadSpeed with a quiet file = %v, want 200", st.UploadSpeed)
	}
	if row := fileRow(t, st, "/备份/a.bin"); row.Speed != 0 {
		t.Errorf("quiet file speed = %v, want 0", row.Speed)
	}
	b.mu.Lock()
	b.running = false
	b.mu.Unlock()
	if got := s.BackupStatus().UploadSpeed; got != 0 {
		t.Errorf("upload speed of a finished run = %v, want 0", got)
	}
}

// Stopping a paused run ends the pause: after 暂停 then 停止, 开始 starts a new
// run instead of being refused with 备份已暂停.
func TestCancelBackupClearsPausedFlag(t *testing.T) {
	s := pauseTestService(t)
	b := &s.backup
	canceled := false
	b.mu.Lock()
	b.paused = true
	b.running = false
	b.ctrl = backup.NewControl()
	b.scheduler = time.AfterFunc(time.Hour, func() {})
	b.nextRun = time.Now().Add(time.Hour)
	b.cancelFn = func() { canceled = true }
	b.mu.Unlock()

	if !s.BackupStatus().Paused {
		t.Fatal("status before CancelBackup is not paused")
	}
	s.CancelBackup()
	st := s.BackupStatus()
	if st.Paused {
		t.Fatal("Paused is still true after CancelBackup: 开始 would be refused")
	}
	if st.Running {
		t.Fatal("a canceled paused run reports itself running")
	}
	b.mu.Lock()
	defer b.mu.Unlock()
	if !canceled {
		t.Error("CancelBackup did not cancel the run's context")
	}
	if b.scheduler != nil || !b.nextRun.IsZero() {
		t.Errorf("scheduler %v nextRun %v, want the automatic run dropped", b.scheduler, b.nextRun)
	}
}

// The engine's upload checkpoint converts into the netdisk client's state and
// back, copying the slices so the two sides share no memory.
func TestUploadStateConversionCopiesSlices(t *testing.T) {
	engine := backup.UploadState{
		Size:   5 << 20,
		Mtime:  42,
		MD5:    "md5",
		Slice:  "slice",
		CRC32:  7,
		Blocks: []string{"b0", "b1"},
		ID:     "up1",
		Parts:  []string{"p0", ""},
	}
	client := uploadStateFromEngine(engine)
	if client.Size != engine.Size || client.Mtime != engine.Mtime || client.MD5 != engine.MD5 ||
		client.Slice != engine.Slice || client.CRC32 != engine.CRC32 || client.ID != engine.ID {
		t.Fatalf("from engine = %+v, want %+v", *client, engine)
	}
	if len(client.Blocks) != 2 || client.Blocks[0] != "b0" || len(client.Parts) != 2 || client.Parts[1] != "" {
		t.Fatalf("slices = %v / %v, want b0 and the empty part kept", client.Blocks, client.Parts)
	}
	client.Blocks[0], client.Parts[0] = "changed", "changed"
	if engine.Blocks[0] != "b0" || engine.Parts[0] != "p0" {
		t.Error("changing the converted state changed the engine's slices")
	}

	back := uploadStateToEngine(*client)
	if back.Size != engine.Size || back.ID != "up1" || back.CRC32 != engine.CRC32 ||
		len(back.Parts) != 2 || back.Parts[0] != "changed" {
		t.Errorf("back to engine = %+v", back)
	}
	client.Parts[0] = "again"
	if back.Parts[0] != "changed" {
		t.Error("changing the client state changed the engine's slice")
	}
}

// backupClient.UploadResumable hands the engine's checkpoint to the netdisk
// client and reports the state the client reached back to the engine.
func TestBackupClientUploadResumableWithFakeNetdisk(t *testing.T) {
	dir := t.TempDir()
	s, err := New(Config{DataDir: dir, Background: true})
	if err != nil {
		t.Fatalf("service.New: %v", err)
	}
	t.Cleanup(s.Close)
	if err := s.SignInFake(); err != nil {
		t.Fatalf("SignInFake: %v", err)
	}
	c, err := s.client()
	if err != nil {
		t.Fatalf("client: %v", err)
	}
	local := filepath.Join(dir, "upload.bin")
	data := bytes.Repeat([]byte("0123456789abcdef"), 5<<20/16)
	if err := os.WriteFile(local, data, 0o600); err != nil {
		t.Fatalf("write file: %v", err)
	}
	cl := backupClient{c: c, parallel: 1}
	ctx, cancel := context.WithCancel(context.Background())
	var notes []backup.UploadState
	err = cl.UploadResumable(ctx, local, "/备份/upload.bin", nil, nil, func(st backup.UploadState) {
		notes = append(notes, st)
		if st.ID != "" && len(st.Parts) == 2 && st.Parts[0] != "" {
			// Stop right after the first of two parts reached the netdisk.
			cancel()
		}
	})
	cancel()
	if err == nil {
		t.Fatal("UploadResumable finished although canceled after the first part")
	}
	if len(notes) == 0 {
		t.Fatal("UploadResumable reported no checkpoint")
	}
	last := notes[len(notes)-1]
	if last.Size != int64(len(data)) || last.ID == "" || last.Mtime == 0 ||
		len(last.Parts) != 2 || last.Parts[0] == "" || last.Parts[1] != "" {
		t.Fatalf("last checkpoint = %+v, want size %d, id and part 0 only", last, len(data))
	}
	if got := s.fakeSrv.Data("/备份/upload.bin"); got != nil {
		t.Fatalf("canceled upload was already joined: %d bytes", len(got))
	}

	// A later try goes on from the checkpoint and sends only the missing part.
	sentParts := 0
	if err := cl.UploadResumable(context.Background(), local, "/备份/upload.bin", &last, nil, func(backup.UploadState) {
		sentParts++
	}); err != nil {
		t.Fatalf("UploadResumable from checkpoint: %v", err)
	}
	// fakeUpload notes once per part sent; only the missing part is sent.
	if sentParts != 1 {
		t.Errorf("resumed upload note calls = %d, want 1 (only the missing part uploaded)", sentParts)
	}
	if got := s.fakeSrv.Data("/备份/upload.bin"); !bytes.Equal(got, data) {
		t.Errorf("after the resumed upload the fake netdisk holds %d bytes, want %d", len(got), len(data))
	}
}
