#!/usr/bin/env bash
#
# Build the BaiduNetGo Flutter app (Android APK and, on Linux, the desktop
# bundle) on top of the same prepared tree as the other BaiduNetGo builds.
#
# The UI is Flutter; the Go core runs inside the app as libbngcore.so (a
# c-shared library built by the tree's own tools/build-bngcore-android.sh).
# The desktop variant builds tools/build-bngcore-desktop.sh and
# `flutter build linux`, whose CMake installs the library into the bundle.
#
# Usage:
#   scripts/build-baidunetgo.sh --prepare          # upstream + queue, first
#   scripts/build-baidunetgo-flutter.sh [--out DIR] [--linux] [--version-only]
#
# What it does:
#   1. computes the patchwork version from the prepared tree (the queue's base
#      number, upstream versionName x 100 + patch count, shifted left and given
#      a build sequence) and writes it into flutter/pubspec.yaml;
#   2. cross-compiles the Go core for arm64-v8a (and, with --linux, for the
#      host) into the Flutter project's jniLibs;
#   3. runs `flutter build apk --release` (or `flutter build linux`);
#   4. signs the APK with apksigner and the patchwork keystore, verifies the
#      signature and the package/version with aapt;
#   5. copies the APK and build-info.txt into --out and prints
#      PATCHWORK_RESULT_* lines.
#
# Environment:
#   FLUTTER_SDK               Flutter SDK (default: <repo>/.toolchain/flutter)
#   ANDROID_HOME              Android SDK (default: <repo>/.toolchain/android-sdk)
#   ANDROID_NDK_HOME          NDK (default: $ANDROID_HOME/ndk/28.0.13004108)
#   PATCHWORK_KEYSTORE_FILE   signing keystore (default: signing/patchwork-test.jks)
#   PATCHWORK_STORE_PASSWORD / PATCHWORK_KEY_ALIAS / PATCHWORK_KEY_PASSWORD
#   BNG_BUILD_NUMBER          构建序号（1..999）：同一条补丁队列的每次构建都必须
#                             更大，CI 传 github.run_number；不传时用下面的本地
#                             计数器。细节和上限见 docs/FLUTTER.md 第 9 节。
#   BNG_BUILD_SEQ_STATE       本地计数器文件（默认 .cache/baidunetgo/build-seq）
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$ROOT/.cache/work/baidunetgo"
PREPARED="$WORK/.patchwork-prepared"
OUT="$ROOT/dist/baidunetgo-flutter-android"
BUILD_LINUX=0
VERSION_ONLY=0

usage() {
    awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "${BASH_SOURCE[0]}"
}
die() { echo "ERROR: $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --out) [[ $# -ge 2 ]] || die "--out needs a directory"; OUT="$2"; shift 2 ;;
        --linux) BUILD_LINUX=1; shift ;;
        --version-only) VERSION_ONLY=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown argument: $1 (try --help)" ;;
    esac
done

[[ -f "$PREPARED" ]] || die "no prepared tree; run scripts/build-baidunetgo.sh --prepare first"
# shellcheck source=/dev/null
source "$PREPARED"
[[ "${patch_count:-}" =~ ^[0-9]+$ ]] || die "prepared state has no usable patch_count"

FLUTTER="$WORK/flutter"
[[ -f "$FLUTTER/pubspec.yaml" ]] || die "no Flutter project in the prepared tree: $FLUTTER (does the queue include 0057/0058?)"
[[ -f "$WORK/tools/build-bngcore-android.sh" ]] || die "tools/build-bngcore-android.sh missing in the prepared tree"
# --- Version ----------------------------------------------------------------

MYGO_JSON="$WORK/mygo.json"
[[ -f "$MYGO_JSON" ]] || die "no mygo.json in the prepared tree: $MYGO_JSON"
UPSTREAM_NAME="$(sed -nE 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"([^"]*)".*/\1/p' "$MYGO_JSON" | head -n 1)"
[[ -n "$UPSTREAM_NAME" ]] || die "could not read the version from $MYGO_JSON"
IFS=. read -r v_major v_minor v_patch <<<"$UPSTREAM_NAME"
[[ "$v_major" =~ ^[0-9]+$ && "$v_minor" =~ ^[0-9]+$ && "$v_patch" =~ ^[0-9]+$ ]] \
    || die "unsupported upstream version: $UPSTREAM_NAME"
if (( 10#$patch_count > 99 )); then
    die "patch_count=$patch_count exceeds the maximum of 99"
fi
UPSTREAM_CODE=$((10#$v_major * 10000 + 10#$v_minor * 100 + 10#$v_patch))

# versionCode = 队列基础号 x 1000 + 构建序号。
#
# 基础号仍用原来的公式（upstream_code x 100 + patch_count），别的应用、F-Droid
# feed 和 README 都按这个数认版本（803 x 100 + 58 = 80358），改公式会让已发布
# APK 之间“谁新谁旧”重新排序。这里只把基础号整体左移三位，低三位留给构建序号：
#
#   0.8.3 / 58 补丁：base 80358 -> 80358001、80358002、…（同一队列重建）
#   0.9.1 / 58 补丁：base 90158 -> 90158001、90158002、…（另一条队列）
#
# 基础号每变一次至少 +1（补丁数 +1 -> +1；上游补丁号 +1 -> upstream_code +1，
# 基础号 +100；上游小版本 +1 -> +10,000），而序号最大 999，所以换队列永远压过
# 旧队列的序号。上限 2,100,000,000（Android 与 F-Droid 的 versionCode 封顶），
# 也就是基础号 ≤ 2,100,000、upstream_code ≤ 20,999（上游 2.9.99 及以下；
# major*10000+minor*100 的编码让 2.10.0 起越界）。越界时下面明确报错，而不是
# 悄悄回绕成负数。patch_count 上限仍是 99（和 build-app.sh 一致）。
BASE_CODE=$((UPSTREAM_CODE * 100 + 10#$patch_count))
MAX_VERSION_CODE=2100000000
BUILD_SEQ_MAX=999

# 构建序号，两种来源：
#   1. BNG_BUILD_NUMBER（1..999）：CI 传 github.run_number。同一个 run 里的
#      Android APK 和 Linux bundle 拿同一个序号；重跑同一条队列也一定比上次大。
#   2. 没传时用按基础号分组的本地计数器（.cache/baidunetgo/build-seq）：同一
#      队列每构建一次 +1，换了队列（基础号变了）从 1 重新数；构建失败也先把
#      新序号写回，所以下一次一定更大。
# 为什么不用日期 / git 提交数当回退来源：低三位只有 999 个位置，YYMMDD 是 6 位放
# 不下；同一天或同一个提交重跑时这些来源又不会变大，保证不了“第二次构建更大”。
# 计数器能保证本地严格递增，要复现某次构建就显式传 BNG_BUILD_NUMBER。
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
        die "CI must set BNG_BUILD_NUMBER (both workflows pass github.run_number): a fresh runner has no local counter, so the sequence would stay at 1 and every build would get the same versionCode"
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
        if [[ "$base" == "$BASE_CODE" ]]; then
            seq=$((10#$seq + 1))
        else
            seq=1
        fi
        mkdir -p "$(dirname "$SEQ_STATE")"
        printf 'base=%s\nseq=%s\n' "$BASE_CODE" "$seq" >"$SEQ_STATE"
    fi
    # 低位只有三位：序号 1000 会和下一条队列的 0 撞号（versionCode 大小关系
    # 就乱了），所以到顶直接失败，让人换方案，而不是悄悄错下去。
    if (( seq < 1 || seq > BUILD_SEQ_MAX )); then
        die "build sequence $seq is outside 1..$BUILD_SEQ_MAX: the low three digits of the versionCode belong to the build number, so 1000 would collide with the next queue's code. CI passes github.run_number, which grows slowly; when it reaches 1000 the scheme has to be rotated as a whole (see docs/FLUTTER.md section 9). Set BNG_BUILD_NUMBER to build a specific sequence."
    fi
    BUILD_SEQ="$seq"
}

resolve_build_seq
NEW_CODE=$((BASE_CODE * 1000 + BUILD_SEQ))
if (( NEW_CODE > MAX_VERSION_CODE )); then
    die "versionCode $NEW_CODE exceeds the Android limit $MAX_VERSION_CODE (base $BASE_CODE + build sequence $BUILD_SEQ): the three-digit sequence leaves room for upstream_code <= 20,999 (upstream 2.9.99 or lower; 2.10.0 and up do not fit), but this upstream is $UPSTREAM_NAME"
fi
# versionName 也带构建序号（0.8.3-patchwork.42）：Android 设置和 F-Droid 里都
# 看得见，用户报“装的是哪次构建”时不用再猜；versionCode 仍是低三位的序号。
NEW_NAME="$UPSTREAM_NAME-patchwork.$BUILD_SEQ"
echo "==> Version $NEW_NAME ($NEW_CODE) = base $BASE_CODE + build sequence $BUILD_SEQ, from upstream $UPSTREAM_NAME"

PUBSPEC="$FLUTTER/pubspec.yaml"
tmp="$(mktemp "${PUBSPEC}.XXXXXX")"
awk -v v="$NEW_NAME+$NEW_CODE" '/^version:[[:space:]]/ { print "version: " v; next } { print }' "$PUBSPEC" >"$tmp"
chmod --reference="$PUBSPEC" "$tmp"
mv "$tmp" "$PUBSPEC"
grep -qE "^version:[[:space:]]*$NEW_NAME\+$NEW_CODE$" "$PUBSPEC" || die "version rewrite failed in $PUBSPEC"

# 只算版本号就退出（scripts/test-baidunetgo-version.sh 用它做回归测试）：
# 版本只依赖 mygo.json、补丁数和构建序号，不需要 Flutter/NDK/签名，所以这段
# 放在工具链检查之前。
if (( VERSION_ONLY )); then
    printf 'version_name=%s\nversion_code=%s\nversion_base=%s\nbuild_seq=%s\n' \
        "$NEW_NAME" "$NEW_CODE" "$BASE_CODE" "$BUILD_SEQ"
    exit 0
fi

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
if [[ -z "${ANDROID_HOME:-}" && -d "$ROOT/.toolchain/android-sdk" ]]; then
    export ANDROID_HOME="$ROOT/.toolchain/android-sdk"
fi
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
export PUB_CACHE="${PUB_CACHE:-$ROOT/.toolchain/flutter-pub-cache}"
[[ -d "$PUB_CACHE" ]] && export PUB_CACHE

# --- Go core + Flutter build -------------------------------------------------

# shellcheck disable=SC2034
CORE_ABIS="${BNG_ANDROID_ABIS:-arm64-v8a}"

export GOCACHE="${GOCACHE:-$ROOT/.cache/go-build}"
export GOMODCACHE="${GOMODCACHE:-$ROOT/.cache/go-mod}"
mkdir -p "$GOCACHE" "$GOMODCACHE"

# 只编进要打的 ABI：APK 用 --target-platform android-arm64，x86_64 的核心
# 库（29 MB 未压缩）带进去只会让包大 8 MB，真机用不上。
echo "==> Building the Go core for Android ($CORE_ABIS)"
# shellcheck disable=SC2086
(cd "$WORK" && bash tools/build-bngcore-android.sh "" $CORE_ABIS)

(
    cd "$FLUTTER"
    if ! "$FLUTTER_BIN" pub get --offline; then
        "$FLUTTER_BIN" pub get
    fi
    "$FLUTTER_BIN" build apk --release --target-platform android-arm64 \
        --dart-define=BNG_VERSION="$NEW_NAME"
)

APK="$FLUTTER/build/app/outputs/flutter-apk/app-release.apk"
[[ -f "$APK" ]] || die "release APK not found: $APK"

# --- Sign -------------------------------------------------------------------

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
BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
cat >"$OUT/build-info.txt" <<INFO
app=baidunetgo-flutter-android
project=BaiduNetGo Flutter Android
package=com.pengstem.baidunetgo
upstream_url=https://github.com/pengstem/baidunetgo
upstream_head=$upstream_head
upstream_commit=$upstream_commit
upstream_fallback=$upstream_fallback
patch_count=$patch_count
version_base=$BASE_CODE
build_seq=$BUILD_SEQ
version_code=$ACTUAL_CODE
version_name=$ACTUAL_NAME
signer_sha256=$SIGNER_SHA256
built_at=$BUILT_AT
apk=$(basename "$DEST")
apk_size=$APK_SIZE
sha256=$SHA256
INFO
cat "$OUT/build-info.txt"
echo "PATCHWORK_RESULT_app=baidunetgo-flutter-android"
echo "PATCHWORK_RESULT_version_base=$BASE_CODE"
echo "PATCHWORK_RESULT_build_seq=$BUILD_SEQ"
echo "PATCHWORK_RESULT_version_code=$NEW_CODE"
echo "PATCHWORK_RESULT_version_name=$NEW_NAME"
echo "PATCHWORK_RESULT_apk=$DEST"

# --- Optional Linux desktop bundle ------------------------------------------

if [[ "$BUILD_LINUX" == 1 ]]; then
    echo "==> Building the Linux desktop bundle"
    (cd "$WORK" && bash tools/build-bngcore-desktop.sh "$WORK/build")
    (
        cd "$FLUTTER"
        "$FLUTTER_BIN" build linux --release --dart-define=BNG_VERSION="$NEW_NAME"
    )
    BUNDLE="$FLUTTER/build/linux/x64/release/bundle"
    [[ -d "$BUNDLE" ]] || die "desktop bundle not found: $BUNDLE"
    LINUX_OUT="$ROOT/dist/baidunetgo-flutter-linux"
    mkdir -p "$LINUX_OUT"
    rm -rf "$LINUX_OUT/bundle"
    cp -a "$BUNDLE" "$LINUX_OUT/bundle"
    echo "PATCHWORK_RESULT_linux_bundle=$LINUX_OUT/bundle"
fi
