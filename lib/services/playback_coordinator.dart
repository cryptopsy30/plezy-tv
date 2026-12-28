import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../mpv/mpv.dart';
import '../utils/app_logger.dart';

/// Arbitrates mutually exclusive playback sessions (video/Live TV, Music, and
/// Live Radio) so outgoing sessions report final progress, release tuners, and
/// abandon audio focus before a successor constructs its native player core.
class PlaybackCoordinator {
  PlaybackCoordinator._();

  /// Isolated instance for unit tests that inject a coordinator seam.
  @visibleForTesting
  PlaybackCoordinator.forTesting() : this._();

  static final PlaybackCoordinator instance = PlaybackCoordinator._();

  Future<void> Function()? _stopMusicSession;
  Future<void> Function()? _stopRadioSession;

  Future<void> Function()? _shutdownVideoSession;
  Future<bool> Function()? _exitVideoSession;
  PlayerState? Function()? _videoPlayerState;
  final Set<Future<void>> _videoRetirements = {};

  bool get hasVideoSession => _shutdownVideoSession != null || _videoRetirements.isNotEmpty;

  /// Cached state of the registered screen's player, for diagnostics that must
  /// not cost a platform-channel round trip. Null while no screen owns video,
  /// before its player is built, and for a session that is only retiring.
  PlayerState? get videoPlayerState => _videoPlayerState?.call();

  /// Explicit user/agent stop, unlike shutdown, also leaves the player route.
  /// False means the owner requires a confirmation or cannot leave its route.
  Future<bool> stopVideoAndExit() async {
    var exited = _shutdownVideoSession == null;
    await Future.wait<void>([
      ..._videoRetirements,
      if (_exitVideoSession case final exit?)
        Future<bool>.sync(exit).then<void>((value) {
          exited = value;
        }),
    ]);
    return exited;
  }

  /// Register the screen that owns video, before its asynchronous startup.
  void registerVideoSession({
    required Future<void> Function() shutdown,
    Future<bool> Function()? stopAndExit,
    PlayerState? Function()? playerState,
  }) {
    _shutdownVideoSession = shutdown;
    _exitVideoSession = stopAndExit;
    _videoPlayerState = playerState;
  }

  /// A replaced screen must not release its successor's registration.
  /// Retirement remains owned independently until cleanup settles.
  void unregisterVideoSession(Future<void> Function() shutdown, {Future<void>? retirement}) {
    if (_shutdownVideoSession == shutdown) {
      _shutdownVideoSession = null;
      _exitVideoSession = null;
      _videoPlayerState = null;
    }
    if (retirement == null || !_videoRetirements.add(retirement)) return;
    unawaited(
      retirement.then<void>(
        (_) {
          _videoRetirements.remove(retirement);
        },
        onError: (Object error, StackTrace stackTrace) {
          _videoRetirements.remove(retirement);
          appLogger.w('PlaybackCoordinator: video retirement failed', error: error, stackTrace: stackTrace);
        },
      ),
    );
  }

  /// Quiesce video and await its native stop, final report and pending retirements.
  /// The owner coalesces repeated calls; the application owns the deadline.
  Future<void> shutdownVideo() async {
    await Future.wait<void>([
      ..._videoRetirements,
      if (_shutdownVideoSession case final shutdown?) Future<void>.sync(shutdown),
    ]);
  }

  /// Register the active music session's teardown. [stopAndDispose] must
  /// stop playback, send final progress, and dispose the audio `Player`
  /// before completing. Replaces any previous registration (there is one
  /// music service per profile session).
  void registerMusicSession({required Future<void> Function() stopAndDispose}) {
    _stopMusicSession = stopAndDispose;
  }

  /// Remove [stopAndDispose] if it is the current registration. Passing the
  /// same callback used to register keeps a stale unregister (from an
  /// already-replaced session) from tearing down the new one.
  void unregisterMusicSession(Future<void> Function() stopAndDispose) {
    if (_stopMusicSession == stopAndDispose) _stopMusicSession = null;
  }

  /// Register the active Live Radio session's teardown. [stopAndDispose] must
  /// stop playback, clear the OS media session, and dispose the audio `Player`
  /// before completing.
  void registerRadioSession({required Future<void> Function() stopAndDispose}) {
    _stopRadioSession = stopAndDispose;
  }

  /// Remove [stopAndDispose] if it is the current Live Radio registration so a
  /// stale unregister never drops a newer replacement session.
  void unregisterRadioSession(Future<void> Function() stopAndDispose) {
    if (_stopRadioSession == stopAndDispose) _stopRadioSession = null;
  }

  /// Video playback is about to construct its native core: stop and dispose
  /// any live music or Live Radio session first. Completes once the audio
  /// cores are gone, without wedging video startup if an audio teardown throws.
  Future<void> claimVideo() async {
    final stopMusic = _stopMusicSession;
    if (stopMusic != null) {
      try {
        await stopMusic();
      } catch (e, st) {
        appLogger.w('PlaybackCoordinator: music session teardown failed', error: e, stackTrace: st);
      }
    }
    final stopRadio = _stopRadioSession;
    if (stopRadio != null) {
      try {
        await stopRadio();
      } catch (e, st) {
        appLogger.w('PlaybackCoordinator: radio session teardown failed', error: e, stackTrace: st);
      }
    }
  }

  /// Music playback is about to construct its audio core on
  /// `com.plezy/mpv_audio_player`. Any active Live Radio session shares that
  /// audio-only native channel and the OS MediaSession, so stop and dispose it
  /// first. Video retirement is deliberately not awaited so a wedged video
  /// teardown cannot block music startup.
  Future<void> claimMusic() async {
    final stopRadio = _stopRadioSession;
    if (stopRadio == null) return;
    try {
      await stopRadio();
    } catch (e, st) {
      appLogger.w('PlaybackCoordinator: radio session teardown failed', error: e, stackTrace: st);
    }
  }

  /// Live Radio playback is about to open `Player.audio()`. Stop any active
  /// Music session (which shares `com.plezy/mpv_audio_player` and the OS
  /// MediaSession) and exit/shut down any active video or Live TV session so
  /// DVR tuners and audio focus are released first.
  Future<void> claimRadio() async {
    final stopMusic = _stopMusicSession;
    if (stopMusic != null) {
      try {
        await stopMusic();
      } catch (e, st) {
        appLogger.w('PlaybackCoordinator: music session teardown failed', error: e, stackTrace: st);
      }
    }
    if (!hasVideoSession) return;
    try {
      if (_exitVideoSession != null) {
        final exited = await stopVideoAndExit();
        if (!exited && _shutdownVideoSession != null) {
          await shutdownVideo();
        }
      } else {
        await shutdownVideo();
      }
    } catch (e, st) {
      appLogger.w('PlaybackCoordinator: video session teardown for radio claim failed', error: e, stackTrace: st);
    }
  }
}
