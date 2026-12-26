//go:build videocard

package app

import (
	"os"
	"runtime"
	"testing"

	"github.com/ebitengine/purego"
)

// AVFoundation delivers stream notifications on the main dispatch queue.
func init() { runtime.LockOSThread() }

func TestMain(m *testing.M) {
	cf, err := purego.Dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", purego.RTLD_GLOBAL|purego.RTLD_NOW)
	if err != nil {
		panic(err)
	}
	var run func()
	purego.RegisterLibFunc(&run, cf, "CFRunLoopRun")
	go func() { os.Exit(m.Run()) }()
	run()
	panic("CFRunLoopRun returned before video tests finished")
}
