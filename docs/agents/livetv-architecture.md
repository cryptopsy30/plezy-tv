# Live TV Guide & Tuner Architecture

Disclosed implementation invariants for `lib/screens/livetv/`, `lib/services/livetv/`, `lib/models/livetv_guide/`, and the native video surface hosts (`android/` and `windows/`).

## Video Surface Reuse & Cutout Transparency

- Both Android (`PlayerAndroid`, `PlayerAndroidMpv`) and Windows (`PlayerWindows`) implement `VideoRectSupport` (`setVideoRect`).
- Reuse one persistent `Player` inside an opaque `VideoPlayerRoute` with `Scaffold(backgroundColor: Colors.transparent)` across Preview Guide ↔ Full-Screen transitions so switching layouts never reloads the live stream.
- In Preview Guide mode, paint only the regions surrounding the preview rect opaque so the cutout punches through cleanly to the underlying native video plane.

## Single-Tuner Lifecycle & Channel Zapping

- **Channel-zap debounce:** Debounce rapid Up/Down channel zapping (~400ms settle) behind an instant OSD banner so fast channel surfing issues only a single server tune request.
- **Teardown-before-tune contract:** When switching channels, stop the outgoing stream first (`command(['stop'])` on `PlayerNative` so the surface stays visible; `stop()` on `PlayerAndroid`) and await `reportTimeline(state: 'stopped')` **before** calling `startPlayback` for the next channel so single-tuner HDHomeRun/IPTV slots are released cleanly.
- **Playback open invariants:** Apply `setProperty('force-seekable', 'no')` and `headers: {'Accept-Language': 'en'}` before `open()`, commit `_currentChannel` only after `open()` succeeds, and surface tune failures via localized snackbars.
- **Playback arbitration:** Coordinate mutual exclusion against Plex Music and Live Radio audio cores through `PlaybackCoordinator` (`lib/services/playback_coordinator.dart`).

## Firestick (Android TV) Performance & Memory Bounds

- Skip `BackdropFilter` frosted blur by default on TV and low-end hardware (`DevicePerformance.isLowEndHardware`).
- Cap local timeshift caches conservatively on Android TV / Firestick devices.
