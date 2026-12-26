package service

// NetworkState is what the frontend reports about the device's network and
// power state. A headless Go core cannot see a phone's mobile data or the
// system's battery saver, so the Flutter side (Kotlin's ConnectivityManager
// and PowerManager) pushes it here over POST /api/network; the core uses it
// to gate automatic backups and to say why they are skipped.
type NetworkState struct {
	// Metered is true on mobile data (and on any other metered link).
	Metered bool `json:"metered"`
	// PowerSave is the system's power saving mode, not the app's own choice.
	PowerSave bool `json:"powerSave"`
}

// Reasons an automatic backup is skipped, as BackupStatus.autoBlocked reports
// them; "" means automatic runs may go ahead.
const (
	AutoBlockedMobile    = "mobile"
	AutoBlockedPowerSave = "power-save"
)

// NetworkState returns the last state the frontend reported. Until it says
// anything the core assumes an unmetered network and no power saving, so
// nothing is ever skipped because detection has not happened yet.
func (s *Service) NetworkState() NetworkState {
	s.netMu.Lock()
	defer s.netMu.Unlock()
	return s.net
}

// SetNetworkState records the frontend's state and returns it. The caller
// sends the full state every time, so the core never keeps a stale one.
func (s *Service) SetNetworkState(metered, powerSave bool) NetworkState {
	next := NetworkState{Metered: metered, PowerSave: powerSave}
	s.netMu.Lock()
	changed := s.net != next
	s.net = next
	s.netMu.Unlock()
	if changed {
		// The backup page's 「自动备份不会运行」 line is part of the backup
		// status, so a change of network republishes it.
		s.publish("backup", s.BackupStatus())
	}
	return next
}

// autoBackupBlocked says why an automatic backup may not start right now, ""
// when it may: mobile data while wifi_only is on, or power saving mode while
// no_backup_on_power_save is on. Manual runs never ask this: 备份 and 继续 are
// always the user's own choice.
//
// The metered check comes first, so a phone on mobile data in power saving
// mode tells the user about the data it is saving.
func (s *Service) autoBackupBlocked(set Settings) string {
	net := s.NetworkState()
	if net.Metered && set.WifiOnlyOrDefault() {
		return AutoBlockedMobile
	}
	if net.PowerSave && set.NoBackupOnPowerSaveOrDefault() {
		return AutoBlockedPowerSave
	}
	return ""
}

// autoBlockedNotice says a skipped automatic run in words, for the toast.
func autoBlockedNotice(reason string) string {
	switch reason {
	case AutoBlockedMobile:
		return "移动流量下已跳过自动备份"
	case AutoBlockedPowerSave:
		return "省电模式下已跳过自动备份"
	}
	return ""
}
