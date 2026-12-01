# Feature Ideas & Backlog

## Backlog

- [x] **Two-Column Vertical Program Schedule in Side Channels Overlay** *(2026-11-30)*
  - **Details:** Implemented two-column Channels + Vertical Program Schedule with start/end timestamps, live progress, REM/REC indicators, D-pad & hover focus, and upcoming reminder/recording action sheet trigger. Retroactive IPTV catch-up / past-program playback was researched and dropped because Plex DVR + Threadfin (HDHomeRun emulation) only expose real-time streams, live capture-buffer timeshift, and pre-scheduled DVR recordings.
  - **Context/Impact:** `lib/screens/livetv/tv_guide/overlays/side_channel_drawer.dart` and `lib/screens/livetv/tv_guide/live_tv_guide_shell.dart`.

- [ ] **Publish v1.0 Stable Release, Switch Downloader Code to Latest Release, and Upstream PR** *(2026-12-01)*
  - **Details:** Tag and publish a stable `v1.0.0` release on `cryptopsy30/plezy-tv`, switch the Firestick Downloader short code to `releases/latest/download/PlezyTV-universal.apk` instead of `dev-latest`, and prepare a clean rebase/PR attempt to upstream `edde746/plezy`.
  - **Context/Impact:** Affects `.github/workflows/plezy-tv-builds.yml`, GitHub Releases / Downloader redirect URL, and upstream `edde746/plezy` rebase/PR hygiene.

- [x] **Channel Sorting Options (Recent, Alphabetical, Numerical, Custom)** *(2026-12-01)*
  - **Details:** Implemented persistent Live TV channel sorting (`Custom Order`, `Channel Number`, `Name (A–Z)`, `Name (Z–A)`, and `Recently Watched`) applied across Preview Guide, Transparent EPG, Side Channels drawer, Multiview channel picker, and Up/Down zapping, with quick sort cycling controls in Quick Settings, Preview Guide, Transparent EPG, Side Channels, and Group Manager.
  - **Context/Impact:** `LiveTvChannelSortOrder`, `LiveTvHistoryStore`, `LiveTvGuideController`, and Live TV guide overlays.
