package service

import (
	"errors"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

// LocalDir is one directory of this computer, for the desktop folder
// pickers.
type LocalDir struct {
	Name string `json:"name"`
	Path string `json:"path"`
}

// LocalListing is what a local directory picker shows.
type LocalListing struct {
	Path   string     `json:"path"`
	Parent string     `json:"parent,omitempty"`
	Dirs   []LocalDir `json:"dirs"`
	Files  []LocalDir `json:"files,omitempty"`
	Places []LocalDir `json:"places"`
}

// LocalFS lists the directories under path, with the usual places as
// shortcuts. An empty path starts at the home directory. It is what the
// Flutter desktop build uses instead of asking the user to type a path.
func (s *Service) LocalFS(path string, withFiles bool) (LocalListing, error) {
	home, _ := os.UserHomeDir()
	if path == "" {
		path = home
	}
	path = filepath.Clean(path)
	if !filepath.IsAbs(path) {
		return LocalListing{}, errors.New("需要绝对路径")
	}
	st, err := os.Stat(path)
	if err != nil {
		return LocalListing{}, err
	}
	if !st.IsDir() {
		return LocalListing{}, errors.New("不是一个文件夹")
	}
	entries, err := os.ReadDir(path)
	if err != nil {
		return LocalListing{}, err
	}
	out := LocalListing{Path: path, Places: localPlaces(home), Dirs: []LocalDir{}}
	parent := filepath.Dir(path)
	if parent != path {
		out.Parent = parent
	}
	for _, e := range entries {
		if strings.HasPrefix(e.Name(), ".") {
			continue
		}
		item := LocalDir{Name: e.Name(), Path: filepath.Join(path, e.Name())}
		if e.IsDir() {
			out.Dirs = append(out.Dirs, item)
		} else if withFiles {
			out.Files = append(out.Files, item)
		}
	}
	sort.Slice(out.Dirs, func(i, j int) bool { return out.Dirs[i].Name < out.Dirs[j].Name })
	sort.Slice(out.Files, func(i, j int) bool { return out.Files[i].Name < out.Files[j].Name })
	return out, nil
}

// localPlaces returns the shortcut directories that exist.
func localPlaces(home string) []LocalDir {
	candidates := []LocalDir{
		{Name: "主目录", Path: home},
		{Name: "下载", Path: filepath.Join(home, "Downloads")},
		{Name: "桌面", Path: filepath.Join(home, "Desktop")},
		{Name: "文档", Path: filepath.Join(home, "Documents")},
		{Name: "图片", Path: filepath.Join(home, "Pictures")},
	}
	out := make([]LocalDir, 0, len(candidates))
	for _, c := range candidates {
		if c.Path == "" {
			continue
		}
		if st, err := os.Stat(c.Path); err == nil && st.IsDir() {
			out = append(out, c)
		}
	}
	return out
}
