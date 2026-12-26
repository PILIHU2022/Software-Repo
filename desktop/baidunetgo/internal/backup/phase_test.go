package backup

import (
	"context"
	"errors"
	"fmt"
	"path"
	"strings"
	"testing"
)

// TestProgressPhases checks that a run says what it is doing and not only
// what it has finished: reading the netdisk, walking, hashing, uploading, and
// how each file ended, so that the 传输 page can list the skipped files too.
func TestProgressPhases(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "same.txt", "hello")
	write(t, dir, "new.txt", "world")
	base := "/备份/" + path.Base(dir)

	// The netdisk already holds exactly the content of same.txt, so the run
	// has to hash it and then skip it; new.txt has to be uploaded.
	cl := newFake()
	cl.putFile(path.Join(base, "same.txt"), "hello")

	log := &reportLog{}
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir}}}
	res, err := Run(context.Background(), cl, cfg, NewState(), "", log.add)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 1 || res.Skipped != 1 || res.Failed != 0 {
		t.Fatalf("result = %+v, want 1 uploaded and 1 skipped", res)
	}

	// The run's phases come in the order it does them.
	var order []string
	for _, e := range log.all() {
		switch e.Phase {
		case phaseIndex, phaseScan, phaseHash, phaseUpload:
			if len(order) == 0 || order[len(order)-1] != e.Phase {
				order = append(order, e.Phase)
			}
		}
	}
	want := []string{phaseIndex, phaseScan, phaseHash, phaseUpload}
	if fmt.Sprint(order) != fmt.Sprint(want) {
		t.Errorf("phases = %v, want %v", order, want)
	}

	// The phase-only reports say what the run is doing in words.
	notes := map[string]string{}
	for _, e := range log.all() {
		if e.File == "" && e.Phase != "" {
			notes[e.Phase] = e.Note
		}
	}
	for phase, note := range map[string]string{
		phaseIndex: "正在读取云端备份目录",
		phaseScan:  "正在遍历本机文件",
	} {
		if notes[phase] != note {
			t.Errorf("%s note = %q, want %q", phase, notes[phase], note)
		}
	}

	// A skipped file is reported as such, with its size, so the page can list
	// it for a while.
	var skipped []Progress
	for _, e := range log.files("same.txt") {
		if e.Phase == phaseSkip {
			skipped = append(skipped, e)
		}
	}
	if len(skipped) != 1 {
		t.Fatalf("same.txt: %d skip reports, want 1; events %+v", len(skipped), log.files("same.txt"))
	}
	if got := skipped[0]; got.Total != int64(len("hello")) || got.Done != got.Total || got.Note != "内容未变，跳过" {
		t.Errorf("skip report = %+v, want the file's size and 内容未变，跳过", got)
	}

	// The file that had to be read was announced before the hash, and the one
	// uploaded had its upload phase.
	sawHash, sawUpload := false, false
	for _, e := range log.files("new.txt") {
		switch e.Phase {
		case phaseHash:
			sawHash = e.Total == int64(len("world"))
		case phaseUpload:
			sawUpload = true
		}
	}
	if !sawHash || !sawUpload {
		t.Errorf("new.txt: hash %v upload %v, want both", sawHash, sawUpload)
	}
}

// TestProgressCompareAndWait checks the phases of a run that finds files
// another device changed: it says how many it found and that it is waiting for
// the caller, before anything is uploaded.
func TestProgressCompareAndWait(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "hello")
	remote := "/备份/" + path.Base(dir) + "/a.txt"
	ctx := context.Background()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir}}}
	st := NewState()

	cl := newFake()
	if _, err := Run(ctx, cl, cfg, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}
	// Another device wrote the netdisk copy: the next run has to ask.
	cl.putFile(remote, "HELLO")
	asked := &askLog{answer: func(Conflict) Action { return Skip }}
	cfg.ResolveConflicts = asked.resolve

	log := &reportLog{}
	if _, err := Run(ctx, cl, cfg, st, "", log.add); err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if len(asked.calls) != 1 {
		t.Fatalf("resolver called %d times, want 1", len(asked.calls))
	}

	var compareAt, waitAt, skipAt = -1, -1, -1
	var compareNote, waitNote string
	for i, e := range log.all() {
		switch e.Phase {
		case phaseCompare:
			compareAt, compareNote = i, e.Note
		case phaseWait:
			if waitAt < 0 {
				waitAt, waitNote = i, e.Note
			}
		case phaseSkip:
			if e.File == "a.txt" {
				skipAt = i
			}
		}
	}
	if compareAt < 0 || waitAt < 0 || skipAt < 0 {
		t.Fatalf("phases compare %d wait %d skip %d, want all three; events %+v", compareAt, waitAt, skipAt, log.all())
	}
	if compareAt > waitAt || waitAt > skipAt {
		t.Errorf("phases out of order: compare %d, wait %d, skip %d", compareAt, waitAt, skipAt)
	}
	if want := "发现 1 个需要你确认的文件"; compareNote != want {
		t.Errorf("compare note = %q, want %q", compareNote, want)
	}
	if want := "等待你选择冲突文件"; waitNote != want {
		t.Errorf("wait note = %q, want %q", waitNote, want)
	}
	// The skipped conflict is reported as a file that ended, with the note the
	// page shows for it.
	found := false
	for _, e := range log.files("a.txt") {
		if e.Phase == phaseSkip && strings.Contains(e.Note, "冲突") {
			found = true
		}
	}
	if !found {
		t.Errorf("a.txt: no skip report for the conflict; events %+v", log.files("a.txt"))
	}
}

// TestProgressFail checks that a failed upload is reported as a failure with
// its reason, so the page can say 失败 and why rather than dropping it.
func TestProgressFail(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "hello")
	cl := newFake()
	cl.failUpload["/备份/"+path.Base(dir)+"/a.txt"] = errors.New("netdisk refused")

	log := &reportLog{}
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir}}}
	res, err := Run(context.Background(), cl, cfg, NewState(), "", log.add)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Failed != 1 {
		t.Fatalf("result = %+v, want 1 failed", res)
	}
	var got *Progress
	for _, e := range log.files("a.txt") {
		if e.Phase == phaseFail {
			ev := e
			got = &ev
		}
	}
	if got == nil {
		t.Fatalf("a.txt: no fail report; events %+v", log.files("a.txt"))
	}
	if got.Note != "上传失败" || !strings.Contains(got.Err, "netdisk refused") {
		t.Errorf("fail report = %+v, want 上传失败 with the error", *got)
	}
}
