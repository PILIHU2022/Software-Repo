package service

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"path"
	"strings"
	"sync"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/remote"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/stream"
)

// File is a netdisk entry as the UI reads it.
type File struct {
	Name     string `json:"name"`
	Path     string `json:"path"`
	IsDir    bool   `json:"isDir"`
	Size     int64  `json:"size"`
	MD5      string `json:"md5,omitempty"`
	MTime    int64  `json:"mtime"`
	CTime    int64  `json:"ctime"`
	Thumb    string `json:"thumb,omitempty"`
	Category int    `json:"category"`
	FsID     int64  `json:"fsId"`
}

// fileDTO converts a netdisk file.
func fileDTO(f baidu.File) File {
	return File{
		Name: f.Name, Path: f.Path, IsDir: f.IsDir, Size: f.Size, MD5: f.MD5,
		MTime: f.Mtime, CTime: f.Ctime, Thumb: f.Thumb, Category: f.Category, FsID: f.FsID,
	}
}

// List returns a directory's entries, directories first, as the netdisk
// sorts them.
func (s *Service) List(dir, by string, desc bool) ([]File, error) {
	c, err := s.client()
	if err != nil {
		return nil, err
	}
	dir = cleanPath(dir)
	order := baidu.Order{By: by, Desc: desc}
	switch order.By {
	case "name", "time", "size":
	default:
		order.By = "name"
	}
	ctx, cancel := context.WithTimeout(context.Background(), 40*time.Second)
	defer cancel()
	files, err := c.List(ctx, dir, order)
	if err != nil {
		return nil, wrapNetdisk("读取目录", err)
	}
	out := make([]File, 0, len(files))
	for _, f := range files {
		if f.Path == "" {
			f.Path = path.Join(dir, f.Name)
		}
		out = append(out, fileDTO(f))
	}
	// Remember this listing so a later search can read the cache instead of
	// asking the netdisk again.
	s.indexPut(dir, out)
	return out, nil
}

// Detail returns one entry by its full path.
func (s *Service) Detail(p string) (File, error) {
	p = cleanPath(p)
	f, err := s.fileAt(p)
	if err != nil {
		return File{}, err
	}
	return fileDTO(f), nil
}

// fileAt finds an entry by its full netdisk path, reading its parent
// directory as the netdisk has no single-file lookup the app uses.
func (s *Service) fileAt(p string) (baidu.File, error) {
	c, err := s.client()
	if err != nil {
		return baidu.File{}, err
	}
	p = cleanPath(p)
	if p == "/" {
		return baidu.File{Name: "我的网盘", Path: "/", IsDir: true}, nil
	}
	parent, name := path.Split(p)
	parent = cleanPath(parent)
	ctx, cancel := context.WithTimeout(context.Background(), 40*time.Second)
	defer cancel()
	files, err := c.List(ctx, parent, baidu.Order{By: "name"})
	if err != nil {
		return baidu.File{}, wrapNetdisk("读取目录", err)
	}
	for _, f := range files {
		fp := f.Path
		if fp == "" {
			fp = path.Join(parent, f.Name)
		}
		if fp == p || f.Name == name {
			if f.Path == "" {
				f.Path = fp
			}
			return f, nil
		}
	}
	return baidu.File{}, fmt.Errorf("找不到「%s」", name)
}

// Mkdir makes one directory inside dir.
func (s *Service) Mkdir(dir, name string) error {
	c, err := s.client()
	if err != nil {
		return err
	}
	name = strings.TrimSpace(name)
	if name == "" {
		return errors.New("请输入文件夹名称")
	}
	if strings.ContainsAny(name, "/") {
		return errors.New("名称不能包含 /")
	}
	p := path.Join(cleanPath(dir), name)
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	if err := c.Mkdir(ctx, p); err != nil {
		return wrapNetdisk("新建文件夹", err)
	}
	s.recordMkdir(c, p)
	s.netdiskChanged()
	return nil
}

// Rename renames one entry to name, in the same directory.
func (s *Service) Rename(p, name string) error {
	c, err := s.client()
	if err != nil {
		return err
	}
	name = strings.TrimSpace(name)
	if name == "" {
		return errors.New("请输入新名称")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	old := cleanPath(p)
	if err := c.Rename(ctx, old, name); err != nil {
		return wrapNetdisk("重命名", err)
	}
	s.recordRename(c, old, name)
	s.netdiskChanged()
	return nil
}

// ConflictPolicy says what to do when the destination already has a name.
type ConflictPolicy string

const (
	// ConflictRename keeps both: the incoming entry becomes "name (1).ext".
	ConflictRename ConflictPolicy = "rename"
	// ConflictReplace puts the existing copy in the recycle bin, then moves
	// or uploads the new one in its place.
	ConflictReplace ConflictPolicy = "replace"
	// ConflictSkip leaves the existing copy alone and skips the incoming one.
	ConflictSkip ConflictPolicy = "skip"
)

// normalPolicy maps an unknown or empty policy to rename (keep both).
func normalPolicy(p string) ConflictPolicy {
	switch ConflictPolicy(p) {
	case ConflictReplace, ConflictSkip:
		return ConflictPolicy(p)
	default:
		return ConflictRename
	}
}

// Conflicts returns which of names already exist in dir.
func (s *Service) Conflicts(dir string, names []string) ([]string, error) {
	c, err := s.client()
	if err != nil {
		return nil, err
	}
	dir = cleanPath(dir)
	ctx, cancel := context.WithTimeout(context.Background(), 40*time.Second)
	defer cancel()
	files, err := c.List(ctx, dir, baidu.Order{By: "name"})
	if err != nil {
		return nil, wrapNetdisk("读取目录", err)
	}
	have := map[string]string{}
	for _, f := range files {
		have[f.Name] = f.Path
	}
	out := make([]string, 0, len(names))
	for _, n := range names {
		if _, ok := have[n]; ok {
			out = append(out, n)
		}
	}
	return out, nil
}

// Move moves entries into dir under the given conflict policy.
func (s *Service) Move(paths []string, dir, conflict string) error {
	return s.fileOpWithPolicy("移动", dir, normalPolicy(conflict), true, paths)
}

// Copy copies entries into dir under the given conflict policy.
func (s *Service) Copy(paths []string, dir, conflict string) error {
	return s.fileOpWithPolicy("复制", dir, normalPolicy(conflict), false, paths)
}

// fileOpWithPolicy runs a move or copy, applying the conflict policy to the
// entries whose name the destination already has.
func (s *Service) fileOpWithPolicy(label, dir string, policy ConflictPolicy, move bool, paths []string) error {
	c, err := s.client()
	if err != nil {
		return err
	}
	if len(paths) == 0 {
		return errors.New("没有选择文件")
	}
	dir = cleanPath(dir)
	clean := make([]string, len(paths))
	for i, p := range paths {
		clean[i] = cleanPath(p)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()

	existing, lerr := c.List(ctx, dir, baidu.Order{By: "name"})
	taken := map[string]string{} // name -> full path
	if lerr == nil {
		for _, f := range existing {
			taken[f.Name] = f.Path
		}
	}

	names := make([]string, len(clean))
	skipped := make([]bool, len(clean))
	var send, renamed []string
	var replacePaths []string
	conflicted := false
	for i, p := range clean {
		base := path.Base(p)
		names[i] = base
		if _, exists := taken[base]; !exists || lerr != nil {
			send = append(send, p)
			continue
		}
		conflicted = true
		switch policy {
		case ConflictSkip:
			skipped[i] = true
			// leave it out
		case ConflictReplace:
			send = append(send, p)
		default: // rename
			renamed = append(renamed, p)
			names[i] = uniqueName(base, takenNames(taken))
			taken[names[i]] = path.Join(dir, names[i])
		}
	}
	if !conflicted {
		// nothing collides: plain op
		if err := s.plainFileOp(c, ctx, label, move, clean, dir); err != nil {
			return err
		}
		targets := make([]string, len(clean))
		for i, p := range clean {
			targets[i] = path.Join(dir, path.Base(p))
		}
		s.recordFileOp(c, move, clean, targets, dir)
		s.netdiskChanged()
		return nil
	}
	if policy == ConflictReplace && lerr == nil {
		for _, p := range clean {
			if fp, ok := taken[path.Base(p)]; ok && fp != "" {
				replacePaths = append(replacePaths, fp)
			}
		}
	}
	if len(replacePaths) > 0 {
		if err := c.Delete(ctx, replacePaths); err != nil {
			return wrapNetdisk(label, err)
		}
	}
	// rename batch (MoveAs/CopyAs) and plain batch
	if len(renamed) > 0 {
		rn := make([]string, len(renamed))
		for i, p := range renamed {
			rn[i] = names[indexOfPath(clean, p)]
		}
		if move {
			if err := c.MoveAs(ctx, renamed, rn, dir); err != nil {
				return wrapNetdisk(label, err)
			}
		} else {
			if err := c.CopyAs(ctx, renamed, rn, dir); err != nil {
				return wrapNetdisk(label, err)
			}
		}
	}
	var sendPlain []string
	for _, p := range send {
		sendPlain = append(sendPlain, p)
	}
	if len(sendPlain) > 0 {
		if err := s.plainFileOp(c, ctx, label, move, sendPlain, dir); err != nil {
			return err
		}
	}
	// 记录撤销所需的目标路径（跳过的不记）。
	var froms, targets []string
	for i, p := range clean {
		if skipped[i] {
			continue
		}
		froms = append(froms, p)
		targets = append(targets, path.Join(dir, names[i]))
	}
	s.recordFileOp(c, move, froms, targets, dir)
	s.netdiskChanged()
	return nil
}

// recordFileOp records a move or copy for undo.
func (s *Service) recordFileOp(c *baidu.Client, move bool, from, to []string, targetDir string) {
	if len(from) != len(to) {
		return
	}
	if move {
		s.recordMove(c, from, to, targetDir)
	} else {
		s.recordCopy(c, to, targetDir)
	}
}

// plainFileOp moves or copies paths into dir with no renaming.
func (s *Service) plainFileOp(c *baidu.Client, ctx context.Context, label string, move bool, paths []string, dir string) error {
	var err error
	if move {
		err = c.Move(ctx, paths, dir)
	} else {
		err = c.Copy(ctx, paths, dir)
	}
	if err != nil {
		return wrapNetdisk(label, err)
	}
	return nil
}

// takenNames returns the name set of taken.
func takenNames(taken map[string]string) map[string]bool {
	out := make(map[string]bool, len(taken))
	for n := range taken {
		out[n] = true
	}
	return out
}

// indexOfPath returns the index of p in list.
func indexOfPath(list []string, p string) int {
	for i, v := range list {
		if v == p {
			return i
		}
	}
	return 0
}

// Delete moves entries to the recycle bin.
func (s *Service) Delete(paths []string) error {
	c, err := s.client()
	if err != nil {
		return err
	}
	if len(paths) == 0 {
		return errors.New("没有选择文件")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	clean := make([]string, len(paths))
	dirs := map[string]bool{}
	for i, p := range paths {
		clean[i] = cleanPath(p)
		dirs[path.Dir(clean[i])] = true
	}
	if err := c.Delete(ctx, clean); err != nil {
		return wrapNetdisk("删除", err)
	}
	dirList := make([]string, 0, len(dirs))
	for d := range dirs {
		dirList = append(dirList, d)
	}
	s.recordDelete(c, clean, dirList)
	s.netdiskChanged()
	return nil
}

// Recycled is one entry of the recycle bin.
type Recycled struct {
	File
	LeftDays int   `json:"leftDays"`
	ID       int64 `json:"id"`
}

// Recycle lists the recycle bin.
func (s *Service) Recycle() ([]Recycled, error) {
	c, err := s.client()
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	items, err := c.RecycleList(ctx)
	if err != nil {
		return nil, wrapNetdisk("读取回收站", err)
	}
	out := make([]Recycled, 0, len(items))
	for _, it := range items {
		f := fileDTO(it.File)
		out = append(out, Recycled{File: f, LeftDays: it.LeftDays, ID: it.FsID})
	}
	return out, nil
}

// RestoreRecycle restores entries by id.
func (s *Service) RestoreRecycle(ids []int64) error {
	c, err := s.client()
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancel()
	if err := c.Restore(ctx, ids); err != nil {
		return wrapNetdisk("还原", err)
	}
	s.recordRestore(c, ids)
	s.netdiskChanged()
	return nil
}

// PurgeRecycle deletes entries from the recycle bin for good.
func (s *Service) PurgeRecycle(ids []int64) error {
	c, err := s.client()
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancel()
	if err := c.Purge(ctx, ids); err != nil {
		return wrapNetdisk("彻底删除", err)
	}
	s.netdiskChanged()
	return nil
}

// EmptyRecycle empties the recycle bin.
func (s *Service) EmptyRecycle() error {
	c, err := s.client()
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	if err := c.EmptyRecycle(ctx); err != nil {
		return wrapNetdisk("清空回收站", err)
	}
	s.netdiskChanged()
	return nil
}

// Share is one of the account's share links.
type Share struct {
	ID      int64  `json:"id"`
	Link    string `json:"link"`
	Path    string `json:"path"`
	Status  int    `json:"status"`
	Expires int64  `json:"expires"`
	Views   int    `json:"views"`
	Created int64  `json:"created"`
	Expired bool   `json:"expired"`
}

// Shares lists the account's share links.
func (s *Service) Shares() ([]Share, error) {
	c, err := s.client()
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	items, err := c.Shares(ctx)
	if err != nil {
		return nil, wrapNetdisk("读取分享", err)
	}
	out := make([]Share, 0, len(items))
	for _, sh := range items {
		out = append(out, Share{
			ID: sh.ID, Link: sh.Link, Path: sh.Path, Status: sh.Status,
			Expires: sh.Expires, Views: sh.Views, Created: sh.Created, Expired: sh.Expired(time.Now()),
		})
	}
	return out, nil
}

// CreateShare shares entries and returns the link.
func (s *Service) CreateShare(paths []string, pwd string, days int) (string, error) {
	c, err := s.client()
	if err != nil {
		return "", err
	}
	if len(paths) == 0 {
		return "", errors.New("没有选择文件")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancel()
	link, err := c.CreateShare(ctx, paths, pwd, days)
	if err != nil {
		return "", wrapNetdisk("创建分享", err)
	}
	s.netdiskChanged()
	return link, nil
}

// CancelShares cancels share links by id.
func (s *Service) CancelShares(ids []int64) error {
	c, err := s.client()
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	if err := c.CancelShares(ctx, ids); err != nil {
		return wrapNetdisk("取消分享", err)
	}
	return nil
}

// Shared is a share link someone opened.
type Shared struct {
	Token   string `json:"token"`
	Link    string `json:"link"`
	Owner   string `json:"owner,omitempty"`
	Avatar  string `json:"avatar,omitempty"`
	Created int64  `json:"created"`
	Expires int64  `json:"expires"`
	Mine    bool   `json:"mine"`
	Files   []File `json:"files"`
}

// openShares keeps the share links the UI opened, by token, so that the
// share's calls can carry the password's sekey.
var openShares = struct {
	mu sync.Mutex
	m  map[string]*shareEntry
}{m: map[string]*shareEntry{}}

type shareEntry struct {
	sh   *baidu.Shared
	when time.Time
}

// OpenShare opens a share link, trading the password for access.
func (s *Service) OpenShare(link, pwd string) (*Shared, error) {
	c, err := s.client()
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	sh, err := c.OpenShare(ctx, link, pwd)
	if err != nil {
		return nil, wrapNetdisk("打开分享", err)
	}
	tok := shareToken()
	openShares.mu.Lock()
	openShares.m[tok] = &shareEntry{sh: sh, when: time.Now()}
	openShares.mu.Unlock()
	files := make([]File, 0, len(sh.Files))
	for _, f := range sh.Files {
		files = append(files, fileDTO(f))
	}
	return &Shared{
		Token: tok, Link: sh.Link, Owner: sh.Owner, Avatar: sh.Avatar,
		Created: sh.Created, Expires: sh.Expires, Mine: sh.Mine, Files: files,
	}, nil
}

// ShareList lists a directory of an opened share.
func (s *Service) ShareList(tok, dir string) ([]File, error) {
	c, err := s.client()
	if err != nil {
		return nil, err
	}
	openShares.mu.Lock()
	e, ok := openShares.m[tok]
	openShares.mu.Unlock()
	if !ok {
		return nil, errors.New("分享链接已过期，请重新打开")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	files, err := c.SharedDir(ctx, e.sh, cleanPath(dir))
	if err != nil {
		return nil, wrapNetdisk("读取分享目录", err)
	}
	out := make([]File, 0, len(files))
	for _, f := range files {
		out = append(out, fileDTO(f))
	}
	return out, nil
}

// SaveShared saves entries of an opened share into dir.
func (s *Service) SaveShared(tok string, fsIDs []int64, dir string) (int, error) {
	c, err := s.client()
	if err != nil {
		return 0, err
	}
	openShares.mu.Lock()
	e, ok := openShares.m[tok]
	openShares.mu.Unlock()
	if !ok {
		return 0, errors.New("分享链接已过期，请重新打开")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	n, err := c.SaveShared(ctx, e.sh, fsIDs, cleanPath(dir))
	if err != nil {
		return 0, wrapNetdisk("保存分享", err)
	}
	s.netdiskChanged()
	return n, nil
}

// Offline is one offline download task.
type Offline struct {
	ID         int64  `json:"id"`
	Name       string `json:"name"`
	Source     string `json:"source"`
	SavePath   string `json:"savePath"`
	Size       int64  `json:"size"`
	Done       int64  `json:"done"`
	Status     int    `json:"status"`
	StatusText string `json:"statusText"`
	Created    int64  `json:"created"`
}

// Offlines lists the offline download tasks.
func (s *Service) Offlines() ([]Offline, error) {
	c, err := s.client()
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	items, err := c.Offlines(ctx)
	if err != nil {
		return nil, wrapNetdisk("读取离线下载", err)
	}
	out := make([]Offline, 0, len(items))
	for _, o := range items {
		out = append(out, Offline{
			ID: o.ID, Name: o.Name, Source: o.Source, SavePath: o.SavePath,
			Size: o.Size, Done: o.Done, Status: o.Status, StatusText: o.StatusText(), Created: o.Created,
		})
	}
	return out, nil
}

// AddOffline adds one offline download task.
func (s *Service) AddOffline(source, dir string) error {
	c, err := s.client()
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	if err := c.AddOffline(ctx, source, cleanPath(dir)); err != nil {
		return wrapNetdisk("新建离线下载", err)
	}
	s.netdiskChanged()
	return nil
}

// CancelOffline cancels an offline task.
func (s *Service) CancelOffline(id int64) error {
	c, err := s.client()
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	if err := c.CancelOffline(ctx, id); err != nil {
		return wrapNetdisk("取消离线下载", err)
	}
	return nil
}

// DeleteOffline removes an offline task record.
func (s *Service) DeleteOffline(id int64) error {
	c, err := s.client()
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	if err := c.DeleteOffline(ctx, id); err != nil {
		return wrapNetdisk("删除离线任务", err)
	}
	return nil
}

// Preview is what the preview pane shows for a file.
//
// Kind is "image", "text", "video", "audio", "pdf" or "other". Pictures,
// videos and audio are served by the loopback stream server, so URL is set
// for them; audio carries the MIME to hand the in-app player, just like
// video does for ExoPlayer.
type Preview struct {
	Kind     string `json:"kind"` // "image", "text", "video", "audio", "pdf", "other"
	URL      string `json:"url,omitempty"`
	Text     string `json:"text,omitempty"`
	TooLarge bool   `json:"tooLarge,omitempty"`
	Size     int64  `json:"size"`
	Name     string `json:"name"`
	Mime     string `json:"mime,omitempty"`
}

// textExtensions are previewed as text when small enough.
var textExtensions = map[string]bool{
	".txt": true, ".md": true, ".markdown": true, ".json": true, ".xml": true,
	".yml": true, ".yaml": true, ".toml": true, ".ini": true, ".conf": true,
	".csv": true, ".log": true, ".go": true, ".py": true, ".js": true, ".ts": true,
	".c": true, ".h": true, ".cc": true, ".cpp": true, ".rs": true, ".java": true,
	".kt": true, ".sh": true, ".css": true, ".html": true, ".htm": true, ".svg": true,
}

// imageExtensions are previewed as pictures.
var imageExtensions = map[string]bool{
	".jpg": true, ".jpeg": true, ".png": true, ".gif": true, ".webp": true,
	".bmp": true, ".avif": true, ".heic": true, ".heif": true,
	".jpe": true, ".jfif": true, ".pjp": true,
	".tif": true, ".tiff": true,
	// SVG is an image document the front end may not decode; it is still
	// previewed as an image rather than as text so the viewer decides.
	".svg": true,
}

// videoExtensions are played through the stream server.
var videoExtensions = map[string]bool{
	".mp4": true, ".mkv": true, ".mov": true, ".avi": true, ".flv": true,
	".ts": true, ".m4v": true, ".webm": true, ".wmv": true,
}

// audioExtensions are played through the stream server too, by the in-app
// player (the video page in audio mode): the same engine keeps playing after
// the page is left. The MIME matters because ExoPlayer is handed it: WAV,
// MP3, FLAC, Ogg (Vorbis/Opus), M4A (MP4) and AAC are what it decodes here.
var audioExtensions = map[string]bool{
	".mp3": true, ".wav": true, ".flac": true, ".ogg": true,
	".m4a": true, ".aac": true, ".opus": true,
}

// Preview prepares the preview of a file without downloading pictures,
// videos or audio: they are served by the loopback stream server.
func (s *Service) Preview(p string) (*Preview, error) {
	f, err := s.fileAt(p)
	if err != nil {
		return nil, err
	}
	if f.IsDir {
		return &Preview{Kind: "other", Size: 0, Name: f.Name}, nil
	}
	ext := strings.ToLower(path.Ext(f.Name))
	out := &Preview{Size: f.Size, Name: f.Name}
	switch {
	case imageExtensions[ext]:
		str, err := s.streamServer()
		if err != nil {
			return nil, err
		}
		out.Kind = "image"
		out.URL = str.URL(cleanPath(p), f.Size)
		out.Mime = mimeFor(ext)
	case ext == ".pdf":
		out.Kind = "pdf"
		out.Mime = "application/pdf"
	case videoExtensions[ext]:
		str, err := s.streamServer()
		if err != nil {
			return nil, err
		}
		out.Kind = "video"
		out.URL = str.URL(cleanPath(p), f.Size)
		out.Mime = mimeFor(ext)
	case audioExtensions[ext]:
		str, err := s.streamServer()
		if err != nil {
			return nil, err
		}
		out.Kind = "audio"
		out.URL = str.URL(cleanPath(p), f.Size)
		out.Mime = mimeFor(ext)
	case textExtensions[ext]:
		set := s.Settings()
		limit := int64(set.PreviewMBOrDefault()) << 20
		if f.Size > limit {
			out.Kind = "text"
			out.TooLarge = true
			return out, nil
		}
		c, err := s.client()
		if err != nil {
			return nil, err
		}
		ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
		defer cancel()
		p = cleanPath(p)
		data, err := s.readPreview("预览", p, f.Size, func(report func(done int64)) ([]byte, error) {
			return remote.ReadAll(ctx, c, func(err error) bool {
				return errors.Is(err, baidu.ErrNotLoggedIn)
			}, p, f.Size, limit, report)
		})
		if err != nil {
			return nil, err
		}
		out.Kind = "text"
		out.Text = strings.ToValidUTF8(string(data), "\uFFFD")
		s.preview.finish(p)
	default:
		out.Kind = "other"
	}
	return out, nil
}

// VideoQuality is one transcoded stream of a video.
type VideoQuality struct {
	Type  string `json:"type"`
	Label string `json:"label"`
	URL   string `json:"url"`
}

// VideoSession registers a video's streams on the loopback server.
func (s *Service) VideoSession(p string) ([]VideoQuality, error) {
	c, err := s.client()
	if err != nil {
		return nil, err
	}
	str, err := s.streamServer()
	if err != nil {
		return nil, err
	}
	f, err := s.fileAt(p)
	if err != nil {
		return nil, err
	}
	set := s.Settings()
	vip := 0
	s.mu.Lock()
	if s.user != nil {
		vip = s.user.VIP
	}
	s.mu.Unlock()
	ctx, cancel := context.WithTimeout(context.Background(), 40*time.Second)
	defer cancel()
	quals, qerr := c.VideoQualities(ctx, cleanPath(p), vip)
	out := []VideoQuality{{Type: "original", Label: "原画", URL: str.URL(cleanPath(p), f.Size)}}
	if qerr != nil || len(quals) == 0 {
		return out, nil
	}
	hls := make([]stream.HLSQuality, 0, len(quals))
	for _, q := range quals {
		hls = append(hls, stream.HLSQuality{Type: q.Type, Label: q.Label})
	}
	urls := str.AddHLS(cleanPath(p), hls, func(ctx context.Context, typ string) ([]byte, error) {
		return c.VideoPlaylist(ctx, cleanPath(p), typ, vip)
	})
	for _, q := range quals {
		if u := urls[q.Type]; u != "" {
			out = append(out, VideoQuality{Type: q.Type, Label: q.Label, URL: u})
		}
	}
	_ = set
	return out, nil
}

// mimeFor guesses a picture, video or audio's type from its extension.
func mimeFor(ext string) string {
	switch ext {
	case ".jpg", ".jpeg":
		return "image/jpeg"
	case ".png":
		return "image/png"
	case ".gif":
		return "image/gif"
	case ".webp":
		return "image/webp"
	case ".bmp":
		return "image/bmp"
	case ".avif":
		return "image/avif"
	case ".heic":
		return "image/heic"
	case ".heif":
		return "image/heif"
	case ".jpe", ".jfif", ".pjp":
		return "image/jpeg"
	case ".tif", ".tiff":
		return "image/tiff"
	case ".svg":
		return "image/svg+xml"
	case ".mp4", ".m4v":
		return "video/mp4"
	case ".webm":
		return "video/webm"
	case ".mkv":
		return "video/x-matroska"
	case ".mov":
		return "video/quicktime"
	case ".mp3":
		return "audio/mpeg"
	case ".wav":
		// ExoPlayer's WavExtractor answers to audio/wav; the stream server's
		// Content-Type uses the same string.
		return "audio/wav"
	case ".flac":
		return "audio/flac"
	case ".ogg":
		return "audio/ogg"
	case ".opus":
		return "audio/ogg"
	case ".m4a":
		return "audio/mp4"
	case ".aac":
		return "audio/aac"
	}
	return ""
}

// netdiskChanged notes that the netdisk changed, which invalidates cached
// dedup results.
func (s *Service) netdiskChanged() { s.markNetdiskChanged() }

// wrapNetdisk turns a netdisk error into a Chinese message with its cause.
func wrapNetdisk(op string, err error) error {
	if err == nil {
		return nil
	}
	if errors.Is(err, baidu.ErrNotLoggedIn) {
		return ErrNotLoggedIn
	}
	var apiErr *baidu.APIError
	if errors.As(err, &apiErr) {
		return fmt.Errorf("%s失败：%s", op, apiErr.Error())
	}
	return fmt.Errorf("%s失败：%w", op, err)
}

// shareToken makes a random token for an opened share link.
func shareToken() string {
	b := make([]byte, 12)
	rand.Read(b)
	return fmt.Sprintf("%x", b)
}
