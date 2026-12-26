#!/usr/bin/env bash
#
# Device install smoke test for the BaiduNetGo Kotlin Android APK.
#
# It installs the APK over the existing app (adb install -r, keeping data),
# cold-starts it and checks that the app reaches the signed-in shell or the
# sign-in screen without crashing. It is meant for a connected phone or
# emulator and is not part of CI (there is no device there and it is not
# wired into the workflows).
#
# Usage:
#   scripts/test-baidunetgo-android-install.sh [options]
#
# What is checked (the evidence and result are written to --out/report.txt):
#   1. APK artifact — sha256, signer and version match build-info.txt when the
#      APK is the one dist/.../build-info.txt describes; aapt2 package and
#      version; apksigner v2/v3 verification; 16 KB page alignment with
#      zipalign -P 16; native code for the device ABI.
#   2. Device — one online device (wireless debugging is reconnected through
#      `adb mdns services`), model/Android/API/ABI recorded, API >= minSdk.
#   3. Install — `adb install -r` succeeds, the installed versionCode and
#      versionName match the APK, and firstInstallTime is unchanged when the
#      app was already installed (data kept).
#   4. Cold launch — `am start -W` reports Status: ok, the process stays up,
#      the top resumed activity is the app, a UI dump reaches the sign-in
#      screen or signed-in shell, and no crash/ANR for the package appears in
#      logcat.
#   5. Cleanup — the app is force-stopped at the end unless --keep-running;
#      the test never uninstalls the app or clears its data.
#
# Evidence (all under --out, with raw logcat redacted before saving):
#   report.txt, apk-sha256.txt, apk-badging.txt, apk-signature.txt,
#   apk-align.txt, device.txt, package-before.txt, install.txt,
#   package-after.txt, launch.txt, launch.xml, launch.png, pid.txt,
#   top-activity.txt, logcat-app.txt, logcat-crash.txt, logcat-anr.txt,
#   post-stop.txt
#
# Environment:
#   ANDROID_HOME / ANDROID_SDK_ROOT  SDK root (default: <repo>/.toolchain/android-sdk)
#   ADB                              adb binary (default: $ANDROID_HOME/platform-tools/adb)
#   BUILD_TOOLS_DIR                  build-tools directory (default: newest in SDK)
#   ANDROID_SERIAL / ADB_SERIAL      same as --device
#   BNG_DEVICE_WAIT                  seconds to wait for a device (default 30)
#   BNG_LAUNCH_TIMEOUT               seconds to wait for the first app screen (default 45)
#
# Examples:
#   scripts/test-baidunetgo-android-install.sh
#   scripts/test-baidunetgo-android-install.sh --apk dist/.../BaiduNetGo-x.apk \
#       --out .scratch/build-verify/install-test --keep-running

set -o pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$ROOT/dist/baidunetgo-kotlin-android"
PKG="com.pengstem.baidunetgo"

ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$ROOT/.toolchain/android-sdk}}"
ADB="${ADB:-}"
ADB_CMD=()
ADB_READY=0
SERIAL=""

APK=""
OUT=""
DEVICE="${ANDROID_SERIAL:-${ADB_SERIAL:-}}"
KEEP_RUNNING=0
WAIT_SECONDS="${BNG_DEVICE_WAIT:-30}"
LAUNCH_TIMEOUT="${BNG_LAUNCH_TIMEOUT:-45}"

REPORT=""
PASS=0
FAIL=0
FAILED=()
CLEANED=0
UI_TMP="/sdcard/bng-install-ui.xml"

BT=""
APKSIGNER=""
ZIPALIGN=""
AAPT2=""
BUILD_INFO="$DIST/build-info.txt"
BI_MATCH=0

EXPECTED_CODE=""
EXPECTED_NAME=""
MIN_SDK=""
TARGET_SDK=""
NATIVE_CODE=""
UI_STATE=""
APP_TOUCHED=0

usage() {
  cat <<'EOF'
Usage: scripts/test-baidunetgo-android-install.sh [options]

Installs the BaiduNetGo Kotlin Android APK over the installed app on a
connected device (adb install -r, keeping data), cold-starts it and checks
that the sign-in screen or the signed-in shell comes up without a crash.

Options:
  --apk PATH          APK to test. Default: the APK named by
                      dist/baidunetgo-kotlin-android/build-info.txt, else the
                      newest BaiduNetGo-*.apk there.
  --out DIR           Evidence directory. Default:
                      .scratch/build-verify/install-test-<timestamp>
  --device SERIAL     adb serial. Default: the one online device ($ANDROID_SERIAL
                      and $ADB_SERIAL are honored). Wireless debugging is
                      reconnected through `adb mdns services`.
  --keep-running      Leave the app running instead of force-stopping it.
  -h, --help          Show this help.

Environment:
  ANDROID_HOME / ANDROID_SDK_ROOT  SDK root (default: <repo>/.toolchain/android-sdk)
  ADB                              adb binary (default: $ANDROID_HOME/platform-tools/adb)
  BUILD_TOOLS_DIR                  build-tools directory (default: newest in SDK)
  BNG_DEVICE_WAIT                  seconds to wait for a device (default 30)
  BNG_LAUNCH_TIMEOUT               seconds to wait for the first app screen

The test never uninstalls the app and never clears its data.
EOF
}

say() { printf '%s\n' "$*" | tee -a "$REPORT"; }
ok() {
  PASS=$((PASS + 1))
  say "ok   $1"
}
bad() {
  FAIL=$((FAIL + 1))
  FAILED+=("$1")
  say "FAIL $1"
}
info() { say "info $*"; }

cleanup() {
  [ "$CLEANED" = 1 ] && return 0
  CLEANED=1
  if [ "$ADB_READY" = 1 ]; then
    if [ "$KEEP_RUNNING" != 1 ] && [ "$APP_TOUCHED" = 1 ]; then
      timeout 30 "${ADB_CMD[@]}" shell am force-stop "$PKG" >/dev/null 2>&1 || true
    fi
    timeout 30 "${ADB_CMD[@]}" shell rm -f "$UI_TMP" >/dev/null 2>&1 || true
  fi
  if [ -n "$OUT" ]; then
    rm -f "$OUT"/.raw-logcat-* 2>/dev/null || true
  fi
}

finish() {
  local rc="$1"
  cleanup
  {
    echo
    echo "== summary =="
    if [ "$rc" = 0 ] && [ "$FAIL" = 0 ]; then
      echo "result: PASS"
    else
      echo "result: FAIL"
    fi
    echo "passed: $PASS  failed: $FAIL"
    if [ "${#FAILED[@]}" -gt 0 ]; then
      echo "failed checks:"
      local f
      for f in "${FAILED[@]}"; do
        echo "  - $f"
      done
    fi
    echo "apk: ${APK:-?}"
    echo "version: ${EXPECTED_NAME:-?} (${EXPECTED_CODE:-?})"
    echo "first screen: ${UI_STATE:-not reached}"
    if [ "$KEEP_RUNNING" = 1 ]; then
      echo "app stopped at end: no (--keep-running)"
    else
      echo "app stopped at end: yes"
    fi
    echo "evidence: $OUT"
  } > "$OUT/.summary.txt"
  cat "$OUT/.summary.txt" | tee -a "$REPORT"
  rm -f "$OUT/.summary.txt"
  trap - EXIT
  exit "$rc"
}

fatal() {
  bad "$1"
  finish 1
}

# Redact a raw logcat file into the archived evidence file. Raw files are
# deleted by the caller (and on early exit by cleanup()).
redact_file() {
  local in="$1" out="$2"
  [ -f "$in" ] || : > "$in"
  REDACT_SERIAL="$SERIAL" python3 - "$in" "$out" <<'PY'
import os, re, sys

src, dst = sys.argv[1], sys.argv[2]
text = open(src, encoding="utf-8", errors="replace").read()

serial = os.environ.get("REDACT_SERIAL", "")
if serial:
    text = text.replace(serial, "SERIAL_REDACTED")

# Cookies and Authorization headers swallow the rest of the line because
# those values can contain spaces and separators.
text = re.sub(r"(?im)^(.*?\b(?:cookie|authorization)\b\s*[:=]\s*).*$", r"\1REDACTED", text)

keys = (
    r"access_token|refresh_token|bduss|stoken|token|signature|sign|secret|"
    r"password|passwd|cookie|authorization"
)
text = re.sub(
    r"(?i)(?<![A-Za-z0-9_])([\"']?)(" + keys + r")\1(\s*[:=]\s*)"
    r"(?:\"[^\"]*\"|'[^']*'|[^\s,;&]+)",
    lambda m: m.group(1) + m.group(2) + m.group(1) + m.group(3) + "REDACTED",
    text,
)
text = re.sub(r"(?i)\bBearer\s+[A-Za-z0-9._~+/-]+=*", "Bearer REDACTED", text)
text = re.sub(r"(?i)\b(?:[0-9A-F]{2}:){5}[0-9A-F]{2}\b", "MAC_REDACTED", text)
text = re.sub(r"\b(?:\d{1,3}\.){3}\d{1,3}\b", "IP_REDACTED", text)
text = re.sub(r"https?://[^\s\"'<>]+", "URL_REDACTED", text)

open(dst, "w", encoding="utf-8").write(text)
PY
}

# Prints one word describing the UI dump: main, login, boot, crash-dialog,
# other:<packages> or app-ui.
classify_ui() {
  python3 - "$1" "$PKG" <<'PY'
import re, sys

path, pkg = sys.argv[1], sys.argv[2]
try:
    text = open(path, encoding="utf-8", errors="replace").read()
except OSError:
    print("no-ui")
    raise SystemExit

packages = set(re.findall(r'package="([^"]+)"', text))
texts = [t for t in re.findall(r'text="([^"]*)"', text) if t]
crash_words = ("屡次停止运行", "应用无响应", "has stopped", "keeps stopping", "isn't responding")
if any(any(word in t for word in crash_words) for t in texts):
    print("crash-dialog")
    raise SystemExit
if pkg not in packages:
    print("other:" + ",".join(sorted(packages)))
    raise SystemExit
if "登录百度网盘" in texts or any("手机号登录" in t or "使用 Cookie 登录" in t for t in texts):
    print("login")
    raise SystemExit
if ("传输" in texts and "工具箱" in texts and "设置" in texts) or ("我的网盘" in texts and "文件" in texts):
    print("main")
    raise SystemExit
if "百度网盘 Go" in texts:
    print("boot")
    raise SystemExit
print("app-ui")
PY
}

resolve_apk() {
  if [ -n "$APK" ]; then
    return 0
  fi
  if [ -f "$BUILD_INFO" ]; then
    local name
    name="$(sed -n 's/^apk=//p' "$BUILD_INFO" | head -1)"
    if [ -n "$name" ] && [ -f "$DIST/$name" ]; then
      APK="$DIST/$name"
      return 0
    fi
  fi
  local newest
  newest="$(ls -1 "$DIST"/BaiduNetGo-*.apk 2>/dev/null | sort -V | tail -1 || true)"
  if [ -n "$newest" ]; then
    APK="$newest"
    return 0
  fi
  return 1
}

resolve_tools() {
  if [ -z "$ADB" ]; then
    if [ -x "$ANDROID_HOME/platform-tools/adb" ]; then
      ADB="$ANDROID_HOME/platform-tools/adb"
    else
      ADB="$(command -v adb || true)"
    fi
  fi
  if [ -z "$ADB" ] || [ ! -x "$ADB" ]; then
    fatal "adb is available (looked at ${ADB:-adb from PATH})"
  fi
  if [ -z "$BT" ] && [ -d "$ANDROID_HOME/build-tools" ]; then
    local latest
    latest="$(ls -1 "$ANDROID_HOME/build-tools" 2>/dev/null | sort -V | tail -1)"
    [ -n "$latest" ] && BT="$ANDROID_HOME/build-tools/$latest"
  fi
  if [ -n "$BT" ] && [ -d "$BT" ]; then
    APKSIGNER="${APKSIGNER:-$BT/apksigner}"
    ZIPALIGN="${ZIPALIGN:-$BT/zipalign}"
    AAPT2="${AAPT2:-$BT/aapt2}"
  fi
  for pair in "apksigner:$APKSIGNER" "zipalign:$ZIPALIGN" "aapt2:$AAPT2"; do
    local name="${pair%%:*}" path="${pair#*:}"
    if [ -z "$path" ] || [ ! -x "$path" ]; then
      fatal "$name is available from Android build-tools (set BUILD_TOOLS_DIR)"
    fi
  done
  command -v python3 >/dev/null 2>&1 || fatal "python3 is available"
  command -v timeout >/dev/null 2>&1 || fatal "timeout (coreutils) is available"
}

# Finds exactly one online device, reconnecting wireless debugging through
# mDNS when needed. Returns 0 on success, 1 when no device appeared, 2 when
# several online devices would need --device.
connect_device() {
  if [ -z "$DEVICE" ]; then
    local i count addr
    for i in $(seq 1 "$WAIT_SECONDS"); do
      count="$("$ADB" devices 2>/dev/null | awk 'NR>1 && $2=="device"' | wc -l)"
      if [ "$count" -eq 1 ]; then
        DEVICE="$("$ADB" devices 2>/dev/null | awk 'NR>1 && $2=="device"{print $1; exit}')"
        break
      fi
      [ "$count" -gt 1 ] && return 2
      addr="$("$ADB" mdns services 2>/dev/null | awk '/_adb-tls-connect/{print $3; exit}')"
      if [ -n "$addr" ]; then
        "$ADB" connect "$addr" >/dev/null 2>&1 || true
      fi
      sleep 2
    done
  fi
  [ -n "$DEVICE" ] || return 1
  SERIAL="$DEVICE"
  ADB_CMD=("$ADB" -s "$SERIAL")
  timeout 30 "${ADB_CMD[@]}" wait-for-device >/dev/null 2>&1 || return 1
  [ "$(timeout 20 "${ADB_CMD[@]}" get-state 2>/dev/null | tr -d '\r')" = "device" ] || return 1
  ADB_READY=1
  return 0
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --apk)
      [ "$#" -ge 2 ] || { echo "--apk needs a value" >&2; exit 2; }
      APK="$2"
      shift 2
      ;;
    --out)
      [ "$#" -ge 2 ] || { echo "--out needs a value" >&2; exit 2; }
      OUT="$2"
      shift 2
      ;;
    --device)
      [ "$#" -ge 2 ] || { echo "--device needs a value" >&2; exit 2; }
      DEVICE="$2"
      shift 2
      ;;
    --keep-running)
      KEEP_RUNNING=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [ -z "$OUT" ]; then
  OUT="$ROOT/.scratch/build-verify/install-test-$(date +%Y%m%d-%H%M%S)"
fi
case "$OUT" in
  /*) ;;
  *) OUT="$(pwd)/$OUT" ;;
esac
if ! mkdir -p "$OUT"; then
  echo "cannot create evidence directory: $OUT" >&2
  exit 2
fi
OUT="$(cd "$OUT" && pwd)"
REPORT="$OUT/report.txt"
: > "$REPORT"
trap cleanup EXIT

say "BaiduNetGo Android install test"
say "time: $(date '+%Y-%m-%d %H:%M:%S %z')"
say

resolve_tools
if ! resolve_apk; then
  fatal "APK found (expected $DIST/BaiduNetGo-*.apk or --apk PATH)"
fi
if [ ! -f "$APK" ]; then
  fatal "APK exists: $APK"
fi
APK="$(cd "$(dirname "$APK")" && pwd)/$(basename "$APK")"
say "apk: $APK"

# --- 1. APK artifact -------------------------------------------------------

if [ -f "$BUILD_INFO" ] && [ "$(sed -n 's/^apk=//p' "$BUILD_INFO" | head -1)" = "$(basename "$APK")" ]; then
  BI_MATCH=1
fi

actual_sha="$(sha256sum "$APK" | awk '{print $1}')"
printf '%s  %s\n' "$actual_sha" "$(basename "$APK")" > "$OUT/apk-sha256.txt"
if [ "$BI_MATCH" = 1 ]; then
  bi_sha="$(sed -n 's/^sha256=//p' "$BUILD_INFO" | head -1 | tr 'A-F' 'a-f')"
  if [ -n "$bi_sha" ] && [ "$actual_sha" = "$bi_sha" ]; then
    ok "APK sha256 matches build-info.txt"
  else
    bad "APK sha256 matches build-info.txt (apk $actual_sha, build-info ${bi_sha:-missing})"
  fi
else
  info "sha256 $actual_sha (no matching build-info.txt to compare)"
fi

if ! timeout 90 "$AAPT2" dump badging "$APK" > "$OUT/apk-badging.txt" 2> "$OUT/apk-badging.err"; then
  fatal "aapt2 can read the APK (see apk-badging.err)"
fi
badge="$(cat "$OUT/apk-badging.txt")"
actual_pkg="$(printf '%s\n' "$badge" | sed -n "s/^package: name='\([^']*\)'.*/\1/p" | head -1)"
VC="$(printf '%s\n' "$badge" | sed -n "s/^package:.*versionCode='\([^']*\)'.*/\1/p" | head -1)"
VN="$(printf '%s\n' "$badge" | sed -n "s/^package:.*versionName='\([^']*\)'.*/\1/p" | head -1)"
MIN_SDK="$(printf '%s\n' "$badge" | sed -n "s/^minSdkVersion:'\([0-9][0-9]*\)'.*/\1/p" | head -1)"
TARGET_SDK="$(printf '%s\n' "$badge" | sed -n "s/^targetSdkVersion:'\([0-9][0-9]*\)'.*/\1/p" | head -1)"
NATIVE_CODE="$(printf '%s\n' "$badge" | sed -n 's/^native-code: //p' | head -1)"

if [ "$actual_pkg" = "$PKG" ]; then
  ok "APK package is $PKG"
else
  fatal "APK package is $PKG (found ${actual_pkg:-none})"
fi
if [ -n "$VC" ] && [ -n "$VN" ]; then
  EXPECTED_CODE="$VC"
  EXPECTED_NAME="$VN"
  ok "APK versionCode/versionName readable ($EXPECTED_NAME, $EXPECTED_CODE)"
else
  fatal "APK reports versionCode and versionName"
fi
if [ "$BI_MATCH" = 1 ]; then
  bi_vc="$(sed -n 's/^version_code=//p' "$BUILD_INFO" | head -1)"
  bi_vn="$(sed -n 's/^version_name=//p' "$BUILD_INFO" | head -1)"
  if [ -n "$bi_vc" ] && [ "$bi_vc" = "$VC" ] && [ -n "$bi_vn" ] && [ "$bi_vn" = "$VN" ]; then
    ok "APK version matches build-info.txt"
  else
    bad "APK version matches build-info.txt (apk $VN/$VC, build-info ${bi_vn:-?}/${bi_vc:-?})"
  fi
fi

if timeout 120 "$APKSIGNER" verify --verbose --print-certs "$APK" > "$OUT/apk-signature.txt" 2>&1 &&
  grep -q '^Verifies' "$OUT/apk-signature.txt"; then
  ok "APK signature verifies"
else
  bad "APK signature verifies (see apk-signature.txt)"
fi
if grep -Eq 'Verified using (v2|v3) scheme.*: true' "$OUT/apk-signature.txt"; then
  ok "APK is signed with APK Signature Scheme v2/v3"
else
  bad "APK is signed with APK Signature Scheme v2/v3"
fi
if [ "$BI_MATCH" = 1 ]; then
  bi_signer="$(sed -n 's/^signer_sha256=//p' "$BUILD_INFO" | head -1 | tr 'A-F' 'a-f')"
  apk_signer="$(sed -n 's/.*certificate SHA-256 digest: //p' "$OUT/apk-signature.txt" | head -1 | tr -d '\r' | tr 'A-F' 'a-f')"
  if [ -n "$bi_signer" ] && [ "$apk_signer" = "$bi_signer" ]; then
    ok "APK signer matches build-info.txt"
  else
    bad "APK signer matches build-info.txt"
  fi
fi
timeout 60 "$ZIPALIGN" -c -P 16 4 "$APK" > "$OUT/apk-align.txt" 2>&1
align_rc=$?
if [ "$align_rc" = 0 ]; then
  printf 'zipalign -c -P 16 4: aligned (exit 0)\n' >> "$OUT/apk-align.txt"
  ok "APK is 16 KB page aligned"
else
  printf 'zipalign -c -P 16 4: exit %s\n' "$align_rc" >> "$OUT/apk-align.txt"
  bad "APK is 16 KB page aligned (see apk-align.txt)"
fi

# --- 2. Device -------------------------------------------------------------

connect_device
rc=$?
if [ "$rc" = 2 ]; then
  fatal "exactly one adb device is online (pass --device to choose among several)"
elif [ "$rc" != 0 ]; then
  fatal "an adb device is online after waiting (see adb devices; wireless debugging uses adb mdns services)"
fi

DEV_MODEL="$(timeout 20 "${ADB_CMD[@]}" shell getprop ro.product.model 2>/dev/null | tr -d '\r')"
DEV_RELEASE="$(timeout 20 "${ADB_CMD[@]}" shell getprop ro.build.version.release 2>/dev/null | tr -d '\r')"
DEV_SDK="$(timeout 20 "${ADB_CMD[@]}" shell getprop ro.build.version.sdk 2>/dev/null | tr -d '\r')"
DEV_ABI="$(timeout 20 "${ADB_CMD[@]}" shell getprop ro.product.cpu.abi 2>/dev/null | tr -d '\r')"
{
  echo "model=$DEV_MODEL"
  echo "android=$DEV_RELEASE"
  echo "sdk=$DEV_SDK"
  echo "abi=$DEV_ABI"
  echo "apk_min_sdk=$MIN_SDK"
  echo "apk_target_sdk=$TARGET_SDK"
} > "$OUT/device.txt"
if [ -n "$DEV_MODEL" ] && [ -n "$DEV_RELEASE" ] && [ -n "$DEV_SDK" ] && [ -n "$DEV_ABI" ]; then
  ok "device answers getprop ($DEV_MODEL, Android $DEV_RELEASE, API $DEV_SDK, $DEV_ABI)"
else
  fatal "device answers getprop"
fi
if [ -n "$MIN_SDK" ] && [ "$DEV_SDK" -ge "$MIN_SDK" ] 2>/dev/null; then
  ok "device API $DEV_SDK >= APK minSdk $MIN_SDK"
else
  bad "device API $DEV_SDK >= APK minSdk ${MIN_SDK:-?}"
fi
if [ -n "$NATIVE_CODE" ]; then
  case "$NATIVE_CODE" in
    *"'$DEV_ABI'"*) ok "APK ships native code for $DEV_ABI" ;;
    *) bad "APK ships native code for $DEV_ABI (native-code: $NATIVE_CODE)" ;;
  esac
else
  info "APK has no native-code line; skipping ABI check"
fi

# --- 3. Install ------------------------------------------------------------

pre_dump="$(timeout 30 "${ADB_CMD[@]}" shell dumpsys package "$PKG" 2>/dev/null | tr -d '\r')"
printf '%s\n' "$pre_dump" > "$OUT/package-before.txt"
pre_vc="$(printf '%s\n' "$pre_dump" | sed -n 's/^ *versionCode=\([0-9][0-9]*\).*/\1/p' | head -1)"
pre_vn="$(printf '%s\n' "$pre_dump" | sed -n 's/^ *versionName=//p' | head -1)"
pre_first="$(printf '%s\n' "$pre_dump" | sed -n 's/^ *firstInstallTime=//p' | head -1)"
pre_last="$(printf '%s\n' "$pre_dump" | sed -n 's/^ *lastUpdateTime=//p' | head -1)"
if [ -n "$pre_vc" ]; then
  info "pre-install: $pre_vn ($pre_vc), firstInstallTime=$pre_first, lastUpdateTime=$pre_last"
else
  info "package was not installed before this run (fresh install; data check skipped)"
fi

timeout 600 "${ADB_CMD[@]}" install -r "$APK" > "$OUT/install.txt" 2>&1
install_rc=$?
if [ "$install_rc" = 0 ] && grep -q 'Success' "$OUT/install.txt"; then
  ok "adb install -r succeeded (data kept)"
  APP_TOUCHED=1
else
  bad "adb install -r succeeded (exit $install_rc, $(tail -1 "$OUT/install.txt" | tr -d '\r'))"
  say "install output:"
  sed 's/^/  /' "$OUT/install.txt" | tee -a "$REPORT"
  finish 1
fi

post_dump="$(timeout 30 "${ADB_CMD[@]}" shell dumpsys package "$PKG" 2>/dev/null | tr -d '\r')"
printf '%s\n' "$post_dump" > "$OUT/package-after.txt"
post_vc="$(printf '%s\n' "$post_dump" | sed -n 's/^ *versionCode=\([0-9][0-9]*\).*/\1/p' | head -1)"
post_vn="$(printf '%s\n' "$post_dump" | sed -n 's/^ *versionName=//p' | head -1)"
post_first="$(printf '%s\n' "$post_dump" | sed -n 's/^ *firstInstallTime=//p' | head -1)"
post_last="$(printf '%s\n' "$post_dump" | sed -n 's/^ *lastUpdateTime=//p' | head -1)"
info "post-install: ${post_vn:-?} (${post_vc:-?}), firstInstallTime=${post_first:-?}, lastUpdateTime=${post_last:-?}"

if [ "$post_vc" = "$EXPECTED_CODE" ]; then
  ok "installed versionCode is $EXPECTED_CODE"
else
  bad "installed versionCode is $EXPECTED_CODE (found ${post_vc:-none})"
fi
if [ "$post_vn" = "$EXPECTED_NAME" ]; then
  ok "installed versionName is $EXPECTED_NAME"
else
  bad "installed versionName is $EXPECTED_NAME (found ${post_vn:-none})"
fi
if [ -n "$pre_vc" ]; then
  if [ -n "$pre_first" ] && [ "$post_first" = "$pre_first" ]; then
    ok "update kept app data (firstInstallTime unchanged: $pre_first)"
  else
    bad "update kept app data (firstInstallTime ${pre_first:-?} -> ${post_first:-?})"
  fi
fi

# --- 4. Cold launch --------------------------------------------------------

wake="$(timeout 20 "${ADB_CMD[@]}" shell dumpsys power 2>/dev/null | tr -d '\r' | sed -n 's/.*mWakefulness=\([A-Za-z]*\).*/\1/p' | head -1)"
if [ "$wake" != "Awake" ]; then
  timeout 20 "${ADB_CMD[@]}" shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
  sleep 1
fi
timeout 20 "${ADB_CMD[@]}" shell wm dismiss-keyguard >/dev/null 2>&1 || true

launcher="$(timeout 30 "${ADB_CMD[@]}" shell cmd package resolve-activity --brief -c android.intent.category.LAUNCHER "$PKG" 2>/dev/null | tr -d '\r' | grep -E "^${PKG}/" | tail -1)"
if [ -z "$launcher" ]; then
  launcher="$PKG/.MainActivity"
fi
info "launch component: $launcher"

timeout 30 "${ADB_CMD[@]}" shell am force-stop "$PKG" >/dev/null 2>&1 || true
timeout 30 "${ADB_CMD[@]}" logcat -c >/dev/null 2>&1 || true
sleep 1

start_raw="$(timeout 90 "${ADB_CMD[@]}" shell am start -W -n "$launcher" 2>&1 | tr -d '\r')"
printf '%s\n' "$start_raw" > "$OUT/launch.txt"
if printf '%s\n' "$start_raw" | grep -q '^Status: ok'; then
  ok "am start -W reports Status: ok"
else
  bad "am start -W reports Status: ok"
fi
if printf '%s\n' "$start_raw" | grep -q '^Error:'; then
  bad "am start reported no error"
else
  ok "am start reported no error"
fi

pid=""
ui=""
deadline=$(( $(date +%s) + LAUNCH_TIMEOUT ))
while [ "$(date +%s)" -lt "$deadline" ]; do
  if [ -z "$pid" ]; then
    pid="$(timeout 20 "${ADB_CMD[@]}" shell pidof "$PKG" 2>/dev/null | tr -d '\r')"
  fi
  if [ -n "$pid" ]; then
    timeout 20 "${ADB_CMD[@]}" shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
    if timeout 30 "${ADB_CMD[@]}" shell uiautomator dump "$UI_TMP" >/dev/null 2>&1; then
      timeout 30 "${ADB_CMD[@]}" exec-out cat "$UI_TMP" > "$OUT/launch.xml" 2>/dev/null || true
      if [ -s "$OUT/launch.xml" ]; then
        ui="$(classify_ui "$OUT/launch.xml")"
        case "$ui" in
          main|login|crash-dialog) break ;;
        esac
      fi
    fi
  fi
  sleep 1
done

case "$ui" in
  main)
    UI_STATE="main"
    ok "first screen is the signed-in shell"
    ;;
  login)
    UI_STATE="login"
    ok "first screen is the sign-in screen"
    ;;
  crash-dialog)
    UI_STATE="crash-dialog"
    bad "first screen is the sign-in screen or signed-in shell (a system crash dialog was shown)"
    ;;
  other:*)
    UI_STATE="other"
    bad "first screen is the sign-in screen or signed-in shell (foreground package: ${ui#other:})"
    ;;
  "")
    UI_STATE="none"
    bad "first screen is the sign-in screen or signed-in shell (no UI dump; process ${pid:-not running})"
    ;;
  *)
    UI_STATE="$ui"
    bad "first screen is the sign-in screen or signed-in shell (saw $ui)"
    ;;
esac

sleep 3
pid_after="$(timeout 20 "${ADB_CMD[@]}" shell pidof "$PKG" 2>/dev/null | tr -d '\r')"
printf '%s\n' "${pid_after:-}" > "$OUT/pid.txt"
if [ -n "$pid_after" ] && { [ -z "$pid" ] || [ "$pid_after" = "$pid" ]; }; then
  ok "app process stays up (pid $pid_after)"
else
  bad "app process stays up (pid before ${pid:-none}, after ${pid_after:-none})"
fi

top="$(timeout 20 "${ADB_CMD[@]}" shell dumpsys activity activities 2>/dev/null | tr -d '\r' | grep -E 'topResumedActivity=' | head -1)"
printf '%s\n' "$top" > "$OUT/top-activity.txt"
if printf '%s\n' "$top" | grep -qF "$PKG/"; then
  ok "app is the top resumed activity"
else
  bad "app is the top resumed activity (${top:-no topResumedActivity line})"
fi

timeout 40 "${ADB_CMD[@]}" exec-out screencap -p > "$OUT/launch.png" 2>/dev/null || true
if [ -s "$OUT/launch.png" ]; then
  info "screenshot saved: launch.png ($(wc -c < "$OUT/launch.png") bytes)"
else
  info "screenshot unavailable"
fi

raw_app="$OUT/.raw-logcat-app.txt"
raw_crash="$OUT/.raw-logcat-crash.txt"
raw_anr="$OUT/.raw-logcat-anr.txt"
log_pid="${pid_after:-$pid}"
if [ -n "$log_pid" ]; then
  timeout 30 "${ADB_CMD[@]}" logcat -d --pid="$log_pid" > "$raw_app" 2>/dev/null || true
else
  : > "$raw_app"
fi
timeout 30 "${ADB_CMD[@]}" logcat -d -b crash > "$raw_crash" 2>/dev/null || true
timeout 30 "${ADB_CMD[@]}" logcat -d -b main -t 5000 2>/dev/null | grep -F "ANR in $PKG" > "$raw_anr" || true

if grep -qF "$PKG" "$raw_crash"; then
  bad "no crash for $PKG in the logcat crash buffer"
else
  ok "no crash for $PKG in the logcat crash buffer"
fi
if grep -qF "ANR in $PKG" "$raw_anr"; then
  bad "no ANR for $PKG in logcat"
else
  ok "no ANR for $PKG in logcat"
fi
if grep -qE 'FATAL EXCEPTION|Fatal signal' "$raw_app"; then
  bad "no fatal exception in the app process log"
else
  ok "no fatal exception in the app process log"
fi

redact_file "$raw_app" "$OUT/logcat-app.txt"
redact_file "$raw_crash" "$OUT/logcat-crash.txt"
redact_file "$raw_anr" "$OUT/logcat-anr.txt"
rm -f "$raw_app" "$raw_crash" "$raw_anr"

# --- 5. Cleanup ------------------------------------------------------------

cleanup
if [ "$KEEP_RUNNING" = 1 ]; then
  info "--keep-running: app left running"
else
  post_pid="$(timeout 20 "${ADB_CMD[@]}" shell pidof "$PKG" 2>/dev/null | tr -d '\r')"
  post_pkg="$(timeout 20 "${ADB_CMD[@]}" shell dumpsys package "$PKG" 2>/dev/null | tr -d '\r' | grep -E 'versionCode=|versionName=|lastUpdateTime=' | head -4)"
  {
    echo "pid: ${post_pid:-[]}"
    printf '%s\n' "$post_pkg"
  } > "$OUT/post-stop.txt"
  if [ -z "$post_pid" ]; then
    ok "app force-stopped at end"
  else
    bad "app force-stopped at end (pid $post_pid)"
  fi
fi

if [ "$FAIL" -gt 0 ]; then
  finish 1
fi
finish 0
