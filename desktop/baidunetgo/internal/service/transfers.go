package service

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path"
	"strings"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/transfer"
)

// Transfer is one upload or download as the UI shows it.
type Transfer struct {
	ID       int64   `json:"id"`
	Kind     string  `json:"kind"`  // "download" or "upload"
	State    string  `json:"state"` // "queued", "running", "paused", "done", "failed"
	Name     string  `json:"name"`
	Remote   string  `json:"remote"`
	Local    string  `json:"local"`
	Size     int64   `json:"size"`
	Done     int64   `json:"done"`
	Speed    float64 `json:"speed"`
	Err      string  `json:"err,omitempty"`
	Created  string  `json:"created,omitempty"`
	Finished string  `json:"finished,omitempty"`
	Retries  int     `json:"retries,omitempty"`
}

// TransferState is the whole queue plus its counters.
type TransferState struct {
	Tasks  []Transfer `json:"tasks"`
	Down   int        `json:"down"`
	Up     int        `json:"up"`
	Queued int        `json:"queued"`
	Speed  float64    `json:"speed"`
	// DownSpeed and UpSpeed are the two directions' own speeds, so the UI
	// can show them apart even while both run.
	DownSpeed float64 `json:"down_speed"`
	UpSpeed   float64 `json:"up_speed"`
	// The settings in force: connections per transfer and tasks of each
	// kind at once.
	Threads      int `json:"threads"`
	UploadConns  int `json:"upload_conns"`
	ParallelDown int `json:"parallel_down"`
	ParallelUp   int `json:"parallel_up"`
}

// Transfers returns the queue.
func (s *Service) Transfers() TransferState {
	m := s.xferManager()
	st := TransferState{Tasks: []Transfer{}}
	if m == nil {
		return st
	}
	info := m.Info()
	st.Threads, st.UploadConns = info.Threads, info.Upload
	st.ParallelDown, st.ParallelUp = info.ParallelDown, info.ParallelUp
	tasks := m.Tasks()
	out := make([]Transfer, 0, len(tasks))
	for _, t := range tasks {
		out = append(out, transferDTO(t))
		switch t.State {
		case transfer.Running:
			if t.Kind == transfer.Download {
				st.Down++
				st.DownSpeed += t.Speed
			} else {
				st.Up++
				st.UpSpeed += t.Speed
			}
			st.Speed += t.Speed
		case transfer.Queued:
			st.Queued++
		}
	}
	st.Tasks = out
	return st
}

// transferDTO converts one task.
func transferDTO(t transfer.Task) Transfer {
	kind := "download"
	if t.Kind == transfer.Upload {
		kind = "upload"
	}
	state := "queued"
	switch t.State {
	case transfer.Running:
		state = "running"
	case transfer.Paused:
		state = "paused"
	case transfer.Done:
		state = "done"
	case transfer.Failed:
		state = "failed"
	}
	return Transfer{
		ID: t.ID, Kind: kind, State: state, Name: t.Name, Remote: t.Remote, Local: t.Local,
		Size: t.Size, Done: t.Done, Speed: t.Speed, Err: t.Err,
		Created: now(t.Created), Finished: now(t.Finished), Retries: t.Retries,
	}
}

// xferManager returns the queue, nil before signing in.
func (s *Service) xferManager() *transfer.Manager {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.xfer
}

// publishTransfers pushes the queue to every UI.
func (s *Service) publishTransfers() {
	s.publish("transfers", s.Transfers())
}

// Upload queues local files into a netdisk directory under the conflict
// policy (rename keeps both, skip drops colliding files, replace puts the
// existing copy in the recycle bin first).
func (s *Service) Upload(locals []string, dir, conflict string) error {
	m := s.xferManager()
	if m == nil {
		return ErrNotLoggedIn
	}
	if len(locals) == 0 {
		return errors.New("没有选择文件")
	}
	clean := make([]string, 0, len(locals))
	for _, p := range locals {
		p = strings.TrimSpace(p)
		if p != "" {
			clean = append(clean, p)
		}
	}
	if len(clean) == 0 {
		return errors.New("没有选择文件")
	}
	// 同名文件按冲突策略处理：默认改名成「name (1).ext」保留两者，与桌面版
	// 「保留两者」一致；skip 跳过同名文件；replace 先把云端已有的同名文件移到
	// 回收站再上传。目录按文件夹合并，不改名。
	policy := normalPolicy(conflict)
	names := map[string]string{}
	if c, err := s.client(); err == nil {
		ctx, cancel := context.WithTimeout(context.Background(), 40*time.Second)
		existing, lerr := c.List(ctx, cleanPath(dir), baidu.Order{By: "name"})
		cancel()
		if lerr == nil {
			taken := map[string]bool{}
			takenPath := map[string]string{}
			for _, f := range existing {
				taken[f.Name] = true
				takenPath[f.Name] = f.Path
			}
			var keep []string
			var replacePaths []string
			for _, p := range clean {
				st, serr := os.Stat(p)
				if serr != nil || st.IsDir() {
					keep = append(keep, p)
					continue
				}
				base := path.Base(p)
				if !taken[base] {
					taken[base] = true
					keep = append(keep, p)
					continue
				}
				switch policy {
				case ConflictSkip:
					// drop this file
				case ConflictReplace:
					if fp := takenPath[base]; fp != "" {
						replacePaths = append(replacePaths, fp)
					}
					keep = append(keep, p)
				default:
					name := uniqueName(base, taken)
					taken[name] = true
					names[p] = name
					keep = append(keep, p)
				}
			}
			if len(replacePaths) > 0 {
				if derr := c.Delete(ctx, replacePaths); derr != nil {
					return wrapNetdisk("替换同名文件", derr)
				}
			}
			clean = keep
		}
	}
	if len(clean) == 0 {
		return errors.New("同名文件都按策略跳过了，没有需要上传的内容")
	}
	m.AddUploads(clean, cleanPath(dir), names)
	s.publishTransfers()
	return nil
}

// uniqueName returns "name (1).ext", "name (2).ext", … the first name not
// in taken, with taken updated by the caller.
func uniqueName(name string, taken map[string]bool) string {
	ext := ""
	stem := name
	if i := strings.LastIndex(name, "."); i > 0 {
		stem, ext = name[:i], name[i:]
	}
	for n := 1; ; n++ {
		candidate := fmt.Sprintf("%s (%d)%s", stem, n, ext)
		if !taken[candidate] {
			return candidate
		}
	}
}

// Download queues netdisk entries into a local directory; folders are
// walked and their files queued.
func (s *Service) Download(paths []string, dir string) error {
	m := s.xferManager()
	if m == nil {
		return ErrNotLoggedIn
	}
	if len(paths) == 0 {
		return errors.New("没有选择文件")
	}
	files := make([]baidu.File, 0, len(paths))
	for _, p := range paths {
		f, err := s.fileAt(p)
		if err != nil {
			return err
		}
		files = append(files, f)
	}
	if strings.TrimSpace(dir) == "" {
		dir = s.Settings().DownloadDirOrDefault()
	}
	m.AddDownloads(files, dir)
	s.publishTransfers()
	return nil
}

// TransferAction is what a transfer button does.
type TransferAction string

const (
	ActionPause  TransferAction = "pause"
	ActionResume TransferAction = "resume"
	ActionCancel TransferAction = "cancel"
	ActionRetry  TransferAction = "retry"
	ActionRemove TransferAction = "remove"
)

// Do transfers runs one action on each id.
func (s *Service) DoTransfers(action TransferAction, ids []int64) error {
	m := s.xferManager()
	if m == nil {
		return ErrNotLoggedIn
	}
	for _, id := range ids {
		switch action {
		case ActionPause:
			m.Pause(id)
		case ActionResume:
			m.Resume(id)
		case ActionCancel, ActionRemove:
			m.Remove(id)
		case ActionRetry:
			m.Resume(id)
		default:
			return errors.New("未知的传输操作")
		}
	}
	s.publishTransfers()
	return nil
}

// ClearTransfers drops the finished tasks.
func (s *Service) ClearTransfers() error {
	m := s.xferManager()
	if m == nil {
		return ErrNotLoggedIn
	}
	m.ClearFinished()
	s.publishTransfers()
	return nil
}

// PauseAllTransfers pauses every running task.
func (s *Service) PauseAllTransfers() {
	if m := s.xferManager(); m != nil {
		m.PauseAll()
		s.publishTransfers()
	}
}

// ResumeAllTransfers resumes every paused task.
func (s *Service) ResumeAllTransfers() {
	if m := s.xferManager(); m != nil {
		m.ResumeAll()
		s.publishTransfers()
	}
}

// transferDownloadDir is where downloads go, for the settings page.
func (s *Service) transferDownloadDir() string {
	return s.Settings().DownloadDirOrDefault()
}

// fileForPath is used by the backup runner and the dedup page to turn a
// netdisk path into an entry.
func (s *Service) fileForPath(p string) (baidu.File, error) {
	return s.fileAt(path.Clean(cleanPath(p)))
}

// timestamp is a small helper for the API's time fields.
func timestamp(t time.Time) string { return now(t) }
