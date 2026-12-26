package fakepan

import (
	"crypto/md5"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"path"
	"strconv"
	"strings"
	"time"
)

// chunkedUpload is an upload of the real netdisk protocol — precreate, then
// a superfile2 part per block, then create to join them — not joined yet.
type chunkedUpload struct {
	path  string // where the client said the file goes
	size  int64  // the length the client declared
	parts map[int][]byte
}

// upload2Routes adds the real protocol's endpoints to mux, as Baidu's pan
// and pcs hosts answer them: precreate asks for an upload, locateupload
// names the server to send the parts to, superfile2 takes a part, and
// create (in ops.go) joins them.
func (s *Server) upload2Routes(mux *http.ServeMux) {
	mux.HandleFunc("/api/precreate", s.precreate)
	mux.HandleFunc("/rest/2.0/pcs/file", s.pcsFile)
	mux.HandleFunc("/rest/2.0/pcs/superfile2", s.superfile2)
}

// precreate answers the protocol's first call with an id to send parts to,
// always as an upload (return_type 1) and never as a rapid upload, so the
// client sends every part. The declared path and size are kept for create.
func (s *Server) precreate(w http.ResponseWriter, r *http.Request) {
	if err := r.ParseForm(); err != nil {
		writeErrno(w, -9, "bad form: "+err.Error())
		return
	}
	p := path.Clean("/" + r.FormValue("path"))
	size, _ := strconv.ParseInt(r.FormValue("size"), 10, 64)
	if p == "/" || p == "" {
		writeErrno(w, -9, "no path")
		return
	}
	id := newUploadID()
	s.mu.Lock()
	if s.chunked == nil {
		s.chunked = map[string]*chunkedUpload{}
	}
	s.chunked[id] = &chunkedUpload{path: p, size: size, parts: map[int][]byte{}}
	s.mu.Unlock()
	writeJSON(w, map[string]any{"errno": 0, "uploadid": id, "return_type": 1, "block_list": []string{}})
}

// pcsFile answers the pcs host's file method calls: locateupload names
// this fake netdisk, reached at the request's own host, as the server to
// send the parts to; restore and delete (with type=recycle) serve the
// recycle bin; mkdir, delete, move, copy, rename and search serve the
// file manager on the same tree as the web API.
func (s *Server) pcsFile(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodPost {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	switch r.URL.Query().Get("method") {
	case "locateupload":
		writeJSON(w, map[string]any{"errno": 0, "servers": []map[string]string{{"server": baseURL(r)}}})
	case "restore":
		s.pcsRecycleRestore(w, r)
	case "delete":
		if r.URL.Query().Get("type") == "recycle" {
			s.pcsRecycleClear(w, r)
		} else {
			s.pcsRemove(w, r)
		}
	case "mkdir":
		s.pcsMkdir(w, r)
	case "move", "rename":
		s.pcsCpMv(w, r, false)
	case "copy":
		s.pcsCpMv(w, r, true)
	case "search":
		s.pcsSearch(w, r)
	default:
		writePCSErr(w, 2, "unsupported method")
	}
}

// baseURL is this fake netdisk as the request reached it.
func baseURL(r *http.Request) string {
	scheme := "http"
	if r.TLS != nil {
		scheme = "https"
	}
	return scheme + "://" + r.Host
}

// superfile2 takes one part of an upload, from a multipart form's file
// field (the real client names it "file"; BaiduPCS-Go says "uploadedfile")
// or from the raw body, and answers the part's MD5.
func (s *Server) superfile2(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	id := q.Get("uploadid")
	seq, err := strconv.Atoi(q.Get("partseq"))
	if err != nil || seq < 0 {
		writeErrno(w, -9, "bad partseq")
		return
	}
	data, err := partData(r)
	if err != nil {
		writeErrno(w, -9, "no part: "+err.Error())
		return
	}
	sum := md5.Sum(data)
	md := hex.EncodeToString(sum[:])
	s.mu.Lock()
	up := s.chunked[id]
	if up == nil {
		s.mu.Unlock()
		writeErrno(w, -9, "unknown uploadid")
		return
	}
	up.parts[seq] = data
	s.mu.Unlock()
	writeJSON(w, map[string]any{"errno": 0, "md5": md, "request_id": newRequestID()})
}

// newRequestID makes a request id as the netdisk's responses carry one: a
// number small enough that a client reading it as a 32-bit int is fine.
func newRequestID() int64 { return time.Now().UnixNano() % 1_000_000_000 }

// partData reads a superfile2 request's part: the first multipart file
// field, or else the raw body.
func partData(r *http.Request) ([]byte, error) {
	if !strings.HasPrefix(r.Header.Get("Content-Type"), "multipart/form-data") {
		return io.ReadAll(r.Body)
	}
	mr, err := r.MultipartReader()
	if err != nil {
		return nil, err
	}
	for {
		p, err := mr.NextPart()
		if errors.Is(err, io.EOF) {
			return nil, errors.New(`no "file" field`)
		}
		if err != nil {
			return nil, err
		}
		if p.FormName() == "file" || p.FormName() == "uploadedfile" || p.FileName() != "" {
			data, err := io.ReadAll(p)
			p.Close()
			return data, err
		}
		p.Close()
	}
}

// joinUpload answers the protocol's last call: it joins an upload's parts by
// partseq into the file precreate named, checking the whole length and each
// part's MD5 against the block list the client gives, then drops the parts.
func (s *Server) joinUpload(w http.ResponseWriter, r *http.Request) {
	if err := r.ParseForm(); err != nil {
		writeErrno(w, -9, "bad form: "+err.Error())
		return
	}
	var blocks []string
	if raw := r.FormValue("block_list"); raw != "" {
		if err := json.Unmarshal([]byte(raw), &blocks); err != nil {
			writeErrno(w, -9, "bad block_list")
			return
		}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	id := r.FormValue("uploadid")
	up := s.chunked[id]
	if up == nil {
		writeErrno(w, -9, "unknown uploadid")
		return
	}
	p, size := up.path, up.size
	if raw := r.FormValue("path"); raw != "" {
		p = path.Clean("/" + raw)
	}
	if raw := r.FormValue("size"); raw != "" {
		n, err := strconv.ParseInt(raw, 10, 64)
		if err != nil {
			writeErrno(w, -9, "bad size")
			return
		}
		size = n
	}
	if up.size != size {
		writeErrno(w, -9, "size does not match the precreate")
		return
	}
	if size > 0 && len(blocks) == 0 {
		writeErrno(w, -9, "block_list missing")
		return
	}
	whole := []byte{}
	for i, want := range blocks {
		part, ok := up.parts[i]
		if !ok {
			writeErrno(w, -9, fmt.Sprintf("part %d missing", i))
			return
		}
		sum := md5.Sum(part)
		if !strings.EqualFold(hex.EncodeToString(sum[:]), want) {
			writeErrno(w, -9, fmt.Sprintf("part %d md5 mismatch", i))
			return
		}
		whole = append(whole, part...)
	}
	if int64(len(whole)) != size {
		writeErrno(w, -9, fmt.Sprintf("joined %d bytes, want %d", len(whole), size))
		return
	}
	delete(s.chunked, id)
	n := s.add(Node{Path: p, Data: whole, Category: categoryOf(p)})
	writeJSON(w, map[string]any{"errno": 0, "fs_id": n.FsID, "path": n.Path, "size": n.Size})
}

// categoryOf guesses a file's netdisk category from its name, as the fake
// netdisk's uploads do.
func categoryOf(p string) int {
	if strings.HasSuffix(p, ".png") || strings.HasSuffix(p, ".jpg") {
		return 3
	}
	return 6
}

// newUploadID makes an opaque id for an upload.
func newUploadID() string {
	var b [12]byte
	rand.Read(b[:]) // crypto/rand does not fail on the systems this runs on
	return hex.EncodeToString(b[:])
}

// writeErrno answers an error as the netdisk does: a nonzero errno, with a
// message for whoever reads it, never an HTTP error.
func writeErrno(w http.ResponseWriter, errno int, msg string) {
	writeJSON(w, map[string]any{"errno": errno, "error_msg": msg})
}
