#!/usr/bin/env python3
"""Validate Plezy TV fork build workflow invariants (.github/workflows/plezy-tv-builds.yml).

Catches CI runner regressions locally before pushing:
1. Windows job bootstraps Flutter via `./.github/actions/setup-flutter-git`
   (pure git + PowerShell, avoiding `windows-2025` missing `unzip.exe`).
2. Android job caches `~/.m2/repository/org/robolectric/android-all-instrumented`,
   avoids `-Drobolectric.offline=true` (`LocalDependencyResolver`), runs
   `:app:testDebugUnitTest` with `--stacktrace`, and pre-fetches every SDK API
   level referenced by `@Config(sdk = [...])` across `android/app/src/test/`
   plus Flutter's `compileSdkVersion` and `targetSdkVersion`.
3. Public CI release builds do not reference personal `RADIODECK_DEFAULT_URL` or
   `RADIODECK_PLEX_MACHINE_ID` variables.
"""

from __future__ import annotations

import pathlib
import re
import sys

# Mapping from Android API level -> Robolectric 4.16.x `android-all-instrumented` version key.
ROBOLECTRIC_SDK_VERSIONS: dict[int, str] = {
    23: "6.0.1_r3-robolectric-r1-i7",
    24: "7.0.0_r1-robolectric-r1-i7",
    25: "7.1.0_r7-robolectric-r1-i7",
    26: "8.0.0_r4-robolectric-r1-i7",
    27: "8.1.0-robolectric-4611349-i7",
    28: "9-robolectric-4913185-2-i7",
    29: "10-robolectric-5803371-i7",
    30: "11-robolectric-6757853-i7",
    31: "12-robolectric-7732740-i7",
    32: "12.1-robolectric-8229987-i7",
    33: "13-robolectric-9030017-i7",
    34: "14-robolectric-10818077-i7",
    35: "15-robolectric-13954326-i7",
    36: "16-robolectric-13921718-i7",
}

CONFIG_SDK_RE = re.compile(r"@Config\([^)]*\bsdk\s*=\s*\[([^\]]+)\]")
FLUTTER_SDK_PROP_RE = re.compile(r"\bval\s+(compileSdkVersion|targetSdkVersion)\s*:\s*Int\s*=\s*(\d+)")
PREFETCH_KEY_RE = re.compile(r'\["([^"]+)"\]\s*=\s*"([0-9a-f]{128})"')


def collect_required_android_sdks(repo_root: pathlib.Path) -> set[int]:
    sdks: set[int] = set()
    test_root = repo_root / "android" / "app" / "src" / "test"
    if test_root.is_dir():
        for kt_file in test_root.rglob("*.kt"):
            text = kt_file.read_text(encoding="utf-8")
            for match in CONFIG_SDK_RE.finditer(text):
                for token in match.group(1).split(","):
                    token = token.strip()
                    if token.isdigit():
                        sdks.add(int(token))

    # Resolve Flutter's default compileSdkVersion & targetSdkVersion when available.
    flutter_ext_candidates = [
        repo_root
        / ".tooling"
        / "flutter"
        / "packages"
        / "flutter_tools"
        / "gradle"
        / "src"
        / "main"
        / "kotlin"
        / "FlutterExtension.kt",
    ]
    found_flutter_defaults = False
    for ext_path in flutter_ext_candidates:
        if ext_path.is_file():
            for match in FLUTTER_SDK_PROP_RE.finditer(ext_path.read_text(encoding="utf-8")):
                sdks.add(int(match.group(2)))
                found_flutter_defaults = True

    if not found_flutter_defaults:
        sdks.update({35, 36})

    return sdks


def validate_workflow_text(workflow_text: str, required_sdks: set[int]) -> list[str]:
    errors: list[str] = []

    # 1. Windows job must use `./.github/actions/setup-flutter-git` rather than subosito/flutter-action.
    build_windows_idx = workflow_text.find("  build-windows:")
    build_android_idx = workflow_text.find("  build-android:")
    if build_windows_idx == -1 or build_android_idx == -1:
        errors.append("Expected both `build-windows:` and `build-android:` jobs in plezy-tv-builds.yml")
        return errors

    windows_block = workflow_text[build_windows_idx:build_android_idx]
    if "uses: ./.github/actions/setup-flutter-git" not in windows_block:
        errors.append(
            "build-windows must bootstrap Flutter with `uses: ./.github/actions/setup-flutter-git` "
            "(subosito/flutter-action requires `unzip.exe`, which windows-2025 omits from Git Bash PATH)"
        )
    if "subosito/flutter-action" in windows_block:
        errors.append("build-windows must not invoke `subosito/flutter-action` on Windows runners")

    # 2. Android job Robolectric cache, stacktrace logging, and SDK prefetch coverage.
    android_block = workflow_text[build_android_idx:]
    if "~/.m2/repository/org/robolectric/android-all-instrumented" not in android_block:
        errors.append("build-android must cache `~/.m2/repository/org/robolectric/android-all-instrumented`")
    if "-Drobolectric.offline=true" in android_block:
        errors.append(
            "build-android must not set `-Drobolectric.offline=true` (triggers LocalDependencyResolver failures; "
            "MavenDependencyResolver short-circuits automatically from `~/.m2/repository`)"
        )
    if ":app:testDebugUnitTest" not in android_block or "--stacktrace" not in android_block:
        errors.append("build-android `:app:testDebugUnitTest` command must include `--stacktrace` for failure diagnostics")

    prefetched_versions = {m.group(1) for m in PREFETCH_KEY_RE.finditer(android_block)}
    for sdk in sorted(required_sdks):
        expected_ver = ROBOLECTRIC_SDK_VERSIONS.get(sdk)
        if expected_ver is None:
            errors.append(f"Android test suite references unsupported Robolectric SDK level {sdk}")
            continue
        if expected_ver not in prefetched_versions:
            errors.append(
                f"plezy-tv-builds.yml Robolectric SDK_ARS is missing SDK {sdk} (`{expected_ver}`)"
            )

    # 3. Android APK installability invariants: full git history for monotonic
    #    build numbers, unified `--build-number` on every `flutter build apk`
    #    invocation so universal & split APKs never diverge in versionCode, and
    #    post-build `apksigner verify` validation.
    publish_idx = android_block.find("\n  publish-dev-release:")
    build_android_only = android_block if publish_idx == -1 else android_block[:publish_idx]
    if "fetch-depth: 0" not in build_android_only:
        errors.append(
            "build-android checkout must set `fetch-depth: 0` so monotonic APK `--build-number` values are deterministic"
        )
    apk_build_cmds = [
        line.strip()
        for line in build_android_only.splitlines()
        if "flutter build apk" in line
    ]
    if not apk_build_cmds or any("--build-number=" not in cmd for cmd in apk_build_cmds):
        errors.append(
            "Every `flutter build apk` command in build-android must pass `--build-number=` so universal and split APKs share one upgrade-safe versionCode"
        )
    if "apksigner verify" not in build_android_only:
        errors.append("build-android must verify built APKs with `apksigner verify` before publishing")

    # 4. Public CI builds must not bake personal RadioDeck URLs/machine IDs.
    for forbidden in ("RADIODECK_DEFAULT_URL", "RADIODECK_PLEX_MACHINE_ID"):
        if forbidden in workflow_text:
            errors.append(f"plezy-tv-builds.yml must not reference `{forbidden}` in public CI builds")

    return errors


def main() -> int:
    repo_root = pathlib.Path(__file__).resolve().parents[2]
    workflow_path = repo_root / ".github" / "workflows" / "plezy-tv-builds.yml"
    if not workflow_path.is_file():
        print(f"ERROR: missing {workflow_path}", file=sys.stderr)
        return 1

    required_sdks = collect_required_android_sdks(repo_root)
    errors = validate_workflow_text(workflow_path.read_text(encoding="utf-8"), required_sdks)
    if errors:
        for err in errors:
            print(f"plezy-tv-builds.yml check failed: {err}", file=sys.stderr)
        return 1

    print(f"plezy-tv-builds.yml checks passed ({len(required_sdks)} Robolectric SDK levels covered).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
