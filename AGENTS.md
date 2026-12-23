# Plezy TV — Workspace Rules

This repository is the **Plezy TV** fork of `edde746/plezy` (`upstream`), developed on branch `live-tv-revamp` to deliver an over-the-video TV guide and Live TV experience for Fire TV Stick (Android TV) and Windows Desktop.

## Fork Scope & Rebase Hygiene
- **Backend scope**: Strictly reuse Plezy's server-backed Live TV & DVR (Plex / Jellyfin). Do not add direct M3U/Xtream backends unless explicitly requested.
- **Side-by-side identity**: Keep Android `applicationId = "com.plezy.tv"`, app label `Plezy TV`, Windows mutex `com.plezy.tv.SingleInstance`, and dynamic provider authorities (`${applicationId}` / `activity.packageName`). Keep Kotlin `namespace = "com.edde746.plezy"` untouched to avoid upstream merge conflicts.
- **Modular isolation**: Place all new Live TV guide UI, controllers, services, and models under `lib/screens/livetv/tv_guide/`, `lib/services/livetv/`, and `lib/models/livetv_guide/`. Keep edits to upstream files surgical.
- **Naming hygiene**: Never reference third-party IPTV apps or trademarks in branch names, directory/file names, identifiers, comments, UI copy, docs, or commit messages.
- **Video surface reuse & transparency**: Both Android (`PlayerAndroid`, `PlayerAndroidMpv`) and Windows (`PlayerWindows`) implement `VideoRectSupport` (`setVideoRect`). Reuse one persistent `Player` inside an opaque `VideoPlayerRoute` with `Scaffold(backgroundColor: Colors.transparent)` across Preview Guide ↔ Full-Screen transitions with zero stream reload; in Preview Guide, paint only the regions surrounding the preview rect opaque so the cutout punches cleanly to the native video plane.

## Firestick (Android TV) & Tuner Guardrails
- **Plezy monochrome black aesthetic & 60fps over live video**: Keep Live TV UI aligned with Plezy's mostly-black monochrome palette (`#000000` backdrop & translucent black scrims, neutral `#0D0D0F`–`#27272B` surfaces, `#EDEDED` accent/focus ring, broadcast red only for live indicators — avoid blue/slate tints). Never enable `BackdropFilter` frosted blur by default on low-end / TV hardware (`DevicePerformance.isLowEndHardware`).
- **Tuner protection**: Debounce rapid Up/Down channel zapping (~400ms settle) with an instant OSD banner so fast channel surfing issues only one Plex tune.
- **Single-tuner channel-switch contract**: When switching channels, stop the outgoing player stream (`command(['stop'])` on `PlayerNative` so the surface stays visible; `stop()` on `PlayerAndroid`) and await `reportTimeline(state: 'stopped')` **before** calling `startPlayback` for the next channel. Apply `setProperty('force-seekable', 'no')` and `headers: {'Accept-Language': 'en'}` before `open()`, only commit `_currentChannel` after `open()` succeeds, and always surface tune errors visibly via localized snackbars.
- **Memory safety**: Cap local timeshift caches conservatively on Android TV / Firestick.
- **D-pad first, desktop parity**: Every interactive element must work cleanly with Firestick D-pad/Select/Long-Select/Back/Menu (no number pad required) as well as Windows keyboard/mouse, including explicit labeled mouse-clickable **Exit Live TV** / navigation buttons (never rely solely on `Esc` or tiny unlabeled icons on desktop).

## Plezy Code Quality Invariants
Every Dart / native / workflow edit must satisfy Plezy's automated checks:
1. **Icons**: Always use `AppIcon(Symbols.<name>_rounded)` from `lib/widgets/app_icon.dart` and `material_symbols_icons/symbols.dart`. Never use `Icons.*` or raw `Icon(Symbols.*)` in `lib/`.
2. **i18n (`slang`)**: Never hardcode user-facing English UI strings in `lib/`. Add strings to `lib/i18n/en.i18n.json`, sync all locale files with `python3 scripts/checks/clean_translations.py`, regenerate with `dart run slang`, and reference via `t.<section>.<key>`. Remove unused keys.
3. **User-facing errors**: Never pass raw exception strings (`$e`) into snackbars or dialogs; use localized messages / `localizedErrorReason(e)`.
4. **Dart style & lints**: Format at `page_width: 120` (`dart format`). Honor `analysis_options.yaml` (`unawaited_futures`, `cancel_subscriptions`, `close_sinks`, `use_super_parameters`, `prefer_final_locals`, `prefer_final_in_for_each`, `avoid_print`, `avoid-border-all`, `prefer-const-border-radius`, etc.). Do not leave unused files or dead code in `lib/` (`dart_code_linter`).
5. **GitHub Actions security**: Pin every `uses:` action to a full 40-char commit SHA, declare explicit `permissions:`, and set `persist-credentials: false` on checkout.
6. **Commit messages & code comments (matching `edde746/plezy`)**: Use Conventional Commit subjects (`feat(livetv): ...`, `fix(livetv): ...`, `refactor(player): ...`, `ci(builds): ...`) followed by a verbose multi-paragraph body: first explain the problem/motivation and root cause, then explain the behavioral changes, design choices, and edge cases handled. Write code comments that explain **why** — non-obvious invariants, platform/tuner quirks, race conditions, and lifecycle constraints — rather than narrating obvious lines.

## Local Linux Workspace & Build Constraints
- **1.9 GB RAM ceiling**: **NEVER** run `dart analyze`, `flutter test`, or `build_runner` concurrently. Run all Dart/Flutter commands **one at a time**, and run `flutter test` **one test file per invocation** with `--no-pub -j 1` (compiling whole test directories in one call can OOM-kill the Dart compiler).
- **Workspace-local `.tooling/` SDKs**: Flutter `3.47.1` lives at `.tooling/flutter/bin/` and GitHub CLI at `.tooling/gh/bin/`. Always invoke them via `.agents/skills/plezy-tv-dev/scripts/env.sh` (which pins `HOME`, `XDG_CONFIG_HOME`, `PUB_CACHE`, and `GH_CONFIG_DIR` inside `.tooling/` so sandboxed commands never write to `/home/crypt0/.config` or `~/.dartServer`).
- **No Linux-to-Windows cross-builds or X11 forwarding**: Never run `flutter build windows` or Xorg/X11 GUI forwarding on this Linux VM.
- **Git & release delivery**: The agent handles all git commits, branching, and pushes on `live-tv-revamp` (the default branch of `cryptopsy30/plezy-tv`, while `main` mirrors upstream `edde746/plezy:main`). Pushes automatically build **Windows x64** (`PlezyTV-Windows-x64.zip`) and **Firestick APKs** (`PlezyTV-arm64-v8a.apk`, `PlezyTV-armeabi-v7a.apk`, `PlezyTV-universal.apk`) via `.github/workflows/plezy-tv-builds.yml` and publish them to the rolling **`dev-latest`** GitHub pre-release (`https://github.com/cryptopsy30/plezy-tv/releases/tag/dev-latest`). Automated upstream syncing runs every 6 hours via `.github/workflows/sync-upstream.yml` (merging `edde746/plezy:main` into `live-tv-revamp` only after Flutter verification passes, opening an `upstream-sync` issue on conflicts or verification failures).

## Agent skills

### Issue tracker

Issues and specs are tracked as GitHub Issues in `cryptopsy30/plezy-tv` via the `gh` CLI (invoked through `.agents/skills/plezy-tv-dev/scripts/env.sh gh`). See `docs/agents/issue-tracker.md`.

### Triage labels

Uses the five default canonical triage labels (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context layout (`GLOSSARY.md` and `docs/adr/` at the repo root). See `docs/agents/domain.md`.
