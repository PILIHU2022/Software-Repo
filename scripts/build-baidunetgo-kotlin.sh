#!/usr/bin/env bash
#
# Build the BaiduNetGo Kotlin/Compose Android app from the complete source tree
# in desktop/baidunetgo/ and publish-ready release APK.
#
# The Android target is the Kotlin + Jetpack Compose (Material 3 Expressive)
# client in desktop/baidunetgo/android/, backed by the same Go core
# (libbngcore.so, JNI + local HTTP/JSON + SSE) as the Flutter app. Gradle only
# compiles the Kotlin/Compose modules and packages the already built .so files.
# There is no externalNativeBuild/NDK plugin: the Go core is cross-compiled
# outside Gradle by the tree's own tools/build-bngcore-android.sh, which keeps
# the Go and Kotlin build caches, toolchains and failure modes separate.
#
# Usage:
#   scripts/build-baidunetgo-kotlin.sh [--out DIR] [--version-only]
#
# --out DIR       where the signed APK and build-info.txt are written
#                 (default: dist/baidunetgo-kotlin-android)
# --version-only  print the computed version fields and exit before any
#                 toolchain/build step
#
# What it does:
#   1. reads desktop/baidunetgo/VERSION and desktop/baidunetgo/REVISION and
#      computes versionCode/versionName with the shared BaiduNetGo formula;
#   2. cross-compiles the Go core for the release ABIs into
#      android/app/src/main/jniLibs/<abi>/libbngcore.so and checks that every
#      ELF LOAD segment is 16 KB page aligned;
#   3. runs `./gradlew :app:assembleRelease --max-workers=12 -PbngVersionCode=
#      ... -PbngVersionName=...` (no clean; release only), so Gradle shows the
#      computed version instead of its local debug defaults;
#   4. zipaligns the unsigned APK for 16 KB pages and signs it with apksigner
#      and the patchwork keystore (v2 + v3; the same PATCHWORK_* semantics as
#      scripts/build-app.sh and scripts/build-baidunetgo-flutter.sh);
#   5. verifies the signature, package name, versionCode, versionName, the
#      packaged libbngcore.so and the 16 KB APK alignment with apksigner /
#      aapt2 / zipalign;
#   6. copies the APK and build-info.txt into --out and prints
#      PATCHWORK_RESULT_* lines.
#
# Version scheme
# --------------
# VERSION holds MAJOR.MINOR.PATCH (for example 0.16.1) and REVISION holds a
# decimal revision counter (for example 17). Both are maintained in the source
# tree and must be bumped by hand:
#
#   Android (this script, and the Flutter Android parity build):
#     VERSION_PART = MAJOR * 1000 + MINOR * 10 + PATCH   (MINOR 0..99, PATCH 0..9)
#     VERSION_BASE = VERSION_PART * 100 + REVISION        (REVISION 0..99)
#     versionCode  = VERSION_BASE * 10000 + BUILD_SEQ     (BUILD_SEQ 1..9999)
#     versionName  = MAJOR.MINOR.PATCH.REVISION.BUILD_SEQ
#   Desktop (Linux Flutter, Windows MyGo):
#     version      = MAJOR.MINOR.PATCH.REVISION          (no build sequence)
#
# Android and desktop versions differ by design: the Android package needs a
# strictly increasing versionCode for in-place updates, while the desktop
# feed/artifacts carry VERSION.REVISION. The Android versionName still has to
# sort above the published desktop floor (0.10.0.97). This is the same Android
# scheme as scripts/build-baidunetgo-flutter.sh: the Android versionCode shares
# the package com.pengstem.baidunetgo with the Flutter Android package, so
# both Android builders must agree on the formula and the floors.
# scripts/test-baidunetgo-version.sh runs the same assertions against both
# scripts (including desktop_version) so they cannot drift silently.
#
# The last published Android build was 100097055 (0.10.0.97) and the last
# published desktop version was 0.10.0.97; this script refuses to produce a
# versionCode or Android versionName that is not strictly greater than those,
# and hard fails on every overflow instead of wrapping or truncating.
#
# BUILD_SEQ comes from BNG_BUILD_NUMBER (1..9999), which CI passes as
# github.run_number. Only the Android builds consume it; the desktop bundles
# are versioned VERSION.REVISION. When it is not set locally, a per-base
# counter in BNG_BUILD_SEQ_STATE (default .cache/baidunetgo/build-seq) is
# incremented before the build; the Android Flutter and Kotlin builders share
# that file so local rebuilds of the same package keep increasing. In CI
# (GITHUB_ACTIONS set) a missing BNG_BUILD_NUMBER is an error.
#
# Environment:
#   ANDROID_HOME              Android SDK (default: <repo>/.toolchain/android-sdk)
#   ANDROID_USER_HOME         Android user home (default: <repo>/.toolchain/android-home)
#   GRADLE_USER_HOME          Gradle home / wrapper cache (default: <repo>/.gradle-home)
#   ANDROID_NDK_HOME          NDK (default: $ANDROID_HOME/ndk/28.0.13004108)
#   PATCHWORK_KEYSTORE_FILE   signing keystore (default: signing/patchwork-test.jks)
#   PATCHWORK_STORE_PASSWORD / PATCHWORK_KEY_ALIAS / PATCHWORK_KEY_PASSWORD
#   BNG_BUILD_NUMBER          构建序号（1..9999）：同一条源码的每次构建都必须
#                             更大，CI 传 github.run_number；不传时用下面的本地
#                             计数器。公式、上限和溢出行为见上。
#   BNG_BUILD_SEQ_STATE       本地计数器文件（默认 .cache/baidunetgo/build-seq）
#   BNG_ANDROID_ABIS          Go ABI list for the release APK (default:
#                             arm64-v8a); x86_64 can be added for an
#                             emulator build, e.g. "arm64-v8a x86_64".
#                             Fewer ABIs means fewer .so files in the APK.
#   BNG_ANDROID_FEED_URL      update feed baked into the Go core and BuildConfig
#                             (default: https://software.sparkzh.top/baidunetgo/update.json)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$ROOT/desktop/baidunetgo"
ANDROID="$WORK/android"
OUT="$ROOT/dist/baidunetgo-kotlin-android"
VERSION_ONLY=0

# The update feed baked into the Go core (-X internal/updates.defaultFeed) and
# into BuildConfig.UPDATE_FEED_URL. The Kotlin client's 设置 → 更新地址 can
# override it per install (blank restores this default); the workflow can point
# forks at their own repository.
ANDROID_FEED_URL="${BNG_ANDROID_FEED_URL:-https://software.sparkzh.top/baidunetgo/update.json}"

# Release builds only need the phone ABI by default. The x86_64 Go core is
# ~29 MB uncompressed and is only useful on emulators; BNG_ANDROID_ABIS can add
# it (space-separated) without changing the Gradle configuration.
CORE_ABIS="${BNG_ANDROID_ABIS:-arm64-v8a}"

usage() {
    awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "${BASH_SOURCE[0]}"
}
die() { echo "ERROR: $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --out) [[ $# -ge 2 ]] || die "--out needs a directory"; OUT="$2"; shift 2 ;;
        --version-only) VERSION_ONLY=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown argument: $1 (try --help)" ;;
    esac
done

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
# Keep this block in sync with scripts/build-baidunetgo-flutter.sh. Both
# builders produce the same package com.pengstem.baidunetgo and the same
# versionName, and scripts/test-baidunetgo-version.sh checks them together.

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

# The desktop version has no build sequence; Android adds BUILD_SEQ below.
DESKTOP_VERSION="$VERSION_SOURCE.$REVISION_NUM"
VERSION_BASE=$((VERSION_PART * 100 + REVISION_NUM))
MAX_VERSION_CODE=2100000000
BUILD_SEQ_MAX=9999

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

# 构建序号，两种来源：
#   1. BNG_BUILD_NUMBER（1..9999）：CI 传 github.run_number。同一个 run 里的
#      Android APK（以及 Flutter Android 对齐构建）拿同一个序号；重跑也一定
#      比上次大。桌面 Linux/Windows 用 4 段 VERSION.REVISION，不消费序号。
#   2. 没传时用按基础号分组的本地计数器（.cache/baidunetgo/build-seq）：同一
#      基础号每构建一次 +1，换了 VERSION/REVISION 从 1 重新数；构建失败也先把
#      新序号写回，所以下一次一定更大。Flutter Android 与 Kotlin Android 构建
#      共用该文件，同一台机器上交替构建同一个包也不会撞号。
# 为什么不用日期 / git 提交数当回退来源：低四位只有 9999 个位置，日期放不
# 下；同一天或同一个提交重跑时这些来源又不会变大，保证不了“第二次构建更大”。
# 本地计数器进不了 CI：干净的 runner 上文件不存在，序号会永远停在 1，所有构建
# 拿同一个 versionCode，因此在 GITHUB_ACTIONS 里漏传 BNG_BUILD_NUMBER 直接报错。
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
    die "desktop version $NEW_NAME is not greater than the last published desktop version $PUBLISHED_DESKTOP_VERSION (VERSION $VERSION_SOURCE, REVISION $REVISION_NUM); bump VERSION or REVISION"
fi
echo "==> Version $NEW_NAME ($NEW_CODE) = VERSION $VERSION_SOURCE, REVISION $REVISION_NUM, base $VERSION_BASE, build sequence $BUILD_SEQ"

# 只算版本号就退出（scripts/test-baidunetgo-version.sh 用它做回归测试）：
# 版本只依赖 VERSION、REVISION 和构建序号，不需要 SDK/NDK/Gradle/签名，所以
# 这段放在工具链检查之前。
if (( VERSION_ONLY )); then
    printf 'version_source=%s\nrevision=%s\ndesktop_version=%s\nversion_base=%s\nbuild_seq=%s\nversion_code=%s\nversion_name=%s\n' \
        "$VERSION_SOURCE" "$REVISION_NUM" "$DESKTOP_VERSION" "$VERSION_BASE" "$BUILD_SEQ" "$NEW_CODE" "$NEW_NAME"
    exit 0
fi

# --- Toolchain --------------------------------------------------------------
[[ -f "$ANDROID/gradlew" ]] || die "Gradle wrapper missing: $ANDROID/gradlew"
[[ -f "$ANDROID/app/build.gradle.kts" ]] || die "Kotlin app module missing: $ANDROID/app/build.gradle.kts"
[[ -f "$WORK/tools/build-bngcore-android.sh" ]] || die "tools/build-bngcore-android.sh missing in $WORK"
[[ -f "$ANDROID/app/src/main/AndroidManifest.xml" ]] || die "Android manifest missing in $ANDROID"

# Same local toolchain convention as scripts/build-app.sh, but the Kotlin
# project keeps its Gradle home in .gradle-home. In CI these variables are
# already exported by the workflow/actions, so the defaults are only a local
# convenience and never override the cache paths CI provides.
if [[ -z "${ANDROID_HOME:-}" && -d "$ROOT/.toolchain/android-sdk" ]]; then
    export ANDROID_HOME="$ROOT/.toolchain/android-sdk"
fi
[[ -n "${ANDROID_HOME:-}" && -d "$ANDROID_HOME" ]] \
    || die "ANDROID_HOME is not set or not a directory (set ANDROID_HOME to an Android SDK)"
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-$ANDROID_HOME}"
if [[ -z "${ANDROID_USER_HOME:-}" && -d "$ROOT/.toolchain/android-home" ]]; then
    export ANDROID_USER_HOME="$ROOT/.toolchain/android-home"
fi
if [[ -z "${GRADLE_USER_HOME:-}" && -d "$ROOT/.gradle-home" ]]; then
    export GRADLE_USER_HOME="$ROOT/.gradle-home"
fi

# Use the workspace's Go caches by default (never write into $HOME, which may
# be read-only); the workflow sets the same paths so it can cache them.
export GOCACHE="${GOCACHE:-$ROOT/.cache/go-build}"
export GOMODCACHE="${GOMODCACHE:-$ROOT/.cache/go-mod}"
mkdir -p "$GOCACHE" "$GOMODCACHE"

NDK="${ANDROID_NDK_HOME:-$ANDROID_HOME/ndk/28.0.13004108}"
[[ -d "$NDK" ]] || die "NDK not found: $NDK (install ndk;28.0.13004108 or set ANDROID_NDK_HOME)"
READELF="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf"
[[ -x "$READELF" ]] || die "llvm-readelf not found in the NDK: $READELF"
export ANDROID_NDK_HOME="$NDK"

find_build_tool() {
    local tool="$1" candidate=""
    if [[ -n "${ANDROID_HOME:-}" && -d "$ANDROID_HOME/build-tools" ]]; then
        candidate="$(find "$ANDROID_HOME/build-tools" -mindepth 2 -maxdepth 2 -type f -name "$tool" | sort -V | tail -n 1)"
    fi
    [[ -n "$candidate" ]] || return 1
    printf '%s\n' "$candidate"
}
APKSIGNER="$(find_build_tool apksigner)" || die "apksigner not found (install Android build-tools)"
AAPT2="$(find_build_tool aapt2)" || die "aapt2 not found (install Android build-tools)"
ZIPALIGN="$(find_build_tool zipalign)" || die "zipalign not found (install Android build-tools)"
command -v unzip >/dev/null 2>&1 || die "unzip not found (needed to inspect the APK)"
command -v java >/dev/null 2>&1 || die "java not found on PATH (Gradle needs a JDK, 17+)"

SOURCE_COMMIT="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || true)"
[[ "$SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ ]] || SOURCE_COMMIT="unknown"
BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# --- Go core (outside Gradle) ----------------------------------------------

echo "==> Building the Go core for Android ($CORE_ABIS)"
# shellcheck disable=SC2086
(cd "$WORK" && BNG_UPDATE_FEED_URL="$ANDROID_FEED_URL" \
    bash tools/build-bngcore-android.sh "$ANDROID/app/src/main/jniLibs" $CORE_ABIS)

# Android 15+ devices can run with 16 KB pages, which requires every PT_LOAD
# segment of a native library to be 16 KB aligned. NDK r28 already links that
# way; assert it here so a linker/flag change cannot silently ship a library
# that crashes on those devices. The APK-level alignment is checked below once
# the APK exists.
for abi in $CORE_ABIS; do
    so="$ANDROID/app/src/main/jniLibs/$abi/libbngcore.so"
    [[ -f "$so" ]] || die "Go core not built for $abi: $so"
    load_aligns="$("$READELF" -lW "$so" | awk '$1 == "LOAD" { print $NF }')"
    [[ -n "$load_aligns" ]] || die "could not read the LOAD segments of $so"
    while IFS= read -r align; do
        [[ -n "$align" ]] || continue
        if ! (( align >= 0x4000 )); then
            die "libbngcore.so for $abi is not 16 KB page aligned: LOAD segment alignment $align < 0x4000 ($so)"
        fi
    done <<<"$load_aligns"
    echo "==> libbngcore.so [$abi] LOAD alignment: $(printf '%s\n' "$load_aligns" | sort -u | tr '\n' ' ')"
done

# --- Gradle (release only, no clean) ---------------------------------------

echo "==> Building :app:assembleRelease with Gradle (--max-workers=12, no clean)"
(
    cd "$ANDROID"
    ./gradlew :app:assembleRelease --max-workers=12 \
        -PbngVersionCode="$NEW_CODE" \
        -PbngVersionName="$NEW_NAME" \
        -PbngUpdateFeedUrl="$ANDROID_FEED_URL"
)

APK_DIR="$ANDROID/app/build/outputs/apk/release"
UNSIGNED=""
for candidate in "$APK_DIR/app-release-unsigned.apk" "$APK_DIR/app-release.apk"; do
    if [[ -f "$candidate" ]]; then
        UNSIGNED="$candidate"
        break
    fi
done
if [[ -z "$UNSIGNED" ]]; then
    UNSIGNED="$(find "$APK_DIR" -maxdepth 1 -type f -name '*.apk' -printf '%T@ %p\n' 2>/dev/null \
        | sort -nr | head -n 1 | cut -d' ' -f2- || true)"
fi
[[ -n "$UNSIGNED" && -f "$UNSIGNED" ]] || die "release APK not found under $APK_DIR"
echo "==> Built unsigned APK: $UNSIGNED"

# --- Align + sign -----------------------------------------------------------

mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"

# AGP stores libbngcore.so uncompressed (useLegacyPackaging = false) but an
# unsigned release output is not guaranteed to be 16 KB page aligned; align it
# explicitly before signing. Re-aligning after signing would break the v2/v3
# signature, so this order matters.
ALIGNED="$(mktemp "$OUT/.apk-aligned.XXXXXX")"
"$ZIPALIGN" -f -P 16 4 "$UNSIGNED" "$ALIGNED" >/dev/null \
    || { rm -f "$ALIGNED"; die "zipalign -P 16 failed for $UNSIGNED"; }

KEYSTORE="${PATCHWORK_KEYSTORE_FILE:-$ROOT/signing/patchwork-test.jks}"
[[ -f "$KEYSTORE" ]] || die "keystore not found: $KEYSTORE"
KEYSTORE="$(cd "$(dirname "$KEYSTORE")" && pwd)/$(basename "$KEYSTORE")"
STORE_PASSWORD="${PATCHWORK_STORE_PASSWORD:-patchwork123}"
KEY_ALIAS="${PATCHWORK_KEY_ALIAS:-patchwork}"
KEY_PASSWORD="${PATCHWORK_KEY_PASSWORD:-patchwork123}"

SIGNED="$(mktemp "$OUT/.apk-signed.XXXXXX")"
echo "==> Signing with $(basename "$KEYSTORE") (key alias $KEY_ALIAS, v2+v3)"
if ! "$APKSIGNER" sign \
    --ks "$KEYSTORE" --ks-pass "pass:$STORE_PASSWORD" \
    --key-pass "pass:$KEY_PASSWORD" --ks-key-alias "$KEY_ALIAS" \
    --v1-signing-enabled false --v2-signing-enabled true --v3-signing-enabled true \
    --out "$SIGNED" "$ALIGNED"; then
    rm -f "$ALIGNED" "$SIGNED"
    die "apksigner sign failed"
fi
rm -f "$ALIGNED"

# --- Verify -----------------------------------------------------------------

VERIFY_OUT="$("$APKSIGNER" verify --verbose --print-certs "$SIGNED")" \
    || { rm -f "$SIGNED"; die "apksigner verify failed"; }
printf '%s\n' "$VERIFY_OUT"
printf '%s\n' "$VERIFY_OUT" | grep -q 'Verified using v2 scheme (APK Signature Scheme v2): true' \
    || { rm -f "$SIGNED"; die "the APK is not signed with APK Signature Scheme v2"; }
printf '%s\n' "$VERIFY_OUT" | grep -q 'Verified using v3 scheme (APK Signature Scheme v3): true' \
    || { rm -f "$SIGNED"; die "the APK is not signed with APK Signature Scheme v3"; }
SIGNER_SHA256="$(printf '%s\n' "$VERIFY_OUT" \
    | sed -nE 's/.*certificate SHA-256 digest: *([0-9a-fA-F:]+).*/\1/p' | head -n 1 \
    | tr -d ':' | tr 'A-F' 'a-f')"
if [[ -z "$SIGNER_SHA256" ]]; then
    echo "WARNING: could not parse the signer certificate from apksigner; build-info leaves signer_sha256 empty" >&2
    SIGNER_SHA256="unknown"
fi
echo "==> Signer certificate SHA-256: $SIGNER_SHA256"

BADGING="$("$AAPT2" dump badging "$SIGNED")"
ACTUAL_PACKAGE="$(printf '%s\n' "$BADGING" | sed -nE "s/^package: name='([^']*)'.*/\1/p")"
ACTUAL_CODE="$(printf '%s\n' "$BADGING" | sed -nE "s/^package: name='[^']*' versionCode='([0-9]+)'.*/\1/p")"
ACTUAL_NAME="$(printf '%s\n' "$BADGING" | sed -nE "s/^package: name='[^']*' versionCode='[0-9]+' versionName='([^']*)'.*/\1/p")"
[[ "$ACTUAL_PACKAGE" == "com.pengstem.baidunetgo" ]] || die "package is '$ACTUAL_PACKAGE', expected com.pengstem.baidunetgo"
[[ "$ACTUAL_CODE" == "$NEW_CODE" ]] || die "versionCode is '$ACTUAL_CODE', expected $NEW_CODE"
[[ "$ACTUAL_NAME" == "$NEW_NAME" ]] || die "versionName is '$ACTUAL_NAME', expected $NEW_NAME"

APK_ENTRIES="$(unzip -Z1 "$SIGNED")"
for abi in $CORE_ABIS; do
    printf '%s\n' "$APK_ENTRIES" | grep -qx "lib/$abi/libbngcore.so" \
        || { rm -f "$SIGNED"; die "APK is missing lib/$abi/libbngcore.so (Gradle did not package the Go core)"; }
done

# The final APK (after signing) must still be 16 KB page aligned; apksigner
# adds the signing block without moving entry data, and this proves it.
"$ZIPALIGN" -c -P 16 4 "$SIGNED" >/dev/null \
    || { rm -f "$SIGNED"; die "APK is not 16 KB page aligned: zipalign -c -P 16 4 failed"; }

DEST="$OUT/BaiduNetGo-$NEW_NAME.apk"
mv -f "$SIGNED" "$DEST"
# mktemp creates 0600 files; the published APK is a normal readable artifact.
chmod 0644 "$DEST"
SHA256="$(sha256sum "$DEST" | awk '{print $1}')"
APK_SIZE="$(stat -c %s "$DEST" 2>/dev/null || stat -f %z "$DEST")"
GO_VERSION="$(cd "$WORK" && go env GOVERSION 2>/dev/null || echo unknown)"

cat >"$OUT/build-info.txt" <<INFO
app=baidunetgo-kotlin-android
project=BaiduNetGo Kotlin Android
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
abis=$CORE_ABIS
jni_16kb_aligned=true
go_version=$GO_VERSION
signer_sha256=$SIGNER_SHA256
built_at=$BUILT_AT
apk=$(basename "$DEST")
apk_size=$APK_SIZE
sha256=$SHA256
INFO
cat "$OUT/build-info.txt"
echo "PATCHWORK_RESULT_app=baidunetgo-kotlin-android"
echo "PATCHWORK_RESULT_package=com.pengstem.baidunetgo"
echo "PATCHWORK_RESULT_source=desktop/baidunetgo"
echo "PATCHWORK_RESULT_source_commit=$SOURCE_COMMIT"
echo "PATCHWORK_RESULT_version_source=$VERSION_SOURCE"
echo "PATCHWORK_RESULT_revision=$REVISION_NUM"
echo "PATCHWORK_RESULT_version_base=$VERSION_BASE"
echo "PATCHWORK_RESULT_build_seq=$BUILD_SEQ"
echo "PATCHWORK_RESULT_version_code=$NEW_CODE"
echo "PATCHWORK_RESULT_version_name=$NEW_NAME"
echo "PATCHWORK_RESULT_abis=$CORE_ABIS"
echo "PATCHWORK_RESULT_signer_sha256=$SIGNER_SHA256"
echo "PATCHWORK_RESULT_apk=$DEST"
echo "PATCHWORK_RESULT_apk_sha256=$SHA256"
