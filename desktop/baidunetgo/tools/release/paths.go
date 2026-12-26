package main

import "strings"

// Use the same Git pathspecs for push eligibility and per-commit notes.
// Check both ends of renames so moving code out of the app counts too.
var clientPaths = []string{
	":(glob)*.go", ":(glob)app/**/*.go", ":(glob)internal/**/*.go",
	"app/icons/*.svg", "app/shaders/*.kage", "resources/",
	"go.mod", "go.sum", "mygo.json", "entitlements.plist",
	":(glob,exclude)**/*_test.go", ":(glob,exclude)**/testdata/**",
	":(glob,exclude)**/*.md",
}

func clientChanged(before string) (bool, error) {
	if before == strings.Repeat("0", 40) {
		before = "4b825dc642cb6eb9a060e54bf8d69288fbee4904" // empty Git tree
	}
	names, err := git(append([]string{"diff", "--no-renames", "--name-only", before, "HEAD", "--"}, clientPaths...)...)
	return names != "", err
}
