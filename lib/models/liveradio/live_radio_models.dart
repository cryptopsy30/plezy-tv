import 'package:flutter/foundation.dart';

/// How Plezy resolved the active RadioDeck backend endpoint.
enum LiveRadioSourceTier { manualOverride, domainAutoDiscovery, buildDefault }

/// Coarse playback lifecycle state of the Live Radio audio session.
enum LiveRadioPlaybackStatus { idle, loading, playing, paused, error }

/// Primary filter slice applied to the RadioDeck Station Catalog.
enum LiveRadioFilterKind { all, favorites, recent, region, tag }

/// Live broadcast metadata entry reported by an active RadioDeck Stream.
@immutable
class RadioNowPlaying {
  final int id;
  final String rawTitle;
  final String artist;
  final String title;
  final String observedAt;

  const RadioNowPlaying({
    required this.id,
    required this.rawTitle,
    this.artist = '',
    this.title = '',
    this.observedAt = '',
  });

  String get displayTitle {
    if (artist.isNotEmpty && title.isNotEmpty) return '$artist — $title';
    if (title.isNotEmpty) return title;
    return rawTitle;
  }

  factory RadioNowPlaying.fromJson(Map<String, dynamic> json) {
    return RadioNowPlaying(
      id: (json['id'] as num?)?.toInt() ?? 0,
      rawTitle: json['rawTitle'] as String? ?? '',
      artist: json['artist'] as String? ?? '',
      title: json['title'] as String? ?? '',
      observedAt: json['observedAt'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'rawTitle': rawTitle,
    'artist': artist,
    'title': title,
    'observedAt': observedAt,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RadioNowPlaying &&
          id == other.id &&
          rawTitle == other.rawTitle &&
          artist == other.artist &&
          title == other.title &&
          observedAt == other.observedAt;

  @override
  int get hashCode => Object.hash(id, rawTitle, artist, title, observedAt);
}

/// Playable audio Stream metadata attached to a RadioDeck Station.
@immutable
class RadioStreamInfo {
  final String id;
  final String address;
  final int priority;
  final String format;
  final String codec;
  final int bitrateKbps;
  final String healthState;
  final String lastCheckedAt;
  final String lastError;

  const RadioStreamInfo({
    required this.id,
    required this.address,
    this.priority = 0,
    this.format = '',
    this.codec = '',
    this.bitrateKbps = 0,
    this.healthState = 'unknown',
    this.lastCheckedAt = '',
    this.lastError = '',
  });

  factory RadioStreamInfo.fromJson(Map<String, dynamic> json) {
    return RadioStreamInfo(
      id: json['id'] as String? ?? '',
      address: json['address'] as String? ?? '',
      priority: (json['priority'] as num?)?.toInt() ?? 0,
      format: json['format'] as String? ?? '',
      codec: json['codec'] as String? ?? '',
      bitrateKbps: (json['bitrateKbps'] as num?)?.toInt() ?? 0,
      healthState: json['healthState'] as String? ?? 'unknown',
      lastCheckedAt: json['lastCheckedAt'] as String? ?? '',
      lastError: json['lastError'] as String? ?? '',
    );
  }
}

/// A curated radio Station in the RadioDeck Catalog.
@immutable
class RadioStation {
  final String id;
  final String slug;
  final String name;
  final String region;
  final String description;
  final String homepageUrl;
  final String? logoUrl;
  final List<String> tags;
  final int sortOrder;
  final String hlsUrl;
  final List<RadioStreamInfo> streams;
  final RadioNowPlaying? nowPlaying;

  const RadioStation({
    required this.id,
    required this.slug,
    required this.name,
    this.region = '',
    this.description = '',
    this.homepageUrl = '',
    this.logoUrl,
    this.tags = const [],
    this.sortOrder = 0,
    required this.hlsUrl,
    this.streams = const [],
    this.nowPlaying,
  });

  RadioStation copyWith({
    String? id,
    String? slug,
    String? name,
    String? region,
    String? description,
    String? homepageUrl,
    String? logoUrl,
    List<String>? tags,
    int? sortOrder,
    String? hlsUrl,
    List<RadioStreamInfo>? streams,
    RadioNowPlaying? nowPlaying,
    bool clearNowPlaying = false,
  }) {
    return RadioStation(
      id: id ?? this.id,
      slug: slug ?? this.slug,
      name: name ?? this.name,
      region: region ?? this.region,
      description: description ?? this.description,
      homepageUrl: homepageUrl ?? this.homepageUrl,
      logoUrl: logoUrl ?? this.logoUrl,
      tags: tags ?? this.tags,
      sortOrder: sortOrder ?? this.sortOrder,
      hlsUrl: hlsUrl ?? this.hlsUrl,
      streams: streams ?? this.streams,
      nowPlaying: clearNowPlaying ? null : (nowPlaying ?? this.nowPlaying),
    );
  }

  factory RadioStation.fromJson(Map<String, dynamic> json) {
    final rawTags = json['tags'];
    final rawStreams = json['streams'];
    final rawNowPlaying = json['nowPlaying'];
    final id = json['id'] as String? ?? '';
    return RadioStation(
      id: id,
      slug: json['slug'] as String? ?? id,
      name: json['name'] as String? ?? '',
      region: json['region'] as String? ?? '',
      description: json['description'] as String? ?? '',
      homepageUrl: json['homepageUrl'] as String? ?? '',
      logoUrl: json['logoUrl'] as String?,
      tags: rawTags is List ? List<String>.unmodifiable(rawTags.whereType<String>()) : const [],
      sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
      hlsUrl: json['hlsUrl'] as String? ?? '/api/v1/stations/$id/hls/index.m3u8',
      streams: rawStreams is List
          ? List<RadioStreamInfo>.unmodifiable(
              rawStreams.whereType<Map<String, dynamic>>().map(RadioStreamInfo.fromJson),
            )
          : const [],
      nowPlaying: rawNowPlaying is Map<String, dynamic> ? RadioNowPlaying.fromJson(rawNowPlaying) : null,
    );
  }
}

/// Rolling HLS Timeshift Buffer availability reported for a Station.
@immutable
class RadioBufferStatus {
  final bool active;
  final int windowSeconds;
  final double bufferedSeconds;
  final String? startedAt;
  final String activeStreamId;

  const RadioBufferStatus({
    required this.active,
    required this.windowSeconds,
    required this.bufferedSeconds,
    this.startedAt,
    this.activeStreamId = '',
  });

  factory RadioBufferStatus.fromJson(Map<String, dynamic> json) {
    return RadioBufferStatus(
      active: json['active'] as bool? ?? false,
      windowSeconds: (json['windowSeconds'] as num?)?.toInt() ?? 1800,
      bufferedSeconds: (json['bufferedSeconds'] as num?)?.toDouble() ?? 0.0,
      startedAt: json['startedAt'] as String?,
      activeStreamId: json['activeStreamId'] as String? ?? '',
    );
  }
}

/// Distinct Region count entry from RadioDeck `/api/v1/regions`.
@immutable
class RadioRegionCount {
  final String region;
  final int stationCount;

  const RadioRegionCount({required this.region, required this.stationCount});

  factory RadioRegionCount.fromJson(Map<String, dynamic> json) {
    return RadioRegionCount(
      region: json['region'] as String? ?? '',
      stationCount: (json['stationCount'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Distinct Tag count entry from RadioDeck `/api/v1/tags`.
@immutable
class RadioTagCount {
  final String tag;
  final int stationCount;

  const RadioTagCount({required this.tag, required this.stationCount});

  factory RadioTagCount.fromJson(Map<String, dynamic> json) {
    return RadioTagCount(tag: json['tag'] as String? ?? '', stationCount: (json['stationCount'] as num?)?.toInt() ?? 0);
  }
}

/// Capability and authentication status returned by `GET /api/v1/auth/me`.
@immutable
class RadioAuthStatus {
  final String service;
  final String role;
  final bool authenticated;
  final bool requireAuthForListening;
  final bool curatorConfigured;
  final bool plexAuthEnabled;
  final String plexServerMachineId;
  final int timeshiftWindowSeconds;
  final String userKey;

  const RadioAuthStatus({
    this.service = 'radiodeck',
    this.role = 'listener',
    this.authenticated = false,
    this.requireAuthForListening = false,
    this.curatorConfigured = false,
    this.plexAuthEnabled = false,
    this.plexServerMachineId = '',
    this.timeshiftWindowSeconds = 1800,
    this.userKey = '',
  });

  bool get isRadioDeckSignature => service == 'radiodeck' || timeshiftWindowSeconds > 0;

  bool get canListen => authenticated || !requireAuthForListening;

  factory RadioAuthStatus.fromJson(Map<String, dynamic> json) {
    return RadioAuthStatus(
      service: json['service'] as String? ?? '',
      role: json['role'] as String? ?? 'listener',
      authenticated: json['authenticated'] as bool? ?? false,
      requireAuthForListening: json['requireAuthForListening'] as bool? ?? false,
      curatorConfigured: json['curatorConfigured'] as bool? ?? false,
      plexAuthEnabled: json['plexAuthEnabled'] as bool? ?? false,
      plexServerMachineId: json['plexServerMachineId'] as String? ?? '',
      timeshiftWindowSeconds: (json['timeshiftWindowSeconds'] as num?)?.toInt() ?? 0,
      userKey: json['userKey'] as String? ?? '',
    );
  }
}

/// Public seam for 3-tier RadioDeck discovery and silent Plex session exchange.
abstract class LiveRadioDiscoveryController extends ChangeNotifier {
  bool get isAvailable;
  bool get isDiscovering;
  String? get activeBaseUrl;
  LiveRadioSourceTier? get activeTier;
  RadioAuthStatus? get authStatus;
  Map<String, String> get authHeaders;
  String? get customUrl;
  bool get hasCustomToken;
  String? get lastErrorCode;

  String? resolveAssetUrl(String? relativeOrAbsoluteUrl);
  Future<void> refresh();
  Future<RadioAuthStatus> testAndSaveCustomServer({required String baseUrl, String? apiToken});
  Future<void> clearCustomServer();
}

/// Public seam for RadioDeck Catalog browsing, Favorites, Now Playing SSE,
/// Timeshift Buffer seeking, Sleep Timer, and persistent background audio.
abstract class LiveRadioPlaybackController extends ChangeNotifier {
  List<RadioStation> get stations;
  List<RadioStation> get filteredStations;
  List<RadioRegionCount> get regions;
  List<RadioTagCount> get tags;
  Set<String> get favoriteStationIds;
  List<String> get recentStationIds;
  bool get isLoadingCatalog;
  String? get catalogErrorCode;
  LiveRadioFilterKind get filterKind;
  String? get selectedRegion;
  String? get selectedTag;
  String get searchQuery;

  RadioStation? get currentStation;
  RadioStation? get lastPlayedStation;
  LiveRadioPlaybackStatus get status;
  bool get isPlaying => status == LiveRadioPlaybackStatus.playing;
  bool get hasActiveSession => currentStation != null && status != LiveRadioPlaybackStatus.idle;
  RadioNowPlaying? get currentNowPlaying;
  List<RadioNowPlaying> get trackLog;
  RadioBufferStatus? get bufferStatus;
  Duration get bufferedDuration;
  Duration get offsetFromLiveEdge;
  bool get isAtLiveEdge;
  double get volume;
  ValueListenable<double> get volumeListenable;
  Duration? get sleepTimerRemaining;
  Duration? get sleepTimerPreset;
  String? get playbackErrorCode;

  bool isFavorite(String stationId);
  Future<void> loadCatalog({bool forceRefresh = false});
  void setFilter(LiveRadioFilterKind kind, {String? region, String? tag});
  void setSearchQuery(String query);
  Future<void> toggleFavorite(String stationId);

  Future<void> tuneStation(RadioStation station);
  Future<void> togglePlayPause();
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seekRelative(Duration delta);
  Future<void> seekToOffsetFromLive(Duration offsetFromLive);
  Future<void> jumpToLiveEdge();
  Future<void> setVolume(double volume);
  void setSleepTimer(Duration? duration);
}
