#!/usr/bin/env python3
from __future__ import annotations

import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import check_plezy_tv_builds_workflow as mod  # noqa: E402


VALID_WORKFLOW = """
jobs:
  build-windows:
    runs-on: windows-latest
    steps:
      - name: Set up Flutter from its pinned commit
        uses: ./.github/actions/setup-flutter-git
      - run: flutter build windows --release --dart-define=GIT_COMMIT=${{ github.sha }}

  build-android:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
        with:
          fetch-depth: 0
      - uses: actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9
        with:
          path: ~/.m2/repository/org/robolectric/android-all-instrumented
      - run: |
          declare -A SDK_ARS=(
            ["7.1.0_r7-robolectric-r1-i7"]="3abd7f424180c3881b6c909582a8db52999d320e55bda767f5b0f08b7617ed038084d61a77a012285357920e21a47859e93f7158485a8fc812165b670a24fa29"
            ["16-robolectric-13921718-i7"]="0576318b89abb0a1c9a760a61bb68ccd2d509b33164b8265d6b1fb587a4b7629e1e805b6c7f8fbefab94fc03c8db8100b1d4856a32728803c242d2677aa7ec76"
          )
      - run: ./gradlew :app:testDebugUnitTest -x :app:compileFlutterBuildDebug --continue --stacktrace
      - run: |
          BUILD_NUMBER=$((10000 + $(git rev-list --count HEAD)))
          flutter build apk --release --split-per-abi --target-platform android-arm,android-arm64 --build-number="$BUILD_NUMBER"
          flutter build apk --release --target-platform android-arm,android-arm64 --build-number="$BUILD_NUMBER"
      - run: apksigner verify --min-sdk-version 25 build/app/outputs/flutter-apk/app-release.apk
"""


class CheckPlezyTvBuildsWorkflowTests(unittest.TestCase):
    def test_valid_workflow_passes(self) -> None:
        self.assertEqual(mod.validate_workflow_text(VALID_WORKFLOW, {25, 36}), [])

    def test_flags_subosito_flutter_action_on_windows(self) -> None:
        bad = VALID_WORKFLOW.replace(
            "uses: ./.github/actions/setup-flutter-git",
            "uses: subosito/flutter-action@1a449444c387b1966244ae4d4f8c696479add0b2",
        )
        errors = mod.validate_workflow_text(bad, {25, 36})
        self.assertTrue(any("setup-flutter-git" in e for e in errors))

    def test_flags_missing_robolectric_sdk_and_missing_stacktrace(self) -> None:
        bad = VALID_WORKFLOW.replace(" --stacktrace", "")
        errors = mod.validate_workflow_text(bad, {25, 34, 36})
        self.assertTrue(any("SDK 34" in e for e in errors))
        self.assertTrue(any("--stacktrace" in e for e in errors))

    def test_flags_personal_radiodeck_build_defines(self) -> None:
        bad = VALID_WORKFLOW + "\n      - run: flutter build apk --dart-define=RADIODECK_DEFAULT_URL=x --build-number=\"$BUILD_NUMBER\"\n"
        errors = mod.validate_workflow_text(bad, {25, 36})
        self.assertTrue(any("RADIODECK_DEFAULT_URL" in e for e in errors))

    def test_flags_missing_unified_android_build_number_or_apk_verification(self) -> None:
        no_build_num = VALID_WORKFLOW.replace(' --build-number="$BUILD_NUMBER"', "")
        errors = mod.validate_workflow_text(no_build_num, {25, 36})
        self.assertTrue(any("--build-number" in e for e in errors))

        shallow_checkout = VALID_WORKFLOW.replace("fetch-depth: 0", "fetch-depth: 1")
        errors = mod.validate_workflow_text(shallow_checkout, {25, 36})
        self.assertTrue(any("fetch-depth: 0" in e for e in errors))

        no_verify = VALID_WORKFLOW.replace(
            "      - run: apksigner verify --min-sdk-version 25 build/app/outputs/flutter-apk/app-release.apk\n",
            "",
        )
        errors = mod.validate_workflow_text(no_verify, {25, 36})
        self.assertTrue(any("apksigner verify" in e for e in errors))


if __name__ == "__main__":
    unittest.main()
