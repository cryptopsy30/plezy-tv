import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../../../../media/ids.dart';
import '../../../../media/live_tv_support.dart';
import '../../../../models/livetv_channel.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../providers/multi_server_provider.dart';
import '../../../../services/device_performance.dart';
import '../../../../services/livetv/live_tv_multiview_bridge.dart';
import '../../../../services/plex_client.dart';
import '../../../../services/settings_service.dart';
import '../../../../utils/app_logger.dart';
import '../../../../utils/live_tv_player_navigation.dart';
import '../../../../utils/platform_detector.dart';

typedef MultiviewSessionStarter = Future<LiveTvPlaybackSession?> Function(LiveTvChannel channel);

/// Per-pane runtime state inside [LiveTvMultiviewController].
class MultiviewPaneState {
  final String paneId;

  /// Bounded reusable slot tag (`mv1`..`mv4`) appended to Plex's
  /// `X-Plex-Client-Identifier` so concurrent panes never collide on Plex's
  /// single-session-per-client lock without spawning unbounded device IDs.
  final String clientSlotId;
  LiveTvChannel? channel;
  LiveTvPlaybackSession? session;
  bool isTuning = false;
  bool isPlaying = false;
  bool hasError = false;

  /// Optional concise technical code from Plex tune/decision or the native
  /// player (e.g. `tune HTTP 500`, `ERROR_CODE_DECODER_INIT_FAILED`) so tuner
  /// limits vs decoder failures are immediately distinguishable.
  String? errorDetail;
  int tuneGeneration = 0;
  DateTime? playbackStartTime;
  Timer? heartbeatTimer;
  Timer? initialHeartbeatTimer;

  MultiviewPaneState({required this.paneId, required this.clientSlotId, this.channel});
}

/// Manages 2 to 4 concurrent Live TV streams for Phase 4 Multiview with
/// focus-follows-audio, independent per-pane error isolation, and clean Plex
/// tuner release on pane removal or exit.
class LiveTvMultiviewController extends ChangeNotifier {
  static const int maxPanes = 4;

  final LiveTvMultiviewBridge _bridge;
  final MultiviewSessionStarter? sessionStarterOverride;
  final bool? forceLowEndWarningForTest;

  final List<MultiviewPaneState> _panes = [];
  final Map<String, (int, int, int, int, double)> _lastSentRects = {};
  StreamSubscription<MultiviewPaneNativeEvent>? _eventSub;

  LiveTvMultiviewLayout _layout = LiveTvMultiviewLayout.sideBySide;
  int _focusedPaneIndex = 0;
  int _nextPaneSequence = 0;
  double _volume = 100.0;
  double _lastNonZeroVolume = 100.0;
  bool _isMuted = false;
  bool _isActive = false;
  bool _disposed = false;

  LiveTvMultiviewController({
    LiveTvMultiviewBridge? bridge,
    this.sessionStarterOverride,
    this.forceLowEndWarningForTest,
  }) : _bridge = bridge ?? PlatformMultiviewBridge.forCurrentPlatform() {
    _eventSub = _bridge.events.listen(_handleNativeEvent);
  }

  bool get isSupported => _bridge.isSupported;
  bool get isActive => _isActive;
  LiveTvMultiviewLayout get layout => _layout;
  int get focusedPaneIndex => _panes.isEmpty ? 0 : _focusedPaneIndex.clamp(0, _panes.length - 1);
  List<MultiviewPaneState> get panes => List<MultiviewPaneState>.unmodifiable(_panes);
  MultiviewPaneState? get focusedPane => _panes.isEmpty ? null : _panes[focusedPaneIndex];
  bool get canAddPane => _panes.length < maxPanes;

  /// Effective gain ceiling for Multiview panes. Android ExoPlayer caps gain
  /// at 100% (`0.0..1.0`), while desktop mpv honors Plezy's `maxVolume` boost.
  double get maxVolume {
    if (!PlatformDetector.isDesktopOS()) return 100.0;
    final configured = SettingsService.instanceOrNull?.read(SettingsService.maxVolume) ?? 100;
    return configured.clamp(100, 300).toDouble();
  }

  double get volume => _isMuted ? 0.0 : _volume;
  bool get isMuted => _isMuted || _volume <= 0.0;

  /// Firestick / Android TV safeguard: show a soft warning dialog before
  /// opening a 3rd or 4th concurrent hardware stream; Windows unlocks all 4 directly.
  bool get shouldWarnBeforeAddingPane {
    if (_panes.length < 2) return false;
    final override = forceLowEndWarningForTest;
    if (override != null) return override;
    return DevicePerformance.isLowEndHardware || !PlatformDetector.isDesktopOS();
  }

  void _handleNativeEvent(MultiviewPaneNativeEvent event) {
    if (_disposed) return;
    final pane = _panes.where((p) => p.paneId == event.paneId).firstOrNull;
    if (pane == null) return;
    if (event.type == 'playing') {
      pane.isTuning = false;
      pane.isPlaying = true;
      pane.hasError = false;
      pane.errorDetail = null;
      notifyListeners();
    } else if (event.type == 'error') {
      appLogger.w('Multiview pane ${event.paneId} error: ${event.message ?? "unknown"}');
      pane.isTuning = false;
      pane.isPlaying = false;
      pane.hasError = true;
      pane.errorDetail = event.message;
      notifyListeners();
    }
  }

  /// Start Multiview with 2 initial channels (typically the active channel +
  /// next channel in the current group), inheriting the user's current Live TV
  /// volume and mute state so audio never jumps unexpectedly.
  Future<void> startMultiview({
    required List<LiveTvChannel> initialChannels,
    MultiServerProvider? multiServer,
    double? initialVolume,
    bool? initialMuted,
  }) async {
    if (_disposed) return;
    await stopAll();

    final ceiling = maxVolume;
    final saved = SettingsService.instanceOrNull?.read(SettingsService.volume);
    final seed = (initialVolume ?? saved ?? 100.0).clamp(0.0, ceiling).toDouble();
    if (seed > 0) {
      _volume = seed;
      _lastNonZeroVolume = seed;
      _isMuted = initialMuted ?? false;
    } else {
      _volume = 0.0;
      _lastNonZeroVolume = (saved != null && saved > 0 ? saved : 100.0).clamp(1.0, ceiling).toDouble();
      _isMuted = true;
    }

    _isActive = true;
    _layout = LiveTvMultiviewLayout.sideBySide;
    _focusedPaneIndex = 0;

    final ch0 = initialChannels.isNotEmpty ? initialChannels[0] : null;
    final ch1 = initialChannels.length > 1 ? initialChannels[1] : null;

    // Add pane0 before allocating pane1's client slot so each pane receives a
    // distinct bounded slot (`mv1`, `mv2`, ...).
    final pane0 = MultiviewPaneState(paneId: _allocatePaneId(), clientSlotId: _allocateClientSlotId(), channel: ch0);
    _panes.add(pane0);
    final pane1 = MultiviewPaneState(paneId: _allocatePaneId(), clientSlotId: _allocateClientSlotId(), channel: ch1);
    _panes.add(pane1);
    notifyListeners();

    await _bridge.createPane(pane0.paneId);
    await _bridge.createPane(pane1.paneId);
    await _applyFocusAudio();

    if (ch0 != null) {
      unawaited(_tunePane(pane0, ch0, multiServer: multiServer));
    }
    if (ch1 != null) {
      unawaited(_tunePane(pane1, ch1, multiServer: multiServer));
    }
  }

  /// Focus pane at [index] and immediately route audio exclusively to it.
  Future<void> focusPane(int index) async {
    if (_disposed || _panes.isEmpty) return;
    final clamped = index.clamp(0, _panes.length - 1);
    if (_focusedPaneIndex == clamped) return;
    _focusedPaneIndex = clamped;
    notifyListeners();
    await _applyFocusAudio();
  }

  /// Tune [channel] inside pane [index] without affecting any other pane.
  Future<void> setPaneChannel(int index, LiveTvChannel channel, {MultiServerProvider? multiServer}) async {
    if (_disposed || index < 0 || index >= _panes.length) return;
    final pane = _panes[index];
    await _tunePane(pane, channel, multiServer: multiServer);
  }

  /// Retry tuning the focused (or specified) pane after a transient error.
  Future<void> retryPane(int index, {MultiServerProvider? multiServer}) async {
    if (_disposed || index < 0 || index >= _panes.length) return;
    final pane = _panes[index];
    final ch = pane.channel;
    if (ch == null) return;
    await _tunePane(pane, ch, multiServer: multiServer);
  }

  /// Add a 3rd or 4th pane, auto-upgrading the layout preset as needed.
  Future<bool> addPane({LiveTvChannel? channel, MultiServerProvider? multiServer}) async {
    if (_disposed || !canAddPane) return false;
    final pane = MultiviewPaneState(paneId: _allocatePaneId(), clientSlotId: _allocateClientSlotId(), channel: channel);
    _panes.add(pane);
    if (_panes.length == 3 && _layout == LiveTvMultiviewLayout.sideBySide) {
      _layout = LiveTvMultiviewLayout.oneBigTwoSmall;
    } else if (_panes.length == 4 &&
        (_layout == LiveTvMultiviewLayout.sideBySide || _layout == LiveTvMultiviewLayout.oneBigTwoSmall)) {
      _layout = LiveTvMultiviewLayout.grid2x2;
    }
    _focusedPaneIndex = _panes.length - 1;
    notifyListeners();

    final created = await _bridge.createPane(pane.paneId);
    if (!created && _bridge.isSupported) {
      pane.hasError = true;
      notifyListeners();
      return false;
    }
    await _applyFocusAudio();
    if (channel != null) {
      unawaited(_tunePane(pane, channel, multiServer: multiServer));
    }
    return true;
  }

  /// Close pane [index], stop its server tuner session, and dispose its native surface.
  Future<void> removePane(int index) async {
    if (_disposed || index < 0 || index >= _panes.length) return;
    final removed = _panes.removeAt(index);
    _lastSentRects.remove(removed.paneId);
    if (_panes.length <= 2) {
      _layout = LiveTvMultiviewLayout.sideBySide;
    } else if (_panes.length == 3 && _layout == LiveTvMultiviewLayout.oneBigThreeSmall) {
      _layout = LiveTvMultiviewLayout.oneBigTwoSmall;
    }
    if (_panes.isNotEmpty) {
      _focusedPaneIndex = _focusedPaneIndex.clamp(0, _panes.length - 1);
    } else {
      _focusedPaneIndex = 0;
      _isActive = false;
    }
    notifyListeners();

    await _teardownPane(removed);
    await _applyFocusAudio();
  }

  /// Swap the focused pane with the primary pane (pane 0), or with pane 1 if
  /// pane 0 is already focused, with zero stream reload.
  Future<void> swapFocusedPane() async {
    if (_disposed || _panes.length < 2) return;
    final idx = focusedPaneIndex;
    final target = idx == 0 ? 1 : 0;
    final tmp = _panes[idx];
    _panes[idx] = _panes[target];
    _panes[target] = tmp;
    _focusedPaneIndex = target;
    _lastSentRects.clear();
    notifyListeners();
    await _applyFocusAudio();
  }

  /// Cycle to the next layout compatible with the current pane count.
  void cycleLayout() {
    if (_disposed || _panes.isEmpty) return;
    _layout = _layout.nextForPaneCount(_panes.length);
    _lastSentRects.clear();
    notifyListeners();
  }

  /// Push exact physical pixel bounds for every pane to the native multiview plugin.
  void syncPaneRects(Rect logicalBounds, double devicePixelRatio) {
    if (_disposed || !_isActive || _panes.isEmpty) return;
    final rects = _layout.computePaneRects(logicalBounds, _panes.length);
    for (var i = 0; i < _panes.length && i < rects.length; i++) {
      final pane = _panes[i];
      final r = rects[i];
      final left = (r.left * devicePixelRatio).floor();
      final top = (r.top * devicePixelRatio).floor();
      final right = (r.right * devicePixelRatio).ceil();
      final bottom = (r.bottom * devicePixelRatio).ceil();
      final key = (left, top, right, bottom, devicePixelRatio);
      if (_lastSentRects[pane.paneId] == key) continue;
      _lastSentRects[pane.paneId] = key;
      unawaited(
        _bridge.setPaneRect(
          paneId: pane.paneId,
          left: left,
          top: top,
          right: right,
          bottom: bottom,
          devicePixelRatio: devicePixelRatio,
        ),
      );
    }
  }

  /// Stop every active pane session, release all Plex tuners, and tear down
  /// all native multiview surfaces.
  Future<void> stopAll() async {
    final outgoing = List<MultiviewPaneState>.of(_panes);
    _panes.clear();
    _lastSentRects.clear();
    _focusedPaneIndex = 0;
    _isActive = false;
    if (!_disposed) notifyListeners();

    await Future.wait(outgoing.map(_stopPaneSessionOnly));
    await _bridge.disposeAll();
  }

  String _allocatePaneId() => 'mv_${++_nextPaneSequence}';

  /// Picks the lowest unused bounded slot (`mv1`..`mv4`) among active panes so
  /// Plex sees at most [maxPanes] stable virtual client IDs per device.
  String _allocateClientSlotId() {
    final used = _panes.map((p) => p.clientSlotId).toSet();
    for (var i = 1; i <= maxPanes; i++) {
      final candidate = 'mv$i';
      if (!used.contains(candidate)) return candidate;
    }
    return 'mv${_panes.length + 1}';
  }

  /// Set the Multiview output volume (`0..maxVolume`) for the focused pane and
  /// optionally persist it to [SettingsService.volume] so exiting Multiview
  /// keeps the chosen level.
  Future<void> setVolume(double value, {bool persist = true}) async {
    if (_disposed || !value.isFinite) return;
    final clamped = value.clamp(0.0, maxVolume).toDouble();
    if (clamped > 0) {
      _volume = clamped;
      _lastNonZeroVolume = clamped;
      _isMuted = false;
    } else {
      _volume = 0.0;
      _isMuted = true;
    }
    notifyListeners();
    await _applyFocusAudio();
    if (persist) {
      final settings = SettingsService.instanceOrNull;
      if (settings != null) {
        try {
          await settings.write(SettingsService.volume, clamped);
        } catch (_) {}
      }
    }
  }

  /// Adjust the focused pane volume by [delta] (e.g. `±5.0` from keyboard or scroll wheel).
  Future<void> adjustVolume(double delta) => setVolume(volume + delta, persist: true);

  /// Toggle mute for the focused Multiview pane while remembering the last
  /// non-zero volume level for unmuting.
  Future<void> toggleMute() async {
    if (_disposed) return;
    if (isMuted) {
      final restored = (_lastNonZeroVolume > 0 ? _lastNonZeroVolume : 100.0).clamp(1.0, maxVolume).toDouble();
      _volume = restored;
      _isMuted = false;
    } else {
      if (_volume > 0) _lastNonZeroVolume = _volume;
      _isMuted = true;
    }
    notifyListeners();
    await _applyFocusAudio();
  }

  Future<void> _applyFocusAudio() async {
    if (_disposed || _panes.isEmpty) return;
    final focused = focusedPaneIndex;
    final muted = isMuted;
    final activeVolume = muted ? 0.0 : _volume;
    for (var i = 0; i < _panes.length; i++) {
      final isFocused = i == focused;
      await _bridge.setPaneVolume(
        paneId: _panes[i].paneId,
        volume: isFocused ? activeVolume : 0.0,
        muted: !isFocused || muted,
      );
    }
  }

  Future<void> _tunePane(MultiviewPaneState pane, LiveTvChannel channel, {MultiServerProvider? multiServer}) async {
    if (_disposed) return;
    final generation = ++pane.tuneGeneration;
    pane.channel = channel;
    pane.isTuning = true;
    pane.isPlaying = false;
    pane.hasError = false;
    pane.errorDetail = null;
    notifyListeners();

    String? diagnostic;
    void recordDiagnostic(String detail) => diagnostic = detail;

    LiveTvPlaybackSession? newSession;
    try {
      await _stopPaneSessionOnly(pane);
      if (_disposed || generation != pane.tuneGeneration || !_panes.contains(pane)) return;

      newSession = await _startSession(channel, pane.clientSlotId, multiServer, onDiagnostic: recordDiagnostic);
      if (newSession == null) {
        appLogger.w(
          'Multiview startSession returned null for ${channel.displayName} (${pane.paneId}/${pane.clientSlotId}): ${diagnostic ?? "no detail"}',
        );
        if (!_disposed && generation == pane.tuneGeneration) {
          pane.isTuning = false;
          pane.hasError = true;
          pane.errorDetail = diagnostic;
          notifyListeners();
        }
        return;
      }

      if (_disposed || generation != pane.tuneGeneration || !_panes.contains(pane)) {
        unawaited(newSession.discard());
        return;
      }

      final url = await newSession.streamUrlAt();
      if (url == null || _disposed || generation != pane.tuneGeneration || !_panes.contains(pane)) {
        if (url == null) {
          appLogger.w(
            'Multiview streamUrlAt returned null for ${channel.displayName} (${pane.paneId}/${pane.clientSlotId}): ${diagnostic ?? "no detail"}',
          );
        }
        unawaited(newSession.discard());
        if (!_disposed && generation == pane.tuneGeneration) {
          pane.isTuning = false;
          pane.hasError = true;
          pane.errorDetail = diagnostic;
          notifyListeners();
        }
        return;
      }

      // Forward the per-pane Plex client identifier (when present on the built
      // stream URL) so follow-up HLS sub-playlists and TS segment fetches stay
      // bound to the same virtual client as the tune and timeline requests.
      final paneHeaders = <String, String>{'Accept-Language': 'en'};
      final streamClientId = Uri.tryParse(url)?.queryParameters['X-Plex-Client-Identifier'];
      if (streamClientId != null && streamClientId.isNotEmpty) {
        paneHeaders['X-Plex-Client-Identifier'] = streamClientId;
      }
      await _bridge.openPane(paneId: pane.paneId, url: url, headers: paneHeaders);
      if (_disposed || generation != pane.tuneGeneration || !_panes.contains(pane)) {
        unawaited(newSession.discard());
        return;
      }

      pane.session = newSession;
      pane.playbackStartTime = DateTime.now();
      pane.isTuning = false;
      pane.hasError = false;
      pane.errorDetail = null;
      _startPaneHeartbeats(pane, newSession, generation);
      await _applyFocusAudio();
      notifyListeners();
    } catch (e, st) {
      appLogger.e('Multiview tune failed for ${channel.displayName} (${pane.paneId})', error: e, stackTrace: st);
      if (newSession != null && !identical(newSession, pane.session)) {
        unawaited(newSession.discard());
      }
      if (!_disposed && generation == pane.tuneGeneration) {
        pane.isTuning = false;
        pane.isPlaying = false;
        pane.hasError = true;
        pane.errorDetail = diagnostic;
        notifyListeners();
      }
    }
  }

  Future<LiveTvPlaybackSession?> _startSession(
    LiveTvChannel channel,
    String clientSlotId,
    MultiServerProvider? multiServer, {
    void Function(String detail)? onDiagnostic,
  }) async {
    final override = sessionStarterOverride;
    if (override != null) return override(channel);
    if (multiServer == null) return null;
    final serverInfo = liveTvServerInfoForChannel(multiServer, channel);
    if (serverInfo == null) return null;
    final client = multiServer.getClientForServer(ServerId(serverInfo.serverId));
    if (client == null) return null;
    if (client is PlexClient && serverInfo.dvrKey.isNotEmpty) {
      return client.startPlaybackWithClientSuffix(
        channel.key,
        dvrKey: serverInfo.dvrKey,
        clientIdentifierSuffix: clientSlotId,
        onDiagnostic: onDiagnostic,
      );
    }
    return client.liveTv.startPlayback(channel.key, dvrKey: serverInfo.dvrKey);
  }

  void _startPaneHeartbeats(MultiviewPaneState pane, LiveTvPlaybackSession session, int generation) {
    pane.initialHeartbeatTimer?.cancel();
    pane.heartbeatTimer?.cancel();
    pane.initialHeartbeatTimer = Timer(const Duration(seconds: 3), () {
      if (_disposed || generation != pane.tuneGeneration || !identical(pane.session, session)) return;
      unawaited(_reportPaneHeartbeat(pane, session));
    });
    pane.heartbeatTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_disposed || generation != pane.tuneGeneration || !identical(pane.session, session)) return;
      unawaited(_reportPaneHeartbeat(pane, session));
    });
  }

  Future<void> _reportPaneHeartbeat(MultiviewPaneState pane, LiveTvPlaybackSession session) async {
    final start = pane.playbackStartTime;
    final positionMs = start == null ? 0 : DateTime.now().difference(start).inMilliseconds;
    final durationMs = session.program.durationMs ?? 0;
    try {
      await session.reportTimeline(state: 'playing', positionMs: positionMs, durationMs: durationMs);
    } catch (_) {}
  }

  Future<void> _stopPaneSessionOnly(MultiviewPaneState pane) async {
    pane.initialHeartbeatTimer?.cancel();
    pane.initialHeartbeatTimer = null;
    pane.heartbeatTimer?.cancel();
    pane.heartbeatTimer = null;
    final session = pane.session;
    pane.session = null;
    if (session != null) {
      final start = pane.playbackStartTime;
      final positionMs = start == null ? 0 : DateTime.now().difference(start).inMilliseconds;
      final durationMs = session.program.durationMs ?? 0;
      try {
        await session
            .reportTimeline(state: 'stopped', positionMs: positionMs, durationMs: durationMs)
            .timeout(const Duration(seconds: 2), onTimeout: () => null);
      } catch (_) {}
    }
  }

  Future<void> _teardownPane(MultiviewPaneState pane) async {
    pane.tuneGeneration++;
    await _stopPaneSessionOnly(pane);
    await _bridge.disposePane(pane.paneId);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_eventSub?.cancel());
    _eventSub = null;
    unawaited(stopAll());
    _bridge.dispose();
    super.dispose();
  }
}
