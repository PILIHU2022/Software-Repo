// Command bngcorelib is the Go core as a C shared library: the Flutter
// frontend loads it with dart:ffi on Android and the desktop, calls
// BngStart, and then talks to the loopback HTTP API it returns. It is built
// with
//
//	CGO_ENABLED=1 GOOS=android GOARCH=arm64 CC=<ndk clang> \
//	    go build -buildmode=c-shared -o libbngcore.so ./cmd/bngcorelib
//
// and for the desktop without GOOS/GOARCH.
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"encoding/json"
	"log"
	"os"
	"sync"
	"unsafe"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/service"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/webapi"
)

var (
	mu  sync.Mutex
	svc *service.Service
	srv *webapi.Server
	// refs counts the BngStart/BngStop (and JNI nativeStart/nativeStop)
	// callers holding the core: the core is only closed when the last one
	// stops. A start that fails never adds a reference.
	refs int
)

// coreConfig is what BngStart takes, as JSON.
type coreConfig struct {
	DataDir  string `json:"dataDir"`
	CacheDir string `json:"cacheDir"`
	Fake     bool   `json:"fake"`
	Version  string `json:"version"`
	// Background marks the core as a background worker's: its own automatic
	// backup timer stays off, since the platform scheduler (Android
	// WorkManager) runs those. Manual and background runs still work.
	Background bool `json:"background"`
}

// startResult is what BngStart returns, as JSON.
type startResult struct {
	Port    int    `json:"port,omitempty"`
	Token   string `json:"token,omitempty"`
	Version string `json:"version,omitempty"`
	Error   string `json:"error,omitempty"`
}

// BngStart starts the core and returns {"port","token","version"} or
// {"error"}. The returned string is freed with BngFree.
//
//export BngStart
func BngStart(cfgJSON *C.char) *C.char {
	if cfgJSON == nil {
		return resultJSON(startFromJSON("", false))
	}
	return resultJSON(startFromJSON(C.GoString(cfgJSON), true))
}

// startFromJSON parses the config BngStart takes and starts the core. A NULL
// config is treated as an empty one; the JNI bridge and BngStart share this.
func startFromJSON(cfgJSON string, hasConfig bool) startResult {
	cfg := coreConfig{}
	if hasConfig {
		if err := json.Unmarshal([]byte(cfgJSON), &cfg); err != nil {
			return startResult{Error: "配置解析失败：" + err.Error()}
		}
	}
	return startCore(cfg)
}

// startCore starts the core with the already parsed config and returns what
// the UI needs to reach it. An already running core is returned as is (same
// port and token) and only takes another reference.
func startCore(cfg coreConfig) startResult {
	if os.Getenv("BAIDUNETGO_FAKE") != "" {
		cfg.Fake = true
	}
	if cfg.Version == "" {
		cfg.Version = "dev"
	}
	mu.Lock()
	defer mu.Unlock()
	if srv != nil {
		refs++
		version := cfg.Version
		if svc != nil {
			version = svc.Version()
		}
		return startResult{Port: srv.Port(), Token: srv.Token(), Version: version}
	}
	s, err := service.New(service.Config{
		DataDir: cfg.DataDir, CacheDir: cfg.CacheDir, Fake: cfg.Fake, Version: cfg.Version,
		Background: cfg.Background,
	})
	if err != nil {
		return startResult{Error: err.Error()}
	}
	api, err := webapi.Start(s)
	if err != nil {
		s.Close()
		return startResult{Error: err.Error()}
	}
	svc, srv = s, api
	refs = 1
	s.Start()
	return startResult{Port: api.Port(), Token: api.Token(), Version: cfg.Version}
}

// BngFree frees a string BngStart returned.
//
//export BngFree
func BngFree(p *C.char) {
	C.free(unsafe.Pointer(p))
}

// BngStop stops the core and closes its listeners.
//
//export BngStop
func BngStop() {
	stopCore()
}

// stopCore drops one reference and closes the core and its listeners once
// the last holder is gone. A stop with no holder left is harmless.
func stopCore() {
	mu.Lock()
	defer mu.Unlock()
	if refs > 0 {
		refs--
	}
	if refs > 0 {
		return
	}
	if srv != nil {
		srv.Close()
		srv = nil
	}
	if svc != nil {
		svc.Close()
		svc = nil
	}
}

// resultJSON renders a result.
func resultJSON(r startResult) *C.char {
	return C.CString(resultJSONString(r))
}

// resultJSONString renders a result as JSON. The JNI bridge returns it as a
// Java string, so it never goes through C.CString only to be freed again.
func resultJSONString(r startResult) string {
	data, err := json.Marshal(r)
	if err != nil {
		return `{"error":"encode failed"}`
	}
	return string(data)
}

func main() {
	// A c-shared library is not meant to run as a program; keep it quiet
	// when it is loaded instead.
	log.SetOutput(os.Stderr)
}
