---
name: plezy-tv-dev
description: >-
  Run Plezy TV local verification (serial Flutter tests, Dart analyzer, slang/build_runner codegen,
  Plezy CI guards), manage GitHub fork pushes, trigger Windows x64 and Firestick APK builds via
  GitHub Actions, and rebase cleanly onto upstream edde746/plezy. Use whenever running tests,
  formatting, codegen, checks, git pushes, or CI builds in this workspace.
---

# Plezy TV Development & Build Runbook

Always execute Flutter, Dart, Git commits, and `gh` commands through [env.sh](./scripts/env.sh) so caches stay inside `.tooling/`, linked `.worktrees/<branch>` auto-seed `.dart_tool/package_config.json` for offline sandbox analysis/tests, and host Git author identity carries into sandboxed commits.

> **RAM Guardrail (1.9 GB VM):** Run every Dart/Flutter command **serially** — one `dart analyze`, `flutter test`, or `build_runner` process at a time.

## 0. Search, Worktrees & Pre-Commit Hook
- **Fast search:** Search with `git grep` or `rg` so `.tooling/` and `.worktrees/` (listed in `.git/info/exclude`) are skipped automatically.
- **Pre-commit hook:** Install once per clone with `bash scripts/setup_plezy_tv_hooks.sh` (wires `.githooks-plezy-tv/pre-commit` for staged `dart format` + fast Python quality/workflow checks without modifying upstream `.githooks/`).
- **CI workflow pointers (`.github/workflows/plezy-tv-builds.yml`):** Reuse `.github/actions/setup-flutter-git/action.yml` for Windows Flutter setup, consult `.tooling/flutter/packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt` for effective Android `compileSdkVersion`/`targetSdkVersion`, and validate workflow edits with `python3 scripts/checks/check_plezy_tv_builds_workflow.py`.

## 1. Targeted Tests (Fast, Low-RAM)
Run **one test file per invocation** with `--no-pub -j 1` (avoid passing whole directories, which can OOM-kill the Dart resident compiler on this 1.9 GB VM):
```bash
.agents/skills/plezy-tv-dev/scripts/env.sh flutter test --no-pub -j 1 test/path/to_test.dart
```

Widget test notes for Live TV screens:
- Call `await initializeDateFormatting();` in `setUp` whenever a widget renders `SystemClock` or `DateFormat`.
- Wrap mock `PlayerAndroid` calls (`tuneChannel`, `shutdown`) inside `await tester.runAsync(...)`, and unmount the widget tree before shutting down mock platform channels.

## 2. Format & Static Analysis
Format only non-generated Dart files you touched (120-col width from `analysis_options.yaml`), then analyze:
```bash
.agents/skills/plezy-tv-dev/scripts/env.sh dart format lib/path/file.dart test/path/file_test.dart
.agents/skills/plezy-tv-dev/scripts/env.sh dart analyze lib/path/file.dart test/path/file_test.dart
```

## 3. Codegen (`slang` i18n, `json_serializable`, `freezed`, `drift`)
Whenever `lib/i18n/en.i18n.json` or annotated models change:
```bash
# Propagate new English keys across all 22 locale files, then regenerate slang:
python3 scripts/checks/clean_translations.py
.agents/skills/plezy-tv-dev/scripts/env.sh dart run slang

# Full codegen (build_runner + slang):
.agents/skills/plezy-tv-dev/scripts/env.sh bash scripts/codegen.sh

# Verify freshness & translation hygiene:
.agents/skills/plezy-tv-dev/scripts/env.sh bash scripts/codegen.sh --check
python3 scripts/checks/clean_translations.py --check --strict
```

## 4. Pre-Commit Plezy Quality Gates (Run Serially)
Run these fast checks before committing a milestone:
```bash
python3 scripts/checks/check_hardcoded_strings.py
python3 scripts/checks/check_user_facing_errors.py
.agents/skills/plezy-tv-dev/scripts/env.sh dart run scripts/checks/check_icon_consistency.dart
.agents/skills/plezy-tv-dev/scripts/env.sh bash scripts/ci_guard_checks.sh
```

## 5. GitHub Fork, Push & CI Builds (Windows x64 + Firestick APK)
Once `gh` is authenticated inside `.tooling/gh-config`:
```bash
# Check auth & fork status:
.agents/skills/plezy-tv-dev/scripts/env.sh gh auth status

# Push current branch (auto-triggers .github/workflows/plezy-tv-builds.yml):
.agents/skills/plezy-tv-dev/scripts/env.sh git push -u origin live-tv-revamp

# Or manually trigger specific targets:
.agents/skills/plezy-tv-dev/scripts/env.sh gh workflow run plezy-tv-builds.yml \
  --ref live-tv-revamp -f build_windows=true -f build_android=true

# Monitor latest build run and get artifact download URL:
.agents/skills/plezy-tv-dev/scripts/env.sh gh run list --workflow=plezy-tv-builds.yml --limit 3
.agents/skills/plezy-tv-dev/scripts/env.sh gh run view <run-id>

# Rolling pre-release downloads (auto-updated by publish-dev-release job):
# https://github.com/cryptopsy30/plezy-tv/releases/tag/dev-latest
# Firestick Downloader code (PlezyTV-universal.apk): 6009257
```

## 6. Syncing with Upstream `edde746/plezy`
Automated syncing runs every 6 hours via `.github/workflows/sync-upstream.yml` (from default branch `live-tv-revamp`): it fast-forwards `main` to `edde746/plezy:main`, merges `upstream/main` into `live-tv-revamp` only after Flutter format/analyze/test and CI guards pass, pushes, and triggers `plezy-tv-builds.yml`. On merge conflicts, verification failures, or upstream `.github/workflows/*` changes without `UPSTREAM_SYNC_TOKEN`, it leaves `live-tv-revamp` untouched and opens/updates an `upstream-sync` issue.

```bash
# Trigger an immediate upstream sync (or dry-run) via GitHub Actions:
.agents/skills/plezy-tv-dev/scripts/env.sh gh workflow run sync-upstream.yml --ref live-tv-revamp
.agents/skills/plezy-tv-dev/scripts/env.sh gh workflow run sync-upstream.yml --ref live-tv-revamp -f dry_run=true

# Manual local merge (use when resolving a conflict flagged by an upstream-sync issue):
git fetch upstream
git checkout main && git merge --ff-only upstream/main
git checkout live-tv-revamp && git merge main
```
