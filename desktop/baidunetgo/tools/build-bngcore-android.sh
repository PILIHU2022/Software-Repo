#!/usr/bin/env bash
# 把 Go 核心交叉编译成 Android 的 c-shared 库（libbngcore.so），并放进
# Kotlin 工程的 jniLibs；Flutter 构建仍可传入 Flutter 的 jniLibs 作为输出目录。
# 库同时导出 C ABI（BngStart/BngFree/BngStop，dart:ffi）与 JNI 入口
# （Java_com_pengstem_baidunetgo_goapi_GoCore_nativeStart/nativeStop）。
#
# 用法：tools/build-bngcore-android.sh [输出目录] [abi...]
#   默认输出 android/app/src/main/jniLibs，ABI 为 arm64-v8a 与 x86_64。
#   兼容旧调用：scripts/build-baidunetgo-flutter.sh 传入空字符串 "" 作为输出目录，
#   表示仍输出到 flutter/android/app/src/main/jniLibs。
# 环境：ANDROID_HOME（默认 <repo>/.toolchain/android-sdk）、ANDROID_NDK_HOME
#       （默认 $ANDROID_HOME/ndk/28.0.13004108）、API 级别默认 26。
#       BNG_UPDATE_FEED_URL 可选：用 -ldflags -X 内置默认更新 feed。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/android/app/src/main/jniLibs"
if [[ $# -gt 0 ]]; then
    if [[ -n "$1" ]]; then
        OUT="$1"
    else
        # 旧调用约定：空字符串代表 Flutter 的 jniLibs（dart:ffi 从这里打包）。
        OUT="$ROOT/flutter/android/app/src/main/jniLibs"
    fi
    shift
fi
ABIS=("$@")
if [[ ${#ABIS[@]} -eq 0 ]]; then
    ABIS=(arm64-v8a x86_64)
fi

if [[ -z "${ANDROID_HOME:-}" && -d "$ROOT/../../.toolchain/android-sdk" ]]; then
    export ANDROID_HOME="$ROOT/../../.toolchain/android-sdk"
fi
if [[ -z "${ANDROID_HOME:-}" ]]; then
    echo "ANDROID_HOME is not set" >&2
    exit 1
fi
NDK="${ANDROID_NDK_HOME:-$ANDROID_HOME/ndk/28.0.13004108}"
if [[ ! -d "$NDK" ]]; then
    echo "NDK not found: $NDK" >&2
    exit 1
fi
TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin"
SYSROOT="$NDK/toolchains/llvm/prebuilt/linux-x86_64/sysroot"
API="${ANDROID_API:-26}"

# jni.h 在 NDK 的 sysroot 里（C 头，不链接额外库）；cgo 的 Android 目标本身
# 也会找到它，这里显式传入，避免不同 NDK 版本的默认搜索路径差异。
export CGO_CFLAGS="${CGO_CFLAGS:+$CGO_CFLAGS }-I$SYSROOT/usr/include"

# 默认更新 feed：构建脚本传入；为空时保持原行为（只检查用户设置的 feed）。
# 对齐：Android 15+ 的 16 KB 页设备要求所有 LOAD 段按 16 KB 对齐。不要依赖
# 默认值：宿主机的 ANDROID_NDK_HOME 可能指向旧 NDK（例如 CI 镜像预置的 r27
# 默认只按 4 KB 对齐），Go 也不保证继承 NDK 的默认页大小。显式让外部链接器
# （NDK 的 clang/lld）按 16 KB 对齐；构建后可用 readelf -l 确认 LOAD align=0x4000。
LDFLAGS="-s -w -linkmode=external -extldflags=-Wl,-z,max-page-size=16384"
if [[ -n "${BNG_UPDATE_FEED_URL:-}" ]]; then
    LDFLAGS="$LDFLAGS -X github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/updates.defaultFeed=$BNG_UPDATE_FEED_URL"
fi

# 先清掉上一次留下的 ABI 目录：换 ABI 列表重新编译时，别的 ABI 的旧库
# 会被 Gradle 一起打进 APK。
rm -rf "$OUT"
mkdir -p "$OUT"
for abi in "${ABIS[@]}"; do
    case "$abi" in
        arm64-v8a) goarch=arm64; cc="$TOOLCHAIN/aarch64-linux-android$API-clang" ;;
        armeabi-v7a) goarch=arm; cc="$TOOLCHAIN/armv7a-linux-androideabi$API-clang" ;;
        x86_64) goarch=amd64; cc="$TOOLCHAIN/x86_64-linux-android$API-clang" ;;
        x86) goarch=386; cc="$TOOLCHAIN/i686-linux-android$API-clang" ;;
        *) echo "unknown ABI: $abi" >&2; exit 1 ;;
    esac
    mkdir -p "$OUT/$abi"
    echo "building libbngcore.so for $abi ($goarch)"
    (cd "$ROOT" && CGO_ENABLED=1 GOOS=android GOARCH="$goarch" CC="$cc" \
        go build -p=12 -buildmode=c-shared -trimpath -ldflags "$LDFLAGS" \
        -o "$OUT/$abi/libbngcore.so" ./cmd/bngcorelib)
    if [[ -n "${BNG_UPDATE_FEED_URL:-}" ]] \
        && ! grep -qaF -- "$BNG_UPDATE_FEED_URL" "$OUT/$abi/libbngcore.so"; then
        echo "ERROR: the update feed '$BNG_UPDATE_FEED_URL' is not linked into $OUT/$abi/libbngcore.so: -X ignores an unknown symbol silently, so update the -X path if internal/updates moved" >&2
        exit 1
    fi
    if command -v llvm-strip >/dev/null 2>&1; then
        llvm-strip --strip-unneeded "$OUT/$abi/libbngcore.so" 2>/dev/null || true
    fi
    # 没有 JNI 导出时 Kotlin 侧会走到 UnsatisfiedLinkError；在构建阶段就失败，
    # 避免等到真机运行才发现（保留 BngStart/BngFree/BngStop 的 C ABI 不受影响）。
    if [[ -x "$TOOLCHAIN/llvm-nm" ]] \
        && ! "$TOOLCHAIN/llvm-nm" -D --defined-only "$OUT/$abi/libbngcore.so" \
            | grep -q 'Java_com_pengstem_baidunetgo_goapi_GoCore_nativeStart'; then
        echo "ERROR: JNI symbol Java_com_pengstem_baidunetgo_goapi_GoCore_nativeStart missing from $OUT/$abi/libbngcore.so" >&2
        exit 1
    fi
done
ls -lh "$OUT"/*/libbngcore.so
