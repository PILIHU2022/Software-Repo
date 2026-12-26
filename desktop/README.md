# desktop/ — desktop builds and shared source

This tree holds desktop builds and the projects that produce them. `apps/` stays
Android-only; `build.yml` and `check-upstream.sh` glob `apps/*/app.conf` and
would otherwise try to run a Gradle build on a desktop program. Bitwarden is
here too because the same upstream tree produces both its browser extensions and
its Electron clients. BaiduNetGo is a complete project here: its Linux desktop
(Flutter), Windows desktop (MyGo) and Android (Kotlin/Compose) clients are
published from this tree, while only the Android APK goes to F-Droid.

## BaiduNetGo

| | |
| --- | --- |
| Source | complete source in `baidunetgo/` — Go core + Flutter (Linux, Android parity reference) + MyGo (Windows) + Kotlin/Compose Android, no upstream checkout |
| Platforms | Linux desktop (`linux/amd64`, Flutter), Windows desktop (`windows/amd64`, MyGo), Android (`com.pengstem.baidunetgo`, Kotlin/Compose) |
| Version | `baidunetgo/VERSION` + `baidunetgo/REVISION` (currently 0.16.1 / 17) |
| Builders | `scripts/build-baidunetgo-flutter.sh` (Linux), `scripts/build-baidunetgo-mygo.sh` (Windows), `scripts/build-baidunetgo-kotlin.sh` (Android) |
| Workflow | `.github/workflows/baidunetgo.yml` |
| License | GPL-3.0 |

BaiduNetGo is a complete-source project (Go core + Flutter Linux desktop + MyGo
Windows desktop + Kotlin/Compose Android) over a headless Go core. The Go core,
Flutter UI, MyGo app (`app/`, `main.go`, `mygo.json`, `resources/`),
Kotlin/Compose client, build tools, `VERSION`, `REVISION`, `update.json` and the
Flutter Android parity reference live in `baidunetgo/`. There is no upstream
fetch, patch queue or prepared tree: each builder builds the tree as-is. The
Kotlin client is the final Android target and now runs settings, backup, files,
transfers, deduplication, sharing and sign-in through the Go core (the legacy
`:core`, BouncyCastle and `material-icons-extended` are gone); real-account and
device regression checks are still pending, and Flutter Android remains only as
a parity reference that CI does not build.

`build-baidunetgo-flutter.sh --linux-only` builds the Linux bundle
(`tools/build-bngcore-desktop.sh` + `flutter build linux`), packaged as
`BaiduNetGo-<version>-linux-amd64.tar.gz`; the default Flutter run still builds
the Flutter Android APK for local parity checks. `build-baidunetgo-mygo.sh`
builds the Windows portable zip and, with `--installer`, the NSIS setup; the
Kotlin builder builds the Go core into `libbngcore.so`, runs Gradle and signs the
Android APK. There is no Arch package.

## Update check / releases

Each build publishes its artifacts and feeds from the complete source tree:

- the Linux archive and `build-info.txt` are uploaded as the
  `baidunetgo-linux-<sha>` workflow artifact, and the Windows zip, NSIS setup and
  `build-info.txt` as the `baidunetgo-windows-<sha>` artifact; both are attached
  to a GitHub Release tagged `baidunetgo-desktop-<version>-<short_sha>` (never
  marked `latest`); the feed carries the tagged URLs themselves;
- the signed Kotlin Android APK is uploaded as the `baidunetgo-android-<sha>`
  artifact, attached to a `baidunetgo-android-<version_name>-<short_sha>` Release
  (never marked `latest`), published to the signed F-Droid repository and listed
  in the Android feed;
- each build commits the desktop feed `baidunetgo/update.json` and the Android
  feed `fdroid/baidunetgo/update.json`.

The desktop feed is public at:

```
https://raw.githubusercontent.com/PILIHU2022/Software-Repo/main/desktop/baidunetgo/update.json
```

Raw GitHub content is used because Pages only publishes `fdroid/`, which cannot
host this file. The build bakes this URL into the Go core as the default feed
with `-ldflags -X github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/updates.defaultFeed=<url>`;
the Flutter Linux and MyGo builders both accept `BNG_DESKTOP_FEED_URL` (MyGo
appends the `-X` flag to `MYGO_LDFLAGS` and greps the built Windows/Linux
binaries afterwards, and CI greps the Windows executable again), and the app can
override it in Settings → Updates. A build
from CI therefore needs no configuration on the user's side. The feed lists
`linux-amd64` and `windows-amd64`.

The Android feed is public at:

```
https://software.sparkzh.top/baidunetgo/update.json
```

and is deployed with the rest of `fdroid/` by `deploy-pages.yml`. The signed
APK's package name is `com.pengstem.baidunetgo`; in-place updates keep the app's
data only when the signing key stays the same.

### Versioning

`VERSION` (`MAJOR.MINOR.PATCH`) and `REVISION` are maintained by hand. Desktop
builds (Linux Flutter, Windows MyGo) use the four-segment version
`VERSION.REVISION` (`0.16.1.17`); the Android build (Kotlin, and the Flutter
parity build) computes:

```
VERSION_PART = MAJOR × 1000 + MINOR × 10 + PATCH
VERSION_BASE = VERSION_PART × 100 + REVISION
versionCode  = VERSION_BASE × 10000 + BUILD_SEQ
versionName  = MAJOR.MINOR.PATCH.REVISION.BUILD_SEQ
```

With the current `0.16.1` / `17` and `BUILD_SEQ=1`, that is `161170001` and
`0.16.1.17.1`. There is no patch count or 99 cap. `BUILD_SEQ` comes from
`BNG_BUILD_NUMBER` (`github.run_number` in CI, a local counter otherwise), so
rebuilding the same tree always yields a larger versionCode. The builders reject
versions at or below the last published Android versionCode (`100097055`) and
desktop version (`0.10.0.97`) and fail hard on overflow; MyGo performs the
desktop floor check before `--version-only` (a non-numeric local `--version`
override skips the floor). `scripts/test-baidunetgo-version.sh` covers the MyGo
floor (`0.10.0.96`/`0.10.0.97` rejected, `0.10.0.98` accepted) as well as the
Flutter/Kotlin Android cases.

## Bitwarden

| | |
| --- | --- |
| Upstream | [bitwarden/clients](https://github.com/bitwarden/clients), `main` |
| Queue | `bitwarden/patches/*.patch`, replayed with `git am -3` |
| Browser targets | Chrome, Firefox, Edge |
| Desktop targets | Linux packages, Windows (installer/zip), macOS (dmg/zip) |
| Builder | `scripts/build-bitwarden.sh` |
| Workflow | `.github/workflows/bitwarden.yml`, one window every 10 days |

The queue adds an offline security check to both the browser popup and the
desktop window. It flags weak, reused and breached passwords, lists logins
without a saved TOTP, and uses HIBP's SHA-1 k-anonymity range endpoint (only the
first five hash characters leave the device). There is no NodeWarden server
dependency and no password is persisted.

The Linux desktop build starts Electron with `ozone-platform-hint=auto` and
enables native Wayland decorations when `WAYLAND_DISPLAY` is present, while
falling back to X11 when needed. CI launches the packaged app under headless
Weston and fails if the process exits during the smoke test.

The workflow builds browser packages on Ubuntu and each desktop installer on
its native runner. Artifacts are attached to the run as
`bitwarden-browser-<sha>` and `bitwarden-<platform>-<sha>`; they are not
published to F-Droid. See [`bitwarden/README.md`](bitwarden/README.md) for the
security model, Wayland escape hatch and queue maintenance.
