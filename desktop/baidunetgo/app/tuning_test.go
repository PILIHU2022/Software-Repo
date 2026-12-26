package app

import (
	"encoding/json"
	"testing"
)

func TestInterruptedAutoTuneAcrossRestarts(t *testing.T) {

	var s settings
	if !s.beginAutoTune() {
		t.Fatal("first probe skipped")
	}
	data, err := json.Marshal(s)
	if err != nil {
		t.Fatal(err)
	}
	var restarted settings
	if err := json.Unmarshal(data, &restarted); err != nil {
		t.Fatal(err)
	}
	if restarted.beginAutoTune() {
		t.Fatal("retried interrupted probe")
	}
}

func TestExistingTuneSkipsAutoTune(t *testing.T) {
	for _, data := range []string{
		`{"tune":{"vip":2,"result":{"version":1,"at":"2020-01-01T00:00:00Z"}}}`,
		`{"tune_attempts":{"2":"2020-01-01T00:00:00Z"}}`,
	} {
		var s settings
		if err := json.Unmarshal([]byte(data), &s); err != nil {
			t.Fatal(err)
		}
		if s.beginAutoTune() {
			t.Errorf("repeated probe for %s", data)
		}
	}
}
