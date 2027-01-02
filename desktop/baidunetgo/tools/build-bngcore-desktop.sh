#!/usr/bin/env bash
# 把 Go 核心编译成桌面的共享库（libbngcore.so），放在 Flutter 可执行文件旁边，
# 由 dart:ffi 在同一个进程里加载。
# 环境 BNG_UPDATE_FEED_URL 可选：用 -ldflags -X 内置默认更新 feed。
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT/build}"
mkdir -p "$OUT"
cd "$ROOT"
LDFLAGS="-s -w"
if [[ -n "${BNG_UPDATE_FEED_URL:-}" ]]; then
    LDFLAGS="$LDFLAGS -X github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/updates.defaultFeed=$BNG_UPDATE_FEED_URL"
fi
CGO_ENABLED=1 go build -p=12 -buildmode=c-shared -trimpath -ldflags "$LDFLAGS" \
    -o "$OUT/libbngcore.so" ./cmd/bngcorelib
if [[ -n "${BNG_UPDATE_FEED_URL:-}" ]] \
    && ! grep -qaF -- "$BNG_UPDATE_FEED_URL" "$OUT/libbngcore.so"; then
    echo "ERROR: the update feed '$BNG_UPDATE_FEED_URL' is not linked into $OUT/libbngcore.so: -X ignores an unknown symbol silently, so update the -X path if internal/updates moved" >&2
    exit 1
fi
ls -lh "$OUT/libbngcore.so"
