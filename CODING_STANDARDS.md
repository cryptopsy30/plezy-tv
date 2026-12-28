# Coding Standards

Review-time judgement calls for `/code-review` and human reviewers in **Plezy TV** (`cryptopsy30/plezy-tv`).

Mechanical checks (`dart format` at 120 cols, `dart analyze`, `slang` translation sync and unused-key checks, hardcoded UI string detection, raw `$e` snackbar error detection, `AppIcon(Symbols.*_rounded)` enforcement, 40-char SHA GitHub Actions pins, workflow security, and `check_plezy_tv_builds_workflow.py`) run via `.githooks-plezy-tv/pre-commit` and `.github/workflows/plezy-tv-builds.yml`. Reviewers skip what tooling already enforces and focus on the judgement calls below.

## Upstream Rebase Hygiene & Modular Isolation

- **Surgical upstream footprint:** `live-tv-revamp` merges `edde746/plezy:main` automatically every 6 hours (`sync-upstream.yml`). Keep fork features isolated under `lib/*/livetv*` and `lib/*/liveradio*`, and keep edits to shared upstream files (`profile_session_screen.dart`, `main_screen.dart`, `side_navigation_rail.dart`, `settings_screen.dart`, `playback_coordinator.dart`) minimal and additive.
- **Side-by-side app identity:** Preserve Android `applicationId = "com.plezy.tv"`, app label `Plezy TV`, Windows mutex `com.plezy.tv.SingleInstance`, and dynamic provider authorities (`${applicationId}` / `activity.packageName`) while keeping Kotlin `namespace = "com.edde746.plezy"` untouched.
- **Backend scope & naming hygiene:** Keep Live TV server-backed (Plex / Jellyfin) and Live Radio backed by RadioDeck (`docs/adr/0001-live-radio-radiodeck-integration.md`). Keep all identifiers, filenames, UI copy, docs, and commits completely free of third-party IPTV app names or trademarks.

## UI, Aesthetics & Input Parity

- **Plezy monochrome black palette:** Align surfaces with Plezy's monochrome tokens (`#000000` backdrop and translucent black scrims, neutral `#0D0D0F`–`#27272B` cards, `#EDEDED` accent/focus ring, broadcast red reserved for live indicators — avoid blue or slate tints).
- **D-pad first, desktop parity:** Every screen and overlay must navigate predictably with Firestick D-pad/Select/Long-Select/Back/Menu (without requiring a numeric keypad) while offering explicit labeled mouse-clickable exit and navigation controls on Windows desktop (never rely solely on `Esc` or unlabeled icon buttons).

## Comments & Commit Messages

- **"Why"-focused comments:** Explain non-obvious invariants, platform/tuner quirks, race conditions, and lifecycle constraints rather than narrating what adjacent lines already say.
- **Multi-paragraph Conventional Commits (matching `edde746/plezy`):** Pair a Conventional Commit subject (`feat(livetv): ...`, `feat(liveradio): ...`, `fix(player): ...`, `ci(builds): ...`) with a multi-paragraph body covering (1) the problem/motivation and root cause, and (2) the behavioral change, design trade-offs, and edge cases handled.
