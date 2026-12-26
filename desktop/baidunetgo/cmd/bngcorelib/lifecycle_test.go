package main

import (
	"encoding/json"
	"testing"
	"time"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/service"
)

// stopAll drops every reference so package state is clean whatever a failed
// test left behind.
func stopAll() {
	for i := 0; i < 100; i++ {
		mu.Lock()
		n := refs
		mu.Unlock()
		if n <= 0 {
			break
		}
		stopCore()
	}
	stopCore()
}

// waitCoreReady waits until the fake netdisk sign-in has attached, so the
// test closes a fully started core rather than one whose boot is still
// running.
func waitCoreReady(t *testing.T) {
	t.Helper()
	// Generous because under -race the PDFium WebAssembly compilation
	// service.Start begins alongside the fake sign-in can hold the CPU.
	deadline := time.Now().Add(60 * time.Second)
	for time.Now().Before(deadline) {
		mu.Lock()
		s := svc
		mu.Unlock()
		if s != nil && s.Status().Phase == service.PhaseReady {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("the core never became ready")
}

// BngStart's JSON config takes "background".
func TestCoreConfigBackgroundJSON(t *testing.T) {
	var cfg coreConfig
	if err := json.Unmarshal([]byte(`{"background":true,"fake":true}`), &cfg); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if !cfg.Background || !cfg.Fake {
		t.Errorf("coreConfig = %+v, want background and fake", cfg)
	}
}

// startCore and stopCore are reference counted: BngStart/nativeStart share
// one core, every successful start takes a reference, every stop drops one,
// and only the last stop closes it. A failed start takes no reference and a
// stop with nothing running is safe.
func TestStartCoreRefCounts(t *testing.T) {
	stopAll()
	t.Cleanup(stopAll)

	// A failed start does not hold a reference.
	bad := startCore(coreConfig{})
	if bad.Error == "" {
		t.Fatal("startCore with no data dir returned no error")
	}
	mu.Lock()
	n := refs
	mu.Unlock()
	if n != 0 {
		t.Fatalf("refs after a failed start = %d, want 0", n)
	}

	cfg := coreConfig{DataDir: t.TempDir(), Fake: true, Version: "test", Background: true}
	first := startCore(cfg)
	if first.Error != "" || first.Port == 0 || first.Token == "" {
		t.Fatalf("first start = %+v, want port and token", first)
	}
	waitCoreReady(t)

	mu.Lock()
	n, running := refs, srv != nil
	mu.Unlock()
	if n != 1 || !running {
		t.Fatalf("after first start refs %d running %v, want 1/true", n, running)
	}

	// A second start returns the same port and token and takes a reference.
	second := startCore(cfg)
	if second.Error != "" {
		t.Fatalf("second start error: %s", second.Error)
	}
	if second.Port != first.Port || second.Token != first.Token {
		t.Errorf("second start = port %d token %q, want port %d token %q",
			second.Port, second.Token, first.Port, first.Token)
	}
	if second.Version != first.Version {
		t.Errorf("second start version = %q, want %q", second.Version, first.Version)
	}
	mu.Lock()
	n = refs
	mu.Unlock()
	if n != 2 {
		t.Fatalf("after second start refs = %d, want 2", n)
	}

	// One stop leaves the core running for the other holder.
	stopCore()
	mu.Lock()
	n, running = refs, srv != nil
	mu.Unlock()
	if n != 1 || !running {
		t.Fatalf("after one stop refs %d running %v, want 1/true", n, running)
	}
	third := startCore(cfg)
	if third.Error != "" || third.Port != first.Port || third.Token != first.Token {
		t.Errorf("start while still held = %+v, want the same port and token", third)
	}

	// The last stop closes the core and its listener.
	stopCore()
	stopCore()
	mu.Lock()
	n, running = refs, srv != nil
	closed := svc == nil
	mu.Unlock()
	if n != 0 || running || !closed {
		t.Fatalf("after the last stop refs %d running %v closed %v, want 0/false/true", n, running, closed)
	}

	// A stop with nothing running is safe.
	stopCore()
	mu.Lock()
	n = refs
	mu.Unlock()
	if n != 0 {
		t.Fatalf("refs after an extra stop = %d, want 0", n)
	}
}
