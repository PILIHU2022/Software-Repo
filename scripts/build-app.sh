#!/usr/bin/env bash
#
# Build a patchwork app: fetch upstream, apply the patch queue, bump the
# version, then (unless --no-build) run Gradle and verify the APK.
#
# Usage:
#   scripts/build-app.sh <app> [--out DIR] [--no-build]
#
# <app> is any directory under apps/ with an app.conf (currently expenses,
# screentime, fcitx5, basicsync, gadgetbridge and tailscale). The list is not
# hard-coded here.
#
# Environment:
#   PATCHWORK_REVISION        revision appended after the upstream
#                             versionCode * 100 (default: number of commits
#                             that touched apps/<app>, max 99)
#   KEEP_ABIS                 space-separated ABIs to keep in the APK (set by
#                             apps/<app>/app.conf; the others are stripped and
#                             the APK is re-aligned and re-signed)
#   PATCHWORK_KEYSTORE_FILE   signing keystore (default: signing/patchwork-test.jks)
#   PATCHWORK_STORE_PASSWORD  keystore password (default: patchwork123)
#   PATCHWORK_KEY_ALIAS       key alias (default: patchwork)
#   PATCHWORK_KEY_PASSWORD    key password (default: patchwork123)
#   PATCHWORK_STATE_FILE      last-successful-upstream state file, used to
#                             retry once on the previous commit when the patch
#                             queue no longer applies to the upstream head
#                             (default: fdroid/.build-state.json)
#   ANDROID_HOME, ANDROID_USER_HOME, GRADLE_USER_HOME
#                             default to <repo>/.toolchain/* when unset
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CACHE="$ROOT/.cache"
MIRROR_DIR="$CACHE/mirror"
WORK_ROOT="$CACHE/work"

usage() {
    cat <<'EOF'
Usage: scripts/build-app.sh <app> [--out DIR] [--no-build]

<app> is any directory under apps/ with an app.conf (expenses, screentime,
fcitx5, basicsync, gadgetbridge, tailscale). Fetches the upstream branch into .cache/mirror/<app>.git, creates a
fresh checkout in .cache/work/<app>, applies apps/<app>/patches/*.patch with
`git am -3`, sets versionCode/versionName (file rewrite, or environment
variables for VERSION_STYLE=build-logic), and builds a signed release APK.

A conflict that is only an append/append clash in a resource strings file is
union-merged automatically (and validated); any other conflict fails hard. If
the queue cannot be applied at all, the script retries once on the upstream
commit recorded in fdroid/.build-state.json and marks that build as a fallback.

Options:
  --out DIR    copy the APK and build-info.txt here (default: dist/)
  --no-build   stop after applying patches and rewriting the version
  -h, --help   show this help

Output:
  <out>/<APK_NAME_PREFIX>-<versionName>.apk
  <out>/build-info.txt
  PATCHWORK_RESULT_* lines on stdout (stable, machine-readable)
EOF
}

die() {
    echo "ERROR: $*" >&2
    exit 1
}

APP=""
OUT="$ROOT/dist"
NO_BUILD=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --out)
            [[ $# -ge 2 ]] || die "--out needs a directory"
            OUT="$2"
            shift 2
            ;;
        --no-build)
            NO_BUILD=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            die "unknown option: $1 (try --help)"
            ;;
        *)
            [[ -z "$APP" ]] || die "unexpected argument: $1"
            APP="$1"
            shift
            ;;
    esac
done

[[ -n "$APP" ]] || {
    usage >&2
    exit 2
}
CONF="$ROOT/apps/$APP/app.conf"
# The app list is derived from apps/*/app.conf so that adding an app needs no
# change here. Reject path tricks such as `../expenses` before touching CONF.
[[ "$APP" =~ ^[A-Za-z0-9._-]+$ ]] || die "invalid app name '$APP'"
[[ -f "$CONF" ]] || {
    known="$(find "$ROOT/apps" -mindepth 2 -maxdepth 2 -name app.conf -printf '%h\n' 2>/dev/null \
        | sed 's#.*/##' | LC_ALL=C sort | paste -sd',' - | sed 's/,/, /g')"
    die "unknown app '$APP' (expected one of: ${known:-none})"
}
# shellcheck source=/dev/null
source "$CONF"
[[ "${APP_ID:-}" == "$APP" ]] \
    || die "$CONF sets APP_ID='${APP_ID:-<unset>}', expected '$APP'"

# Full-source Flutter app (apps/expenses) has its own Flutter build + sign script.
if [[ "${BUILD_FLAVOR:-}" == "flutter" ]]; then
    exec "$ROOT/apps/$APP/flutter/scripts/build_android.sh" --out "$OUT"
fi

for var in APP_ID PROJECT_NAME UPSTREAM_URL UPSTREAM_BRANCH PACKAGE \
    GRADLE_TASK APK_SUBDIR VERSION_FILE SIGNING_STYLE APK_NAME_PREFIX; do
    [[ -n "${!var:-}" ]] || die "app config $CONF does not set $var"
done

# Filled in after the build when app.conf sets KEEP_ABIS; print_result and
# build-info read it, so it must exist even on --no-build runs.
KEPT_ABIS=()

# The revision suffix keeps downstream releases installable: every commit that
# touches this app's directory (its patch queue, its app.conf, a build policy
# such as KEEP_ABIS) bumps the effective versionCode by one, even when the
# upstream version itself did not change. Callers can still pin an exact
# revision with PATCHWORK_REVISION=…
if [[ -z "${PATCHWORK_REVISION:-}" ]]; then
    PATCHWORK_REVISION="$(git -C "$ROOT" rev-list --count HEAD -- "apps/$APP" 2>/dev/null || true)"
    [[ -n "$PATCHWORK_REVISION" ]] || PATCHWORK_REVISION=0
    echo "==> PATCHWORK_REVISION not set; using apps/$APP commit count: $PATCHWORK_REVISION"
fi
[[ "$PATCHWORK_REVISION" =~ ^[0-9]+$ ]] \
    || die "PATCHWORK_REVISION must be a non-negative integer, got '$PATCHWORK_REVISION'"
if (( 10#$PATCHWORK_REVISION > 99 )); then
    die "PATCHWORK_REVISION=$PATCHWORK_REVISION exceeds the maximum of 99 (versionCode = upstream_code * 100 + revision, so larger revisions would collide with the next upstream release). Squash downstream commits or set PATCHWORK_REVISION explicitly."
fi

mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"

# Keep the build clones usable even when the caller has no git identity
# configured (patch author data comes from the patches themselves).
export GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-Patchwork}"
export GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-patchwork@localhost}"
export GIT_COMMITTER_NAME="${GIT_COMMITTER_NAME:-Patchwork}"
export GIT_COMMITTER_EMAIL="${GIT_COMMITTER_EMAIL:-patchwork@localhost}"
export GIT_TERMINAL_PROMPT=0

MIRROR="$MIRROR_DIR/$APP.git"
WORK="$WORK_ROOT/$APP"
mkdir -p "$MIRROR_DIR" "$WORK_ROOT"

# Upstream is the one network dependency of this script. A dropped connection
# used to surface as "patch does not apply cleanly" and sent the failure issue
# after the wrong problem, so fetch failures get their own retries and their
# own error message.
retry_network() {
    local attempt=1 max="${PATCHWORK_NET_RETRIES:-3}" delay=5
    until "$@"; do
        if (( attempt >= max )); then
            echo "ERROR: network step failed after ${attempt} attempt(s): $*" >&2
            return 1
        fi
        echo "    network attempt ${attempt}/${max} failed; retrying in ${delay}s" >&2
        sleep "$delay"
        attempt=$((attempt + 1))
        delay=$((delay * 2))
    done
}

sync_mirror() {
    if [[ -d "$MIRROR" ]]; then
        git -C "$MIRROR" remote update --prune
    else
        git clone --mirror --quiet "$UPSTREAM_URL" "$MIRROR"
    fi
}

if [[ -d "$MIRROR" ]]; then
    echo "==> Updating mirror $MIRROR"
else
    echo "==> Cloning mirror $UPSTREAM_URL"
fi
if ! retry_network sync_mirror; then
    # A half-written mirror would make every later attempt fail with a
    # confusing error, so remove it and let the next run start clean.
    rm -rf "$MIRROR"
    die "could not fetch $UPSTREAM_URL"
fi

UPSTREAM_HEAD="$(git -C "$MIRROR" rev-parse --verify "refs/heads/$UPSTREAM_BRANCH^{commit}")"
# Effective upstream commit. It starts at the branch head and only changes when
# the last-resort fallback below replays the queue on an older commit.
UPSTREAM_SHA="$UPSTREAM_HEAD"
FALLBACK_USED=0
echo "    upstream commit: $UPSTREAM_HEAD ($UPSTREAM_BRANCH)"

# Always start from a fresh checkout. A dirty tree is never reused.
rm -rf "$WORK"
git clone --quiet "$MIRROR" "$WORK"
git -C "$WORK" checkout --quiet -B build "$UPSTREAM_SHA"

mapfile -t PATCHES < <(find "$ROOT/apps/$APP/patches" -maxdepth 1 -type f -name '*.patch' | LC_ALL=C sort)
[[ ${#PATCHES[@]} -gt 0 ]] || die "no patches found in apps/$APP/patches"

# --- Patch queue with append-only resource recovery ------------------------
#
# Upstream translation updates append strings at the end of the same
# strings.xml a patch appends its own strings to. Both sides only add lines,
# yet `git am -3` reports a content conflict; a whole scheduled run used to go
# red for that. Resolve exactly this shape automatically, then validate the
# result. Every other conflict (a rewritten value, a Kotlin clash, a duplicate
# string name after merging) stays a hard failure: silently unioning competing
# edits would produce a build nobody reviewed.

RESOURCE_STRINGS_RE='(^|/)(composeResources|res)/values[^/]*/strings\.xml$'

is_resource_strings_file() { [[ "$1" =~ $RESOURCE_STRINGS_RE ]]; }

stage_blob() { git -C "$WORK" rev-parse --verify --quiet ":$1:$2"; }

# A pure insertion has no removed lines. Check both sides against the merge
# base so replacements and reorderings never reach the union merge.
is_pure_insertion() {
    local base="$1" other="$2" numstat added removed
    numstat="$(git -C "$WORK" diff --numstat "$base" "$other" 2>/dev/null)" || return 1
    [[ "$numstat" =~ ^([0-9]+)[[:space:]]+([0-9]+) ]] || return 1
    added="${BASH_REMATCH[1]}"
    removed="${BASH_REMATCH[2]}"
    (( added > 0 && removed == 0 ))
}

try_auto_merge_append_conflicts() {
    local path blob_base blob_ours blob_theirs tmp i
    local -a conflicted=() source_paths=() merged_files=()

    mapfile -t conflicted < <(git -C "$WORK" diff --name-only --diff-filter=U)
    if (( ${#conflicted[@]} == 0 )); then
        echo "    git am failed without a content conflict; not auto-merging" >&2
        return 1
    fi
    if ! command -v python3 >/dev/null 2>&1; then
        echo "    python3 is required to validate a union merge; refusing to auto-merge" >&2
        return 1
    fi

    for path in "${conflicted[@]}"; do
        if ! is_resource_strings_file "$path"; then
            echo "    conflict in '$path' is outside resource strings; refusing to auto-merge" >&2
            return 1
        fi
        blob_base="$(stage_blob 1 "$path" || true)"
        blob_ours="$(stage_blob 2 "$path" || true)"
        blob_theirs="$(stage_blob 3 "$path" || true)"
        if [[ -z "$blob_base" || -z "$blob_ours" || -z "$blob_theirs" ]]; then
            echo "    '$path' has no three-way base (add/add conflict); refusing to auto-merge" >&2
            return 1
        fi
        if ! is_pure_insertion "$blob_base" "$blob_ours"; then
            echo "    upstream changed existing lines in '$path' (not append-only); refusing to auto-merge" >&2
            return 1
        fi
        if ! is_pure_insertion "$blob_base" "$blob_theirs"; then
            echo "    the patch rewrites existing lines in '$path' (not append-only); refusing to auto-merge" >&2
            return 1
        fi
    done

    # Build and validate every merged file before touching the worktree: if one
    # file fails validation, git am's original conflict state stays intact.
    tmp="$(mktemp -d)"
    i=0
    for path in "${conflicted[@]}"; do
        i=$((i + 1))
        git -C "$WORK" show ":1:$path" >"$tmp/$i.base"
        git -C "$WORK" show ":2:$path" >"$tmp/$i.ours"
        git -C "$WORK" show ":3:$path" >"$tmp/$i.theirs"
        # --union keeps both append blocks. It exits 0 once every conflict is
        # resolved that way, but the validation below is what authorizes it.
        git merge-file -p --union "$tmp/$i.ours" "$tmp/$i.base" "$tmp/$i.theirs" \
            >"$tmp/$i.merged" 2>"$tmp/$i.err" || true
        if [[ ! -s "$tmp/$i.merged" ]] \
            || grep -qE '^(<<<<<<<|=======|>>>>>>>)' "$tmp/$i.merged"; then
            echo "    union merge produced no usable XML for '$path'" >&2
            sed 's/^/    /' "$tmp/$i.err" >&2 || true
            rm -rf "$tmp"
            return 1
        fi
        if ! python3 "$ROOT/scripts/validate-strings-merge.py" \
            "$tmp/$i.merged" "$tmp/$i.ours" "$tmp/$i.theirs"; then
            echo "    union merge validation failed for '$path'" >&2
            rm -rf "$tmp"
            return 1
        fi
        source_paths+=("$path")
        merged_files+=("$tmp/$i.merged")
    done

    for i in "${!source_paths[@]}"; do
        path="${source_paths[$i]}"
        # Overwrite in place so the conflict file keeps its mode and line
        # endings, then stage it for `git am --continue`.
        cat "${merged_files[$i]}" >"$WORK/$path"
        git -C "$WORK" add -- "$path"
        echo "    auto-merged append-only conflict: $path"
    done
    rm -rf "$tmp"
    return 0
}

describe_patch_failure() {
    local patch="$1" sha="$2" subject path current_patch_diff
    local -a conflicted=()
    subject="$(git -C "$WORK" am --show-current-patch=raw 2>/dev/null \
        | sed -n 's/^Subject: //p' | head -n 1 || true)"
    mapfile -t conflicted < <(git -C "$WORK" diff --name-only --diff-filter=U)
    # Only the conflicted file sections matter: a 1000-file patch must not push
    # the actual conflict out of the issue's log tail.
    current_patch_diff="$(git -C "$WORK" am --show-current-patch=diff 2>/dev/null || true)"
    {
        echo ""
        echo "ERROR: patch '$(basename "$patch")' does not apply cleanly"
        echo "       to upstream $sha."
        if [[ -n "$subject" ]]; then
            echo ""
            echo "Current patch: $subject"
        fi
        echo "Patch file:    $(basename "$patch")"
        echo ""
        echo "Conflicted files:"
        if (( ${#conflicted[@]} > 0 )); then
            printf '  %s\n' "${conflicted[@]}"
        else
            # A patch can die without leaving a staged conflict. The usual
            # reason is that its "index <old>..<new>" pre-image blob is not in
            # our mirror, so `git am -3` cannot synthesise the fake ancestor it
            # needs to three-way merge, and falls back to plain context apply.
            # Say so explicitly: "no conflicted files" otherwise reads like the
            # patch did not touch anything.
            echo "  (none reported by git am)"
            echo ""
            missing=self
            while read -r old; do
                [[ -n "$old" ]] || continue
                if ! git -C "$WORK" cat-file -e "${old}^{blob}" 2>/dev/null; then
                    echo "  The patch's pre-image blob $old is not in this checkout,"
                    echo "  so git could not three-way merge it and fell back to a"
                    echo "  plain context apply, which the upstream drift broke."
                    missing=1
                    break
                fi
            done < <(awk '/^index /{
                    # "index <old>..<new>" — split on the literal two-dot
                    # separator, not a regex (a bare ".." would split on every
                    # character), and skip the all-zero new-file pre-image.
                    i = index($2, "..")
                    if (i > 1) {
                        old = substr($2, 1, i - 1)
                        if (old !~ /^0+$/) print old
                    }
                }' "$patch")
            [[ "$missing" == 1 ]] || echo "  git am could not apply the patch, but did not leave a conflict."
            echo "  This means upstream changed, moved or removed the lines the"
            echo "  patch expects; inspect the file named above upstream:"
            echo "       cd $WORK && git log --oneline -5 -- <that file>"
        fi
        echo ""
        echo "Conflict summary (git am --show-current-patch=diff, conflicted files only):"
        if (( ${#conflicted[@]} > 0 )); then
            for path in "${conflicted[@]}"; do
                printf '%s\n' "$current_patch_diff" | awk -v p="$path" '
                    /^diff --git / { in_file = index($0, " b/" p) > 0 }
                    in_file { print }
                ' | head -n 40 | sed 's/^/  /' || true
            done
        else
            printf '%s\n' "$current_patch_diff" | grep -E '^(@@ |diff --git )' \
                | head -n 20 | sed 's/^/  /' || true
        fi
        echo ""
        echo "Worktree kept for inspection: $WORK"
        echo "How to fix:"
        echo "  1. Resolve the conflict by hand in the worktree above:"
        echo "       cd $WORK && git status && git am --show-current-patch=diff"
        echo "  2. Re-export the queue so it is anchored on this upstream commit:"
        echo "       scripts/rebase-queue.sh $APP"
        echo "     (it replays apps/$APP/patches and rewrites them + upstream.txt)"
        echo "  3. Rerun this script."
        echo ""
        echo "  Do NOT run scripts/sync-patches.sh to fix a conflict: it copies the"
        echo "  stored queue back out of the authoring clone, which restores the"
        echo "  very patches that just failed."
    } >&2
}

apply_patch_queue() {
    local sha="$1" patch filtered
    for patch in "${PATCHES[@]}"; do
        # Markdown is documentation, not build input. Upstream rewrites its
        # changelog and contributor docs regularly; a stale hunk there must not
        # block a build whose code still applies. A docs-only patch becomes
        # empty and `--empty=drop` skips it.
        filtered="$(mktemp)"
        if ! awk '
            /^diff --git / {
                skip = ($0 ~ / b\/[^ ]+\.md$/)
            }
            !skip { print }
        ' "$patch" >"$filtered"; then
            rm -f "$filtered"
            describe_patch_failure "$patch" "$sha"
            return 1
        fi
        # A docs-only patch is reduced to just its mail header here. `git am`
        # rejects an input with no diff at all, even with --empty=drop, so skip
        # it before replaying the queue.
        if ! grep -q '^diff --git ' "$filtered"; then
            rm -f "$filtered"
            echo "==> Skipping docs-only patch '$(basename "$patch")'"
            continue
        fi

        # Context-apply first. Once the Markdown sections are gone, `-3` can
        # reject the patch because its authoring-side index blobs are not in
        # this checkout. Fall back to three-way only after a real conflict.
        if git -C "$WORK" am -q --empty=drop "$filtered"; then
            rm -f "$filtered"
            continue
        fi
        git -C "$WORK" am --abort >/dev/null 2>&1 || true
        if git -C "$WORK" am -q -3 --empty=drop "$filtered"; then
            rm -f "$filtered"
            continue
        fi
        rm -f "$filtered"
        if try_auto_merge_append_conflicts; then
            if ! GIT_EDITOR=true git -C "$WORK" am --continue; then
                echo "ERROR: auto-merged append-only conflict could not be committed" >&2
                describe_patch_failure "$patch" "$sha"
                return 1
            fi
            echo "==> Continued '$(basename "$patch")' after append-only auto-merge"
            continue
        fi
        describe_patch_failure "$patch" "$sha"
        return 1
    done
    return 0
}

recorded_upstream_sha() {
    local state_file="${PATCHWORK_STATE_FILE:-$ROOT/fdroid/.build-state.json}" sha=""
    [[ -f "$state_file" ]] || return 0
    if ! command -v jq >/dev/null 2>&1; then
        echo "WARNING: jq not found; cannot read $state_file for a fallback" >&2
        return 0
    fi
    sha="$(jq -r --arg app "$APP" '.[$app] // empty' "$state_file" 2>/dev/null || true)"
    printf '%s\n' "$sha"
}

reset_worktree_to() {
    local sha="$1"
    # git am leaves rebase-apply behind after a conflict; abort it so the next
    # attempt starts from the commit and not from a half-applied queue.
    git -C "$WORK" am --abort >/dev/null 2>&1 || true
    git -C "$WORK" checkout --quiet --force -B build "$sha" || return 1
    git -C "$WORK" clean -qfdx
}

ensure_commit_available() {
    local sha="$1" tmp_ref="refs/patchwork/fallback-$$"
    git -C "$WORK" cat-file -e "${sha}^{commit}" 2>/dev/null && return 0
    # A mirror can keep an object that is no longer reachable from a ref (a
    # force-pushed branch); such a commit is not cloned and `git fetch <url>
    # <sha>` refuses it as "not our ref". Expose it through a temporary ref in
    # our own mirror and fetch that ref instead.
    git -C "$MIRROR" cat-file -e "${sha}^{commit}" 2>/dev/null || return 1
    git -C "$MIRROR" update-ref "$tmp_ref" "$sha" || return 1
    if ! git -C "$WORK" fetch --quiet "$MIRROR" "+${tmp_ref}:${tmp_ref}" 2>/dev/null; then
        git -C "$MIRROR" update-ref -d "$tmp_ref" || true
        return 1
    fi
    git -C "$MIRROR" update-ref -d "$tmp_ref" || true
    git -C "$WORK" update-ref -d "$tmp_ref" || true
    git -C "$WORK" cat-file -e "${sha}^{commit}" 2>/dev/null
}

echo "==> Applying ${#PATCHES[@]} patch(es)"
if ! apply_patch_queue "$UPSTREAM_SHA"; then
    if [[ "${ALLOW_FALLBACK:-1}" == "0" ]]; then
        echo "ERROR: the patch queue does not apply to upstream $UPSTREAM_SHA ($UPSTREAM_BRANCH)." >&2
        echo "       ALLOW_FALLBACK=0 for $APP, so no older upstream commit will be built." >&2
        exit 1
    fi
    FALLBACK_SHA="$(recorded_upstream_sha)"
    if [[ ! "$FALLBACK_SHA" =~ ^[0-9a-f]{40}$ ]]; then
        if [[ -n "$FALLBACK_SHA" ]]; then
            echo "WARNING: recorded upstream '$FALLBACK_SHA' for '$APP' is not a full SHA; no fallback attempted" >&2
        else
            echo "WARNING: no previous successful upstream commit for '$APP'; no fallback attempted" >&2
        fi
        exit 1
    fi
    if [[ "$FALLBACK_SHA" == "$UPSTREAM_HEAD" ]]; then
        echo "WARNING: recorded upstream commit equals the head ($UPSTREAM_HEAD); no fallback attempted" >&2
        exit 1
    fi
    if ! ensure_commit_available "$FALLBACK_SHA"; then
        echo "WARNING: recorded upstream commit $FALLBACK_SHA is not available in $MIRROR; no fallback attempted" >&2
        exit 1
    fi
    echo ""
    echo "!! FALLBACK: patch queue does not apply to upstream $UPSTREAM_HEAD ($UPSTREAM_BRANCH)"
    echo "!! FALLBACK: retrying once on the last successfully built commit $FALLBACK_SHA"
    echo "!! FALLBACK: source: ${PATCHWORK_STATE_FILE:-fdroid/.build-state.json}"
    FALLBACK_USED=1
    UPSTREAM_SHA="$FALLBACK_SHA"
    reset_worktree_to "$UPSTREAM_SHA" \
        || die "could not check out fallback commit $FALLBACK_SHA"
    if ! apply_patch_queue "$UPSTREAM_SHA"; then
        {
            echo ""
            echo "ERROR: the fallback commit $FALLBACK_SHA also rejects the patch queue."
            echo "       Automatic recovery is exhausted; re-anchor the queue against"
            echo "       $UPSTREAM_HEAD:"
            echo "         scripts/rebase-queue.sh $APP"
            echo "       Resolve the reported conflict in the worktree above first; that"
            echo "       script refuses to move the queue onto a commit it cannot apply."
        } >&2
        exit 1
    fi
    echo "!! FALLBACK: patches applied on $UPSTREAM_SHA; upstream $UPSTREAM_HEAD is NOT included"
fi

# Tailscale has no checked-in version file: `make tailscale.version` derives
# it from go.mod plus the patched git HEAD. --no-build is used by
# rebase-queue.sh in the watch job, which has no Go toolchain, so skip the
# generation there and leave the version fields as placeholders.
if [[ "${VERSION_STYLE:-gradle}" == "tailscale" ]]; then
    if [[ "$NO_BUILD" -eq 1 ]]; then
        VERSION_PATH=""
    else
        if [[ -z "${TOOLCHAINDIR:-}" ]] && command -v go >/dev/null 2>&1; then
            export TOOLCHAINDIR="$(go env GOROOT)"
        fi
        if [[ -n "${TOOLCHAINDIR:-}" ]]; then
            # tool/go reads TOOLCHAINDIR (no underscore); build-tags.sh reads
            # TOOLCHAIN_DIR (with underscore). Keep both pointed at a stock
            # Go when the caller supplied one, so the build does not download
            # Tailscale's custom toolchain.
            export TOOLCHAIN_DIR="${TOOLCHAIN_DIR:-$TOOLCHAINDIR}"
        fi
        # Upstream's mkversion clones the whole tailscale.com repository to
        # turn a module tag into a commit. That clone is slow and fails on
        # restricted runners, so for a tagged tailscale.com module resolve the
        # tag with ls-remote and hand mkversion the documented TS_VERSION_*
        # overrides instead. Pseudo-versions (no exact tag) still use the
        # upstream git path.
        ts_version="$(awk '$1 == "tailscale.com" && $2 ~ /^v/ { print $2; exit }' "$WORK/go.mod")"
        if [[ "$ts_version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
            ts_hash="$(git ls-remote https://github.com/tailscale/tailscale \
                "refs/tags/${ts_version}^{}" 2>/dev/null | awk 'NR == 1 { print $1 }')" || ts_hash=""
            if [[ -z "$ts_hash" ]]; then
                ts_hash="$(git ls-remote https://github.com/tailscale/tailscale \
                    "refs/tags/${ts_version}" 2>/dev/null | awk 'NR == 1 { print $1 }')" || ts_hash=""
            fi
            android_hash="$(git -C "$WORK" rev-parse HEAD)"
            if [[ "$ts_hash" =~ ^[0-9a-f]{40}$ && "$android_hash" =~ ^[0-9a-f]{40}$ ]]; then
                export TS_VERSION_LONG="${ts_version#v}-t${ts_hash:0:9}-g${android_hash:0:9}"
                export TS_VERSION_GIT_HASH="$ts_hash"
                export TS_VERSION_EXTRA_GIT_HASH="$android_hash"
            fi
        fi
        echo "==> Generating tailscale.version"
        (cd "$WORK" && rm -f tailscale.version && make tailscale.version) \
            || die "could not generate tailscale.version (set TOOLCHAINDIR to a Go toolchain)"
        VERSION_PATH="$WORK/tailscale.version"
    fi
else
    VERSION_PATH="$WORK/$VERSION_FILE"
    [[ -f "$VERSION_PATH" ]] || die "version file not found in upstream: $VERSION_FILE"
fi

# A fallback build must never look like a normal build of the upstream head:
# embed the commit it was actually built from in versionName and build-info.
fallback_version_name() {
    if [[ "$FALLBACK_USED" -eq 1 ]]; then
        printf '%s-fallback-%s\n' "$1" "${UPSTREAM_SHA:0:7}"
    else
        printf '%s\n' "$1"
    fi
}

if [[ "${VERSION_STYLE:-gradle}" == "build-logic" ]]; then
    # fcitx5-android computes versionCode/versionName inside build-logic
    # (Versions.kt) instead of a Gradle file. Read the upstream constants,
    # derive the per-ABI code exactly like Versions.calculateVersionCode(),
    # then hand the patchwork values to the build through the environment
    # (see apps/fcitx5/app.conf and the PATCHWORK_REVISION patch).
    BASE_CODE_RE='^[[:space:]]*const val baseVersionCode[[:space:]]*=[[:space:]]*([0-9]+)'
    BASE_NAME_RE='^[[:space:]]*const val baseVersionName[[:space:]]*=[[:space:]]*"([^"]*)"'
    base_code="$(sed -nE "s/${BASE_CODE_RE}/\1/p" "$VERSION_PATH" | head -n 1)"
    base_name="$(sed -nE "s/${BASE_NAME_RE}/\1/p" "$VERSION_PATH" | head -n 1)"
    [[ "$base_code" =~ ^[0-9]+$ ]] || die "could not parse baseVersionCode from $VERSION_FILE"
    [[ -n "$base_name" ]] || die "could not parse baseVersionName from $VERSION_FILE"

    export BUILD_ABI="${BUILD_ABI:-arm64-v8a}"
    case "$BUILD_ABI" in
        armeabi-v7a) ABI_ID=1 ;;
        arm64-v8a) ABI_ID=2 ;;
        x86) ABI_ID=3 ;;
        x86_64) ABI_ID=4 ;;
        *) die "unsupported BUILD_ABI '$BUILD_ABI'" ;;
    esac

    UPSTREAM_CODE=$((10#$base_code * 10 + ABI_ID))
    UPSTREAM_NAME="$base_name"
    NEW_CODE=$((10#$UPSTREAM_CODE * 100 + 10#$PATCHWORK_REVISION))
    NEW_NAME="$(fallback_version_name "${UPSTREAM_NAME}-patchwork")"

    export PATCHWORK_REVISION
    export BUILD_VERSION_NAME="$NEW_NAME"

    echo "==> Version is computed by build-logic, no file rewrite"
    echo "    ABI:         $BUILD_ABI (id $ABI_ID)"
    echo "    versionCode: $UPSTREAM_CODE -> $NEW_CODE"
    echo "    versionName: $UPSTREAM_NAME -> $NEW_NAME"
elif [[ "${VERSION_STYLE:-gradle}" == "tailscale" ]]; then
    if [[ "$NO_BUILD" -eq 1 ]]; then
        NEW_CODE=0
        NEW_NAME="pending"
        echo "==> Tailscale version is generated during the full build (skipped for --no-build)"
    else
        NEW_NAME="$(sed -nE 's/^VERSION_LONG="([^"]*)"$/\1/p' "$VERSION_PATH" | head -n 1)"
        [[ -n "$NEW_NAME" ]] || die "could not read VERSION_LONG from tailscale.version"
        # Upstream's versionCode is the current Unix minute times 10, with the
        # final digit reserved for the platform. Multiplying that by 100 for
        # the regular patchwork formula would overflow the 32-bit field, so
        # add the queue revision directly. The timestamp keeps every rebuild
        # installable and the revision still distinguishes commits touching
        # apps/tailscale.
        base=$(( $(date +%s) / 60 * 10 ))
        NEW_CODE=$((10#$base + 10#$PATCHWORK_REVISION))
        export VERSION_CODE_BASE="$NEW_CODE"
        echo "==> Tailscale version comes from tailscale.version"
        echo "    versionCode: $base + $PATCHWORK_REVISION -> $NEW_CODE"
        echo "    versionName: $NEW_NAME"
    fi
elif [[ "${VERSION_STYLE:-gradle}" == "pinned" ]]; then
    # BasicSync derives versionCode/versionName from `git describe`: the code
    # packs the commit count into five bits (and the ABI into three), so a
    # patch queue that adds commits would eventually overflow that field and
    # collide across ABIs. The queue carries a small patch that honors
    # PATCHWORK_VERSION_CODE/PATCHWORK_VERSION_NAME/PATCHWORK_ABI instead, so
    # the values are pinned from the upstream tag and commit count:
    #   upstream code = major << 16 | minor << 11 | commit-count << 3
    #   versionCode   = upstream code * 100 + queue revision
    #   versionName   = <major>.<minor>-patchwork
    # A single ABI is built per invocation (BUILD_ABI), so the versionCode has
    # no ABI digit and each published APK is the one this leg built.
    describe="$(git -C "$WORK" describe --tags --long 2>/dev/null || true)"
    if [[ ! "$describe" =~ ^v([0-9]+)\.([0-9]+)-([0-9]+)-g([0-9a-f]+)$ ]]; then
        die "VERSION_STYLE=pinned needs an upstream tag of the form v<major>.<minor> (git describe gave '$describe')"
    fi
    tag_major="${BASH_REMATCH[1]}"
    tag_minor="${BASH_REMATCH[2]}"
    tag_count="${BASH_REMATCH[3]}"
    (( 10#$tag_major < 16 )) \
        || die "upstream major version $tag_major does not fit the 4-bit field upstream reserves for it"
    (( 10#$tag_minor < 256 )) \
        || die "upstream minor version $tag_minor does not fit the 8-bit field upstream reserves for it"
    (( 10#$tag_count < 32 )) \
        || die "upstream is 10#$tag_count commits past v$tag_major.$tag_minor; the 5-bit count field would overflow (wait for the next upstream release)"
    UPSTREAM_CODE=$(( (10#$tag_major << 16) | (10#$tag_minor << 11) | (10#$tag_count << 3) ))
    UPSTREAM_NAME="$tag_major.$tag_minor"
    NEW_CODE=$((10#$UPSTREAM_CODE * 100 + 10#$PATCHWORK_REVISION))
    NEW_NAME="$(fallback_version_name "${UPSTREAM_NAME}-patchwork")"

    export PATCHWORK_VERSION_CODE="$NEW_CODE"
    export PATCHWORK_VERSION_NAME="$NEW_NAME"
    if [[ -n "${BUILD_ABI:-}" ]]; then
        # The version patch also narrows the ABI splits to the one being built,
        # which keeps the Go/Syncthing compilation to a single architecture.
        export PATCHWORK_ABI="$BUILD_ABI"
    fi

    echo "==> Version is pinned from the upstream tag (no file rewrite)"
    echo "    tag:         v$tag_major.$tag_minor ($tag_count commits)"
    echo "    ABI:         ${BUILD_ABI:-all}"
    echo "    versionCode: $UPSTREAM_CODE * 100 + $PATCHWORK_REVISION -> $NEW_CODE"
    echo "    versionName: $UPSTREAM_NAME -> $NEW_NAME"
else
    CODE_RE='^[[:space:]]*versionCode[[:space:]]*=[[:space:]]*([0-9]+)[[:space:]]*$'
    NAME_RE='^[[:space:]]*versionName[[:space:]]*=[[:space:]]*"([^"]*)"[[:space:]]*$'

    code_matches="$(grep -cE "$CODE_RE" "$VERSION_PATH" || true)"
    [[ "$code_matches" -eq 1 ]] \
        || die "expected exactly one versionCode line in $VERSION_FILE, found $code_matches"
    name_matches="$(grep -cE "$NAME_RE" "$VERSION_PATH" || true)"
    [[ "$name_matches" -eq 1 ]] \
        || die "expected exactly one versionName line in $VERSION_FILE, found $name_matches"

    UPSTREAM_CODE="$(sed -nE "s/${CODE_RE}/\1/p" "$VERSION_PATH")"
    UPSTREAM_NAME="$(sed -nE "s/${NAME_RE}/\1/p" "$VERSION_PATH")"
    [[ "$UPSTREAM_CODE" =~ ^[0-9]+$ ]] || die "could not parse versionCode from $VERSION_FILE"
    [[ -n "$UPSTREAM_NAME" ]] || die "could not parse versionName from $VERSION_FILE"

    NEW_CODE=$((10#$UPSTREAM_CODE * 100 + 10#$PATCHWORK_REVISION))
    if [[ "$UPSTREAM_NAME" == *-patchwork ]]; then
        NEW_NAME="$UPSTREAM_NAME"
    else
        NEW_NAME="$UPSTREAM_NAME-patchwork"
    fi
    NEW_NAME="$(fallback_version_name "$NEW_NAME")"

    echo "==> Rewriting $VERSION_FILE"
    echo "    versionCode: $UPSTREAM_CODE -> $NEW_CODE"
    echo "    versionName: $UPSTREAM_NAME -> $NEW_NAME"

    tmp="$(mktemp "${VERSION_PATH}.XXXXXX")"
    awk -v code="$NEW_CODE" -v name="$NEW_NAME" '
        /^[[:space:]]*versionCode[[:space:]]*=[[:space:]]*[0-9]+[[:space:]]*$/ {
            match($0, /^[[:space:]]*/)
            print substr($0, 1, RLENGTH) "versionCode = " code
            next
        }
        /^[[:space:]]*versionName[[:space:]]*=[[:space:]]*"[^"]*"[[:space:]]*$/ {
            match($0, /^[[:space:]]*/)
            print substr($0, 1, RLENGTH) "versionName = \"" name "\""
            next
        }
        { print }
    ' "$VERSION_PATH" >"$tmp"
    chmod --reference="$VERSION_PATH" "$tmp"
    mv "$tmp" "$VERSION_PATH"

    grep -qE "^[[:space:]]*versionCode[[:space:]]*=[[:space:]]*${NEW_CODE}[[:space:]]*$" "$VERSION_PATH" \
        || die "versionCode rewrite failed in $VERSION_FILE"
    grep -qF "versionName = \"$NEW_NAME\"" "$VERSION_PATH" \
        || die "versionName rewrite failed in $VERSION_FILE"
fi

print_result() {
    echo "PATCHWORK_RESULT_app=$APP"
    echo "PATCHWORK_RESULT_project=$PROJECT_NAME"
    # upstream_commit is the commit the APK was actually built from; on a
    # fallback build it is older than upstream_head, and upstream_fallback=1
    # tells the publisher not to record head as successfully built.
    echo "PATCHWORK_RESULT_upstream_head=$UPSTREAM_HEAD"
    echo "PATCHWORK_RESULT_upstream_commit=$UPSTREAM_SHA"
    echo "PATCHWORK_RESULT_upstream_fallback=$FALLBACK_USED"
    echo "PATCHWORK_RESULT_patch_count=${#PATCHES[@]}"
    if (( ${#KEPT_ABIS[@]} > 0 )); then
        echo "PATCHWORK_RESULT_abis=$(IFS=,; printf '%s' "${KEPT_ABIS[*]}")"
    fi
    echo "PATCHWORK_RESULT_version_code=$NEW_CODE"
    echo "PATCHWORK_RESULT_version_name=$NEW_NAME"
    echo "PATCHWORK_RESULT_worktree=$WORK"
}

if [[ "$NO_BUILD" -eq 1 ]]; then
    echo "==> Patches applied (build skipped: --no-build)"
    print_result
    exit 0
fi

# --- Build -----------------------------------------------------------------

DEFAULT_TOOLCHAIN="$ROOT/.toolchain"
if [[ -z "${ANDROID_HOME:-}" && -d "$DEFAULT_TOOLCHAIN/android-sdk" ]]; then
    export ANDROID_HOME="$DEFAULT_TOOLCHAIN/android-sdk"
fi
if [[ -z "${ANDROID_USER_HOME:-}" && -d "$DEFAULT_TOOLCHAIN/android-home" ]]; then
    export ANDROID_USER_HOME="$DEFAULT_TOOLCHAIN/android-home"
fi
if [[ -z "${GRADLE_USER_HOME:-}" && -d "$DEFAULT_TOOLCHAIN/gradle-home" ]]; then
    export GRADLE_USER_HOME="$DEFAULT_TOOLCHAIN/gradle-home"
fi

KEYSTORE="${PATCHWORK_KEYSTORE_FILE:-$ROOT/signing/patchwork-test.jks}"
[[ -f "$KEYSTORE" ]] || die "keystore not found: $KEYSTORE (set PATCHWORK_KEYSTORE_FILE)"
KEYSTORE="$(cd "$(dirname "$KEYSTORE")" && pwd)/$(basename "$KEYSTORE")"
STORE_PASSWORD="${PATCHWORK_STORE_PASSWORD:-patchwork123}"
KEY_ALIAS="${PATCHWORK_KEY_ALIAS:-patchwork}"
KEY_PASSWORD="${PATCHWORK_KEY_PASSWORD:-patchwork123}"

if [[ "$SIGNING_STYLE" == "expenses" ]]; then
    # Upstream reads app/keystore/android_keystore.jks and only enables the
    # release signing config when SIGNING_STORE_PASSWORD is present.
    mkdir -p "$WORK/app/keystore"
    cp "$KEYSTORE" "$WORK/app/keystore/android_keystore.jks"
    export SIGNING_STORE_PASSWORD="$STORE_PASSWORD"
    export SIGNING_KEY_ALIAS="$KEY_ALIAS"
    export SIGNING_KEY_PASSWORD="$KEY_PASSWORD"
elif [[ "$SIGNING_STYLE" == "screentime" ]]; then
    export ANDROID_KEY_STORE_FILE="$KEYSTORE"
    export ANDROID_KEY_STORE_PASSWORD="$STORE_PASSWORD"
    export ANDROID_KEY_ALIAS="$KEY_ALIAS"
    export ANDROID_KEY_PASSWORD="$KEY_PASSWORD"
elif [[ "$SIGNING_STYLE" == "fcitx5" ]]; then
    # build-logic ProjectExtensions.fromProjectEnv(): the release signing config
    # only exists when SIGN_KEY_FILE (or SIGN_KEY_BASE64) is present. Upstream
    # uses a single SIGN_KEY_PWD for both the keystore and the key.
    [[ "$KEY_PASSWORD" == "$STORE_PASSWORD" ]] \
        || die "fcitx5 signing needs PATCHWORK_KEY_PASSWORD == PATCHWORK_STORE_PASSWORD (upstream exposes one SIGN_KEY_PWD)"
    export SIGN_KEY_FILE="$KEYSTORE"
    export SIGN_KEY_PWD="$STORE_PASSWORD"
    export SIGN_KEY_ALIAS="$KEY_ALIAS"
elif [[ "$SIGNING_STYLE" == "gadgetbridge" ]]; then
    # Upstream does not sign the release build, so the patch queue reads the
    # keystore from PATCHWORK_SIGN_* and creates the signing config itself.
    export PATCHWORK_SIGN_KEYSTORE="$KEYSTORE"
    export PATCHWORK_SIGN_STORE_PASSWORD="$STORE_PASSWORD"
    export PATCHWORK_SIGN_KEY_ALIAS="$KEY_ALIAS"
    export PATCHWORK_SIGN_KEY_PASSWORD="$KEY_PASSWORD"
elif [[ "$SIGNING_STYLE" == "basicsync" ]]; then
    # BasicSync reads RELEASE_KEYSTORE and friends from the environment and
    # only enables the release signing config when the keystore is set.
    export RELEASE_KEYSTORE="$KEYSTORE"
    export RELEASE_KEYSTORE_PASSPHRASE="$STORE_PASSWORD"
    export RELEASE_KEY_ALIAS="$KEY_ALIAS"
    export RELEASE_KEY_PASSPHRASE="$KEY_PASSWORD"
elif [[ "$SIGNING_STYLE" == "tailscale" ]]; then
    # Tailscale's release build is unsigned. The KEEP_ABIS block below strips
    # the extra ABIs, aligns the APK and signs it with the patchwork key; no
    # Gradle signing configuration is needed here.
    :
else
    die "unknown SIGNING_STYLE '$SIGNING_STYLE' in $CONF"
fi

# fcitx5-android compiles C++ from submodules (~450 MB with the shallow
# `prebuilt`); the patch queue itself never touches them. Doing this here (and
# not before `git am`) keeps `--no-build` from downloading them. Unset for the
# Gradle-only apps.
if [[ "${SUBMODULES:-}" == "recursive" ]]; then
    echo "==> Initializing submodules (recursive)"
    git -C "$WORK" submodule update --init --recursive
fi

GRADLE_DIR="${GRADLE_DIR:-.}"
if [[ "${VERSION_STYLE:-gradle}" == "tailscale" ]]; then
    # Tailscale's Android app consumes android/libs/libtailscale.aar, which is
    # built by gomobile and then stripped by the upstream Makefile. Do this
    # before Gradle so assembleRelease can package it.
    echo "==> Building libtailscale AAR (Go/gomobile)"
    (
        cd "$WORK"
        make -j12 libtailscale VERSION_CODE_BASE="$NEW_CODE"
    ) || die "libtailscale build failed"
fi

echo "==> Building $GRADLE_TASK"
chmod +x "$WORK/$GRADLE_DIR/gradlew"
# Maven Central rate-limits the shared GitHub runner egress with HTTP 429, which
# aborts dependency resolution before any task runs. That is transient, so retry
# the whole invocation a couple of times with a growing pause instead of going
# red (and instead of pointing Gradle at third-party mirrors, which can serve
# incomplete metadata).
gradle_log="$(mktemp)"
attempt=1
while :; do
    set +e
    (
        cd "$WORK/$GRADLE_DIR"
        if [[ "${VERSION_STYLE:-gradle}" == "tailscale" ]]; then
            ./gradlew "$GRADLE_TASK" \
                --no-daemon \
                --stacktrace \
                --max-workers=12 \
                -PVERSION_CODE_BASE="$NEW_CODE"
        else
            ./gradlew "$GRADLE_TASK" \
                --no-daemon \
                --stacktrace
        fi
    ) 2>&1 | tee "$gradle_log"
    rc=${PIPESTATUS[0]}
    set -e
    if (( rc == 0 )); then
        rm -f "$gradle_log"
        break
    fi
    if (( attempt >= 3 )) || ! grep -qiE 'status code 429|Too Many Requests|Could not download|Could not resolve all artifacts|Could not GET' "$gradle_log"; then
        rm -f "$gradle_log"
        exit "$rc"
    fi
    delay=$(( attempt * 30 ))
    echo "==> Gradle dependency resolution failed transiently (attempt ${attempt}/3); retrying in ${delay}s" >&2
    sleep "$delay"
    attempt=$(( attempt + 1 ))
done

APK_DIR="$WORK/$APK_SUBDIR"

find_build_tool() {
    local tool="$1" candidate
    if candidate="$(command -v "$tool" 2>/dev/null)" && [[ -n "$candidate" ]]; then
        printf '%s\n' "$candidate"
        return 0
    fi
    if [[ -n "${ANDROID_HOME:-}" && -d "$ANDROID_HOME/build-tools" ]]; then
        candidate="$(find "$ANDROID_HOME/build-tools" -mindepth 2 -maxdepth 2 -type f -name "$tool" | sort -V | tail -n 1)"
        if [[ -n "$candidate" ]]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    fi
    return 1
}

APKSIGNER="$(find_build_tool apksigner)" || die "apksigner not found (set ANDROID_HOME)"
AAPT="$(find_build_tool aapt)" || die "aapt not found (set ANDROID_HOME)"

# Apps that build per-ABI split APKs (no universal APK) select the one ABI this
# run built, so a stray APK from another ABI is never picked up.
APK_FIND_NAME='*.apk'
if [[ -n "${BUILD_ABI:-}" ]]; then
    APK_FIND_NAME="*-${BUILD_ABI}-release.apk"
fi
if [[ "$SIGNING_STYLE" == "tailscale" ]]; then
    # Tailscale's release build is unsigned upstream; it is signed after the
    # KEEP_ABIS strip below.
    mapfile -t APKS < <(find "$APK_DIR" -maxdepth 1 -type f -name "$APK_FIND_NAME" | LC_ALL=C sort)
else
    mapfile -t APKS < <(find "$APK_DIR" -maxdepth 1 -type f -name "$APK_FIND_NAME" ! -name '*-unsigned.apk' | LC_ALL=C sort)
fi
[[ ${#APKS[@]} -gt 0 ]] || die "build succeeded but no APK was found in $APK_SUBDIR (filter: $APK_FIND_NAME)"
APK_PATH="${APKS[0]}"

DEST="$OUT/${APK_NAME_PREFIX}-${NEW_NAME}${APK_NAME_SUFFIX:+-$APK_NAME_SUFFIX}.apk"
cp "$APK_PATH" "$DEST"
echo "==> APK: $DEST"

# --- ARM ABI policy --------------------------------------------------------
# Expenses and ScreenTime package prebuilt native libraries for four ABIs. When
# apps/<app>/app.conf sets KEEP_ABIS (arm64-v8a armeabi-v7a), strip
# the other lib/<abi>/ trees and then re-align and re-sign the APK: removing
# entries invalidates the Gradle signature. The package name and versionCode are
# untouched, so the versionCode bump that ships the ARM-only binary comes from
# the apps/<app> commit count above.
if [[ -n "${KEEP_ABIS:-}" ]]; then
    read -r -a WANTED_ABIS <<<"$KEEP_ABIS"
    mapfile -t APK_ABIS < <(unzip -Z1 "$DEST" 2>/dev/null | sed -n 's#^lib/\([^/]*\)/.*#\1#p' | LC_ALL=C sort -u)
    if (( ${#APK_ABIS[@]} == 0 )); then
        echo "WARNING: KEEP_ABIS='$KEEP_ABIS' is set but $APP has no lib/<abi>/ entries; nothing to strip" >&2
    else
        remove=()
        for abi in "${APK_ABIS[@]}"; do
            keep=0
            for wanted in "${WANTED_ABIS[@]}"; do
                [[ "$abi" == "$wanted" ]] && keep=1
            done
            if (( keep == 1 )); then
                KEPT_ABIS+=("$abi")
            else
                remove+=("lib/$abi/*")
            fi
        done
        if (( ${#remove[@]} > 0 )) || [[ "$SIGNING_STYLE" == "tailscale" ]]; then
            if (( ${#remove[@]} > 0 )); then
                command -v zip >/dev/null 2>&1 \
                    || die "zip is required to strip non-ARM ABIs from $(basename "$DEST")"
                echo "==> Stripping non-ARM ABIs: ${remove[*]}"
                zip -q -d "$DEST" "${remove[@]}"
            fi
            # Realign the remaining uncompressed .so files to 16 KB pages (what
            # AGP 8.5+ and Android 15 expect) and sign v2/v3 only: minSdk is
            # above 24, so a v1 JAR signature would just add ~270 KB.
            ZIPALIGN="$(find_build_tool zipalign)" || die "zipalign not found (set ANDROID_HOME)"
            align_tmp="$(mktemp "$OUT/.apk-align.XXXXXX")"
            sign_tmp="$(mktemp "$OUT/.apk-sign.XXXXXX")"
            "$ZIPALIGN" -f -P 16 4 "$DEST" "$align_tmp"
            "$APKSIGNER" sign \
                --ks "$KEYSTORE" --ks-pass "pass:$STORE_PASSWORD" \
                --key-pass "pass:$KEY_PASSWORD" --ks-key-alias "$KEY_ALIAS" \
                --v1-signing-enabled false --v2-signing-enabled true --v3-signing-enabled true \
                --out "$sign_tmp" "$align_tmp"
            mv -f "$sign_tmp" "$DEST"
            rm -f "$align_tmp"
            echo "==> Re-signed $(basename "$DEST") after stripping/preparing"
            mapfile -t REMAINING_ABIS < <(unzip -Z1 "$DEST" | sed -n 's#^lib/\([^/]*\)/.*#\1#p' | LC_ALL=C sort -u)
            for abi in "${REMAINING_ABIS[@]}"; do
                keep=0
                for wanted in "${WANTED_ABIS[@]}"; do
                    [[ "$abi" == "$wanted" ]] && keep=1
                done
                (( keep == 1 )) || die "APK still contains non-ARM lib/$abi/ after stripping"
            done
            "$ZIPALIGN" -c -P 16 4 "$DEST" || die "APK is not 16 KB aligned after re-signing"
            "$APKSIGNER" verify "$DEST" || die "APK signature is invalid after re-signing"
        fi
    fi
fi

echo "==> Verifying APK signature"
"$APKSIGNER" verify --print-certs "$DEST"

echo "==> Verifying APK metadata"
BADGING="$("$AAPT" dump badging "$DEST")"
ACTUAL_PACKAGE="$(printf '%s\n' "$BADGING" | sed -nE "s/^package: name='([^']*)'.*/\1/p")"
ACTUAL_CODE="$(printf '%s\n' "$BADGING" | sed -nE "s/^package: name='[^']*' versionCode='([0-9]+)'.*/\1/p")"
ACTUAL_NAME="$(printf '%s\n' "$BADGING" | sed -nE "s/^package: name='[^']*' versionCode='[0-9]+' versionName='([^']*)'.*/\1/p")"

[[ "$ACTUAL_PACKAGE" == "$PACKAGE" ]] \
    || die "APK package is '$ACTUAL_PACKAGE', expected '$PACKAGE'"
[[ "$ACTUAL_CODE" == "$NEW_CODE" ]] \
    || die "APK versionCode is '$ACTUAL_CODE', expected '$NEW_CODE'"
[[ "$ACTUAL_NAME" == "$NEW_NAME" ]] \
    || die "APK versionName is '$ACTUAL_NAME', expected '$NEW_NAME'"

SHA256="$(sha256sum "$DEST" | awk '{print $1}')"
APK_SIZE="$(stat -c %s "$DEST" 2>/dev/null || stat -f %z "$DEST")"
BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
cat >"$OUT/build-info.txt" <<INFO
app=$APP
project=$PROJECT_NAME
package=$ACTUAL_PACKAGE
upstream_url=$UPSTREAM_URL
upstream_head=$UPSTREAM_HEAD
upstream_commit=$UPSTREAM_SHA
upstream_fallback=$FALLBACK_USED
patch_count=${#PATCHES[@]}
version_code=$ACTUAL_CODE
version_name=$ACTUAL_NAME
variant=release
built_at=$BUILT_AT
apk=$(basename "$DEST")
apk_size=$APK_SIZE
sha256=$SHA256
INFO
# Only per-ABI builds carry an abi= line; the Gradle-only apps keep their
# historical build-info.txt exactly as before. Apps with KEEP_ABIS record the
# ABIs their APK actually ships (for expenses/screentime: ARM only).
if [[ -n "${BUILD_ABI:-}" ]]; then
    printf 'abi=%s\n' "$BUILD_ABI" >>"$OUT/build-info.txt"
fi
if (( ${#KEPT_ABIS[@]} > 0 )); then
    printf 'abis=%s\n' "$(IFS=,; printf '%s' "${KEPT_ABIS[*]}")" >>"$OUT/build-info.txt"
fi

echo "==> Build info"
cat "$OUT/build-info.txt"
echo "PATCHWORK_RESULT_apk=$DEST"
echo "PATCHWORK_RESULT_build_info=$OUT/build-info.txt"
print_result
