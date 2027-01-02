#!/usr/bin/env python3
"""Static contract checks for the Flutter expenses project (no build needed)."""

from __future__ import annotations

import json
import pathlib
import re
import sys
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parents[4]
FLUTTER = ROOT / "apps/expenses/flutter"


def check(condition: bool, message: str, failures: list[str]) -> None:
    if not condition:
        failures.append(message)


def main() -> int:
    failures: list[str] = []
    required = [
        "pubspec.yaml",
        "lib/main.dart",
        "lib/src/core/models.dart",
        "lib/src/data/expense_repository.dart",
        "lib/src/data/sqflite_expense_repository.dart",
        "android/app/build.gradle.kts",
        "android/app/src/main/AndroidManifest.xml",
        "android/app/src/main/kotlin/de/dbauer/expensetracker/MainActivity.kt",
        "scripts/build_android.sh",
    ]
    for rel in required:
        check((FLUTTER / rel).is_file(), f"missing {rel}", failures)

    gradle = (FLUTTER / "android/app/build.gradle.kts").read_text(encoding="utf-8")
    check('applicationId = "de.dbauer.expensetracker"' in gradle, "applicationId mismatch", failures)
    check('namespace = "de.dbauer.expensetracker"' in gradle, "namespace mismatch", failures)
    check("isCoreLibraryDesugaringEnabled = true" in gradle,
          "core library desugaring not enabled for flutter_local_notifications", failures)
    check("desugar_jdk_libs" in gradle, "desugar_jdk_libs dependency missing", failures)

    manifest = (FLUTTER / "android/app/src/main/AndroidManifest.xml").read_text(encoding="utf-8")
    check("ScheduledNotificationReceiver" in manifest,
          "ScheduledNotificationReceiver missing from AndroidManifest", failures)
    check("ScheduledNotificationBootReceiver" in manifest,
          "ScheduledNotificationBootReceiver missing from AndroidManifest", failures)

    build_script = (FLUTTER / "scripts/build_android.sh").read_text(encoding="utf-8")
    check("BASE_CODE=70000" in build_script and "6918" in build_script,
          "versionCode floor (>6918) missing", failures)
    check("EXPENSES_UPSTREAM_HEAD" in build_script,
          "build script does not consume EXPENSES_UPSTREAM_HEAD", failures)
    check("UPSTREAM_ANCHOR" not in build_script,
          "build script still treats the legacy patch anchor as upstream", failures)
    for field in ("app=expenses", "package=de.dbauer.expensetracker", "version_code=",
                  "version_name=", "sha256=", "apk="):
        check(field in build_script, f"build-info missing {field}", failures)

    workflow = (ROOT / ".github/workflows/expenses.yml").read_text(encoding="utf-8")
    check("EXPENSES_UPSTREAM_HEAD" in workflow,
          "expenses workflow does not resolve/pass the upstream head", failures)
    check(".watch-state.json" in workflow,
          "expenses workflow does not update the 10-day watch state", failures)
    check("git ls-remote" in workflow,
          "expenses workflow does not resolve upstream with git ls-remote", failures)

    catalog_path = FLUTTER / "assets/data/tilla_services.json"
    if catalog_path.is_file():
        data = json.loads(catalog_path.read_text(encoding="utf-8"))
        check(len(data) >= 590, f"expected ~593 Tilla services, got {len(data)}", failures)
        for entry in data:
            asset = FLUTTER / entry["iconAsset"]
            check(asset.is_file(), f"missing icon {entry['iconAsset']}", failures)
    else:
        failures.append("tilla_services.json missing")

    vendor_path = FLUTTER / "assets/data/worldvectorlogo_services.json"
    if vendor_path.is_file():
        vendor_data = json.loads(vendor_path.read_text(encoding="utf-8"))
        check(len(vendor_data) >= 80,
              f"expected >=80 WorldVectorLogo vendor icons, got {len(vendor_data)}", failures)
        seen_vendor_ids: set[str] = set()
        for entry in vendor_data:
            vid = entry.get("id", "")
            check(bool(vid) and vid not in seen_vendor_ids,
                  f"duplicate or empty vendor id {vid}", failures)
            seen_vendor_ids.add(vid)
            check(bool(entry.get("nameZh")) and bool(entry.get("aliases")),
                  f"vendor entry {vid} missing nameZh or aliases", failures)
            asset = FLUTTER / entry["iconAsset"]
            check(asset.is_file(), f"missing vendor icon {entry['iconAsset']}", failures)
            if asset.is_file() and asset.suffix == ".svg":
                try:
                    root = ET.parse(asset).getroot()
                    check(root.attrib.get("viewBox") == "0 0 48 48",
                          f"unexpected viewBox in {entry['iconAsset']}", failures)
                except ET.ParseError as exc:
                    check(False, f"invalid SVG {entry['iconAsset']}: {exc}", failures)
    else:
        failures.append("worldvectorlogo_services.json missing")

    pubspec = (FLUTTER / "pubspec.yaml").read_text(encoding="utf-8")
    check("flutter_svg:" in pubspec, "flutter_svg dependency missing", failures)
    check("assets/services/vendor/" in pubspec,
          "vendor SVG asset directory missing from pubspec", failures)
    check("assets/data/worldvectorlogo_services.json" in pubspec,
          "worldvectorlogo_services.json missing from pubspec", failures)

    dart_files = list((FLUTTER / "lib").rglob("*.dart"))
    check(len(dart_files) >= 15, f"expected >=15 dart files, got {len(dart_files)}", failures)
    for path in dart_files:
        text = path.read_text(encoding="utf-8")
        check("\t" not in text, f"tab indentation in {path.relative_to(ROOT)}", failures)
        check("TODO(codex)" not in text, f"unresolved TODO in {path.relative_to(ROOT)}", failures)

    if failures:
        for item in failures:
            print(f"FAIL: {item}", file=sys.stderr)
        return 1
    print(f"OK: expenses Flutter static checks passed ({len(dart_files)} dart files)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
