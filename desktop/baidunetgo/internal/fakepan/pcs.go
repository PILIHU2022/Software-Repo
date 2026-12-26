package fakepan

import (
	"encoding/json"
	"errors"
	"net/http"
	"path"
	"slices"
	"strings"
)

// writePCSErr answers a PCS call with the error envelope the library reads.
func writePCSErr(w http.ResponseWriter, code int, msg string) {
	writeJSON(w, map[string]any{"error_code": code, "error_msg": msg})
}

// pcsParam decodes the "param" field of a PCS batch file call, the
// multipart form field baidupcs sends.
func pcsParam(r *http.Request, v any) error {
	raw := r.FormValue("param")
	if raw == "" {
		return errors.New("param missing")
	}
	return json.Unmarshal([]byte(raw), v)
}

// pcsMkdir answers file?method=mkdir.
func (s *Server) pcsMkdir(w http.ResponseWriter, r *http.Request) {
	p := path.Clean("/" + r.URL.Query().Get("path"))
	if p == "/" {
		writePCSErr(w, 2, "no path")
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.nodes[p] != nil {
		writePCSErr(w, 31061, "file already exists")
		return
	}
	if s.nodes[path.Dir(p)] == nil {
		writePCSErr(w, 31066, "parent does not exist")
		return
	}
	n := s.add(Node{Path: p, IsDir: true})
	writeJSON(w, map[string]any{
		"error_code": 0, "fs_id": n.FsID, "path": n.Path,
		"isdir": 1, "ctime": n.Mtime, "mtime": n.Mtime,
	})
}

// pcsRemove answers file?method=delete. The paths go to the recycle bin,
// as the real call does.
func (s *Server) pcsRemove(w http.ResponseWriter, r *http.Request) {
	var param struct {
		List []struct {
			Path string `json:"path"`
		} `json:"list"`
	}
	if err := pcsParam(r, &param); err != nil {
		writePCSErr(w, 2, err.Error())
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, it := range param.List {
		if !s.trashNode(path.Clean("/" + it.Path)) {
			writePCSErr(w, 31066, "file does not exist")
			return
		}
	}
	writeJSON(w, map[string]any{"error_code": 0})
}

// pcsCpMv answers file?method=move, rename and copy: a batch of from/to
// pairs, copied when cp is true and moved otherwise.
func (s *Server) pcsCpMv(w http.ResponseWriter, r *http.Request, cp bool) {
	var param struct {
		List []struct {
			From string `json:"from"`
			To   string `json:"to"`
		} `json:"list"`
	}
	if err := pcsParam(r, &param); err != nil {
		writePCSErr(w, 2, err.Error())
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	done := make([]map[string]string, 0, len(param.List))
	for _, it := range param.List {
		from, to := path.Clean("/"+it.From), path.Clean("/"+it.To)
		if !s.moveNode(from, to, cp) {
			writePCSErr(w, 12, "file operation failed")
			return
		}
		done = append(done, map[string]string{"from": from, "to": to})
	}
	writeJSON(w, map[string]any{"error_code": 0, "extra": map[string]any{"list": done}})
}

// pcsSearch answers file?method=search: one list of files under path whose
// names contain wd, recursive when re=1. PCS search does not return
// directories and has no page fields.
func (s *Server) pcsSearch(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	dir := path.Clean("/" + q.Get("path"))
	wd := strings.ToLower(q.Get("wd"))
	recursive := q.Get("re") == "1"
	s.mu.Lock()
	defer s.mu.Unlock()
	var found []string
	for p, n := range s.nodes {
		if p == "/" || n.IsDir {
			continue
		}
		if recursive {
			if !strings.HasPrefix(p, strings.TrimSuffix(dir, "/")+"/") {
				continue
			}
		} else if path.Dir(p) != dir {
			continue
		}
		if strings.Contains(strings.ToLower(path.Base(p)), wd) {
			found = append(found, p)
		}
	}
	slices.Sort(found)
	list := make([]map[string]any, 0, len(found))
	for _, p := range found {
		list = append(list, s.pcsEntry(s.nodes[p]))
	}
	writeJSON(w, map[string]any{"error_code": 0, "list": list, "request_id": 1})
}

// pcsEntry is a file as the PCS file calls report it: ctime/mtime rather
// than the web listing's server_ctime/server_mtime, a scrambled md5 and
// its block list, and no category or thumbnail fields.
func (s *Server) pcsEntry(n *Node) map[string]any {
	e := map[string]any{
		"fs_id": n.FsID, "path": n.Path, "server_filename": path.Base(n.Path),
		"size": n.Size, "isdir": b2i(n.IsDir), "ctime": n.Mtime, "mtime": n.Mtime,
	}
	if sum := n.md5Of(); sum != "" {
		e["md5"] = scramble(sum)
		e["block_list"] = []string{sum}
	}
	return e
}

// pcsQuota answers quota?method=info with the same space the web quota
// call reports.
func (s *Server) pcsQuota(w http.ResponseWriter, r *http.Request) {
	if r.URL.Query().Get("method") != "info" {
		writePCSErr(w, 2, "unsupported method")
		return
	}
	writeJSON(w, map[string]any{"quota": quotaTotal, "used": quotaUsed, "request_id": 1})
}
