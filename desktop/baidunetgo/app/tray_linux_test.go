package app

import "testing"

func TestTrayItemBelongsToThisProcess(t *testing.T) {
	owner := func(name string) (uint32, error) {
		switch name {
		case ":1.43", "org.kde.StatusNotifierItem-120-1-1_43":
			return 120, nil
		}
		return 12, nil
	}
	for _, item := range []string{":1.43", "org.kde.StatusNotifierItem-120-1-1_43/StatusNotifierItem"} {
		if !hasTrayItem([]string{item}, 120, owner) {
			t.Fatalf("missing our item %q", item)
		}
	}
	if hasTrayItem([]string{":1.44"}, 120, owner) || hasTrayItem(nil, 120, owner) {
		t.Fatal("another app or an empty panel must not allow hiding")
	}
}
