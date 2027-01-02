#!/usr/bin/env bash
# 把 Go 核心编译成 Windows 桌面的共享库（bngcore.dll），放在 Flutter 可执行文
# 件（baidunetgo.exe）旁边，由 dart:ffi 在同一个进程里加载。
#
# 用法：tools/build-bngcore-windows.sh [输出目录]（默认 <repo>/build）
#
# 产物为 <输出目录>/bngcore.dll（amd64）。在 Windows 上直接用本机的 Go + gcc
# （mingw-w64）编译；在 Linux 上自动交叉编译（需要 x86_64-w64-mingw32-gcc）。
#
# 环境：
#   CC / BNG_WINDOWS_CC   C 编译器。非 Windows 主机默认 x86_64-w64-mingw32-gcc；
#                         Windows 上默认沿用 Go 的 gcc 探测，可显式指定。
#   BNG_UPDATE_FEED_URL   可选：用 -ldflags -X 内置默认更新 feed。
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT/build}"
mkdir -p "$OUT"
cd "$ROOT"

host_os="$(uname -s 2>/dev/null || echo unknown)"
on_windows=0
case "$host_os" in
    MINGW*|MSYS*|CYGWIN*|*[Ww]indows*) on_windows=1 ;;
esac

if [[ -z "${CC:-}" && -n "${BNG_WINDOWS_CC:-}" ]]; then
    export CC="$BNG_WINDOWS_CC"
fi
if (( ! on_windows )) && [[ -z "${CC:-}" ]]; then
    export CC="x86_64-w64-mingw32-gcc"
fi
if [[ -n "${CC:-}" ]] && ! command -v "$CC" >/dev/null 2>&1; then
    echo "ERROR: C compiler '$CC' not found: cross-compiling bngcore.dll on $host_os needs mingw-w64 gcc (install gcc-mingw-w64-x86-64 or set CC/BNG_WINDOWS_CC), or build on Windows with the native toolchain" >&2
    exit 1
fi

# 桌面 Windows 发布只覆盖 amd64；显式指定目标，避免继承宿主上的 GOOS/GOARCH。
export GOOS=windows
export GOARCH=amd64

LDFLAGS="-s -w"
if [[ -n "${BNG_UPDATE_FEED_URL:-}" ]]; then
    LDFLAGS="$LDFLAGS -X github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/updates.defaultFeed=$BNG_UPDATE_FEED_URL"
fi
CGO_ENABLED=1 go build -p=12 -buildmode=c-shared -trimpath -ldflags "$LDFLAGS" \
    -o "$OUT/bngcore.dll" ./cmd/bngcorelib
if [[ -n "${BNG_UPDATE_FEED_URL:-}" ]] \
    && ! grep -qaF -- "$BNG_UPDATE_FEED_URL" "$OUT/bngcore.dll"; then
    echo "ERROR: the update feed '$BNG_UPDATE_FEED_URL' is not linked into $OUT/bngcore.dll: -X ignores an unknown symbol silently, so update the -X path if internal/updates moved" >&2
    exit 1
fi

# mingw-w64 的 posix 线程模型会让 cgo 生成的 DLL 依赖 libgcc_s_seh-1.dll、
# libwinpthread-1.dll 等运行库。把编译器目录里确实被引用的运行库复制到输出目
# 录，打包时随 bngcore.dll 一起进入便携包，避免在没装 MinGW 的 Windows 机器
# 上启动报缺 DLL。系统 DLL（KERNEL32.dll 等）不在编译器目录里，自然不会复制。
if (( on_windows )) && command -v objdump >/dev/null 2>&1; then
    cc_path="$(command -v "${CC:-gcc}" 2>/dev/null || true)"
    if [[ -n "$cc_path" ]]; then
        cc_dir="$(cd "$(dirname "$cc_path")" && pwd)"
        while IFS= read -r dep; do
            [[ -n "$dep" && -f "$cc_dir/$dep" && ! -f "$OUT/$dep" ]] || continue
            cp "$cc_dir/$dep" "$OUT/$dep"
            echo "==> bundled MinGW runtime $dep beside bngcore.dll"
        done < <(objdump -p "$OUT/bngcore.dll" | tr -d '\r' \
            | sed -nE 's/^[[:space:]]*DLL Name: (.*)$/\1/p')
    fi
fi
ls -lh "$OUT/bngcore.dll"
