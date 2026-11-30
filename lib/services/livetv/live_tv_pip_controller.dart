import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../screens/livetv/tv_guide/controllers/live_tv_guide_controller.dart';
import '../../screens/livetv/tv_guide/controllers/live_tv_player_controller.dart';

/// Adopted Live TV session handed off between [LiveTvGuideShell] and in-app PiP.
typedef LiveTvAdoptedSession = ({LiveTvPlayerController playerController, LiveTvGuideController guideController});

/// Holds a live TV session while the user browses the rest of Plezy in in-app PiP.
///
/// Ownership transfers cleanly in both directions:
/// - Entering PiP hands off the running [LiveTvPlayerController] and
///   [LiveTvGuideController] here so popping [VideoPlayerRoute] does not stop
///   the stream or drop the Plex tuner.
/// - Expanding back to Live TV calls [takeSessionForShell] so the new
///   [LiveTvGuideShell] resumes the exact same player with zero reload.
/// - Starting VOD playback elsewhere invokes [LiveTvPlayerController.shutdown]
///   via [PlaybackCoordinator], which triggers [_handleExternalShutdown] and
///   tears down PiP automatically.
class LiveTvPipController extends ChangeNotifier {
  LiveTvPipController._();

  static final LiveTvPipController instance = LiveTvPipController._();

  LiveTvPlayerController? _playerController;
  LiveTvGuideController? _guideController;
  bool _isActive = false;
  Offset? _customTopLeft;
  Future<void>? _closingFuture;

  bool get isActive => _isActive && _playerController != null && _guideController != null;
  LiveTvPlayerController? get playerController => _playerController;
  LiveTvGuideController? get guideController => _guideController;
  Offset? get customTopLeft => _customTopLeft;

  /// Transfer ownership of an active Live TV session into in-app PiP.
  void enterPip({required LiveTvPlayerController playerController, required LiveTvGuideController guideController}) {
    if (identical(_playerController, playerController) && _isActive) return;
    _detachListeners();
    _playerController = playerController;
    _guideController = guideController;
    _isActive = true;
    playerController.addListener(_onSessionUpdated);
    playerController.onShutdownRequested = _handleExternalShutdown;
    notifyListeners();
  }

  /// Hand ownership back to [LiveTvGuideShell] without stopping the stream.
  LiveTvAdoptedSession? takeSessionForShell() {
    final player = _playerController;
    final guide = _guideController;
    if (!_isActive || player == null || guide == null) return null;
    _detachListeners();
    _playerController = null;
    _guideController = null;
    _isActive = false;
    notifyListeners();
    return (playerController: player, guideController: guide);
  }

  void updatePosition(Offset topLeft) {
    _customTopLeft = topLeft;
    notifyListeners();
  }

  /// Close PiP, stop the live stream, release the Plex tuner, and dispose controllers.
  Future<void> closePip() {
    final player = _playerController;
    final guide = _guideController;
    if (player == null && guide == null && !_isActive) {
      return _closingFuture ?? Future<void>.value();
    }
    _detachListeners();
    _playerController = null;
    _guideController = null;
    _isActive = false;
    notifyListeners();

    final future = () async {
      if (player != null) {
        await player.shutdown();
        player.dispose();
      }
      guide?.dispose();
    }();
    _closingFuture = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_closingFuture, future)) _closingFuture = null;
      }),
    );
    return future;
  }

  void _handleExternalShutdown() {
    // PlaybackCoordinator (e.g. user started a movie/episode) is already calling
    // shutdown() on _playerController; just clear PiP UI and dispose guide state.
    final guide = _guideController;
    _detachListeners();
    _playerController = null;
    _guideController = null;
    _isActive = false;
    notifyListeners();
    guide?.dispose();
  }

  void _onSessionUpdated() {
    if (_isActive) notifyListeners();
  }

  void _detachListeners() {
    final player = _playerController;
    if (player != null) {
      player.removeListener(_onSessionUpdated);
      if (player.onShutdownRequested == _handleExternalShutdown) {
        player.onShutdownRequested = null;
      }
    }
  }
}
