import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/models/livetv_channel.dart';
import 'package:plezy/services/livetv/live_tv_logo_cache.dart';
import 'package:plezy/services/plex_api_cache.dart';
import 'package:plezy/services/plex_client.dart';

import '../../test_helpers/backend_client_fixtures.dart';

/// Minimal valid 1x1 transparent PNG.
final Uint8List kValid1x1Png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

final Uint8List kValidSvgBytes = Uint8List.fromList(
  utf8.encode(
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<!-- station mark -->\n'
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 32">'
    '<rect width="64" height="32" fill="#EDEDED"/>'
    '</svg>',
  ),
);

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late PlexClient plexClient;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('plezy_live_tv_logo_cache_test_');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    PlexApiCache.initialize(db);
    plexClient = testPlexClient(baseUrl: 'https://plex.example.com', token: 'secret-token');
  });

  tearDown(() async {
    plexClient.close();
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('caches raster PNG bytes to disk and serves from disk on a fresh cache instance without re-fetching', () async {
    var networkCalls = 0;
    final channel = LiveTvChannel(key: 'ch-1', callSign: 'ESPN', thumb: 'https://cdn.example.com/logos/espn.png');

    final writerCache = LiveTvLogoCache(
      cacheDirectory: tempDir,
      httpClientFactory: () => MockClient((request) async {
        networkCalls++;
        expect(request.url.toString(), 'https://cdn.example.com/logos/espn.png');
        return http.Response.bytes(kValid1x1Png, 200, headers: {'content-type': 'image/png'});
      }),
    );

    final first = await writerCache.fetch(channel);
    expect(first, isNotNull);
    expect(first!.format, LiveTvLogoFormat.raster);
    expect(first.bytes, equals(kValid1x1Png));
    expect(networkCalls, 1);

    // A brand-new instance pointed at the same cache directory must hydrate from
    // disk without issuing any network call.
    final readerCache = LiveTvLogoCache(
      cacheDirectory: tempDir,
      httpClientFactory: () => MockClient((_) async {
        networkCalls++;
        return http.Response('unexpected network hit', 500);
      }),
    );

    final fromDisk = await readerCache.fetch(channel);
    expect(fromDisk, isNotNull);
    expect(fromDisk!.format, LiveTvLogoFormat.raster);
    expect(fromDisk.bytes, equals(kValid1x1Png));
    expect(networkCalls, 1);
    expect(readerCache.peek(channel)?.bytes, equals(kValid1x1Png));
  });

  test('detects and caches SVG payloads and fetches .svg and LAN Threadfin URLs directly first', () async {
    final requestedUrls = <String>[];
    final svgChannel = LiveTvChannel(
      key: 'ch-svg',
      callSign: 'BBC1',
      thumb: 'https://cdn.example.com/logos/bbc_one.svg',
    );
    final lanChannel = LiveTvChannel(key: 'ch-lan', callSign: 'CBS', thumb: 'http://192.168.1.50:34400/images/cbs.png');

    final cache = LiveTvLogoCache(
      cacheDirectory: tempDir,
      httpClientFactory: () => MockClient((request) async {
        requestedUrls.add(request.url.toString());
        // Direct requests must not leak Plex auth tokens to external/LAN hosts.
        expect(request.headers.containsKey('X-Plex-Token'), isFalse);
        if (request.url.path.endsWith('.svg')) {
          return http.Response.bytes(kValidSvgBytes, 200, headers: {'content-type': 'image/svg+xml'});
        }
        return http.Response.bytes(kValid1x1Png, 200, headers: {'content-type': 'image/png'});
      }),
    );

    final svgData = await cache.fetch(svgChannel, client: plexClient);
    expect(svgData, isNotNull);
    expect(svgData!.format, LiveTvLogoFormat.svg);
    expect(svgData.bytes, equals(kValidSvgBytes));

    final lanData = await cache.fetch(lanChannel, client: plexClient);
    expect(lanData, isNotNull);
    expect(lanData!.format, LiveTvLogoFormat.raster);

    // Both bypassed Plex /photo/:/transcode on the first attempt.
    expect(
      requestedUrls,
      equals(['https://cdn.example.com/logos/bbc_one.svg', 'http://192.168.1.50:34400/images/cbs.png']),
    );

    // Fresh cache instance restores SVG format classification from disk.
    final freshCache = LiveTvLogoCache(
      cacheDirectory: tempDir,
      httpClientFactory: () => MockClient((_) async => http.Response('unexpected', 500)),
    );
    final diskSvg = await freshCache.fetch(svgChannel, client: plexClient);
    expect(diskSvg, isNotNull);
    expect(diskSvg!.format, LiveTvLogoFormat.svg);
    expect(diskSvg.bytes, equals(kValidSvgBytes));
  });

  test('falls back from failed Plex transcode proxy URL to direct external URL and resolves relative paths', () async {
    final requestedUrls = <String>[];
    final externalChannel = LiveTvChannel(
      key: 'ch-ext',
      callSign: 'NBC',
      thumb: 'https://epg.example.com/logos/nbc?size=hd',
    );
    final relativeChannel = LiveTvChannel(
      key: 'ch-rel',
      callSign: 'FOX',
      serverId: 'server-1',
      thumb: '/library/metadata/99/thumb/123',
    );

    final cache = LiveTvLogoCache(
      cacheDirectory: tempDir,
      httpClientFactory: () => MockClient((request) async {
        final url = request.url.toString();
        requestedUrls.add(url);

        if (url.startsWith('https://plex.example.com/photo/:/transcode') && url.contains('epg.example.com')) {
          // Simulate PMS /photo/:/transcode failing on an external EPG logo (e.g. SVG without .svg suffix or CDN block).
          return http.Response('Bad Gateway', 502);
        }
        if (url == 'https://epg.example.com/logos/nbc?size=hd') {
          return http.Response.bytes(kValidSvgBytes, 200, headers: {'content-type': 'text/plain'});
        }
        if (url.startsWith('https://plex.example.com/photo/:/transcode') &&
            url.contains('%2Flibrary%2Fmetadata%2F99')) {
          expect(request.headers['X-Plex-Token'], 'secret-token');
          return http.Response.bytes(kValid1x1Png, 200, headers: {'content-type': 'image/png'});
        }
        return http.Response('Not Found', 404);
      }),
    );

    final fallbackResult = await cache.fetch(externalChannel, client: plexClient);
    expect(fallbackResult, isNotNull);
    expect(fallbackResult!.format, LiveTvLogoFormat.svg);
    expect(requestedUrls.length, 2);
    expect(requestedUrls[0], startsWith('https://plex.example.com/photo/:/transcode'));
    expect(requestedUrls[1], 'https://epg.example.com/logos/nbc?size=hd');

    final relativeResult = await cache.fetch(relativeChannel, client: plexClient);
    expect(relativeResult, isNotNull);
    expect(relativeResult!.format, LiveTvLogoFormat.raster);
  });

  test('rejects HTML error pages without poisoning disk cache and enforces short-lived negative cache TTL', () async {
    var now = DateTime.utc(2026, 5, 1, 12, 0);
    var attempts = 0;
    var serveValidPng = false;
    final channel = LiveTvChannel(key: 'ch-broken', callSign: 'CNN', thumb: 'https://cdn.example.com/logos/cnn.png');

    final cache = LiveTvLogoCache(
      cacheDirectory: tempDir,
      clock: () => now,
      negativeCacheTtl: const Duration(minutes: 5),
      httpClientFactory: () => MockClient((_) async {
        attempts++;
        if (!serveValidPng) {
          // Misconfigured upstream returning HTTP 200 with HTML + inline SVG icon and image/png header.
          return http.Response(
            '<html><body><svg viewBox="0 0 10 10"></svg>404 Not Found</body></html>',
            200,
            headers: {'content-type': 'image/png'},
          );
        }
        return http.Response.bytes(kValid1x1Png, 200, headers: {'content-type': 'image/png'});
      }),
    );

    final failed = await cache.fetch(channel);
    expect(failed, isNull);
    expect(attempts, 1);

    // Disk directory must remain completely free of poisoned .logo entries.
    final diskFiles = tempDir.listSync().whereType<File>().toList();
    expect(diskFiles, isEmpty);

    // Within the 5-minute negative cache window, scrolling EPG rows does not re-hit the network.
    serveValidPng = true;
    now = now.add(const Duration(minutes: 2));
    expect(await cache.fetch(channel), isNull);
    expect(attempts, 1);

    // After the 5-minute TTL expires, the channel retries and recovers.
    now = now.add(const Duration(minutes: 4));
    final recovered = await cache.fetch(channel);
    expect(recovered, isNotNull);
    expect(recovered!.format, LiveTvLogoFormat.raster);
    expect(attempts, 2);
  });

  test('deduplicates concurrent in-flight requests for the same channel', () async {
    var networkCalls = 0;
    final gate = Completer<http.Response>();
    final channel = LiveTvChannel(key: 'ch-dedup', callSign: 'HBO', thumb: 'https://cdn.example.com/logos/hbo.png');

    final cache = LiveTvLogoCache(
      cacheDirectory: tempDir,
      httpClientFactory: () => MockClient((_) {
        networkCalls++;
        return gate.future;
      }),
    );

    final f1 = cache.fetch(channel);
    final f2 = cache.fetch(channel);
    final f3 = cache.fetch(channel);

    gate.complete(http.Response.bytes(kValid1x1Png, 200, headers: {'content-type': 'image/png'}));
    final results = await Future.wait([f1, f2, f3]);

    expect(networkCalls, 1);
    expect(results.every((r) => r != null && r.format == LiveTvLogoFormat.raster), isTrue);
  });

  test('aborts oversized responses before buffering past 4 MiB cap', () async {
    final declaredHugeChannel = LiveTvChannel(
      key: 'ch-huge-header',
      callSign: 'BIG1',
      thumb: 'https://cdn.example.com/logos/big1.png',
    );
    final chunkedHugeChannel = LiveTvChannel(
      key: 'ch-huge-stream',
      callSign: 'BIG2',
      thumb: 'https://cdn.example.com/logos/big2.png',
    );

    var chunksEmitted = 0;
    final cache = LiveTvLogoCache(
      cacheDirectory: tempDir,
      httpClientFactory: () => MockClient.streaming((request, _) async {
        if (request.url.path.endsWith('big1.png')) {
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            200,
            contentLength: 10 << 20,
            headers: {'content-type': 'image/png'},
          );
        }
        // Stream 1 MiB chunks without Content-Length; cache must abort once > 4 MiB.
        Stream<List<int>> oversizedStream() async* {
          final chunk = Uint8List(1 << 20);
          for (var i = 0; i < 8; i++) {
            chunksEmitted++;
            yield chunk;
          }
        }

        return http.StreamedResponse(oversizedStream(), 200, headers: {'content-type': 'image/png'});
      }),
    );

    expect(await cache.fetch(declaredHugeChannel), isNull);
    expect(await cache.fetch(chunkedHugeChannel), isNull);
    expect(chunksEmitted, lessThanOrEqualTo(5));
    expect(tempDir.listSync().whereType<File>(), isEmpty);
  });

  test('enforces bounded memory LRU and bounded disk entry pruning', () async {
    final ch1 = LiveTvChannel(key: 'ch-1', callSign: 'A', thumb: 'https://cdn.example.com/1.png');
    final ch2 = LiveTvChannel(key: 'ch-2', callSign: 'B', thumb: 'https://cdn.example.com/2.png');
    final ch3 = LiveTvChannel(key: 'ch-3', callSign: 'C', thumb: 'https://cdn.example.com/3.png');

    final cache = LiveTvLogoCache(
      cacheDirectory: tempDir,
      maxMemoryEntries: 2,
      maxDiskEntries: 2,
      httpClientFactory: () => MockClient((_) async {
        return http.Response.bytes(kValid1x1Png, 200, headers: {'content-type': 'image/png'});
      }),
    );

    await cache.fetch(ch1);
    await cache.fetch(ch2);
    // Refresh ch1 recency via peek so ch2 becomes the LRU entry.
    expect(cache.peek(ch1), isNotNull);
    await cache.fetch(ch3);

    expect(cache.peek(ch1), isNotNull);
    expect(cache.peek(ch3), isNotNull);
    expect(cache.peek(ch2), isNull);

    final diskLogos = tempDir.listSync().whereType<File>().where((f) => f.path.endsWith('.logo')).toList();
    expect(diskLogos.length, lessThanOrEqualTo(2));
  });
}
