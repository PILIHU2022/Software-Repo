#!/usr/bin/env bash
#
# Regression test for the BaiduNetGo complete-source version schemes that make
# in-place (lossless) updates possible.
#
# The desktop and Android targets have separate versions now:
#
#   desktop (Linux and Windows Flutter):
#     desktop_version = MAJOR.MINOR.PATCH.REVISION        (four segments)
#     e.g. 0.16.1 / 17 -> 0.16.1.17
#
#   Android (Kotlin production, Flutter parity):
#     VERSION_PART = MAJOR * 1000 + MINOR * 10 + PATCH
#     VERSION_BASE = VERSION_PART * 100 + REVISION
#     versionCode  = VERSION_BASE * 10000 + BUILD_SEQ
#     versionName  = MAJOR.MINOR.PATCH.REVISION.BUILD_SEQ
#
# The sequence always grows, so rebuilding the same source still yields a
# strictly larger versionCode (Android refuses anything smaller as a
# downgrade), and a new VERSION/REVISION always beats every sequence of the
# old one. The scheme also refuses versions at or below the last published
# Android versionCode (100097055) and desktop version (0.10.0.97).
#
# It drives the real scripts in `--version-only` mode inside a throw-away tree,
# so the assertions are about the shipped code, not a copy of the formula:
#
#   scripts/build-baidunetgo-flutter.sh --linux-only     Linux desktop, 4 segments
#   scripts/build-baidunetgo-flutter.sh --windows-only   Windows desktop, 4 segments
#   scripts/build-baidunetgo-flutter.sh                  Flutter Android, 5 segments
#   scripts/build-baidunetgo-kotlin.sh                   Kotlin Android, 5 segments
#
# What is checked:
#   - both desktop modes of the Flutter script produce VERSION.REVISION
#     (4 segments) and follow revision and patch bumps; the Flutter Linux and
#     Windows builds reject the published desktop floor; neither desktop mode
#     needs a build sequence (CI without BNG_BUILD_NUMBER works); --linux-only
#     and --windows-only cannot be combined;
#   - the Android scripts agree on the 5-segment versionName and versionCode:
#     same source built three times gives 161170001 < 161170002 < 161170003;
#     a revision bump (17 -> 18) beats every sequence of the old one; a patch
#     bump (0.16.1 -> 0.16.2) beats the old base as well; an explicit
#     BNG_BUILD_NUMBER wins over the local counter; zero, out-of-range (10000)
#     and non-numeric sequences are rejected; CI (GITHUB_ACTIONS set) without
#     BNG_BUILD_NUMBER fails instead of silently using sequence 1;
#   - VERSION 2.10.0 and REVISION 100 are rejected, the Android versionCode
#     floor and the 5-segment name vs the desktop floor are enforced (0.10.0/0
#     and 0.10.0/96), and the published Android floor itself (0.10.0/97) plus
#     the maximum 2.9.9/99/9999 are accepted.
#
# Usage:
#   scripts/test-baidunetgo-version.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLUTTER="build-baidunetgo-flutter.sh"
KOTLIN="build-baidunetgo-kotlin.sh"
for name in "$FLUTTER" "$KOTLIN"; do
    [[ -f "$ROOT/scripts/$name" ]] || { echo "not found: $ROOT/scripts/$name" >&2; exit 1; }
done

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

failures=0
checks=0

field() { # field <output> <key>
    printf '%s\n' "$1" | sed -nE "s/^$2=(.*)$/\1/p" | head -n 1
}

expect_eq() { # expect_eq <what> <want> <got>
    checks=$((checks + 1))
    if [[ "$2" == "$3" ]]; then
        printf '  ok   %s = %s\n' "$1" "$3"
    else
        printf '  FAIL %s: want %s, got %s\n' "$1" "$2" "$3" >&2
        failures=$((failures + 1))
    fi
}

expect_gt() { # expect_gt <what> <greater> <smaller>
    checks=$((checks + 1))
    if (( $2 > $3 )); then
        printf '  ok   %s: %s > %s\n' "$1" "$2" "$3"
    else
        printf '  FAIL %s: %s should exceed %s\n' "$1" "$2" "$3" >&2
        failures=$((failures + 1))
    fi
}

expect_rejected() { # expect_rejected <what> <output> <rc> <needle>
    checks=$((checks + 1))
    if [[ "$3" -ne 0 && "$2" == *"$4"* ]]; then
        printf '  ok   %s rejected\n' "$1"
    else
        printf '  FAIL %s should have been rejected with "%s" (rc=%s), got: %s\n' \
            "$1" "$4" "$3" "$2" >&2
        failures=$((failures + 1))
    fi
}

# make_tree <dir> <script> <VERSION> <REVISION>: a fake complete-source tree
# the scripts can run in. --version-only needs only VERSION/REVISION, not the
# Flutter, Android or Go build trees.
make_tree() {
    local dir="$1" script="$2" version="$3" revision="$4"
    rm -rf "$dir"
    mkdir -p "$dir/scripts" "$dir/desktop/baidunetgo"
    cp "$ROOT/scripts/$script" "$dir/scripts/$script"
    chmod +x "$dir/scripts/$script"
    printf '%s\n' "$version" >"$dir/desktop/baidunetgo/VERSION"
    printf '%s\n' "$revision" >"$dir/desktop/baidunetgo/REVISION"
}

# run_ver <tree> <script> [ENV=VAL ...] -- [ARGS...]: run the script in
# --version-only mode with a clean environment (no inherited build number / CI
# marker), plus the given assignments, and print its combined output. The
# caller decides whether a non-zero status is expected.
run_ver() {
    local tree="$1" script="$2"
    shift 2
    local -a envs=() args=()
    while [[ $# -gt 0 && "$1" != "--" ]]; do
        envs+=("$1")
        shift
    done
    if [[ $# -gt 0 && "$1" == "--" ]]; then
        shift
    fi
    args=("$@")
    local -a cmd=(env -u GITHUB_ACTIONS -u BNG_BUILD_NUMBER -u BNG_BUILD_SEQ_STATE)
    if (( ${#envs[@]} )); then
        cmd+=("${envs[@]}")
    fi
    cmd+=("$tree/scripts/$script")
    if (( ${#args[@]} )); then
        cmd+=("${args[@]}")
    fi
    (cd "$tree" && "${cmd[@]}") 2>&1
}

# --- Desktop: 4 segments (VERSION.REVISION) ---------------------------------

echo "======================================================================"
echo "==> Desktop 4-segment version (Flutter Windows --windows-only)"
TREE="$TMP_ROOT/flutter-windows"
make_tree "$TREE" "$FLUTTER" 0.16.1 17

out="$(run_ver "$TREE" "$FLUTTER" -- --windows-only --version-only)"
expect_eq "windows desktop version" "0.16.1.17" "$(field "$out" desktop_version)"
expect_eq "windows version_source" "0.16.1" "$(field "$out" version_source)"
expect_eq "windows revision" "17" "$(field "$out" revision)"
expect_eq "windows has no Android version_code" "" "$(field "$out" version_code)"
expect_eq "windows has no Android version_name" "" "$(field "$out" version_name)"

make_tree "$TREE" "$FLUTTER" 0.16.1 18
out="$(run_ver "$TREE" "$FLUTTER" -- --windows-only --version-only)"
expect_eq "windows revision bump" "0.16.1.18" "$(field "$out" desktop_version)"

make_tree "$TREE" "$FLUTTER" 0.16.2 0
out="$(run_ver "$TREE" "$FLUTTER" -- --windows-only --version-only)"
expect_eq "windows patch bump" "0.16.2.0" "$(field "$out" desktop_version)"

make_tree "$TREE" "$FLUTTER" 0.16.1 17
out="$(run_ver "$TREE" "$FLUTTER" GITHUB_ACTIONS=true -- --windows-only --version-only)"
expect_eq "windows needs no build number in CI" "0.16.1.17" "$(field "$out" desktop_version)"

echo "==> Desktop published floor (Windows)"
make_tree "$TREE" "$FLUTTER" 0.10.0 96
rc=0
out="$(run_ver "$TREE" "$FLUTTER" -- --windows-only --version-only)" || rc=$?
expect_rejected "windows 0.10.0.96 (below desktop 0.10.0.97)" "$out" "$rc" \
    "not greater than the last published desktop version"

make_tree "$TREE" "$FLUTTER" 0.10.0 97
rc=0
out="$(run_ver "$TREE" "$FLUTTER" -- --windows-only --version-only)" || rc=$?
expect_rejected "windows 0.10.0.97 (equal to published desktop)" "$out" "$rc" \
    "not greater than the last published desktop version"

make_tree "$TREE" "$FLUTTER" 0.10.0 98
out="$(run_ver "$TREE" "$FLUTTER" -- --windows-only --version-only)"
expect_eq "windows 0.10.0.98 accepted" "0.10.0.98" "$(field "$out" desktop_version)"

echo "==> --linux-only and --windows-only are mutually exclusive"
make_tree "$TREE" "$FLUTTER" 0.16.1 17
rc=0
out="$(run_ver "$TREE" "$FLUTTER" -- --linux-only --windows-only --version-only)" || rc=$?
expect_rejected "--linux-only with --windows-only" "$out" "$rc" "cannot be combined"

echo "======================================================================"
echo "==> Desktop 4-segment version (Flutter Linux --linux-only)"
TREE="$TMP_ROOT/flutter-linux"
SEQ="$TMP_ROOT/seq-flutter-linux"
make_tree "$TREE" "$FLUTTER" 0.16.1 17

out="$(run_ver "$TREE" "$FLUTTER" BNG_BUILD_SEQ_STATE="$SEQ" -- --linux-only --version-only)"
expect_eq "linux desktop version" "0.16.1.17" "$(field "$out" desktop_version)"
expect_eq "linux version_source" "0.16.1" "$(field "$out" version_source)"
expect_eq "linux revision" "17" "$(field "$out" revision)"
expect_eq "linux has no Android version_code" "" "$(field "$out" version_code)"
expect_eq "linux has no Android version_name" "" "$(field "$out" version_name)"

make_tree "$TREE" "$FLUTTER" 0.16.1 18
out="$(run_ver "$TREE" "$FLUTTER" BNG_BUILD_SEQ_STATE="$SEQ" -- --linux-only --version-only)"
expect_eq "linux revision bump" "0.16.1.18" "$(field "$out" desktop_version)"

make_tree "$TREE" "$FLUTTER" 0.16.2 0
out="$(run_ver "$TREE" "$FLUTTER" BNG_BUILD_SEQ_STATE="$SEQ" -- --linux-only --version-only)"
expect_eq "linux patch bump" "0.16.2.0" "$(field "$out" desktop_version)"

make_tree "$TREE" "$FLUTTER" 0.16.1 17
out="$(run_ver "$TREE" "$FLUTTER" GITHUB_ACTIONS=true -- --linux-only --version-only)"
expect_eq "linux needs no build number in CI" "0.16.1.17" "$(field "$out" desktop_version)"

echo "==> Desktop published floor"
make_tree "$TREE" "$FLUTTER" 0.10.0 96
rc=0
out="$(run_ver "$TREE" "$FLUTTER" -- --linux-only --version-only)" || rc=$?
expect_rejected "0.10.0.96 (below desktop 0.10.0.97)" "$out" "$rc" \
    "not greater than the last published desktop version"

make_tree "$TREE" "$FLUTTER" 0.10.0 97
rc=0
out="$(run_ver "$TREE" "$FLUTTER" -- --linux-only --version-only)" || rc=$?
expect_rejected "0.10.0.97 (equal to published desktop)" "$out" "$rc" \
    "not greater than the last published desktop version"

make_tree "$TREE" "$FLUTTER" 0.10.0 98
out="$(run_ver "$TREE" "$FLUTTER" -- --linux-only --version-only)"
expect_eq "0.10.0.98 accepted" "0.10.0.98" "$(field "$out" desktop_version)"

# --- Android: 5 segments (VERSION.REVISION.BUILD_SEQ) ----------------------

for SCRIPT_NAME in "$KOTLIN" "$FLUTTER"; do
    echo "======================================================================"
    echo "==> Android 5-segment version: $SCRIPT_NAME"
    TREE="$TMP_ROOT/android-${SCRIPT_NAME%.sh}"
    SEQ="$TMP_ROOT/seq-${SCRIPT_NAME%.sh}"
    rm -f "$SEQ"

    echo "==> Same source builds up (local counter, base 16117)"
    make_tree "$TREE" "$SCRIPT_NAME" 0.16.1 17
    first="$(run_ver "$TREE" "$SCRIPT_NAME" BNG_BUILD_SEQ_STATE="$SEQ" -- --version-only)"
    expect_eq "code (1st)" 161170001 "$(field "$first" version_code)"
    expect_eq "seq  (1st)" 1 "$(field "$first" build_seq)"
    expect_eq "base       " 16117 "$(field "$first" version_base)"
    expect_eq "version    " "0.16.1" "$(field "$first" version_source)"
    expect_eq "revision   " 17 "$(field "$first" revision)"
    expect_eq "name (1st)" "0.16.1.17.1" "$(field "$first" version_name)"
    if [[ "$SCRIPT_NAME" == "$FLUTTER" ]]; then
        # The Flutter builder also prints the desktop version in the same run;
        # it must stay 4 segments even when Android gets a 5-segment name.
        expect_eq "flutter desktop_version" "0.16.1.17" "$(field "$first" desktop_version)"
    fi

    second="$(run_ver "$TREE" "$SCRIPT_NAME" BNG_BUILD_SEQ_STATE="$SEQ" -- --version-only)"
    expect_eq "code (2nd)" 161170002 "$(field "$second" version_code)"
    third="$(run_ver "$TREE" "$SCRIPT_NAME" BNG_BUILD_SEQ_STATE="$SEQ" -- --version-only)"
    expect_eq "code (3rd)" 161170003 "$(field "$third" version_code)"

    echo "==> A revision bump beats every sequence of the previous base"
    make_tree "$TREE" "$SCRIPT_NAME" 0.16.1 18
    next="$(run_ver "$TREE" "$SCRIPT_NAME" BNG_BUILD_SEQ_STATE="$SEQ" -- --version-only)"
    expect_eq "base (+1 revision)" 16118 "$(field "$next" version_base)"
    expect_eq "seq restarts      " 1 "$(field "$next" build_seq)"
    expect_gt "revision bump code" "$(field "$next" version_code)" "$(field "$third" version_code)"

    echo "==> A patch bump beats the old base as well"
    make_tree "$TREE" "$SCRIPT_NAME" 0.16.2 0
    patched="$(run_ver "$TREE" "$SCRIPT_NAME" BNG_BUILD_SEQ_STATE="$SEQ" -- --version-only)"
    expect_eq "base (0.16.2/0)" 16200 "$(field "$patched" version_base)"
    expect_gt "patch bump code" "$(field "$patched" version_code)" "$(field "$next" version_code)"

    echo "==> BNG_BUILD_NUMBER wins over the local counter"
    explicit="$(run_ver "$TREE" "$SCRIPT_NAME" BNG_BUILD_NUMBER=42 BNG_BUILD_SEQ_STATE="$SEQ" -- --version-only)"
    expect_eq "seq  (explicit)" 42 "$(field "$explicit" build_seq)"
    expect_eq "code (explicit)" 162000042 "$(field "$explicit" version_code)"

    echo "==> Out-of-range and malformed sequences are rejected"
    rc=0
    out="$(run_ver "$TREE" "$SCRIPT_NAME" BNG_BUILD_NUMBER=0 BNG_BUILD_SEQ_STATE="$SEQ" -- --version-only)" || rc=$?
    expect_rejected "sequence 0" "$out" "$rc" "outside 1..9999"
    rc=0
    out="$(run_ver "$TREE" "$SCRIPT_NAME" BNG_BUILD_NUMBER=10000 BNG_BUILD_SEQ_STATE="$SEQ" -- --version-only)" || rc=$?
    expect_rejected "sequence 10000" "$out" "$rc" "outside 1..9999"
    rc=0
    out="$(run_ver "$TREE" "$SCRIPT_NAME" BNG_BUILD_NUMBER=abc BNG_BUILD_SEQ_STATE="$SEQ" -- --version-only)" || rc=$?
    expect_rejected "non-numeric sequence" "$out" "$rc" "not a decimal number"

    echo "==> CI without BNG_BUILD_NUMBER fails instead of pinning sequence 1"
    make_tree "$TREE" "$SCRIPT_NAME" 0.16.1 17
    rc=0
    out="$(run_ver "$TREE" "$SCRIPT_NAME" GITHUB_ACTIONS=true \
        BNG_BUILD_SEQ_STATE="$TMP_ROOT/seq-$SCRIPT_NAME-ci" -- --version-only)" || rc=$?
    expect_rejected "CI without a build number" "$out" "$rc" "CI must set BNG_BUILD_NUMBER"

    echo "==> Versions too large for the scheme are rejected"
    make_tree "$TREE" "$SCRIPT_NAME" 2.10.0 0
    rc=0
    out="$(run_ver "$TREE" "$SCRIPT_NAME" BNG_BUILD_SEQ_STATE="$TMP_ROOT/seq-$SCRIPT_NAME-big" -- --version-only)" || rc=$?
    expect_rejected "VERSION 2.10.0" "$out" "$rc" "too large for the versionCode scheme"

    make_tree "$TREE" "$SCRIPT_NAME" 0.16.1 100
    rc=0
    out="$(run_ver "$TREE" "$SCRIPT_NAME" BNG_BUILD_SEQ_STATE="$TMP_ROOT/seq-$SCRIPT_NAME-rev" -- --version-only)" || rc=$?
    expect_rejected "REVISION 100" "$out" "$rc" "exceeds the maximum of 99"

    echo "==> Versions at or below the last published builds are rejected"
    make_tree "$TREE" "$SCRIPT_NAME" 0.10.0 0
    rc=0
    out="$(run_ver "$TREE" "$SCRIPT_NAME" BNG_BUILD_SEQ_STATE="$TMP_ROOT/seq-$SCRIPT_NAME-floor" -- --version-only)" || rc=$?
    expect_rejected "0.10.0/0 (below Android 100097055)" "$out" "$rc" \
        "not greater than the last published Android versionCode"

    make_tree "$TREE" "$SCRIPT_NAME" 0.10.0 96
    rc=0
    out="$(run_ver "$TREE" "$SCRIPT_NAME" BNG_BUILD_SEQ_STATE="$TMP_ROOT/seq-$SCRIPT_NAME-floor-desktop" -- --version-only)" || rc=$?
    expect_rejected "0.10.0/96 (below desktop 0.10.0.97)" "$out" "$rc" \
        "not greater than the last published desktop version"

    echo "==> The published Android floor itself and the scheme maximum are accepted"
    make_tree "$TREE" "$SCRIPT_NAME" 0.10.0 97
    at_floor="$(run_ver "$TREE" "$SCRIPT_NAME" BNG_BUILD_SEQ_STATE="$TMP_ROOT/seq-$SCRIPT_NAME-floor-ok" -- --version-only)"
    expect_eq "code (0.10.0/97/1)" 100970001 "$(field "$at_floor" version_code)"
    expect_eq "name (0.10.0/97/1)" "0.10.0.97.1" "$(field "$at_floor" version_name)"

    make_tree "$TREE" "$SCRIPT_NAME" 2.9.9 99
    at_max="$(run_ver "$TREE" "$SCRIPT_NAME" BNG_BUILD_NUMBER=9999 BNG_BUILD_SEQ_STATE="$TMP_ROOT/seq-$SCRIPT_NAME-max" -- --version-only)"
    expect_eq "code (2.9.9/99/9999)" 2099999999 "$(field "$at_max" version_code)"
    expect_eq "name (2.9.9/99/9999)" "2.9.9.99.9999" "$(field "$at_max" version_name)"

    echo
done

if (( failures > 0 )); then
    echo "$failures of $checks checks failed" >&2
    exit 1
fi
echo "all $checks checks passed"
