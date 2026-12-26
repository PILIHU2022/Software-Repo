package baidu

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
)

// VideoQuality is one transcoded stream the netdisk offers of a video. The
// netdisk calls them M3U8_AUTO_<height>: it transcodes the source once and
// plays it in HLS, so a quality exists only when the source is at least
// that tall.
type VideoQuality struct {
	Type   string // netdisk stream type, e.g. "M3U8_AUTO_720"
	Label  string // Chinese label, e.g. "高清 720P"
	Height int    // the stream's height
}

// videoQualities are the streams the netdisk offers, best first, with the
// labels the web player shows. 1080 is for SVIP only, as its script
// replaces a non-VIP 1080 request with 720.
var videoQualities = []VideoQuality{
	{Type: "M3U8_AUTO_1080", Label: "超清 1080P", Height: 1080},
	{Type: "M3U8_AUTO_720", Label: "高清 720P", Height: 720},
	{Type: "M3U8_AUTO_480", Label: "流畅 480P", Height: 480},
	{Type: "M3U8_AUTO_360", Label: "省流 360P", Height: 360},
}

// errNoQuality is what the netdisk answers when it has no such stream for a
// video (a small source asked for 1080, say).
var errNoQuality = errors.New("网盘没有为这个视频提供该画质")

// VideoQualities asks the netdisk for the video's size and returns the
// qualities worth offering to a member of level vip (0/1/2). 480 and 360
// are always offered, as the web player does even when the source is
// smaller; 720 needs a source at least 720 tall, and 1080 both that and a
// VIP above 1. An unknown height yields 480 and 360 only, and the caller
// falls back to 原画 when even those do not play.
func (c *Client) VideoQualities(ctx context.Context, path string, vip int) ([]VideoQuality, error) {
	height, err := c.videoHeight(ctx, path)
	if err != nil {
		return nil, err
	}
	var out []VideoQuality
	for _, q := range videoQualities {
		switch q.Height {
		case 1080:
			if height >= 1080 && vip > 1 {
				out = append(out, q)
			}
		case 720:
			if height >= 720 {
				out = append(out, q)
			}
		default:
			out = append(out, q)
		}
	}
	return out, nil
}

// videoHeight asks /api/filemetas for the video's pixel height. The web
// player's own call takes the path in a JSON target array with dlink=1; a
// target by fs_id is not accepted (errno 2), which is why the path goes
// here rather than the listing's FsID.
func (c *Client) videoHeight(ctx context.Context, path string) (int, error) {
	ctx, cancel := timeout(ctx)
	defer cancel()
	target, err := json.Marshal([]string{path})
	if err != nil {
		return 0, err
	}
	var res struct {
		Info []struct {
			Height flexInt `json:"height"`
		} `json:"info"`
	}
	q := url.Values{
		"dlink":      {"1"},
		"target":     {string(target)},
		"clienttype": {"0"},
	}
	if err := c.getJSON(ctx, "读取视频信息", "/api/filemetas", q, &res); err != nil {
		return 0, err
	}
	if len(res.Info) == 0 {
		return 0, nil
	}
	return int(res.Info[0].Height), nil
}

// VideoPlaylist fetches the m3u8 of one quality. The playlist's segment
// URLs are absolute and signed, so a player reads them without the
// session's cookies; only this request needs them.
//
// The endpoint insists on the jsToken parameter being present even when it
// is empty: without it the answer is errno 31341. It may also answer 133
// with an adToken, which must be sent back encoded on a second request, so
// this retries once with the token and keeps it for the video's later
// qualities.
func (c *Client) VideoPlaylist(ctx context.Context, path, typ string, vip int) ([]byte, error) {
	if _, ok := videoQualityOf(typ); !ok {
		return nil, errNoQuality
	}
	sent := c.videoAdToken()
	data, err := c.videoPlaylistOnce(ctx, path, typ, vip, sent)
	var ae *APIError
	if !errors.As(err, &ae) || ae.Errno != 133 {
		return data, err
	}
	tok := adTokenOf(ae.body)
	if tok == "" || tok == sent {
		// Nothing new to retry with, or the token we sent is the one that
		// was just refused: drop it so the next call can ask afresh.
		c.setVideoAdToken("")
		return nil, err
	}
	c.setVideoAdToken(tok)
	data, err = c.videoPlaylistOnce(ctx, path, typ, vip, tok)
	if err != nil {
		// A token is usually good for one video's session; a failed retry
		// means it has expired.
		c.setVideoAdToken("")
	}
	return data, err
}

// videoPlaylistOnce asks /api/streaming once for a quality, adToken
// included when the client has one.
func (c *Client) videoPlaylistOnce(ctx context.Context, path, typ string, vip int, adToken string) ([]byte, error) {
	ctx, cancel := timeout(ctx)
	defer cancel()
	q := url.Values{
		"path":       {path},
		"app_id":     {"250528"},
		"clienttype": {"0"},
		"type":       {typ},
		"vip":        {strconv.Itoa(vip)},
		"isplayer":   {"1"},
		"check_blue": {"1"},
		// Present but empty: the endpoint answers errno 31341 without it.
		"jsToken": {""},
	}
	if adToken != "" {
		q.Set("adToken", adToken)
	}
	u := c.base + "/api/streaming?" + q.Encode()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", UserAgent)
	req.Header.Set("Referer", c.base+"/disk/home")
	resp, err := c.http.Do(req)
	if err != nil {
		return nil, fmt.Errorf("获取播放列表失败：%w", err)
	}
	defer resp.Body.Close()
	// A playlist of a feature film is a few kilobytes; anything past this
	// is an error page, not a playlist.
	data, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		return nil, fmt.Errorf("获取播放列表失败：%w", err)
	}
	// The endpoint sometimes answers with a BOM or stray whitespace before
	// the manifest, and a player rejects the playlist if that reaches it.
	body := bytes.TrimSpace(data)
	body = bytes.TrimSpace(bytes.TrimPrefix(body, []byte("\xef\xbb\xbf")))
	if bytes.HasPrefix(body, []byte("#EXTM3U")) {
		return body, nil
	}
	var pe struct {
		panError
		AdToken string `json:"adToken"`
	}
	if len(body) == 0 {
		return nil, fmt.Errorf("获取播放列表失败：服务器返回 %s", resp.Status)
	}
	if err := json.Unmarshal(body, &pe); err != nil {
		return nil, fmt.Errorf("获取播放列表失败：服务器返回 %s", resp.Status)
	}
	if pe.Errno == 0 && pe.ErrorCode != 0 {
		pe.Errno, pe.ShowMsg = pe.ErrorCode, pe.ErrorMsg
	}
	if pe.Errno != 0 {
		if pe.Errno == -6 || pe.Errno == -4 || pe.Errno == 111 {
			return nil, ErrNotLoggedIn
		}
		msg := pe.ShowMsg
		if msg == "" {
			msg = pe.ErrMsg
		}
		return nil, &APIError{Op: "获取播放列表", Errno: pe.Errno, Msg: msg, body: body}
	}
	// errno 0 without a manifest means the netdisk has no such stream,
	// which is what an unavailable quality looks like.
	return nil, errNoQuality
}

// videoQualityOf returns the quality of a stream type, if it is one the
// netdisk offers.
func videoQualityOf(typ string) (VideoQuality, bool) {
	for _, q := range videoQualities {
		if q.Type == typ {
			return q, true
		}
	}
	return VideoQuality{}, false
}

// adTokenOf reads the token a 133 answer carries, if any. It is top level
// in the netdisk's error envelope, beside errno and show_msg.
func adTokenOf(body []byte) string {
	var pe struct {
		AdToken string `json:"adToken"`
	}
	if json.Unmarshal(body, &pe) != nil {
		return ""
	}
	return pe.AdToken
}

// videoAdToken returns the cached ad token.
func (c *Client) videoAdToken() string {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.adToken
}

// setVideoAdToken caches, or with "", forgets, the ad token.
func (c *Client) setVideoAdToken(tok string) {
	c.mu.Lock()
	c.adToken = tok
	c.mu.Unlock()
}
