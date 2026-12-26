//go:build !linux

package fontconfig

// On platforms without fontconfig the app keeps MyGo's own system font:
// there is nothing to detect, and the empty answers say so.

// List is nil, as there is no fontconfig here.
func List() []string { return nil }

// Families is "", as there is no fontconfig here.
func Families() string { return "" }

// Family is "", as there is no fontconfig here.
func Family() string { return "" }

// Size is 0 and false, as there is no fontconfig here.
func Size() (float32, bool) { return 0, false }

// Detected is "", as there is no fontconfig here.
func Detected() string { return "" }

// Reset does nothing, as there is nothing to forget.
func Reset() {}
