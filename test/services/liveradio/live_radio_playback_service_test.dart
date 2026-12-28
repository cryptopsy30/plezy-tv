import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:os_media_controls/os_media_controls.dart';
import 'package:plezy/media/media_item.dart';
import 'package:plezy/media/media_server_client.dart';
import 'package:plezy/models/audio_channel_limit.dart';
import 'package:plezy/models/liveradio/live_radio_models.dart';
import 'package:plezy/mpv/models.dart';
import 'package:plezy/mpv/player/audio_rendering_mode.dart';
import 'package:plezy/mpv/player/player.dart';
import 'package:plezy/mpv/player/player_state.dart';
import 'package:plezy/mpv/player/player_streams.dart';
import 'package:plezy/services/liveradio/live_radio_artwork_cache.dart';
import 'package:plezy/services/liveradio/live_radio_discovery_service.dart';
import 'package:plezy/services/liveradio/live_radio_playback_service.dart';
import 'package:plezy/services/media_controls_manager.dart';
import 'package:plezy/services/playback_coordinator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LiveRadioPlaybackService catalog, filtering, search & favorites sync', () {
    test(
      'loads catalog in parallel, filters by all/favorites/recent/region/tag + searchQuery, and union-pushes anonymous favorites once on auth',
      () async {
        var authenticated = false;
        final serverFavorites = <String>{'st-2'};
        final putFavoriteCalls = <String>[];

        final prefs = InMemoryLiveRadioPrefsStore();
        await prefs.writeRecentStationIds('p1', const ['st-3', 'st-1']);
        await prefs.writeLastPlayedStationId('p1', 'st-3');

        final discovery = LiveRadioDiscoveryService(
          profileId: 'p1',
          prefsStore: prefs,
          defaultBuildUrl: 'https://radio.example.com',
          httpClientFactory: () => MockClient((request) async {
            final path = request.url.path;
            if (path == '/api/v1/auth/me') {
              return http.Response(
                jsonEncode({
                  'service': 'radiodeck',
                  'role': authenticated ? 'token' : 'listener',
                  'authenticated': authenticated,
                  'requireAuthForListening': false,
                  'timeshiftWindowSeconds': 1800,
                  'userKey': authenticated ? 'plex:u1' : '',
                }),
                200,
              );
            }
            if (path == '/api/v1/stations') {
              return http.Response.bytes(
                utf8.encode(
                  jsonEncode({
                    'stations': [
                      {
                        'id': 'st-1',
                        'slug': 'ici-premiere',
                        'name': 'ICI Première',
                        'region': 'Montréal',
                        'tags': ['talk', 'francophone'],
                        'hlsUrl': '/api/v1/stations/st-1/hls/index.m3u8',
                      },
                      {
                        'id': 'st-2',
                        'slug': 'chom-977',
                        'name': 'CHOM 97.7',
                        'region': 'Montréal',
                        'tags': ['rock'],
                        'hlsUrl': '/api/v1/stations/st-2/hls/index.m3u8',
                        'nowPlaying': {
                          'id': 10,
                          'rawTitle': 'Rush - Tom Sawyer',
                          'artist': 'Rush',
                          'title': 'Tom Sawyer',
                        },
                      },
                      {
                        'id': 'st-3',
                        'slug': 'ckrl-891',
                        'name': 'CKRL 89.1',
                        'region': 'Québec',
                        'tags': ['indie', 'francophone'],
                        'hlsUrl': '/api/v1/stations/st-3/hls/index.m3u8',
                      },
                    ],
                  }),
                ),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            if (path == '/api/v1/regions') {
              return http.Response.bytes(
                utf8.encode(
                  jsonEncode({
                    'regions': [
                      {'region': 'Montréal', 'stationCount': 2},
                      {'region': 'Québec', 'stationCount': 1},
                    ],
                  }),
                ),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            if (path == '/api/v1/tags') {
              return http.Response(
                jsonEncode({
                  'tags': [
                    {'tag': 'francophone', 'stationCount': 2},
                    {'tag': 'rock', 'stationCount': 1},
                  ],
                }),
                200,
              );
            }
            if (request.method == 'GET' && path == '/api/v1/favorites') {
              return http.Response(jsonEncode({'stationIds': serverFavorites.toList()}), 200);
            }
            if (request.method == 'PUT' && path.startsWith('/api/v1/favorites/')) {
              final id = path.substring('/api/v1/favorites/'.length);
              putFavoriteCalls.add(id);
              serverFavorites.add(id);
              return http.Response(jsonEncode({'stationId': id, 'favorite': true}), 200);
            }
            if (request.method == 'DELETE' && path.startsWith('/api/v1/favorites/')) {
              final id = path.substring('/api/v1/favorites/'.length);
              serverFavorites.remove(id);
              return http.Response(jsonEncode({'stationId': id, 'favorite': false}), 200);
            }
            return http.Response('not found', 404);
          }),
        );
        addTearDown(discovery.dispose);

        await discovery.refresh();

        final playback = LiveRadioPlaybackService(
          discovery: discovery,
          coordinator: PlaybackCoordinator.forTesting(),
          prefsStore: prefs,
          mediaControlsFactory: null,
        );
        addTearDown(playback.dispose);

        await playback.loadCatalog();

        expect(playback.stations, hasLength(3));
        expect(playback.regions, hasLength(2));
        expect(playback.tags, hasLength(2));
        expect(playback.lastPlayedStation?.id, 'st-3');

        // Anonymous favorite stored locally per profile.
        expect(playback.favoriteStationIds, isEmpty);
        await playback.toggleFavorite('st-1');
        expect(playback.isFavorite('st-1'), isTrue);
        expect(await prefs.readLocalFavorites('p1'), ['st-1']);

        // Filter: favorites
        playback.setFilter(LiveRadioFilterKind.favorites);
        expect(playback.filteredStations.map((s) => s.id), ['st-1']);

        // Filter: recent (ordered by recentStationIds: st-3, then st-1)
        playback.setFilter(LiveRadioFilterKind.recent);
        expect(playback.filteredStations.map((s) => s.id), ['st-3', 'st-1']);

        // Filter: region
        playback.setFilter(LiveRadioFilterKind.region, region: 'Montréal');
        expect(playback.filteredStations.map((s) => s.id), ['st-1', 'st-2']);

        // Filter: tag + searchQuery matching nowPlaying.displayTitle
        playback.setFilter(LiveRadioFilterKind.all);
        playback.setSearchQuery('tom sawyer');
        expect(playback.filteredStations.map((s) => s.id), ['st-2']);

        playback.setSearchQuery('');
        playback.setFilter(LiveRadioFilterKind.tag, tag: 'francophone');
        expect(playback.filteredStations.map((s) => s.id), ['st-1', 'st-3']);

        // Transition to authenticated: union-pushes anonymous favorite `st-1` once!
        authenticated = true;
        await discovery.refresh();
        await playback.loadCatalog(forceRefresh: true);

        expect(putFavoriteCalls, ['st-1']);
        expect(playback.favoriteStationIds, {'st-1', 'st-2'});

        // Unfavoriting `st-1` on the server and reloading must NOT re-push `st-1` a second time.
        await playback.toggleFavorite('st-1');
        expect(playback.isFavorite('st-1'), isFalse);
        await playback.loadCatalog(forceRefresh: true);
        expect(putFavoriteCalls, ['st-1']);
        expect(playback.favoriteStationIds, {'st-2'});
      },
    );
  });

  group('LiveRadioPlaybackService playback, coordinator, SSE, timeshift, MediaSession & sleep timer', () {
    test(
      'tuneStation claims radio, caps recents to 20, streams SSE trackLog + MediaSession metadata, seeks timeshift buffer, and tears down on claimVideo',
      () async {
        final sseCtrl = StreamController<List<int>>.broadcast();
        addTearDown(sseCtrl.close);
        var reportedBufferSeconds = 300.0;

        final prefs = InMemoryLiveRadioPrefsStore();
        await prefs.writeVolume('p1', 72.0);
        await prefs.writeRecentStationIds('p1', [for (var i = 1; i <= 20; i++) 'old-$i']);
        await prefs.writeCustomUrl('p1', 'https://radio.example.com');
        await prefs.writeCustomToken('p1', 'rd_sess_live');

        final discovery = LiveRadioDiscoveryService(
          profileId: 'p1',
          prefsStore: prefs,
          httpClientFactory: () => _FakeSseCapableHttpClient((request) async {
            final path = request.url.path;
            if (path == '/api/v1/events') {
              return http.StreamedResponse(sseCtrl.stream, 200, headers: {'content-type': 'text/event-stream'});
            }
            if (path == '/api/v1/auth/me') {
              return _jsonStreamResponse({
                'service': 'radiodeck',
                'role': 'token',
                'authenticated': true,
                'requireAuthForListening': true,
                'timeshiftWindowSeconds': 1800,
                'userKey': 'plex:u1',
              });
            }
            if (path == '/api/v1/stations') {
              return _jsonStreamResponse({
                'stations': [
                  {
                    'id': 'st-1',
                    'slug': 'ici-musique',
                    'name': 'ICI Musique',
                    'region': 'Montréal',
                    'logoUrl': '/api/v1/logos/ici.png',
                    'hlsUrl': '/api/v1/stations/st-1/hls/index.m3u8',
                  },
                  {
                    'id': 'st-2',
                    'slug': 'chom',
                    'name': 'CHOM 97.7',
                    'region': 'Montréal',
                    'logoUrl': '/api/v1/logos/chom.png',
                    'hlsUrl': '/api/v1/stations/st-2/hls/index.m3u8',
                  },
                ],
              });
            }
            if (path == '/api/v1/regions') return _jsonStreamResponse({'regions': []});
            if (path == '/api/v1/tags') return _jsonStreamResponse({'tags': []});
            if (path == '/api/v1/favorites') return _jsonStreamResponse({'stationIds': []});
            if (path == '/api/v1/stations/st-1/tracks') {
              return _jsonStreamResponse({
                'stationId': 'st-1',
                'nowPlaying': {
                  'id': 1,
                  'rawTitle': 'Coeur de pirate - Comme des enfants',
                  'artist': 'Coeur de pirate',
                  'title': 'Comme des enfants',
                },
                'tracks': [
                  {
                    'id': 1,
                    'rawTitle': 'Coeur de pirate - Comme des enfants',
                    'artist': 'Coeur de pirate',
                    'title': 'Comme des enfants',
                  },
                ],
              });
            }
            if (path == '/api/v1/stations/st-1/buffer') {
              return _jsonStreamResponse({
                'active': true,
                'windowSeconds': 1800,
                'bufferedSeconds': reportedBufferSeconds,
                'activeStreamId': 'sm-1',
              });
            }
            return _jsonStreamResponse({
              'error': {'code': 'not_found', 'message': 'Not found'},
            }, statusCode: 404);
          }),
        );
        addTearDown(discovery.dispose);
        await discovery.refresh();

        final coordinator = PlaybackCoordinator.forTesting();
        var musicStopped = 0;
        var videoExited = 0;
        Future<void> stopMusic() async => musicStopped++;
        Future<void> shutdownVideo() async {}
        Future<bool> exitVideo() async {
          videoExited++;
          coordinator.unregisterVideoSession(shutdownVideo);
          return true;
        }

        coordinator.registerMusicSession(stopAndDispose: stopMusic);
        coordinator.registerVideoSession(shutdown: shutdownVideo, stopAndExit: exitVideo);

        final createdPlayers = <_FakeRadioPlayer>[];
        final createdControls = <_FakeRadioMediaControls>[];

        final playback = LiveRadioPlaybackService(
          discovery: discovery,
          coordinator: coordinator,
          prefsStore: prefs,
          bufferPollInterval: const Duration(milliseconds: 50),
          audioPlayerFactory: () {
            final p = _FakeRadioPlayer();
            createdPlayers.add(p);
            return p;
          },
          mediaControlsFactory: () {
            final c = _FakeRadioMediaControls();
            createdControls.add(c);
            return c;
          },
        );
        addTearDown(playback.dispose);

        await playback.loadCatalog();
        final st1 = playback.stations.first;

        await playback.tuneStation(st1);
        // Allow async initial track/buffer fetch & SSE listener setup to settle.
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(musicStopped, 1);
        expect(videoExited, 1);
        expect(playback.isPlaying, isTrue);
        expect(playback.hasActiveSession, isTrue);
        expect(playback.currentStation?.id, 'st-1');
        expect(playback.lastPlayedStation?.id, 'st-1');
        expect(playback.recentStationIds, hasLength(20));
        expect(playback.recentStationIds.first, 'st-1');
        expect(playback.recentStationIds.contains('old-20'), isFalse);

        final player = createdPlayers.single;
        final controls = createdControls.single;
        expect(player.volumes.first, 72.0);
        expect(player.openedMedia.single.uri, 'https://radio.example.com/api/v1/stations/st-1/hls/index.m3u8');
        expect(player.openedMedia.single.headers, {'Authorization': 'Bearer rd_sess_live'});
        expect(controls.backgroundModes.last, isTrue);

        // Initial metadata before/after track fetch:
        expect(playback.currentNowPlaying?.displayTitle, 'Coeur de pirate — Comme des enfants');
        expect(playback.trackLog, hasLength(1));
        expect(controls.metadataUpdates.last.title, 'Coeur de pirate — Comme des enfants');
        expect(controls.metadataUpdates.last.artist, 'ICI Musique');
        expect(controls.metadataUpdates.last.artworkUrl, 'https://radio.example.com/api/v1/logos/ici.png');

        // SSE live updates for both active station (`st-1`) and catalog station (`st-2`):
        sseCtrl.add(
          utf8.encode(
            'event: now_playing\n'
            'data: {"stationId":"st-1","id":2,"rawTitle":"Daniel Bélanger - Rêver mieux","artist":"Daniel Bélanger","title":"Rêver mieux"}\n\n'
            'event: now_playing\n'
            'data: {"stationId":"st-2","id":9,"rawTitle":"Led Zeppelin - Kashmir","artist":"Led Zeppelin","title":"Kashmir"}\n\n',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(playback.currentNowPlaying?.displayTitle, 'Daniel Bélanger — Rêver mieux');
        expect(playback.trackLog.map((t) => t.id), [2, 1]);
        expect(playback.stations.firstWhere((s) => s.id == 'st-2').nowPlaying?.displayTitle, 'Led Zeppelin — Kashmir');
        expect(controls.metadataUpdates.last.title, 'Daniel Bélanger — Rêver mieux');
        expect(controls.metadataUpdates.last.artist, 'ICI Musique');

        // Timeshift buffer math & clamping:
        expect(playback.bufferedDuration, const Duration(seconds: 300));
        expect(playback.offsetFromLiveEdge, Duration.zero);
        expect(playback.isAtLiveEdge, isTrue);

        await playback.seekRelative(const Duration(seconds: -3));
        expect(playback.offsetFromLiveEdge, const Duration(seconds: 3));
        expect(playback.isAtLiveEdge, isTrue); // <= 4s threshold
        expect(player.seeks.last, const Duration(seconds: 297));

        await playback.seekRelative(const Duration(seconds: -15));
        expect(playback.offsetFromLiveEdge, const Duration(seconds: 18));
        expect(playback.isAtLiveEdge, isFalse);
        expect(player.seeks.last, const Duration(seconds: 282));

        await playback.seekToOffsetFromLive(const Duration(seconds: 999));
        expect(playback.offsetFromLiveEdge, const Duration(seconds: 300));
        expect(player.seeks.last, Duration.zero);

        await playback.jumpToLiveEdge();
        expect(playback.offsetFromLiveEdge, Duration.zero);
        expect(playback.isAtLiveEdge, isTrue);
        expect(player.seeks.last, const Duration(seconds: 300));

        // Periodic buffer poll refreshes bufferedDuration:
        reportedBufferSeconds = 360.0;
        await Future<void>.delayed(const Duration(milliseconds: 70));
        expect(playback.bufferedDuration, const Duration(seconds: 360));

        // MediaSession control events (pause, play, skip backward -15s):
        controls.eventsCtrl.add(const PauseEvent());
        await Future<void>.delayed(Duration.zero);
        expect(playback.status, LiveRadioPlaybackStatus.paused);

        controls.eventsCtrl.add(const PlayEvent());
        await Future<void>.delayed(Duration.zero);
        expect(playback.status, LiveRadioPlaybackStatus.playing);

        controls.eventsCtrl.add(const SkipBackwardEvent(null));
        await Future<void>.delayed(Duration.zero);
        expect(playback.offsetFromLiveEdge, const Duration(seconds: 15));

        // Coordinator claimVideo stops & disposes the radio player & clears OS MediaSession:
        await coordinator.claimVideo();
        expect(playback.status, LiveRadioPlaybackStatus.idle);
        expect(playback.currentStation, isNull);
        expect(playback.lastPlayedStation?.id, 'st-1');
        expect(player.disposed, isTrue);
        expect(controls.cleared, isTrue);
      },
    );

    test('Android hardware media keys route play/pause, -15s/+15s, and sleep timer stops session at zero', () {
      fakeAsync((async) {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() {
          debugDefaultTargetPlatformOverride = null;
        });

        final prefs = InMemoryLiveRadioPrefsStore();
        final discovery = LiveRadioDiscoveryService(
          profileId: 'p-sleep',
          prefsStore: prefs,
          defaultBuildUrl: 'https://radio.example.com',
          httpClientFactory: () => _FakeSseCapableHttpClient((request) async {
            final path = request.url.path;
            if (path == '/api/v1/events') {
              return http.StreamedResponse(const Stream<List<int>>.empty(), 200);
            }
            if (path == '/api/v1/auth/me') {
              return _jsonStreamResponse({
                'service': 'radiodeck',
                'authenticated': false,
                'requireAuthForListening': false,
                'timeshiftWindowSeconds': 1800,
              });
            }
            if (path == '/api/v1/stations/st-1/tracks') {
              return _jsonStreamResponse({'stationId': 'st-1', 'tracks': []});
            }
            if (path == '/api/v1/stations/st-1/buffer') {
              return _jsonStreamResponse({'active': true, 'windowSeconds': 1800, 'bufferedSeconds': 120.0});
            }
            return _jsonStreamResponse({});
          }),
        );
        addTearDown(discovery.dispose);

        final player = _FakeRadioPlayer();
        final controls = _FakeRadioMediaControls();
        final playback = LiveRadioPlaybackService(
          discovery: discovery,
          coordinator: PlaybackCoordinator.forTesting(),
          prefsStore: prefs,
          audioPlayerFactory: () => player,
          mediaControlsFactory: () => controls,
        );
        addTearDown(playback.dispose);

        unawaited(discovery.refresh());
        async.flushMicrotasks();

        const station = RadioStation(
          id: 'st-1',
          slug: 'ici',
          name: 'ICI',
          region: 'Montréal',
          hlsUrl: '/api/v1/stations/st-1/hls/index.m3u8',
        );
        unawaited(playback.tuneStation(station));
        async.flushMicrotasks();

        expect(playback.isPlaying, isTrue);
        expect(playback.bufferedDuration, const Duration(seconds: 120));

        // Hardware rewind key (-15s) on Android:
        HardwareKeyboard.instance.handleKeyEvent(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.mediaRewind,
            logicalKey: LogicalKeyboardKey.mediaRewind,
            timeStamp: Duration.zero,
          ),
        );
        HardwareKeyboard.instance.handleKeyEvent(
          const KeyUpEvent(
            physicalKey: PhysicalKeyboardKey.mediaRewind,
            logicalKey: LogicalKeyboardKey.mediaRewind,
            timeStamp: Duration.zero,
          ),
        );
        async.flushMicrotasks();
        expect(playback.offsetFromLiveEdge, const Duration(seconds: 15));

        // Sleep timer countdown 3s -> 2s -> 1s -> stops playback!
        playback.setSleepTimer(const Duration(seconds: 3));
        expect(playback.sleepTimerPreset, const Duration(seconds: 3));
        expect(playback.sleepTimerRemaining, const Duration(seconds: 3));

        async.elapse(const Duration(seconds: 1));
        expect(playback.sleepTimerRemaining, const Duration(seconds: 2));
        expect(playback.isPlaying, isTrue);

        async.elapse(const Duration(seconds: 1));
        expect(playback.sleepTimerRemaining, const Duration(seconds: 1));

        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(playback.sleepTimerRemaining, isNull);
        expect(playback.sleepTimerPreset, isNull);
        expect(playback.status, LiveRadioPlaybackStatus.idle);
        expect(player.disposed, isTrue);
      });
    });

    test('discovery activeBaseUrl change clears and reloads catalog from the new server', () async {
      final prefs = InMemoryLiveRadioPrefsStore();
      final discovery = LiveRadioDiscoveryService(
        profileId: 'p-switch',
        prefsStore: prefs,
        defaultBuildUrl: 'https://radio-one.example.com',
        httpClientFactory: () => MockClient((request) async {
          if (request.url.path == '/api/v1/auth/me') {
            return http.Response(
              jsonEncode({
                'service': 'radiodeck',
                'authenticated': false,
                'requireAuthForListening': false,
                'timeshiftWindowSeconds': 1800,
              }),
              200,
            );
          }
          if (request.url.path == '/api/v1/stations') {
            final isTwo = request.url.host == 'radio-two.example.com';
            return http.Response(
              jsonEncode({
                'stations': [
                  {
                    'id': isTwo ? 'two-1' : 'one-1',
                    'slug': isTwo ? 'two' : 'one',
                    'name': isTwo ? 'Server Two FM' : 'Server One FM',
                    'hlsUrl': '/api/v1/stations/${isTwo ? 'two-1' : 'one-1'}/hls/index.m3u8',
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.path == '/api/v1/regions') return http.Response(jsonEncode({'regions': []}), 200);
          if (request.url.path == '/api/v1/tags') return http.Response(jsonEncode({'tags': []}), 200);
          return http.Response('not found', 404);
        }),
      );
      addTearDown(discovery.dispose);
      await discovery.refresh();

      final playback = LiveRadioPlaybackService(
        discovery: discovery,
        coordinator: PlaybackCoordinator.forTesting(),
        prefsStore: prefs,
        mediaControlsFactory: null,
      );
      addTearDown(playback.dispose);

      await playback.loadCatalog();
      expect(playback.stations.map((s) => s.id), ['one-1']);

      await discovery.testAndSaveCustomServer(baseUrl: 'https://radio-two.example.com');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(playback.stations.map((s) => s.id), ['two-1']);
    });

    test(
      'publishes authenticated rasterized PNG artwork bytes to Android OS media controls for SVG station logos',
      () async {
        const channel = MethodChannel('com.edde746.os_media_controls/methods');
        final methodCalls = <MethodCall>[];
        final previousPlatform = debugDefaultTargetPlatformOverride;
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final artworkPublished = Completer<void>();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
          call,
        ) async {
          methodCalls.add(call);
          if (call.method == 'setMetadata') {
            final args = call.arguments as Map<Object?, Object?>?;
            if (args != null && args['artwork'] != null && !artworkPublished.isCompleted) {
              artworkPublished.complete();
            }
          }
          return null;
        });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
          debugDefaultTargetPlatformOverride = previousPlatform;
        });

        const chomSvg =
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128">'
            '<rect width="128" height="128" rx="24" fill="#09090B"/>'
            '<text x="64" y="68" text-anchor="middle" fill="#FFFFFF" font-size="30">CHOM</text>'
            '</svg>';

        final logoAuthHeaders = <String?>[];
        final prefs = InMemoryLiveRadioPrefsStore();
        await prefs.writeCustomUrl('p-art', 'https://radio.example.com');
        await prefs.writeCustomToken('p-art', 'rd_sess_live');

        http.Client buildMockHttp() => _FakeSseCapableHttpClient((request) async {
          final path = request.url.path;
          if (path == '/api/v1/auth/me') {
            return _jsonStreamResponse({
              'service': 'radiodeck',
              'authenticated': true,
              'requireAuthForListening': true,
              'timeshiftWindowSeconds': 1800,
              'userKey': 'plex:u1',
            });
          }
          if (path == '/api/v1/events') {
            return http.StreamedResponse(const Stream<List<int>>.empty(), 200);
          }
          if (path == '/api/v1/stations/chom/tracks') {
            return _jsonStreamResponse({'stationId': 'chom', 'tracks': []});
          }
          if (path == '/api/v1/stations/chom/buffer') {
            return _jsonStreamResponse({'active': true, 'windowSeconds': 1800, 'bufferedSeconds': 60.0});
          }
          if (path == '/api/v1/logos/chom-977-montreal.svg') {
            logoAuthHeaders.add(request.headers['Authorization']);
            return http.StreamedResponse(
              Stream.value(utf8.encode(chomSvg)),
              200,
              headers: const {'content-type': 'image/svg+xml'},
            );
          }
          return _jsonStreamResponse({}, statusCode: 404);
        });

        final discovery = LiveRadioDiscoveryService(
          profileId: 'p-art',
          prefsStore: prefs,
          httpClientFactory: buildMockHttp,
        );
        addTearDown(discovery.dispose);
        await discovery.refresh();

        final artworkCache = LiveRadioArtworkCache(httpClientFactory: buildMockHttp);
        final playback = LiveRadioPlaybackService(
          discovery: discovery,
          coordinator: PlaybackCoordinator.forTesting(),
          prefsStore: prefs,
          artworkCache: artworkCache,
          audioPlayerFactory: _FakeRadioPlayer.new,
          mediaControlsFactory: MediaControlsManager.new,
        );
        addTearDown(playback.dispose);

        const station = RadioStation(
          id: 'chom',
          slug: 'chom',
          name: 'CHOM 97.7',
          region: 'Montréal',
          logoUrl: '/api/v1/logos/chom-977-montreal.svg',
          hlsUrl: '/api/v1/stations/chom/hls/index.m3u8',
        );

        await playback.tuneStation(station);
        await artworkPublished.future.timeout(const Duration(seconds: 3));

        expect(logoAuthHeaders, ['Bearer rd_sess_live']);

        final setMetadataArgs = [
          for (final call in methodCalls)
            if (call.method == 'setMetadata') call.arguments as Map<Object?, Object?>,
        ];
        expect(setMetadataArgs, isNotEmpty);
        // Never hands an unauthenticated .svg URL to Android's BitmapFactory downloader.
        expect(setMetadataArgs.map((m) => m['artworkUrl']), everyElement(isNull));

        final publishedBytes = setMetadataArgs.last['artwork'] as Uint8List?;
        expect(publishedBytes, isNotNull);
        // PNG magic signature: 89 50 4E 47 0D 0A 1A 0A.
        expect(publishedBytes!.sublist(0, 8), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      },
    );
  });
}

http.StreamedResponse _jsonStreamResponse(Map<String, Object?> body, {int statusCode = 200}) {
  return http.StreamedResponse(
    Stream.value(utf8.encode(jsonEncode(body))),
    statusCode,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

class _FakeSseCapableHttpClient extends http.BaseClient {
  final Future<http.StreamedResponse> Function(http.BaseRequest request) _handler;

  _FakeSseCapableHttpClient(this._handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => _handler(request);
}

class _FakeRadioMediaControls extends MediaControlsManager {
  final eventsCtrl = StreamController<MediaControlEvent>.broadcast(sync: true);
  final List<({String title, String artist, String? artworkUrl})> metadataUpdates = [];
  final List<bool> backgroundModes = [];
  bool cleared = false;

  @override
  Stream<MediaControlEvent> get controlEvents => eventsCtrl.stream;

  @override
  Future<void> updateMetadata({
    required MediaItem metadata,
    MediaServerClient? client,
    Duration? duration,
    Future<Uint8List?> Function(String url)? artworkBytesLoader,
  }) async {
    final artwork = client != null && metadata.thumbPath != null ? client.thumbnailUrl(metadata.thumbPath!) : null;
    metadataUpdates.add((title: metadata.title ?? '', artist: metadata.trackArtistTitle ?? '', artworkUrl: artwork));
  }

  @override
  Future<void> updatePlaybackState({
    required bool isPlaying,
    required Duration position,
    required double speed,
    bool force = false,
  }) async {}

  @override
  Future<void> setControlsEnabled({
    bool canPlayPause = false,
    bool canGoNext = false,
    bool canGoPrevious = false,
    bool canSeek = false,
    bool canStop = false,
    bool canSkip = false,
    bool canSetSpeed = false,
    bool preferSkipOverTrackButtons = false,
    Duration? skipInterval,
  }) async {}

  @override
  Future<void> setBackgroundMode(bool enabled) async {
    backgroundModes.add(enabled);
  }

  @override
  Future<void> clear() async {
    cleared = true;
  }

  @override
  void dispose() {
    eventsCtrl.close();
  }
}

class _FakeRadioPlayer implements Player {
  final playingCtrl = StreamController<bool>.broadcast(sync: true);
  final completedCtrl = StreamController<bool>.broadcast(sync: true);
  final bufferingCtrl = StreamController<bool>.broadcast(sync: true);
  final positionCtrl = StreamController<Duration>.broadcast(sync: true);
  final durationCtrl = StreamController<Duration>.broadcast(sync: true);
  final seekableCtrl = StreamController<bool>.broadcast(sync: true);
  final bufferCtrl = StreamController<Duration>.broadcast(sync: true);
  final volumeCtrl = StreamController<double>.broadcast(sync: true);
  final rateCtrl = StreamController<double>.broadcast(sync: true);
  final tracksCtrl = StreamController<Tracks>.broadcast(sync: true);
  final trackCtrl = StreamController<TrackSelection>.broadcast(sync: true);
  final logCtrl = StreamController<PlayerLog>.broadcast(sync: true);
  final errorCtrl = StreamController<PlayerError>.broadcast(sync: true);
  final audioDeviceCtrl = StreamController<AudioDevice>.broadcast(sync: true);
  final audioDevicesCtrl = StreamController<List<AudioDevice>>.broadcast(sync: true);
  final bufferRangesCtrl = StreamController<List<BufferRange>>.broadcast(sync: true);
  final playbackRestartCtrl = StreamController<void>.broadcast(sync: true);
  final backendSwitchedCtrl = StreamController<void>.broadcast(sync: true);

  late final PlayerStreams _streams = PlayerStreams(
    playing: playingCtrl.stream,
    completed: completedCtrl.stream,
    buffering: bufferingCtrl.stream,
    position: positionCtrl.stream,
    duration: durationCtrl.stream,
    seekable: seekableCtrl.stream,
    buffer: bufferCtrl.stream,
    volume: volumeCtrl.stream,
    rate: rateCtrl.stream,
    tracks: tracksCtrl.stream,
    track: trackCtrl.stream,
    log: logCtrl.stream,
    error: errorCtrl.stream,
    audioDevice: audioDeviceCtrl.stream,
    audioDevices: audioDevicesCtrl.stream,
    bufferRanges: bufferRangesCtrl.stream,
    playbackRestart: playbackRestartCtrl.stream,
    backendSwitched: backendSwitchedCtrl.stream,
  );

  PlayerState _state = const PlayerState();
  final List<Media> openedMedia = [];
  final List<Duration> seeks = [];
  final List<double> volumes = [];
  bool _disposed = false;

  @override
  PlayerState get state => _state;

  @override
  PlayerStreams get streams => _streams;

  @override
  Duration get currentPosition => _state.position;

  @override
  Duration? get outgoingSourcePosition => null;

  @override
  Duration get timelineOffset => Duration.zero;

  @override
  bool get audioPassthroughActive => false;

  @override
  String get playerType => 'fake_audio';

  @override
  Future<void> open(
    Media media, {
    bool play = true,
    bool isLive = false,
    List<SubtitleTrack>? externalSubtitles,
    Duration? timelineDuration,
    Duration timelineOffset = Duration.zero,
  }) async {
    openedMedia.add(media);
    _state = _state.copyWith(playing: play);
    playingCtrl.add(play);
  }

  @override
  Future<void> play() async {
    _state = _state.copyWith(playing: true);
    playingCtrl.add(true);
  }

  @override
  Future<void> pause() async {
    _state = _state.copyWith(playing: false);
    playingCtrl.add(false);
  }

  @override
  Future<void> playOrPause() => _state.playing ? pause() : play();

  @override
  Future<void> stop() async {
    _state = _state.copyWith(playing: false);
    playingCtrl.add(false);
  }

  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
    _state = _state.copyWith(position: position);
  }

  @override
  Future<void> setNext(Media? media) async {}

  @override
  Future<void> selectAudioTrack(AudioTrack track) async {}

  @override
  Future<void> selectSubtitleTrack(SubtitleTrack track) async {}

  @override
  Future<void> selectSecondarySubtitleTrack(SubtitleTrack track) async {}

  @override
  bool get supportsSecondarySubtitles => false;

  @override
  bool get detectsFpsAfterRender => false;

  @override
  bool get needsDecoderRefreshAfterDisplaySwitch => false;

  @override
  bool get providesNativeStats => false;

  @override
  Future<void> setVolume(double volume) async {
    volumes.add(volume);
    _state = _state.copyWith(volume: volume);
  }

  @override
  Future<void> setRate(double rate) async {}

  @override
  Future<void> setAudioDevice(AudioDevice device) async {}

  @override
  Future<void> setProperty(String name, String value) async {}

  @override
  Future<String?> getProperty(String name) async => null;

  @override
  Future<void> setLogLevel(String level) async {}

  @override
  Future<void> command(List<String> args) async {}

  @override
  Future<void> awaitDisplayModeSwitch({int extraDelayMs = 0}) async {}

  @override
  VideoDecoderHold? holdVideoDecoderAtPreload() => null;

  @override
  Future<void> configureSubtitleFonts() async {}

  @override
  Future<void> setAudioPassthrough(bool enabled) async {}

  @override
  Future<AudioRenderingMode?> getAudioRenderingMode() async => null;

  @override
  Future<void> setAudioNormalization(bool enabled) async {}

  @override
  Future<void> setAudioChannelLimit(
    AudioChannelLimit limit, {
    required int centerBoostDb,
    required bool normalize,
  }) async {}

  @override
  Future<bool> setVisible(bool visible, {bool restoreOnWindowVisible = false}) async => true;

  @override
  Future<void> updateFrame() async {}

  @override
  Future<bool> isHdrOutputSupported() async => false;

  @override
  Future<bool> setVideoFrameRate(
    double fps,
    int durationMs, {
    int extraDelayMs = 0,
    int videoWidth = 0,
    int videoHeight = 0,
    bool matchResolution = false,
  }) async => false;

  @override
  Future<void> clearVideoFrameRate() async {}

  @override
  Future<void> setSubtitleStyle({
    required double fontSize,
    required String textColor,
    required double borderSize,
    required String borderColor,
    required String bgColor,
    required int bgOpacity,
    int subtitlePosition = 100,
    bool bold = false,
    bool italic = false,
    bool anchorToScreen = false,
  }) async {}

  @override
  Future<void> setBoxFitMode(int mode) async {}

  @override
  Future<void> setVideoZoom(double scale) async {}

  @override
  Future<Map<String, dynamic>> getStats() async => const {};

  @override
  Future<String> runtimePlayerType() async => 'fake_audio';

  @override
  Future<bool> requestAudioFocus() async => true;

  @override
  Future<void> abandonAudioFocus() async {}

  @override
  bool get disposed => _disposed;

  @override
  Future<void> dispose({bool preserveDisplayMode = false}) async {
    _disposed = true;
    await Future.wait<void>([
      playingCtrl.close(),
      completedCtrl.close(),
      bufferingCtrl.close(),
      positionCtrl.close(),
      durationCtrl.close(),
      seekableCtrl.close(),
      bufferCtrl.close(),
      volumeCtrl.close(),
      rateCtrl.close(),
      tracksCtrl.close(),
      trackCtrl.close(),
      logCtrl.close(),
      errorCtrl.close(),
      audioDeviceCtrl.close(),
      audioDevicesCtrl.close(),
      bufferRangesCtrl.close(),
      playbackRestartCtrl.close(),
      backendSwitchedCtrl.close(),
    ]);
  }
}
