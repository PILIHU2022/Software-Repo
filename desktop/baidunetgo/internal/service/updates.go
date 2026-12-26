package service

import (
	"context"
	"errors"
	"os"
	"sync"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/updates"
)

// UpdateInfo is what the 更新 section shows.
type UpdateInfo struct {
	Current    string `json:"current"`
	Latest     string `json:"latest"`
	Notes      string `json:"notes,omitempty"`
	Newer      bool   `json:"newer"`
	CanInstall bool   `json:"canInstall"`
	Feed       string `json:"feed,omitempty"`
	URL        string `json:"url,omitempty"`
}

// updateState is the check's state.
type updateState struct {
	mu       sync.Mutex
	info     *updates.Info
	busy     bool
	err      string
	file     string
	progress float64
}

// updateFeed is the feed this build checks: the setting, else the feed
// baked into the build.
func (s *Service) updateFeed() string {
	set := s.Settings()
	if u := set.UpdateURL; u != "" {
		return u
	}
	return updates.DefaultFeed()
}

// CheckUpdate asks the feed for a newer build.
func (s *Service) CheckUpdate() (*UpdateInfo, error) {
	feed := s.updateFeed()
	if feed == "" {
		return nil, updates.ErrNotConfigured
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	info, err := updates.Check(ctx, feed, s.version)
	if err != nil {
		return nil, err
	}
	s.updates.mu.Lock()
	s.updates.info = info
	s.updates.err = ""
	s.updates.mu.Unlock()
	return &UpdateInfo{
		Current: s.version, Latest: info.Version, Notes: info.Notes, Newer: info.Newer,
		CanInstall: updates.CanInstall(), Feed: feed, URL: info.URL,
	}, nil
}

// DownloadUpdate fetches the newer build into the download directory and
// reports progress as an SSE event.
func (s *Service) DownloadUpdate() (string, error) {
	s.updates.mu.Lock()
	info := s.updates.info
	if s.updates.busy {
		s.updates.mu.Unlock()
		return "", errors.New("正在下载更新")
	}
	if info == nil || !info.Newer {
		s.updates.mu.Unlock()
		return "", errors.New("没有可下载的更新，请先检查更新")
	}
	s.updates.busy = true
	s.updates.progress = 0
	s.updates.mu.Unlock()

	dest := s.Settings().DownloadDirOrDefault()
	os.MkdirAll(dest, 0o755)
	var lastPub time.Time
	path, err := updates.Download(context.Background(), info, dest, func(done, total int64) {
		s.updates.mu.Lock()
		if total > 0 {
			s.updates.progress = float64(done) / float64(total)
		}
		pub := time.Since(lastPub) > 250*time.Millisecond
		if pub {
			lastPub = time.Now()
		}
		s.updates.mu.Unlock()
		if pub {
			s.publish("update", map[string]any{"progress": s.updateProgress()})
		}
	})
	s.updates.mu.Lock()
	s.updates.busy = false
	if err != nil {
		s.updates.err = err.Error()
	}
	s.updates.file = path
	s.updates.mu.Unlock()
	if err != nil {
		return "", err
	}
	s.publish("update", map[string]any{"progress": 1.0, "file": path})
	return path, nil
}

// updateProgress reads the download's progress.
func (s *Service) updateProgress() float64 {
	s.updates.mu.Lock()
	defer s.updates.mu.Unlock()
	return s.updates.progress
}

// InstallUpdate installs a downloaded package over the running app, on the
// platforms that support it (Linux).
func (s *Service) InstallUpdate() (string, error) {
	s.updates.mu.Lock()
	path := s.updates.file
	s.updates.mu.Unlock()
	if path == "" {
		return "", errors.New("还没有下载更新包")
	}
	if !updates.CanInstall() {
		return "", errors.New("这个平台需要手动安装下载好的更新包")
	}
	return updates.Install(path)
}
