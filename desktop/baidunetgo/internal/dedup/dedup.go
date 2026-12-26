// Package dedup finds files of the netdisk that hold the same content. It
// compares no bytes: the netdisk's listings already tell every file's MD5,
// so two files are the same when their size and MD5 are.
package dedup

import (
	"context"
	"errors"
	"path"
	"sort"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
)

// Key is what makes two files the same: their size and MD5.
type Key struct {
	Size int64
	MD5  string
}

// Group is a set of files holding the same content.
type Group struct {
	Key   Key
	Files []baidu.File // the earliest modified first, its path breaking a tie
	// Reclaim is what deleting every copy but one frees.
	Reclaim int64
}

// Size is the size of one copy.
func (g Group) Size() int64 { return g.Key.Size }

// Total is the size of every copy in the group.
func (g Group) Total() int64 { return g.Key.Size * int64(len(g.Files)) }

// Groups groups files by size and MD5. Directories and 0-byte files are
// not duplicates of anything worth freeing and are left out; files with no
// MD5, which cannot be compared, are counted in skipped. A group of fewer
// than two files is no group. Groups come by Reclaim, the most to free first. The earliest
// modified file of a group comes first: it is the copy to keep.
func Groups(files []baidu.File) (groups []Group, skipped int) {
	byKey := map[Key][]baidu.File{}
	seen := map[int64]bool{}
	for _, f := range files {
		if f.IsDir || f.Size <= 0 {
			continue
		}
		if f.FsID != 0 {
			if seen[f.FsID] {
				continue
			}
			seen[f.FsID] = true
		}
		if f.MD5 == "" {
			skipped++
			continue
		}
		k := Key{Size: f.Size, MD5: f.MD5}
		byKey[k] = append(byKey[k], f)
	}
	groups = make([]Group, 0, len(byKey)/2)
	for k, fs := range byKey {
		if len(fs) < 2 {
			continue
		}
		sort.SliceStable(fs, func(i, j int) bool {
			if fs[i].Mtime != fs[j].Mtime {
				return fs[i].Mtime < fs[j].Mtime
			}
			return fs[i].Path < fs[j].Path
		})
		groups = append(groups, Group{Key: k, Files: fs, Reclaim: k.Size * int64(len(fs)-1)})
	}
	sortGroups(groups)
	return groups, skipped
}

// sortGroups puts the groups in the order Groups returns them: the most to
// free first.
func sortGroups(groups []Group) {
	sort.Slice(groups, func(i, j int) bool {
		if groups[i].Reclaim != groups[j].Reclaim {
			return groups[i].Reclaim > groups[j].Reclaim
		}
		if groups[i].Key.Size != groups[j].Key.Size {
			return groups[i].Key.Size > groups[j].Key.Size
		}
		return groups[i].Key.MD5 < groups[j].Key.MD5
	})
}

// Without returns the groups left when the files at the paths in gone are
// gone: a group keeps its other copies as they came, and a group of fewer
// than two copies is no group. The groups come as Groups returns them, the
// most to free first, so that the results of a scan minus the copies it
// deleted are exactly what Groups would find in what is left.
func Without(groups []Group, gone map[string]bool) []Group {
	out := make([]Group, 0, len(groups))
	for _, g := range groups {
		kept := make([]baidu.File, 0, len(g.Files))
		for _, f := range g.Files {
			if !gone[f.Path] {
				kept = append(kept, f)
			}
		}
		if len(kept) < 2 {
			continue
		}
		out = append(out, Group{Key: g.Key, Files: kept, Reclaim: g.Key.Size * int64(len(kept)-1)})
	}
	sortGroups(out)
	return out
}

// Default options of a scan.
const (
	DefaultConcurrency = 4
	DefaultMaxFiles    = 50_000
	DefaultMaxDirs     = 5_000
)

// List is the part of the netdisk client a scan reads folders with;
// *baidu.Client does it.
type Lister interface {
	List(ctx context.Context, dir string, o baidu.Order) ([]baidu.File, error)
}

// Options bound a scan and say how it runs.
type Options struct {
	Root        string // the folder to scan, "/" for the whole netdisk
	Concurrency int    // folders read at once, DefaultConcurrency by default
	MaxFiles    int    // DefaultMaxFiles by default
	MaxDirs     int    // DefaultMaxDirs by default
	// Report is told how far the scan has got, from the scan's goroutine,
	// after each folder.
	Report func(Progress)
}

// Progress is how far a scan has got.
type Progress struct {
	Dir   string // the folder just read
	Dirs  int    // folders read
	Files int    // files found, those about to be skipped included
}

// Result is what a scan found.
type Result struct {
	// Files are the files found, every non-folder entry once: those
	// without an MD5, and 0-byte ones, are left for Groups to skip.
	Files []baidu.File
	// Dirs is how many folders were read.
	Dirs int
	// Failed are folders that could not be read; the scan went on without
	// them.
	Failed []string
	// Truncated says the scan stopped at one of its limits.
	Truncated bool
}

const order = "name" // listings are read by name, as the browser does

// Scan walks the folders under opt.Root, reading them a few at a time,
// and collects their files. A folder that cannot be read is recorded in
// Failed and skipped, unless it is the root: then Scan returns its error.
// Scan stops at opt.MaxFiles or opt.MaxDirs, reporting Truncated, and
// returns ctx's error when the context is canceled. It never reads file
// content, only listings.
func Scan(ctx context.Context, l Lister, opt Options) (Result, error) {
	if l == nil {
		return Result{}, errors.New("没有可用的网盘连接")
	}
	if opt.Concurrency <= 0 {
		opt.Concurrency = DefaultConcurrency
	}
	if opt.MaxFiles <= 0 {
		opt.MaxFiles = DefaultMaxFiles
	}
	if opt.MaxDirs <= 0 {
		opt.MaxDirs = DefaultMaxDirs
	}
	root := path.Clean("/" + trimRoot(opt.Root))
	res := Result{}
	seenDirs := map[string]bool{root: true}
	seenFiles := map[int64]bool{}
	level := []string{root}
	for len(level) > 0 && !res.Truncated {
		if err := ctx.Err(); err != nil {
			return res, err
		}
		var next []string
		for start := 0; start < len(level); start += opt.Concurrency {
			if err := ctx.Err(); err != nil {
				return res, err
			}
			end := min(start+opt.Concurrency, len(level))
			type listed struct {
				dir   string
				files []baidu.File
				err   error
			}
			ch := make(chan listed, end-start)
			for _, dir := range level[start:end] {
				go func(dir string) {
					files, err := l.List(ctx, dir, baidu.Order{By: order})
					ch <- listed{dir: dir, files: files, err: err}
				}(dir)
			}
			for range end - start {
				got := <-ch
				if got.err != nil {
					if ctx.Err() != nil {
						return res, ctx.Err()
					}
					if got.dir == root {
						return Result{}, got.err
					}
					res.Failed = append(res.Failed, got.dir)
					continue
				}
				res.Dirs++
				for _, f := range got.files {
					if f.IsDir {
						p := path.Clean(f.Path)
						if p == "" || p == "/" || seenDirs[p] {
							continue
						}
						if len(seenDirs) >= opt.MaxDirs {
							res.Truncated = true
							break
						}
						seenDirs[p] = true
						next = append(next, p)
						continue
					}
					if f.FsID != 0 {
						if seenFiles[f.FsID] {
							continue
						}
						seenFiles[f.FsID] = true
					}
					if len(res.Files) >= opt.MaxFiles {
						res.Truncated = true
						break
					}
					res.Files = append(res.Files, f)
				}
				if opt.Report != nil {
					opt.Report(Progress{Dir: got.dir, Dirs: res.Dirs, Files: len(res.Files)})
				}
				if res.Truncated {
					break
				}
			}
			if res.Truncated {
				break
			}
		}
		level = next
	}
	return res, nil
}

// trimRoot turns a root path into one without its leading slash, for
// path.Clean to put back.
func trimRoot(root string) string {
	for len(root) > 0 && root[0] == '/' {
		root = root[1:]
	}
	return root
}
