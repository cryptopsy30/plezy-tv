import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../models/livetv_guide/live_tv_guide_models.dart';

/// Persists local Live TV guide preferences, last-watched channel, recent history,
/// custom groups, channel visibility/order, appearance, and key bindings.
class LiveTvHistoryStore {
  static const _lastChannelKey = 'live_tv_guide_last_channel';
  static const _recentChannelsKey = 'live_tv_guide_recent_channels';
  static const _overlayOpacityKey = 'live_tv_guide_overlay_opacity';
  static const _autoPreviewKey = 'live_tv_guide_auto_preview';
  static const _enableBlurKey = 'live_tv_guide_enable_blur';
  static const _defaultViewKey = 'live_tv_guide_default_view';
  static const _rowDensityKey = 'live_tv_guide_row_density';
  static const _accentPresetKey = 'live_tv_guide_accent_preset';
  static const _showChannelNumbersKey = 'live_tv_guide_show_channel_numbers';
  static const _showChannelLogosKey = 'live_tv_guide_show_channel_logos';
  static const _use24HourClockKey = 'live_tv_guide_use_24h_clock';
  static const _showClockOverlayKey = 'live_tv_guide_show_clock_overlay';
  static const _showStatsOverlayKey = 'live_tv_guide_show_stats_overlay';
  static const _customGroupsKey = 'live_tv_guide_custom_groups';
  static const _hiddenChannelsKey = 'live_tv_guide_hidden_channels';
  static const _channelOrderKey = 'live_tv_guide_channel_order';
  static const _channelSortOrderKey = 'live_tv_guide_channel_sort';
  static const _remoteBindingsKey = 'live_tv_guide_remote_bindings';
  static const _remindersKey = 'live_tv_guide_reminders';
  static const _timeshiftCacheMbKey = 'live_tv_guide_timeshift_cache_mb';
  static const int maxRecentChannels = 15;

  final SharedPreferences _prefs;

  LiveTvHistoryStore(this._prefs);

  static Future<LiveTvHistoryStore> load() async {
    final prefs = await SharedPreferences.getInstance();
    return LiveTvHistoryStore(prefs);
  }

  String? get lastChannelScopeKey {
    final value = _prefs.getString(_lastChannelKey);
    return value == null || value.isEmpty ? null : value;
  }

  List<String> get recentChannelScopeKeys =>
      List<String>.unmodifiable(_prefs.getStringList(_recentChannelsKey) ?? const <String>[]);

  double get overlayOpacity => (_prefs.getDouble(_overlayOpacityKey) ?? 0.78).clamp(0.45, 0.95);

  bool get autoPreviewOnFocus => _prefs.getBool(_autoPreviewKey) ?? false;

  bool get enableFrostedBlur => _prefs.getBool(_enableBlurKey) ?? false;

  LiveTvDefaultView get defaultView => LiveTvDefaultView.fromStorage(_prefs.getString(_defaultViewKey));

  LiveTvRowDensity get rowDensity => LiveTvRowDensity.fromStorage(_prefs.getString(_rowDensityKey));

  LiveTvAccentPreset get accentPreset => LiveTvAccentPreset.fromStorage(_prefs.getString(_accentPresetKey));

  bool get showChannelNumbers => _prefs.getBool(_showChannelNumbersKey) ?? true;

  bool get showChannelLogos => _prefs.getBool(_showChannelLogosKey) ?? true;

  /// Null means follow OS/MediaQuery 24-hour preference; true/false forces 24h or 12h.
  bool? get use24HourClock => _prefs.getBool(_use24HourClockKey);

  bool get showClockOverlay => _prefs.getBool(_showClockOverlayKey) ?? false;

  bool get showStatsOverlay => _prefs.getBool(_showStatsOverlayKey) ?? false;

  List<LiveTvCustomGroup> get customGroups {
    final raw = _prefs.getString(_customGroupsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded.map(LiveTvCustomGroup.fromJson).whereType<LiveTvCustomGroup>().toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Set<String> get hiddenChannelScopeKeys =>
      Set<String>.unmodifiable(_prefs.getStringList(_hiddenChannelsKey) ?? const <String>[]);

  List<String> get customChannelOrder =>
      List<String>.unmodifiable(_prefs.getStringList(_channelOrderKey) ?? const <String>[]);

  LiveTvChannelSortOrder get channelSortOrder =>
      LiveTvChannelSortOrder.fromStorage(_prefs.getString(_channelSortOrderKey));

  Map<String, dynamic>? get remoteBindingsJson {
    final raw = _prefs.getString(_remoteBindingsKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  List<LiveTvProgramReminder> get reminders {
    final raw = _prefs.getString(_remindersKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded.map(LiveTvProgramReminder.fromJson).whereType<LiveTvProgramReminder>().toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  /// User-configured local timeshift cache cap in MiB, or null to use the
  /// platform-safe default (conservative on Android TV / Firestick, generous on desktop).
  int? get timeshiftCacheMb {
    final value = _prefs.getInt(_timeshiftCacheMbKey);
    if (value == null || value <= 0) return null;
    return value.clamp(32, 512);
  }

  Future<void> recordChannelWatched(String channelScopeKey) async {
    if (channelScopeKey.isEmpty) return;
    await _prefs.setString(_lastChannelKey, channelScopeKey);
    final updated = <String>[
      channelScopeKey,
      ...recentChannelScopeKeys.where((existing) => existing != channelScopeKey),
    ];
    if (updated.length > maxRecentChannels) {
      updated.removeRange(maxRecentChannels, updated.length);
    }
    await _prefs.setStringList(_recentChannelsKey, updated);
  }

  Future<void> removeRecentChannel(String channelScopeKey) async {
    if (channelScopeKey.isEmpty) return;
    final current = recentChannelScopeKeys;
    if (!current.contains(channelScopeKey)) return;
    final updated = current.where((existing) => existing != channelScopeKey).toList(growable: false);
    await _prefs.setStringList(_recentChannelsKey, updated);
  }

  Future<void> setOverlayOpacity(double value) => _prefs.setDouble(_overlayOpacityKey, value.clamp(0.45, 0.95));

  Future<void> setAutoPreviewOnFocus(bool enabled) => _prefs.setBool(_autoPreviewKey, enabled);

  Future<void> setEnableFrostedBlur(bool enabled) => _prefs.setBool(_enableBlurKey, enabled);

  Future<void> setDefaultView(LiveTvDefaultView view) => _prefs.setString(_defaultViewKey, view.name);

  Future<void> setRowDensity(LiveTvRowDensity density) => _prefs.setString(_rowDensityKey, density.name);

  Future<void> setAccentPreset(LiveTvAccentPreset preset) => _prefs.setString(_accentPresetKey, preset.name);

  Future<void> setShowChannelNumbers(bool show) => _prefs.setBool(_showChannelNumbersKey, show);

  Future<void> setShowChannelLogos(bool show) => _prefs.setBool(_showChannelLogosKey, show);

  Future<void> setUse24HourClock(bool? use24h) async {
    if (use24h == null) {
      await _prefs.remove(_use24HourClockKey);
    } else {
      await _prefs.setBool(_use24HourClockKey, use24h);
    }
  }

  Future<void> setShowClockOverlay(bool show) => _prefs.setBool(_showClockOverlayKey, show);

  Future<void> setShowStatsOverlay(bool show) => _prefs.setBool(_showStatsOverlayKey, show);

  Future<void> setCustomGroups(List<LiveTvCustomGroup> groups) =>
      _prefs.setString(_customGroupsKey, jsonEncode(groups.map((g) => g.toJson()).toList(growable: false)));

  Future<void> setHiddenChannelScopeKeys(Iterable<String> keys) =>
      _prefs.setStringList(_hiddenChannelsKey, keys.toSet().toList(growable: false));

  Future<void> setCustomChannelOrder(List<String> keys) => _prefs.setStringList(_channelOrderKey, keys);

  Future<void> setChannelSortOrder(LiveTvChannelSortOrder order) => _prefs.setString(_channelSortOrderKey, order.name);

  Future<void> setRemoteBindingsJson(Map<String, dynamic>? bindings) async {
    if (bindings == null) {
      await _prefs.remove(_remoteBindingsKey);
    } else {
      await _prefs.setString(_remoteBindingsKey, jsonEncode(bindings));
    }
  }

  Future<void> setReminders(List<LiveTvProgramReminder> items) =>
      _prefs.setString(_remindersKey, jsonEncode(items.map((r) => r.toJson()).toList(growable: false)));

  Future<void> setTimeshiftCacheMb(int? mb) async {
    if (mb == null) {
      await _prefs.remove(_timeshiftCacheMbKey);
    } else {
      await _prefs.setInt(_timeshiftCacheMbKey, mb.clamp(32, 512));
    }
  }
}
