# Plezy TV — Agent Rules

Always-loaded guardrails and context pointers for the **Plezy TV** fork (`cryptopsy30/plezy-tv`, default branch `live-tv-revamp`, mirroring upstream `edde746/plezy:main` on `main`).

## Guardrails

- **Fork isolation & identity:** Place Live TV modules under `lib/{screens/livetv/tv_guide,services/livetv,models/livetv_guide}/` and Live Radio modules under `lib/{screens,services,models,widgets}/liveradio/`. Keep `applicationId = "com.plezy.tv"` and Kotlin `namespace = "com.edde746.plezy"`.
- **Workspace `.tooling/` wrapper:** Invoke `flutter`, `dart`, `git commit`, and `gh` through `.agents/skills/plezy-tv-dev/scripts/env.sh` (shares `.tooling/`, preserves Git author identity, and auto-seeds offline `.dart_tool/package_config.json` in `.worktrees/<branch>`). Search with `git grep` or `rg` so `.tooling/` and `.worktrees/` are skipped.
- **1.9 GB RAM serial execution:** Run one `dart analyze`, `flutter test`, or `build_runner` process at a time, and run tests **one file per invocation** with `flutter test --no-pub -j 1 <file>`. Never run Linux-to-Windows cross-builds or X11 GUI forwarding on this VM.
- **Pre-commit & CI delivery:** Enable local fast checks once with `bash scripts/setup_plezy_tv_hooks.sh`. Pushes to `live-tv-revamp` build Windows x64 + Firestick APKs via `.github/workflows/plezy-tv-builds.yml` and publish to `dev-latest` (Firestick Downloader code `6009257`).

## Context pointers

- **Dev & build runbook (`.agents/skills/plezy-tv-dev/SKILL.md`):** Read before running tests, `slang`/codegen, CI quality gates, `plezy-tv-builds.yml` edits, pushes, or upstream syncs.
- **Standards & review (`CODING_STANDARDS.md`):** Read when reviewing changes (`/code-review`), writing commit messages, or touching shared upstream UI/files — covers rebase hygiene, naming hygiene, monochrome palette, D-pad/desktop parity, and multi-paragraph Conventional Commits.
- **Live TV architecture (`docs/agents/livetv-architecture.md`):** Read before editing `lib/screens/livetv/`, `lib/services/livetv/`, or native `setVideoRect` hosts — covers cutout transparency, 400ms zap debounce, and the single-tuner teardown contract.
- **Live Radio architecture (`docs/adr/0001-live-radio-radiodeck-integration.md`):** Read before editing `lib/*/liveradio/` or `PlaybackCoordinator` — covers persistent audio arbitration and RadioDeck discovery/Plex session exchange.
- **Issue tracker (`docs/agents/issue-tracker.md`):** Read when managing GitHub Issues or PRs in `cryptopsy30/plezy-tv`.
- **Triage labels (`docs/agents/triage-labels.md`):** Read when triaging issues with the five canonical triage labels.
- **Domain docs (`docs/agents/domain.md`):** Read when working with project terminology or recording ADRs (`GLOSSARY.md` and `docs/adr/`).
