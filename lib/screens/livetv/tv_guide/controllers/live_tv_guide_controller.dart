import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../../media/ids.dart';
import '../../../../media/live_tv_support.dart';
import '../../../../models/livetv_channel.dart';
import '../../../../models/livetv_dvr.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../models/livetv_program.dart';
import '../../../../providers/multi_server_provider.dart';
import '../../../../services/device_performance.dart';
import '../../../../services/livetv/live_tv_history_store.dart';
import '../../../../utils/app_logger.dart';
import '../../../../utils/live_tv_matching.dart';
import '../../live_tv_server_iteration.dart';

typedef _FavoriteScope = ({String source, String storeKey, FavoriteChannelPersistenceMode mode});

/// Manages Live TV channels, EPG schedule windows, sidebar groups, favorites,
/// overlay state machine transitions, and two-step OK preview behavior.
class LiveTvGuideController extends ChangeNotifier {
  static const String allGroupId = 'all';
  static const String favoritesGroupId = 'favorites';
  static const String recentGroupId = 'recent';

  final LiveTvHistoryStore? _historyStore;

  LiveTvOverlayMode _mode = LiveTvOverlayMode.previewGuide;
  List<LiveTvChannel> _allChannels = const [];
  List<LiveTvProgram> _programs = const [];
  Map<String, List<LiveTvProgram>> _programsByChannelScope = const {};

  List<FavoriteChannel> _favoriteChannels = const [];
  Set<String> _favoriteKeys = const {};
  final Map<String, _FavoriteScope> _favoriteScopeByLiveServer = {};
  final Map<String, String> _liveServerKeyByChannel = {};
  final Map<String, String> _favoriteStoreBySource = {};

  String _selectedGroupId = allGroupId;
  bool _isLoadingChannels = true;
  bool _isLoadingPrograms = false;
  String? _loadError;

  late DateTime _gridStart;
  late DateTime _gridEnd;

  double _overlayOpacity = 0.78;
  bool _autoPreviewOnFocus = false;
  bool _enableFrostedBlur = false;

  DateTime? _lastBackInFullscreenAt;
  bool _disposed = false;

  LiveTvGuideController({LiveTvHistoryStore? historyStore}) : _historyStore = historyStore {
    _initTimeRange();
    if (historyStore != null) {
      _overlayOpacity = historyStore.overlayOpacity;
      _autoPreviewOnFocus = historyStore.autoPreviewOnFocus;
      _enableFrostedBlur = historyStore.enableFrostedBlur;
    }
  }

  LiveTvOverlayMode get mode => _mode;
  List<LiveTvChannel> get allChannels => _allChannels;
  List<LiveTvProgram> get programs => _programs;
  String get selectedGroupId => _selectedGroupId;
  bool get isLoadingChannels => _isLoadingChannels;
  bool get isLoadingPrograms => _isLoadingPrograms;
  String? get loadError => _loadError;
  DateTime get gridStart => _gridStart;
  DateTime get gridEnd => _gridEnd;
  double get overlayOpacity => _overlayOpacity;
  bool get autoPreviewOnFocus => _autoPreviewOnFocus;
  bool get enableFrostedBlur => _enableFrostedBlur && !DevicePerformance.isLowEndHardware;
  bool get rawBlurPreference => _enableFrostedBlur;

  /// Seed channels & programs directly for unit/widget tests.
  @visibleForTesting
  void seedForTest({
    required List<LiveTvChannel> channels,
    List<LiveTvProgram> programs = const [],
    List<FavoriteChannel> favorites = const [],
  }) {
    _allChannels = List<LiveTvChannel>.unmodifiable(channels);
    _programs = List<LiveTvProgram>.unmodifiable(programs);
    _programsByChannelScope = _indexPrograms(_programs, _allChannels);
    _favoriteChannels = List<FavoriteChannel>.unmodifiable(favorites);
    _favoriteKeys = favorites.map((f) => f.stableKey).toSet();
    _isLoadingChannels = false;
    _isLoadingPrograms = false;
    _loadError = null;
    notifyListeners();
  }

  void _initTimeRange() {
    final now = DateTime.now();
    var start = DateTime(now.year, now.month, now.day, now.hour);
    if (now.minute >= 30) start = start.add(const Duration(minutes: 30));
    _gridStart = start.subtract(const Duration(minutes: 30));
    _gridEnd = _gridStart.add(const Duration(hours: 6));
  }

  void setMode(LiveTvOverlayMode next) {
    if (_disposed || _mode == next) return;
    _mode = next;
    notifyListeners();
  }

  void enterPreviewGuide() => setMode(LiveTvOverlayMode.previewGuide);
  void enterFullscreen() => setMode(LiveTvOverlayMode.fullscreen);

  void toggleTransparentEpg() {
    setMode(
      _mode == LiveTvOverlayMode.transparentEpg ? LiveTvOverlayMode.fullscreen : LiveTvOverlayMode.transparentEpg,
    );
  }

  void openSideChannelList() => setMode(LiveTvOverlayMode.sideChannelList);

  void toggleBottomInfoBar() {
    setMode(_mode == LiveTvOverlayMode.bottomInfoBar ? LiveTvOverlayMode.fullscreen : LiveTvOverlayMode.bottomInfoBar);
  }

  void openQuickSettings() => setMode(LiveTvOverlayMode.quickSettings);

  /// Handle hardware/remote Back button cleanly without accidentally killing the app.
  ///
  /// Returns `true` when the Back press should exit the Live TV shell back to Plezy Home.
  bool handleBackPressed({DateTime? now}) {
    switch (_mode) {
      case LiveTvOverlayMode.quickSettings:
      case LiveTvOverlayMode.bottomInfoBar:
      case LiveTvOverlayMode.sideChannelList:
      case LiveTvOverlayMode.transparentEpg:
        _mode = LiveTvOverlayMode.fullscreen;
        notifyListeners();
        return false;
      case LiveTvOverlayMode.fullscreen:
        final current = now ?? DateTime.now();
        final prev = _lastBackInFullscreenAt;
        _lastBackInFullscreenAt = current;
        if (prev != null && current.difference(prev) <= const Duration(milliseconds: 1200)) {
          _lastBackInFullscreenAt = null;
          _mode = LiveTvOverlayMode.previewGuide;
        } else {
          _mode = LiveTvOverlayMode.transparentEpg;
        }
        notifyListeners();
        return false;
      case LiveTvOverlayMode.previewGuide:
        return true;
    }
  }

  /// Two-step OK policy in Preview TV Guide:
  /// - If [channel] is already playing in the preview box (or [autoPreviewOnFocus] is on),
  ///   returns `true` to expand straight to full-screen.
  /// - Otherwise returns `false` so caller tunes [channel] inside the preview box first.
  bool shouldExpandToFullscreenOnPreviewOk(LiveTvChannel channel, LiveTvChannel? currentlyPlaying) {
    if (_autoPreviewOnFocus) return true;
    if (currentlyPlaying == null) return false;
    return liveTvChannelScopeKey(channel) == liveTvChannelScopeKey(currentlyPlaying);
  }

  void selectGroup(String groupId) {
    if (_disposed || _selectedGroupId == groupId) return;
    _selectedGroupId = groupId;
    notifyListeners();
  }

  Future<void> setOverlayOpacity(double value) async {
    _overlayOpacity = value.clamp(0.45, 0.95);
    notifyListeners();
    await _historyStore?.setOverlayOpacity(_overlayOpacity);
  }

  Future<void> setAutoPreviewOnFocus(bool value) async {
    _autoPreviewOnFocus = value;
    notifyListeners();
    await _historyStore?.setAutoPreviewOnFocus(value);
  }

  Future<void> setEnableFrostedBlur(bool value) async {
    _enableFrostedBlur = value;
    notifyListeners();
    await _historyStore?.setEnableFrostedBlur(value);
  }

  /// Build sidebar groups dynamically from channels, favorites, recent history, and connected servers.
  List<LiveTvGuideGroup> buildGroups({
    required String allLabel,
    required String favoritesLabel,
    required String recentLabel,
    required List<String> recentScopeKeys,
  }) {
    final favoriteCount = _allChannels.where(isFavorite).length;
    final channelKeys = _allChannels.map(liveTvChannelScopeKey).toSet();
    final recentCount = recentScopeKeys.where(channelKeys.contains).length;

    final groups = <LiveTvGuideGroup>[
      LiveTvGuideGroup(
        id: allGroupId,
        label: allLabel,
        kind: LiveTvGuideGroupKind.all,
        channelCount: _allChannels.length,
      ),
      LiveTvGuideGroup(
        id: favoritesGroupId,
        label: favoritesLabel,
        kind: LiveTvGuideGroupKind.favorites,
        channelCount: favoriteCount,
      ),
      LiveTvGuideGroup(
        id: recentGroupId,
        label: recentLabel,
        kind: LiveTvGuideGroupKind.recent,
        channelCount: recentCount,
      ),
    ];

    // Add per-source/server groups when multiple Live TV servers or DVRs exist.
    final serverCounts = <String, ({String label, String? serverId, String? dvrKey, int count})>{};
    for (final ch in _allChannels) {
      final key = 'server:${ch.serverId ?? ''}:${ch.liveDvrKey ?? ''}';
      final label = liveTvNonEmpty(ch.liveTvSourceTitle) ?? liveTvNonEmpty(ch.serverName) ?? ch.serverId ?? '';
      if (label.isEmpty) continue;
      final existing = serverCounts[key];
      serverCounts[key] = (
        label: label,
        serverId: ch.serverId,
        dvrKey: ch.liveDvrKey,
        count: (existing?.count ?? 0) + 1,
      );
    }

    if (serverCounts.length > 1) {
      for (final entry in serverCounts.entries) {
        groups.add(
          LiveTvGuideGroup(
            id: entry.key,
            label: entry.value.label,
            kind: LiveTvGuideGroupKind.server,
            serverId: entry.value.serverId,
            dvrKey: entry.value.dvrKey,
            channelCount: entry.value.count,
          ),
        );
      }
    }

    return groups;
  }

  /// Channels filtered by the active [_selectedGroupId].
  List<LiveTvChannel> channelsForGroup(String groupId, {required List<String> recentScopeKeys}) {
    if (groupId == allGroupId) return _allChannels;
    if (groupId == favoritesGroupId) {
      return _allChannels.where(isFavorite).toList(growable: false);
    }
    if (groupId == recentGroupId) {
      final byKey = {for (final ch in _allChannels) liveTvChannelScopeKey(ch): ch};
      return [for (final scopeKey in recentScopeKeys) ?byKey[scopeKey]];
    }
    if (groupId.startsWith('server:')) {
      final parts = groupId.split(':');
      final serverId = parts.length > 1 ? parts[1] : '';
      final dvrKey = parts.length > 2 ? parts[2] : '';
      return _allChannels
          .where((ch) => (ch.serverId ?? '') == serverId && (ch.liveDvrKey ?? '') == dvrKey)
          .toList(growable: false);
    }
    return _allChannels;
  }

  /// Resolve the initial channel to preview upon entering Live TV (last watched or first channel).
  LiveTvChannel? resolveInitialPreviewChannel() {
    if (_allChannels.isEmpty) return null;
    final lastKey = _historyStore?.lastChannelScopeKey;
    if (lastKey != null) {
      for (final ch in _allChannels) {
        if (liveTvChannelScopeKey(ch) == lastKey) return ch;
      }
    }
    return _allChannels.first;
  }

  List<LiveTvChannel> resolveRecentChannels(List<String> recentScopeKeys) {
    final byKey = {for (final ch in _allChannels) liveTvChannelScopeKey(ch): ch};
    return [for (final scopeKey in recentScopeKeys) ?byKey[scopeKey]];
  }

  String _sourceForChannel(LiveTvChannel channel) {
    final liveServerKey = _liveServerKeyByChannel[liveTvChannelScopeKey(channel)];
    final scope = liveServerKey == null ? null : _favoriteScopeByLiveServer[liveServerKey];
    return channel.favoriteSource ?? scope?.source ?? '';
  }

  bool isFavorite(LiveTvChannel channel) {
    final key = favoriteChannelKey(_sourceForChannel(channel), channel.key);
    return _favoriteKeys.contains(key);
  }

  List<LiveTvProgram> programsForChannel(LiveTvChannel channel) {
    return _programsByChannelScope[liveTvChannelScopeKey(channel)] ?? const [];
  }

  LiveTvProgram? currentProgramFor(LiveTvChannel channel, {DateTime? at}) {
    final nowEpoch = (at ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    final list = programsForChannel(channel);
    for (final p in list) {
      final start = p.beginsAt;
      final end = p.endsAt;
      if (start != null && end != null && start <= nowEpoch && nowEpoch < end) {
        return p;
      }
    }
    return list.isNotEmpty ? list.first : null;
  }

  LiveTvProgram? nextProgramFor(LiveTvChannel channel, {DateTime? at}) {
    final nowEpoch = (at ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    for (final p in programsForChannel(channel)) {
      final start = p.beginsAt;
      if (start != null && start >= nowEpoch) {
        return p;
      }
    }
    return null;
  }

  Future<void> shiftTimeWindow(int hours, MultiServerProvider multiServer) async {
    _gridStart = _gridStart.add(Duration(hours: hours));
    _gridEnd = _gridStart.add(const Duration(hours: 6));
    notifyListeners();
    await loadPrograms(multiServer);
  }

  Future<void> jumpToNow(MultiServerProvider multiServer) async {
    _initTimeRange();
    notifyListeners();
    await loadPrograms(multiServer);
  }

  /// Fetch channels, favorites, and the current EPG schedule window across all Live TV servers.
  Future<void> loadAll(MultiServerProvider multiServer) async {
    await loadChannels(multiServer);
    if (_disposed) return;
    await Future.wait([loadFavorites(multiServer), loadPrograms(multiServer)]);
  }

  Future<void> loadChannels(MultiServerProvider multiServer) async {
    if (_disposed) return;
    _isLoadingChannels = true;
    _loadError = null;
    notifyListeners();

    final liveTvServers = multiServer.liveTvServers;
    if (liveTvServers.isEmpty) {
      _allChannels = const [];
      _isLoadingChannels = false;
      _loadError = 'noDvr';
      notifyListeners();
      return;
    }

    final channels = <LiveTvChannel>[];
    final seen = <String>{};
    final scopeByServer = <String, _FavoriteScope>{};
    final serverKeyByChannel = <String, String>{};
    final storeBySource = <String, String>{};

    await forEachLiveTvServer(
      multiServer,
      resolveClient: multiServer.getClientForServer,
      dedupeByServerId: false,
      body: (client, serverInfo) async {
        final liveTv = client.liveTv;
        final source = await liveTv.buildFavoriteChannelSource(lineup: serverInfo.lineup);
        final storeKey = liveTv.favoriteStoreKey;
        final liveServerKey = '${serverInfo.serverId}\u0000${serverInfo.dvrKey}';
        final sourceTitle = _sourceTitleForServerInfo(serverInfo);

        scopeByServer[liveServerKey] = (source: source, storeKey: storeKey, mode: liveTv.favoritePersistenceMode);
        storeBySource[source] = storeKey;

        final enabledKeys = _extractEnabledChannelKeys(serverInfo);
        final fetched = await liveTv.fetchChannels(lineup: serverInfo.lineup);
        for (final ch in fetched) {
          if (enabledKeys != null && !enabledKeys.contains(ch.key)) continue;
          final scoped = ch.copyWith(
            liveDvrKey: serverInfo.dvrKey,
            liveTvSourceTitle: sourceTitle,
            favoriteSource: source,
            favoriteStoreKey: storeKey,
          );
          final dedupKey = liveTvChannelScopeKey(scoped);
          if (seen.add(dedupKey)) {
            serverKeyByChannel[dedupKey] = liveServerKey;
            channels.add(scoped);
          }
        }
      },
      onError: (_, serverInfo, error, _) {
        appLogger.e('Live TV guide: failed to load channels from ${serverInfo.serverId}', error: error);
      },
    );

    if (_disposed) return;

    channels.sort((a, b) {
      final aNum = double.tryParse(a.number ?? '') ?? 999999;
      final bNum = double.tryParse(b.number ?? '') ?? 999999;
      return aNum.compareTo(bNum);
    });

    _allChannels = channels;
    _favoriteScopeByLiveServer
      ..clear()
      ..addAll(scopeByServer);
    _liveServerKeyByChannel
      ..clear()
      ..addAll(serverKeyByChannel);
    _favoriteStoreBySource
      ..clear()
      ..addAll(storeBySource);
    _isLoadingChannels = false;
    notifyListeners();
  }

  Future<void> loadFavorites(MultiServerProvider multiServer) async {
    if (_disposed) return;
    final merged = <FavoriteChannel>[];
    final seenStores = <String>{};
    final seenFavs = <String>{};

    await forEachLiveTvServer(
      multiServer,
      resolveClient: multiServer.getClientForServer,
      dedupeByServerId: false,
      body: (client, serverInfo) async {
        final storeKey = client.liveTv.favoriteStoreKey;
        if (!seenStores.add(storeKey)) return;
        final favs = await client.liveTv.fetchFavoriteChannels();
        for (final fav in favs) {
          _favoriteStoreBySource[fav.source] = storeKey;
          if (seenFavs.add(fav.stableKey)) merged.add(fav);
        }
      },
      onError: (_, serverInfo, error, _) {
        appLogger.w('Live TV guide: failed to load favorites from ${serverInfo.serverId}', error: error);
      },
    );

    if (_disposed) return;
    _favoriteChannels = merged;
    _favoriteKeys = merged.map((f) => f.stableKey).toSet();
    notifyListeners();
  }

  Future<void> toggleFavorite(LiveTvChannel channel, MultiServerProvider multiServer) async {
    if (_disposed) return;
    final source = _sourceForChannel(channel);
    final favKey = favoriteChannelKey(source, channel.key);
    final nextList = List<FavoriteChannel>.of(_favoriteChannels);

    if (_favoriteKeys.contains(favKey)) {
      nextList.removeWhere((f) => f.id == channel.key && f.source == source);
    } else {
      nextList.add(FavoriteChannel.fromLiveTvChannel(channel, source));
    }

    _favoriteChannels = nextList;
    _favoriteKeys = nextList.map((f) => f.stableKey).toSet();
    notifyListeners();

    final serverId = channel.serverId;
    if (serverId == null) return;
    final client = multiServer.getClientForServer(ServerId(serverId));
    if (client == null) return;

    try {
      final liveTv = client.liveTv;
      final toSave = liveTv.favoritePersistenceMode == FavoriteChannelPersistenceMode.serverSlice
          ? nextList.where((f) => f.source == source).toList()
          : nextList;
      await liveTv.setFavoriteChannels(toSave);
    } catch (e) {
      appLogger.w('Live TV guide: failed to persist favorites', error: e);
    }
  }

  Future<void> loadPrograms(MultiServerProvider multiServer) async {
    if (_disposed) return;
    _isLoadingPrograms = true;
    notifyListeners();

    final from = _gridStart.toUtc();
    final to = _gridEnd.toUtc();
    final fetched = <LiveTvProgram>[];

    await forEachLiveTvServer(
      multiServer,
      resolveClient: multiServer.getClientForServer,
      body: (client, _) async {
        final schedule = await client.liveTv.fetchSchedule(from: from, to: to);
        fetched.addAll(schedule);
      },
      onError: (_, serverInfo, error, _) {
        appLogger.w('Live TV guide: failed to load EPG from ${serverInfo.serverId}', error: error);
      },
    );

    if (_disposed) return;
    _programs = fetched;
    _programsByChannelScope = _indexPrograms(fetched, _allChannels);
    _isLoadingPrograms = false;
    notifyListeners();
  }

  Map<String, List<LiveTvProgram>> _indexPrograms(List<LiveTvProgram> programs, List<LiveTvChannel> channels) {
    final result = <String, List<LiveTvProgram>>{};
    for (final channel in channels) {
      final scopeKey = liveTvChannelScopeKey(channel);
      final matched = programs.where((p) => liveTvProgramMatchesChannel(p, channel)).toList()
        ..sort((a, b) => (a.beginsAt ?? 0).compareTo(b.beginsAt ?? 0));
      result[scopeKey] = matched;
    }
    return result;
  }

  Set<String>? _extractEnabledChannelKeys(LiveTvServerInfo serverInfo) {
    final matching = serverInfo.dvrs.where((dvr) => dvr.key == serverInfo.dvrKey).toList();
    final dvrs = matching.isNotEmpty ? matching : serverInfo.dvrs;
    final enabled = <String>{};
    var hasMappings = false;
    for (final LiveTvDvr dvr in dvrs) {
      if (dvr.channelMappings.isEmpty) continue;
      hasMappings = true;
      for (final m in dvr.channelMappings) {
        if (m.enabled == true && m.channelKey != null) enabled.add(m.channelKey!);
      }
    }
    return hasMappings ? enabled : null;
  }

  String? _sourceTitleForServerInfo(LiveTvServerInfo serverInfo) {
    for (final dvr in serverInfo.dvrs) {
      if (dvr.key == serverInfo.dvrKey) {
        return liveTvNonEmpty(dvr.lineupTitle) ?? liveTvNonEmpty(dvr.lineupURL) ?? liveTvNonEmpty(dvr.lineup);
      }
    }
    return liveTvNonEmpty(serverInfo.lineup);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
