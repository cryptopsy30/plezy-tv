# Feature Ideas & Backlog

## Backlog

- [x] **Two-Column Vertical Program Schedule in Side Channels Overlay** *(2026-11-30)*
  - **Details:** Implemented two-column Channels + Vertical Program Schedule with start/end timestamps, live progress, REM/REC indicators, D-pad & hover focus, and upcoming reminder/recording action sheet trigger. Retroactive IPTV catch-up / past-program playback was researched and dropped because Plex DVR + Threadfin (HDHomeRun emulation) only expose real-time streams, live capture-buffer timeshift, and pre-scheduled DVR recordings.
  - **Context/Impact:** `lib/screens/livetv/tv_guide/overlays/side_channel_drawer.dart` and `lib/screens/livetv/tv_guide/live_tv_guide_shell.dart`.
