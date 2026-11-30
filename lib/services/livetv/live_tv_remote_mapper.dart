import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'live_tv_history_store.dart';

/// Input scope for Live TV remote / keyboard remapping.
enum LiveTvKeyContext { fullscreen, guide }

/// High-level Live TV actions that can be bound to D-pad or keyboard keys.
enum LiveTvRemoteAction {
  zapUp,
  zapDown,
  toggleTransparentEpg,
  openPreviewGuide,
  openSideChannelList,
  toggleBottomInfo,
  previousChannel,
  openQuickSettings,
  openSearch,
  enterPip,
  toggleMultiview,
  cycleAspectRatio,
  toggleClockOverlay,
  toggleStatsOverlay,
  pausePlay,
  toggleMute,
}

/// Decoupled key-to-action mapper for Firestick remote & desktop keyboard controls.
///
/// Supports separate customizable bindings for [LiveTvKeyContext.fullscreen] and
/// [LiveTvKeyContext.guide], conflict-free reassignment, human-readable key labels,
/// persistence via [LiveTvHistoryStore], and one-tap reset to defaults.
class LiveTvRemoteMapper extends ChangeNotifier {
  final LiveTvHistoryStore? _store;

  final Map<LiveTvRemoteAction, int> _fullscreenBindings = {};
  final Map<LiveTvRemoteAction, int> _guideBindings = {};

  LiveTvRemoteMapper({LiveTvHistoryStore? historyStore}) : _store = historyStore {
    _loadDefaults();
    _loadOverrides();
  }

  static final Map<LiveTvRemoteAction, LogicalKeyboardKey> defaultFullscreenKeys = {
    LiveTvRemoteAction.zapUp: LogicalKeyboardKey.arrowUp,
    LiveTvRemoteAction.zapDown: LogicalKeyboardKey.arrowDown,
    LiveTvRemoteAction.openSideChannelList: LogicalKeyboardKey.arrowLeft,
    LiveTvRemoteAction.previousChannel: LogicalKeyboardKey.arrowRight,
    LiveTvRemoteAction.toggleTransparentEpg: LogicalKeyboardKey.keyG,
    LiveTvRemoteAction.openPreviewGuide: LogicalKeyboardKey.keyP,
    LiveTvRemoteAction.toggleBottomInfo: LogicalKeyboardKey.keyI,
    LiveTvRemoteAction.openQuickSettings: LogicalKeyboardKey.keyM,
    LiveTvRemoteAction.openSearch: LogicalKeyboardKey.slash,
    LiveTvRemoteAction.enterPip: LogicalKeyboardKey.keyW,
    LiveTvRemoteAction.toggleMultiview: LogicalKeyboardKey.keyV,
    LiveTvRemoteAction.cycleAspectRatio: LogicalKeyboardKey.keyA,
    LiveTvRemoteAction.toggleClockOverlay: LogicalKeyboardKey.keyC,
    LiveTvRemoteAction.toggleStatsOverlay: LogicalKeyboardKey.keyS,
    LiveTvRemoteAction.pausePlay: LogicalKeyboardKey.space,
    LiveTvRemoteAction.toggleMute: LogicalKeyboardKey.audioVolumeMute,
  };

  static final Map<LiveTvRemoteAction, LogicalKeyboardKey> defaultGuideKeys = {
    LiveTvRemoteAction.openSearch: LogicalKeyboardKey.slash,
    LiveTvRemoteAction.openQuickSettings: LogicalKeyboardKey.keyM,
    LiveTvRemoteAction.enterPip: LogicalKeyboardKey.keyW,
    LiveTvRemoteAction.toggleTransparentEpg: LogicalKeyboardKey.keyG,
    LiveTvRemoteAction.openPreviewGuide: LogicalKeyboardKey.keyP,
    LiveTvRemoteAction.toggleClockOverlay: LogicalKeyboardKey.keyC,
    LiveTvRemoteAction.toggleStatsOverlay: LogicalKeyboardKey.keyS,
  };

  void _loadDefaults() {
    _fullscreenBindings
      ..clear()
      ..addAll({for (final e in defaultFullscreenKeys.entries) e.key: e.value.keyId});
    _guideBindings
      ..clear()
      ..addAll({for (final e in defaultGuideKeys.entries) e.key: e.value.keyId});
  }

  void _loadOverrides() {
    final json = _store?.remoteBindingsJson;
    if (json == null) return;
    _applyJsonSlice(json['fullscreen'], _fullscreenBindings);
    _applyJsonSlice(json['guide'], _guideBindings);
  }

  void _applyJsonSlice(Object? slice, Map<LiveTvRemoteAction, int> target) {
    if (slice is! Map) return;
    for (final entry in slice.entries) {
      final action = _actionFromName(entry.key.toString());
      if (action == null) continue;
      final raw = entry.value;
      if (raw == null) {
        target.remove(action);
        continue;
      }
      final keyId = raw is int ? raw : int.tryParse(raw.toString());
      if (keyId != null) {
        target.removeWhere((existingAction, existingId) => existingAction != action && existingId == keyId);
        target[action] = keyId;
      }
    }
  }

  static LiveTvRemoteAction? _actionFromName(String name) {
    for (final action in LiveTvRemoteAction.values) {
      if (action.name == name) return action;
    }
    return null;
  }

  Map<LiveTvRemoteAction, int> _mapFor(LiveTvKeyContext context) =>
      context == LiveTvKeyContext.fullscreen ? _fullscreenBindings : _guideBindings;

  List<LiveTvRemoteAction> actionsForContext(LiveTvKeyContext context) =>
      context == LiveTvKeyContext.fullscreen ? defaultFullscreenKeys.keys.toList() : defaultGuideKeys.keys.toList();

  LogicalKeyboardKey? keyForAction(LiveTvKeyContext context, LiveTvRemoteAction action) {
    final id = _mapFor(context)[action];
    if (id == null) return null;
    return LogicalKeyboardKey.findKeyByKeyId(id) ?? LogicalKeyboardKey(id);
  }

  /// Resolve the action bound to [key] in [context], including built-in hardware
  /// remote aliases (channelUp/Down, guide, info, contextMenu, mediaPlayPause).
  LiveTvRemoteAction? resolveAction(LiveTvKeyContext context, LogicalKeyboardKey key) {
    final bindings = _mapFor(context);
    for (final entry in bindings.entries) {
      if (entry.value == key.keyId) return entry.key;
    }

    // Hardware remote convenience aliases that always stay active unless rebound.
    if (context == LiveTvKeyContext.fullscreen) {
      if (key == LogicalKeyboardKey.channelUp) return LiveTvRemoteAction.zapUp;
      if (key == LogicalKeyboardKey.channelDown) return LiveTvRemoteAction.zapDown;
      if (key == LogicalKeyboardKey.guide) return LiveTvRemoteAction.toggleTransparentEpg;
      if (key == LogicalKeyboardKey.info) return LiveTvRemoteAction.toggleBottomInfo;
      if (key == LogicalKeyboardKey.contextMenu || key == LogicalKeyboardKey.f1) {
        return LiveTvRemoteAction.openQuickSettings;
      }
      if (key == LogicalKeyboardKey.mediaPlayPause) return LiveTvRemoteAction.pausePlay;
    } else {
      if (key == LogicalKeyboardKey.contextMenu) return LiveTvRemoteAction.openQuickSettings;
      if (key == LogicalKeyboardKey.find || key == LogicalKeyboardKey.keyF) return LiveTvRemoteAction.openSearch;
    }
    return null;
  }

  /// Assign [key] to [action] in [context], clearing any conflicting binding in the same context.
  Future<void> bindKey(LiveTvKeyContext context, LiveTvRemoteAction action, LogicalKeyboardKey key) async {
    final bindings = _mapFor(context);
    bindings.removeWhere((existingAction, existingId) => existingAction != action && existingId == key.keyId);
    bindings[action] = key.keyId;
    notifyListeners();
    await _persist();
  }

  Future<void> resetToDefaults() async {
    _loadDefaults();
    notifyListeners();
    await _store?.setRemoteBindingsJson(null);
  }

  Future<void> _persist() async {
    await _store?.setRemoteBindingsJson({
      'fullscreen': {for (final a in defaultFullscreenKeys.keys) a.name: _fullscreenBindings[a]},
      'guide': {for (final a in defaultGuideKeys.keys) a.name: _guideBindings[a]},
    });
  }

  static String formatKeyLabel(LogicalKeyboardKey? key) {
    if (key == null) return '—';
    if (key == LogicalKeyboardKey.arrowUp) return 'Up';
    if (key == LogicalKeyboardKey.arrowDown) return 'Down';
    if (key == LogicalKeyboardKey.arrowLeft) return 'Left';
    if (key == LogicalKeyboardKey.arrowRight) return 'Right';
    if (key == LogicalKeyboardKey.space) return 'Space';
    if (key == LogicalKeyboardKey.slash) return '/';
    if (key == LogicalKeyboardKey.audioVolumeMute) return 'Mute';
    if (key == LogicalKeyboardKey.contextMenu) return 'Menu';
    final label = key.keyLabel.trim();
    if (label.isNotEmpty) return label.toUpperCase();
    return key.debugName ?? 'Key';
  }
}
