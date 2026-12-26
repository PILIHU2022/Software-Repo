package baidu_test

import (
	"context"
	"crypto/md5"
	"encoding/hex"
	"errors"
	"fmt"
	"testing"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/baidu"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/fakepan"
)

func TestOps(t *testing.T) {
	srv := fakepan.New()
	defer srv.Close()
	c := baidu.OpenAt(baidu.Credentials{BDUSS: "x", UID: 1}, srv.URL)
	ctx := context.Background()
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	must(c.Mkdir(ctx, "/新的"))
	must(c.Rename(ctx, "/文档/读我.txt", "说明.txt"))
	must(c.Move(ctx, []string{"/文档/说明.txt", "/代码"}, "/新的"))
	must(c.Copy(ctx, []string{"/新的/说明.txt"}, "/"))
	for _, p := range []string{"/新的/说明.txt", "/新的/代码/main.go", "/说明.txt"} {
		if !srv.Exists(p) {
			t.Errorf("%s missing", p)
		}
	}
	must(c.Delete(ctx, []string{"/新的"}))
	if srv.Exists("/新的/代码/main.go") {
		t.Error("delete left files")
	}
	bin, err := c.RecycleList(ctx)
	must(err)
	if len(bin) != 1 || bin[0].Name != "新的" || !bin[0].IsDir {
		t.Fatalf("recycle %+v", bin)
	}
	must(c.Restore(ctx, []int64{bin[0].FsID}))
	if !srv.Exists("/新的/代码/main.go") {
		t.Error("restore lost files")
	}
	var ae *baidu.APIError
	if err := c.Mkdir(ctx, "/新的"); !errors.As(err, &ae) || ae.Errno != 31061 {
		t.Errorf("mkdir over a name taken: %v", err)
	}

	must(c.Delete(ctx, []string{"/新的"}))
	bin, err = c.RecycleList(ctx)
	must(err)
	if len(bin) != 1 || bin[0].Name != "新的" || !bin[0].IsDir || bin[0].LeftDays != 10 {
		t.Fatalf("recycle %+v", bin)
	}
	must(c.Purge(ctx, []int64{bin[0].FsID}))
	if bin, err = c.RecycleList(ctx); err != nil || len(bin) != 0 {
		t.Fatalf("purge left %+v, %v", bin, err)
	}
	must(c.Mkdir(ctx, "/再建"))
	must(c.Delete(ctx, []string{"/再建"}))
	must(c.EmptyRecycle(ctx))
	if bin, err = c.RecycleList(ctx); err != nil || len(bin) != 0 {
		t.Fatalf("empty left %+v, %v", bin, err)
	}
}

// TestRecycleFile reads a file's fields from the recycle bin: its MD5
// unscrambled, and its category and thumbnails as the listing gives them.
func TestRecycleFile(t *testing.T) {
	srv := fakepan.New()
	defer srv.Close()
	content := []byte("回收内容")
	srv.Add(fakepan.Node{Path: "/文档/回收.jpg", Category: baidu.CategoryImage, Data: content})
	c := baidu.OpenAt(baidu.Credentials{BDUSS: "x", UID: 1}, srv.URL)
	ctx := context.Background()
	if err := c.Delete(ctx, []string{"/文档/回收.jpg"}); err != nil {
		t.Fatal(err)
	}
	bin, err := c.RecycleList(ctx)
	if err != nil || len(bin) != 1 {
		t.Fatalf("%+v %v", bin, err)
	}
	it := bin[0]
	sum := md5.Sum(content)
	if it.Name != "回收.jpg" || it.Path != "/文档/回收.jpg" || it.IsDir || it.Size != int64(len(content)) ||
		it.LeftDays != 10 || it.MD5 != hex.EncodeToString(sum[:]) || it.Category != baidu.CategoryImage ||
		it.Thumb == "" || it.ThumbSmall == "" {
		t.Fatalf("%+v", it)
	}
}

// TestRecyclePages reads every page of the recycle bin, up to a bound.
func TestRecyclePages(t *testing.T) {
	srv := fakepan.New()
	defer srv.Close()
	var paths []string
	for i := range 150 {
		p := fmt.Sprintf("/批量/文件-%03d.txt", i)
		srv.Add(fakepan.Node{Path: p, Data: []byte("x")})
		paths = append(paths, p)
	}
	c := baidu.OpenAt(baidu.Credentials{BDUSS: "x", UID: 1}, srv.URL)
	if err := c.Delete(context.Background(), paths); err != nil {
		t.Fatal(err)
	}
	bin, err := c.RecycleList(context.Background())
	if err != nil || len(bin) != 150 {
		t.Fatalf("%d entries, %v", len(bin), err)
	}
}

// TestSearch checks the PCS search semantics: one request with no pages,
// so more is always false and every result the fake returns arrives. PCS
// search returns files only.
func TestSearch(t *testing.T) {
	srv := fakepan.New()
	defer srv.Close()
	for i := range 1234 {
		srv.Add(fakepan.Node{Path: fmt.Sprintf("/批量/文件-%04d.txt", i), Data: []byte("x")})
	}
	srv.Add(fakepan.Node{Path: "/批量/文件-目录", IsDir: true})
	c := baidu.OpenAt(baidu.Credentials{BDUSS: "x", UID: 1}, srv.URL)
	got, more, err := c.Search(context.Background(), "/", "文件-")
	if err != nil || len(got) != 1234 || more {
		t.Fatalf("%d results, more %v, %v", len(got), more, err)
	}
	for _, f := range got {
		if f.Name == "" || f.Path == "" || f.FsID == 0 || f.IsDir || f.MD5 == "" || f.Ctime == 0 || f.Mtime == 0 {
			t.Fatalf("bad result %+v", f)
		}
	}
	// The PCS search response carries no category or thumbnails, so those
	// stay zero; a directory of the same name is not returned.
	if got[0].Category != 0 || got[0].Thumb != "" || got[0].ThumbSmall != "" {
		t.Errorf("unexpected PCS search fields %+v", got[0])
	}
	if found, more, err := c.Search(context.Background(), "/", "文件-目录"); err != nil || more || len(found) != 0 {
		t.Errorf("directory search: %d results, more %v, %v", len(found), more, err)
	}
}

// TestMoveCopyAs checks the destinations MoveAs and CopyAs build from a
// directory and a new name, and the no-op of an empty list.
func TestMoveCopyAs(t *testing.T) {
	srv := fakepan.New()
	defer srv.Close()
	c := baidu.OpenAt(baidu.Credentials{BDUSS: "x", UID: 1}, srv.URL)
	ctx := context.Background()
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	must(c.Mkdir(ctx, "/目标"))
	must(c.MoveAs(ctx, []string{"/文档/读我.txt"}, []string{"改名.txt"}, "/目标"))
	if !srv.Exists("/目标/改名.txt") || srv.Exists("/文档/读我.txt") {
		t.Error("MoveAs did not move under the new name")
	}
	must(c.CopyAs(ctx, []string{"/目标/改名.txt"}, []string{"副本.txt"}, "/"))
	if !srv.Exists("/副本.txt") || !srv.Exists("/目标/改名.txt") {
		t.Error("CopyAs did not copy under the new name")
	}
	if err := c.MoveAs(ctx, nil, nil, "/"); err != nil {
		t.Errorf("empty MoveAs: %v", err)
	}
	if err := c.CopyAs(ctx, nil, nil, "/"); err != nil {
		t.Errorf("empty CopyAs: %v", err)
	}
	if err := c.Delete(ctx, nil); err != nil {
		t.Errorf("empty Delete: %v", err)
	}
}

// TestQuota reads the space through the PCS quota call.
func TestQuota(t *testing.T) {
	srv := fakepan.New()
	defer srv.Close()
	c := baidu.OpenAt(baidu.Credentials{BDUSS: "x", UID: 1}, srv.URL)
	q, err := c.Quota(context.Background())
	if err != nil || q.Total != int64(2)<<40 || q.Used != int64(734)<<30 {
		t.Fatalf("%+v %v", q, err)
	}
}
