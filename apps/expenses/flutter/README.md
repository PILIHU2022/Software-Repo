# Expenses — Flutter (Material 3 Expressive)

This is the **Flutter Android implementation** of Recurring Expense Tracker
(package `de.dbauer.expensetracker`), replacing the legacy Kotlin/Compose patch
queue in CI while keeping the same application ID, signing key and on-device
SQLite database.

## Design

The UI is inspired by **Tilla** (subscription colour tiles, large average-spending
summary, month calendar with per-day bills, category/payment analytics, archive,
appearance / card layout / money / backup settings) and built with **Material 3
Expressive** tokens:

- Large rounded containers (20–32 dp radii), pill segmented controls, tonal
  surface layering, seed-color derived schemes plus 8 curated presets.
- Smooth press-scale feedback, wave renewal-progress indicators, predictive-back
  friendly routes and `disableAnimations` accessibility support.
- Bundled **593-brand Tilla catalogue** with transparent PNG logos plus **86
  WorldVectorLogo vendor icons** in SVG (`assets/data/tilla_services.json`,
  `assets/data/worldvectorlogo_services.json`, `assets/services/icons/` and
  `assets/services/vendor/`). The picker searches Chinese/English names and
  aliases, the editor auto-matches brands from the typed name, and manual icon
  selection always wins. Compatibility mapping for legacy `serviceId` strings
  such as `netflix` is kept.

## Data compatibility (important)

- **Application ID**: `de.dbauer.expensetracker` (unchanged).
- **Database file**: `<databases>/recurring-expenses` via `sqflite`, upgraded to
  schema version **15**. `onUpgrade` and open-time column checks handle upstream
  Room schemas (v2–v13) and patchwork schemas (v13 with `serviceId`, v14 with
  `uuid` / `modifiedAt` / `suspended` / `sync_deletions`) without dropping rows.
- **Signing**: CI signs with `PATCHWORK_*` secrets (falling back to
  `signing/patchwork-test.jks`), matching previously published F-Droid builds.
  `versionCode` starts at `70000 + revision` (strictly greater than legacy
  `6918`).
- **Backups**: `.rexp` export checkpoints WAL into the main database and writes a
  ZIP containing the self-contained `recurring-expenses` SQLite file (same
  archive name as upstream `DatabaseBackupRestore.kt`). Restore also accepts
  official backups that include `-wal`/`-shm` entries, validates ZIP entry names
  (Zip-Slip safe), closes the live DB, removes stale sidecar files, backs up the
  old file, swaps in the restored main database, reopens with migrations and can
  restart the Android process via the native MethodChannel `expenses_native`.

## Build

```bash
# Full release APK + F-Droid compatible build-info.txt (from repo root)
./scripts/build-app.sh expenses
# or directly:
./apps/expenses/flutter/scripts/build_android.sh --out dist

# Tests (run on a local machine or CI, not on the VPS workspace)
cd apps/expenses/flutter
flutter pub get
flutter test
```

Static checks without a Flutter SDK:

```bash
python3 apps/expenses/flutter/scripts/verify_static.py
```

## CI workflows

- `.github/workflows/expenses.yml` — builds on changes to `apps/expenses/flutter/**`
  (or manual dispatch), runs `flutter test` and the release build, publishes to
  F-Droid and advances the 10-day window.
- `.github/workflows/expenses-check.yml` — daily silent poll of upstream
  `DennisBauer/RecurringExpenseTracker` with the 10-day gate; dispatches
  `expenses.yml` only when upstream moved and the window elapsed.
