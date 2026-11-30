# Plezy TV — Workspace Rules

This repository is the **Plezy TV** fork of `edde746/plezy` (`upstream`), developed on branch `live-tv-revamp` to deliver an over-the-video TV guide and Live TV experience for Fire TV Stick (Android TV) and Windows Desktop.

## Fork Scope & Rebase Hygiene
- **Backend scope**: Strictly reuse Plezy's server-backed Live TV & DVR (Plex / Jellyfin). Do not add direct M3U/Xtream backends unless explicitly requested.
- **Side-by-side identity**: Keep Android `applicationId = "com.plezy.tv"`, app label `Plezy TV`, Windows mutex `com.plezy.tv.SingleInstance`, and dynamic provider authorities (`${applicationId}` / `activity.packageName`). Keep Kotlin `namespace = "com.edde746.plezy"` untouched to avoid upstream merge conflicts.
- **Modular isolation**: Place all new Live TV guide UI, controllers, services, and models under `lib/screens/livetv/tv_guide/`, `lib/services/livetv/`, and `lib/models/livetv_guide/`. Keep edits to upstream files surgical.
- **Naming hygiene**: Never reference third-party IPTV apps or trademarks in branch names, directory/file names, identifiers, comments, UI copy, docs, or commit messages.
- **Video surface reuse**: Both Android (`PlayerAndroid`, `PlayerAndroidMpv`) and Windows (`PlayerWindows`) implement `VideoRectSupport` (`setVideoRect`). Reuse one persistent `Player` across Preview Guide ↔ Full-Screen transitions with zero stream reload.

## Firestick (Android TV) & Tuner Guardrails
- **60fps over live video**: Never enable `BackdropFilter` frosted blur by default on low-end / TV hardware (`DevicePerformance.isLowEndHardware`). Default to translucent dark slate scrims.
- **Tuner protection**: Debounce rapid Up/Down channel zapping (~400ms settle) with an instant OSD banner so fast channel surfing issues only one Plex tune.
- **Memory safety**: Cap local timeshift caches conservatively on Android TV / Firestick.
- **D-pad first, desktop parity**: Every interactive element must work cleanly with Firestick D-pad/Select/Long-Select/Back/Menu (no number pad required) as well as Windows keyboard/mouse.

## Plezy Code Quality Invariants
Every Dart / native / workflow edit must satisfy Plezy's automated checks:
1. **Icons**: Always use `AppIcon(Symbols.<name>_rounded)` from `lib/widgets/app_icon.dart` and `material_symbols_icons/symbols.dart`. Never use `Icons.*` or raw `Icon(Symbols.*)` in `lib/`.
2. **i18n (`slang`)**: Never hardcode user-facing English UI strings in `lib/`. Add strings to `lib/i18n/en.i18n.json`, regenerate with `dart run slang`, and reference via `t.<section>.<key>`. Remove unused keys.
3. **User-facing errors**: Never pass raw exception strings (`$e`) into snackbars or dialogs; use localized messages / `localizedErrorReason(e)`.
4. **Dart style & lints**: Format at `page_width: 120` (`dart format`). Honor `analysis_options.yaml` (`unawaited_futures`, `cancel_subscriptions`, `close_sinks`, `use_super_parameters`, `prefer_final_locals`, `prefer_final_in_for_each`, `avoid_print`, `avoid-border-all`, `prefer-const-border-radius`, etc.). Do not leave unused files or dead code in `lib/` (`dart_code_linter`).
5. **GitHub Actions security**: Pin every `uses:` action to a full 40-char commit SHA, declare explicit `permissions:`, and set `persist-credentials: false` on checkout.

## Local Linux Workspace & Build Constraints
- **1.9 GB RAM ceiling**: **NEVER** run `dart analyze`, `flutter test`, or `build_runner` concurrently. Run all Dart/Flutter commands **one at a time**, and pass `-j 1` for multi-file `flutter test` runs.
- **Workspace-local `.tooling/` SDKs**: Flutter `3.47.1` lives at `.tooling/flutter/bin/` and GitHub CLI at `.tooling/gh/bin/`. Always invoke them via `.agents/skills/plezy-tv-dev/scripts/env.sh` (which pins `HOME`, `XDG_CONFIG_HOME`, `PUB_CACHE`, and `GH_CONFIG_DIR` inside `.tooling/` so sandboxed commands never write to `/home/crypt0/.config` or `~/.dartServer`).
- **No Linux-to-Windows cross-builds or X11 forwarding**: Never run `flutter build windows` or Xorg/X11 GUI forwarding on this Linux VM.
- **Git & artifact delivery**: The agent handles all git commits, branching, and pushes on `live-tv-revamp`. Ship testable **Windows x64 zips** and **Firestick APKs** via `.github/workflows/plezy-tv-builds.yml` on GitHub Actions, then give the user exact steps/links to test.
