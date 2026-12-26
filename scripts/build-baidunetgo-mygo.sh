#!/usr/bin/env bash
#
# Build the BaiduNetGo Windows desktop app from the complete source tree in
# desktop/baidunetgo/ with MyGo.
#
# There is no upstream fetch, patch queue, app.conf, prepared tree or branch
# setup: the MyGo app (main.go, app/, resources/ and mygo.json) lives in
# desktop/baidunetgo/, and this script builds that checkout as-is. It does not
# run Gradle or touch Android/Flutter.
#
# Usage:
#   scripts/build-baidunetgo-mygo.sh [--out DIR] [--platform LIST] [--linux]
#                                    [--installer] [--version VER]
#                                    [--version-only]
#
# --out DIR        where the artifacts and build-info.txt are written
#                  (default: dist/baidunetgo-mygo)
# --platform LIST  comma-separated targets (default: windows/amd64); supported:
#                  windows/amd64 and linux/amd64. Also
#                  BAIDUNETGO_MYGO_PLATFORMS.
# --linux          add linux/amd64 to the targets
# --installer      also build the NSIS Windows setup; needs makensis on PATH
#                  (without it the default portable zip is built instead)
# --version VER    override the computed version (default: VERSION.REVISION)
# --version-only   print the computed version fields and exit
#
# Version scheme
# --------------
# desktop/baidunetgo/VERSION holds MAJOR.MINOR.PATCH and REVISION a decimal
# revision counter, shared with the Flutter Android/Linux build. The MyGo
# desktop build is named VERSION.REVISION (for example 0.16.1.17): bumping
# REVISION makes a newer build, a new VERSION wins over every earlier one, and
# no patch count is involved. The version is passed to mygo build with
# -version, so the binary and every artifact name carry it.
#
# Windows packaging
# -----------------
# By default the build is portable-only: mygo is run with -skip-installer and
# the exe plus its resources (and .mygo-files) are packed as
# BaiduNetGo-<version>-windows-amd64.zip. With --installer, NSIS must be
# installed; mygo writes baidunetgo-setup-<version>-amd64.exe (the slug is
# lower-case), which is copied next to the zip and left out of the portable
# archive.
#
# Requirements: Go 1.27.3+ (go.mod says 1.27.3), the go.mod tool directive for
# github.com/egoist/mygo/cmd/mygo (`go tool mygo`), zip, and a reachable module
# cache/GOPROXY. MyGo needs no cgo, so Windows is built from Linux too.
#
# Environment:
#   GOCACHE          default <repo>/.cache/go-build
#   GOMODCACHE       default <repo>/.cache/go-mod
#   BAIDUNETGO_MYGO_PLATFORMS   default windows/amd64
#   BAIDUNETGO_MYGO_VERSION     default VERSION.REVISION
#   BAIDUNETGO_MYGO_BUILD_DIR   mygo staging dir
#                               (default <repo>/.cache/baidunetgo-mygo/build)
#   BNG_DESKTOP_FEED_URL        default update feed to embed with
#                               -X internal/updates.defaultFeed=<url>; the
#                               built binaries are checked for the string
#   MYGO_LDFLAGS                passed through to `go tool mygo build`; the
#                               feed above is appended to it
#
# The desktop version is checked against the last published desktop release
# (0.10.0.97) when it is a dotted numeric version; a version that would not
# sort above it is rejected so installed apps can see the update.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$ROOT/desktop/baidunetgo"
OUT="$ROOT/dist/baidunetgo-mygo"
BUILD_DIR="${BAIDUNETGO_MYGO_BUILD_DIR:-$ROOT/.cache/baidunetgo-mygo/build}"
PLATFORMS_ARG=""
ADD_LINUX=0
INSTALLER=0
VERSION_OVERRIDE=""
VERSION_ONLY=0

usage() {
    awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "${BASH_SOURCE[0]}"
}
die() { echo "ERROR: $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --out) [[ $# -ge 2 ]] || die "--out needs a directory"; OUT="$2"; shift 2 ;;
        --platform) [[ $# -ge 2 ]] || die "--platform needs a GOOS/GOARCH list"; PLATFORMS_ARG="$2"; shift 2 ;;
        --linux) ADD_LINUX=1; shift ;;
        --installer) INSTALLER=1; shift ;;
        --version) [[ $# -ge 2 ]] || die "--version needs a version"; VERSION_OVERRIDE="$2"; shift 2 ;;
        --version-only) VERSION_ONLY=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown argument: $1 (try --help)" ;;
    esac
done

[[ -f "$WORK/main.go" ]] || die "missing $WORK/main.go; restore the MyGo desktop source under desktop/baidunetgo"
[[ -f "$WORK/mygo.json" ]] || die "missing $WORK/mygo.json"
[[ -f "$WORK/VERSION" ]] || die "missing $WORK/VERSION (expected MAJOR.MINOR.PATCH)"
[[ -f "$WORK/REVISION" ]] || die "missing $WORK/REVISION (expected a decimal revision)"
VERSION_SOURCE="$(tr -d '[:space:]' <"$WORK/VERSION")"
REVISION="$(tr -d '[:space:]' <"$WORK/REVISION")"
[[ "$VERSION_SOURCE" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] \
    || die "VERSION must be MAJOR.MINOR.PATCH, got '$VERSION_SOURCE'"
[[ "$REVISION" =~ ^[0-9]+$ ]] \
    || die "REVISION must be a decimal number, got '$REVISION'"
VERSION="${VERSION_OVERRIDE:-${BAIDUNETGO_MYGO_VERSION:-$VERSION_SOURCE.$REVISION}}"
[[ "$VERSION" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]] \
    || die "version '$VERSION' is not usable in artifact names"

# The last desktop release the feed published. A Windows build must sort above
# it, or an installed app would never see the update. Non-numeric --version
# overrides (for example a local "dev" build) are not publishable and cannot be
# compared, so only numeric versions are checked.
PUBLISHED_DESKTOP_VERSION=0.10.0.97
numeric_version_gt() {
    local a="$1" b="$2" i max av bv
    local -a ap bp
    IFS=. read -r -a ap <<<"$a"
    IFS=. read -r -a bp <<<"$b"
    max=${#ap[@]}
    (( ${#bp[@]} > max )) && max=${#bp[@]}
    for ((i = 0; i < max; i++)); do
        av="${ap[i]:-0}"
        bv="${bp[i]:-0}"
        if (( 10#$av > 10#$bv )); then return 0; fi
        if (( 10#$av < 10#$bv )); then return 1; fi
    done
    return 1
}
if [[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
    if ! numeric_version_gt "$VERSION" "$PUBLISHED_DESKTOP_VERSION"; then
        die "desktop version $VERSION is not greater than the last published desktop version $PUBLISHED_DESKTOP_VERSION (VERSION $VERSION_SOURCE, REVISION $REVISION); bump VERSION or REVISION"
    fi
fi

if (( VERSION_ONLY )); then
    printf 'VERSION_SOURCE=%s\nREVISION=%s\nVERSION=%s\n' \
        "$VERSION_SOURCE" "$REVISION" "$VERSION"
    exit 0
fi

PLATFORMS="${PLATFORMS_ARG:-${BAIDUNETGO_MYGO_PLATFORMS:-windows/amd64}}"
if (( ADD_LINUX )); then
    case ",$PLATFORMS," in
        *,linux/amd64,*) ;;
        *) PLATFORMS="$PLATFORMS,linux/amd64" ;;
    esac
fi
[[ -n "$PLATFORMS" ]] || die "no build targets; pass --platform windows/amd64"
for target in ${PLATFORMS//,/ }; do
    case "$target" in
        windows/amd64|linux/amd64) ;;
        *) die "unsupported platform '$target'; this MyGo build supports windows/amd64 and linux/amd64" ;;
    esac
done
case ",$PLATFORMS," in
    *,windows/amd64,*) WINDOWS=1 ;;
    *) WINDOWS=0 ;;
esac
if (( INSTALLER )); then
    (( WINDOWS )) || die "--installer only applies to windows/amd64, which is not in '$PLATFORMS'"
    command -v makensis >/dev/null 2>&1 \
        || die "--installer needs NSIS (makensis) on PATH; install it (apt install nsis) or build the portable zip without --installer"
fi

export GOCACHE="${GOCACHE:-$ROOT/.cache/go-build}"
export GOMODCACHE="${GOMODCACHE:-$ROOT/.cache/go-mod}"
mkdir -p "$GOCACHE" "$GOMODCACHE"

command -v go >/dev/null 2>&1 || die "go not found on PATH"
GO_VERSION_RAW="$(go env GOVERSION 2>/dev/null || go version)"
GO_SEMVER="${GO_VERSION_RAW#go}"
GO_SEMVER="${GO_SEMVER%%[!0-9.]*}"
IFS=. read -r go_major go_minor go_patch <<<"$GO_SEMVER"
go_major="${go_major:-0}"
go_minor="${go_minor:-0}"
go_patch="${go_patch:-0}"
[[ "$go_major" =~ ^[0-9]+$ && "$go_minor" =~ ^[0-9]+$ && "$go_patch" =~ ^[0-9]+$ ]] \
    || die "could not parse the Go version from '$GO_VERSION_RAW'"
if (( go_major < 1 || (go_major == 1 && (go_minor < 27 || (go_minor == 27 && go_patch < 3))) )); then
    die "Go 1.27.3 or newer is required (go.mod says go 1.27.3), found '$GO_VERSION_RAW'"
fi

# Build the tool once up front so a missing mygo module or tool directive fails
# before any output directory is touched.
MYGO_VERSION="$(cd "$WORK" && go tool mygo --version 2>&1)" \
    || die "go tool mygo is unavailable: $MYGO_VERSION
  go.mod must keep the 'tool github.com/egoist/mygo/cmd/mygo' directive and the
  module must be in GOMODCACHE or downloadable through GOPROXY."

echo "==> BaiduNetGo $VERSION ($MYGO_VERSION, Go $GO_VERSION_RAW)"
echo "==> platforms: $PLATFORMS"

case "$BUILD_DIR" in
    ""|"/") die "refusing to use '$BUILD_DIR' as the mygo staging directory" ;;
esac
rm -rf "$BUILD_DIR"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"

MYGO_ARGS=(-o "$BUILD_DIR" -platform "$PLATFORMS" -version "$VERSION")
if (( ! INSTALLER )); then
    MYGO_ARGS+=(-skip-installer)
fi

# A default update feed can be linked into the Go core the MyGo app embeds.
# MYGO_LDFLAGS is MyGo's own hook for extra -ldflags; keep any value the caller
# set and append the feed flag.
if [[ -n "${BNG_DESKTOP_FEED_URL:-}" ]]; then
    FEED_LD="-X github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/updates.defaultFeed=$BNG_DESKTOP_FEED_URL"
    export MYGO_LDFLAGS="${MYGO_LDFLAGS:+$MYGO_LDFLAGS }$FEED_LD"
    echo "==> Embedding default update feed: $BNG_DESKTOP_FEED_URL"
fi

echo "==> go tool mygo build ${MYGO_ARGS[*]}"
(
    cd "$WORK"
    # Workspace convention: build parallelism is fixed at 12 workers. MyGo
    # reads only -tags= from GOFLAGS (productionTags); every other flag passes
    # through to the `go build` MyGo runs, so -p=12 caps its compile jobs.
    GOFLAGS="${GOFLAGS:+$GOFLAGS }-p=12" CGO_ENABLED=0 go tool mygo build "${MYGO_ARGS[@]}"
)

ARTIFACTS=()

if (( WINDOWS )); then
    win_dir="$BUILD_DIR/windows-amd64"
    exe="$win_dir/BaiduNetGo.exe"
    [[ -f "$exe" ]] || die "mygo did not produce $exe"
    if command -v file >/dev/null 2>&1; then
        file "$exe" | grep -q 'x86-64' \
            || die "$(basename "$exe") is not an x86-64 executable: $(file -b "$exe")"
    fi
    if [[ -n "${BNG_DESKTOP_FEED_URL:-}" ]] \
        && ! grep -qaF -- "$BNG_DESKTOP_FEED_URL" "$exe"; then
        die "the default update feed '$BNG_DESKTOP_FEED_URL' is not linked into $exe"
    fi

    if (( INSTALLER )); then
        setup_files=("$win_dir"/*-setup-*.exe)
        [[ -e "${setup_files[0]}" ]] \
            || die "--installer was given but mygo wrote no *-setup-*.exe (is NSIS/makensis working?)"
        for f in "${setup_files[@]}"; do
            [[ -e "$f" ]] || continue
            cp -f "$f" "$OUT/"
            ARTIFACTS+=("$OUT/$(basename "$f")")
        done
    fi

    command -v zip >/dev/null 2>&1 \
        || die "zip not found on PATH; install zip to create the portable Windows archive"
    zip_path="$OUT/BaiduNetGo-$VERSION-windows-amd64.zip"
    rm -f "$zip_path"
    # The portable archive is the build directory as-is, minus the installer
    # (shipped separately when --installer was used, as upstream's release did).
    ( cd "$win_dir" && zip -qr "$zip_path" . -x '*-setup-*.exe' )
    [[ -s "$zip_path" ]] || die "failed to write $zip_path"
    ARTIFACTS+=("$zip_path")
fi

if [[ ",$PLATFORMS," == *linux/amd64* ]]; then
    lin_dir="$BUILD_DIR/linux-amd64"
    [[ -f "$lin_dir/baidunetgo" ]] || die "mygo did not produce $lin_dir/baidunetgo"
    if [[ -n "${BNG_DESKTOP_FEED_URL:-}" ]] \
        && ! grep -qaF -- "$BNG_DESKTOP_FEED_URL" "$lin_dir/baidunetgo"; then
        die "the default update feed '$BNG_DESKTOP_FEED_URL' is not linked into $lin_dir/baidunetgo"
    fi
    shopt -s nullglob
    for f in "$lin_dir"/*.tar.gz "$lin_dir"/*.deb "$lin_dir"/*.rpm; do
        [[ -e "$f" ]] || continue
        cp -f "$f" "$OUT/"
        ARTIFACTS+=("$OUT/$(basename "$f")")
    done
    shopt -u nullglob
fi

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    else
        shasum -a 256 "$1" | awk '{print $1}'
    fi
}

INFO="$OUT/build-info.txt"
{
    echo "app=baidunetgo"
    echo "project=BaiduNetGo"
    echo "kind=go-desktop-mygo"
    echo "source=desktop/baidunetgo"
    echo "version=$VERSION"
    echo "version_source=$VERSION_SOURCE"
    echo "revision=$REVISION"
    echo "platforms=$PLATFORMS"
    echo "go_version=$GO_VERSION_RAW"
    echo "mygo_version=$MYGO_VERSION"
    echo "built_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    for f in "${ARTIFACTS[@]}"; do
        printf 'file=%s size=%s sha256=%s\n' \
            "$(basename "$f")" \
            "$(stat -c %s "$f" 2>/dev/null || stat -f %z "$f")" \
            "$(sha256_of "$f")"
    done
} >"$INFO"

echo "==> Wrote:"
for f in "${ARTIFACTS[@]}"; do
    printf '    %s\n' "$f"
done
echo "==> build-info: $INFO"
