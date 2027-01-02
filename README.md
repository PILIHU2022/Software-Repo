**English** | [简体中文](README.zh-CN.md)

[![Gadgetbridge](https://github.com/PILIHU2022/Software-Repo/actions/workflows/gadgetbridge.yml/badge.svg)](https://github.com/PILIHU2022/Software-Repo/actions/workflows/gadgetbridge.yml)
[![Tailscale](https://github.com/PILIHU2022/Software-Repo/actions/workflows/tailscale-build.yml/badge.svg)](https://github.com/PILIHU2022/Software-Repo/actions/workflows/tailscale-build.yml)
[![Fcitx5 for Android](https://github.com/PILIHU2022/Software-Repo/actions/workflows/fcitx5.yml/badge.svg)](https://github.com/PILIHU2022/Software-Repo/actions/workflows/fcitx5.yml)
[![Bitwarden](https://github.com/PILIHU2022/Software-Repo/actions/workflows/bitwarden.yml/badge.svg)](https://github.com/PILIHU2022/Software-Repo/actions/workflows/bitwarden.yml)
[![Deploy Pages](https://github.com/PILIHU2022/Software-Repo/actions/workflows/deploy-pages.yml/badge.svg)](https://github.com/PILIHU2022/Software-Repo/actions/workflows/deploy-pages.yml)
[![License: GPL-3.0-only](https://img.shields.io/badge/license-GPL--3.0--only-blue.svg)](LICENSE)

# Software-Repo — Patchwork build overlay

A personal multi-project build workspace: a patch-based overlay for six Android
apps — **ScreenTime**, **RecurringExpenseTracker**, **Fcitx5 for Android**,
**BasicSync**, **Gadgetbridge** and **Tailscale** — plus the **Bitwarden** browser/desktop
clients, which are built here but are *not* Android/F-Droid apps. Two complete
source projects also live in this tree: **DataArk** (Kotlin/Compose) and
**BaiduNetGo** (Go headless core; Flutter Linux and Windows desktop
and Kotlin/Compose Android).
Most apps are built by applying ordered patch queues to current upstream code;
DataArk and BaiduNetGo are built as-is from their committed source. Signed APKs
are published through a signed F-Droid repository, BaiduNetGo's desktop
archives and Android APK are published as GitHub Releases plus update feeds, and
Bitwarden's browser extensions and three desktop packages are uploaded as
workflow artifacts.

> Personal project, not affiliated with or endorsed by the upstream authors
> (Dennis Bauer, Atharok, the Fcitx5 for Android contributors, Andrew Gunnerson,
> the Gadgetbridge contributors, Tailscale Inc., pengstem).

## What this is

A *patchwork overlay* monorepo for most apps, plus two complete source projects
committed in-tree:

1. **Patch queues** — `apps/<app>/patches/*.patch` for the Android apps and
   `desktop/bitwarden/patches/*.patch`: ordered changes that apply on top of
   the upstream branch with `git am -3`. The monitored branches are expenses
   `main`, screentime `main`, fcitx5 `master` (fcitx5-android's real default
   branch), tailscale `release-branch/1.106` and bitwarden/clients `main`.
2. **Build and publish automation** — CI fetches the current upstream head,
   applies the queue, rewrites the version, builds signed APKs and updates the
   signed F-Droid repository; separately, `baidunetgo.yml` builds BaiduNetGo
   directly from its complete source tree (Go core + Flutter desktop/Kotlin) for
   Linux and Windows desktop and Android, publishes the desktop archives and APK
   to tagged GitHub Releases and commits the desktop and Android update feeds;
   `bitwarden.yml` builds the browser extensions and the Windows, Linux and
   macOS desktop clients.
3. **Complete source projects** — `dataark/` (original Kotlin/Compose backup
   app) and `desktop/baidunetgo/` (Go headless core; Flutter Linux and Windows desktop
   and Kotlin/Compose Android). Neither is fetched from an
   upstream or built from a patch queue; BaiduNetGo's version comes from
   `desktop/baidunetgo/VERSION` and `REVISION`.

For the patch-queue apps, re-applying the queue to the latest upstream commit on
every build lets upstream fixes and features flow in without maintaining a
diverged fork. A patch that no longer applies fails the pipeline and opens an
issue instead of publishing stale code.

## Apps

| App | Upstream (branch) | Upstream revision | Patches | Built version |
| --- | --- | --- | --- | --- |
| RecurringExpenseTracker | [DennisBauer/RecurringExpenseTracker](https://github.com/DennisBauer/RecurringExpenseTracker) (`main`) | `39c3c0c` | 28 | `0.22.0-patchwork` (70019) |
| ScreenTime | [Atharok/ScreenTime](https://gitlab.com/Atharok/ScreenTime) (`main`) | `ec95b22` | 11 | `1.4.2-patchwork` (1405, arm64-v8a) |
| Fcitx5 for Android | [fcitx5-android/fcitx5-android](https://github.com/fcitx5-android/fcitx5-android) (`master`) | `a2734138` | 20 | `0.1.3-patchwork` (11217, arm64-v8a) |
| BasicSync | [chenxiaolong/BasicSync](https://github.com/chenxiaolong/BasicSync) (`master`) | `73e4b6f` | 4 | `3.31-patchwork` (26012808, arm64-v8a) |
| Gadgetbridge | [Freeyourgadget/Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge) (`master`) | `7ecb66f` | 9 | `2026.12.0-patchwork` (25822, arm64-v8a) |
| Tailscale | [tailscale/tailscale-android](https://github.com/tailscale/tailscale-android) (`release-branch/1.106`) | `bf0e20f` | 4 | `1.106.8-t0b1472be1-gb3a643b92` (299795372, arm64-v8a) |
| BaiduNetGo (desktop) | *in-tree* — source at [`desktop/baidunetgo/`](desktop/baidunetgo/) (no upstream; GPL-3.0; Go core + Flutter Linux and Windows) | — | — | `0.16.1` / REVISION `17` — desktop version `0.16.1.17`; Linux and Windows desktop (both Flutter) |
| BaiduNetGo (Android) | *in-tree* — same source tree, Kotlin/Compose UI (`com.pengstem.baidunetgo`; Flutter Android retained as parity reference) | — | — | `0.16.1` / REVISION `17` — initial `versionCode` 161170001, `versionName` `0.16.1.17.<seq>`; Kotlin APK (Go core wired; real-account read and main write operations verified on device, full backup runs / share-save / offline downloads / in-app update not live-tested) |
| Bitwarden | [bitwarden/clients](https://github.com/bitwarden/clients) (`main`) | *first CI run* | 2 | workflow artifacts — Chrome/Firefox/Edge, Linux/Windows/macOS |
| DataArk | *in-tree* — source at [`dataark/`](dataark/) (no upstream; GPL-3.0, icon from [Android-DataBackup](https://github.com/XayahSuSuSu/Android-DataBackup)) | — | — | `1.0.0` — full source committed, not a patch queue; CI is dormant (see below) |

**DataArk** — one of the two apps whose full source lives in this tree instead
of a patch queue (the other is BaiduNetGo). It is an original Kotlin/Compose
backup tool (package `dev.dataark.backup`, GPL-3.0-or-later) that archives other
apps' private `/data` via Root, Shizuku (ADB/root modes) or Dhizuku, with
tar+SHA-256 snapshots, atomic restore with SELinux/ownership repair, and honest
capability gating — Dhizuku is APK-only, and external `Android/data` requires
root. See [`dataark/README.md`](dataark/README.md) and the test notes in
[`dataark/research/`](dataark/research/). Its build workflow
[`.github/workflows/dataark.yml`](.github/workflows/dataark.yml) is
**intentionally dormant** (Feb-30 cron, unreachable branch filter, and an
`if: false` job guard): nothing runs it automatically or manually until the
triggers are consciously re-enabled.

**Bitwarden** — the browser extension and Electron clients are built from
`bitwarden/clients` plus a two-patch queue. The first patch adds an offline
**security check** to both the popup and the desktop window: weak, reused and
breached passwords, plus logins without a saved TOTP. HIBP lookups use the
five-character SHA-1 k-anonymity prefix, so no password or full hash leaves the
device; the page is not tied to a NodeWarden server. The second patch sets
Electron's `ozone-platform-hint=auto` and enables native Wayland decorations,
while keeping X11 fallback and an `ELECTRON_OZONE_PLATFORM_HINT=x11` escape
hatch. CI builds Chrome, Firefox and Edge packages on Linux and runs the native
desktop packaging on Ubuntu, Windows and macOS; the Linux job also boots the
packaged app under headless Weston. See
[`desktop/bitwarden/README.md`](desktop/bitwarden/README.md).

The Android apps are published in F-Droid (including BaiduNetGo's Kotlin/Compose
Android client). **BaiduNetGo's desktop builds and Bitwarden are not**:
BaiduNetGo desktop is built from the complete source tree and ships as a Linux
`.tar.gz` (Flutter) and a Windows portable zip (Flutter) to a GitHub
Release tagged `baidunetgo-desktop-<version>-<short_sha>` (never marked
`latest`) and as the `baidunetgo-linux-<sha>` / `baidunetgo-windows-<sha>`
workflow artifacts. Each build also commits the desktop update feed
`desktop/baidunetgo/update.json` (listing `linux-amd64` and `windows-amd64`) —
never an APK.

**ScreenTime** — daily usage history persisted in a local SQLite database, a new
analysis screen backed by that history (durations count up from zero while the
weekday bars and charts grow, with a dedicated **Analysis** settings category and
an in-app explanation of the local history), a grow-from-zero reveal animation
on the main and application-detail Canvas charts, cached rasterized app icons,
and no main-thread work at startup.

**RecurringExpenseTracker (Expenses)** — **now migrated to a full in-tree Flutter
source tree at [`apps/expenses/flutter/`](apps/expenses/flutter/)** (Material 3
Expressive, Tilla-inspired design: brand-coloured tiles, 593-brand logo catalog
from Tilla, month calendar, analytics charts, archive, settings hub, local
notifications and home-screen widget). CI builds and signs it via
`.github/workflows/expenses.yml` and `apps/expenses/flutter/scripts/build_android.sh`,
keeping package `de.dbauer.expensetracker` and upgrading the legacy
`recurring-expenses` SQLite database (official v13 / patchwork v14 → v15) in place
with compatible `.rexp` ZIP backups. Upstream polling lives in
`expenses-check.yml`. The Compose patch queue in `apps/expenses/patches/` is kept
as a historical reference and is no longer replayed in CI.

*Historical Compose patch-queue description (pre-Flutter):*

**RecurringExpenseTracker (Expenses)** — Tilla-style UI (coloured service tiles,
built-in catalog of 92 service icons, editor icon picker, name-based
suggestions), a plain `LazyColumn` list, a backup/restore fix that restarts the
database process and infers icons, and a new Tilla-style **Calendar** tab: month
card with 7-column 1:1 day cells and a locale-aware week start; day cells with
the date, an 18dp tinted service icon, a `+N` badge for multiple payments and a
paid check; day-detail cards below the month; arrow and swipe month paging; month
projection off the main thread; English, Simplified and Traditional Chinese
strings. Later patches add a Tilla-style home bar (sort/filter/menu), an
analytics screen, an archive screen, pause/resume (database v13), a redesigned
settings hub with seven preset themes (including Catppuccin) and a configurable
card layout. The home bar keeps its tap-to-cycle behaviour (week -> month ->
year, showing that period's spend), and every subscription card ends with its own
Material 3 Expressive **wavy** renewal bar: the share of the billing cycle
already used, the days used out of the total, and the days left until the next
charge. See [`docs/design/tilla-calendar.md`](docs/design/tilla-calendar.md).

**Fcitx5 for Android** — the Fcitx5 input method framework and engines on
Android, built from upstream `master` plus ten patches: an
`MANAGE_EXTERNAL_STORAGE` permission so librime can write a shared-storage
`sync_dir` (for example `Download/Rime-Sync`), a built-in Rime/Fcitx5
configuration file manager and UTF-8 editor with stale `.temp.userdb` cleanup at
startup, a horizontal back arrow in the file manager, and a Syncthing bridge.
Android forbids other apps from writing the app-private Rime directory, so the
bridge copies `Download/Rime-Sync/Rime-Arch` into it on demand, removes
`build/` and restarts Fcitx so Rime redeploys; trigger it from Advanced →
“Apply Syncthing Rime profile” or with
`adb shell am broadcast -a org.fcitx.fcitx5.android.action.RIME_IMPORT
-n org.fcitx.fcitx5.android/.receiver.RimeImportReceiver` (no-op when nothing
changed). One patch lets `build-logic` honour a downstream
`PATCHWORK_REVISION`; it is inert when the variable is unset, so upstream builds
are unaffected.

The 11xx patch wave adds a GitHub-style typing heatmap and statistics to the
app: the main settings page now opens with a 53-week contribution card
(customisable palette, tap-a-cell tooltip with the day's character count), the
IME records committed characters and corrections into a small Room database
(counts only, never text, password fields skipped), and a compact
“Statistics & heatmap” page exposes the palette, the tracking switch and reset.
Settings sub-pages render as Material 3 surface cards with a 64 dp top app bar
(dynamic colour on Android 12+, baseline M3 palette below), the whole settings
home page is regrouped into Input / Appearance & interaction / Tools & data /
System, and auto backups zip `shared_prefs` + `databases` once per version bump
(three kept) with a restore entry under Advanced, so settings, clipboard history
and typing statistics survive future updates. Only `arm64-v8a` is published (upstream produces per-ABI APKs
and no universal APK), and the APK is
about 52 MB.

**Tailscale** — the Android client for Tailscale's mesh VPN, built from
`release-branch/1.106` plus three patches: backport upstream #1001 so the
predictive-back gesture slides and fades instead of shrinking to 70%; make the
predictive animation follow `swipeEdge` (left-edge and right-edge swipes move in
opposite directions); and avoid Navigation Compose 2.10.2's early-swipe glitch
when a device-details page is opened and immediately swiped back. The release
APK is unsigned upstream; the pipeline builds the Go `libtailscale` AAR with
gomobile and signs the arm64 APK with the patchwork key. The package name matches
the official app but the signing key differs, so the official version must be
uninstalled first. CI is split into `tailscale-check.yml` (daily cron + 10-day
window; triggers the build only when a new upstream commit lands and the
window is due) and
`tailscale-build.yml` (push/workflow_dispatch, delegates to `app-build.yml`).

**Gadgetbridge** — Bluetooth wearables without the vendor's app. The queue
starts from upstream and adds nine patches:

* the **user interface runs on Jetpack Compose + Material 3 Expressive**: the
  settings tree (home, every sub-screen, the search), the first-run guide, the
  About page and the sleep score sheet are Compose, and the remaining XML screens
  inherit the larger Expressive shapes, so a settings change or a theme switch
  looks the same everywhere. Device-specific settings pages now also use Compose,
  including runtime-generated settings items, section cards and inline Material 3
  Expressive sliders, while dialogs, intents and custom controls keep their
  existing `Preference.performClick` behavior;
* the **first-run permissions page starts the full permission sequence with
  one tap**: it asks for the runtime permissions in one batch, then opens the
  unrestricted background battery screen and continues with notification
  access, autostart and the other special accesses. Android still requires each
  system confirmation; if the direct battery exemption screen is unavailable it
  falls back to the system battery optimization list;
* an **age-based sleep score**: when the device reports no score of its own, the
  recorded sleep stages are scored against the sleep duration recommended for
  the user's age (deep sleep share, REM share and efficiency included), shown in
  the day and week charts and in the dashboard widget, with a **breakdown sheet
  behind the score ring** and a chart setting to turn it off. A night is
  attributed to the day it ends on, so a 23:00–07:00 session counts toward the
  wake-up day;
* **sleep-stage shares in the day and week charts**: each stage tile now shows
  the stage duration and its share of total sleep, calculated from the recorded
  sessions and rounded to a whole percent. Awake is measured against time in
  bed, so it is not compared with a denominator that excludes it;
* a **backup that runs on every app open** — the one moment the process is
  guaranteed to be alive — with its own settings page, a retention period, a
  changeable folder and a reset action, instead of relying on WorkManager, which
  vendor ROMs routinely never run;
* the **database export writes a temporary file first**, validates the SQLite
  header and only then replaces the target, so a failing run (a revoked SAF
  grant, a moved document) can no longer truncate the previous backup, and a
  missing location is reported rather than silently skipped;
* the **Xiaomi music and time paths are made consistent**: a complete music
  snapshot (state, title, artist, position, duration) whenever metadata or
  playback state changes, identical repeats are no longer sent, a state-only
  callback can no longer drop a pending metadata update, and a metadata update
  no longer resets the watch to playing at 0:00; a finished release build signed
  from the environment, and the clock re-sent once per connection after the
  watch answers a device state request;
* a **pull-to-refresh that cannot stay stuck**: if a refresh is skipped because
  the device is disconnected, still initializing or already busy, the dashboard
  now ends the orphaned spinner instead of letting it consume every later pull;
  normal fetches still end through the existing completion broadcast, while the
  30-second bound can also hide the indicator of a slower sync that keeps running
  in the background.
* a **health summary for a month or a year**: steps and sleep in one place —
  total steps, the daily average over the days that recorded steps (missing days
  are not counted as zero), recorded and goal days, a bar chart and a top-ten
  daily step leaderboard, plus average sleep duration, sleep score, efficiency,
  deep/REM shares, sleep-goal nights and a sleep-quality leaderboard. The year
  view groups both halves by month. It opens from the navigation drawer and is
  also listed under the chart settings; the data reuses the same per-day
  `DailyTotals` and sleep sessions as the charts, and when several devices
  recorded the same day or night the largest total is used instead of summing
  them. Sleep is attributed to the day it ends on; a device score is preferred
  and the age-based estimate is used only when it is enabled and the device has
  no score.

The release APK is signed here rather than upstream: `PATCHWORK_SIGN_*` feeds a
small build patch, so the F-Droid repository serves a build whose package name
matches the official app but whose key does not.

**BasicSync** — Syncthing on Android, wrapped in a small Kotlin/Compose app
that only decides *when* Syncthing runs. The queue adds four patches on top of
the 3.29 release:

* the app now **opens on the sync page** — Syncthing's web UI is what the app is
  for, so it is no longer two taps deep in a settings list — and a **navigation
  drawer** (modal on phones, permanent on tablets and TVs) holds the pages that
  are actually used: sync, sync conflicts (with a badge), settings, network
  conditions and the sync schedule, plus the app version and the live Syncthing
  run state. The drawer's `WebView` is owned by the activity, so the web UI keeps
  its DOM state instead of reloading when switching pages;
* a **conflict management page**: every sync conflict shows its folder, its
  creation time and three actions — *Use conflict version* (replace the original
  with the conflict copy), *Keep original* (delete the conflict copy) and *Open
  folder* — behind confirmations, with per-item progress and readable errors.
  This works for direct-storage folders and for SAF folders, both resolved
  through the same document URIs Syncthing already reports;
* the Gradle build honours `PATCHWORK_VERSION_CODE`, `PATCHWORK_VERSION_NAME` and
  `PATCHWORK_ABI`, which the overlay needs because upstream derives its
  versionCode from `git describe` (a 5-bit commit-count field a long-lived queue
  would overflow) and would otherwise build the Go/Syncthing runtime for all
  four ABIs. All three variables are unset in upstream builds.

**BaiduNetGo (desktop, not F-Droid)** — a complete-source client for Linux and
Windows (both rendered with Flutter, with desktop multi-column layouts) over a
headless Go core, with the netdisk protocol layer based on baidupcs
(`internal/baidu`). The source — Go core, Flutter desktop UI and Android parity
reference (`flutter/`), Kotlin/Compose Android client (`android/`), build tools,
`VERSION`, `REVISION`, `update.json` — lives in `desktop/baidunetgo/`; there is
no upstream fetch, patch queue or prepared tree. The old MyGo UI (`app/`,
`main.go`, `mygo.json`) has been removed. The GPL-3.0 tree is built as-is: Linux
by `scripts/build-baidunetgo-flutter.sh --linux-only` (compiles the Go core into
`libbngcore.so`, runs `flutter build linux`, packages
`BaiduNetGo-<version>-linux-amd64.tar.gz`), Windows by
`scripts/build-baidunetgo-flutter.sh --windows-only` on a Windows host (compiles
`bngcore.dll`, runs `flutter build windows`, packages the portable
`BaiduNetGo-<version>-windows-amd64.zip`). The Linux archive, Windows zip and
`build-info.txt` files are uploaded as `baidunetgo-linux-<sha>` /
`baidunetgo-windows-<sha>` workflow artifacts and attached to a GitHub Release
tagged `baidunetgo-desktop-<version>-<short_sha>` (never marked `latest`); each
build also commits the desktop update feed `desktop/baidunetgo/update.json`.
Both Flutter desktop clients read it from Settings → Updates at
<https://raw.githubusercontent.com/PILIHU2022/Software-Repo/main/desktop/baidunetgo/update.json>
(the URL is baked into `bngcore` at build time and can be overridden in
Settings). Linux supports in-place install into a writable directory; Windows
downloads the zip and asks the user to extract it over the install folder. The desktop version is
`VERSION.REVISION` (`0.16.1.17`), and the feed lists `linux-amd64` and
`windows-amd64`. It is never an F-Droid package.

**BaiduNetGo (Android)** — the same complete-source tree's Kotlin/Compose client
(package `com.pengstem.baidunetgo`, GPL-3.0), the final Android target. The Go
core runs inside the app process as `libbngcore.so` (`-buildmode=c-shared`);
Kotlin starts it through a thin JNI bridge and talks to it over loopback
HTTP/JSON + SSE, so Linux, Windows and Android share one implementation. Settings,
backup, files, transfers, deduplication, sharing and sign-in all run through the
Go core; the legacy `:core` module, BouncyCastle, `material-icons-extended`
and `material-icons-core` have been removed. The Android client's interface
icons are 61 Mage Icons plus a ZoomOut derivative of Search (https://mageicons.com/, Apache-2.0) resource
drawables in `android/app/src/main/res/drawable/mage_*.xml`, exposed through
`ui/icons/MageIcons.kt`; their licence and per-icon sources are in
`android/app/src/main/assets/licenses/mage-icons/`. Flutter
Android source remains as a feature-parity reference and is not
built by CI. The Flutter reference and the Kotlin client target the same feature
set: sign-in with a QR code, **phone-number login** (the official Baidu login
page in an in-app WebView, whose Cookie is captured and saved automatically) or
a pasted Cookie; browsing, searching, uploading and downloading, renaming/
moving/copying/deleting and previewing pictures, text and video; and scheduled
mirroring of chosen folders and photo albums to the netdisk — each uploaded file
can be OpenPGP-encrypted into a `.gpg` (RFC 9580; `sq` or a compatible tool
opens new files, and older files still open with `gpg -d`), the same format the
desktop backup writes. The Go-core migration code is in place,
but real-account and on-device regression testing is still pending; see
[`desktop/baidunetgo/docs/MIGRATION.md`](desktop/baidunetgo/docs/MIGRATION.md).
`scripts/build-baidunetgo-kotlin.sh`
builds the Go core into `libbngcore.so`, runs Gradle and signs the APK from the
tree; the Flutter builder still has an Android parity mode for local checks, but
CI builds only `--linux-only`. The signed APK is published three ways: a tagged
GitHub Release (`baidunetgo-android-<version_name>-<short_sha>`, never marked
`latest`), the F-Droid repository, and the in-app update feed
`fdroid/baidunetgo/update.json` at
<https://software.sparkzh.top/baidunetgo/update.json>, which
`scripts/baidunetgo-android-feed.py` regenerates each build and
`deploy-pages.yml` deploys with the rest of `fdroid/`. It is signed with the
same committed patchwork test keystore as the other apps; the `dev.jks` inside
the `android/` tree is a development-only key and is never used.

Both Android apps with prebuilt native dependencies (RecurringExpenseTracker and
ScreenTime) are compiled **ARM only**: `KEEP_ABIS="arm64-v8a armeabi-v7a"`
in their `app.conf` makes `build-app.sh` strip `lib/x86/` and `lib/x86_64/` after
Gradle, then realign to 16 KB pages and re-sign the APK (v2/v3). Fcitx5's
`arm64-v8a` build is unchanged. BasicSync also ships `arm64-v8a`
only, but there the filter is applied *before* the build: the queue's version
patch narrows the ABI splits to `PATCHWORK_ABI`, so the embedded Go/Syncthing
runtime is compiled once instead of four times.

## F-Droid repository

Repository (custom domain, served and TLS-terminated in front of GitHub Pages;
verified):

```
https://software.sparkzh.top/repo
```

The index returns HTTP 200, and `index-v2.json` lists
`de.dbauer.expensetracker` **6806**, `com.atharok.screentime` **1303** and
`org.fcitx.fcitx5.android` **11203**.
Landing page: <https://software.sparkzh.top/>. The GitHub Pages URL
<https://pilihu2022.github.io/Software-Repo/repo> redirects to this domain.

Add it in F-Droid: **Settings** → **Repositories** → **Add repository** → paste
the URL (it must end in `/repo`) → check the fingerprint in the repository
details. Signing certificate:

```
SHA-256: D3:34:88:79:40:65:C9:2E:37:0D:24:A1:0E:61:4E:1E:64:E3:19:B7:5E:6F:8B:B7:C4:AA:D6:7F:3A:5B:5E:01
```

> Package names match the official apps, but the signing key differs. Android
> rejects updates across keys, so uninstall the official app first — which
> deletes its data, so back it up. This applies to all three apps, including
> Fcitx5 for Android: switching from the official or F-Droid build requires
> uninstalling it, and the Rime user data under `Download/Rime-Sync` is only
> preserved if you back it up yourself.

Raw fallback for when Pages is unavailable:

```
https://raw.githubusercontent.com/PILIHU2022/Software-Repo/main/fdroid/repo
```

(raw.githubusercontent.com has no directory listing; use this as the repository
address — F-Droid requests `index-v2.json` under it.)

Both addresses serve the same signed index. The index advertises the canonical
repository address (the custom domain), so some clients warn about an address
mismatch when the raw URL is used; the content is identical.

Every published app has a 512x512 source icon at
`fdroid/icons-src/<package>.png`. The publish script copies it to
`fdroid/repo/<package>/en-US/icon.png` (index-v2) and
`fdroid/repo/icons/<package>.<versionCode>.png` (legacy index-v1), then adds the
`icon` field to index-v1 and re-signs it. `fdroid update` can prune existing
content-addressed index-v2 icons while indexing a newly added package, so the
icon helper restores those from the same sources. These APKs use adaptive XML
launcher icons, which `fdroid update` cannot extract, so the repository ships
the icons itself. Add the matching icon source when adding an app.

## How automation works

Every app has its own pipeline workflow — `expenses.yml`, `screentime.yml`,
`fcitx5.yml`, `basicsync.yml`, `gadgetbridge.yml` and the Tailscale pair
(`tailscale-check.yml` + `tailscale-build.yml`) — and each of them only
declares that app's triggers, delegating the work to the reusable
`app-build.yml`. A pipeline only ever starts for its own app: its `push` trigger
is limited to `apps/<app>/**` (plus its workflow file), so a commit for one app
never starts a build for another, and nothing at all runs for a docs-only or
`scripts/**` commit. Each pipeline runs daily at its own minute; GitHub crons
cannot express "every 10 days" (a `*/10` day-of-month rule would fire on the
1st, 11th, 21st and 31st), so the run gates itself on that app's timestamp in
`.watch-state.json` and builds only once the 10 days have passed **and** the
upstream SHA differs from `fdroid/.build-state.json`. A delayed or missed day
only shifts that app's window.

When the upstream moved, the queue is re-anchored before building:
`scripts/rebase-queue.sh` fetches the new head, applies the queue with `git am
-3`, exports the applied commits back into `apps/<app>/patches` (keeping the
existing file names) and records the new anchor in `apps/<app>/upstream.txt`;
the watch job commits that with `[skip ci]`. A queue that no longer applies
fails the run and opens an issue instead of publishing stale code — it is never
anchored backwards onto the fallback commit, and the 10-day window is only
advanced by a run that really built and published.

`app-build.yml` holds the shared jobs, one app per run:

1. **watch** — `git ls-remote` the app's upstream branch, compare it with
   `fdroid/.build-state.json`, apply the 10-day gate, re-anchor the queue;
2. **build** — mirror clone in `.cache/mirror/<app>.git`, fresh checkout,
   optional recursive submodule update (fcitx5), `git am -3` over the queue,
   version handling, Gradle release build, keystore signing, an ARM ABI strip
   plus 16 KB realign and re-sign when `KEEP_ABIS` is set, then `apksigner` /
   `aapt` verification. The fcitx5 leg additionally frees ~10 GB of runner
   disk and installs `extra-cmake-modules`/`gettext`, NDK 28.0.13004108, CMake
   3.31.6 and build-tools 36.1.0; the tailscale leg frees disk, installs
   NDK 23.1.7779620/build-tools 36.0.0/platform 36, sets up Go 1.27.x, runs
   `make libtailscale` and signs the unsigned arm64 release APK;
3. **publish** — `publish-fdroid.sh` keeps at most 3 APKs per package, dedupes
   by `(package, versionCode)`, signs the index with fdroidserver (`fdroid
   update`), commits `fdroid/repo` and `.build-state.json` with `[skip ci]`,
   updates the README table and deploys Pages. A failed build keeps its old
   state, so that app's next run retries it;
4. **record** — advance that app's 10-day window, only after build and publish
   succeeded;
5. **notify** — open or comment on a **“Patchwork build failed”** issue with the
   run link and a local reproduction command, and close it once a run recovers.

There is no workflow that builds every app anymore: `app-build.yml` is reusable
and takes the app id as its only input, so a manual run means dispatching that
app's workflow (or `scripts/build-app.sh <app>` locally).

Tailscale uses the two-workflow shape: `tailscale-check.yml` is the daily
cron/10-day check; when upstream moved it re-anchors the queue and commits that
with `[skip ci]`, then triggers `tailscale-build.yml` only when the window is
due. `tailscale-build.yml` has the push and manual-dispatch triggers and
delegates the actual build/publish pipeline to `app-build.yml`.

`baidunetgo.yml` builds BaiduNetGo directly from the complete source tree in
`desktop/baidunetgo/`: a push touching `desktop/baidunetgo/**`, the
Flutter/Kotlin build scripts, a feed script or the workflow file builds
immediately, and a manual `workflow_dispatch` always builds. There is no
upstream fetch, patch replay, watch window or fallback. The `test` job runs the
version and feed regression scripts plus `go vet`/`go test`/`go build ./...`,
`flutter test` and the Kotlin unit tests; the desktop jobs build the Linux
bundle with `build-baidunetgo-flutter.sh --linux-only` and the Windows portable
zip with `build-baidunetgo-flutter.sh --windows-only`, upload them as the
`baidunetgo-linux-<sha>` / `baidunetgo-windows-<sha>` artifacts, publishes them
to a Release tagged `baidunetgo-desktop-<version>-<short_sha>` (never `latest`)
and commits `desktop/baidunetgo/update.json` (feed at
<https://raw.githubusercontent.com/PILIHU2022/Software-Repo/main/desktop/baidunetgo/update.json>,
`linux-amd64` and `windows-amd64`); the `android` job builds the Go core and the
Kotlin APK with `build-baidunetgo-kotlin.sh`, publishes it to a
`baidunetgo-android-<version_name>-<short_sha>` Release and the F-Droid
repository, and commits the Android feed `fdroid/baidunetgo/update.json`
(<https://software.sparkzh.top/baidunetgo/update.json>, deployed by
`deploy-pages.yml`). Flutter Android is not built in CI. The former
`baidunetgo-flutter.yml` has been deleted and merged into this workflow; the old
`build-baidunetgo.sh`, `build-baidunetgo-android.sh` and
`build-baidunetgo-arch.sh` scripts were removed with the patch queue.

The last full build
([run 40076793167](https://github.com/PILIHU2022/Software-Repo/actions/runs/40076793167))
is green. Pages was enabled once manually (Settings → Pages → Build and
deployment → Source: “GitHub Actions”); `GITHUB_TOKEN` cannot create the site.
The site is published on the custom domain `software.sparkzh.top` (a `CNAME`
file in `fdroid/` keeps it attached), and GitHub Pages redirects the
`pilihu2022.github.io` URL there.

`deploy-pages.yml` is the hourly safety net (`17 * * * *`, plus `fdroid/**`
pushes): it publishes the committed `fdroid/` without rebuilding and stays green
while Pages is unavailable.

## Version scheme

```
versionCode = upstream versionCode × 100 + PATCHWORK_REVISION
versionName = "<upstream versionName>-patchwork"
```

`PATCHWORK_REVISION` defaults to the number of commits on `HEAD` touching
`apps/<app>` (max 99, overridable via the `PATCHWORK_REVISION` environment
variable). Counting the whole app directory — not only its patch queue — is
what lets a non-patch change such as `KEEP_ABIS` ship a new installable build:
every downstream commit bumps `versionCode` even when upstream did not change.

| App | Upstream versionCode / versionName | App-dir commits | Result |
| --- | --- | --- | --- |
| ScreenTime | `13` / `"1.4.1"` | 4 | `1304` / `"1.4.1-patchwork"` |
| RecurringExpenseTracker | `68` / `"0.21.4"` | 11 | `6811` / `"0.21.4-patchwork"` |
| Fcitx5 for Android | `112` (arm64-v8a) / `"0.1.3"` | 7 | `11207` / `"0.1.3-patchwork"` |
| BasicSync | `256048` / `"3.29"` | 2 | `25604802` / `"3.29-patchwork"` |
| Gadgetbridge | `257` / `"2026.11.1"` | 5 | `25700` / `"2026.11.1-patchwork"` |

For fcitx5 the upstream code is itself ABI-dependent
(`baseVersionCode × 10 + ABI id`, where arm64-v8a is 2), so the full formula is:

```
versionCode = (baseVersionCode × 10 + abiId) × 100 + PATCHWORK_REVISION
```

`app/build.gradle.kts` has no `versionCode` line in fcitx5-android: build-logic
computes it in `Versions.calculateVersionCode()`. Patch `0003` therefore reads
the optional `PATCHWORK_REVISION` environment variable there, and
`build-app.sh` exports it together with `BUILD_ABI` and `BUILD_VERSION_NAME`
(`VERSION_STYLE=build-logic`) instead of rewriting a file. Unset, the upstream
code is returned unchanged. Because the per-ABI order is preserved
(`111xx < 112xx < 113xx`), publishing `armeabi-v7a` later would not conflict
with the arm64 build.

**BasicSync** is different again: upstream computes versionCode from
`git describe` as `major << 16 | minor << 11 | commit-count << 3 | abi`, so a
downstream queue would eat into a 5-bit counter and, at 32 commits past the last
tag, wrap into the next release's number. `build-app.sh`'s
`VERSION_STYLE=pinned` branch therefore reads `v<major>.<minor>-<count>-g<sha>`
from the applied worktree, rebuilds the upstream part of the code, and pins the
result through the environment:

```
versionCode = (major << 16 | minor << 11 | count << 3) × 100 + PATCHWORK_REVISION
versionName = "<major>.<minor>-patchwork"
```

**Tailscale** cannot use the ×100 formula: upstream's versionCode is the current
Unix minute times 10 (around 300,000,000), so multiplying by 100 overflows the
32-bit field. `VERSION_STYLE=tailscale` runs `make tailscale.version`, keeps the
native `VERSION_LONG` (for example `1.106.8-t0b1472be1-g<sha>`) as
`versionName`, and uses

```
versionCode = (now / 60 * 10) + PATCHWORK_REVISION
```

The timestamp keeps rebuilds installable and the revision still distinguishes
commits touching `apps/tailscale`. The Go version stamps stay native, so
Tailscale's own version reporting keeps working.

A single ABI is built per invocation (`BUILD_ABI=arm64-v8a`), so no ABI
digit is added and each published APK carries the architecture it was built for.
The patch also narrows the ABI splits, which keeps the embedded Go/Syncthing
runtime to one architecture.

**BaiduNetGo** keeps its version in the complete source tree:
`desktop/baidunetgo/VERSION` (`MAJOR.MINOR.PATCH`) and `REVISION`, both bumped
by hand. Desktop builds (Linux and Windows Flutter) use the four-segment
version `VERSION.REVISION` (`0.16.1.17`); the Android build (and the Flutter
Android parity build) computes:

```
VERSION_PART = MAJOR × 1000 + MINOR × 10 + PATCH
VERSION_BASE = VERSION_PART × 100 + REVISION
versionCode  = VERSION_BASE × 10000 + BUILD_SEQ
versionName  = MAJOR.MINOR.PATCH.REVISION.BUILD_SEQ
```

With the current `0.16.1` / `17` and `BUILD_SEQ=1`, that is versionCode
`161170001` and versionName `0.16.1.17.1`. There is no patch count and no 99
cap; `BUILD_SEQ` comes from `BNG_BUILD_NUMBER` (`github.run_number` in CI, a
local counter otherwise), so even rebuilding the same tree yields a **strictly
larger** versionCode. That is what makes in-place updates lossless: the same
applicationId plus the same signing key means Android installs the new APK over
the old one and keeps the app's data (session, settings, transfers, backup and
dedup state). A different key would mean `INSTALL_FAILED_UPDATE_INCOMPATIBLE`,
i.e. an uninstall and all data gone, so `signing/patchwork-test.jks` must stay
the one key; `build-info.txt` records `signer_sha256` for every Android build.
The scripts refuse versions at or below the last published Android versionCode
(`100097055`, 0.10.0-patchwork.55) and desktop version (`0.10.0.97`) and fail
hard on overflow. The Android applicationId remains `com.pengstem.baidunetgo`;
Arch is not built.

## Repository layout

```
.
├── README.md                  # English (this file)
├── README.zh-CN.md            # Simplified Chinese
├── LICENSE                    # GPL-3.0-only
├── apps/
│   ├── expenses/{app.conf,patches/}     # 0001..0018, KEEP_ABIS=ARM
│   ├── screentime/{app.conf,patches/}   # 0001..0011, KEEP_ABIS=ARM
│   ├── fcitx5/{app.conf,patches/}       # 0001..0017
│   ├── basicsync/{app.conf,patches/}    # 0001..0004, VERSION_STYLE=pinned
│   └── tailscale/{app.conf,patches/}    # 0001..0003, VERSION_STYLE=tailscale
├── desktop/
│   ├── baidunetgo/            # complete source: Go core + Flutter desktop (Linux/Windows) and Android parity + Kotlin Android, VERSION/REVISION, update.json
│   └── .build-state.json                # last upstream commit built
├── .watch-state.json          # last per-app 10-day window
├── scripts/
│   ├── baidunetgo-feed.py       # write the update feed (update.json)
│   ├── baidunetgo-android-feed.py # write the Android update feed
│   ├── build-app.sh             # fetch, patch, version, build, verify
│   ├── build-baidunetgo-flutter.sh # build the Flutter Linux/Windows desktop packages (Android parity mode for local checks)
│   ├── build-baidunetgo-kotlin.sh # build the Go core + Kotlin Android APK and sign it
│   ├── check-upstream.sh        # upstream SHA diff -> CI matrix
│   ├── publish-fdroid.sh        # APKs + signed index
│   ├── test-baidunetgo-feed.sh  # its regression test
│   ├── test-baidunetgo-android-feed.sh # the Android feed's regression test
│   ├── test-baidunetgo-version.sh # the version scheme's regression test (lossless updates)
│   ├── test-publish-fdroid.sh # publisher regression test
│   └── sync-patches.sh        # copy queues from authoring clones
├── fdroid/
│   ├── config.yml
│   ├── metadata/*.yml
│   ├── repo/                  # APKs + index, committed by CI
│   └── .build-state.json
├── signing/patchwork-test.jks # deliberately public test key
├── docs/design/               # calendar spec, Expenses architecture
└── .github/workflows/{build,baidunetgo,deploy-pages}.yml
```

## Build locally

Prerequisites for the Android apps: bash, Git, JDK 21, Android SDK 37 (preview
platform and build-tools); expenses/screentime also need `zip` to strip the
non-ARM ABIs. They need no NDK.

Tailscale additionally needs Go 1.27.x and an Android NDK (upstream pins
23.1.7779620, which CI installs) plus platform 36 and build-tools 36.0.0.
`build-app.sh tailscale` runs `make libtailscale` (gomobile) before Gradle and
signs the unsigned arm64 release APK; set `TOOLCHAINDIR` to a Go toolchain if
`go` is not on `PATH`.

BaiduNetGo is built from its complete source tree: Go (the version in
`desktop/baidunetgo/go.mod`). Linux desktop uses Flutter and needs the
GTK 3/clang/cmake/ninja/pkg-config build packages (the workflow installs
`clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev`); Windows desktop
uses Flutter on a Windows host with Visual Studio C++ tools (and `zip` or
PowerShell `Compress-Archive` for packaging); the Android Kotlin APK needs the
Android SDK/NDK and JDK 21.

Both desktop targets of `build-baidunetgo-flutter.sh` accept `BNG_DESKTOP_FEED_URL`
to embed the default update feed into `libbngcore.so` / `bngcore.dll` with `-X
...defaultFeed=<url>` and grep the built core library to confirm it linked.
Desktop builds reject versions at or below `0.10.0.97`. The embedded feed is
read by both Flutter desktop clients through the Go core API.

BasicSync needs the most unusual toolchain of the Gradle-only apps: Android SDK
packages `build-tools;37.0.0`, `platforms;android-37.0` and
`ndk;30.0.16248370` (the NDK version `app/build.gradle.kts` pins), a Go
toolchain on `PATH`, and the two pinned submodules (`external/go` and
`external/syncthing`, ~200 MB) because the app builds Syncthing as a Go library
with `gomobile`. The first build compiles the Go toolchain and gomobile itself and
takes 8–12 minutes; later builds reuse them. `apps/basicsync/app.conf` sets
`SUBMODULES=recursive`, so `build-app.sh` fetches the submodules right before
Gradle, and `--no-build` still stops before that. `GOCACHE` must point inside the
repository (or any writable directory) when `$HOME` is not writable.

Fcitx5 for Android needs more: Android SDK packages `platforms;android-36`,
`build-tools;36.1.0`, `cmake;3.31.6`, `ndk;28.0.13004108`, the host packages
`extra-cmake-modules` and `gettext` (`msgfmt`), 19 git submodules (~450 MB, one
of them the 364 MB shallow `prebuilt`), and roughly 13 GB of free disk for the
SDK, Gradle cache, checkout and build outputs. Expect 15–30 minutes on a 4-vCPU
machine (about 3 minutes on a warm 16-core cache). `build-app.sh` runs
`git submodule update --init --recursive` just before Gradle when
`SUBMODULES=recursive`, which `apps/fcitx5/app.conf` sets; `--no-build` stops
before that and does not download them.

When unset, `ANDROID_HOME`, `ANDROID_USER_HOME` and `GRADLE_USER_HOME` default
to `<repo>/.toolchain/`:

```bash
export ANDROID_HOME=/home/Spark/Projects/GitHub_APPS/.toolchain/android-sdk
export ANDROID_USER_HOME=/home/Spark/Projects/GitHub_APPS/.toolchain/android-home
export GRADLE_USER_HOME=/home/Spark/Projects/GitHub_APPS/.toolchain/gradle-home

./scripts/build-app.sh expenses --no-build    # fetch + patch + rewrite version
./scripts/build-app.sh expenses              # full build into dist/
./scripts/build-app.sh screentime --out dist
./scripts/build-app.sh fcitx5 --no-build     # fetch + patches, no submodules (11203)
./scripts/build-app.sh fcitx5 --out .toolchain/tmp/fcitx5-dist
./scripts/check-upstream.sh                  # JSON status; --all/--apps select apps
./scripts/publish-fdroid.sh --apk-dir dist   # rebuild fdroid/repo + index
./scripts/sync-patches.sh --check            # compare queues with the clones
./scripts/test-publish-fdroid.sh dist/RecurringExpenseTracker-0.21.4-patchwork.apk

# BaiduNetGo: Linux desktop (Flutter), Windows desktop (Flutter, run on Windows),
# Android (Kotlin, which also builds the Go core). --version-only prints the version.
./scripts/build-baidunetgo-flutter.sh --linux-only
./scripts/build-baidunetgo-flutter.sh --windows-only
./scripts/build-baidunetgo-kotlin.sh --out dist/baidunetgo-kotlin-android
./scripts/build-baidunetgo-kotlin.sh --version-only
# Local parity only: the Flutter builder's default mode still builds the
# Flutter Android APK; CI does not build it.
./scripts/build-baidunetgo-flutter.sh --out dist/baidunetgo-flutter-android
./scripts/test-baidunetgo-version.sh
./scripts/test-baidunetgo-feed.sh
./scripts/test-baidunetgo-android-feed.sh
```

`dist/build-info.txt` from `build-app.sh` records `upstream_commit`,
`version_code`, `version_name`, `variant`, `built_at`, `apk`, `apk_size` and
`sha256`, plus `abi` for per-ABI builds such as fcitx5 and `abis` for the
ARM-only apps. BaiduNetGo's builds write `build-info.txt` into their `--out`
directory with `source_commit`, `update_feed`, `version_source`, `revision`,
`version_base`, `build_seq`, `version_code`, `version_name`, `version`,
`built_at`, `sha256` and the artifact fields (`apk`/`apk_size` for Android,
`linux_archive`/`linux_archive_size` for Linux, `windows_archive`/`windows_archive_size` for Windows); the Android file also records
`signer_sha256`. Build caches (`.cache/`) and
outputs (`dist/`) are gitignored.

If the GitHub HTTPS clone stalls (a broken local proxy, for example), rewrite
only that run to SSH instead of changing the scripts:

```bash
GIT_CONFIG_COUNT=1 \
GIT_CONFIG_KEY_0='url.ssh://git@github.com/.insteadOf' \
GIT_CONFIG_VALUE_0='https://github.com/' \
GIT_SSH_COMMAND='ssh -F /dev/null -o BatchMode=yes' \
./scripts/build-app.sh fcitx5
```

## Updating the patches

Patches are authored in five separate app clones; this repository only consumes
the exported files. Expenses and ScreenTime keep their queue in
`.patchwork/patches/` (or on a `patchwork` branch); fcitx5-android keeps it on
the `feat/rime-sync-manager` branch, exported with
`git format-patch master..feat/rime-sync-manager`.

```bash
# 1. Develop on a feature branch in the app clone
cd apps/ScreenTime
git switch -c feat/my-change main
# ... edit, build, commit ...

# 2. Export the queue in the same format as the existing patches
rm -f .patchwork/patches/*.patch
git format-patch main..feat/my-change \
  -o .patchwork/patches --no-signature --zero-commit --no-numbered

# 3. Sync into this repository, commit and push; CI rebuilds
cd ../..
./scripts/sync-patches.sh
git add apps/screentime/patches
git commit -m "Update ScreenTime patch queue"
git push origin main
```

`./scripts/sync-patches.sh --check` reports differences only (exit code 1 when
out of sync) and is suitable for CI or a local pre-commit check. For expenses
and screentime, if the clone is not on the `patchwork` branch, the script reads
the queue from that branch via `git archive` and never modifies the clone. For
fcitx5 it exports from `feat/typing-heatmap`, and if the clone is unavailable
it falls back to the staged queue in `.toolchain/tmp/fcitx5-patches`
(override with `FCITX5_PATCHES_DIR`; `FCITX5_BRANCH` and `FCITX5_BASE` select
the branch and base).

Patches must stay exportable from upstream `main` and still apply with
`git am -3`; CI checks out with `fetch-depth: 0` so the three-way merge has full
history.

## Signing / security notes

**`signing/patchwork-test.jks` is a test keystore committed on purpose**, with
the public alias `patchwork` and password `patchwork123`.

- CI can build signed APKs with zero secrets.
- Anyone who can read this repository can also sign updates with the same key.
- It is not a security boundary; use it for personal builds only.

To replace it, create a new keystore, store it base64-encoded in the
`PATCHWORK_KEYSTORE_BASE64` secret, and set `PATCHWORK_STORE_PASSWORD`,
`PATCHWORK_KEY_ALIAS` and `PATCHWORK_KEY_PASSWORD`. Also update
`fdroid/config.yml` so the index is signed with the new key. A new key makes
F-Droid treat this as a different repository, and installed apps must be
uninstalled before they can be updated.

## Docs

- [`docs/design/tilla-calendar.md`](docs/design/tilla-calendar.md) — the
  reverse-engineered Tilla 2.8 calendar spec (layout, sizes, day-cell state
  priority, gesture thresholds, data model) behind patches `0011`–`0015`.
- [`docs/design/expenses-architecture.md`](docs/design/expenses-architecture.md)
  — architecture map of RecurringExpenseTracker (`feat/tilla-ui`): modules, Room
  layer, recurrence semantics, UI insertion points, date projection.

Both are snapshots from the time of writing; treat them as design rationale,
not as line-by-line truth.

## License

Copyright (C) 2026 PILIHU2022 (Spark).

This repository — build scripts, CI, documentation, the patch queues and the
complete-source BaiduNetGo tree — is licensed under **GPL-3.0-only**. See
[`LICENSE`](LICENSE) for the full text.

**Why GPL-3.0-only.** The patches are derivative works of free-software
upstreams: ScreenTime is GPL-3.0-or-later, RecurringExpenseTracker is
GPL-3.0-only and Fcitx5 for Android is LGPL-2.1-only (whose section 3 allows
relicensing under GPL v2 or later). GPL-3.0-only is compatible with all three,
and it avoids a mixed “only / or-later” grant across the repository.

The published APKs are built from those upstream projects and are distributed
under the upstream terms: GPL-3.0 for expenses and screentime, **LGPL-2.1-only**
for Fcitx5 for Android. Their corresponding source is the upstream repositories,
at the revisions listed above, plus the patch queue in this repository. The
per-app F-Droid metadata keeps each upstream project's own license declaration
(`License: LGPL-2.1-only` for fcitx5, `GPL-3.0-only` /
`GPL-3.0-or-later` for the other two).

BaiduNetGo in `desktop/baidunetgo/` is distributed under GPL-3.0; its `NOTICE`
records the upstream Apache-2.0 portions and the GPL-3.0 transitive dependencies
(baidu-tools and Baidu-Login) linked through baidupcs.

`signing/patchwork-test.jks` and its passwords are a **public test signing
key**, not a secret, and carry no trust expectation: anyone can sign APKs with
it. Rotate it for anything beyond personal use. The rest of the repository —
scripts, CI, docs, patches — is GPL-3.0-only.

This is a personal fork/patch collection, not affiliated with or endorsed by the
upstream authors (Dennis Bauer / Atharok).
