// Command bngcore runs the headless BaiduNetGo core as a standalone
// process for debugging: it prints {"port","token","version"} on stdout and
// serves the same HTTP API the Flutter frontend uses, until interrupted.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"

	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/service"
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/webapi"
)

func main() {
	dataDir := flag.String("data-dir", defaultDataDir(), "profile directory (session, settings, transfers, backup state)")
	cacheDir := flag.String("cache-dir", "", "cache directory (defaults to <data-dir>/cache)")
	fake := flag.Bool("fake", os.Getenv("BAIDUNETGO_FAKE") != "", "sign in to the in-process fake netdisk")
	version := flag.String("version", "dev", "version reported to the UI")
	flag.Parse()

	svc, err := service.New(service.Config{
		DataDir: *dataDir, CacheDir: *cacheDir, Fake: *fake, Version: *version,
	})
	if err != nil {
		log.Fatal(err)
	}
	api, err := webapi.Start(svc)
	if err != nil {
		log.Fatal(err)
	}
	out, _ := json.Marshal(map[string]any{
		"port": api.Port(), "token": api.Token(), "version": *version,
	})
	fmt.Println(string(out))
	os.Stdout.Sync()

	svc.Start()
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, os.Interrupt, syscall.SIGTERM)
	<-sig
	api.Close()
	svc.Close()
}

// defaultDataDir is the desktop profile directory: BAIDUNETGO_PROFILE when
// set, else XDG_CONFIG_HOME/BaiduNetGo.
func defaultDataDir() string {
	if p := os.Getenv("BAIDUNETGO_PROFILE"); p != "" {
		return p
	}
	if p := os.Getenv("XDG_CONFIG_HOME"); p != "" {
		return filepath.Join(p, "BaiduNetGo")
	}
	if home, err := os.UserHomeDir(); err == nil {
		return filepath.Join(home, ".config", "BaiduNetGo")
	}
	return "."
}
