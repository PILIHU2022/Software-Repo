package updates

import (
	"archive/tar"
	"archive/zip"
	"compress/gzip"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"strings"
)

// CanInstall reports whether this build may put a downloaded package over
// the running app: only Linux, where an app unpacked into the user's home is
// a plain file the user can write over, and never Windows or macOS, where
// the program or bundle is replaced by its installer, not underneath itself.
func CanInstall() bool { return canInstallOn(runtime.GOOS) }

// canInstallOn is CanInstall for any GOOS, so a test can ask about the
// platforms the one it runs on is not.
func canInstallOn(goos string) bool { return goos == "linux" }

// Install replaces the running app with the package at archivePath and
// reports the binary it wrote. os.Executable may name a launcher's symbolic
// link (a command in ~/.local/bin beside the app's own folder), and a link
// must not be overwritten with a binary, so the real file is found first.
func Install(archivePath string) (string, error) {
	if !CanInstall() {
		return "", errors.New("这个系统不支持在应用内安装更新，请手动安装下载的包")
	}
	exe, err := os.Executable()
	if err != nil {
		return "", fmt.Errorf("无法找到正在运行的程序：%v", err)
	}
	if real, err := filepath.EvalSymlinks(exe); err == nil {
		exe = real
	}
	return installTo(archivePath, exe)
}

// installTo installs the package over exe and returns exe. It is apart from
// Install so that a test can point it at a folder of its own instead of the
// running program.
func installTo(archivePath, exe string) (string, error) {
	if runtime.GOOS == "windows" {
		// Windows locks a running executable against being written or
		// renamed over, so an app cannot replace itself while it runs.
		return "", errors.New("正在运行的程序无法被替换：请退出应用后手动安装下载的包")
	}
	pkg, err := openPackage(archivePath)
	if err != nil {
		return "", err
	}
	defer pkg.close()
	name, err := pickBinary(pkg.entries, filepath.Base(exe))
	if err != nil {
		return "", err
	}

	dir := filepath.Dir(exe)
	// The package is written beside the running binary and then renamed over
	// it, so a half-written file never stands for the app. Making that file is
	// also the check that the folder is writable: a package installed by
	// pacman lives in /opt, which only root may write.
	tmp, err := os.CreateTemp(dir, "."+filepath.Base(exe)+".install-*")
	if err != nil {
		return "", fmt.Errorf("程序位于 %s，当前用户不能写入（可能由 pacman 或系统包管理器安装）：请用包管理器更新，或手动安装下载的包", dir)
	}
	installed := false
	defer func() {
		if installed {
			return
		}
		tmp.Close()
		os.Remove(tmp.Name()) // a failed install leaves nothing behind
	}()
	if err := pkg.read(name, tmp); err != nil {
		return "", err
	}
	if err := tmp.Sync(); err != nil {
		return "", fmt.Errorf("无法写入 %s：%v", exe, err)
	}
	if err := tmp.Close(); err != nil {
		return "", fmt.Errorf("无法写入 %s：%v", exe, err)
	}
	if err := os.Chmod(tmp.Name(), 0o755); err != nil {
		return "", fmt.Errorf("无法设置 %s 的权限：%v", exe, err)
	}
	// A Flutter bundle archive also carries lib/ and data/ beside its
	// executable. Update those before the executable itself, each by writing
	// a temporary file and renaming it over the target: renaming a mapped
	// shared library never disturbs the running process, which keeps the old
	// inode until it exits.
	if err := installBundleSiblings(pkg, name, dir); err != nil {
		return "", err
	}
	// The file being replaced is kept beside it, so a package that turns out
	// wrong can be undone by hand; failing to keep it does not stop the
	// install, which is already the newer version either way.
	copyOld(exe)
	if err := os.Rename(tmp.Name(), exe); err != nil {
		return "", fmt.Errorf("无法替换 %s：%v", exe, err)
	}
	installed = true
	return exe, nil
}

// installBundleSiblings writes lib/ and data/ entries that sit next to the
// package's binary (relative to the binary's own folder in the archive, so
// both "bundle/lib/..." and "lib/..." layouts work) into targetDir. Each
// file is written to a temporary file in its destination directory and
// atomically renamed, never truncating a file mmap'ed by the running app.
func installBundleSiblings(pkg *packageReader, binName, targetDir string) error {
	binDir := filepath.Clean(filepath.Dir(filepath.FromSlash(binName)))
	for _, e := range pkg.entries {
		rel := filepath.Clean(filepath.FromSlash(e.name))
		relToBin, err := filepath.Rel(binDir, rel)
		if err != nil ||
			relToBin == "." || relToBin == ".." ||
			strings.HasPrefix(relToBin, ".."+string(filepath.Separator)) ||
			filepath.IsAbs(relToBin) {
			continue
		}
		first := strings.Split(filepath.ToSlash(relToBin), "/")[0]
		if first != "lib" && first != "data" {
			continue
		}
		dst := filepath.Join(targetDir, relToBin)
		if filepath.Clean(dst) == filepath.Clean(filepath.Join(targetDir, filepath.Base(binName))) {
			continue
		}
		if err := writeBundleEntry(pkg, e.name, dst); err != nil {
			return err
		}
	}
	return nil
}

func writeBundleEntry(pkg *packageReader, name, dst string) error {
	if err := os.MkdirAll(filepath.Dir(dst), 0o755); err != nil {
		return fmt.Errorf("无法创建更新目录 %s：%v", filepath.Dir(dst), err)
	}
	t, err := os.CreateTemp(filepath.Dir(dst), ".bng-part-*")
	if err != nil {
		return fmt.Errorf("无法写入更新文件 %s：%v", dst, err)
	}
	tmpName := t.Name()
	defer func() {
		t.Close()
		os.Remove(tmpName)
	}()
	if err := pkg.read(name, t); err != nil {
		return err
	}
	if err := t.Sync(); err != nil {
		return fmt.Errorf("无法写入 %s：%v", dst, err)
	}
	if err := t.Close(); err != nil {
		return fmt.Errorf("无法写入 %s：%v", dst, err)
	}
	if err := os.Chmod(tmpName, 0o755); err != nil {
		return fmt.Errorf("无法设置 %s 的权限：%v", dst, err)
	}
	if err := os.Rename(tmpName, dst); err != nil {
		return fmt.Errorf("无法替换 %s：%v", dst, err)
	}
	return nil
}

// copyOld writes the binary at exe to exe.old, best effort.
func copyOld(exe string) {
	src, err := os.Open(exe)
	if err != nil {
		return
	}
	defer src.Close()
	dst, err := os.OpenFile(exe+".old", os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o755)
	if err != nil {
		return
	}
	if _, err := io.Copy(dst, src); err != nil {
		dst.Close()
		os.Remove(exe + ".old")
		return
	}
	dst.Close()
}

// packageEntry is one regular file of a package, looked up before anything is
// extracted.
type packageEntry struct {
	name string
	size int64
}

// packageReader is a package opened for reading: the regular files it holds,
// and a way to read one of them out.
type packageReader struct {
	entries []packageEntry
	read    func(name string, w io.Writer) error
	close   func()
}

// openPackage opens a package by its extension: the Linux feed serves a
// .tar.gz, while a .zip (Windows' package) may reach this code when the user
// downloaded it by hand on Linux.
func openPackage(path string) (*packageReader, error) {
	lower := strings.ToLower(path)
	switch {
	case strings.HasSuffix(lower, ".tar.gz"), strings.HasSuffix(lower, ".tgz"):
		return openTarGz(path)
	case strings.HasSuffix(lower, ".zip"):
		return openZip(path)
	}
	return nil, fmt.Errorf("不支持的安装包 %s：这个包需要手动安装", filepath.Base(path))
}

// openTarGz opens a gzipped tar package. gzip cannot seek, so the archive is
// read once to list its files and opened again to extract the chosen one,
// which keeps a large package out of memory.
func openTarGz(path string) (*packageReader, error) {
	list, err := tarGzEntries(path)
	if err != nil {
		return nil, err
	}
	read := func(name string, w io.Writer) error {
		f, err := os.Open(path)
		if err != nil {
			return fmt.Errorf("无法读取安装包：%v", err)
		}
		defer f.Close()
		gz, err := gzip.NewReader(f)
		if err != nil {
			return fmt.Errorf("无法解压安装包：%v", err)
		}
		defer gz.Close()
		tr := tar.NewReader(gz)
		for {
			hdr, err := tr.Next()
			if errors.Is(err, io.EOF) {
				break
			}
			if err != nil {
				return fmt.Errorf("无法解压安装包：%v", err)
			}
			if hdr.Name != name || !hdr.FileInfo().Mode().IsRegular() {
				continue
			}
			if _, err := io.Copy(w, tr); err != nil {
				return fmt.Errorf("无法解压安装包：%v", err)
			}
			return nil
		}
		return fmt.Errorf("安装包里没有 %s", name)
	}
	return &packageReader{entries: list, read: read, close: func() {}}, nil
}

// tarGzEntries lists a gzipped tar package's regular files.
func tarGzEntries(path string) ([]packageEntry, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, fmt.Errorf("无法读取安装包：%v", err)
	}
	defer f.Close()
	gz, err := gzip.NewReader(f)
	if err != nil {
		return nil, fmt.Errorf("无法解压安装包：%v", err)
	}
	defer gz.Close()
	tr := tar.NewReader(gz)
	var out []packageEntry
	for {
		hdr, err := tr.Next()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return nil, fmt.Errorf("无法解压安装包：%v", err)
		}
		if !hdr.FileInfo().Mode().IsRegular() {
			continue
		}
		out = append(out, packageEntry{name: hdr.Name, size: hdr.Size})
	}
	return out, nil
}

// openZip opens a zip package, which stays open for the extraction: a zip's
// index lets it seek to the file picked.
func openZip(path string) (*packageReader, error) {
	rc, err := zip.OpenReader(path)
	if err != nil {
		return nil, fmt.Errorf("无法解压安装包：%v", err)
	}
	var list []packageEntry
	for _, f := range rc.File {
		if !f.FileInfo().Mode().IsRegular() {
			continue
		}
		list = append(list, packageEntry{name: f.Name, size: int64(f.UncompressedSize64)})
	}
	read := func(name string, w io.Writer) error {
		for _, f := range rc.File {
			if f.Name != name {
				continue
			}
			r, err := f.Open()
			if err != nil {
				return fmt.Errorf("无法解压安装包：%v", err)
			}
			defer r.Close()
			if _, err := io.Copy(w, r); err != nil {
				return fmt.Errorf("无法解压安装包：%v", err)
			}
			return nil
		}
		return fmt.Errorf("安装包里没有 %s", name)
	}
	return &packageReader{entries: list, read: read, close: func() { rc.Close() }}, nil
}

// pickBinary finds the package's copy of the app's binary by its name within
// the package, the shallowest when several match (a package may hold the
// app's folder and a copy of it elsewhere), and skips empty files, which are
// no binary at all.
func pickBinary(entries []packageEntry, want string) (string, error) {
	best, bestDepth := "", -1
	for _, e := range entries {
		if filepath.Base(e.name) != want || e.size == 0 {
			continue
		}
		depth := strings.Count(strings.Trim(e.name, "/"), "/")
		if bestDepth < 0 || depth < bestDepth {
			best, bestDepth = e.name, depth
		}
	}
	if best == "" {
		return "", fmt.Errorf("下载的包里没有 %s：请手动安装这个包", want)
	}
	return best, nil
}
