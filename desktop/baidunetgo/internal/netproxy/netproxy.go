// Package netproxy resolves HTTP(S) proxy settings for the Go core's HTTP
// clients without depending on a desktop UI toolkit.
package netproxy

import (
	"net"
	"net/http"
	"net/url"
	"os"
	"strings"
	"time"
)

// Proxy is an http.Transport.Proxy callback. It honours BAIDUNETGO_PROXY first
// (an explicit proxy for BaiduNetGo), then the standard HTTPS_PROXY / HTTP_PROXY
// and NO_PROXY environment variables, matching per request so tests and runtime
// environment changes never see a stale cached proxy.
func Proxy(req *http.Request) (*url.URL, error) {
	return proxyFor(req, os.Getenv)
}

// Transport returns a fresh HTTP transport using Proxy.
func Transport() *http.Transport {
	d := &net.Dialer{Timeout: 15 * time.Second, KeepAlive: 30 * time.Second}
	return &http.Transport{
		Proxy:                 Proxy,
		DialContext:           d.DialContext,
		ForceAttemptHTTP2:     true,
		TLSHandshakeTimeout:   15 * time.Second,
		ResponseHeaderTimeout: 45 * time.Second,
		ExpectContinueTimeout: time.Second,
		IdleConnTimeout:       90 * time.Second,
		MaxIdleConns:          100,
		MaxIdleConnsPerHost:   32,
	}
}

func proxyFor(req *http.Request, getenv func(string) string) (*url.URL, error) {
	if req == nil || req.URL == nil {
		return nil, nil
	}
	u := req.URL
	host := u.Hostname()
	if host == "" || strings.EqualFold(host, "localhost") {
		return nil, nil
	}
	if noProxy := firstEnv(getenv, "NO_PROXY", "no_proxy"); matchNoProxy(noProxy, host, u.Port()) {
		return nil, nil
	}
	if explicit := strings.TrimSpace(getenv("BAIDUNETGO_PROXY")); explicit != "" {
		return parseProxyURL(explicit)
	}
	var raw string
	switch strings.ToLower(u.Scheme) {
	case "https":
		raw = firstEnv(getenv, "HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy")
	default:
		raw = firstEnv(getenv, "HTTP_PROXY", "http_proxy")
	}
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return nil, nil
	}
	return parseProxyURL(raw)
}

func firstEnv(getenv func(string) string, keys ...string) string {
	for _, k := range keys {
		if v := strings.TrimSpace(getenv(k)); v != "" {
			return v
		}
	}
	return ""
}

func parseProxyURL(raw string) (*url.URL, error) {
	if strings.Contains(raw, "://") {
		return url.Parse(raw)
	}
	return url.Parse("http://" + raw)
}

func matchNoProxy(list, host, port string) bool {
	host = strings.ToLower(strings.TrimSuffix(host, "."))
	for _, item := range strings.Split(list, ",") {
		item = strings.ToLower(strings.TrimSpace(item))
		if item == "" {
			continue
		}
		if item == "*" {
			return true
		}
		if h, p, err := net.SplitHostPort(item); err == nil {
			if port != p {
				continue
			}
			item = h
		}
		item = strings.TrimPrefix(strings.TrimSuffix(item, "."), ".")
		if host == item || strings.HasSuffix(host, "."+item) {
			return true
		}
	}
	return false
}
