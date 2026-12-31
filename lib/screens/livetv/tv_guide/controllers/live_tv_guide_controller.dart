import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../../../media/ids.dart';
import '../../../../media/live_tv_support.dart';
import '../../../../media/media_server_client.dart';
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

/// Manages Live TV channels, EPG schedule windows, smart genre & custom groups,
/// hidden channels, custom ordering, universal search, appearance preferences,
/// and overlay state machine transitions.
class LiveTvGuideController extends ChangeNotifier {
  static const String allGroupId = 'all';
  static const String favoritesGroupId = 'favorites';
  static const String recentGroupId = 'recent';

  final LiveTvHistoryStore? _historyStore;
  final DateTime Function() _now;

  LiveTvOverlayMode _mode = LiveTvOverlayMode.bottomInfoBar;
  LiveTvOverlayMode _returnMode = LiveTvOverlayMode.fullscreen;
  List<LiveTvChannel> _rawChannels = const [];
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
  bool _userShiftedTimeWindow = false;
  bool _isReloadingGuide = false;
  int _programsRequestSeq = 0;

  double _overlayOpacity = 0.78;
  bool _autoPreviewOnFocus = false;
  bool _enableFrostedBlur = false;
  LiveTvDefaultView _defaultView = LiveTvDefaultView.bottomInfoBar;
  LiveTvRowDensity _rowDensity = LiveTvRowDensity.normal;
  LiveTvAccentPreset _accentPreset = LiveTvAccentPreset.monochrome;
  bool _showChannelNumbers = true;
  bool _showChannelLogos = true;
  bool? _use24HourClock;
  bool _showClockOverlay = false;
  bool _showStatsOverlay = false;

  List<LiveTvCustomGroup> _customGroups = const [];
  Set<String> _hiddenChannelKeys = const {};
  List<String> _customChannelOrder = const [];
  LiveTvChannelSortOrder _channelSortOrder = LiveTvChannelSortOrder.custom;

  DateTime? _lastBackInFullscreenAt;
  bool _disposed = false;

  LiveTvGuideController({LiveTvHistoryStore? historyStore, DateTime Function()? now})
    : _historyStore = historyStore,
      _now = now ?? DateTime.now {
    _initTimeRange();
    if (historyStore != null) {
      _overlayOpacity = historyStore.overlayOpacity;
      _autoPreviewOnFocus = historyStore.autoPreviewOnFocus;
      _enableFrostedBlur = historyStore.enableFrostedBlur;
      _defaultView = historyStore.defaultView;
      _rowDensity = historyStore.rowDensity;
      _accentPreset = historyStore.accentPreset;
      _showChannelNumbers = historyStore.showChannelNumbers;
      _showChannelLogos = historyStore.showChannelLogos;
      _use24HourClock = historyStore.use24HourClock;
      _showClockOverlay = historyStore.showClockOverlay;
      _showStatsOverlay = historyStore.showStatsOverlay;
      _customGroups = List<LiveTvCustomGroup>.of(historyStore.customGroups);
      _hiddenChannelKeys = Set<String>.of(historyStore.hiddenChannelScopeKeys);
      _customChannelOrder = List<String>.of(historyStore.customChannelOrder);
      _channelSortOrder = historyStore.channelSortOrder;
    }
    _mode = _defaultView.toOverlayMode();
  }

  LiveTvOverlayMode get mode => _mode;

  /// Visible channels after applying custom ordering and hidden-channel filters.
  List<LiveTvChannel> get allChannels => _allChannels;

  /// Every loaded channel (including hidden channels) in custom order, for management UI.
  List<LiveTvChannel> get allChannelsIncludingHidden => _applyCustomOrder(_rawChannels);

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
  LiveTvDefaultView get defaultView => _defaultView;
  LiveTvRowDensity get rowDensity => _rowDensity;
  LiveTvAccentPreset get accentPreset => _accentPreset;
  Color get accentColor => _accentPreset.color;
  bool get showChannelNumbers => _showChannelNumbers;
  bool get showChannelLogos => _showChannelLogos;
  bool? get use24HourClock => _use24HourClock;
  bool get showClockOverlay => _showClockOverlay;
  bool get showStatsOverlay => _showStatsOverlay;
  LiveTvChannelSortOrder get channelSortOrder => _channelSortOrder;
  List<LiveTvCustomGroup> get customGroups => List<LiveTvCustomGroup>.unmodifiable(_customGroups);
  Set<String> get hiddenChannelScopeKeys => Set<String>.unmodifiable(_hiddenChannelKeys);

  /// Seed channels & programs directly for unit/widget tests.
  @visibleForTesting
  void seedForTest({
    required List<LiveTvChannel> channels,
    List<LiveTvProgram> programs = const [],
    List<FavoriteChannel> favorites = const [],
  }) {
    _rawChannels = List<LiveTvChannel>.unmodifiable(channels);
    _rebuildVisibleChannels();
    _programs = List<LiveTvProgram>.unmodifiable(programs);
    _programsByChannelScope = _indexPrograms(_programs, _rawChannels);
    _favoriteChannels = List<FavoriteChannel>.unmodifiable(favorites);
    _favoriteKeys = favorites.map((f) => f.stableKey).toSet();
    _isLoadingChannels = false;
    _isLoadingPrograms = false;
    _loadError = null;
    notifyListeners();
  }

  static DateTime _alignedGridStartFor(DateTime current) {
    var aligned = current.isUtc
        ? DateTime.utc(current.year, current.month, current.day, current.hour)
        : DateTime(current.year, current.month, current.day, current.hour);
    if (current.minute >= 30) aligned = aligned.add(const Duration(minutes: 30));
    return aligned.subtract(const Duration(minutes: 30));
  }

  void _initTimeRange({DateTime? now}) {
    _gridStart = _alignedGridStartFor(now ?? _now());
    _gridEnd = _gridStart.add(const Duration(hours: 6));
  }

  /// Advances [_gridStart] and [_gridEnd] to the current 30-minute aligned 6-hour
  /// EPG window when the existing window has gone stale (or when [force] is true).
  ///
  /// Preserves a user-shifted schedule window (`+6h` / `-6h` / future program jump)
  /// during background refreshes unless [force] is true.
  bool advanceTimeRangeIfStale({DateTime? now, bool force = false}) {
    final current = now ?? _now();
    final idealStart = _alignedGridStartFor(current);
    final idealEnd = idealStart.add(const Duration(hours: 6));

    if (force) {
      _userShiftedTimeWindow = false;
      final changed = _gridStart != idealStart || _gridEnd != idealEnd;
      _gridStart = idealStart;
      _gridEnd = idealEnd;
      return changed;
    }

    if (_userShiftedTimeWindow) return false;

    final isStale =
        idealStart.isAfter(_gridStart) ||
        current.isAfter(_gridStart.add(const Duration(minutes: 60))) ||
        current.isBefore(_gridStart) ||
        current.isAfter(_gridEnd);
    if (!isStale) return false;

    final changed = _gridStart != idealStart || _gridEnd != idealEnd;
    _gridStart = idealStart;
    _gridEnd = idealEnd;
    return changed;
  }

  void setMode(LiveTvOverlayMode next) {
    if (_disposed) return;
    if (next == LiveTvOverlayMode.fullscreen) {
      _returnMode = LiveTvOverlayMode.fullscreen;
    }
    if (_mode == next) return;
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

  void openQuickSettings() {
    if (_mode != LiveTvOverlayMode.quickSettings &&
        _mode != LiveTvOverlayMode.groupManager &&
        _mode != LiveTvOverlayMode.remoteSettings) {
      _returnMode = _mode;
    }
    setMode(LiveTvOverlayMode.quickSettings);
  }

  void openSearch() {
    if (_mode != LiveTvOverlayMode.search) {
      _returnMode = _mode;
    }
    setMode(LiveTvOverlayMode.search);
  }

  void openGroupManager() => setMode(LiveTvOverlayMode.groupManager);

  void openRemoteSettings() => setMode(LiveTvOverlayMode.remoteSettings);

  void openRecordings() {
    if (_mode != LiveTvOverlayMode.recordings) {
      _returnMode = _mode;
    }
    setMode(LiveTvOverlayMode.recordings);
  }

  void enterMultiview() => setMode(LiveTvOverlayMode.multiview);

  /// Handle hardware/remote Back button cleanly without accidentally killing the app.
  ///
  /// When [hasPlayingChannel] is `true`, pressing Back inside [LiveTvOverlayMode.previewGuide]
  /// dismisses the guide back to full-screen playback rather than exiting Live TV; explicit
  /// `Exit Live TV` toolbar actions remain available when the viewer wants to leave.
  ///
  /// Returns `true` when the Back press should exit the Live TV shell back to Plezy Home.
  bool handleBackPressed({DateTime? now, bool hasPlayingChannel = false}) {
    switch (_mode) {
      case LiveTvOverlayMode.groupManager:
      case LiveTvOverlayMode.remoteSettings:
        _mode = LiveTvOverlayMode.quickSettings;
        notifyListeners();
        return false;
      case LiveTvOverlayMode.search:
      case LiveTvOverlayMode.quickSettings:
      case LiveTvOverlayMode.recordings:
        _mode = !hasPlayingChannel && _returnMode == LiveTvOverlayMode.previewGuide
            ? LiveTvOverlayMode.previewGuide
            : LiveTvOverlayMode.fullscreen;
        if (_mode == LiveTvOverlayMode.fullscreen) {
          _returnMode = LiveTvOverlayMode.fullscreen;
        }
        notifyListeners();
        return false;
      case LiveTvOverlayMode.bottomInfoBar:
      case LiveTvOverlayMode.sideChannelList:
      case LiveTvOverlayMode.transparentEpg:
      case LiveTvOverlayMode.multiview:
        _mode = LiveTvOverlayMode.fullscreen;
        _returnMode = LiveTvOverlayMode.fullscreen;
        notifyListeners();
        return false;
      case LiveTvOverlayMode.fullscreen:
        final current = now ?? _now();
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
        if (hasPlayingChannel) {
          _mode = LiveTvOverlayMode.fullscreen;
          _returnMode = LiveTvOverlayMode.fullscreen;
          notifyListeners();
          return false;
        }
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

  Future<void> setDefaultView(LiveTvDefaultView view) async {
    _defaultView = view;
    notifyListeners();
    await _historyStore?.setDefaultView(view);
  }

  Future<void> setRowDensity(LiveTvRowDensity density) async {
    _rowDensity = density;
    notifyListeners();
    await _historyStore?.setRowDensity(density);
  }

  Future<void> setAccentPreset(LiveTvAccentPreset preset) async {
    _accentPreset = preset;
    notifyListeners();
    await _historyStore?.setAccentPreset(preset);
  }

  Future<void> setShowChannelNumbers(bool show) async {
    _showChannelNumbers = show;
    notifyListeners();
    await _historyStore?.setShowChannelNumbers(show);
  }

  Future<void> setShowChannelLogos(bool show) async {
    _showChannelLogos = show;
    notifyListeners();
    await _historyStore?.setShowChannelLogos(show);
  }

  Future<void> setUse24HourClock(bool? use24h) async {
    _use24HourClock = use24h;
    notifyListeners();
    await _historyStore?.setUse24HourClock(use24h);
  }

  Future<void> setShowClockOverlay(bool show) async {
    _showClockOverlay = show;
    notifyListeners();
    await _historyStore?.setShowClockOverlay(show);
  }

  Future<void> setShowStatsOverlay(bool show) async {
    _showStatsOverlay = show;
    notifyListeners();
    await _historyStore?.setShowStatsOverlay(show);
  }

  // --- Custom Local Groups, Channel Hiding & Reordering ---

  Future<LiveTvCustomGroup> createCustomGroup(String name) async {
    final trimmed = name.trim();
    final id = 'grp_${_now().microsecondsSinceEpoch}';
    final group = LiveTvCustomGroup(id: id, name: trimmed.isEmpty ? id : trimmed);
    _customGroups = [..._customGroups, group];
    notifyListeners();
    await _historyStore?.setCustomGroups(_customGroups);
    return group;
  }

  Future<void> renameCustomGroup(String groupId, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    _customGroups = [
      for (final g in _customGroups)
        if (g.id == groupId || g.groupId == groupId) g.copyWith(name: trimmed) else g,
    ];
    notifyListeners();
    await _historyStore?.setCustomGroups(_customGroups);
  }

  Future<void> deleteCustomGroup(String groupId) async {
    _customGroups = _customGroups.where((g) => g.id != groupId && g.groupId != groupId).toList(growable: false);
    if (_selectedGroupId == groupId || _selectedGroupId == 'custom:$groupId') {
      _selectedGroupId = allGroupId;
    }
    notifyListeners();
    await _historyStore?.setCustomGroups(_customGroups);
  }

  Future<void> toggleChannelInCustomGroup(String groupId, LiveTvChannel channel) async {
    final scopeKey = liveTvChannelScopeKey(channel);
    _customGroups = [
      for (final g in _customGroups)
        if (g.id == groupId || g.groupId == groupId)
          g.copyWith(
            channelScopeKeys: g.channelScopeKeys.contains(scopeKey)
                ? g.channelScopeKeys.where((k) => k != scopeKey).toList(growable: false)
                : [...g.channelScopeKeys, scopeKey],
          )
        else
          g,
    ];
    notifyListeners();
    await _historyStore?.setCustomGroups(_customGroups);
  }

  Future<void> moveCustomGroup(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _customGroups.length || newIndex < 0 || newIndex >= _customGroups.length) {
      return;
    }
    final next = List<LiveTvCustomGroup>.of(_customGroups);
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    _customGroups = next;
    notifyListeners();
    await _historyStore?.setCustomGroups(_customGroups);
  }

  bool isChannelHidden(LiveTvChannel channel) => _hiddenChannelKeys.contains(liveTvChannelScopeKey(channel));

  Future<void> toggleChannelHidden(LiveTvChannel channel) async {
    final scopeKey = liveTvChannelScopeKey(channel);
    final next = Set<String>.of(_hiddenChannelKeys);
    if (!next.remove(scopeKey)) {
      next.add(scopeKey);
    }
    _hiddenChannelKeys = next;
    _rebuildVisibleChannels();
    notifyListeners();
    await _historyStore?.setHiddenChannelScopeKeys(_hiddenChannelKeys);
  }

  Future<void> setChannelSortOrder(LiveTvChannelSortOrder order) async {
    if (_channelSortOrder == order) return;
    _channelSortOrder = order;
    notifyListeners();
    await _historyStore?.setChannelSortOrder(order);
  }

  Future<void> cycleChannelSortOrder([int delta = 1]) => setChannelSortOrder(_channelSortOrder.step(delta));

  Future<void> moveChannel(int oldIndex, int newIndex) async {
    final ordered = allChannelsIncludingHidden;
    if (oldIndex < 0 || oldIndex >= ordered.length || newIndex < 0 || newIndex >= ordered.length) return;
    final keys = ordered.map(liveTvChannelScopeKey).toList();
    final moved = keys.removeAt(oldIndex);
    keys.insert(newIndex, moved);
    _customChannelOrder = keys;
    // Switch back to Custom Order when the user manually reorders channels so
    // their edits take effect immediately rather than being masked by another sort.
    final switchedSort = _channelSortOrder != LiveTvChannelSortOrder.custom;
    if (switchedSort) {
      _channelSortOrder = LiveTvChannelSortOrder.custom;
    }
    _rebuildVisibleChannels();
    notifyListeners();
    await _historyStore?.setCustomChannelOrder(_customChannelOrder);
    if (switchedSort) {
      await _historyStore?.setChannelSortOrder(_channelSortOrder);
    }
  }

  Future<void> resetChannelOrder() async {
    _customChannelOrder = const [];
    _rebuildVisibleChannels();
    notifyListeners();
    await _historyStore?.setCustomChannelOrder(_customChannelOrder);
  }

  List<LiveTvChannel> _applyCustomOrder(List<LiveTvChannel> source) {
    if (_customChannelOrder.isEmpty) return source;
    final rank = <String, int>{};
    for (var i = 0; i < _customChannelOrder.length; i++) {
      rank[_customChannelOrder[i]] = i;
    }
    final sorted = List<LiveTvChannel>.of(source);
    sorted.sort((a, b) {
      final aRank = rank[liveTvChannelScopeKey(a)];
      final bRank = rank[liveTvChannelScopeKey(b)];
      if (aRank != null && bRank != null) return aRank.compareTo(bRank);
      if (aRank != null) return -1;
      if (bRank != null) return 1;
      return 0;
    });
    return sorted;
  }

  void _rebuildVisibleChannels() {
    final ordered = _applyCustomOrder(_rawChannels);
    _allChannels = ordered
        .where((ch) => !_hiddenChannelKeys.contains(liveTvChannelScopeKey(ch)))
        .toList(growable: false);
  }

  /// Build sidebar groups dynamically from channels, favorites, recents, smart EPG genres,
  /// user-created custom groups, and connected servers.
  List<LiveTvGuideGroup> buildGroups({
    required String allLabel,
    required String favoritesLabel,
    required String recentLabel,
    required List<String> recentScopeKeys,
    Map<LiveTvSmartGenre, String> smartGenreLabels = const {},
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

    // User-created custom local groups appear prominently right after Recent.
    for (final custom in _customGroups) {
      final count = custom.channelScopeKeys.where(channelKeys.contains).length;
      groups.add(
        LiveTvGuideGroup(
          id: custom.groupId,
          label: custom.name,
          kind: LiveTvGuideGroupKind.custom,
          channelCount: count,
        ),
      );
    }

    // Dynamic smart EPG genre groups inferred from currently airing programs.
    final now = _now();
    for (final genre in LiveTvSmartGenre.values) {
      final count = _channelsMatchingSmartGenre(genre, at: now).length;
      if (count == 0) continue;
      groups.add(
        LiveTvGuideGroup(
          id: genre.groupId,
          label: smartGenreLabels[genre] ?? genre.name,
          kind: LiveTvGuideGroupKind.genre,
          smartGenre: genre,
          channelCount: count,
        ),
      );
    }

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

  List<LiveTvChannel> _channelsMatchingSmartGenre(LiveTvSmartGenre genre, {DateTime? at}) {
    final matched = <LiveTvChannel>[];
    for (final ch in _allChannels) {
      final current = currentProgramFor(ch, at: at);
      if (current != null && genre.matchesProgram(current)) {
        matched.add(ch);
      }
    }
    return matched;
  }

  static int _compareChannelNumbers(LiveTvChannel a, LiveTvChannel b) {
    final aRaw = a.number?.trim() ?? '';
    final bRaw = b.number?.trim() ?? '';
    final aNum = double.tryParse(aRaw);
    final bNum = double.tryParse(bRaw);
    if (aNum != null && bNum != null) {
      final cmp = aNum.compareTo(bNum);
      if (cmp != 0) return cmp;
    } else if (aNum != null) {
      return -1;
    } else if (bNum != null) {
      return 1;
    }
    if (aRaw.isNotEmpty && bRaw.isNotEmpty) {
      final cmp = aRaw.compareTo(bRaw);
      if (cmp != 0) return cmp;
    }
    return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
  }

  List<LiveTvChannel> _applyChannelSort(List<LiveTvChannel> channels, {required List<String> recentScopeKeys}) {
    if (channels.length <= 1 || _channelSortOrder == LiveTvChannelSortOrder.custom) {
      return channels;
    }
    final sorted = List<LiveTvChannel>.of(channels);
    switch (_channelSortOrder) {
      case LiveTvChannelSortOrder.custom:
        return channels;
      case LiveTvChannelSortOrder.number:
        sorted.sort(_compareChannelNumbers);
      case LiveTvChannelSortOrder.nameAsc:
        sorted.sort((a, b) {
          final cmp = a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
          return cmp != 0 ? cmp : _compareChannelNumbers(a, b);
        });
      case LiveTvChannelSortOrder.nameDesc:
        sorted.sort((a, b) {
          final cmp = b.displayName.toLowerCase().compareTo(a.displayName.toLowerCase());
          return cmp != 0 ? cmp : _compareChannelNumbers(a, b);
        });
      case LiveTvChannelSortOrder.recent:
        if (recentScopeKeys.isEmpty) return channels;
        final recentRank = <String, int>{};
        for (var i = 0; i < recentScopeKeys.length; i++) {
          recentRank.putIfAbsent(recentScopeKeys[i], () => i);
        }
        // Track base positions explicitly so unwatched channels preserve their
        // existing custom/numeric order beneath recently watched channels.
        final baseIndex = <String, int>{};
        for (var i = 0; i < sorted.length; i++) {
          baseIndex.putIfAbsent(liveTvChannelScopeKey(sorted[i]), () => i);
        }
        sorted.sort((a, b) {
          final aKey = liveTvChannelScopeKey(a);
          final bKey = liveTvChannelScopeKey(b);
          final aRank = recentRank[aKey];
          final bRank = recentRank[bKey];
          if (aRank != null && bRank != null) return aRank.compareTo(bRank);
          if (aRank != null) return -1;
          if (bRank != null) return 1;
          return (baseIndex[aKey] ?? 0).compareTo(baseIndex[bKey] ?? 0);
        });
    }
    return List<LiveTvChannel>.unmodifiable(sorted);
  }

  /// Channels filtered by [groupId] and ordered by the active [channelSortOrder].
  ///
  /// The dedicated [recentGroupId] group always preserves most-recently-watched order.
  List<LiveTvChannel> channelsForGroup(String groupId, {required List<String> recentScopeKeys}) {
    if (groupId == recentGroupId) {
      final byKey = {for (final ch in _allChannels) liveTvChannelScopeKey(ch): ch};
      return [for (final scopeKey in recentScopeKeys) ?byKey[scopeKey]];
    }
    final List<LiveTvChannel> filtered;
    if (groupId == allGroupId) {
      filtered = _allChannels;
    } else if (groupId == favoritesGroupId) {
      filtered = _allChannels.where(isFavorite).toList(growable: false);
    } else if (groupId.startsWith('custom:')) {
      final id = groupId.substring('custom:'.length);
      final group = _customGroups.where((g) => g.id == id).firstOrNull;
      if (group == null) return const [];
      final allowed = group.channelScopeKeys.toSet();
      filtered = _allChannels.where((ch) => allowed.contains(liveTvChannelScopeKey(ch))).toList(growable: false);
    } else if (groupId.startsWith('genre:')) {
      final name = groupId.substring('genre:'.length);
      final genre = LiveTvSmartGenre.values.where((g) => g.name == name).firstOrNull;
      if (genre == null) return const [];
      filtered = _channelsMatchingSmartGenre(genre);
    } else if (groupId.startsWith('server:')) {
      final parts = groupId.split(':');
      final serverId = parts.length > 1 ? parts[1] : '';
      final dvrKey = parts.length > 2 ? parts[2] : '';
      filtered = _allChannels
          .where((ch) => (ch.serverId ?? '') == serverId && (ch.liveDvrKey ?? '') == dvrKey)
          .toList(growable: false);
    } else {
      filtered = _allChannels;
    }
    return _applyChannelSort(filtered, recentScopeKeys: recentScopeKeys);
  }

  /// Universal search across channel numbers, names, and airing/upcoming EPG programs.
  List<LiveTvSearchHit> searchGuide(String query, {DateTime? now}) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) return const [];

    final currentTime = now ?? _now();
    final currentEpoch = currentTime.millisecondsSinceEpoch ~/ 1000;
    final results = <LiveTvSearchHit>[];
    final seenChannels = <String>{};

    // 1. Direct channel name/number matches first (instant tune).
    for (final ch in _allChannels) {
      final matchesNumber = (ch.number ?? '').toLowerCase().contains(trimmed);
      final matchesName =
          ch.displayName.toLowerCase().contains(trimmed) || (ch.callSign ?? '').toLowerCase().contains(trimmed);
      if (matchesNumber || matchesName) {
        seenChannels.add(liveTvChannelScopeKey(ch));
        results.add(
          LiveTvSearchHit(
            channel: ch,
            program: currentProgramFor(ch, at: currentTime),
            isLiveMatch: true,
          ),
        );
      }
    }

    // 2. Program title, series title, genre, and summary matches across the EPG window.
    for (final ch in _allChannels) {
      final scopeKey = liveTvChannelScopeKey(ch);
      for (final program in programsForChannel(ch)) {
        final end = program.endsAt;
        if (end != null && end <= currentEpoch) continue;
        final haystack = '${program.displayTitle} ${program.summary ?? ''} ${program.genres.join(' ')}'.toLowerCase();
        if (!haystack.contains(trimmed)) continue;

        final start = program.beginsAt;
        final isLive = start != null && end != null && start <= currentEpoch && currentEpoch < end;
        if (isLive && seenChannels.contains(scopeKey)) continue;
        results.add(LiveTvSearchHit(channel: ch, program: program, isLiveMatch: isLive));
        if (results.length >= 60) return results;
      }
    }

    return results;
  }

  /// Resolve the initial channel to preview/tune upon entering Live TV
  /// (last watched channel, most recent available channel, or first channel).
  LiveTvChannel? resolveInitialPreviewChannel() {
    if (_allChannels.isEmpty) return null;
    final store = _historyStore;
    if (store != null) {
      final byKey = {for (final ch in _allChannels) liveTvChannelScopeKey(ch): ch};
      final lastKey = store.lastChannelScopeKey;
      if (lastKey != null) {
        final match = byKey[lastKey];
        if (match != null) return match;
      }
      for (final recentKey in store.recentChannelScopeKeys) {
        final match = byKey[recentKey];
        if (match != null) return match;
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
    final nowEpoch = (at ?? _now()).millisecondsSinceEpoch ~/ 1000;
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
    final nowEpoch = (at ?? _now()).millisecondsSinceEpoch ~/ 1000;
    for (final p in programsForChannel(channel)) {
      final start = p.beginsAt;
      if (start != null && start >= nowEpoch) {
        return p;
      }
    }
    return null;
  }

  Future<void> shiftTimeWindow(int hours, MultiServerProvider multiServer) async {
    _userShiftedTimeWindow = true;
    _gridStart = _gridStart.add(Duration(hours: hours));
    _gridEnd = _gridStart.add(const Duration(hours: 6));
    notifyListeners();
    await loadPrograms(multiServer);
  }

  Future<void> jumpToProgramTime(DateTime startTime, MultiServerProvider multiServer) async {
    _userShiftedTimeWindow = true;
    final aligned = startTime.isUtc
        ? DateTime.utc(startTime.year, startTime.month, startTime.day, startTime.hour)
        : DateTime(startTime.year, startTime.month, startTime.day, startTime.hour);
    _gridStart = aligned.subtract(const Duration(minutes: 30));
    _gridEnd = _gridStart.add(const Duration(hours: 6));
    _mode = LiveTvOverlayMode.previewGuide;
    notifyListeners();
    await loadPrograms(multiServer);
  }

  Future<void> jumpToNow(MultiServerProvider multiServer) async {
    _userShiftedTimeWindow = false;
    _initTimeRange();
    notifyListeners();
    await loadPrograms(multiServer);
  }

  /// Advance the EPG schedule window if stale and re-fetch programs across all Live TV servers.
  Future<void> refreshSchedule(MultiServerProvider multiServer, {DateTime? now, bool forceWindowReset = false}) async {
    if (_disposed) return;
    if (advanceTimeRangeIfStale(now: now, force: forceWindowReset)) {
      notifyListeners();
    }
    await loadPrograms(multiServer);
  }

  /// Reset the schedule window to now, trigger a best-effort server DVR guide
  /// refresh on every DVR with a non-empty key, and reload channels, favorites,
  /// and EPG programs.
  Future<void> reloadGuide(MultiServerProvider multiServer, {DateTime? now}) async {
    if (_disposed || _isReloadingGuide) return;
    _isReloadingGuide = true;
    try {
      _userShiftedTimeWindow = false;
      if (advanceTimeRangeIfStale(now: now, force: true)) {
        notifyListeners();
      }

      final seenDvrs = <String>{};
      await forEachLiveTvServer(
        multiServer,
        resolveClient: multiServer.getClientForServer,
        dedupeByServerId: false,
        body: (client, serverInfo) async {
          final dvrKey = serverInfo.dvrKey.trim();
          if (dvrKey.isEmpty) return;
          if (!seenDvrs.add('${serverInfo.serverId}\u0000$dvrKey')) return;
          final dvr = client.liveTvDvr;
          if (dvr == null) return;
          await dvr.reloadGuide(dvrKey);
        },
        onError: (_, serverInfo, error, stackTrace) {
          appLogger.w(
            'Live TV guide: server reloadGuide failed for DVR ${serverInfo.dvrKey} on ${serverInfo.serverId}',
            error: error,
            stackTrace: stackTrace,
          );
        },
      );

      if (_disposed) return;
      await loadAll(multiServer, now: now);
    } finally {
      _isReloadingGuide = false;
    }
  }

  /// Fetch channels, favorites, and the current EPG schedule window across all Live TV servers.
  Future<void> loadAll(MultiServerProvider multiServer, {DateTime? now}) async {
    await loadChannels(multiServer);
    if (_disposed) return;
    var shouldNotify = false;
    if (_allChannels.isEmpty && _mode != LiveTvOverlayMode.previewGuide) {
      // Fall back to Preview Guide when no channels are available so Exit/Reload stay accessible.
      _mode = LiveTvOverlayMode.previewGuide;
      shouldNotify = true;
    }
    if (advanceTimeRangeIfStale(now: now, force: false)) {
      shouldNotify = true;
    }
    if (shouldNotify) {
      notifyListeners();
    }
    await Future.wait([loadFavorites(multiServer), loadPrograms(multiServer)]);
  }

  Future<void> loadChannels(MultiServerProvider multiServer) async {
    if (_disposed) return;
    _isLoadingChannels = true;
    _loadError = null;
    notifyListeners();

    final liveTvServers = multiServer.liveTvServers;
    if (liveTvServers.isEmpty) {
      _rawChannels = const [];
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

    _rawChannels = channels;
    _rebuildVisibleChannels();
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
    // Track request generations so an older, slower EPG fetch never overwrites
    // a newer window shift or reload response when completing out of order.
    final requestSeq = ++_programsRequestSeq;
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

    if (_disposed || requestSeq != _programsRequestSeq) return;
    _programs = fetched;
    _programsByChannelScope = _indexPrograms(fetched, _rawChannels);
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
