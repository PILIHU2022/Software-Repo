package baidu

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"

	"github.com/qjfoidnh/BaiduPCS-Go/baidupcs/pcserror"
)

// callPCS runs a call of the library, which takes no context, in a
// goroutine and waits for it or for ctx. The result channel is buffered so
// the goroutine never blocks on it after the caller has stopped waiting;
// the library's own client timeout bounds how long it can run.
func callPCS[T any](ctx context.Context, op string, f func() (T, pcserror.Error)) (T, error) {
	type result struct {
		value T
		err   error
	}
	done := make(chan result, 1)
	go func() {
		value, err := f()
		done <- result{value: value, err: pcsError(op, err)}
	}()
	select {
	case r := <-done:
		return r.value, r.err
	case <-ctx.Done():
		var zero T
		return zero, fmt.Errorf("%s失败：%w", op, ctx.Err())
	}
}

// pcsDo runs a library call that has no result.
func pcsDo(ctx context.Context, op string, f func() pcserror.Error) error {
	_, err := callPCS(ctx, op, func() (struct{}, pcserror.Error) {
		return struct{}{}, f()
	})
	return err
}

// readPCS runs a library call that prepares a response and reads its body
// before returning, closing it in the goroutine so a caller that stopped
// waiting cannot leave it open.
func readPCS(ctx context.Context, op string, f func() (io.ReadCloser, pcserror.Error)) ([]byte, error) {
	return callPCS(ctx, op, func() ([]byte, pcserror.Error) {
		body, err := f()
		if err != nil {
			return nil, err
		}
		defer body.Close()
		data, readErr := io.ReadAll(io.LimitReader(body, 32<<20))
		if readErr != nil {
			e := pcserror.NewPCSErrorInfo(op)
			e.SetNetError(readErr)
			return nil, e
		}
		return data, nil
	})
}

// panErr turns the errno of a pan API response into an error: a login
// error becomes ErrNotLoggedIn, any other an *APIError carrying the
// message the response gave.
func panErr(op string, pe panError) error {
	if pe.Errno == 0 && pe.ErrorCode != 0 {
		pe.Errno, pe.ShowMsg = pe.ErrorCode, pe.ErrorMsg
	}
	if pe.Errno == 0 {
		return nil
	}
	switch pe.Errno {
	case -6, -4, 111, 31045:
		return ErrNotLoggedIn
	}
	msg := pe.ShowMsg
	if msg == "" {
		msg = pe.ErrMsg
	}
	return &APIError{Op: op, Errno: pe.Errno, Msg: msg}
}

// pcsError turns the library's error into this package's: a login error
// becomes ErrNotLoggedIn, a remote error an *APIError keeping the errno
// and message, and anything else the underlying error.
func pcsError(op string, err pcserror.Error) error {
	if err == nil {
		return nil
	}
	code := err.GetRemoteErrCode()
	if err.GetErrType() == pcserror.ErrTypeRemoteError || code != 0 {
		if code != 0 {
			switch code {
			case -6, -4, 111, 31045:
				return ErrNotLoggedIn
			}
			return &APIError{Op: op, Errno: code, Msg: err.GetRemoteErrMsg()}
		}
	}
	if e := err.GetError(); e != nil {
		return e
	}
	return errors.New(err.Error())
}

// hostRewrite sends the library's requests for the real netdisk hosts to a
// fake one. The client's jar has already put the cookies of the original
// host on the request by the time the transport sees it.
type hostRewrite struct {
	base *url.URL
	next http.RoundTripper
}

func (h *hostRewrite) RoundTrip(req *http.Request) (*http.Response, error) {
	switch req.URL.Host {
	case "pan.baidu.com", "pcs.baidu.com":
		r := req.Clone(req.Context())
		r.URL.Scheme = h.base.Scheme
		r.URL.Host = h.base.Host
		r.Host = h.base.Host
		return h.next.RoundTrip(r)
	}
	return h.next.RoundTrip(req)
}
