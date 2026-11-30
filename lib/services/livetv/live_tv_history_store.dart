import 'package:shared_preferences/shared_preferences.dart';

/// Persists local Live TV guide preferences, last-watched channel, and recent channel history.
class LiveTvHistoryStore {
  static const _lastChannelKey = 'live_tv_guide_last_channel';
  static const _recentChannelsKey = 'live_tv_guide_recent_channels';
  static const _overlayOpacityKey = 'live_tv_guide_overlay_opacity';
  static const _autoPreviewKey = 'live_tv_guide_auto_preview';
  static const _enableBlurKey = 'live_tv_guide_enable_blur';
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

  Future<void> setOverlayOpacity(double value) => _prefs.setDouble(_overlayOpacityKey, value.clamp(0.45, 0.95));

  Future<void> setAutoPreviewOnFocus(bool enabled) => _prefs.setBool(_autoPreviewKey, enabled);

  Future<void> setEnableFrostedBlur(bool enabled) => _prefs.setBool(_enableBlurKey, enabled);
}
