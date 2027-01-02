package backup

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// TestCompareRunsInParallel checks that the compare phase hashes files with
// Config.Parallel workers at once (not one file at a time), that the cap holds,
// and that Config.Threads (the per-file upload connection count) does not
// decide this concurrency.
func TestCompareRunsInParallel(t *testing.T) {
	cases := []struct {
		name              string
		parallel, threads int
		files, want       int
	}{
		{"parallel=2", 2, 0, 6, 2},
		{"parallel=4", 4, 0, 10, 4},
		{"threads does not cap files", 2, 8, 6, 2},
		{"parallel=16", 16, 1, 20, 16},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			dir := t.TempDir()
			for i := 0; i < tc.files; i++ {
				write(t, dir, fmt.Sprintf("f%02d.txt", i), fmt.Sprintf("content of file %d", i))
			}
			// The barrier releases the hashers only once want of them are in
			// flight, so the number that ran at once is observed, not guessed
			// from a timing.
			var inFlight, maxSeen atomic.Int32
			release := make(chan struct{})
			var once sync.Once
			old := md5File
			md5File = func(p string) (string, error) {
				n := inFlight.Add(1)
				for {
					m := maxSeen.Load()
					if n <= m || maxSeen.CompareAndSwap(m, n) {
						break
					}
				}
				if int(n) >= tc.want {
					once.Do(func() { close(release) })
				}
				select {
				case <-release:
				case <-time.After(time.Second):
				}
				inFlight.Add(-1)
				data, err := os.ReadFile(p)
				if err != nil {
					return "", err
				}
				return md5Hex(data), nil
			}
			t.Cleanup(func() { md5File = old })

			cl := newFake()
			cfg := Config{
				Dest:     "/备份",
				Folders:  []Folder{{Local: dir, Remote: "照片"}},
				Parallel: tc.parallel,
				Threads:  tc.threads,
			}
			res, err := Run(context.Background(), cl, cfg, NewState(), "", nil)
			if err != nil {
				t.Fatalf("Run: %v", err)
			}
			if res.Uploaded != tc.files || res.Failed != 0 || res.Skipped != 0 {
				t.Errorf("result = %+v, want %d uploaded", res, tc.files)
			}
			if got := int(maxSeen.Load()); got != tc.want {
				t.Errorf("%d files were hashed at once, want %d (Parallel=%d, Threads=%d)",
					got, tc.want, tc.parallel, tc.threads)
			}
		})
	}
}

// TestThreadsIsNotFileConcurrency checks that Config.Threads does not change
// how many uploads run at once: Config.Parallel alone decides that.
func TestThreadsIsNotFileConcurrency(t *testing.T) {
	dir := t.TempDir()
	for i := 0; i < 6; i++ {
		write(t, dir, fmt.Sprintf("f%d.txt", i), "content")
	}
	cl := newFake()
	cl.hold = make(chan struct{})
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}, Parallel: 2, Threads: 16}
	done := make(chan error, 1)
	go func() {
		_, err := Run(context.Background(), cl, cfg, NewState(), "", nil)
		done <- err
	}()
	waitFor(t, "2 uploads in flight", func() bool {
		_, max := cl.concurrency()
		return max >= 2
	})
	time.Sleep(30 * time.Millisecond)
	close(cl.hold)
	if err := <-done; err != nil {
		t.Fatalf("Run: %v", err)
	}
	if _, max := cl.concurrency(); max != 2 {
		t.Errorf("%d uploads ran at once with Parallel=2 Threads=16, want 2", max)
	}
}

// TestProgressNeverGoesBack checks the progress contract the pages rely on:
// before the walk has fixed the plan no file counts as finished, the plan never
// changes afterwards, finished files never exceed it, and the ratio
// finished/plan starts at 0, only grows (never 100% then less), and ends at 1.
func TestProgressNeverGoesBack(t *testing.T) {
	dir := t.TempDir()
	base := path.Join("/备份", filepath.Base(dir))
	same := map[string]string{
		"same1.txt": "same one",
		"same2.txt": "same two",
		"same3.txt": "same three",
	}
	for name, content := range same {
		write(t, dir, name, content)
	}
	write(t, dir, "new1.txt", "new one")
	write(t, dir, "new2.txt", "new two")
	write(t, dir, "fail.txt", "will fail")
	write(t, dir, "conflict.txt", "local copy")

	cl := newFake()
	for name, content := range same {
		cl.putFile(path.Join(base, name), content)
	}
	cl.putFile(path.Join(base, "conflict.txt"), "another device's copy")
	cl.failUpload[path.Join(base, "fail.txt")] = errors.New("netdisk refused")
	asked := &askLog{answer: func(Conflict) Action { return Skip }}
	cfg := Config{
		Dest:             "/备份",
		Folders:          []Folder{{Local: dir}},
		Parallel:         3,
		ResolveConflicts: asked.resolve,
	}
	log := &reportLog{}
	res, err := Run(context.Background(), cl, cfg, NewState(), "", log.add)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 2 || res.Skipped != 4 || res.Failed != 1 || res.Conflicts != 1 || res.ConflictSkipped != 1 {
		t.Fatalf("result = %+v, want 2 uploaded, 4 skipped, 1 failed and 1 conflict skipped", res)
	}
	events := log.all()
	planned := 0
	last := float32(-1)
	for i, e := range events {
		finished := e.Uploaded + e.Skipped + e.Failed + e.Canceled
		if e.Planned == 0 {
			if finished != 0 {
				t.Errorf("report %d before the plan counts %d finished files: %+v", i, finished, e)
			}
			continue
		}
		if planned == 0 {
			planned = e.Planned
			if finished != 0 {
				t.Errorf("the plan report already counts %d finished files, want 0 so the bar starts at 0: %+v", finished, e)
			}
		}
		if e.Planned != planned {
			t.Errorf("report %d changes the plan from %d to %d", i, planned, e.Planned)
		}
		if finished > planned {
			t.Errorf("report %d counts %d finished files of a plan of %d", i, finished, planned)
		}
		ratio := float32(finished) / float32(planned)
		if ratio < last {
			t.Errorf("report %d: progress went back from %v to %v: %+v", i, last, ratio, e)
		}
		last = ratio
	}
	if planned != 7 {
		t.Errorf("planned = %d, want 7", planned)
	}
	if last != 1 {
		t.Errorf("progress at the end = %v, want 1", last)
	}
	if n := len(events); n == 0 {
		t.Fatal("the run reported nothing")
	} else if ev := events[n-1]; ev.Files != planned || ev.Planned != planned || ev.Uploaded+ev.Skipped+ev.Failed+ev.Canceled != planned {
		t.Errorf("last report = %+v, want files and planned %d and all of them finished", ev, planned)
	}
}

// TestSymlinkCountsInPlan checks that a symbolic link is skipped in the compare
// phase but counted in the plan, so the run still finishes all its files.
func TestSymlinkCountsInPlan(t *testing.T) {
	dir := t.TempDir()
	write(t, dir, "a.txt", "hello")
	if err := os.Symlink("a.txt", filepath.Join(dir, "link.txt")); err != nil {
		t.Skipf("symlinks unavailable: %v", err)
	}
	cl := newFake()
	log := &reportLog{}
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir, Remote: "照片"}}}
	res, err := Run(context.Background(), cl, cfg, NewState(), "", log.add)
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if res.Uploaded != 1 || res.Skipped != 1 || res.Failed != 0 {
		t.Errorf("result = %+v, want 1 uploaded and 1 skipped", res)
	}
	if _, ok := cl.file("/备份/照片/link.txt"); ok {
		t.Error("a symbolic link was uploaded")
	}
	events := log.all()
	planned := 0
	var linkSkip *Progress
	for i := range events {
		e := events[i]
		if e.Planned > planned {
			planned = e.Planned
		}
		if e.File == "link.txt" && e.Phase == phaseSkip {
			cp := e
			linkSkip = &cp
		}
	}
	if planned != 2 {
		t.Errorf("planned = %d, want 2 (the link counts in the plan)", planned)
	}
	if linkSkip == nil {
		t.Fatalf("no skip report for the symbolic link; events %+v", events)
	}
	if linkSkip.Note != "符号链接，已跳过" || linkSkip.Planned != 2 {
		t.Errorf("link skip report = %+v, want 符号链接，已跳过 with planned 2", *linkSkip)
	}
	if ev := events[len(events)-1]; ev.Uploaded+ev.Skipped+ev.Failed+ev.Canceled != 2 {
		t.Errorf("last report = %+v, want both files finished", ev)
	}
}

// TestRepeatRunPlanIsFixedAndMonotonic checks the resume case: resuming a
// paused run starts a fresh run over the same folders, which skips what the
// stopped one already uploaded. The walk fixes the whole plan N before the
// first file counts as finished, so the second run starts at 0 and climbs
// monotonically to N as those files are skipped, never past 100% and never
// back down.
func TestRepeatRunPlanIsFixedAndMonotonic(t *testing.T) {
	dir := t.TempDir()
	for _, name := range []string{"a.txt", "b.txt", "c.txt"} {
		write(t, dir, name, "content of "+name)
	}
	cl := newFake()
	cfg := Config{Dest: "/备份", Folders: []Folder{{Local: dir}}}
	st := NewState()
	if _, err := Run(context.Background(), cl, cfg, st, "", nil); err != nil {
		t.Fatalf("first Run: %v", err)
	}

	// The second run stands in for 继续 after a pause: everything it already
	// uploaded is compared again and skipped, and the plan is the whole set.
	log := &reportLog{}
	res, err := Run(context.Background(), cl, cfg, st, "", log.add)
	if err != nil {
		t.Fatalf("second Run: %v", err)
	}
	if res.Uploaded != 0 || res.Skipped != 3 || res.Failed != 0 {
		t.Fatalf("second result = %+v, want 3 skipped and nothing uploaded", res)
	}
	planned := 0
	last := float32(-1)
	for i, e := range log.all() {
		finished := e.Uploaded + e.Skipped + e.Failed + e.Canceled
		if e.Planned == 0 {
			if finished != 0 {
				t.Errorf("report %d before the plan counts %d finished files: %+v", i, finished, e)
			}
			continue
		}
		if planned == 0 {
			planned = e.Planned
			if finished != 0 {
				t.Errorf("the plan report already counts %d finished files, want 0 so the run starts at 0: %+v", finished, e)
			}
		}
		if e.Planned != planned {
			t.Errorf("report %d changes the plan from %d to %d", i, planned, e.Planned)
		}
		ratio := float32(finished) / float32(planned)
		if ratio < last {
			t.Errorf("report %d: progress went back from %v to %v: %+v", i, last, ratio, e)
		}
		last = ratio
	}
	if planned != 3 {
		t.Errorf("planned = %d, want 3", planned)
	}
	if last != 1 {
		t.Errorf("progress at the end = %v, want 1", last)
	}
}
