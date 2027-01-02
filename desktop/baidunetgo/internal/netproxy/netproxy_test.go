package netproxy

import (
	"net/http"
	"testing"
)

func TestProxyEnvironmentAndBypass(t *testing.T) {
	env := map[string]string{
		"HTTPS_PROXY": "http://127.0.0.1:7890",
		"HTTP_PROXY":  "http://127.0.0.1:7890",
		"NO_PROXY":    "localhost,127.0.0.1,.pan.baidu.com",
	}
	getenv := func(k string) string { return env[k] }

	cases := []struct {
		name string
		url  string
		want string
	}{
		{"https proxied", "https://pcs.baidu.com/rest/2.0", "http://127.0.0.1:7890"},
		{"http proxied", "http://example.com/file", "http://127.0.0.1:7890"},
		{"suffix bypass", "https://api.pan.baidu.com/x", ""},
		{"exact domain bypass", "https://pan.baidu.com/s", ""},
		{"lookalike domain still proxied", "https://evilpan.baidu.com/x", "http://127.0.0.1:7890"},
		{"localhost never proxied", "http://localhost:8080/api/ping", ""},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			req, err := http.NewRequest(http.MethodGet, tc.url, nil)
			if err != nil {
				t.Fatal(err)
			}
			got, err := proxyFor(req, getenv)
			if err != nil {
				t.Fatal(err)
			}
			gotStr := ""
			if got != nil {
				gotStr = got.String()
			}
			if gotStr != tc.want {
				t.Fatalf("proxy = %q, want %q", gotStr, tc.want)
			}
		})
	}
}

func TestExplicitProxyOverridesAndHostPortBypass(t *testing.T) {
	env := map[string]string{
		"BAIDUNETGO_PROXY": "proxy.local:1080",
		"NO_PROXY":         "internal.example.com:8443",
	}
	getenv := func(k string) string { return env[k] }

	req, _ := http.NewRequest(http.MethodGet, "https://other.example.com/", nil)
	got, err := proxyFor(req, getenv)
	if err != nil {
		t.Fatal(err)
	}
	if got == nil || got.String() != "http://proxy.local:1080" {
		t.Fatalf("explicit proxy = %v", got)
	}

	bypass, _ := http.NewRequest(http.MethodGet, "https://internal.example.com:8443/api", nil)
	got, err = proxyFor(bypass, getenv)
	if err != nil {
		t.Fatal(err)
	}
	if got != nil {
		t.Fatalf("port-matched NO_PROXY should bypass, got %v", got)
	}

	otherPort, _ := http.NewRequest(http.MethodGet, "https://internal.example.com:443/api", nil)
	got, err = proxyFor(otherPort, getenv)
	if err != nil || got == nil {
		t.Fatalf("different port must still use proxy: %v, %v", got, err)
	}
}

func TestTransport(t *testing.T) {
	tr := Transport()
	if tr == nil || tr.Proxy == nil || tr.DialContext == nil {
		t.Fatal("Transport missing proxy or dialer")
	}
}
