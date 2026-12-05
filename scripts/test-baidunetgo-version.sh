#!/usr/bin/env bash
#
# Regression test for the patchwork version scheme that makes in-place
# (lossless) updates possible: `versionCode = base x 1000 + build sequence`,
# where base keeps the old `upstream_code x 100 + patch_count` formula and the
# sequence always grows, so rebuilding the same queue still yields a strictly
# larger versionCode (Android refuses anything smaller as a downgrade).
#
# It drives the real script in `--version-only` mode inside a throw-away tree,
# so the assertions are about the shipped code, not a copy of the formula:
#
#   scripts/test-baidunetgo-version.sh
#
# What is checked:
#   - the same queue, built three times, gives 80358001 < 80358002 < 80358003;
#   - a queue with one more patch (base +1) beats any sequence of the old one;
#   - a build number given through BNG_BUILD_NUMBER wins over the local counter;
#   - zero, out-of-range (1000) and non-numeric sequences are rejected, as are
#     upstream versions too large for the three-digit sequence to fit;
#   - CI (GITHUB_ACTIONS set) without BNG_BUILD_NUMBER fails instead of silently
#     using sequence 1 for every build.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/build-baidunetgo-flutter.sh"
[[ -f "$SCRIPT" ]] || { echo "not found: $SCRIPT" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

failures=0
checks=0

# make_tree <upstream version> <patch count>: a fake repo the script can run in.
make_tree() {
    local upstream="$1" patches="$2" dir="$TMP/repo"
    rm -rf "$dir"
    mkdir -p "$dir/scripts" "$dir/.cache/work/baidunetgo/flutter" "$dir/.cache/work/baidunetgo/tools"
    cp "$SCRIPT" "$dir/scripts/build-baidunetgo-flutter.sh"
    chmod +x "$dir/scripts/build-baidunetgo-flutter.sh"
    printf '{\n  "version": "%s"\n}\n' "$upstream" >"$dir/.cache/work/baidunetgo/mygo.json"
    printf 'name: baidunetgo\nversion: %s+1\n' "$upstream" >"$dir/.cache/work/baidunetgo/flutter/pubspec.yaml"
    # The script insists on these before it computes anything.
    : >"$dir/.cache/work/baidunetgo/tools/build-bngcore-android.sh"
    printf 'patch_count=%s\nupstream_commit=%s\n' "$patches" "$(printf 'a%.0s' 1 2 3 4)" \
        >"$dir/.cache/work/baidunetgo/.patchwork-prepared"
}

# run_version [ENV=VAL ...]: runs the script in --version-only mode with a
# clean environment (no inherited build number / CI marker) plus the given
# assignments, and prints its output.
run_version() {
    local out rc=0
    out="$(cd "$TMP" && env -u GITHUB_ACTIONS -u BNG_BUILD_NUMBER -u BNG_BUILD_SEQ_STATE \
        "$@" "$TMP/repo/scripts/build-baidunetgo-flutter.sh" --version-only 2>&1)" || rc=$?
    printf '%s\n' "$out"
    return "$rc"
}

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

expect_fail() { # expect_fail <what> <output or empty> <rc>
    checks=$((checks + 1))
    if [[ "$3" -ne 0 ]]; then
        printf '  ok   %s rejected\n' "$1"
    else
        printf '  FAIL %s should have been rejected, got: %s\n' "$1" "$2" >&2
        failures=$((failures + 1))
    fi
}

echo "==> Same queue builds up (local counter, base 80358)"
make_tree 0.8.3 58
export BNG_BUILD_SEQ_STATE="$TMP/seq"
rm -f "$BNG_BUILD_SEQ_STATE"

first="$(run_version BNG_BUILD_SEQ_STATE="$BNG_BUILD_SEQ_STATE")"
expect_eq "code (1st)" 80358001 "$(field "$first" version_code)"
expect_eq "seq  (1st)" 1 "$(field "$first" build_seq)"
expect_eq "base       " 80358 "$(field "$first" version_base)"
expect_eq "name (1st)" "0.8.3-patchwork.1" "$(field "$first" version_name)"

second="$(run_version BNG_BUILD_SEQ_STATE="$BNG_BUILD_SEQ_STATE")"
expect_eq "code (2nd)" 80358002 "$(field "$second" version_code)"
third="$(run_version BNG_BUILD_SEQ_STATE="$BNG_BUILD_SEQ_STATE")"
expect_eq "code (3rd)" 80358003 "$(field "$third" version_code)"

echo "==> One more patch beats every sequence of the previous queue"
make_tree 0.8.3 59
next="$(run_version BNG_BUILD_SEQ_STATE="$BNG_BUILD_SEQ_STATE")"
expect_eq "base (+1 patch)" 80359 "$(field "$next" version_base)"
expect_eq "seq restarts   " 1 "$(field "$next" build_seq)"
if (( $(field "$next" version_code) > $(field "$third" version_code) )); then
    checks=$((checks + 1)); printf '  ok   %s > %s\n' "$(field "$next" version_code)" "$(field "$third" version_code)"
else
    checks=$((checks + 1)); printf '  FAIL %s should exceed %s\n' "$(field "$next" version_code)" "$(field "$third" version_code)" >&2
    failures=$((failures + 1))
fi

echo "==> BNG_BUILD_NUMBER wins over the local counter"
explicit="$(run_version BNG_BUILD_NUMBER=42 BNG_BUILD_SEQ_STATE="$BNG_BUILD_SEQ_STATE")"
expect_eq "seq  (explicit)" 42 "$(field "$explicit" build_seq)"
expect_eq "code (explicit)" 80359042 "$(field "$explicit" version_code)"

echo "==> Out-of-range and malformed sequences are rejected"
bad0="$(run_version BNG_BUILD_NUMBER=0 BNG_BUILD_SEQ_STATE="$BNG_BUILD_SEQ_STATE")" || true
expect_fail "sequence 0" "$bad0" "$([[ "$bad0" == *"outside 1..999"* ]] && echo 1 || echo 0)"
bad1000="$(run_version BNG_BUILD_NUMBER=1000 BNG_BUILD_SEQ_STATE="$BNG_BUILD_SEQ_STATE")" || true
expect_fail "sequence 1000" "$bad1000" "$([[ "$bad1000" == *"outside 1..999"* ]] && echo 1 || echo 0)"
badabc="$(run_version BNG_BUILD_NUMBER=abc BNG_BUILD_SEQ_STATE="$BNG_BUILD_SEQ_STATE")" || true
expect_fail "non-numeric sequence" "$badabc" "$([[ "$badabc" == *"not a decimal number"* ]] && echo 1 || echo 0)"

echo "==> CI without BNG_BUILD_NUMBER fails instead of pinning sequence 1"
make_tree 0.8.3 58
ci="$(run_version GITHUB_ACTIONS=true BNG_BUILD_SEQ_STATE="$TMP/seq-ci")" || true
expect_fail "CI without a build number" "$ci" "$([[ "$ci" == *"CI must set BNG_BUILD_NUMBER"* ]] && echo 1 || echo 0)"

echo "==> An upstream version too large for the scheme is rejected"
make_tree 2.10.0 0
toobig="$(run_version BNG_BUILD_SEQ_STATE="$TMP/seq-big")" || true
expect_fail "upstream 2.10.0" "$toobig" "$([[ "$toobig" == *"exceeds the Android limit"* ]] && echo 1 || echo 0)"

echo
if (( failures > 0 )); then
    echo "$failures of $checks checks failed" >&2
    exit 1
fi
echo "all $checks checks passed"
