package baidu

import (
	"cmp"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"path"

	"github.com/qjfoidnh/BaiduPCS-Go/baidupcs"
	"github.com/qjfoidnh/BaiduPCS-Go/baidupcs/pcserror"
)

// File is a file or directory of the netdisk.
type File struct {
	FsID     int64  `json:"fs_id"`
	Path     string `json:"path"`
	Name     string `json:"server_filename"`
	Size     int64  `json:"size"`
	IsDir    bool   `json:"-"`
	Ctime    int64  `json:"server_ctime"`
	Mtime    int64  `json:"server_mtime"`
	MD5      string `json:"md5"` // of the content, as the netdisk tells it
	Category int    `json:"category"`
	// Thumb is the URL of a thumbnail, for pictures and videos, about
	// 360×270; ThumbSmall of one about 140×90.
	Thumb      string `json:"-"`
	ThumbSmall string `json:"-"`
}

// Categories of files, as the netdisk sorts them.
const (
	CategoryVideo   = 1
	CategoryAudio   = 2
	CategoryImage   = 3
	CategoryDoc     = 4
	CategoryApp     = 5
	CategoryOther   = 6
	CategoryTorrent = 7
)

// rawFile is a file as /api/list returns it.
type rawFile struct {
	File
	IsDirInt int `json:"isdir"`
	// The PCS calls (search) name the times ctime and mtime, where
	// /api/list names them server_ctime and server_mtime.
	CtimeAlt int64 `json:"ctime"`
	MtimeAlt int64 `json:"mtime"`
	// BlockList is what PCS search and meta report; the library trusts a
	// single block's MD5 over the md5 field.
	BlockList []string `json:"block_list"`
	Thumbs    struct {
		URL1 string `json:"url1"`
		URL2 string `json:"url2"`
		URL3 string `json:"url3"`
	} `json:"thumbs"`
}

func (r rawFile) file() File {
	f := r.File
	f.IsDir = r.IsDirInt == 1
	f.Ctime = cmp.Or(f.Ctime, r.CtimeAlt)
	f.Mtime = cmp.Or(f.Mtime, r.MtimeAlt)
	if len(r.BlockList) == 1 {
		f.MD5 = r.BlockList[0]
	}
	f.MD5 = baidupcs.DecryptMD5(f.MD5) // listed scrambled
	if f.Name == "" {
		f.Name = path.Base(f.Path)
	}
	f.Thumb = cmp.Or(r.Thumbs.URL2, r.Thumbs.URL3, r.Thumbs.URL1)
	f.ThumbSmall = cmp.Or(r.Thumbs.URL1, f.Thumb)
	return f
}

// Order is how a listing is sorted.
type Order struct {
	By   string // "name", "time" or "size"
	Desc bool
}

const listPage = 1000

// List returns the files of a directory, directories first, reading every
// page of it.
//
// The listing goes through baidupcs's /api/list call. That call does not
// send web=1, so the real netdisk may leave out the thumbs and category
// fields the old web listing asked for; whatever fields the response does
// give are kept, and the rest stay zero.
func (c *Client) List(ctx context.Context, dir string, o Order) ([]File, error) {
	if o.By == "" {
		o.By = "name"
	}
	order := baidupcs.OrderAsc
	if o.Desc {
		order = baidupcs.OrderDesc
	}
	opts := &baidupcs.OrderOptions{By: baidupcs.OrderBy(o.By), Order: order}
	var all []File
	seen := map[int64]bool{}
	for page := 1; ; page++ {
		pctx, cancel := timeout(ctx)
		data, err := readPCS(pctx, "读取目录", func() (io.ReadCloser, pcserror.Error) {
			return c.pcs.PrepareFilesDirectoriesList(dir, opts, listPage, page)
		})
		cancel()
		if err != nil {
			return nil, err
		}
		var res struct {
			panError
			List []rawFile `json:"list"`
		}
		if err := json.Unmarshal(data, &res); err != nil {
			return nil, fmt.Errorf("读取目录失败：%w", err)
		}
		if err := panErr("读取目录", res.panError); err != nil {
			return nil, err
		}
		fresh := 0
		for _, r := range res.List {
			if seen[r.FsID] {
				continue
			}
			seen[r.FsID] = true
			fresh++
			all = append(all, r.file())
		}
		if len(res.List) < listPage || fresh == 0 {
			break
		}
	}
	return all, nil
}

// Search finds files whose names contain key under dir, recursively.
//
// PCS's search call answers with one list and has no page or has-more
// fields, so results are not paged and more is always false. Unlike the
// old web search, PCS search does not return directories.
func (c *Client) Search(ctx context.Context, dir, key string) (files []File, more bool, err error) {
	if dir == "" {
		dir = "/"
	}
	pctx, cancel := timeout(ctx)
	data, rerr := readPCS(pctx, "搜索", func() (io.ReadCloser, pcserror.Error) {
		return c.pcs.PrepareSearch(dir, key, true)
	})
	cancel()
	if rerr != nil {
		return nil, false, rerr
	}
	var res struct {
		panError
		List []rawFile `json:"list"`
	}
	if err := json.Unmarshal(data, &res); err != nil {
		return nil, false, fmt.Errorf("搜索失败：%w", err)
	}
	if err := panErr("搜索", res.panError); err != nil {
		return nil, false, err
	}
	seen := map[int64]bool{}
	for _, r := range res.List {
		if seen[r.FsID] {
			continue
		}
		seen[r.FsID] = true
		files = append(files, r.file())
	}
	return files, false, nil
}
