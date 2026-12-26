package tune

import "regexp"

var (
	// urlPattern matches a URL with its scheme and signed query string, as
	// an error from the netdisk or the HTTP client can carry it.
	urlPattern = regexp.MustCompile(`(?i)https?://[^\s"'<>]+`)
	// hostPattern matches a netdisk host written without a scheme.
	hostPattern = regexp.MustCompile(`(?i)(?:[a-z0-9-]+\.)*(?:baidu|baidupcs)\.com[^\s"'<>]*`)
	// secretPattern catches a query parameter left behind when a URL was cut
	// short before its scheme, or an error body quoting one parameter.
	secretPattern = regexp.MustCompile(`(?i)\b(?:sign|token|access_token|bduss|stoken)=[^\s&"'<>]*`)
)

// RedactURLs replaces netdisk addresses, with the sign and token query
// strings they carry, with 网盘: a low-level HTTP failure sometimes carries
// the signed download address in its message, and that must not reach a tune
// status, a notice or settings.json. Everything else stays, so a refusal
// still reads "下载被拒绝 (403)，链接可能已过期". The Android card's
// redactNetdiskAddresses strips the same addresses before display.
func RedactURLs(msg string) string {
	if msg == "" {
		return msg
	}
	msg = urlPattern.ReplaceAllString(msg, "网盘")
	msg = hostPattern.ReplaceAllString(msg, "网盘")
	return secretPattern.ReplaceAllString(msg, "网盘")
}

// RedactResult returns a copy of r whose error texts carry no netdisk
// address: every sample's Err and UploadErr. r is not modified, and nil
// stays nil.
func RedactResult(r *Result) *Result {
	if r == nil {
		return nil
	}
	out := *r
	out.Hosts = redactSamples(r.Hosts)
	out.Threads = redactSamples(r.Threads)
	out.Blocks = redactSamples(r.Blocks)
	out.Files = redactSamples(r.Files)
	out.Upload = redactSamples(r.Upload)
	out.UploadErr = RedactURLs(r.UploadErr)
	return &out
}

// redactSamples copies samples with their error text redacted.
func redactSamples(in []Sample) []Sample {
	if in == nil {
		return nil
	}
	out := make([]Sample, len(in))
	for i, s := range in {
		s.Err = RedactURLs(s.Err)
		out[i] = s
	}
	return out
}

// redactError keeps err's chain so errors.Is and errors.As still work, while
// its message carries no netdisk address. nil stays nil, and an unchanged
// message is returned as is.
func redactError(err error) error {
	if err == nil {
		return nil
	}
	msg := RedactURLs(err.Error())
	if msg == err.Error() {
		return err
	}
	return &redactedError{err: err, msg: msg}
}

type redactedError struct {
	err error
	msg string
}

func (e *redactedError) Error() string { return e.msg }
func (e *redactedError) Unwrap() error { return e.err }
