import 'package:flutter/foundation.dart';
import 'package:plezy/models/liveradio/live_radio_models.dart';

class FakeLiveRadioDiscoveryController extends ChangeNotifier implements LiveRadioDiscoveryController {
  FakeLiveRadioDiscoveryController({
    this.isAvailable = true,
    this.isDiscovering = false,
    this.activeBaseUrl = 'https://radio.example.com',
    this.activeTier = LiveRadioSourceTier.domainAutoDiscovery,
    this.authStatus = const RadioAuthStatus(
      service: 'radiodeck',
      role: 'listener',
      authenticated: true,
      plexAuthEnabled: true,
      timeshiftWindowSeconds: 1800,
    ),
    this.authHeaders = const {'Authorization': 'Bearer test-session'},
    this.customUrl,
    this.hasCustomToken = false,
    this.lastErrorCode,
  });

  @override
  bool isAvailable;
  @override
  bool isDiscovering;
  @override
  String? activeBaseUrl;
  @override
  LiveRadioSourceTier? activeTier;
  @override
  RadioAuthStatus? authStatus;
  @override
  Map<String, String> authHeaders;
  @override
  String? customUrl;
  @override
  bool hasCustomToken;
  @override
  String? lastErrorCode;

  int refreshCalls = 0;
  int clearCustomServerCalls = 0;
  final List<({String baseUrl, String? apiToken})> testAndSaveCalls = [];
  Object? nextTestAndSaveError;

  @override
  String? resolveAssetUrl(String? relativeOrAbsoluteUrl) {
    if (relativeOrAbsoluteUrl == null || relativeOrAbsoluteUrl.isEmpty) return null;
    if (relativeOrAbsoluteUrl.startsWith('http://') || relativeOrAbsoluteUrl.startsWith('https://')) {
      return relativeOrAbsoluteUrl;
    }
    final base = activeBaseUrl;
    if (base == null || base.isEmpty) return null;
    final cleanBase = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    final cleanPath = relativeOrAbsoluteUrl.startsWith('/') ? relativeOrAbsoluteUrl : '/$relativeOrAbsoluteUrl';
    return '$cleanBase$cleanPath';
  }

  @override
  Future<void> refresh() async {
    refreshCalls++;
    notifyListeners();
  }

  @override
  Future<RadioAuthStatus> testAndSaveCustomServer({required String baseUrl, String? apiToken}) async {
    testAndSaveCalls.add((baseUrl: baseUrl, apiToken: apiToken));
    if (nextTestAndSaveError != null) {
      final err = nextTestAndSaveError!;
      nextTestAndSaveError = null;
      lastErrorCode = 'connection_failed';
      notifyListeners();
      throw err;
    }
    final normalized = baseUrl.trim();
    customUrl = normalized;
    activeBaseUrl = normalized;
    activeTier = LiveRadioSourceTier.manualOverride;
    isAvailable = true;
    if (apiToken != null && apiToken.trim().isNotEmpty) {
      hasCustomToken = true;
      authHeaders = {'Authorization': 'Bearer ${apiToken.trim()}'};
    }
    lastErrorCode = null;
    const status = RadioAuthStatus(
      service: 'radiodeck',
      role: 'curator',
      authenticated: true,
      timeshiftWindowSeconds: 1800,
    );
    authStatus = status;
    notifyListeners();
    return status;
  }

  @override
  Future<void> clearCustomServer() async {
    clearCustomServerCalls++;
    customUrl = null;
    hasCustomToken = false;
    activeBaseUrl = 'https://radio.example.com';
    activeTier = LiveRadioSourceTier.domainAutoDiscovery;
    isAvailable = true;
    lastErrorCode = null;
    authStatus = const RadioAuthStatus(
      service: 'radiodeck',
      role: 'listener',
      authenticated: true,
      plexAuthEnabled: true,
      timeshiftWindowSeconds: 1800,
    );
    notifyListeners();
  }
}

class FakeLiveRadioPlaybackController extends ChangeNotifier implements LiveRadioPlaybackController {
  FakeLiveRadioPlaybackController({
    List<RadioStation>? stations,
    Set<String>? favoriteStationIds,
    List<String>? recentStationIds,
    this.isLoadingCatalog = false,
    this.catalogErrorCode,
    this.filterKind = LiveRadioFilterKind.all,
    this.selectedRegion,
    this.selectedTag,
    this.searchQuery = '',
    this.currentStation,
    this.lastPlayedStation,
    this.status = LiveRadioPlaybackStatus.idle,
    this.currentNowPlaying,
    List<RadioNowPlaying>? trackLog,
    this.bufferStatus,
    this.bufferedDuration = const Duration(minutes: 30),
    this.offsetFromLiveEdge = Duration.zero,
    double volume = 1.0,
    this.sleepTimerRemaining,
    this.sleepTimerPreset,
    this.playbackErrorCode,
  }) : _stations = stations ?? sampleStations(),
       _favoriteStationIds = favoriteStationIds ?? <String>{},
       _recentStationIds = recentStationIds ?? <String>[],
       _trackLog = trackLog ?? <RadioNowPlaying>[],
       _volumeNotifier = ValueNotifier<double>(volume);

  static List<RadioStation> sampleStations() => const [
    RadioStation(
      id: 'fip',
      slug: 'fip',
      name: 'FIP National',
      region: 'France',
      description: 'Eclectic music broadcast',
      tags: ['Jazz', 'Eclectic'],
      hlsUrl: '/api/v1/stations/fip/hls/index.m3u8',
      nowPlaying: RadioNowPlaying(
        id: 1,
        rawTitle: 'Miles Davis - So What',
        artist: 'Miles Davis',
        title: 'So What',
        observedAt: '2026-12-27T23:00:00Z',
      ),
    ),
    RadioStation(
      id: 'kexp',
      slug: 'kexp',
      name: 'KEXP 90.3 FM',
      region: 'United States',
      description: 'Seattle independent music',
      tags: ['Indie', 'Rock'],
      hlsUrl: '/api/v1/stations/kexp/hls/index.m3u8',
      nowPlaying: RadioNowPlaying(
        id: 2,
        rawTitle: 'Radiohead - Weird Fishes',
        artist: 'Radiohead',
        title: 'Weird Fishes',
        observedAt: '2026-12-27T23:05:00Z',
      ),
    ),
    RadioStation(
      id: 'ici-musique',
      slug: 'ici-musique',
      name: 'ICI Musique Montreal',
      region: 'Canada',
      description: 'Francophone music and culture',
      tags: ['Francophone', 'Jazz'],
      hlsUrl: '/api/v1/stations/ici-musique/hls/index.m3u8',
    ),
  ];

  List<RadioStation> _stations;
  final Set<String> _favoriteStationIds;
  final List<String> _recentStationIds;
  final List<RadioNowPlaying> _trackLog;
  final ValueNotifier<double> _volumeNotifier;

  @override
  bool isLoadingCatalog;

  @override
  String? catalogErrorCode;

  @override
  LiveRadioFilterKind filterKind;

  @override
  String? selectedRegion;

  @override
  String? selectedTag;

  @override
  String searchQuery;

  @override
  RadioStation? currentStation;

  @override
  RadioStation? lastPlayedStation;

  @override
  LiveRadioPlaybackStatus status;

  @override
  RadioNowPlaying? currentNowPlaying;

  @override
  RadioBufferStatus? bufferStatus;

  @override
  Duration bufferedDuration;

  @override
  Duration offsetFromLiveEdge;

  @override
  Duration? sleepTimerRemaining;

  @override
  Duration? sleepTimerPreset;

  @override
  String? playbackErrorCode;

  int loadCatalogCalls = 0;
  bool lastLoadForceRefresh = false;
  int jumpToLiveEdgeCalls = 0;
  int stopCalls = 0;
  int togglePlayPauseCalls = 0;
  final List<RadioStation> tunedStations = [];
  final List<Duration> seekRelativeCalls = [];
  final List<Duration> seekToOffsetCalls = [];
  final List<Duration?> sleepTimerCalls = [];

  @override
  List<RadioStation> get stations => List.unmodifiable(_stations);

  set stations(List<RadioStation> value) {
    _stations = List.of(value);
    notifyListeners();
  }

  @override
  List<RadioStation> get filteredStations {
    Iterable<RadioStation> items = _stations;
    switch (filterKind) {
      case LiveRadioFilterKind.all:
        break;
      case LiveRadioFilterKind.favorites:
        items = items.where((s) => _favoriteStationIds.contains(s.id));
      case LiveRadioFilterKind.recent:
        final byId = {for (final s in _stations) s.id: s};
        items = _recentStationIds.map((id) => byId[id]).whereType<RadioStation>();
      case LiveRadioFilterKind.region:
        if (selectedRegion != null && selectedRegion!.isNotEmpty) {
          items = items.where((s) => s.region == selectedRegion);
        }
      case LiveRadioFilterKind.tag:
        if (selectedTag != null && selectedTag!.isNotEmpty) {
          items = items.where((s) => s.tags.contains(selectedTag));
        }
    }
    final q = searchQuery.trim().toLowerCase();
    if (q.isNotEmpty) {
      items = items.where((s) {
        return s.name.toLowerCase().contains(q) ||
            s.region.toLowerCase().contains(q) ||
            s.tags.any((tag) => tag.toLowerCase().contains(q));
      });
    }
    return List.unmodifiable(items);
  }

  @override
  List<RadioRegionCount> get regions {
    final counts = <String, int>{};
    for (final s in _stations) {
      if (s.region.isNotEmpty) {
        counts[s.region] = (counts[s.region] ?? 0) + 1;
      }
    }
    return [for (final e in counts.entries) RadioRegionCount(region: e.key, stationCount: e.value)];
  }

  @override
  List<RadioTagCount> get tags {
    final counts = <String, int>{};
    for (final s in _stations) {
      for (final tag in s.tags) {
        if (tag.isNotEmpty) {
          counts[tag] = (counts[tag] ?? 0) + 1;
        }
      }
    }
    return [for (final e in counts.entries) RadioTagCount(tag: e.key, stationCount: e.value)];
  }

  @override
  Set<String> get favoriteStationIds => Set.unmodifiable(_favoriteStationIds);

  @override
  List<String> get recentStationIds => List.unmodifiable(_recentStationIds);

  @override
  bool get isPlaying => status == LiveRadioPlaybackStatus.playing;

  @override
  bool get hasActiveSession => currentStation != null && status != LiveRadioPlaybackStatus.idle;

  @override
  List<RadioNowPlaying> get trackLog => List.unmodifiable(_trackLog);

  void setTrackLog(List<RadioNowPlaying> entries) {
    _trackLog
      ..clear()
      ..addAll(entries);
    notifyListeners();
  }

  @override
  bool get isAtLiveEdge => offsetFromLiveEdge <= const Duration(seconds: 2);

  @override
  double get volume => _volumeNotifier.value;

  @override
  ValueListenable<double> get volumeListenable => _volumeNotifier;

  @override
  bool isFavorite(String stationId) => _favoriteStationIds.contains(stationId);

  @override
  Future<void> loadCatalog({bool forceRefresh = false}) async {
    loadCatalogCalls++;
    lastLoadForceRefresh = forceRefresh;
    notifyListeners();
  }

  @override
  void setFilter(LiveRadioFilterKind kind, {String? region, String? tag}) {
    filterKind = kind;
    selectedRegion = kind == LiveRadioFilterKind.region ? region : null;
    selectedTag = kind == LiveRadioFilterKind.tag ? tag : null;
    notifyListeners();
  }

  @override
  void setSearchQuery(String query) {
    searchQuery = query;
    notifyListeners();
  }

  @override
  Future<void> toggleFavorite(String stationId) async {
    if (!_favoriteStationIds.add(stationId)) {
      _favoriteStationIds.remove(stationId);
    }
    notifyListeners();
  }

  @override
  Future<void> tuneStation(RadioStation station) async {
    tunedStations.add(station);
    currentStation = station;
    lastPlayedStation = station;
    status = LiveRadioPlaybackStatus.playing;
    currentNowPlaying = station.nowPlaying;
    offsetFromLiveEdge = Duration.zero;
    _recentStationIds.remove(station.id);
    _recentStationIds.insert(0, station.id);
    if (station.nowPlaying != null) {
      _trackLog.insert(0, station.nowPlaying!);
    }
    notifyListeners();
  }

  @override
  Future<void> togglePlayPause() async {
    togglePlayPauseCalls++;
    if (status == LiveRadioPlaybackStatus.playing) {
      status = LiveRadioPlaybackStatus.paused;
    } else if (currentStation != null) {
      status = LiveRadioPlaybackStatus.playing;
    }
    notifyListeners();
  }

  @override
  Future<void> play() async {
    if (currentStation != null) {
      status = LiveRadioPlaybackStatus.playing;
      notifyListeners();
    }
  }

  @override
  Future<void> pause() async {
    if (currentStation != null) {
      status = LiveRadioPlaybackStatus.paused;
      notifyListeners();
    }
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    status = LiveRadioPlaybackStatus.idle;
    currentStation = null;
    offsetFromLiveEdge = Duration.zero;
    notifyListeners();
  }

  @override
  Future<void> seekRelative(Duration delta) async {
    seekRelativeCalls.add(delta);
    // Negative delta (-15s) increases offset from live edge; positive delta (+15s) moves closer to live edge.
    final nextMs = (offsetFromLiveEdge.inMilliseconds - delta.inMilliseconds).clamp(0, bufferedDuration.inMilliseconds);
    offsetFromLiveEdge = Duration(milliseconds: nextMs);
    notifyListeners();
  }

  @override
  Future<void> seekToOffsetFromLive(Duration offsetFromLive) async {
    seekToOffsetCalls.add(offsetFromLive);
    final clampedMs = offsetFromLive.inMilliseconds.clamp(0, bufferedDuration.inMilliseconds);
    offsetFromLiveEdge = Duration(milliseconds: clampedMs);
    notifyListeners();
  }

  @override
  Future<void> jumpToLiveEdge() async {
    jumpToLiveEdgeCalls++;
    offsetFromLiveEdge = Duration.zero;
    notifyListeners();
  }

  @override
  Future<void> setVolume(double volume) async {
    _volumeNotifier.value = volume.clamp(0.0, 1.0);
    notifyListeners();
  }

  @override
  void setSleepTimer(Duration? duration) {
    sleepTimerCalls.add(duration);
    sleepTimerPreset = duration;
    sleepTimerRemaining = duration;
    notifyListeners();
  }

  @override
  void dispose() {
    _volumeNotifier.dispose();
    super.dispose();
  }
}
