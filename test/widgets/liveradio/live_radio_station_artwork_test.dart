import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:plezy/models/liveradio/live_radio_models.dart';
import 'package:plezy/services/liveradio/live_radio_artwork_cache.dart';
import 'package:plezy/widgets/app_icon.dart';
import 'package:plezy/widgets/liveradio/live_radio_station_artwork.dart';

import '../../screens/liveradio/fake_live_radio_controllers.dart';
import '../../test_helpers/theme.dart';

const String _seededChomSvg = '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128" role="img" aria-label="CHOM 97.7">
  <title>CHOM 97.7</title>
  <rect width="128" height="128" rx="24" fill="#09090B"/>
  <rect x="6" y="6" width="116" height="116" rx="19" fill="none" stroke="#EF4444" stroke-width="4"/>
  <text x="64" y="60" text-anchor="middle" fill="#FFFFFF" font-family="system-ui, -apple-system, sans-serif" font-size="31" font-weight="900" letter-spacing="1">CHOM</text>
  <rect x="24" y="72" width="80" height="24" rx="6" fill="#EF4444"/>
  <text x="64" y="89" text-anchor="middle" fill="#FFFFFF" font-family="system-ui, -apple-system, sans-serif" font-size="15" font-weight="900" letter-spacing="1">97.7 ROCK</text>
  <text x="64" y="111" text-anchor="middle" fill="#A1A1AA" font-family="system-ui, -apple-system, sans-serif" font-size="10" font-weight="700" letter-spacing="1.6">MONTRÉAL</text>
</svg>
''';

// Valid 1x1 transparent PNG.
final Uint8List _valid1x1Png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

Finder _fallbackRadioGlyph() => find.byWidgetPredicate((w) => w is AppIcon && w.icon == Symbols.radio_rounded);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LiveRadioStationArtwork seam', () {
    testWidgets('renders seeded RadioDeck SVG logo with auth headers and caches across rebuilds', (tester) async {
      final receivedRequests = <http.Request>[];
      final cache = LiveRadioArtworkCache(
        httpClientFactory: () => MockClient((request) async {
          receivedRequests.add(request);
          return http.Response.bytes(
            utf8.encode(_seededChomSvg),
            200,
            headers: const {'content-type': 'image/svg+xml'},
          );
        }),
      );

      final discovery = FakeLiveRadioDiscoveryController(
        activeBaseUrl: 'https://radio.example.cc',
        authHeaders: const {'Authorization': 'Bearer rd_sess_test'},
      );
      addTearDown(discovery.dispose);

      const station = RadioStation(
        id: 'chom-977-montreal',
        slug: 'chom-977-montreal',
        name: 'CHOM 97.7',
        logoUrl: '/api/v1/logos/chom-977-montreal.svg',
        hlsUrl: '/api/v1/stations/chom-977-montreal/hls/index.m3u8',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [testMonoTokens]),
          home: Scaffold(
            body: LiveRadioStationArtwork(station: station, discovery: discovery, artworkCache: cache),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(receivedRequests, hasLength(1));
      expect(receivedRequests.single.url.toString(), 'https://radio.example.cc/api/v1/logos/chom-977-montreal.svg');
      expect(receivedRequests.single.headers['Authorization'], 'Bearer rd_sess_test');
      expect(find.byType(SvgPicture), findsOneWidget);
      expect(_fallbackRadioGlyph(), findsNothing);

      // Rebuilding with a new widget tree (e.g. Now Playing tick) hits memory cache synchronously without re-fetching.
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [testMonoTokens]),
          home: Scaffold(
            body: LiveRadioStationArtwork(
              key: const ValueKey('rebuilt'),
              station: station,
              discovery: discovery,
              artworkCache: cache,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(receivedRequests, hasLength(1));
      expect(find.byType(SvgPicture), findsOneWidget);
      expect(_fallbackRadioGlyph(), findsNothing);
    });

    testWidgets('renders Curator-uploaded raster PNG logo and falls back to radio glyph on HTTP error or missing URL', (
      tester,
    ) async {
      final cache = LiveRadioArtworkCache(
        httpClientFactory: () => MockClient((request) async {
          if (request.url.path.endsWith('/custom.png')) {
            return http.Response.bytes(_valid1x1Png, 200, headers: const {'content-type': 'image/png'});
          }
          return http.Response(
            '{"error":{"code":"not_found"}}',
            404,
            headers: const {'content-type': 'application/json'},
          );
        }),
      );

      final discovery = FakeLiveRadioDiscoveryController(activeBaseUrl: 'https://radio.example.cc');
      addTearDown(discovery.dispose);

      const pngStation = RadioStation(
        id: 'custom-fm',
        slug: 'custom-fm',
        name: 'Custom FM',
        logoUrl: '/api/v1/logos/custom.png',
        hlsUrl: '/api/v1/stations/custom-fm/hls/index.m3u8',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [testMonoTokens]),
          home: Scaffold(
            body: LiveRadioStationArtwork(station: pngStation, discovery: discovery, artworkCache: cache),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Image), findsOneWidget);
      expect(_fallbackRadioGlyph(), findsNothing);

      // Missing / 404 logo falls back cleanly to the monochrome radio glyph.
      const brokenStation = RadioStation(
        id: 'broken-fm',
        slug: 'broken-fm',
        name: 'Broken FM',
        logoUrl: '/api/v1/logos/missing.svg',
        hlsUrl: '/api/v1/stations/broken-fm/hls/index.m3u8',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [testMonoTokens]),
          home: Scaffold(
            body: LiveRadioStationArtwork(station: brokenStation, discovery: discovery, artworkCache: cache),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(_fallbackRadioGlyph(), findsOneWidget);
    });
  });
}
