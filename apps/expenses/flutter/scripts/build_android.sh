#!/usr/bin/env bash
#
# Build the Flutter Recurring Expense Tracker release APK, sign it with the
# patchwork keystore and write build-info.txt compatible with publish-fdroid.sh.
#
# Usage: apps/expenses/flutter/scripts/build_android.sh [--out DIR]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FLUTTER_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ROOT="$(cd "$FLUTTER_DIR/../../.." && pwd)"

OUT="$ROOT/dist"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --out)
            [[ $# -ge 2 ]] || { echo "ERROR: --out needs a directory" >&2; exit 1; }
            OUT="$2"
            shift 2
            ;;
        -h|--help)
            echo "Usage: $0 [--out DIR]"
            exit 0
            ;;
        *)
            echo "ERROR: unknown argument: $1" >&2
            exit 2
            ;;
    esac
done

die() { echo "ERROR: $*" >&2; exit 1; }

DEFAULT_TOOLCHAIN="$ROOT/.toolchain"
if [[ -z "${ANDROID_HOME:-}" ]]; then
    for candidate in "$DEFAULT_TOOLCHAIN/android-sdk" /usr/local/lib/android/sdk; do
        if [[ -d "$candidate" ]]; then export ANDROID_HOME="$candidate"; break; fi
    done
fi
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
if [[ -z "${GRADLE_USER_HOME:-}" && -d "$DEFAULT_TOOLCHAIN/gradle-home" ]]; then
    export GRADLE_USER_HOME="$DEFAULT_TOOLCHAIN/gradle-home"
fi

KEYSTORE="${PATCHWORK_KEYSTORE_FILE:-$ROOT/signing/patchwork-test.jks}"
[[ -f "$KEYSTORE" ]] || die "keystore not found: $KEYSTORE"
KEYSTORE="$(cd "$(dirname "$KEYSTORE")" && pwd)/$(basename "$KEYSTORE")"
STORE_PASSWORD="${PATCHWORK_STORE_PASSWORD:-patchwork123}"
KEY_ALIAS="${PATCHWORK_KEY_ALIAS:-patchwork}"
KEY_PASSWORD="${PATCHWORK_KEY_PASSWORD:-patchwork123}"

REVISION="${PATCHWORK_REVISION:-}"
if [[ -z "$REVISION" ]]; then
    REVISION="$(git -C "$ROOT" rev-list --count HEAD -- apps/expenses 2>/dev/null || echo 1)"
fi
[[ "$REVISION" =~ ^[0-9]+$ ]] || die "PATCHWORK_REVISION must be numeric"

# Legacy F-Droid APK was 0.21.5-patchwork (versionCode 6918); keep new builds strictly above.
BASE_CODE=70000
BUILD_NUMBER=$((BASE_CODE + REVISION))
(( BUILD_NUMBER > 6918 )) || BUILD_NUMBER=70001
VERSION_NAME="${EXPENSES_VERSION_NAME:-0.22.0-patchwork}"

export EXPENSES_KEYSTORE_FILE="$KEYSTORE"
export SIGNING_STORE_PASSWORD="$STORE_PASSWORD"
export SIGNING_KEY_ALIAS="$KEY_ALIAS"
export SIGNING_KEY_PASSWORD="$KEY_PASSWORD"
export GRADLE_OPTS="${GRADLE_OPTS:-} -Dorg.gradle.workers.max=12"

command -v flutter >/dev/null 2>&1 || die "flutter is not on PATH"

echo "==> flutter pub get"
(cd "$FLUTTER_DIR" && flutter pub get)

echo "==> flutter build apk --release ($VERSION_NAME+$BUILD_NUMBER)"
(
    cd "$FLUTTER_DIR"
    flutter build apk --release \
        --build-name="$VERSION_NAME" \
        --build-number="$BUILD_NUMBER"
)

BUILT_APK="$FLUTTER_DIR/build/app/outputs/flutter-apk/app-release.apk"
[[ -f "$BUILT_APK" ]] || die "expected APK missing: $BUILT_APK"

mkdir -p "$OUT"
DEST="$OUT/RecurringExpenseTracker-${VERSION_NAME}.apk"
cp "$BUILT_APK" "$DEST"

UPSTREAM_URL="https://github.com/DennisBauer/RecurringExpenseTracker.git"
# CI resolves the real upstream head before calling this script. Local builds
# fall back to the repository commit so build-info always identifies the source
# tree that produced the APK. The legacy Kotlin patch anchor in
# apps/expenses/upstream.txt must not be reported as the Flutter app's upstream.
UPSTREAM_HEAD="${EXPENSES_UPSTREAM_HEAD:-$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo local)}"
SHA256="$(sha256sum "$DEST" | awk '{print $1}')"
APK_SIZE="$(stat -c %s "$DEST" 2>/dev/null || stat -f %z "$DEST")"
BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

cat >"$OUT/build-info.txt" <<INFO
app=expenses
project=RecurringExpenseTracker
package=de.dbauer.expensetracker
upstream_url=$UPSTREAM_URL
upstream_head=$UPSTREAM_HEAD
upstream_commit=$UPSTREAM_HEAD
upstream_fallback=0
patch_count=0
version_code=$BUILD_NUMBER
version_name=$VERSION_NAME
variant=release
built_at=$BUILT_AT
apk=$(basename "$DEST")
apk_size=$APK_SIZE
sha256=$SHA256
ui=flutter-md3-expressive
INFO

cat "$OUT/build-info.txt"
echo "PATCHWORK_RESULT_app=expenses"
echo "PATCHWORK_RESULT_project=RecurringExpenseTracker"
echo "PATCHWORK_RESULT_version_code=$BUILD_NUMBER"
echo "PATCHWORK_RESULT_version_name=$VERSION_NAME"
echo "PATCHWORK_RESULT_apk=$DEST"
echo "PATCHWORK_RESULT_build_info=$OUT/build-info.txt"
