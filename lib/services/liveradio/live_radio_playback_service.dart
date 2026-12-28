import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:os_media_controls/os_media_controls.dart';

import '../../media/media_item.dart';
import '../../media/media_kind.dart';
import '../../media/media_server_client.dart';
import '../../models/liveradio/live_radio_models.dart';
import '../../mpv/models.dart';
import '../../mpv/player/player.dart';
import '../../utils/app_logger.dart';
import '../media_control_router.dart';
import '../media_controls_manager.dart';
import '../music/music_hardware_transport.dart';
import '../playback_coordinator.dart';
import 'live_radio_artwork_cache.dart';
import 'live_radio_discovery_service.dart';
import 'radio_deck_client.dart';

/// Minimal [MediaServerClient] thumbnail pass-through so [MediaControlsManager]
/// receives the resolved RadioDeck station logo URL without touching video/music
/// media server clients.
class _IdentityThumbnailClient implements MediaServerClient {
  const _IdentityThumbnailClient();

  @override
  String thumbnailUrl(String? path, {int? width, int? height, bool cover = true}) => path ?? '';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Persistent Live Radio playback, catalog filtering, Favorites synchronization,
/// SSE Now Playing & Track Log streaming, HLS Timeshift Buffer seeking, OS
/// MediaSession integration, and Sleep Timer engine.
class LiveRadioPlaybackService extends LiveRadioPlaybackController {
  static const int _maxRecentStations = 20;
  static const int _maxTrackLogEntries = 50;
  static const Duration _liveEdgeThreshold = Duration(seconds: 4);
  static const Duration _defaultSkipInterval = Duration(seconds: 15);
  static const _IdentityThumbnailClient _thumbnailClient = _IdentityThumbnailClient();

  final LiveRadioDiscoveryService _discovery;
  final Player Function() _audioPlayerFactory;
  final MediaControlsManager Function()? _mediaControlsFactory;
  final PlaybackCoordinator _coordinator;
  final LiveRadioPrefsStore _prefsStore;
  final LiveRadioArtworkCache _artworkCache;
  final Duration _bufferPollInterval;

  List<RadioStation> _stations = const [];
  List<RadioRegionCount> _regions = const [];
  List<RadioTagCount> _tags = const [];
  Set<String> _favoriteStationIds = const {};
  List<String> _recentStationIds = const [];
  bool _isLoadingCatalog = false;
  String? _catalogErrorCode;
  LiveRadioFilterKind _filterKind = LiveRadioFilterKind.all;
  String? _selectedRegion;
  String? _selectedTag;
  String _searchQuery = '';

  RadioStation? _currentStation;
  RadioStation? _lastPlayedStation;
  String? _lastPlayedStationId;
  LiveRadioPlaybackStatus _status = LiveRadioPlaybackStatus.idle;
  RadioNowPlaying? _currentNowPlaying;
  List<RadioNowPlaying> _trackLog = const [];
  RadioBufferStatus? _bufferStatus;
  Duration _offsetFromLiveEdge = Duration.zero;
  double _volume = 100.0;
  late final ValueNotifier<double> _volumeNotifier = ValueNotifier<double>(_volume);
  bool _volumeExplicitlySet = false;

  Timer? _sleepTimer;
  Duration? _sleepTimerRemaining;
  Duration? _sleepTimerPreset;
  String? _playbackErrorCode;

  Player? _player;
  final List<StreamSubscription<Object?>> _playerSubs = [];
  StreamSubscription<({String stationId, RadioNowPlaying nowPlaying})>? _sseSub;
  Timer? _bufferPollTimer;

  MediaControlsManager? _mediaControls;
  StreamSubscription<MediaControlEvent>? _controlEventsSub;
  MusicHardwareTransportHandler? _hardwareTransport;
  bool _resumeAfterInterruption = false;

  String? _boundBaseUrl;
  String _boundProfileId;
  String _boundAuthFingerprint = '';
  int _catalogGeneration = 0;
  int _tuneGeneration = 0;
  bool _prefsHydrated = false;
  Future<void>? _prefsHydrationFuture;
  bool _disposed = false;

  LiveRadioPlaybackService({
    required LiveRadioDiscoveryService discovery,
    this._audioPlayerFactory = Player.audio,
    this._mediaControlsFactory = MediaControlsManager.new,
    PlaybackCoordinator? coordinator,
    LiveRadioPrefsStore? prefsStore,
    LiveRadioArtworkCache? artworkCache,
    this._bufferPollInterval = const Duration(seconds: 10),
  }) : _discovery = discovery,
       _coordinator = coordinator ?? PlaybackCoordinator.instance,
       _prefsStore = prefsStore ?? discovery.prefsStore,
       _artworkCache = artworkCache ?? LiveRadioArtworkCache.instance,
       _boundBaseUrl = discovery.activeBaseUrl,
       _boundProfileId = discovery.profileId,
       _boundAuthFingerprint = _fingerprintAuth(discovery.authStatus) {
    _discovery.addListener(_onDiscoveryChanged);
    _prefsHydrationFuture = _hydratePrefsForProfile(_boundProfileId);
  }

  static String _fingerprintAuth(RadioAuthStatus? auth) =>
      auth == null ? 'none' : '${auth.authenticated}:${auth.userKey}';

  // ---------------------------------------------------------------------
  // Public Getters
  // ---------------------------------------------------------------------

  @override
  List<RadioStation> get stations => _stations;

  @override
  List<RadioStation> get filteredStations {
    Iterable<RadioStation> slice;
    switch (_filterKind) {
      case LiveRadioFilterKind.all:
        slice = _stations;
      case LiveRadioFilterKind.favorites:
        slice = _stations.where((s) => _favoriteStationIds.contains(s.id));
      case LiveRadioFilterKind.recent:
        final byId = {for (final s in _stations) s.id: s};
        slice = _recentStationIds.map((id) => byId[id]).whereType<RadioStation>();
      case LiveRadioFilterKind.region:
        final target = _selectedRegion?.trim();
        slice = target == null || target.isEmpty ? _stations : _stations.where((s) => s.region == target);
      case LiveRadioFilterKind.tag:
        final target = _selectedTag?.trim();
        slice = target == null || target.isEmpty ? _stations : _stations.where((s) => s.tags.contains(target));
    }

    final query = _searchQuery.trim().toLowerCase();
    if (query.isNotEmpty) {
      slice = slice.where((station) {
        if (station.name.toLowerCase().contains(query)) return true;
        if (station.region.toLowerCase().contains(query)) return true;
        if (station.tags.any((t) => t.toLowerCase().contains(query))) return true;
        final np = station.nowPlaying;
        if (np != null) {
          if (np.displayTitle.toLowerCase().contains(query)) return true;
          if (np.rawTitle.toLowerCase().contains(query)) return true;
        }
        return false;
      });
    }
    return List<RadioStation>.unmodifiable(slice);
  }

  @override
  List<RadioRegionCount> get regions => _regions;

  @override
  List<RadioTagCount> get tags => _tags;

  @override
  Set<String> get favoriteStationIds => _favoriteStationIds;

  @override
  List<String> get recentStationIds => _recentStationIds;

  @override
  bool get isLoadingCatalog => _isLoadingCatalog;

  @override
  String? get catalogErrorCode => _catalogErrorCode;

  @override
  LiveRadioFilterKind get filterKind => _filterKind;

  @override
  String? get selectedRegion => _selectedRegion;

  @override
  String? get selectedTag => _selectedTag;

  @override
  String get searchQuery => _searchQuery;

  @override
  RadioStation? get currentStation => _currentStation;

  @override
  RadioStation? get lastPlayedStation => _lastPlayedStation;

  @override
  LiveRadioPlaybackStatus get status => _status;

  @override
  RadioNowPlaying? get currentNowPlaying => _currentNowPlaying;

  @override
  List<RadioNowPlaying> get trackLog => _trackLog;

  @override
  RadioBufferStatus? get bufferStatus => _bufferStatus;

  @override
  Duration get bufferedDuration {
    final serverMs = _bufferStatus != null && _bufferStatus!.bufferedSeconds > 0
        ? (_bufferStatus!.bufferedSeconds * 1000.0).round()
        : 0;
    final player = _player;
    final playerMs = player != null && !player.disposed && player.state.duration > Duration.zero
        ? player.state.duration.inMilliseconds
        : 0;
    var rangeMs = 0;
    if (player != null && !player.disposed) {
      for (final range in player.state.bufferRanges) {
        if (range.end.inMilliseconds > rangeMs) {
          rangeMs = range.end.inMilliseconds;
        }
      }
    }
    final bestMs = math.max(serverMs, math.max(playerMs, rangeMs));
    return bestMs > 0 ? Duration(milliseconds: bestMs) : Duration.zero;
  }

  @override
  Duration get offsetFromLiveEdge => _offsetFromLiveEdge;

  @override
  bool get isAtLiveEdge => _offsetFromLiveEdge <= _liveEdgeThreshold;

  @override
  double get volume => _volume;

  @override
  ValueListenable<double> get volumeListenable => _volumeNotifier;

  @override
  Duration? get sleepTimerRemaining => _sleepTimerRemaining;

  @override
  Duration? get sleepTimerPreset => _sleepTimerPreset;

  @override
  String? get playbackErrorCode => _playbackErrorCode;

  @override
  bool isFavorite(String stationId) => _favoriteStationIds.contains(stationId);

  // ---------------------------------------------------------------------
  // Discovery Sync & Prefs Hydration
  // ---------------------------------------------------------------------

  Future<void> _hydratePrefsForProfile(String profileId) async {
    try {
      final recents = await _prefsStore.readRecentStationIds(profileId);
      final lastId = await _prefsStore.readLastPlayedStationId(profileId);
      final savedVolume = await _prefsStore.readVolume(profileId);
      final localFavs = await _prefsStore.readLocalFavorites(profileId);
      if (_disposed || _discovery.profileId != profileId) return;

      if (_recentStationIds.isEmpty && recents.isNotEmpty) {
        _recentStationIds = List<String>.unmodifiable(recents.take(_maxRecentStations));
      }
      _lastPlayedStationId ??= lastId;
      if (savedVolume != null && !_volumeExplicitlySet) {
        _volume = savedVolume.clamp(0.0, 100.0);
        _volumeNotifier.value = _volume;
      }
      if (!(_discovery.authStatus?.authenticated ?? false) && _favoriteStationIds.isEmpty && localFavs.isNotEmpty) {
        _favoriteStationIds = Set<String>.unmodifiable(localFavs);
      }
      _resolveLastPlayedStationFromCatalog();
      _prefsHydrated = true;
      _notifyIfAlive();
    } catch (e) {
      appLogger.d('LiveRadioPlayback: prefs hydration failed', error: e);
      _prefsHydrated = true;
    }
  }

  Future<void> _ensurePrefsHydrated() async {
    if (_prefsHydrated) return;
    final pending = _prefsHydrationFuture;
    if (pending != null) {
      await pending;
    }
  }

  void _onDiscoveryChanged() {
    if (_disposed) return;
    final nextBaseUrl = _discovery.activeBaseUrl;
    final nextProfileId = _discovery.profileId;
    final nextAuthFingerprint = _fingerprintAuth(_discovery.authStatus);

    final baseChanged = nextBaseUrl != _boundBaseUrl;
    final profileChanged = nextProfileId != _boundProfileId;
    final authChanged = nextAuthFingerprint != _boundAuthFingerprint;

    _boundBaseUrl = nextBaseUrl;
    _boundProfileId = nextProfileId;
    _boundAuthFingerprint = nextAuthFingerprint;

    if (profileChanged) {
      _prefsHydrated = false;
      _recentStationIds = const [];
      _lastPlayedStation = null;
      _lastPlayedStationId = null;
      _favoriteStationIds = const {};
      _prefsHydrationFuture = _hydratePrefsForProfile(nextProfileId);
    }

    if (baseChanged || profileChanged) {
      if (hasActiveSession) {
        unawaited(stop());
      }
      _catalogGeneration++;
      _stations = const [];
      _regions = const [];
      _tags = const [];
      _catalogErrorCode = null;
      _isLoadingCatalog = false;
      _notifyIfAlive();
      if (_discovery.isAvailable) {
        unawaited(loadCatalog(forceRefresh: true));
      }
      return;
    }

    if (authChanged && _discovery.isAvailable && _stations.isNotEmpty && !_isLoadingCatalog) {
      unawaited(loadCatalog(forceRefresh: true));
    }
  }

  // ---------------------------------------------------------------------
  // Catalog, Filtering & Favorites
  // ---------------------------------------------------------------------

  @override
  Future<void> loadCatalog({bool forceRefresh = false}) async {
    if (_disposed) return;
    if (_isLoadingCatalog && !forceRefresh) return;
    await _ensurePrefsHydrated();
    if (_disposed) return;

    var client = _discovery.client;
    if (!_discovery.isAvailable || client == null) {
      _catalogErrorCode = _discovery.lastErrorCode ?? 'unavailable';
      _notifyIfAlive();
      return;
    }

    final generation = ++_catalogGeneration;
    _isLoadingCatalog = true;
    _catalogErrorCode = null;
    _notifyIfAlive();

    try {
      Future<({List<RadioStation> stations, List<RadioRegionCount> regions, List<RadioTagCount> tags})> fetchAll(
        RadioDeckClient activeClient,
      ) async {
        final stationsFuture = activeClient.fetchStations();
        final regionsFuture = activeClient.fetchRegions();
        final tagsFuture = activeClient.fetchTags();
        final stations = await stationsFuture;
        final regions = await regionsFuture;
        final tags = await tagsFuture;
        return (stations: stations, regions: regions, tags: tags);
      }

      ({List<RadioStation> stations, List<RadioRegionCount> regions, List<RadioTagCount> tags}) payload;
      try {
        payload = await fetchAll(client);
      } on RadioDeckApiException catch (e) {
        if (e.statusCode != 401) rethrow;
        final refreshed = await _discovery.reauthenticateOnUnauthorized();
        if (refreshed == null) rethrow;
        client = refreshed;
        payload = await fetchAll(client);
      }

      if (_disposed || generation != _catalogGeneration) return;

      final favorites = await _loadAndSyncFavorites(client, payload.stations);
      if (_disposed || generation != _catalogGeneration) return;

      _stations = payload.stations;
      _regions = payload.regions;
      _tags = payload.tags;
      _favoriteStationIds = Set<String>.unmodifiable(favorites);
      _refreshActiveAndLastPlayedStationReferences();
      _catalogErrorCode = null;
      _syncMediaControlsAvailability();
    } on RadioDeckApiException catch (e) {
      if (_disposed || generation != _catalogGeneration) return;
      _catalogErrorCode = e.code;
    } catch (e) {
      if (_disposed || generation != _catalogGeneration) return;
      appLogger.w('LiveRadioPlayback: loadCatalog failed', error: e);
      _catalogErrorCode = 'catalog_load_failed';
    } finally {
      if (!_disposed && generation == _catalogGeneration) {
        _isLoadingCatalog = false;
        _notifyIfAlive();
      }
    }
  }

  Future<Set<String>> _loadAndSyncFavorites(RadioDeckClient client, List<RadioStation> catalogStations) async {
    final profileId = _discovery.profileId;
    final localFavs = await _prefsStore.readLocalFavorites(profileId);
    final auth = _discovery.authStatus;
    final baseUrl = _discovery.activeBaseUrl;

    if (auth == null || !auth.authenticated || baseUrl == null) {
      return localFavs.toSet();
    }

    final serverFavs = (await client.fetchFavorites()).toSet();
    final userKey = auth.userKey.trim().isNotEmpty ? auth.userKey.trim() : 'default';
    final alreadySynced = await _prefsStore.readLocalFavoritesSynced(profileId, baseUrl, userKey);
    if (!alreadySynced) {
      final validCatalogIds = {for (final s in catalogStations) s.id};
      for (final localId in localFavs) {
        if (localId.isEmpty || serverFavs.contains(localId)) continue;
        if (validCatalogIds.isNotEmpty && !validCatalogIds.contains(localId)) continue;
        try {
          await client.addFavorite(localId);
          serverFavs.add(localId);
        } on RadioDeckApiException catch (e) {
          if (e.statusCode != 404) {
            appLogger.w('LiveRadioPlayback: failed to push local favorite $localId', error: e);
          }
        }
      }
      await _prefsStore.writeLocalFavoritesSynced(profileId, baseUrl, userKey, true);
    }
    return serverFavs;
  }

  void _refreshActiveAndLastPlayedStationReferences() {
    final current = _currentStation;
    if (current != null) {
      for (final station in _stations) {
        if (station.id == current.id) {
          _currentStation = _currentNowPlaying != null ? station.copyWith(nowPlaying: _currentNowPlaying) : station;
          _lastPlayedStation = _currentStation;
          return;
        }
      }
    }
    _resolveLastPlayedStationFromCatalog();
  }

  void _resolveLastPlayedStationFromCatalog() {
    if (_currentStation != null) {
      _lastPlayedStation = _currentStation;
      return;
    }
    final targetId = _lastPlayedStationId;
    if (targetId == null || targetId.isEmpty) return;
    for (final station in _stations) {
      if (station.id == targetId) {
        _lastPlayedStation = station;
        return;
      }
    }
  }

  @override
  void setFilter(LiveRadioFilterKind kind, {String? region, String? tag}) {
    _filterKind = kind;
    _selectedRegion = kind == LiveRadioFilterKind.region ? region : null;
    _selectedTag = kind == LiveRadioFilterKind.tag ? tag : null;
    _notifyIfAlive();
  }

  @override
  void setSearchQuery(String query) {
    if (_searchQuery == query) return;
    _searchQuery = query;
    _notifyIfAlive();
  }

  @override
  Future<void> toggleFavorite(String stationId) async {
    if (_disposed || stationId.trim().isEmpty) return;
    await _ensurePrefsHydrated();
    if (_disposed) return;

    final wasFavorite = _favoriteStationIds.contains(stationId);
    final updated = Set<String>.from(_favoriteStationIds);
    if (wasFavorite) {
      updated.remove(stationId);
    } else {
      updated.add(stationId);
    }
    _favoriteStationIds = Set<String>.unmodifiable(updated);
    _notifyIfAlive();

    final isAuthed = _discovery.authStatus?.authenticated ?? false;
    var client = _discovery.client;
    if (isAuthed && client != null) {
      Future<void> mutate(RadioDeckClient c) => wasFavorite ? c.removeFavorite(stationId) : c.addFavorite(stationId);
      try {
        try {
          await mutate(client);
        } on RadioDeckApiException catch (e) {
          if (e.statusCode != 401) rethrow;
          final refreshed = await _discovery.reauthenticateOnUnauthorized();
          if (refreshed == null) rethrow;
          client = refreshed;
          await mutate(client);
        }
      } catch (e) {
        appLogger.w('LiveRadioPlayback: toggleFavorite failed for $stationId', error: e);
        if (_disposed) return;
        final reverted = Set<String>.from(_favoriteStationIds);
        if (wasFavorite) {
          reverted.add(stationId);
        } else {
          reverted.remove(stationId);
        }
        _favoriteStationIds = Set<String>.unmodifiable(reverted);
        _notifyIfAlive();
      }
      return;
    }

    await _prefsStore.writeLocalFavorites(_discovery.profileId, _favoriteStationIds.toList(growable: false));
  }

  // ---------------------------------------------------------------------
  // Playback, OS MediaSession, SSE Now Playing & Timeshift Seeking
  // ---------------------------------------------------------------------

  @override
  Future<void> tuneStation(RadioStation station) async {
    if (_disposed) return;
    await _ensurePrefsHydrated();
    if (_disposed) return;

    final generation = ++_tuneGeneration;
    _cancelStationStreamsAndPolls();

    _currentStation = station;
    _lastPlayedStation = station;
    _lastPlayedStationId = station.id;
    _currentNowPlaying = station.nowPlaying;
    _trackLog = station.nowPlaying != null ? List<RadioNowPlaying>.unmodifiable([station.nowPlaying!]) : const [];
    _bufferStatus = null;
    _offsetFromLiveEdge = Duration.zero;
    _playbackErrorCode = null;
    _resumeAfterInterruption = false;
    _status = LiveRadioPlaybackStatus.loading;
    _recordRecentStation(station.id);
    _notifyIfAlive();

    await _coordinator.claimRadio();
    if (_disposed || generation != _tuneGeneration) return;
    _coordinator.registerRadioSession(stopAndDispose: _stopForCoordinatorClaim);

    final client = _discovery.client;
    if (!_discovery.isAvailable || client == null) {
      _status = LiveRadioPlaybackStatus.error;
      _playbackErrorCode = _discovery.lastErrorCode ?? 'unavailable';
      _notifyIfAlive();
      return;
    }

    try {
      final player = await _ensurePlayer();
      if (_disposed || generation != _tuneGeneration || _player != player) return;

      _ensureMediaControls();
      unawaited(_mediaControls?.setBackgroundMode(true));

      try {
        await player.requestAudioFocus();
      } catch (e) {
        appLogger.d('LiveRadioPlayback: audio focus request failed', error: e);
      }
      if (_disposed || generation != _tuneGeneration || _player != player) return;

      final hlsUrl = client.resolveHlsUrl(station);
      await player.open(Media(hlsUrl, headers: client.authHeaders), play: true, isLive: true);
      if (_disposed || generation != _tuneGeneration || _player != player) return;

      _status = LiveRadioPlaybackStatus.playing;
      _notifyIfAlive();

      _refreshMediaControlsMetadata();
      _syncMediaControlsAvailability();
      _updateMediaControlsPlaybackState(force: true);

      _subscribeToSseNowPlaying(client, generation);
      unawaited(_fetchInitialTracksAndBuffer(client, station.id, generation));
      _bufferPollTimer = Timer.periodic(
        _bufferPollInterval,
        (_) => unawaited(_refreshBufferStatus(station.id, generation)),
      );
    } on RadioDeckApiException catch (e) {
      if (_disposed || generation != _tuneGeneration) return;
      _status = LiveRadioPlaybackStatus.error;
      _playbackErrorCode = e.code;
      _notifyIfAlive();
    } catch (e) {
      if (_disposed || generation != _tuneGeneration) return;
      appLogger.w('LiveRadioPlayback: tuneStation failed for ${station.id}', error: e);
      _status = LiveRadioPlaybackStatus.error;
      _playbackErrorCode = 'playback_open_failed';
      _notifyIfAlive();
    }
  }

  void _recordRecentStation(String stationId) {
    final next = <String>[stationId, ..._recentStationIds.where((id) => id != stationId)];
    _recentStationIds = List<String>.unmodifiable(
      next.length > _maxRecentStations ? next.sublist(0, _maxRecentStations) : next,
    );
    final profileId = _discovery.profileId;
    unawaited(_prefsStore.writeRecentStationIds(profileId, _recentStationIds));
    unawaited(_prefsStore.writeLastPlayedStationId(profileId, stationId));
  }

  Future<void> _fetchInitialTracksAndBuffer(RadioDeckClient client, String stationId, int generation) async {
    final tracksFuture = client
        .fetchStationTracks(stationId)
        .then<({RadioNowPlaying? nowPlaying, List<RadioNowPlaying> tracks})?>(
          (v) => v,
          onError: (Object e) {
            appLogger.d('LiveRadioPlayback: fetchStationTracks failed for $stationId', error: e);
            return null;
          },
        );
    final bufferFuture = client
        .fetchBufferStatus(stationId)
        .then<RadioBufferStatus?>(
          (v) => v,
          onError: (Object e) {
            appLogger.d('LiveRadioPlayback: fetchBufferStatus failed for $stationId', error: e);
            return null;
          },
        );

    final trackResult = await tracksFuture;
    final bufferResult = await bufferFuture;
    if (_disposed || generation != _tuneGeneration || _currentStation?.id != stationId) return;

    var changed = false;
    if (trackResult != null) {
      final mergedLog = <RadioNowPlaying>[];
      final existingHead = _currentNowPlaying;
      if (existingHead != null && existingHead.rawTitle.isNotEmpty) {
        final matchesServerHead =
            trackResult.tracks.isNotEmpty && _isSameNowPlaying(trackResult.tracks.first, existingHead);
        if (!matchesServerHead) {
          mergedLog.add(existingHead);
        }
      }
      for (final entry in trackResult.tracks) {
        if (mergedLog.isEmpty || !_isSameNowPlaying(mergedLog.last, entry)) {
          mergedLog.add(entry);
        }
      }
      _trackLog = List<RadioNowPlaying>.unmodifiable(mergedLog.take(_maxTrackLogEntries));
      final latestNowPlaying = _trackLog.isNotEmpty ? _trackLog.first : (trackResult.nowPlaying ?? _currentNowPlaying);
      if (latestNowPlaying != _currentNowPlaying) {
        _currentNowPlaying = latestNowPlaying;
        if (latestNowPlaying != null) {
          _updateStationNowPlayingInList(stationId, latestNowPlaying);
        }
        _refreshMediaControlsMetadata();
      }
      changed = true;
    }

    if (bufferResult != null) {
      _bufferStatus = bufferResult;
      _syncMediaControlsAvailability();
      changed = true;
    }

    if (changed) {
      _notifyIfAlive();
    }
  }

  Future<void> _refreshBufferStatus(String stationId, int generation) async {
    if (_disposed || generation != _tuneGeneration || _currentStation?.id != stationId) return;
    final client = _discovery.client;
    if (client == null) return;
    try {
      final status = await client.fetchBufferStatus(stationId);
      if (_disposed || generation != _tuneGeneration || _currentStation?.id != stationId) return;
      _bufferStatus = status;
      if (_offsetFromLiveEdge > bufferedDuration) {
        _offsetFromLiveEdge = bufferedDuration;
      }
      _syncMediaControlsAvailability();
      _notifyIfAlive();
    } catch (e) {
      appLogger.d('LiveRadioPlayback: periodic buffer poll failed for $stationId', error: e);
    }
  }

  void _subscribeToSseNowPlaying(RadioDeckClient client, int generation) {
    _sseSub?.cancel();
    _sseSub = client.subscribeNowPlayingEvents().listen(
      (event) {
        if (_disposed || generation != _tuneGeneration) return;
        _updateStationNowPlayingInList(event.stationId, event.nowPlaying);

        if (_currentStation?.id == event.stationId) {
          _currentNowPlaying = event.nowPlaying;
          _currentStation = _currentStation!.copyWith(nowPlaying: event.nowPlaying);
          _lastPlayedStation = _currentStation;
          if (_trackLog.isEmpty || !_isSameNowPlaying(_trackLog.first, event.nowPlaying)) {
            _trackLog = List<RadioNowPlaying>.unmodifiable([event.nowPlaying, ..._trackLog].take(_maxTrackLogEntries));
          } else {
            _trackLog = List<RadioNowPlaying>.unmodifiable([event.nowPlaying, ..._trackLog.skip(1)]);
          }
          _refreshMediaControlsMetadata();
        }
        _notifyIfAlive();
      },
      onError: (Object error) {
        appLogger.d('LiveRadioPlayback: SSE stream error', error: error);
      },
    );
  }

  static bool _isSameNowPlaying(RadioNowPlaying a, RadioNowPlaying b) {
    if (a.id > 0 && b.id > 0) return a.id == b.id;
    return a.rawTitle.isNotEmpty && a.rawTitle == b.rawTitle;
  }

  void _updateStationNowPlayingInList(String stationId, RadioNowPlaying nowPlaying) {
    if (_stations.isEmpty) return;
    var updated = false;
    final next = <RadioStation>[];
    for (final s in _stations) {
      if (s.id == stationId) {
        next.add(s.copyWith(nowPlaying: nowPlaying));
        updated = true;
      } else {
        next.add(s);
      }
    }
    if (updated) {
      _stations = List<RadioStation>.unmodifiable(next);
    }
  }

  Future<Player> _ensurePlayer() async {
    final existing = _player;
    if (existing != null && !existing.disposed) {
      await existing.setVolume(_volume);
      return existing;
    }
    final player = _audioPlayerFactory();
    _player = player;
    _wirePlayerStreams(player);
    await player.setVolume(_volume);
    return player;
  }

  void _wirePlayerStreams(Player player) {
    for (final sub in _playerSubs) {
      unawaited(sub.cancel());
    }
    _playerSubs
      ..clear()
      ..add(
        player.streams.playing.listen((playing) {
          if (_disposed || _player != player || _currentStation == null) return;
          if (_status == LiveRadioPlaybackStatus.loading && !playing) return;
          final nextStatus = playing ? LiveRadioPlaybackStatus.playing : LiveRadioPlaybackStatus.paused;
          if (_status != nextStatus) {
            _status = nextStatus;
            _updateMediaControlsPlaybackState(force: true);
            _notifyIfAlive();
          }
        }),
      )
      ..add(
        player.streams.position.listen((position) {
          if (_disposed || _player != player || _currentStation == null) return;
          final timelineEnd = _effectiveTimelineEnd(player);
          if (timelineEnd > Duration.zero) {
            final nextOffset = timelineEnd > position ? timelineEnd - position : Duration.zero;
            if (nextOffset != _offsetFromLiveEdge) {
              _offsetFromLiveEdge = nextOffset;
              _notifyIfAlive();
            }
          }
          _updateMediaControlsPlaybackState(force: false);
        }),
      )
      ..add(
        player.streams.duration.listen((_) {
          if (_disposed || _player != player || _currentStation == null) return;
          _syncMediaControlsAvailability();
          _notifyIfAlive();
        }),
      )
      ..add(
        player.streams.error.listen((error) {
          if (_disposed || _player != player || _status == LiveRadioPlaybackStatus.idle) return;
          appLogger.w('LiveRadioPlayback: player error: $error');
          _status = LiveRadioPlaybackStatus.error;
          _playbackErrorCode = error.cause ?? 'player_error';
          _updateMediaControlsPlaybackState(force: true);
          _notifyIfAlive();
        }),
      );
  }

  Duration _effectiveTimelineEnd(Player player) {
    if (player.state.duration > Duration.zero) {
      return player.state.duration;
    }
    return bufferedDuration;
  }

  @override
  Future<void> play() async {
    if (_disposed) return;
    final station = _currentStation ?? _lastPlayedStation;
    if (station == null) return;
    final player = _player;
    if (player == null ||
        player.disposed ||
        _status == LiveRadioPlaybackStatus.idle ||
        _status == LiveRadioPlaybackStatus.error) {
      await tuneStation(station);
      return;
    }
    final generation = _tuneGeneration;
    await player.play();
    if (_disposed || generation != _tuneGeneration || _player != player) return;
    _status = LiveRadioPlaybackStatus.playing;
    _updateMediaControlsPlaybackState(force: true);
    _notifyIfAlive();
  }

  @override
  Future<void> pause() async {
    if (_disposed) return;
    final player = _player;
    if (player == null || player.disposed || _currentStation == null) return;
    final generation = _tuneGeneration;
    await player.pause();
    if (_disposed || generation != _tuneGeneration || _player != player) return;
    _status = LiveRadioPlaybackStatus.paused;
    _updateMediaControlsPlaybackState(force: true);
    _notifyIfAlive();
  }

  @override
  Future<void> togglePlayPause() {
    if (_status == LiveRadioPlaybackStatus.playing) {
      return pause();
    }
    return play();
  }

  @override
  Future<void> stop() => _stopAndDisposeSession();

  Future<void> _stopForCoordinatorClaim() => _stopAndDisposeSession();

  Future<void> _stopAndDisposeSession() async {
    _tuneGeneration++;
    _cancelStationStreamsAndPolls();
    _cancelSleepTimer();
    _coordinator.unregisterRadioSession(_stopForCoordinatorClaim);
    _currentStation = null;
    _currentNowPlaying = null;
    _trackLog = const [];
    _bufferStatus = null;
    _offsetFromLiveEdge = Duration.zero;
    _playbackErrorCode = null;
    _resumeAfterInterruption = false;
    _status = LiveRadioPlaybackStatus.idle;
    _notifyIfAlive();

    await _teardownPlayerAndControls(awaitStop: true);
  }

  @override
  Future<void> seekRelative(Duration delta) async {
    // Positive delta moves forward toward live edge (reducing offsetFromLiveEdge);
    // negative delta rewinds further behind live edge (increasing offsetFromLiveEdge).
    await seekToOffsetFromLive(_offsetFromLiveEdge - delta);
  }

  @override
  Future<void> seekToOffsetFromLive(Duration offsetFromLive) async {
    if (_disposed) return;
    final player = _player;
    if (player == null || player.disposed || _currentStation == null) return;

    final maxWindow = _effectiveTimelineEnd(player);
    if (maxWindow <= Duration.zero) {
      _offsetFromLiveEdge = Duration.zero;
      _notifyIfAlive();
      return;
    }

    var clampedOffset = offsetFromLive;
    if (clampedOffset < Duration.zero) clampedOffset = Duration.zero;
    if (clampedOffset > maxWindow) clampedOffset = maxWindow;

    final targetPosition = maxWindow - clampedOffset;
    _offsetFromLiveEdge = clampedOffset;
    _notifyIfAlive();

    await player.seek(targetPosition);
    _updateMediaControlsPlaybackState(force: true);
  }

  @override
  Future<void> jumpToLiveEdge() => seekToOffsetFromLive(Duration.zero);

  @override
  Future<void> setVolume(double volume) async {
    if (_disposed) return;
    final clamped = volume.clamp(0.0, 100.0);
    _volumeExplicitlySet = true;
    _volume = clamped;
    _volumeNotifier.value = clamped;
    _notifyIfAlive();

    final player = _player;
    if (player != null && !player.disposed) {
      await player.setVolume(clamped);
    }
    await _prefsStore.writeVolume(_discovery.profileId, clamped);
  }

  // ---------------------------------------------------------------------
  // Sleep Timer
  // ---------------------------------------------------------------------

  @override
  void setSleepTimer(Duration? duration) {
    _cancelSleepTimer();
    if (duration != null && duration > Duration.zero) {
      _sleepTimerPreset = duration;
      _sleepTimerRemaining = duration;
      _sleepTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (_disposed) {
          timer.cancel();
          return;
        }
        final remaining = (_sleepTimerRemaining ?? Duration.zero) - const Duration(seconds: 1);
        if (remaining <= Duration.zero) {
          _cancelSleepTimer();
          unawaited(stop());
        } else {
          _sleepTimerRemaining = remaining;
          _notifyIfAlive();
        }
      });
    }
    _notifyIfAlive();
  }

  void _cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepTimerRemaining = null;
    _sleepTimerPreset = null;
  }

  // ---------------------------------------------------------------------
  // OS MediaSession & Android Hardware Transport Keys
  // ---------------------------------------------------------------------

  late final MediaControlRouter _mediaControlRouter = MediaControlRouter(
    canControlPlayback: () => hasActiveSession,
    canNavigateMediaItems: () => _stations.length > 1,
    onPlay: () => unawaited(play()),
    onPause: () => unawaited(pause()),
    onTogglePlayPause: () => unawaited(togglePlayPause()),
    onSeek: (position) => unawaited(_seekFromMediaControls(position)),
    onNext: () => unawaited(_stepAdjacentStation(1)),
    onPrevious: () => unawaited(_stepAdjacentStation(-1)),
    onStop: () => unawaited(stop()),
    onSkipForward: (interval) => unawaited(seekRelative(interval ?? _defaultSkipInterval)),
    onSkipBackward: (interval) => unawaited(seekRelative(-(interval ?? _defaultSkipInterval))),
    onSetSpeed: (_) {},
  );

  void _ensureMediaControls() {
    if (_mediaControls != null || _mediaControlsFactory == null) return;
    final controls = _mediaControlsFactory();
    _mediaControls = controls;
    _controlEventsSub = controls.controlEvents.listen(_onControlEvent);
    _hardwareTransport ??= MusicHardwareTransportHandler(
      hasActiveSession: () => !_disposed && hasActiveSession,
      onPlay: () => unawaited(play()),
      onPause: () => unawaited(pause()),
      onTogglePlayPause: () => unawaited(togglePlayPause()),
      onNext: () => unawaited(_stepAdjacentStation(1)),
      onPrevious: () => unawaited(_stepAdjacentStation(-1)),
      onStop: () => unawaited(stop()),
      onSkipForward: () => unawaited(seekRelative(_defaultSkipInterval)),
      onSkipBackward: () => unawaited(seekRelative(-_defaultSkipInterval)),
    )..register();
  }

  void _onControlEvent(MediaControlEvent event) {
    if (_disposed || !hasActiveSession) return;
    if (_mediaControlRouter.route(event)) return;

    if (event is AudioInterruptionBeganEvent || event is AudioRouteOldDeviceUnavailableEvent) {
      _resumeAfterInterruption = isPlaying;
      unawaited(pause());
    } else if (event is AudioInterruptionEndedEvent) {
      final shouldResume = event.shouldResume && _resumeAfterInterruption;
      _resumeAfterInterruption = false;
      if (shouldResume) {
        unawaited(play());
      }
    } else if (event is AudioRouteNewDeviceAvailableEvent) {
      if (_resumeAfterInterruption) {
        _resumeAfterInterruption = false;
        unawaited(play());
      }
    }
  }

  Future<void> _seekFromMediaControls(Duration position) async {
    final player = _player;
    if (player == null || player.disposed) return;
    final timelineEnd = _effectiveTimelineEnd(player);
    if (timelineEnd <= Duration.zero) return;
    var clamped = position;
    if (clamped < Duration.zero) clamped = Duration.zero;
    if (clamped > timelineEnd) clamped = timelineEnd;
    await seekToOffsetFromLive(timelineEnd - clamped);
  }

  Future<void> _stepAdjacentStation(int step) async {
    final pool = filteredStations.isNotEmpty ? filteredStations : _stations;
    if (pool.length <= 1) return;
    final currentId = _currentStation?.id;
    final idx = currentId == null ? -1 : pool.indexWhere((s) => s.id == currentId);
    final nextIdx = idx < 0 ? 0 : (idx + step) % pool.length;
    await tuneStation(pool[nextIdx < 0 ? nextIdx + pool.length : nextIdx]);
  }

  void _refreshMediaControlsMetadata() {
    final controls = _mediaControls;
    final station = _currentStation;
    if (controls == null || station == null) return;

    final nowPlaying = _currentNowPlaying;
    final hasNowPlaying = nowPlaying != null && nowPlaying.displayTitle.trim().isNotEmpty;
    final title = hasNowPlaying ? nowPlaying.displayTitle : station.name;
    final artist = hasNowPlaying ? station.name : station.region;
    final artworkUrl = _discovery.resolveAssetUrl(station.logoUrl);

    final item = MediaItem.plex(
      id: 'radio:${station.id}',
      kind: MediaKind.track,
      title: title,
      grandparentTitle: artist,
      parentTitle: station.region.isNotEmpty ? station.region : null,
      thumbPath: artworkUrl,
    );

    final authHeaders = _discovery.authHeaders;
    unawaited(
      controls.updateMetadata(
        metadata: item,
        client: artworkUrl != null ? _thumbnailClient : null,
        duration: bufferedDuration > Duration.zero ? bufferedDuration : null,
        artworkBytesLoader: artworkUrl != null
            ? (url) => _artworkCache.fetchNotificationRasterBytes(url, headers: authHeaders)
            : null,
      ),
    );
  }

  void _syncMediaControlsAvailability() {
    final controls = _mediaControls;
    if (controls == null || !hasActiveSession) return;
    unawaited(
      controls.setControlsEnabled(
        canPlayPause: true,
        canGoNext: _stations.length > 1,
        canGoPrevious: _stations.length > 1,
        canSeek: bufferedDuration > Duration.zero,
        canStop: true,
        canSkip: true,
        preferSkipOverTrackButtons: true,
        skipInterval: _defaultSkipInterval,
      ),
    );
  }

  void _updateMediaControlsPlaybackState({required bool force}) {
    final controls = _mediaControls;
    if (controls == null || !hasActiveSession) return;
    final timelineEnd = bufferedDuration;
    final reportedPosition = timelineEnd >= _offsetFromLiveEdge ? timelineEnd - _offsetFromLiveEdge : Duration.zero;
    unawaited(controls.updatePlaybackState(isPlaying: isPlaying, position: reportedPosition, speed: 1.0, force: force));
  }

  void _cancelStationStreamsAndPolls() {
    final sse = _sseSub;
    _sseSub = null;
    if (sse != null) {
      unawaited(sse.cancel());
    }
    _bufferPollTimer?.cancel();
    _bufferPollTimer = null;
  }

  Future<void> _teardownPlayerAndControls({required bool awaitStop}) async {
    _hardwareTransport?.unregister();
    _hardwareTransport = null;

    for (final sub in _playerSubs) {
      unawaited(sub.cancel());
    }
    _playerSubs.clear();

    final player = _player;
    _player = null;
    if (player != null && !player.disposed) {
      if (awaitStop) {
        try {
          await player.stop();
        } catch (e) {
          appLogger.d('LiveRadioPlayback: player stop failed during teardown', error: e);
        }
        try {
          await player.abandonAudioFocus();
        } catch (e) {
          appLogger.d('LiveRadioPlayback: abandonAudioFocus failed during teardown', error: e);
        }
        try {
          await player.dispose();
        } catch (e) {
          appLogger.w('LiveRadioPlayback: player dispose failed during teardown', error: e);
        }
      } else {
        unawaited(
          player.abandonAudioFocus().catchError((Object e) {
            appLogger.d('LiveRadioPlayback: abandonAudioFocus failed during dispose', error: e);
          }),
        );
        unawaited(player.dispose());
      }
    }

    unawaited(_controlEventsSub?.cancel());
    _controlEventsSub = null;
    final controls = _mediaControls;
    _mediaControls = null;
    if (controls != null) {
      unawaited(controls.setBackgroundMode(false));
      unawaited(controls.clear());
      controls.dispose();
    }
  }

  void _notifyIfAlive() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _catalogGeneration++;
    _tuneGeneration++;
    _discovery.removeListener(_onDiscoveryChanged);
    _coordinator.unregisterRadioSession(_stopForCoordinatorClaim);
    _cancelStationStreamsAndPolls();
    _cancelSleepTimer();
    unawaited(_teardownPlayerAndControls(awaitStop: false));
    _volumeNotifier.dispose();
    super.dispose();
  }
}
