#!/usr/bin/env bash
#
# Static regression check that BaiduNetGo's MyGo desktop UI and dependencies
# stay removed now that both Linux and Windows desktop clients render with
# Flutter.
#
# Usage: scripts/test-baidunetgo-demygo.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$ROOT/desktop/baidunetgo"
cases=0
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { cases=$((cases + 1)); echo "ok ${cases}: $*"; }

[[ ! -e "$WORK/mygo.json" ]] || fail "mygo.json still exists"
[[ ! -d "$WORK/app" ]] || fail "MyGo app/ directory still exists"
[[ ! -d "$WORK/tools/release" ]] || fail "MyGo tools/release still exists"
[[ ! -d "$WORK/internal/fontconfig" ]] || fail "MyGo-only internal/fontconfig still exists"
[[ ! -f "$ROOT/scripts/build-baidunetgo-mygo.sh" ]] || fail "build-baidunetgo-mygo.sh still exists"
if compgen -G "$WORK/*.go" >/dev/null; then
    fail "unexpected root-level Go files (old MyGo entry still present)"
fi
ok "MyGo entry files, app/, tools/release, fontconfig and build script are removed"

if grep -q 'egoist/mygo' "$WORK/go.mod"; then
    fail "go.mod still references egoist/mygo"
fi
if grep -q 'egoist/mygo' "$WORK/go.sum"; then
    fail "go.sum still references egoist/mygo"
fi
ok "go.mod and go.sum have no egoist/mygo entry"

if grep -rn --include='*.go' 'github.com/egoist/mygo' "$WORK/internal" "$WORK/cmd"; then
    fail "internal/ or cmd/ still imports github.com/egoist/mygo"
fi
ok "Go core (internal/ and cmd/) does not import MyGo"

[[ -f "$WORK/flutter/windows/runner/main.cpp" ]] || fail "Flutter Windows runner main.cpp missing"
[[ -f "$WORK/flutter/windows/runner/CMakeLists.txt" ]] || fail "Flutter Windows runner CMakeLists.txt missing"
[[ -f "$WORK/flutter/windows/CMakeLists.txt" ]] || fail "Flutter windows/CMakeLists.txt missing"
grep -q 'bngcore.dll' "$WORK/flutter/windows/CMakeLists.txt" \
    || fail "Windows CMakeLists.txt does not install bngcore.dll"
ok "Flutter Windows runner is present and bundles bngcore.dll"

[[ -f "$WORK/tools/build-bngcore-windows.sh" ]] || fail "tools/build-bngcore-windows.sh missing"
grep -q -- '--windows-only' "$ROOT/scripts/build-baidunetgo-flutter.sh" \
    || fail "build-baidunetgo-flutter.sh lacks --windows-only"
grep -q -- 'bngcore.dll' "$ROOT/.github/workflows/baidunetgo.yml" \
    || fail "baidunetgo.yml does not build/check bngcore.dll"
ok "build script and CI workflow target Flutter Windows with bngcore.dll"

echo "ok ($cases cases)"
