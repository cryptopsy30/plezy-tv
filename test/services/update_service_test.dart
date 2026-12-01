import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:plezy/utils/media_server_http_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/services/base_shared_preferences_service.dart';
import 'package:plezy/services/livetv/apk_update_installer.dart';
import 'package:plezy/services/update_service.dart';

import '../test_helpers/prefs.dart';

void main() {
  const lastCheckKey = 'update_last_check_time';

  setUp(resetSharedPreferencesForTest);
  PackageInfo.setMockInitialValues(
    appName: 'Plezy',
    packageName: 'com.plezy.test',
    version: '1.0.0',
    buildNumber: '1',
    buildSignature: '',
  );

  test('malformed cooldown state fails open and removes the invalid value', () async {
    final prefs = await BaseSharedPreferencesService.sharedCache();
    await prefs.setString(lastCheckKey, 'not-an-instant');

    expect(await UpdateService.shouldCheckForUpdates(), isTrue);
    expect(prefs.getString(lastCheckKey), isNull);
  });

  test('future cooldown state fails open and removes the invalid value', () async {
    final prefs = await BaseSharedPreferencesService.sharedCache();
    await prefs.setString(lastCheckKey, DateTime.now().add(const Duration(days: 30)).toIso8601String());

    expect(await UpdateService.shouldCheckForUpdates(), isTrue);
    expect(prefs.getString(lastCheckKey), isNull);
  });

  test('recent valid cooldown state suppresses a duplicate check and remains stored', () async {
    final prefs = await BaseSharedPreferencesService.sharedCache();
    final recent = DateTime.now().subtract(const Duration(minutes: 5)).toIso8601String();
    await prefs.setString(lastCheckKey, recent);

    expect(await UpdateService.shouldCheckForUpdates(), isFalse);
    expect(prefs.getString(lastCheckKey), recent);
  });

  test('old valid cooldown state permits a new check', () async {
    final prefs = await BaseSharedPreferencesService.sharedCache();
    final old = DateTime.now().subtract(const Duration(days: 2)).toIso8601String();
    await prefs.setString(lastCheckKey, old);

    expect(await UpdateService.shouldCheckForUpdates(), isTrue);
    expect(prefs.getString(lastCheckKey), old);
  });

  final failedResponses = <String, Future<http.Response> Function()>{
    'timeout': () async => throw TimeoutException('request timed out'),
    'non-200 response': () async => http.Response('unavailable', 503),
    'parse failure': () async => http.Response('not-json', 200, headers: {'content-type': 'application/json'}),
  };

  for (final failure in failedResponses.entries) {
    test('a manual check reports a ${failure.key} as a failure, not as the latest version', () async {
      final client = MediaServerHttpClient(client: MockClient((_) => failure.value()));
      addTearDown(client.close);

      await expectLater(
        UpdateService.debugPerformUpdateCheck(respectCooldown: false, client: client, throwOnFailure: true),
        throwsA(anything),
      );
    });
  }

  test('a manual check that finds no newer release returns null', () async {
    final client = MediaServerHttpClient(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({'tag_name': 'v1.0.0', 'html_url': 'https://example.com', 'published_at': '2026-01-01'}),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    addTearDown(client.close);

    expect(
      await UpdateService.debugPerformUpdateCheck(respectCooldown: false, client: client, throwOnFailure: true),
      isNull,
    );
  });

  for (final failure in failedResponses.entries) {
    test('startup ${failure.key} records cooldown before request and manual check bypasses it', () async {
      final prefs = await BaseSharedPreferencesService.sharedCache();
      final cooldownAtRequest = <String?>[];
      var requestCount = 0;
      final client = MediaServerHttpClient(
        client: MockClient((_) async {
          requestCount++;
          cooldownAtRequest.add(prefs.getString(lastCheckKey));
          return failure.value();
        }),
      );
      addTearDown(client.close);

      expect(await UpdateService.debugPerformUpdateCheck(respectCooldown: true, client: client), isNull);
      expect(requestCount, 1);
      expect(cooldownAtRequest.single, isNotNull);
      final recordedCooldown = prefs.getString(lastCheckKey);
      expect(recordedCooldown, cooldownAtRequest.single);
      expect(DateTime.now().difference(DateTime.parse(recordedCooldown!)), lessThan(const Duration(minutes: 1)));

      expect(await UpdateService.debugPerformUpdateCheck(respectCooldown: true, client: client), isNull);
      expect(requestCount, 1, reason: 'a simulated next launch must honor the failed attempt cooldown');

      expect(await UpdateService.debugPerformUpdateCheck(respectCooldown: false, client: client), isNull);
      expect(requestCount, 2, reason: 'an explicit manual check must bypass a recent startup cooldown');
      expect(
        prefs.getString(lastCheckKey),
        recordedCooldown,
        reason: 'manual checks must not rewrite startup cooldown',
      );
    });
  }

  test('falls back to dev-latest commit SHA when no stable release exists and extracts assets', () async {
    final client = MediaServerHttpClient(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return http.Response('not found', 404);
        }
        if (request.url.path.endsWith('/releases/tags/dev-latest')) {
          return http.Response(
            jsonEncode({
              'tag_name': 'dev-latest',
              'target_commitish': 'abcdef1234567890abcdef1234567890abcdef12',
              'html_url': 'https://github.com/cryptopsy30/plezy-tv/releases/tag/dev-latest',
              'name': 'Plezy TV Dev Latest (abcdef123)',
              'body': 'Rolling build',
              'published_at': '2026-12-01T00:00:00Z',
              'assets': [
                {
                  'name': 'PlezyTV-arm64-v8a.apk',
                  'browser_download_url': 'https://example.com/PlezyTV-arm64-v8a.apk',
                  'size': 42000000,
                },
                {
                  'name': 'PlezyTV-armeabi-v7a.apk',
                  'browser_download_url': 'https://example.com/PlezyTV-armeabi-v7a.apk',
                  'size': 38000000,
                },
                {
                  'name': 'PlezyTV-universal.apk',
                  'browser_download_url': 'https://example.com/PlezyTV-universal.apk',
                  'size': 64000000,
                },
                {
                  'name': 'PlezyTV-Windows-x64.zip',
                  'browser_download_url': 'https://example.com/PlezyTV-Windows-x64.zip',
                  'size': 55000000,
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('not found', 404);
      }),
    );
    addTearDown(client.close);

    final update = await UpdateService.debugPerformUpdateCheck(
      respectCooldown: false,
      client: client,
      throwOnFailure: true,
      currentCommitOverride: '1111111111111111111111111111111111111111',
    );
    expect(update, isNotNull);
    expect(update!['hasUpdate'], isTrue);
    expect(update['latestVersion'], 'dev-abcdef123');
    expect(update['currentVersion'], '1.0.0 (111111111)');

    final assets = ApkUpdateInstaller.parseAssets(update);
    expect(
      ApkUpdateInstaller.selectAndroidApk(assets, const ['arm64-v8a', 'armeabi-v7a'])?.name,
      'PlezyTV-arm64-v8a.apk',
    );
    expect(ApkUpdateInstaller.selectAndroidApk(assets, const ['armeabi-v7a'])?.name, 'PlezyTV-armeabi-v7a.apk');
    expect(ApkUpdateInstaller.selectAndroidApk(assets, const ['x86_64'])?.name, 'PlezyTV-universal.apk');
    expect(ApkUpdateInstaller.selectWindowsAsset(assets)?.name, 'PlezyTV-Windows-x64.zip');

    // Same commit reports up-to-date (null).
    final sameCommit = await UpdateService.debugPerformUpdateCheck(
      respectCooldown: false,
      client: client,
      throwOnFailure: true,
      currentCommitOverride: 'abcdef1234567890abcdef1234567890abcdef12',
    );
    expect(sameCommit, isNull);

    // Skipping the dev-<sha> version suppresses future prompts for that build.
    await UpdateService.skipVersion('dev-abcdef123');
    final skipped = await UpdateService.debugPerformUpdateCheck(
      respectCooldown: false,
      client: client,
      throwOnFailure: true,
      currentCommitOverride: '1111111111111111111111111111111111111111',
    );
    expect(skipped, isNull);
  });
}
