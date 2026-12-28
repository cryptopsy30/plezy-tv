import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plezy/models/liveradio/live_radio_models.dart';
import 'package:plezy/services/liveradio/radio_deck_client.dart';

void main() {
  group('RadioDeckClient auth, session exchange, URL helpers & error envelope', () {
    test('normalizes baseUrl, builds bearer authHeaders, and resolves relative/absolute URLs', () {
      final authed = RadioDeckClient(
        baseUrl: 'https://radio.example.com///',
        bearerToken: '  rd_sess_abc123  ',
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(authed.baseUrl, 'https://radio.example.com');
      expect(authed.authHeaders, {'Authorization': 'Bearer rd_sess_abc123'});
      expect(authed.resolveUrl('/api/v1/logos/ici.png'), 'https://radio.example.com/api/v1/logos/ici.png');
      expect(authed.resolveUrl('api/v1/logos/ici.png'), 'https://radio.example.com/api/v1/logos/ici.png');
      expect(authed.resolveUrl('https://cdn.example.org/logo.png'), 'https://cdn.example.org/logo.png');

      const station = RadioStation(
        id: 'st-1',
        slug: 'ici-musique',
        name: 'ICI Musique',
        hlsUrl: '/api/v1/stations/st-1/hls/index.m3u8',
      );
      expect(authed.resolveHlsUrl(station), 'https://radio.example.com/api/v1/stations/st-1/hls/index.m3u8');

      final anon = RadioDeckClient(
        baseUrl: 'https://radio.example.com',
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(anon.authHeaders, isEmpty);
    });

    test('fetchAuthMe, exchangePlexSession, and revokeCurrentSession send expected wire requests', () async {
      final recorded = <http.Request>[];
      final mockHttp = MockClient((request) async {
        recorded.add(request);
        if (request.method == 'GET' && request.url.path == '/api/v1/auth/me') {
          return http.Response(
            jsonEncode({
              'service': 'radiodeck',
              'role': 'token',
              'authenticated': true,
              'requireAuthForListening': true,
              'curatorConfigured': true,
              'plexAuthEnabled': true,
              'plexServerMachineId': 'machine-xyz',
              'timeshiftWindowSeconds': 1800,
              'userKey': 'plex:user-uuid-1',
            }),
            200,
          );
        }
        if (request.method == 'POST' && request.url.path == '/api/v1/sessions/plex') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body, {
            'plexToken': 'plex-secret-token',
            'clientName': 'Plezy TV',
            'deviceName': 'Living Room Fire TV',
          });
          return http.Response(
            jsonEncode({
              'sessionId': 'sess-1',
              'token': 'rd_sess_999',
              'userKey': 'plex:user-uuid-1',
              'userName': 'Alice',
              'label': 'Alice · Plezy TV (Living Room Fire TV)',
            }),
            201,
          );
        }
        if (request.method == 'DELETE' && request.url.path == '/api/v1/sessions/current') {
          expect(request.headers['Authorization'], 'Bearer rd_sess_999');
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        return http.Response('unexpected', 500);
      });

      final anonClient = RadioDeckClient(baseUrl: 'https://radio.example.com/', httpClient: mockHttp);
      final session = await anonClient.exchangePlexSession(
        plexToken: 'plex-secret-token',
        clientName: 'Plezy TV',
        deviceName: 'Living Room Fire TV',
      );
      expect(session.sessionId, 'sess-1');
      expect(session.token, 'rd_sess_999');
      expect(session.userKey, 'plex:user-uuid-1');
      expect(session.userName, 'Alice');
      expect(session.label, 'Alice · Plezy TV (Living Room Fire TV)');

      final authedClient = RadioDeckClient(
        baseUrl: 'https://radio.example.com/',
        bearerToken: session.token,
        httpClient: mockHttp,
      );
      final status = await authedClient.fetchAuthMe();
      expect(status.service, 'radiodeck');
      expect(status.authenticated, isTrue);
      expect(status.plexAuthEnabled, isTrue);
      expect(status.plexServerMachineId, 'machine-xyz');
      expect(status.userKey, 'plex:user-uuid-1');
      expect(recorded[1].headers['Authorization'], 'Bearer rd_sess_999');

      await authedClient.revokeCurrentSession();
      expect(recorded, hasLength(3));
    });

    test('parses RadioDeck error envelope into RadioDeckApiException', () async {
      final mockHttp = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'error': {'code': 'forbidden', 'message': 'Plex account does not have access to this server'},
          }),
          403,
        );
      });

      final client = RadioDeckClient(baseUrl: 'https://radio.example.com', httpClient: mockHttp);

      await expectLater(
        () => client.exchangePlexSession(plexToken: 'bad', clientName: 'Plezy TV', deviceName: 'TV'),
        throwsA(
          isA<RadioDeckApiException>()
              .having((e) => e.statusCode, 'statusCode', 403)
              .having((e) => e.code, 'code', 'forbidden')
              .having((e) => e.message, 'message', 'Plex account does not have access to this server'),
        ),
      );
    });
  });

  group('RadioDeckClient catalog, track log, buffer status, favorites & SSE events', () {
    test('fetches stations with filters, regions, tags, track log, buffer status, and mutates favorites', () async {
      final mutations = <String>[];
      final mockHttp = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/stations') {
          expect(request.url.queryParameters['q'], 'ici');
          expect(request.url.queryParameters['region'], 'Montréal');
          expect(request.url.queryParameters['tag'], 'jazz,francophone');
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'stations': [
                  {
                    'id': 'st-1',
                    'slug': 'ici-musique',
                    'name': 'ICI Musique',
                    'region': 'Montréal',
                    'tags': ['jazz', 'francophone'],
                    'hlsUrl': '/api/v1/stations/st-1/hls/index.m3u8',
                    'nowPlaying': {
                      'id': 42,
                      'rawTitle': 'Charlotte Cardin - Meaningless',
                      'artist': 'Charlotte Cardin',
                      'title': 'Meaningless',
                      'observedAt': '2026-12-27T23:00:00Z',
                    },
                  },
                ],
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.method == 'GET' && path == '/api/v1/regions') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'regions': [
                  {'region': 'Montréal', 'stationCount': 4},
                ],
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.method == 'GET' && path == '/api/v1/tags') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'tags': [
                  {'tag': 'jazz', 'stationCount': 2},
                ],
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.method == 'GET' && path == '/api/v1/stations/st-1/tracks') {
          expect(request.url.queryParameters['limit'], '25');
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'stationId': 'st-1',
                'nowPlaying': {
                  'id': 42,
                  'rawTitle': 'Charlotte Cardin - Meaningless',
                  'artist': 'Charlotte Cardin',
                  'title': 'Meaningless',
                  'observedAt': '2026-12-27T23:00:00Z',
                },
                'tracks': [
                  {
                    'id': 42,
                    'rawTitle': 'Charlotte Cardin - Meaningless',
                    'artist': 'Charlotte Cardin',
                    'title': 'Meaningless',
                    'observedAt': '2026-12-27T23:00:00Z',
                  },
                  {
                    'id': 41,
                    'rawTitle': 'Men I Trust - Show Me How',
                    'artist': 'Men I Trust',
                    'title': 'Show Me How',
                    'observedAt': '2026-12-27T22:56:00Z',
                  },
                ],
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.method == 'GET' && path == '/api/v1/stations/st-1/buffer') {
          return http.Response(
            jsonEncode({
              'active': true,
              'windowSeconds': 1800,
              'bufferedSeconds': 420.5,
              'startedAt': '2026-12-27T22:50:00Z',
              'activeStreamId': 'sm-1',
            }),
            200,
          );
        }
        if (request.method == 'GET' && path == '/api/v1/favorites') {
          return http.Response(
            jsonEncode({
              'stationIds': ['st-1', 'st-9'],
            }),
            200,
          );
        }
        if (request.method == 'PUT' && path == '/api/v1/favorites/st-2') {
          mutations.add('add:st-2');
          return http.Response(jsonEncode({'stationId': 'st-2', 'favorite': true}), 200);
        }
        if (request.method == 'DELETE' && path == '/api/v1/favorites/st-1') {
          mutations.add('remove:st-1');
          return http.Response(jsonEncode({'stationId': 'st-1', 'favorite': false}), 200);
        }
        return http.Response('unexpected $path', 500);
      });

      final client = RadioDeckClient(
        baseUrl: 'https://radio.example.com',
        bearerToken: 'rd_sess_token',
        httpClient: mockHttp,
      );

      final stations = await client.fetchStations(
        query: 'ici',
        region: 'Montréal',
        tags: const ['jazz', 'francophone'],
      );
      expect(stations, hasLength(1));
      expect(stations.first.name, 'ICI Musique');
      expect(stations.first.region, 'Montréal');
      expect(stations.first.nowPlaying?.displayTitle, 'Charlotte Cardin — Meaningless');

      final regions = await client.fetchRegions();
      expect(regions.single.region, 'Montréal');
      expect(regions.single.stationCount, 4);

      final tags = await client.fetchTags();
      expect(tags.single.tag, 'jazz');
      expect(tags.single.stationCount, 2);

      final trackResult = await client.fetchStationTracks('st-1', limit: 25);
      expect(trackResult.nowPlaying?.id, 42);
      expect(trackResult.tracks, hasLength(2));
      expect(trackResult.tracks.last.artist, 'Men I Trust');

      final buffer = await client.fetchBufferStatus('st-1');
      expect(buffer.active, isTrue);
      expect(buffer.windowSeconds, 1800);
      expect(buffer.bufferedSeconds, 420.5);

      expect(await client.fetchFavorites(), ['st-1', 'st-9']);
      await client.addFavorite('st-2');
      await client.removeFavorite('st-1');
      expect(mutations, ['add:st-2', 'remove:st-1']);
    });

    test('subscribeNowPlayingEvents parses chunked SSE frames, flat & nested payloads, and cancels cleanly', () async {
      var upstreamCancelled = false;
      late StreamController<List<int>> sseController;
      sseController = StreamController<List<int>>(
        onCancel: () {
          upstreamCancelled = true;
        },
      );

      final fakeClient = _StreamingFakeHttpClient((request) async {
        expect(request.url.path, '/api/v1/events');
        expect(request.url.queryParameters['stationId'], 'st-1');
        expect(request.headers['Accept'], 'text/event-stream');
        expect(request.headers['Authorization'], 'Bearer rd_sess_sse');
        return http.StreamedResponse(sseController.stream, 200, headers: {'content-type': 'text/event-stream'});
      });

      final client = RadioDeckClient(
        baseUrl: 'https://radio.example.com',
        bearerToken: 'rd_sess_sse',
        httpClient: fakeClient,
      );

      final received = <({String stationId, RadioNowPlaying nowPlaying})>[];
      final sub = client.subscribeNowPlayingEvents(stationId: 'st-1').listen(received.add);

      await Future<void>.delayed(Duration.zero);
      // Chunk 1: keepalive + partial now_playing frame
      sseController.add(utf8.encode(': keepalive\n\nevent: now_playing\ndata: {"stationId":"st-1",'));
      // Chunk 2: remainder of flat nowplaying.Event + nested entry frame with CRLF
      sseController.add(
        utf8.encode(
          '"rawTitle":"Arcade Fire - Wake Up","artist":"Arcade Fire","title":"Wake Up","observedAt":"2026-12-27T23:05:00Z"}\n\n'
          'event: now_playing\r\n'
          'data: {"stationId":"st-1","entry":{"id":99,"rawTitle":"Kaytranada - 10%","artist":"Kaytranada","title":"10%","observedAt":"2026-12-27T23:08:00Z"}}\r\n\r\n',
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(received, hasLength(2));
      expect(received[0].stationId, 'st-1');
      expect(received[0].nowPlaying.displayTitle, 'Arcade Fire — Wake Up');
      expect(received[1].stationId, 'st-1');
      expect(received[1].nowPlaying.id, 99);
      expect(received[1].nowPlaying.displayTitle, 'Kaytranada — 10%');

      await sub.cancel();
      expect(upstreamCancelled, isTrue);
      await sseController.close();
    });

    test('subscribeNowPlayingEvents surfaces RadioDeckApiException on HTTP 401', () async {
      final fakeClient = _StreamingFakeHttpClient((_) async {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'error': {'code': 'unauthorized', 'message': 'Invalid token'},
              }),
            ),
          ),
          401,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final client = RadioDeckClient(baseUrl: 'https://radio.example.com', httpClient: fakeClient);

      await expectLater(
        client.subscribeNowPlayingEvents(),
        emitsError(
          isA<RadioDeckApiException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.code, 'code', 'unauthorized'),
        ),
      );
    });
  });
}

class _StreamingFakeHttpClient extends http.BaseClient {
  final Future<http.StreamedResponse> Function(http.BaseRequest request) _handler;

  _StreamingFakeHttpClient(this._handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => _handler(request);
}
