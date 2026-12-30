import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../../media/ids.dart';
import '../../../../media/live_tv_support.dart';
import '../../../../models/livetv_capture_buffer.dart';
import '../../../../models/livetv_channel.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../mpv/mpv.dart';
import '../../../../mpv/player/player_native.dart';
import '../../../../providers/multi_server_provider.dart';
import '../../../../services/device_performance.dart';
import '../../../../services/livetv/live_tv_history_store.dart';
import '../../../../services/playback_coordinator.dart';
import '../../../../services/settings_service.dart';
import '../../../../services/video_volume_controller.dart';
import '../../../../utils/app_logger.dart';
import '../../../../utils/live_tv_player_navigation.dart';
import '../../../../utils/platform_detector.dart';

typedef LiveTvPlayerFactory = Player Function({required bool useExoPlayer, required bool hardwareDecoding});
typedef LiveTvSessionStarter = Future<LiveTvPlaybackSession?> Function(LiveTvChannel channel);

/// Owns one persistent [Player] across all Live TV guide & full-screen overlay modes.
///
/// Handles Plex/Jellyfin tune lifecycle, heartbeat timers, clean tuner abandonment,
/// debounced Up/Down channel zapping (protecting Plex DVR tuners), previous-channel
/// flipping, and stream recovery.
class LiveTvPlayerController extends ChangeNotifier {
  static const Duration defaultZapDebounce = Duration(milliseconds: 420);
  static const Duration zapBannerTimeout = Duration(milliseconds: 3500);
  static const int liveEdgeThresholdSeconds = 12;
  static const int lowEndTimeshiftCacheCapMb = 96;
  static const int lowEndDefaultTimeshiftCacheMb = 64;
  static const int desktopDefaultTimeshiftCacheMb = 384;

  final LiveTvHistoryStore? _historyStore;
  final LiveTvPlayerFactory _playerFactory;
  final LiveTvSessionStarter? _sessionStarterOverride;
  final Duration zapDebounce;
  final bool _manageCoordinator;
  final DateTime Function() _now;

  Player? _player;
  VideoVolumeController? _volumeController;
  LiveTvPlaybackSession? _session;
  LiveTvChannel? _currentChannel;
  LiveTvChannel? _tuningChannel;
  LiveTvChannel? _previousChannel;
  LiveTvChannel? _pendingZapChannel;
  final List<String> _recentScopeKeys = [];

  // Hybrid timeshift state: Plex CaptureBuffer when available, plus memory-capped
  // local demuxer cache tracking when pausing/rewinding streams without server buffer.
  CaptureBuffer? _captureBuffer;
  DateTime? _captureBufferReceivedAt;
  double? _streamStartEpoch;
  // Only true after the viewer explicitly pauses or seeks backward; normal HLS
  // segment buffering (5-20s behind the server's newest encoded segment) must
  // stay pinned to the live edge so the timeline bar never sawtooths.
  bool _userTimeShifted = false;
  bool _isPaused = false;
  DateTime? _localPausedAt;
  int _localBehindLiveSeconds = 0;
  int _timeshiftCacheMb = desktopDefaultTimeshiftCacheMb;

  bool _isTuning = false;
  bool _isBuffering = false;
  // Notifier handed to Video(hasFirstFrame:) so the video cutout stays opaque
  // black during initial tune and channel-switch stop/re-open transitions
  // instead of exposing the unpainted white view background behind Flutter.
  final ValueNotifier<bool> _hasFirstFrameNotifier = ValueNotifier<bool>(false);
  bool _isMuted = false;
  bool _volumeAppliedToPlayer = false;
  LiveTvAspectMode _aspectMode = LiveTvAspectMode.fit;
  VoidCallback? onShutdownRequested;
  bool _isZapBannerVisible = false;
  String? _errorKey;
  int _errorSequence = 0;
  int _tuneGeneration = 0;
  int _fallbackLevel = 0;
  bool _isRecovering = false;
  bool _disposed = false;

  DateTime? _playbackStartTime;
  Timer? _heartbeatTimer;
  Timer? _initialHeartbeatTimer;
  Timer? _zapDebounceTimer;
  Timer? _zapBannerTimer;

  StreamSubscription<bool>? _bufferingSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<void>? _playbackRestartSub;
  StreamSubscription<PlayerError>? _errorSub;
  StreamSubscription<Tracks>? _tracksSub;
  StreamSubscription<TrackSelection>? _trackSelectionSub;

  LiveTvPlayerController({
    LiveTvHistoryStore? historyStore,
    LiveTvPlayerFactory? playerFactory,
    this._sessionStarterOverride,
    this.zapDebounce = defaultZapDebounce,
    this._manageCoordinator = true,
    DateTime Function()? now,
  }) : _historyStore = historyStore,
       _playerFactory = playerFactory ?? _defaultPlayerFactory,
       _now = now ?? DateTime.now {
    final isConstrained = DevicePerformance.isLowEndHardware || !PlatformDetector.isDesktopOS();
    final defaultMb = isConstrained ? lowEndDefaultTimeshiftCacheMb : desktopDefaultTimeshiftCacheMb;
    final storedMb = historyStore?.timeshiftCacheMb;
    _timeshiftCacheMb = isConstrained
        ? (storedMb ?? defaultMb).clamp(32, lowEndTimeshiftCacheCapMb)
        : (storedMb ?? defaultMb).clamp(64, 512);
    if (historyStore != null) {
      _recentScopeKeys.addAll(historyStore.recentChannelScopeKeys);
    }
  }

  static Player _defaultPlayerFactory({required bool useExoPlayer, required bool hardwareDecoding}) {
    return Player(useExoPlayer: useExoPlayer, hardwareDecoding: hardwareDecoding);
  }

  Player? get player => _player;
  VideoVolumeController? get volumeController => _volumeController;
  LiveTvChannel? get currentChannel => _currentChannel;
  LiveTvChannel? get tuningChannel => _tuningChannel;
  LiveTvChannel? get previousChannel => _previousChannel;
  LiveTvChannel? get pendingZapChannel => _pendingZapChannel;
  LiveTvChannel? get displayChannel => _pendingZapChannel ?? _tuningChannel ?? _currentChannel;
  List<String> get recentScopeKeys => List<String>.unmodifiable(_recentScopeKeys);

  bool get isTuning => _isTuning;
  bool get isBuffering => _isBuffering;
  bool get hasFirstFrame => _hasFirstFrameNotifier.value;
  ValueListenable<bool> get hasFirstFrameListenable => _hasFirstFrameNotifier;
  bool get isMuted => _volumeController != null ? _volumeController!.value == 0 : _isMuted;
  LiveTvAspectMode get aspectMode => _aspectMode;
  bool get isZapBannerVisible => _isZapBannerVisible;
  bool get isPlaying => !_isPaused && (_player?.state.playing ?? true);
  bool get isPaused => _isPaused;
  CaptureBuffer? get captureBuffer => _captureBuffer;

  /// Smoothly extrapolated [CaptureBuffer] whose live edge advances between
  /// 10-second timeline heartbeats so the scrubber window grows continuously
  /// instead of jumping in 10-second steps.
  CaptureBuffer? get effectiveCaptureBuffer {
    final raw = _captureBuffer;
    if (raw == null) return null;
    final receivedAt = _captureBufferReceivedAt;
    if (receivedAt == null) return raw;
    final elapsedSeconds = (_now().difference(receivedAt).inMilliseconds / 1000.0).clamp(0.0, 12.0);
    return CaptureBuffer(
      startedAt: raw.startedAt,
      seekStartSeconds: raw.seekStartSeconds,
      seekEndSeconds: raw.seekEndSeconds + elapsedSeconds,
    );
  }

  bool get hasServerCaptureBuffer => _captureBuffer != null && (_session?.canTimeShift ?? false);
  bool get isAtLiveEdge => !_userTimeShifted && !_isPaused;
  int get timeshiftCacheMb => _timeshiftCacheMb;
  int get maxAllowedTimeshiftCacheMb =>
      (DevicePerformance.isLowEndHardware || !PlatformDetector.isDesktopOS()) ? lowEndTimeshiftCacheCapMb : 512;

  /// Seconds behind the live edge (from Plex CaptureBuffer when available,
  /// otherwise estimated from local pause/rewind offset in the demuxer cache).
  /// Returns 0 while watching live so normal HLS segment latency never flickers
  /// the LIVE badge or Go to Live button.
  int get behindLiveSeconds {
    if (!_userTimeShifted && !_isPaused) return 0;
    final buffer = effectiveCaptureBuffer;
    if (buffer != null) {
      final currentEpoch = epochForPosition(_player?.state.position ?? Duration.zero);
      final delta = buffer.seekableEndEpoch - currentEpoch;
      return delta < 0 ? 0 : delta;
    }
    final activePause = _localPausedAt == null ? 0 : _now().difference(_localPausedAt!).inSeconds;
    return (_localBehindLiveSeconds + (activePause > 0 ? activePause : 0)).clamp(0, 86400);
  }

  /// Map a player [position] to an absolute epoch second.
  ///
  /// When watching live (not paused or user-rewound), pins cleanly to the live
  /// edge so periodic HLS buffer updates cannot make the scrubber jump backward
  /// and forward between full and almost-full.
  int epochForPosition(Duration position) {
    final buffer = effectiveCaptureBuffer;
    if (!_userTimeShifted && !_isPaused) {
      if (buffer != null) return buffer.seekableEndEpoch;
      return _now().millisecondsSinceEpoch ~/ 1000;
    }
    final origin = _streamStartEpoch ?? buffer?.seekableEndEpoch.toDouble();
    if (origin != null) {
      final rawEpoch = (origin + position.inSeconds).round();
      if (buffer != null) {
        return rawEpoch.clamp(buffer.seekableStartEpoch, buffer.seekableEndEpoch);
      }
      return rawEpoch;
    }
    return (_now().millisecondsSinceEpoch ~/ 1000) - behindLiveSeconds;
  }

  String? get errorKey => _errorKey;
  int get errorSequence => _errorSequence;
  Tracks get tracks => _player?.state.tracks ?? const Tracks();
  TrackSelection get trackSelection => _player?.state.track ?? const TrackSelection();

  /// Ensure the persistent [Player] is created and registered with [PlaybackCoordinator].
  Future<Player> ensurePlayer() async {
    final existing = _player;
    if (existing != null && !existing.disposed) return existing;

    if (_manageCoordinator) {
      await PlaybackCoordinator.instance.claimVideo();
      PlaybackCoordinator.instance.registerVideoSession(shutdown: shutdown, playerState: () => _player?.state);
      unawaited(WakelockPlus.enable().catchError((Object _) {}));
    }

    final settings = SettingsService.instanceOrNull;
    final useExo = settings?.read(SettingsService.useExoPlayer) ?? false;
    final hwdec = settings?.read(SettingsService.enableHardwareDecoding) ?? true;
    final created = _playerFactory(useExoPlayer: useExo, hardwareDecoding: hwdec);
    _player = created;
    _volumeAppliedToPlayer = false;
    if (settings != null) {
      final maxVolume = settings.read(SettingsService.maxVolume);
      final savedVolume = settings.read(SettingsService.volume).clamp(0.0, maxVolume.toDouble()).toDouble();
      _volumeController = VideoVolumeController(player: created, settings: settings, initialVolume: savedVolume)
        ..addListener(_onVolumeChanged);
    }

    _bufferingSub = created.streams.buffering.listen((buffering) {
      if (_disposed || _isBuffering == buffering) return;
      _isBuffering = buffering;
      notifyListeners();
    });

    _playingSub = created.streams.playing.listen((playing) {
      if (_disposed) return;
      final pausedNow = !playing;
      if (_isPaused != pausedNow && _currentChannel != null) {
        _syncPauseTracking(pausedNow);
        notifyListeners();
      }
    });

    _playbackRestartSub = created.streams.playbackRestart.listen((_) {
      if (_disposed) return;
      _hasFirstFrameNotifier.value = true;
      _isTuning = false;
      _fallbackLevel = 0;
      _isRecovering = false;
      notifyListeners();
    });

    _tracksSub = created.streams.tracks.listen((_) {
      if (!_disposed) notifyListeners();
    });

    _trackSelectionSub = created.streams.track.listen((_) {
      if (!_disposed) notifyListeners();
    });

    _errorSub = created.streams.error.listen((err) {
      if (_disposed) return;
      appLogger.w('Live TV guide player error: ${err.message}');
      unawaited(_recoverCurrentStream());
    });

    try {
      await created.requestAudioFocus();
    } catch (_) {
      // Best-effort audio focus request on non-Android platforms.
    }

    notifyListeners();
    return created;
  }

  /// Tune [channel] immediately, cancelling any pending debounced zap.
  Future<void> tuneChannel(LiveTvChannel channel, {MultiServerProvider? multiServer, bool showBanner = false}) async {
    if (_disposed) return;
    _zapDebounceTimer?.cancel();
    _zapDebounceTimer = null;
    _pendingZapChannel = null;

    if (showBanner) {
      _showZapBannerTransient();
    }

    await _executeTune(channel, multiServer: multiServer);
  }

  /// Debounced Up/Down channel surf. Updates the displayed target channel and OSD
  /// banner immediately, and issues a single backend tune only after [zapDebounce].
  void zapByDelta(int delta, {required List<LiveTvChannel> channels, MultiServerProvider? multiServer}) {
    if (_disposed || channels.isEmpty || delta == 0) return;

    final anchor = _pendingZapChannel ?? _currentChannel;
    var index = anchor == null
        ? -1
        : channels.indexWhere((c) => liveTvChannelScopeKey(c) == liveTvChannelScopeKey(anchor));
    if (index < 0) {
      index = delta > 0 ? 0 : channels.length - 1;
    } else {
      index = (index + delta) % channels.length;
      if (index < 0) index += channels.length;
    }

    final target = channels[index];
    _pendingZapChannel = target;
    _errorKey = null;
    _showZapBannerTransient();
    notifyListeners();

    _zapDebounceTimer?.cancel();
    _zapDebounceTimer = Timer(zapDebounce, () {
      if (_disposed) return;
      final settled = _pendingZapChannel;
      _pendingZapChannel = null;
      if (settled != null) {
        unawaited(_executeTune(settled, multiServer: multiServer));
      }
    });
  }

  /// Instant 1-button flip back to the previously watched channel.
  Future<bool> switchToPreviousChannel({MultiServerProvider? multiServer}) async {
    final prev = _previousChannel;
    if (prev == null || _disposed) return false;
    await tuneChannel(prev, multiServer: multiServer, showBanner: true);
    return true;
  }

  void _syncPauseTracking(bool paused) {
    if (paused) {
      _isPaused = true;
      _userTimeShifted = true;
      _localPausedAt ??= _now();
    } else {
      if (_localPausedAt != null && _captureBuffer == null) {
        final elapsed = _now().difference(_localPausedAt!).inSeconds;
        if (elapsed > 0) {
          _localBehindLiveSeconds = (_localBehindLiveSeconds + elapsed).clamp(0, 86400);
        }
      }
      _localPausedAt = null;
      _isPaused = false;
    }
  }

  void _resetTimeshiftState({CaptureBuffer? initialBuffer}) {
    _captureBuffer = initialBuffer;
    _captureBufferReceivedAt = initialBuffer == null ? null : _now();
    _streamStartEpoch = initialBuffer?.seekableEndEpoch.toDouble();
    _userTimeShifted = false;
    _isPaused = false;
    _localPausedAt = null;
    _localBehindLiveSeconds = 0;
  }

  Future<void> togglePlayPause() async {
    final p = _player;
    if (p == null || _disposed) return;
    final nextPaused = !_isPaused;
    _syncPauseTracking(nextPaused);
    notifyListeners();
    if (nextPaused) {
      await p.pause();
    } else {
      await p.play();
    }
  }

  /// Update the local timeshift demuxer cache size in MiB (clamped conservatively
  /// on Android TV / Firestick to avoid OOM kills).
  Future<void> setTimeshiftCacheMb(int mb) async {
    if (_disposed) return;
    final clamped = mb.clamp(32, maxAllowedTimeshiftCacheMb);
    if (_timeshiftCacheMb == clamped) return;
    _timeshiftCacheMb = clamped;
    notifyListeners();
    await _historyStore?.setTimeshiftCacheMb(clamped);
    await _applyLocalTimeshiftCache(_player);
  }

  Future<void> _applyLocalTimeshiftCache(Player? activePlayer) async {
    if (activePlayer == null || activePlayer.disposed) return;
    final cacheBytes = _timeshiftCacheMb * 1024 * 1024;
    try {
      await activePlayer.setProperty('cache', 'yes');
      await activePlayer.setProperty('demuxer-max-bytes', cacheBytes.toString());
      await activePlayer.setProperty('demuxer-max-back-bytes', cacheBytes.toString());
    } catch (_) {
      // Non-mpv backends (ExoPlayer) manage their own buffer configuration.
    }
  }

  /// Seek to an absolute [targetEpochSeconds] inside the server [CaptureBuffer].
  Future<bool> seekToEpoch(int targetEpochSeconds) async {
    final session = _session;
    final buffer = effectiveCaptureBuffer;
    final activePlayer = _player;
    if (_disposed || session == null || buffer == null || activePlayer == null || !session.canTimeShift) {
      return false;
    }

    final clampedEpoch = targetEpochSeconds.clamp(buffer.seekableStartEpoch, buffer.seekableEndEpoch);
    final nearLiveEdge = clampedEpoch >= buffer.seekableEndEpoch - liveEdgeThresholdSeconds;
    final offsetSeconds = (clampedEpoch - buffer.startedAt).round().clamp(0, buffer.seekableDurationSeconds);
    final url = await session.streamUrlAt(offsetSeconds: nearLiveEdge ? null : offsetSeconds);
    if (url == null || _disposed || !identical(_session, session)) return false;

    try {
      await activePlayer.setProperty('force-seekable', 'no');
    } catch (_) {}
    await _applyLocalTimeshiftCache(activePlayer);
    await activePlayer.open(Media(url, headers: const {'Accept-Language': 'en'}), isLive: true, play: true);
    if (_disposed || !identical(_session, session)) return false;

    _streamStartEpoch = nearLiveEdge ? buffer.seekableEndEpoch.toDouble() : clampedEpoch.toDouble();
    _userTimeShifted = !nearLiveEdge;
    _isPaused = false;
    _localPausedAt = null;
    _localBehindLiveSeconds = 0;
    notifyListeners();
    return true;
  }

  /// Seek relative by [deltaSeconds] (e.g. -10 or +10) using Plex [CaptureBuffer]
  /// when available, falling back to the local mpv demuxer ring buffer.
  Future<void> seekRelative(int deltaSeconds) async {
    if (_disposed || deltaSeconds == 0) return;
    final buffer = effectiveCaptureBuffer;
    if (buffer != null && (_session?.canTimeShift ?? false)) {
      final current = epochForPosition(_player?.state.position ?? Duration.zero);
      await seekToEpoch((current + deltaSeconds).clamp(buffer.seekableStartEpoch, buffer.seekableEndEpoch));
      return;
    }

    final activePlayer = _player;
    if (activePlayer == null || activePlayer.disposed) return;

    // Local demuxer cache fallback: step inside buffered memory without HTTP Range seeks.
    if (_localPausedAt != null) {
      final elapsed = _now().difference(_localPausedAt!).inSeconds;
      if (elapsed > 0) _localBehindLiveSeconds += elapsed;
      _localPausedAt = _now();
    }
    _localBehindLiveSeconds = (_localBehindLiveSeconds - deltaSeconds).clamp(0, 600);
    _userTimeShifted = _isPaused || _localBehindLiveSeconds > 2;
    notifyListeners();
    try {
      await activePlayer.command(['seek', deltaSeconds.toString(), 'relative']);
    } catch (_) {
      // Ignore if backend does not support relative demuxer-cache seeks.
    }
  }

  /// Jump directly back to the live edge (server CaptureBuffer or local cache).
  Future<void> jumpToLive() async {
    if (_disposed) return;
    final buffer = effectiveCaptureBuffer;
    if (buffer != null && (_session?.canTimeShift ?? false)) {
      await seekToEpoch(buffer.seekableEndEpoch);
      return;
    }

    final activePlayer = _player;
    if (activePlayer == null || activePlayer.disposed) return;
    _isPaused = false;
    _localPausedAt = null;
    _localBehindLiveSeconds = 0;
    _userTimeShifted = false;
    notifyListeners();

    try {
      await activePlayer.command(['seek', '100', 'absolute-percent']);
    } catch (_) {
      // Non-mpv backends resume directly via play().
    }
    await activePlayer.play();
  }

  void _onVolumeChanged() {
    if (!_disposed) notifyListeners();
  }

  Future<void> toggleMute() async {
    final p = _player;
    if (p == null || _disposed) return;
    final volumeCtrl = _volumeController;
    if (volumeCtrl != null) {
      volumeCtrl.toggleMute();
      return;
    }
    _isMuted = !_isMuted;
    await p.setVolume(_isMuted ? 0.0 : 100.0);
    notifyListeners();
  }

  /// Adjust player volume by [delta] percentage points (desktop slider/wheel/keys).
  void adjustVolume(double delta) {
    if (_disposed) return;
    _volumeController?.adjust(delta);
  }

  /// Apply aspect ratio / zoom mode to the active player (mpv panscan / aspect override).
  Future<void> setAspectMode(LiveTvAspectMode mode) async {
    if (_disposed) return;
    _aspectMode = mode;
    notifyListeners();
    await _applyAspectMode(_player, mode);
  }

  Future<void> cycleAspectMode() => setAspectMode(_aspectMode.next);

  Future<void> _applyAspectMode(Player? activePlayer, LiveTvAspectMode mode) async {
    if (activePlayer == null || activePlayer.disposed) return;
    final (panscan, keepAspect, aspectOverride) = switch (mode) {
      LiveTvAspectMode.fit => ('0', 'yes', '-1'),
      LiveTvAspectMode.fill => ('1.0', 'yes', '-1'),
      LiveTvAspectMode.stretch => ('0', 'no', '-1'),
      LiveTvAspectMode.ratio16x9 => ('0', 'yes', '16:9'),
      LiveTvAspectMode.ratio4x3 => ('0', 'yes', '4:3'),
    };
    try {
      await activePlayer.setProperty('panscan', panscan);
      await activePlayer.setProperty('keepaspect', keepAspect);
      await activePlayer.setProperty('video-aspect-override', aspectOverride);
    } catch (_) {
      // Non-mpv backends ignore mpv-specific aspect properties.
    }
  }

  Future<void> selectAudioTrack(AudioTrack track) async {
    final p = _player;
    if (p == null || _disposed) return;
    await p.selectAudioTrack(track);
    notifyListeners();
  }

  Future<void> selectSubtitleTrack(SubtitleTrack track) async {
    final p = _player;
    if (p == null || _disposed) return;
    await p.selectSubtitleTrack(track);
    notifyListeners();
  }

  void hideZapBanner() {
    _zapBannerTimer?.cancel();
    if (!_isZapBannerVisible) return;
    _isZapBannerVisible = false;
    notifyListeners();
  }

  void _showZapBannerTransient() {
    _isZapBannerVisible = true;
    _zapBannerTimer?.cancel();
    _zapBannerTimer = Timer(zapBannerTimeout, () {
      if (_disposed) return;
      _isZapBannerVisible = false;
      notifyListeners();
    });
  }

  Future<void> _executeTune(LiveTvChannel channel, {MultiServerProvider? multiServer}) async {
    if (_disposed) return;
    final generation = ++_tuneGeneration;
    final outgoingChannel = _currentChannel;
    final sameChannel =
        outgoingChannel != null && liveTvChannelScopeKey(outgoingChannel) == liveTvChannelScopeKey(channel);

    _tuningChannel = channel;
    _isTuning = true;
    _hasFirstFrameNotifier.value = false;
    _errorKey = null;
    _fallbackLevel = 0;
    _isRecovering = false;
    notifyListeners();

    LiveTvPlaybackSession? newSession;
    try {
      final activePlayer = await ensurePlayer();
      if (_disposed || generation != _tuneGeneration) return;

      // Release the outgoing stream and server tuner BEFORE requesting the new
      // channel so single-tuner DVRs and connection-capped proxies never reject
      // channel switches with a busy-tuner error.
      final previousSession = _session;
      if (previousSession != null) {
        _session = null;
        _stopHeartbeats();
        await _stopOutgoingStream(activePlayer);
        await _sendStoppedTimeline(previousSession).timeout(const Duration(seconds: 2), onTimeout: () {});
        if (_disposed || generation != _tuneGeneration) return;
      }

      newSession = await _startSession(channel, multiServer);
      if (newSession == null) {
        if (_disposed || generation != _tuneGeneration) return;
        _failTune('failedToStartChannel');
        return;
      }

      if (_disposed || generation != _tuneGeneration) {
        unawaited(newSession.discard());
        return;
      }

      final streamUrl = await newSession.streamUrlAt();
      if (streamUrl == null || _disposed || generation != _tuneGeneration) {
        unawaited(newSession.discard());
        if (!_disposed && generation == _tuneGeneration) {
          _failTune('failedToBuildStreamUrl');
        }
        return;
      }

      try {
        await activePlayer.setProperty('force-seekable', 'no');
      } catch (_) {
        // Non-mpv backends ignore mpv-specific properties.
      }
      await _applyLocalTimeshiftCache(activePlayer);

      if (!_volumeAppliedToPlayer) {
        _volumeAppliedToPlayer = true;
        final settings = SettingsService.instanceOrNull;
        if (settings != null) {
          final maxVolume = settings.read(SettingsService.maxVolume);
          try {
            await activePlayer.setProperty('volume-max', maxVolume.toString());
          } catch (_) {
            // Non-mpv backends ignore volume-max.
          }
          final savedVolume = settings.read(SettingsService.volume);
          final targetVol = (_volumeController?.value ?? savedVolume).clamp(0.0, maxVolume.toDouble()).toDouble();
          try {
            await activePlayer.setVolume(targetVol);
          } catch (_) {}
        }
      }

      await activePlayer.open(Media(streamUrl, headers: const {'Accept-Language': 'en'}), isLive: true, play: true);
      if (_disposed || generation != _tuneGeneration) {
        unawaited(newSession.discard());
        return;
      }

      if (!sameChannel && outgoingChannel != null) {
        _previousChannel = outgoingChannel;
      }
      _session = newSession;
      _currentChannel = channel;
      _tuningChannel = null;
      _playbackStartTime = _now();
      _resetTimeshiftState(initialBuffer: newSession.captureBuffer);
      await _recordRecent(channel);
      _startHeartbeats(newSession, generation);
      notifyListeners();
    } catch (e, stackTrace) {
      appLogger.e('Live TV tune failed for ${channel.displayName}', error: e, stackTrace: stackTrace);
      final orphan = newSession;
      if (orphan != null && !identical(orphan, _session)) {
        unawaited(orphan.discard());
      }
      if (!_disposed && generation == _tuneGeneration) {
        _failTune('liveStreamFailed');
      }
    }
  }

  void _failTune(String key) {
    _tuningChannel = null;
    _isTuning = false;
    _errorKey = key;
    _errorSequence++;
    notifyListeners();
  }

  Future<void> _stopOutgoingStream(Player activePlayer) async {
    try {
      if (activePlayer is PlayerNative) {
        // `command(['stop'])` drops the HTTP stream immediately without calling
        // `setVisible(false)`, keeping the native surface ready for the next open.
        await activePlayer.command(['stop']);
      } else {
        await activePlayer.stop();
      }
    } catch (e) {
      appLogger.d('Live TV: failed to stop outgoing stream cleanly', error: e);
    }
  }

  Future<LiveTvPlaybackSession?> _startSession(LiveTvChannel channel, MultiServerProvider? multiServer) async {
    final override = _sessionStarterOverride;
    if (override != null) return override(channel);
    if (multiServer == null) return null;

    final serverInfo = liveTvServerInfoForChannel(multiServer, channel);
    if (serverInfo == null) return null;
    final client = multiServer.getClientForServer(ServerId(serverInfo.serverId));
    if (client == null) return null;

    return client.liveTv.startPlayback(channel.key, dvrKey: serverInfo.dvrKey);
  }

  Future<void> _recoverCurrentStream() async {
    final session = _session;
    final activePlayer = _player;
    if (_disposed || _isRecovering || session == null || activePlayer == null || _fallbackLevel >= 2) {
      return;
    }

    _isRecovering = true;
    final generation = _tuneGeneration;
    _fallbackLevel++;
    final directStream = _fallbackLevel < 1;
    final directStreamAudio = _fallbackLevel < 2;

    try {
      final recovered = await session.recover(directStream: directStream, directStreamAudio: directStreamAudio);
      if (_disposed || generation != _tuneGeneration) {
        if (recovered != null && !identical(recovered, session)) {
          unawaited(recovered.discard());
        }
        return;
      }
      if (recovered == null) {
        _isRecovering = false;
        _errorKey = 'liveStreamFailed';
        notifyListeners();
        return;
      }
      final url = await recovered.streamUrlAt();
      if (url == null || _disposed || generation != _tuneGeneration) {
        if (!identical(recovered, session)) unawaited(recovered.discard());
        _isRecovering = false;
        return;
      }
      _session = recovered;
      await activePlayer.open(Media(url, headers: const {'Accept-Language': 'en'}), isLive: true, play: true);
    } catch (e) {
      appLogger.w('Live TV stream recovery failed', error: e);
    } finally {
      _isRecovering = false;
    }
  }

  void _startHeartbeats(LiveTvPlaybackSession session, int generation) {
    _stopHeartbeats();
    _initialHeartbeatTimer = Timer(const Duration(seconds: 3), () {
      if (_disposed || generation != _tuneGeneration || !identical(_session, session)) return;
      unawaited(_reportHeartbeat(session));
    });
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_disposed || generation != _tuneGeneration || !identical(_session, session)) return;
      unawaited(_reportHeartbeat(session));
    });
  }

  void _stopHeartbeats() {
    _initialHeartbeatTimer?.cancel();
    _initialHeartbeatTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
  }

  Future<void> _reportHeartbeat(LiveTvPlaybackSession session) async {
    final start = _playbackStartTime;
    final positionMs = start == null ? 0 : _now().difference(start).inMilliseconds;
    final durationMs = session.program.durationMs ?? 0;
    final state = (_player?.state.playing ?? !_isPaused) ? 'playing' : 'paused';
    try {
      final update = await session.reportTimeline(state: state, positionMs: positionMs, durationMs: durationMs);
      if (_disposed || !identical(_session, session) || update == null || update.isEmpty) return;
      final playbackStream = update.playbackStream;
      if (playbackStream != null) {
        _streamStartEpoch = playbackStream.startedAt;
      }
      final buffer = update.captureBuffer;
      if (buffer != null) {
        _captureBuffer = buffer;
        _captureBufferReceivedAt = _now();
        _streamStartEpoch ??= buffer.seekableEndEpoch.toDouble();
        if (_userTimeShifted && !_isPaused && behindLiveSeconds <= 2) {
          _userTimeShifted = false;
        }
      }
      notifyListeners();
    } catch (e) {
      appLogger.d('Live TV heartbeat failed', error: e);
    }
  }

  Future<void> _sendStoppedTimeline(LiveTvPlaybackSession session) async {
    final start = _playbackStartTime;
    final positionMs = start == null ? 0 : DateTime.now().difference(start).inMilliseconds;
    final durationMs = session.program.durationMs ?? 0;
    try {
      await session.reportTimeline(state: 'stopped', positionMs: positionMs, durationMs: durationMs);
    } catch (_) {
      // Best-effort cleanup so backend frees the tuner.
    }
  }

  /// Remove [scopeKey] from the recent-channels list and persisted history.
  Future<void> removeRecentScopeKey(String scopeKey) async {
    if (_disposed || scopeKey.isEmpty) return;
    final removed = _recentScopeKeys.remove(scopeKey);
    if (removed) {
      notifyListeners();
    }
    await _historyStore?.removeRecentChannel(scopeKey);
  }

  /// Remove [channel] from the recent-channels list and persisted history.
  Future<void> removeRecentChannel(LiveTvChannel channel) => removeRecentScopeKey(liveTvChannelScopeKey(channel));

  Future<void> _recordRecent(LiveTvChannel channel) async {
    final key = liveTvChannelScopeKey(channel);
    _recentScopeKeys.remove(key);
    _recentScopeKeys.insert(0, key);
    if (_recentScopeKeys.length > LiveTvHistoryStore.maxRecentChannels) {
      _recentScopeKeys.removeRange(LiveTvHistoryStore.maxRecentChannels, _recentScopeKeys.length);
    }
    final store = _historyStore;
    if (store != null) {
      await store.recordChannelWatched(key);
    }
  }

  /// Stop live playback, notify the server to release its tuner, and dispose the [Player].
  Future<void> shutdown() async {
    final externalHook = onShutdownRequested;
    onShutdownRequested = null;
    externalHook?.call();
    _tuneGeneration++;
    _zapDebounceTimer?.cancel();
    _zapDebounceTimer = null;
    _zapBannerTimer?.cancel();
    _zapBannerTimer = null;
    _stopHeartbeats();

    final session = _session;
    _session = null;
    if (session != null) {
      await _sendStoppedTimeline(session);
    }

    await _bufferingSub?.cancel();
    _bufferingSub = null;
    await _playingSub?.cancel();
    _playingSub = null;
    await _playbackRestartSub?.cancel();
    _playbackRestartSub = null;
    await _errorSub?.cancel();
    _errorSub = null;
    await _tracksSub?.cancel();
    _tracksSub = null;
    await _trackSelectionSub?.cancel();
    _trackSelectionSub = null;

    final volumeCtrl = _volumeController;
    _volumeController = null;
    _volumeAppliedToPlayer = false;
    if (volumeCtrl != null) {
      volumeCtrl.removeListener(_onVolumeChanged);
      volumeCtrl.dispose();
    }

    final activePlayer = _player;
    _player = null;
    if (activePlayer != null && !activePlayer.disposed) {
      try {
        await activePlayer.abandonAudioFocus();
      } catch (_) {}
      await activePlayer.dispose();
    }

    if (_manageCoordinator) {
      unawaited(WakelockPlus.disable().catchError((Object _) {}));
      PlaybackCoordinator.instance.unregisterVideoSession(shutdown);
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _hasFirstFrameNotifier.dispose();
    unawaited(shutdown());
    super.dispose();
  }
}
