package service

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/backup"
)

// networkTestService is a core signed in to the in-process fake netdisk with
// automatic backups configured over a temporary folder: enough for the
// automatic gate to have something it can start, or skip.
func networkTestService(t *testing.T) *Service {
	t.Helper()
	dir := t.TempDir()
	folder := filepath.Join(dir, "照片")
	if err := os.MkdirAll(folder, 0o700); err != nil {
		t.Fatalf("mkdir: %v", err)
	}
	if err := os.WriteFile(filepath.Join(folder, "a.txt"), []byte("hello"), 0o600); err != nil {
		t.Fatalf("write: %v", err)
	}
	set := Settings{Backup: BackupSettings{Auto: true, Interval: 15}}
	set.Backup.Folders = append(set.Backup.Folders, backup.Folder{Local: folder, Remote: "照片"})
	if err := set.Save(dir); err != nil {
		t.Fatalf("save settings: %v", err)
	}
	s, err := New(Config{DataDir: dir})
	if err != nil {
		t.Fatalf("service.New: %v", err)
	}
	// SignInFake goes through attach, which is also what schedules the launch
	// run, and gives the backup a netdisk to upload to.
	if err := s.SignInFake(); err != nil {
		t.Fatalf("SignInFake: %v", err)
	}
	t.Cleanup(s.Close)
	return s
}

// stopScheduledRun takes the launch's timer out of the way, so a test decides
// when an automatic attempt happens instead of waiting four seconds for it.
func stopScheduledRun(t *testing.T, s *Service) {
	t.Helper()
	b := &s.backup
	b.mu.Lock()
	if b.scheduler != nil {
		b.scheduler.Stop()
		b.scheduler = nil
	}
	b.nextRun = time.Time{}
	b.mu.Unlock()
}

// nextAutomaticRun is when the armed timer will fire.
func nextAutomaticRun(s *Service) time.Time {
	b := &s.backup
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.nextRun
}

// backupRunning says whether a run is under way.
func backupRunning(s *Service) bool {
	return s.BackupStatus().Running
}

// waitRunEnds cancels the run under way and waits for its goroutine, so a
// test does not leave one walking the state file behind it.
func waitRunEnds(t *testing.T, s *Service) {
	t.Helper()
	b := &s.backup
	b.mu.Lock()
	done := b.done
	b.mu.Unlock()
	s.CancelBackup()
	if done == nil {
		return
	}
	select {
	case <-done:
	case <-time.After(60 * time.Second):
		t.Error("the backup run never wound down")
	}
}

// waitNotice looks for the toast text the core published.
func waitNotice(t *testing.T, events <-chan Event, want string) {
	t.Helper()
	deadline := time.After(5 * time.Second)
	for {
		select {
		case e := <-events:
			if e.Type != "notice" {
				continue
			}
			data, _ := e.Data.(map[string]string)
			if strings.Contains(data["text"], want) {
				return
			}
		case <-deadline:
			t.Errorf("no notice containing %q was published", want)
			return
		}
	}
}

// Opening the app schedules the first automatic run a few seconds out: attach
// is what arms it, which the headless core was missing before.
func TestAttachSchedulesTheFirstAutomaticRun(t *testing.T) {
	s := networkTestService(t)
	b := &s.backup
	b.mu.Lock()
	scheduled := b.scheduler != nil
	next := b.nextRun
	b.mu.Unlock()
	if !scheduled {
		t.Fatal("attach armed no automatic run")
	}
	if d := time.Until(next); d > backupFirstDelay+time.Second || d < 0 {
		t.Errorf("first automatic run in %v, want about %v", d, backupFirstDelay)
	}
}

// On mobile data the automatic attempt does not start a run: it says why and
// arranges the next attempt a whole interval later, so a phone left on mobile
// data is not asked every four seconds.
func TestAutomaticBackupSkippedOnMobileData(t *testing.T) {
	s := networkTestService(t)
	stopScheduledRun(t, s)
	id, events := s.hub.Subscribe()
	defer s.hub.Unsubscribe(id)
	s.SetNetworkState(true, false)

	s.runScheduledBackup()
	if backupRunning(s) {
		t.Fatalf("a run started on mobile data")
	}
	waitNotice(t, events, "移动流量下已跳过自动备份")
	if d := time.Until(nextAutomaticRun(s)); d < 10*time.Minute {
		t.Errorf("next automatic attempt in %v, want an interval later", d)
	}
}

// In power saving mode the automatic attempt is skipped too, whatever the
// network: the switch is about the battery, not about mobile data.
func TestAutomaticBackupSkippedInPowerSave(t *testing.T) {
	s := networkTestService(t)
	stopScheduledRun(t, s)
	id, events := s.hub.Subscribe()
	defer s.hub.Unsubscribe(id)
	s.SetNetworkState(false, true)

	s.runScheduledBackup()
	if backupRunning(s) {
		t.Fatalf("a run started in power saving mode")
	}
	waitNotice(t, events, "省电模式下已跳过自动备份")
}

// With the switch off, the same mobile data lets the run go ahead.
func TestAutomaticBackupRunsWhenTheSwitchIsOff(t *testing.T) {
	s := networkTestService(t)
	stopScheduledRun(t, s)
	if err := s.UpdateSettings(func(st *Settings) {
		off := false
		st.WifiOnly = &off
	}); err != nil {
		t.Fatalf("UpdateSettings: %v", err)
	}
	s.SetNetworkState(true, false)

	s.runScheduledBackup()
	if !backupRunning(s) {
		t.Fatalf("no run started although 流量下不自动备份 is off")
	}
	waitRunEnds(t, s)
}

// An unmetered network is what automatic backups were always for: the
// scheduled attempt starts a run.
func TestAutomaticBackupRunsOnUnmeteredNetwork(t *testing.T) {
	s := networkTestService(t)
	stopScheduledRun(t, s)
	s.SetNetworkState(false, false)

	s.runScheduledBackup()
	if !backupRunning(s) {
		t.Fatalf("no run started on Wi-Fi")
	}
	waitRunEnds(t, s)
}

// 立即备份 / 继续 are the user's own choice: the gate is about automatic runs
// only, so a manual run starts on mobile data in power saving mode.
func TestManualBackupIgnoresTheAutomaticGate(t *testing.T) {
	s := networkTestService(t)
	stopScheduledRun(t, s)
	s.SetNetworkState(true, true)

	if err := s.StartBackup(nil); err != nil {
		t.Fatalf("StartBackup on mobile data: %v", err)
	}
	if !backupRunning(s) {
		t.Fatalf("a manual run did not start")
	}
	waitRunEnds(t, s)

	if _, err := s.ResumeBackup(); err != nil {
		t.Fatalf("ResumeBackup on mobile data: %v", err)
	}
	if !backupRunning(s) {
		t.Fatalf("a resumed run did not start")
	}
	waitRunEnds(t, s)
}

// The backup page learns from the status why automatic runs are paused.
func TestBackupStatusSaysWhyAutomaticRunsAreBlocked(t *testing.T) {
	s := networkTestService(t)
	stopScheduledRun(t, s)

	if got := s.BackupStatus().AutoBlocked; got != "" {
		t.Errorf("AutoBlocked on Wi-Fi = %q, want empty", got)
	}
	s.SetNetworkState(true, false)
	if got := s.BackupStatus().AutoBlocked; got != AutoBlockedMobile {
		t.Errorf("AutoBlocked on mobile data = %q, want %q", got, AutoBlockedMobile)
	}
	// Something to do first, so the power save reason is the only one left.
	s.SetNetworkState(false, true)
	if got := s.BackupStatus().AutoBlocked; got != AutoBlockedPowerSave {
		t.Errorf("AutoBlocked in power save = %q, want %q", got, AutoBlockedPowerSave)
	}
	// Turning the switch off takes the reason away again.
	if err := s.UpdateSettings(func(st *Settings) {
		off := false
		st.NoBackupOnPowerSave = &off
	}); err != nil {
		t.Fatalf("UpdateSettings: %v", err)
	}
	if got := s.BackupStatus().AutoBlocked; got != "" {
		t.Errorf("AutoBlocked after turning 省电下不自动备份 off = %q, want empty", got)
	}
	// With no automatic run configured there is nothing to explain.
	if err := s.UpdateSettings(func(st *Settings) { st.Backup.Auto = false }); err != nil {
		t.Fatalf("UpdateSettings: %v", err)
	}
	s.SetNetworkState(true, true)
	if got := s.BackupStatus().AutoBlocked; got != "" {
		t.Errorf("AutoBlocked with no automatic backup = %q, want empty", got)
	}
}

// Until the frontend says anything the core assumes an unmetered network and
// no power saving, so a core that cannot detect either never blocks a run.
func TestNetworkStateStartsNeutral(t *testing.T) {
	s, err := New(Config{DataDir: t.TempDir()})
	if err != nil {
		t.Fatalf("service.New: %v", err)
	}
	if got := s.NetworkState(); got.Metered || got.PowerSave {
		t.Errorf("initial network state = %+v, want neutral", got)
	}
	if got := s.autoBackupBlocked(Settings{}); got != "" {
		t.Errorf("autoBackupBlocked on a neutral state = %q, want empty", got)
	}
	if got := s.SetNetworkState(true, false); !got.Metered || got.PowerSave {
		t.Errorf("SetNetworkState returned %+v, want metered", got)
	}
	if got := s.NetworkState(); !got.Metered {
		t.Errorf("NetworkState = %+v, want metered", got)
	}
	if got := s.autoBackupBlocked(Settings{}); got != AutoBlockedMobile {
		t.Errorf("autoBackupBlocked on mobile data = %q, want %q", got, AutoBlockedMobile)
	}
}
