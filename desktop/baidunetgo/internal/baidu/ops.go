package baidu

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/url"
	"path"
	"time"

	"github.com/qjfoidnh/BaiduPCS-Go/baidupcs"
	"github.com/qjfoidnh/BaiduPCS-Go/baidupcs/pcserror"
)

// webQuery returns the query the web API's writes take, with the session's
// bdstoken.
func (c *Client) webQuery(ctx context.Context, extra url.Values) (url.Values, error) {
	tok, err := c.bdstoken(ctx)
	if err != nil {
		return nil, err
	}
	q := url.Values{"bdstoken": {tok}, "clienttype": {"0"}, "app_id": {"250528"}, "web": {"1"}}
	for k, v := range extra {
		q[k] = v
	}
	return q, nil
}

// bdstoken returns the token that the web API's writes carry, asking for it
// once.
func (c *Client) bdstoken(ctx context.Context) (string, error) {
	c.mu.Lock()
	tok := c.token
	c.mu.Unlock()
	if tok != "" {
		return tok, nil
	}
	var st struct {
		LoginInfo struct {
			BDSToken string `json:"bdstoken"`
		} `json:"login_info"`
	}
	if err := c.getJSON(ctx, "检查登录", "/api/loginStatus", url.Values{"clienttype": {"0"}, "web": {"1"}}, &st); err != nil {
		return "", err
	}
	c.mu.Lock()
	c.token = st.LoginInfo.BDSToken
	c.mu.Unlock()
	return st.LoginInfo.BDSToken, nil
}

// Mkdir makes a directory.
func (c *Client) Mkdir(ctx context.Context, p string) error {
	ctx, cancel := timeout(ctx)
	defer cancel()
	return pcsDo(ctx, "新建文件夹", func() pcserror.Error {
		return c.pcs.Mkdir(p)
	})
}

// fileOpTimeout gives a file operation the two minutes the web file
// manager used to allow for its asynchronous task.
func fileOpTimeout(ctx context.Context) (context.Context, context.CancelFunc) {
	ctx, cancel := context.WithTimeout(ctx, 2*time.Minute)
	return ctx, cancel
}

// Rename gives a file a new name in its directory.
func (c *Client) Rename(ctx context.Context, p, name string) error {
	ctx, cancel := fileOpTimeout(ctx)
	defer cancel()
	to := path.Join(path.Dir(p), name)
	return pcsDo(ctx, "重命名", func() pcserror.Error {
		return c.pcs.Rename(p, to)
	})
}

// Move moves files into a directory.
func (c *Client) Move(ctx context.Context, paths []string, dir string) error {
	return c.MoveAs(ctx, paths, nil, dir)
}

// Copy copies files into a directory.
func (c *Client) Copy(ctx context.Context, paths []string, dir string) error {
	return c.CopyAs(ctx, paths, nil, dir)
}

// MoveAs moves files into a directory, each under the name names gives
// it, or its own where names is nil.
func (c *Client) MoveAs(ctx context.Context, paths, names []string, dir string) error {
	list := cpMvList(paths, names, dir)
	if len(list) == 0 {
		return nil
	}
	ctx, cancel := fileOpTimeout(ctx)
	defer cancel()
	return pcsDo(ctx, "移动", func() pcserror.Error {
		return c.pcs.Move(list...)
	})
}

// CopyAs copies files into a directory, each under the name names gives
// it, or its own where names is nil.
func (c *Client) CopyAs(ctx context.Context, paths, names []string, dir string) error {
	list := cpMvList(paths, names, dir)
	if len(list) == 0 {
		return nil
	}
	ctx, cancel := fileOpTimeout(ctx)
	defer cancel()
	return pcsDo(ctx, "复制", func() pcserror.Error {
		return c.pcs.Copy(list...)
	})
}

// cpMvList pairs each path with its destination in dir: dir plus the name
// names gives it, or its own name where names is nil.
func cpMvList(paths, names []string, dir string) []*baidupcs.CpMvJSON {
	list := make([]*baidupcs.CpMvJSON, len(paths))
	for i, p := range paths {
		name := path.Base(p)
		if names != nil {
			name = names[i]
		}
		list[i] = &baidupcs.CpMvJSON{From: p, To: path.Join(dir, name)}
	}
	return list
}

// Delete moves files to the recycle bin.
func (c *Client) Delete(ctx context.Context, paths []string) error {
	if len(paths) == 0 {
		return nil
	}
	ctx, cancel := fileOpTimeout(ctx)
	defer cancel()
	return pcsDo(ctx, "删除", func() pcserror.Error {
		return c.pcs.Remove(paths...)
	})
}

// Recycled is a file in the recycle bin.
type Recycled struct {
	File
	LeftDays int
}

// recyclePage is how many entries RecycleList asks for at a time, and
// recyclePages how many pages it reads at most.
const (
	recyclePage  = 100
	recyclePages = 50
)

// RecycleList returns what is in the recycle bin.
func (c *Client) RecycleList(ctx context.Context) ([]Recycled, error) {
	var all []Recycled
	for page := 1; page <= recyclePages; page++ {
		pctx, cancel := timeout(ctx)
		data, err := readPCS(pctx, "读取回收站", func() (io.ReadCloser, pcserror.Error) {
			return c.pcs.PrepareRecycleList(page)
		})
		cancel()
		if err != nil {
			return nil, err
		}
		var res struct {
			panError
			List []struct {
				rawFile
				LeftTime int `json:"leftTime"`
			} `json:"list"`
		}
		if err := json.Unmarshal(data, &res); err != nil {
			return nil, fmt.Errorf("读取回收站失败：%w", err)
		}
		if err := panErr("读取回收站", res.panError); err != nil {
			return nil, err
		}
		for _, r := range res.List {
			all = append(all, Recycled{File: r.rawFile.file(), LeftDays: r.LeftTime})
		}
		if len(res.List) < recyclePage {
			break
		}
	}
	return all, nil
}

func fidList(ids []int64) string {
	data, _ := json.Marshal(ids)
	return string(data)
}

// Restore puts files of the recycle bin back.
func (c *Client) Restore(ctx context.Context, ids []int64) error {
	ctx, cancel := timeout(ctx)
	defer cancel()
	return pcsDo(ctx, "还原", func() pcserror.Error {
		_, err := c.pcs.RecycleRestore(ids...)
		return err
	})
}

// Purge deletes files of the recycle bin for good.
func (c *Client) Purge(ctx context.Context, ids []int64) error {
	ctx, cancel := timeout(ctx)
	defer cancel()
	return pcsDo(ctx, "彻底删除", func() pcserror.Error {
		return c.pcs.RecycleDelete(ids...)
	})
}

// EmptyRecycle deletes everything in the recycle bin for good.
func (c *Client) EmptyRecycle(ctx context.Context) error {
	ctx, cancel := timeout(ctx)
	defer cancel()
	return pcsDo(ctx, "清空回收站", func() pcserror.Error {
		_, err := c.pcs.RecycleClear()
		return err
	})
}
