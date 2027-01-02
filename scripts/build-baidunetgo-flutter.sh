#!/usr/bin/env bash
#
# Build the BaiduNetGo Flutter desktop app (Linux and Windows bundles) and,
# for parity, the Flutter Android APK directly from the complete source tree in
# desktop/baidunetgo/.
#
# There is no upstream fetch, patch queue or prepared tree any more: the Go
# core and the Flutter UI live together in desktop/baidunetgo/, and this script
# builds that checkout as-is. The protocol layer uses baidupcs (see the source
# tree), so the version scheme is maintained here instead of being derived from
# a patch count.
#
# The UI is Flutter; the Go core runs inside the app as a c-shared library
# built by the tree's own tools scripts: tools/build-bngcore-desktop.sh for
# libbngcore.so (Linux), tools/build-bngcore-windows.sh for bngcore.dll
# (Windows, built on a Windows host), and tools/build-bngcore-android.sh for
# libbngcore.so (Android). The desktop Flutter CMake files install the library
# into the bundle.
#
# The production Android client is the Kotlin/Compose app built by
# scripts/build-baidunetgo-kotlin.sh; CI builds the Linux desktop bundle with
# --linux-only on ubuntu-24.04 and the Windows desktop bundle with
# --windows-only on windows-latest. The Flutter Android build remains for local
# parity checks.
#
# Usage:
#   scripts/build-baidunetgo-flutter.sh [--out DIR] [--linux] [--linux-only]
#                                      [--windows] [--windows-only]
#                                      [--version-only]
#
# --out DIR        where the signed APK and build-info.txt are written
#                  (default: dist/baidunetgo-flutter-android)
# --linux          also build the Linux desktop bundle (after the Android APK)
# --linux-only     build only the Linux desktop bundle (implies --linux); CI
#                  uses this and needs no BNG_BUILD_NUMBER
# --windows        also build the Windows desktop bundle (after the Android
#                  APK); `flutter build windows` requires a Windows host
# --windows-only   build only the Windows desktop bundle (implies --windows);
#                  needs no BNG_BUILD_NUMBER and must run on a Windows host
# --linux-only and --windows-only are mutually exclusive
# --version-only   print the computed version fields and exit before any
#                  toolchain/build step
#
# What it does:
#   1. reads desktop/baidunetgo/VERSION and desktop/baidunetgo/REVISION and
#      computes the desktop version VERSION.REVISION and, when the Android APK
#      is built, the Android versionCode/versionName (formula below);
#   2. writes a valid semver version into flutter/pubspec.yaml;
#   3. cross-compiles the Go core for arm64-v8a into the Flutter project's
#      jniLibs, or (for a desktop bundle) builds libbngcore.so / bngcore.dll;
#   4. runs `flutter build apk --release`, `flutter build linux` and/or
#      `flutter build windows`;
#   5. signs the APK with apksigner and the patchwork keystore, verifies the
#      signature and the package/version with aapt;
#   6. copies the APK and build-info.txt into --out and prints
#      PATCHWORK_RESULT_* lines. The Linux bundle is written to
#      BNG_LINUX_OUT (default: dist/baidunetgo-flutter-linux) as
#      BaiduNetGo-<version>-linux-amd64.tar.gz plus build-info.txt; the
#      Windows bundle is written to BNG_WINDOWS_OUT (default:
#      dist/baidunetgo-flutter-windows) as
#      BaiduNetGo-<version>-windows-amd64.zip plus build-info.txt.
#
# Version scheme
# --------------
# VERSION holds MAJOR.MINOR.PATCH (for example 0.16.1) and REVISION holds a
# decimal revision counter (for example 17). Both are maintained in the source
# tree and must be bumped by hand. The two targets use separate versions:
#
#   desktop (Linux and Windows Flutter) = MAJOR.MINOR.PATCH.REVISION
#                                         (for example 0.16.1.17)
#   Android versionCode  = VERSION_BASE * 10000 + BUILD_SEQ
#   Android versionName  = MAJOR.MINOR.PATCH.REVISION.BUILD_SEQ
#
# with:
#
#   VERSION_PART = MAJOR * 1000 + MINOR * 10 + PATCH   (MINOR 0..99, PATCH 0..9)
#   VERSION_BASE = VERSION_PART * 100 + REVISION        (REVISION 0..99)
#
# The low four digits of versionCode are the build sequence, the next two are
# the revision, and the rest is the version. Every component dominates the
# ones below it, so a new VERSION/REVISION always wins over every sequence of
# the old one, and rebuilding the same source always yields a larger
# versionCode. The scheme is capped at VERSION_PART 2099 (0.99.9, 1.99.9 or
# 2.9.9; 2.10.0 and up do not fit), REVISION 99 and BUILD_SEQ 9999, giving a
# maximum of 2,099,999,999 (below Android's 2,100,000,000 limit). The desktop
# version has no build sequence and is shared by the Linux and Windows desktop
# bundles.
#
# The last published Android build was 100097055 (0.10.0.97) and the last
# published desktop version was 0.10.0.97; this script refuses to produce a
# versionCode or desktop version that is not strictly greater than those, so a
# stale VERSION/REVISION pair cannot silently regress. To move past the caps,
# bump VERSION (which resets REVISION to 0) or rotate the scheme as a whole;
# every overflow is a hard error, never a wrapped or truncated number.
#
# BUILD_SEQ comes from BNG_BUILD_NUMBER (1..9999), which CI passes as
# github.run_number for the Android build. It is only needed when the Android
# APK is built (not with --linux-only or --windows-only). When it is not set
# locally, a per-base counter in BNG_BUILD_SEQ_STATE (default
# .cache/baidunetgo/build-seq) is incremented; it is written before the build,
# so a failed build still consumes its sequence and the next one is larger. In
# CI (GITHUB_ACTIONS set) a missing BNG_BUILD_NUMBER is an error for the
# Android build: a fresh runner has no counter, and every build would otherwise
# get the same versionCode.
#
# Environment:
#   FLUTTER_SDK               Flutter SDK (default: <repo>/.toolchain/flutter)
#   ANDROID_HOME              Android SDK (default: <repo>/.toolchain/android-sdk)
#   ANDROID_NDK_HOME          NDK (default: $ANDROID_HOME/ndk/28.0.13004108)
#   PATCHWORK_KEYSTORE_FILE   signing keystore (default: signing/patchwork-test.jks)
#   PATCHWORK_STORE_PASSWORD / PATCHWORK_KEY_ALIAS / PATCHWORK_KEY_PASSWORD
#   BNG_BUILD_NUMBER          Android 构建序号（1..9999）：同一条源码的每次
#                             构建都必须更大，CI 传 github.run_number；不传时
#                             用下面的本地计数器。--linux-only/--windows-only
#                             不需要。公式、上限和溢出行为见上。
#   BNG_BUILD_SEQ_STATE       本地计数器文件（默认 .cache/baidunetgo/build-seq）
#   BNG_ANDROID_ABIS          Android ABI 列表（默认 arm64-v8a）
#   BNG_LINUX_OUT             Linux 桌面包输出目录
#                             （默认 dist/baidunetgo-flutter-linux）
#   BNG_WINDOWS_OUT           Windows 桌面包输出目录
#                             （默认 dist/baidunetgo-flutter-windows）
#   BNG_DESKTOP_FEED_URL      Linux 与 Windows 桌面包内置的默认更新 feed
#   BNG_ANDROID_FEED_URL      Android 包内置的默认更新 feed
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$ROOT/desktop/baidunetgo"
OUT="$ROOT/dist/baidunetgo-flutter-android"
LINUX_OUT="${BNG_LINUX_OUT:-$ROOT/dist/baidunetgo-flutter-linux}"
WINDOWS_OUT="${BNG_WINDOWS_OUT:-$ROOT/dist/baidunetgo-flutter-windows}"
BUILD_LINUX=0
BUILD_WINDOWS=0
BUILD_ANDROID=1
LINUX_ONLY=0
WINDOWS_ONLY=0
VERSION_ONLY=0

# The update feed baked into the Go core. A feed set in the app's settings
# wins; when it is empty the app falls back to these. The workflow derives
# the desktop URL from the repository so forks do not point at upstream.
DESKTOP_FEED_URL="${BNG_DESKTOP_FEED_URL:-https://raw.githubusercontent.com/PILIHU2022/Software-Repo/main/desktop/baidunetgo/update.json}"
ANDROID_FEED_URL="${BNG_ANDROID_FEED_URL:-https://software.sparkzh.top/baidunetgo/update.json}"

usage() {
    awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "${BASH_SOURCE[0]}"
}
die() { echo "ERROR: $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --out) [[ $# -ge 2 ]] || die "--out needs a directory"; OUT="$2"; shift 2 ;;
        --linux) BUILD_LINUX=1; shift ;;
        --linux-only) LINUX_ONLY=1; shift ;;
        --windows) BUILD_WINDOWS=1; shift ;;
        --windows-only) WINDOWS_ONLY=1; shift ;;
        --version-only) VERSION_ONLY=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown argument: $1 (try --help)" ;;
    esac
done

if (( LINUX_ONLY && WINDOWS_ONLY )); then
    die "--linux-only and --windows-only cannot be combined: pick one desktop target per build"
fi
if (( LINUX_ONLY )); then
    if (( BUILD_WINDOWS )); then
        die "--linux-only builds only the Linux bundle; drop --windows"
    fi
    BUILD_LINUX=1
    BUILD_ANDROID=0
fi
if (( WINDOWS_ONLY )); then
    if (( BUILD_LINUX )); then
        die "--windows-only builds only the Windows bundle; drop --linux"
    fi
    BUILD_WINDOWS=1
    BUILD_ANDROID=0
fi

[[ -d "$WORK" ]] || die "source tree not found: $WORK"
# The version is maintained in the source tree, not derived from a patch queue.
VERSION_FILE="$WORK/VERSION"
REVISION_FILE="$WORK/REVISION"
[[ -f "$VERSION_FILE" ]] || die "missing $VERSION_FILE (expected MAJOR.MINOR.PATCH)"
[[ -f "$REVISION_FILE" ]] || die "missing $REVISION_FILE (expected a decimal revision)"
VERSION_SOURCE="$(tr -d '[:space:]' <"$VERSION_FILE")"
REVISION="$(tr -d '[:space:]' <"$REVISION_FILE")"
[[ "$VERSION_SOURCE" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] \
    || die "VERSION must be MAJOR.MINOR.PATCH, got '$VERSION_SOURCE'"
[[ "$REVISION" =~ ^[0-9]+$ ]] \
    || die "REVISION must be a decimal number, got '$REVISION'"

# --- Version ----------------------------------------------------------------

IFS=. read -r v_major v_minor v_patch <<<"$VERSION_SOURCE"
v_major=$((10#$v_major))
v_minor=$((10#$v_minor))
v_patch=$((10#$v_patch))
REVISION_NUM=$((10#$REVISION))

if (( v_minor > 99 || v_patch > 9 )); then
    die "VERSION $VERSION_SOURCE is out of range: minor must be 0..99 and patch 0..9"
fi
VERSION_PART=$((v_major * 1000 + v_minor * 10 + v_patch))
if (( VERSION_PART > 2099 )); then
    die "VERSION $VERSION_SOURCE is too large for the versionCode scheme (VERSION_PART $VERSION_PART > 2099; supported examples: 0.99.9, 1.99.9, 2.9.9)"
fi
if (( REVISION_NUM > 99 )); then
    die "REVISION $REVISION_NUM exceeds the maximum of 99; bump VERSION and reset REVISION"
fi

VERSION_BASE=$((VERSION_PART * 100 + REVISION_NUM))
MAX_VERSION_CODE=2100000000
BUILD_SEQ_MAX=9999

# The desktop targets (Linux and Windows Flutter bundles) carry
# VERSION.REVISION with no build sequence. They must still sort above the last
# desktop release the feed published.
DESKTOP_VERSION="$VERSION_SOURCE.$REVISION_NUM"

# The versions already published before this complete-source scheme. Both
# floors are hard checks below: a version that would sort before them would
# make installed apps refuse the update (Android) or never see it (desktop).
PUBLISHED_ANDROID_VERSION_CODE=100097055
PUBLISHED_DESKTOP_VERSION=0.10.0.97

# Return 0 when dotted numeric version $1 is strictly greater than $2.
# Missing trailing segments count as 0, so 0.10.0.97.1 > 0.10.0.97.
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

# The desktop floor is checked only when a desktop bundle is built: the
# 5-segment Android version is always larger than the 4-segment desktop
# version of the same source, so it cannot stand in for the desktop
# comparison, and an Android-only build never publishes the desktop version.
if (( BUILD_LINUX || BUILD_WINDOWS )); then
    if ! numeric_version_gt "$DESKTOP_VERSION" "$PUBLISHED_DESKTOP_VERSION"; then
        die "desktop version $DESKTOP_VERSION is not greater than the last published desktop version $PUBLISHED_DESKTOP_VERSION (VERSION $VERSION_SOURCE, REVISION $REVISION_NUM); bump VERSION or REVISION"
    fi
fi
echo "==> Desktop version $DESKTOP_VERSION = VERSION $VERSION_SOURCE, REVISION $REVISION_NUM"

# 构建序号（仅 Android），两种来源：
#   1. BNG_BUILD_NUMBER（1..9999）：CI 传 github.run_number。重跑也一定比上次大。
#   2. 没传时用按基础号分组的本地计数器（.cache/baidunetgo/build-seq）：同一
#      基础号每构建一次 +1，换了 VERSION/REVISION 从 1 重新数；构建失败也先把
#      新序号写回，所以下一次一定更大。
# 为什么不用日期 / git 提交数当回退来源：低四位只有 9999 个位置，日期放不
# 下；同一天或同一个提交重跑时这些来源又不会变大，保证不了“第二次构建更大”。
# 计数器能保证本地严格递增，要复现某次构建就显式传 BNG_BUILD_NUMBER。
# 本地计数器进不了 CI：干净的 runner 上文件不存在，序号会永远停在 1，所有构建
# 拿同一个 versionCode，因此在 GITHUB_ACTIONS 里漏传 BNG_BUILD_NUMBER 直接报错。
# --linux-only/--windows-only 不构建 Android，不读取也不消耗这个序号。
SEQ_STATE="${BNG_BUILD_SEQ_STATE:-$ROOT/.cache/baidunetgo/build-seq}"

# 结果写进 BUILD_SEQ（不用 $(...) 取返回值）：die 要能直接结束整个脚本，
# 而不是只结束一个命令替换的子 shell。
BUILD_SEQ=""
resolve_build_seq() {
    local seq=0 base="" key value
    if [[ -n "${BNG_BUILD_NUMBER:-}" ]]; then
        [[ "$BNG_BUILD_NUMBER" =~ ^[0-9]+$ ]] \
            || die "BNG_BUILD_NUMBER='$BNG_BUILD_NUMBER' is not a decimal number"
        # 10# 前缀：007 这种值不能被 bash 当成八进制。
        seq=$((10#$BNG_BUILD_NUMBER))
    elif [[ -n "${GITHUB_ACTIONS:-}" ]]; then
        die "CI must set BNG_BUILD_NUMBER (the workflow passes github.run_number): a fresh runner has no local counter, so the sequence would stay at 1 and every build would get the same versionCode"
    else
        if [[ -f "$SEQ_STATE" ]]; then
            # 只按 key=value 读，不 source：状态文件在本地磁盘上，source 会执行
            # 里面任意命令；读不懂的行忽略，下面按缺失处理。
            while IFS='=' read -r key value; do
                case "$key" in
                    base) base="$value" ;;
                    seq) seq="$value" ;;
                esac
            done <"$SEQ_STATE"
        fi
        [[ "$seq" =~ ^[0-9]+$ ]] || seq=0
        if [[ "$base" == "$VERSION_BASE" ]]; then
            seq=$((10#$seq + 1))
        else
            seq=1
        fi
        mkdir -p "$(dirname "$SEQ_STATE")"
        printf 'base=%s\nseq=%s\n' "$VERSION_BASE" "$seq" >"$SEQ_STATE"
    fi
    # 低位只有四位：序号 10000 会和下一档基础号撞号（versionCode 大小关系
    # 就乱了），所以到顶直接失败，让人换方案，而不是悄悄错下去。
    if (( seq < 1 || seq > BUILD_SEQ_MAX )); then
        die "build sequence $seq is outside 1..$BUILD_SEQ_MAX: the low four digits of the versionCode belong to the build number, so 10000 would collide with the next base. CI passes github.run_number, which grows slowly; when it reaches 10000 the scheme has to be rotated as a whole. Set BNG_BUILD_NUMBER to build a specific sequence."
    fi
    BUILD_SEQ="$seq"
}

NEW_CODE=""
NEW_NAME=""
if (( BUILD_ANDROID )); then
    resolve_build_seq
    NEW_CODE=$((VERSION_BASE * 10000 + BUILD_SEQ))
    NEW_NAME="$VERSION_SOURCE.$REVISION_NUM.$BUILD_SEQ"
    if (( NEW_CODE > MAX_VERSION_CODE )); then
        die "versionCode $NEW_CODE exceeds the Android limit $MAX_VERSION_CODE (base $VERSION_BASE + build sequence $BUILD_SEQ): VERSION_PART must stay <= 2099 and REVISION <= 99"
    fi
    if (( NEW_CODE <= PUBLISHED_ANDROID_VERSION_CODE )); then
        die "versionCode $NEW_CODE is not greater than the last published Android versionCode $PUBLISHED_ANDROID_VERSION_CODE (VERSION $VERSION_SOURCE, REVISION $REVISION_NUM); bump VERSION or REVISION"
    fi
    if ! numeric_version_gt "$NEW_NAME" "$PUBLISHED_DESKTOP_VERSION"; then
        die "Android version $NEW_NAME is not greater than the last published desktop version $PUBLISHED_DESKTOP_VERSION (VERSION $VERSION_SOURCE, REVISION $REVISION_NUM); bump VERSION or REVISION"
    fi
    echo "==> Android version $NEW_NAME ($NEW_CODE) = VERSION $VERSION_SOURCE, REVISION $REVISION_NUM, base $VERSION_BASE, build sequence $BUILD_SEQ"
fi

# 只算版本号就退出（scripts/test-baidunetgo-version.sh 用它做回归测试）：
# 版本只依赖 VERSION、REVISION 和构建序号，不需要 Flutter/NDK/签名，所以这段
# 放在工具链检查之前。
if (( VERSION_ONLY )); then
    printf 'version_source=%s\nrevision=%s\ndesktop_version=%s\n' \
        "$VERSION_SOURCE" "$REVISION_NUM" "$DESKTOP_VERSION"
    if (( BUILD_ANDROID )); then
        printf 'version_base=%s\nbuild_seq=%s\nversion_code=%s\nversion_name=%s\n' \
            "$VERSION_BASE" "$BUILD_SEQ" "$NEW_CODE" "$NEW_NAME"
    fi
    exit 0
fi

# `flutter build windows` 只能在 Windows 上运行，所以 --windows/--windows-only
# 在改写 pubspec 或检查工具链之前就拒绝其他主机（--version-only 不受影响）。
if (( BUILD_WINDOWS )); then
    HOST_OS="$(uname -s 2>/dev/null || echo unknown)"
    case "$HOST_OS" in
        MINGW*|MSYS*|CYGWIN*|*[Ww]indows*) ;;
        *) die "the Windows desktop bundle needs a Windows build host: 'flutter build windows' only runs on Windows, but this host is '$HOST_OS'. Build the Go core alone with tools/build-bngcore-windows.sh (mingw-w64 cross-compile), or run this script with --windows-only on Windows" ;;
    esac
fi

FLUTTER="$WORK/flutter"
[[ -f "$FLUTTER/pubspec.yaml" ]] || die "no Flutter project in the source tree: $FLUTTER"
if (( BUILD_ANDROID )); then
    [[ -f "$WORK/tools/build-bngcore-android.sh" ]] || die "tools/build-bngcore-android.sh missing in $WORK"
fi
if (( BUILD_LINUX )); then
    [[ -f "$WORK/tools/build-bngcore-desktop.sh" ]] || die "tools/build-bngcore-desktop.sh missing in $WORK"
fi
if (( BUILD_WINDOWS )); then
    [[ -f "$WORK/tools/build-bngcore-windows.sh" ]] || die "tools/build-bngcore-windows.sh missing in $WORK"
fi

# pubspec 只接受 MAJOR.MINOR.PATCH+build 形式的 semver；带修订和构建序号的
# 完整 versionName 通过 `flutter build apk --build-name` 传给 Android。
PUBSPEC="$FLUTTER/pubspec.yaml"
if (( BUILD_ANDROID )); then
    PUBSPEC_VERSION="$VERSION_SOURCE+$NEW_CODE"
else
    # Desktop-only builds (--linux-only/--windows-only) have no Android
    # versionCode; the revision is the build metadata. The desktop version
    # itself reaches the app via BNG_VERSION.
    PUBSPEC_VERSION="$VERSION_SOURCE+$REVISION_NUM"
fi
tmp="$(mktemp "${PUBSPEC}.XXXXXX")"
awk -v v="$PUBSPEC_VERSION" '/^version:[[:space:]]/ { print "version: " v; next } { print }' "$PUBSPEC" >"$tmp"
chmod --reference="$PUBSPEC" "$tmp"
mv "$tmp" "$PUBSPEC"
grep -qF "version: $PUBSPEC_VERSION" "$PUBSPEC" || die "version rewrite failed in $PUBSPEC"

if [[ -z "${FLUTTER_SDK:-}" && -d "$ROOT/.toolchain/flutter" ]]; then
    FLUTTER_SDK="$ROOT/.toolchain/flutter"
fi
if [[ -z "${FLUTTER_SDK:-}" ]]; then
    command -v flutter >/dev/null 2>&1 || die "flutter not found (set FLUTTER_SDK)"
    FLUTTER_BIN="$(command -v flutter)"
else
    FLUTTER_BIN="$FLUTTER_SDK/bin/flutter"
fi
[[ -x "$FLUTTER_BIN" ]] || die "flutter binary not executable: $FLUTTER_BIN"
if [[ -z "${PUB_CACHE:-}" && -d "$ROOT/.toolchain/flutter-pub-cache" ]]; then
    export PUB_CACHE="$ROOT/.toolchain/flutter-pub-cache"
fi

if (( BUILD_ANDROID )); then
    if [[ -z "${ANDROID_HOME:-}" && -d "$ROOT/.toolchain/android-sdk" ]]; then
        export ANDROID_HOME="$ROOT/.toolchain/android-sdk"
    fi
    export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
fi

# --- Go core + Flutter build -------------------------------------------------

export GOCACHE="${GOCACHE:-$ROOT/.cache/go-build}"
export GOMODCACHE="${GOMODCACHE:-$ROOT/.cache/go-mod}"
mkdir -p "$GOCACHE" "$GOMODCACHE"

SOURCE_COMMIT="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || true)"
[[ "$SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ ]] || SOURCE_COMMIT="unknown"

BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

if (( BUILD_ANDROID )); then
    # 只编进要打的 ABI：APK 用 --target-platform android-arm64，x86_64 的核心
    # 库（29 MB 未压缩）带进去只会让包大 8 MB，真机用不上。
    # shellcheck disable=SC2034
    CORE_ABIS="${BNG_ANDROID_ABIS:-arm64-v8a}"

    echo "==> Building the Go core for Android ($CORE_ABIS)"
    # shellcheck disable=SC2086
    (cd "$WORK" && BNG_UPDATE_FEED_URL="$ANDROID_FEED_URL" bash tools/build-bngcore-android.sh "" $CORE_ABIS)

    (
        cd "$FLUTTER"
        if ! "$FLUTTER_BIN" pub get --offline; then
            "$FLUTTER_BIN" pub get
        fi
        "$FLUTTER_BIN" build apk --release --target-platform android-arm64 \
            --build-name="$NEW_NAME" --build-number="$NEW_CODE" \
            --dart-define=BNG_VERSION="$NEW_NAME"
    )

    APK="$FLUTTER/build/app/outputs/flutter-apk/app-release.apk"
    [[ -f "$APK" ]] || die "release APK not found: $APK"

    # --- Sign ---------------------------------------------------------------

    KEYSTORE="${PATCHWORK_KEYSTORE_FILE:-$ROOT/signing/patchwork-test.jks}"
    [[ -f "$KEYSTORE" ]] || die "keystore not found: $KEYSTORE"
    KEYSTORE="$(cd "$(dirname "$KEYSTORE")" && pwd)/$(basename "$KEYSTORE")"
    STORE_PASSWORD="${PATCHWORK_STORE_PASSWORD:-patchwork123}"
    KEY_ALIAS="${PATCHWORK_KEY_ALIAS:-patchwork}"
    KEY_PASSWORD="${PATCHWORK_KEY_PASSWORD:-patchwork123}"

    find_build_tool() {
        local tool="$1" candidate
        if candidate="$(command -v "$tool" 2>/dev/null)" && [[ -n "$candidate" ]]; then
            printf '%s\n' "$candidate"; return 0
        fi
        if [[ -n "${ANDROID_HOME:-}" && -d "$ANDROID_HOME/build-tools" ]]; then
            candidate="$(find "$ANDROID_HOME/build-tools" -mindepth 2 -maxdepth 2 -type f -name "$tool" | sort -V | tail -n 1)"
            if [[ -n "$candidate" ]]; then printf '%s\n' "$candidate"; return 0; fi
        fi
        return 1
    }
    APKSIGNER="$(find_build_tool apksigner)" || die "apksigner not found (set ANDROID_HOME)"
    AAPT="$(find_build_tool aapt)" || die "aapt not found (set ANDROID_HOME)"

    mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
    SIGNED="$(mktemp "$OUT/.apk-signed.XXXXXX")"
    echo "==> Signing with $(basename "$KEYSTORE")"
    "$APKSIGNER" sign \
        --ks "$KEYSTORE" --ks-pass "pass:$STORE_PASSWORD" \
        --key-pass "pass:$KEY_PASSWORD" --ks-key-alias "$KEY_ALIAS" \
        --v1-signing-enabled false --v2-signing-enabled true --v3-signing-enabled true \
        --out "$SIGNED" "$APK"

    # 校验一次，并把原样输出打出来（人工核对用）。证书指纹再写进 build-info：
    # CI 配了 PATCHWORK_KEYSTORE_BASE64 之类的 secrets 时会换成另一把钥匙，这里能
    # 一眼看出它是否仍是本地测试密钥（signing/patchwork-test.jks）——不同签名不能
    # 覆盖安装，只能卸载重装，数据全丢。
    SIGNER_CERTS="$("$APKSIGNER" verify --print-certs "$SIGNED")"
    printf '%s\n' "$SIGNER_CERTS"
    SIGNER_SHA256="$(printf '%s\n' "$SIGNER_CERTS" \
        | sed -nE 's/.*certificate SHA-256 digest: *([0-9a-fA-F:]+).*/\1/p' | head -n 1 \
        | tr -d ':' | tr 'A-F' 'a-f')"
    if [[ -z "$SIGNER_SHA256" ]]; then
        echo "WARNING: could not parse the signer certificate from apksigner; build-info leaves signer_sha256 empty" >&2
        SIGNER_SHA256="unknown"
    fi
    echo "==> Signer certificate SHA-256: $SIGNER_SHA256"

    BADGING="$("$AAPT" dump badging "$SIGNED")"
    ACTUAL_PACKAGE="$(printf '%s\n' "$BADGING" | sed -nE "s/^package: name='([^']*)'.*/\1/p")"
    ACTUAL_CODE="$(printf '%s\n' "$BADGING" | sed -nE "s/^package: name='[^']*' versionCode='([0-9]+)'.*/\1/p")"
    ACTUAL_NAME="$(printf '%s\n' "$BADGING" | sed -nE "s/^package: name='[^']*' versionCode='[0-9]+' versionName='([^']*)'.*/\1/p")"
    [[ "$ACTUAL_PACKAGE" == "com.pengstem.baidunetgo" ]] || die "package is '$ACTUAL_PACKAGE'"
    [[ "$ACTUAL_CODE" == "$NEW_CODE" ]] || die "versionCode is '$ACTUAL_CODE', expected $NEW_CODE"
    [[ "$ACTUAL_NAME" == "$NEW_NAME" ]] || die "versionName is '$ACTUAL_NAME', expected $NEW_NAME"

    DEST="$OUT/BaiduNetGo-$NEW_NAME.apk"
    mv -f "$SIGNED" "$DEST"
    SHA256="$(sha256sum "$DEST" | awk '{print $1}')"
    APK_SIZE="$(stat -c %s "$DEST" 2>/dev/null || stat -f %z "$DEST")"
    cat >"$OUT/build-info.txt" <<INFO
app=baidunetgo-flutter-android
project=BaiduNetGo Flutter Android
package=com.pengstem.baidunetgo
source=desktop/baidunetgo
source_commit=$SOURCE_COMMIT
update_feed=$ANDROID_FEED_URL
version_source=$VERSION_SOURCE
revision=$REVISION_NUM
version_base=$VERSION_BASE
build_seq=$BUILD_SEQ
version_code=$ACTUAL_CODE
version_name=$ACTUAL_NAME
version=$ACTUAL_NAME
signer_sha256=$SIGNER_SHA256
built_at=$BUILT_AT
apk=$(basename "$DEST")
apk_size=$APK_SIZE
sha256=$SHA256
INFO
    cat "$OUT/build-info.txt"
    echo "PATCHWORK_RESULT_app=baidunetgo-flutter-android"
    echo "PATCHWORK_RESULT_source=desktop/baidunetgo"
    echo "PATCHWORK_RESULT_source_commit=$SOURCE_COMMIT"
    echo "PATCHWORK_RESULT_version_source=$VERSION_SOURCE"
    echo "PATCHWORK_RESULT_revision=$REVISION_NUM"
    echo "PATCHWORK_RESULT_version_base=$VERSION_BASE"
    echo "PATCHWORK_RESULT_build_seq=$BUILD_SEQ"
    echo "PATCHWORK_RESULT_version_code=$NEW_CODE"
    echo "PATCHWORK_RESULT_version_name=$NEW_NAME"
    echo "PATCHWORK_RESULT_apk=$DEST"
fi

# --- Optional Linux desktop bundle ------------------------------------------

if (( BUILD_LINUX )); then
    echo "==> Building the Linux desktop bundle"
    (cd "$WORK" && BNG_UPDATE_FEED_URL="$DESKTOP_FEED_URL" bash tools/build-bngcore-desktop.sh "$WORK/build")
    (
        cd "$FLUTTER"
        if ! "$FLUTTER_BIN" pub get --offline; then
            "$FLUTTER_BIN" pub get
        fi
        "$FLUTTER_BIN" build linux --release --dart-define=BNG_VERSION="$DESKTOP_VERSION"
    )
    BUNDLE="$FLUTTER/build/linux/x64/release/bundle"
    [[ -d "$BUNDLE" ]] || die "desktop bundle not found: $BUNDLE"
    mkdir -p "$LINUX_OUT"
    LINUX_OUT="$(cd "$LINUX_OUT" && pwd)"
    rm -rf "$LINUX_OUT/bundle"
    cp -a "$BUNDLE" "$LINUX_OUT/bundle"

    ARCHIVE_NAME="BaiduNetGo-$DESKTOP_VERSION-linux-amd64.tar.gz"
    tar -C "$FLUTTER/build/linux/x64/release" -czf "$LINUX_OUT/$ARCHIVE_NAME" bundle
    ARCHIVE_SIZE="$(stat -c %s "$LINUX_OUT/$ARCHIVE_NAME" 2>/dev/null || stat -f %z "$LINUX_OUT/$ARCHIVE_NAME")"
    ARCHIVE_SHA256="$(sha256sum "$LINUX_OUT/$ARCHIVE_NAME" | awk '{print $1}')"
    cat >"$LINUX_OUT/build-info.txt" <<INFO
app=baidunetgo-flutter-linux
project=BaiduNetGo Flutter Linux desktop
package=com.pengstem.baidunetgo
source=desktop/baidunetgo
source_commit=$SOURCE_COMMIT
update_feed=$DESKTOP_FEED_URL
version_source=$VERSION_SOURCE
revision=$REVISION_NUM
desktop_version=$DESKTOP_VERSION
version_name=$DESKTOP_VERSION
version=$DESKTOP_VERSION
built_at=$BUILT_AT
linux_archive=$ARCHIVE_NAME
linux_archive_size=$ARCHIVE_SIZE
sha256=$ARCHIVE_SHA256
INFO
    cat "$LINUX_OUT/build-info.txt"
    echo "PATCHWORK_RESULT_app=baidunetgo-flutter-linux"
    echo "PATCHWORK_RESULT_source_commit=$SOURCE_COMMIT"
    echo "PATCHWORK_RESULT_version_source=$VERSION_SOURCE"
    echo "PATCHWORK_RESULT_revision=$REVISION_NUM"
    echo "PATCHWORK_RESULT_desktop_version=$DESKTOP_VERSION"
    echo "PATCHWORK_RESULT_version=$DESKTOP_VERSION"
    echo "PATCHWORK_RESULT_version_name=$DESKTOP_VERSION"
    echo "PATCHWORK_RESULT_linux_archive=$LINUX_OUT/$ARCHIVE_NAME"
    echo "PATCHWORK_RESULT_linux_bundle=$LINUX_OUT/bundle"
fi

# --- Optional Windows desktop bundle ----------------------------------------

if (( BUILD_WINDOWS )); then
    echo "==> Building the Windows desktop bundle"
    (cd "$WORK" && BNG_UPDATE_FEED_URL="$DESKTOP_FEED_URL" bash tools/build-bngcore-windows.sh "$WORK/build")
    (
        cd "$FLUTTER"
        if ! "$FLUTTER_BIN" pub get --offline; then
            "$FLUTTER_BIN" pub get
        fi
        "$FLUTTER_BIN" build windows --release --dart-define=BNG_VERSION="$DESKTOP_VERSION"
    )
    BUNDLE="$FLUTTER/build/windows/x64/runner/Release"
    [[ -d "$BUNDLE" ]] || die "Windows bundle not found: $BUNDLE"
    [[ -f "$BUNDLE/baidunetgo.exe" ]] || die "baidunetgo.exe missing from the Windows bundle: $BUNDLE"
    # The Flutter CMake installs bngcore.dll next to the executable; fall back
    # to the freshly built copy in case a custom runner skipped the install,
    # and carry any MinGW runtime DLLs the core needs beside it.
    if [[ ! -f "$BUNDLE/bngcore.dll" ]]; then
        cp "$WORK/build/bngcore.dll" "$BUNDLE/bngcore.dll"
    fi
    for extra in "$WORK"/build/*.dll; do
        [[ -e "$extra" ]] || continue
        cp -f "$extra" "$BUNDLE/"
    done
    [[ -f "$BUNDLE/bngcore.dll" ]] || die "bngcore.dll missing from the Windows bundle: $BUNDLE"
    if ! grep -qaF -- "$DESKTOP_FEED_URL" "$BUNDLE/bngcore.dll"; then
        die "the update feed '$DESKTOP_FEED_URL' is not linked into $BUNDLE/bngcore.dll: -X ignores an unknown symbol silently, so update the -X path if internal/updates moved"
    fi
    mkdir -p "$WINDOWS_OUT"
    WINDOWS_OUT="$(cd "$WINDOWS_OUT" && pwd)"
    rm -rf "$WINDOWS_OUT/bundle"
    cp -a "$BUNDLE" "$WINDOWS_OUT/bundle"

    ARCHIVE_NAME="BaiduNetGo-$DESKTOP_VERSION-windows-amd64.zip"
    rm -f "$WINDOWS_OUT/$ARCHIVE_NAME"
    if command -v zip >/dev/null 2>&1; then
        (cd "$BUNDLE" && zip -qr "$WINDOWS_OUT/$ARCHIVE_NAME" .)
    else
        PS_BIN="$(command -v powershell.exe 2>/dev/null || command -v pwsh 2>/dev/null || true)"
        [[ -n "$PS_BIN" ]] \
            || die "neither zip nor PowerShell (Compress-Archive) is available to create $ARCHIVE_NAME"
        SRC_WIN="$BUNDLE"
        DST_WIN="$WINDOWS_OUT/$ARCHIVE_NAME"
        if command -v cygpath >/dev/null 2>&1; then
            SRC_WIN="$(cygpath -w "$BUNDLE")"
            DST_WIN="$(cygpath -w "$WINDOWS_OUT/$ARCHIVE_NAME")"
        fi
        PS_SRC="$SRC_WIN" PS_DST="$DST_WIN" "$PS_BIN" -NoProfile -NonInteractive -Command \
            'Compress-Archive -Path (Join-Path $env:PS_SRC "*") -DestinationPath $env:PS_DST -Force' \
            || die "failed to write $WINDOWS_OUT/$ARCHIVE_NAME with PowerShell Compress-Archive"
    fi
    [[ -s "$WINDOWS_OUT/$ARCHIVE_NAME" ]] || die "failed to write $WINDOWS_OUT/$ARCHIVE_NAME"
    ARCHIVE_SIZE="$(stat -c %s "$WINDOWS_OUT/$ARCHIVE_NAME" 2>/dev/null || stat -f %z "$WINDOWS_OUT/$ARCHIVE_NAME")"
    ARCHIVE_SHA256="$(sha256sum "$WINDOWS_OUT/$ARCHIVE_NAME" | awk '{print $1}')"
    cat >"$WINDOWS_OUT/build-info.txt" <<INFO
app=baidunetgo-flutter-windows
project=BaiduNetGo Flutter Windows desktop
package=com.pengstem.baidunetgo
source=desktop/baidunetgo
source_commit=$SOURCE_COMMIT
update_feed=$DESKTOP_FEED_URL
version_source=$VERSION_SOURCE
revision=$REVISION_NUM
desktop_version=$DESKTOP_VERSION
version_name=$DESKTOP_VERSION
version=$DESKTOP_VERSION
built_at=$BUILT_AT
windows_archive=$ARCHIVE_NAME
windows_archive_size=$ARCHIVE_SIZE
sha256=$ARCHIVE_SHA256
INFO
    cat "$WINDOWS_OUT/build-info.txt"
    echo "PATCHWORK_RESULT_app=baidunetgo-flutter-windows"
    echo "PATCHWORK_RESULT_source=desktop/baidunetgo"
    echo "PATCHWORK_RESULT_source_commit=$SOURCE_COMMIT"
    echo "PATCHWORK_RESULT_version_source=$VERSION_SOURCE"
    echo "PATCHWORK_RESULT_revision=$REVISION_NUM"
    echo "PATCHWORK_RESULT_desktop_version=$DESKTOP_VERSION"
    echo "PATCHWORK_RESULT_version=$DESKTOP_VERSION"
    echo "PATCHWORK_RESULT_version_name=$DESKTOP_VERSION"
    echo "PATCHWORK_RESULT_windows_archive=$WINDOWS_OUT/$ARCHIVE_NAME"
    echo "PATCHWORK_RESULT_windows_bundle=$WINDOWS_OUT/bundle"
fi
