package service

import (
	"context"
	"errors"
	"path"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
)

// undoEntry is one step the app can reverse.
type undoEntry struct {
	Label string
	Dirs  []string
	At    time.Time
	Undo  func(ctx context.Context) error
}

// undoLimit is how many steps are kept (oldest dropped).
const undoLimit = 50

// pushUndo records a reversible step (called only after the action succeeded).
func (s *Service) pushUndo(e undoEntry) {
	if e.Undo == nil {
		return
	}
	e.At = time.Now()
	s.mu.Lock()
	s.undoStack = append(s.undoStack, e)
	if len(s.undoStack) > undoLimit {
		s.undoStack = s.undoStack[len(s.undoStack)-undoLimit:]
	}
	s.mu.Unlock()
	s.publishUndo()
}

// publishUndo pushes the undo state to the UI.
func (s *Service) publishUndo() {
	depth, label := s.UndoStatus()
	s.publish("undo", map[string]any{"depth": depth, "label": label})
}

// UndoStatus is what the UI shows for the undo button.
func (s *Service) UndoStatus() (int, string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.undoStack) == 0 {
		return 0, ""
	}
	return len(s.undoStack), s.undoStack[len(s.undoStack)-1].Label
}

// Undo reverses the last recorded step and returns its label.
func (s *Service) Undo() (string, error) {
	s.mu.Lock()
	if len(s.undoStack) == 0 {
		s.mu.Unlock()
		return "", errors.New("没有可撤销的操作")
	}
	entry := s.undoStack[len(s.undoStack)-1]
	// pop only on success; a failed undo stays for a retry.
	s.mu.Unlock()

	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	if err := entry.Undo(ctx); err != nil {
		return "", wrapNetdisk("撤销"+entry.Label, err)
	}
	s.mu.Lock()
	if n := len(s.undoStack); n > 0 && s.undoStack[n-1].At.Equal(entry.At) {
		s.undoStack = s.undoStack[:n-1]
	}
	s.mu.Unlock()
	s.netdiskChanged()
	s.publishUndo()
	return entry.Label, nil
}

// clearUndo empties the stack (sign-out).
func (s *Service) clearUndo() {
	s.mu.Lock()
	s.undoStack = nil
	s.mu.Unlock()
	s.publishUndo()
}

// recordRename records renaming p to name so it can be reversed.
func (s *Service) recordRename(c *baidu.Client, oldPath, newName string) {
	dir := path.Dir(oldPath)
	oldName := path.Base(oldPath)
	newPath := path.Join(dir, newName)
	s.pushUndo(undoEntry{
		Label: "重命名",
		Dirs:  []string{dir},
		Undo: func(ctx context.Context) error {
			return c.Rename(ctx, newPath, oldName)
		},
	})
}

// recordMkdir records creating dir so it can be reversed (to the recycle bin).
func (s *Service) recordMkdir(c *baidu.Client, dir string) {
	s.pushUndo(undoEntry{
		Label: "新建文件夹",
		Dirs:  []string{path.Dir(dir)},
		Undo: func(ctx context.Context) error {
			return c.Delete(ctx, []string{dir})
		},
	})
}

// recordMove records moving from->to (parallel slices) so it can be reversed.
func (s *Service) recordMove(c *baidu.Client, from, to []string, targetDir string) {
	if len(to) == 0 {
		return
	}
	byDir := map[string][]string{}
	names := make([]string, len(to))
	for i := range to {
		orig := path.Dir(from[i])
		byDir[orig] = append(byDir[orig], to[i])
		names[i] = path.Base(from[i])
	}
	s.pushUndo(undoEntry{
		Label: "移动",
		Dirs:  []string{targetDir},
		Undo: func(ctx context.Context) error {
			for orig, ps := range byDir {
				ns := make([]string, len(ps))
				for i, p := range ps {
					ns[i] = path.Base(p)
				}
				if err := c.MoveAs(ctx, ps, ns, orig); err != nil {
					return err
				}
			}
			return nil
		},
	})
}

// recordCopy records copied paths so it can be reversed (delete the copies).
func (s *Service) recordCopy(c *baidu.Client, created []string, targetDir string) {
	if len(created) == 0 {
		return
	}
	s.pushUndo(undoEntry{
		Label: "复制",
		Dirs:  []string{targetDir},
		Undo: func(ctx context.Context) error {
			return c.Delete(ctx, created)
		},
	})
}

// recordDelete records deleted paths so they can be restored from the
// recycle bin; it looks up the recycle ids by path at undo time.
func (s *Service) recordDelete(c *baidu.Client, paths []string, dirs []string) {
	if len(paths) == 0 {
		return
	}
	want := map[string]bool{}
	for _, p := range paths {
		want[p] = true
	}
	s.pushUndo(undoEntry{
		Label: "删除",
		Dirs:  dirs,
		Undo: func(ctx context.Context) error {
			items, err := c.RecycleList(ctx)
			if err != nil {
				return err
			}
			var ids []int64
			for _, it := range items {
				if want[it.Path] || want[path.Join(path.Dir(it.Path), it.Name)] {
					ids = append(ids, it.FsID)
				}
			}
			if len(ids) == 0 {
				return errors.New("回收站里找不到这些文件，可能已被清理")
			}
			return c.Restore(ctx, ids)
		},
	})
}

// recordRestore records a recycle restore so it can be reversed (purge).
func (s *Service) recordRestore(c *baidu.Client, ids []int64) {
	if len(ids) == 0 {
		return
	}
	s.pushUndo(undoEntry{
		Label: "还原",
		Dirs:  []string{"/"},
		Undo: func(ctx context.Context) error {
			return c.Purge(ctx, ids)
		},
	})
}
