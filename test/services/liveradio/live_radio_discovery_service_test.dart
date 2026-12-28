import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plezy/connection/connection.dart';
import 'package:plezy/models/liveradio/live_radio_models.dart';
import 'package:plezy/services/base_shared_preferences_service.dart';
import 'package:plezy/services/credential_vault.dart';
import 'package:plezy/services/liveradio/live_radio_discovery_service.dart';
import 'package:plezy/services/liveradio/radio_deck_client.dart';
import 'package:plezy/services/plex_auth_service.dart';

import '../../test_helpers/prefs.dart';

void main() {
  group('LiveRadioDiscoveryService 3-tier discovery & Plex session exchange', () {
    test(
      'Tier 2 derives radio.<domain> only from real prefixed domains, exchanges Plex session, and reuses cached token',
      () async {
        final requests = <String>[];
        var plexExchangeCalls = 0;

        http.Client buildMockHttp() {
          return MockClient((request) async {
            requests.add('${request.method} ${request.url}');
            if (request.url.host == 'radio.example.com' && request.url.path == '/api/v1/auth/me') {
              final auth = request.headers['Authorization'];
              final authed = auth == 'Bearer rd_sess_cached_1';
              return http.Response(
                jsonEncode({
                  'service': 'radiodeck',
                  'role': authed ? 'token' : 'listener',
                  'authenticated': authed,
                  'requireAuthForListening': true,
                  'plexAuthEnabled': true,
                  'plexServerMachineId': 'plex-machine-1',
                  'timeshiftWindowSeconds': 1800,
                  'userKey': authed ? 'plex:user-1' : '',
                }),
                200,
              );
            }
            if (request.url.host == 'radio.example.com' &&
                request.method == 'POST' &&
                request.url.path == '/api/v1/sessions/plex') {
              plexExchangeCalls++;
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              expect(body['plexToken'], 'plex-tok-owner');
              expect(body['clientName'], 'Plezy TV');
              expect(body['deviceName'], 'Fire TV Stick 4K');
              return http.Response(
                jsonEncode({
                  'sessionId': 'sess-1',
                  'token': 'rd_sess_cached_1',
                  'userKey': 'plex:user-1',
                  'userName': 'Crypt0',
                  'label': 'Crypt0 · Plezy TV (Fire TV Stick 4K)',
                }),
                201,
              );
            }
            return http.Response('not found', 404);
          });
        }

        final prefs = InMemoryLiveRadioPrefsStore();
        final discovery = LiveRadioDiscoveryService(
          profileId: 'profile-1',
          deviceName: 'Fire TV Stick 4K',
          prefsStore: prefs,
          httpClientFactory: buildMockHttp,
          candidateServersProvider: () => const [
            LiveRadioCandidateServer(
              machineId: 'other-plex',
              connectionUrls: [
                'http://localhost:32400',
                'http://192.168.1.50:32400',
                'http://[fe80::1]:32400',
                'https://192-168-1-50.abcd1234.plex.direct:32400',
                'https://plex.tv',
              ],
              plexToken: 'wrong-token',
              isPlex: true,
            ),
            LiveRadioCandidateServer(
              machineId: 'plex-machine-1',
              connectionUrls: ['https://plex.example.com:443', 'https://media.example.com:8920'],
              plexToken: 'plex-tok-owner',
              isPlex: true,
            ),
          ],
        );

        await discovery.refresh();

        expect(discovery.isAvailable, isTrue);
        expect(discovery.activeTier, LiveRadioSourceTier.domainAutoDiscovery);
        expect(discovery.activeBaseUrl, 'https://radio.example.com');
        expect(discovery.authStatus?.authenticated, isTrue);
        expect(discovery.authStatus?.userKey, 'plex:user-1');
        expect(discovery.authHeaders, {'Authorization': 'Bearer rd_sess_cached_1'});
        expect(discovery.resolveAssetUrl('/api/v1/logos/chom.png'), 'https://radio.example.com/api/v1/logos/chom.png');
        expect(plexExchangeCalls, 1);
        // Must never probe localhost, raw IPs, .plex.direct, or plex.tv.
        expect(requests.every((r) => r.contains('https://radio.example.com/')), isTrue);

        // Second refresh reuses the cached session token without calling POST /sessions/plex again.
        await discovery.refresh();
        expect(plexExchangeCalls, 1);
        expect(discovery.isAvailable, isTrue);
        expect(discovery.authStatus?.authenticated, isTrue);
      },
    );

    test(
      'Tier 3 skips probing defaultBuildUrl when defaultPlexMachineId is unmatched, and connects when matched',
      () async {
        final requests = <String>[];
        var matched = false;

        final discovery = LiveRadioDiscoveryService(
          profileId: 'profile-1',
          deviceName: 'Windows Desktop',
          defaultBuildUrl: 'https://radio.owner-homelab.ca/',
          defaultPlexMachineId: 'owner-machine-id',
          prefsStore: InMemoryLiveRadioPrefsStore(),
          httpClientFactory: () => MockClient((request) async {
            requests.add('${request.method} ${request.url}');
            if (request.url.path == '/api/v1/auth/me') {
              final authed = request.headers['Authorization'] == 'Bearer rd_sess_tier3';
              return http.Response(
                jsonEncode({
                  'service': 'radiodeck',
                  'role': authed ? 'token' : 'listener',
                  'authenticated': authed,
                  'requireAuthForListening': true,
                  'plexAuthEnabled': true,
                  'plexServerMachineId': 'owner-machine-id',
                  'timeshiftWindowSeconds': 1800,
                  'userKey': authed ? 'plex:owner' : '',
                }),
                200,
              );
            }
            if (request.method == 'POST' && request.url.path == '/api/v1/sessions/plex') {
              return http.Response(
                jsonEncode({
                  'sessionId': 's-3',
                  'token': 'rd_sess_tier3',
                  'userKey': 'plex:owner',
                  'userName': 'Owner',
                  'label': 'Owner · Plezy TV',
                }),
                201,
              );
            }
            return http.Response('unexpected', 500);
          }),
          candidateServersProvider: () => [
            LiveRadioCandidateServer(
              machineId: matched ? 'owner-machine-id' : 'stranger-machine-id',
              connectionUrls: const ['http://10.0.0.10:32400'],
              plexToken: 'plex-token-1',
              isPlex: true,
            ),
          ],
        );

        // Stranger without matching machineId: zero network probes to owner's RadioDeck!
        await discovery.refresh();
        expect(discovery.isAvailable, isFalse);
        expect(discovery.activeTier, isNull);
        expect(requests, isEmpty);

        // Matching machineId: probes Tier 3 and exchanges Plex session silently!
        matched = true;
        await discovery.refresh();
        expect(discovery.isAvailable, isTrue);
        expect(discovery.activeTier, LiveRadioSourceTier.buildDefault);
        expect(discovery.activeBaseUrl, 'https://radio.owner-homelab.ca');
        expect(discovery.authStatus?.authenticated, isTrue);
      },
    );

    test(
      'Tier 1 manual override validates token, takes precedence over Tier 2, and clearCustomServer falls back',
      () async {
        final prefs = InMemoryLiveRadioPrefsStore();
        final discovery = LiveRadioDiscoveryService(
          profileId: 'profile-a',
          prefsStore: prefs,
          httpClientFactory: () => MockClient((request) async {
            if (request.url.host == 'custom-radio.example.net' && request.url.path == '/api/v1/auth/me') {
              final valid = request.headers['Authorization'] == 'Bearer rd_sess_manual';
              return http.Response(
                jsonEncode({
                  'service': 'radiodeck',
                  'role': valid ? 'token' : 'listener',
                  'authenticated': valid,
                  'requireAuthForListening': true,
                  'timeshiftWindowSeconds': 1800,
                }),
                200,
              );
            }
            if (request.url.host == 'not-radio.example.net' && request.url.path == '/api/v1/auth/me') {
              return http.Response(jsonEncode({'hello': 'world'}), 200);
            }
            if (request.url.host == 'radio.home.ca' && request.url.path == '/api/v1/auth/me') {
              return http.Response(
                jsonEncode({
                  'service': 'radiodeck',
                  'role': 'listener',
                  'authenticated': false,
                  'requireAuthForListening': false,
                  'timeshiftWindowSeconds': 1800,
                }),
                200,
              );
            }
            return http.Response('not found', 404);
          }),
          candidateServersProvider: () => const [
            LiveRadioCandidateServer(
              machineId: 'jf-1',
              connectionUrls: ['https://jellyfin.home.ca:8920'],
              isPlex: false,
            ),
          ],
        );

        // Non-RadioDeck server rejected.
        await expectLater(
          () => discovery.testAndSaveCustomServer(baseUrl: 'https://not-radio.example.net'),
          throwsA(isA<RadioDeckApiException>().having((e) => e.code, 'code', 'not_radiodeck')),
        );

        // Invalid explicit token rejected.
        await expectLater(
          () => discovery.testAndSaveCustomServer(baseUrl: 'https://custom-radio.example.net', apiToken: 'bad-token'),
          throwsA(isA<RadioDeckApiException>().having((e) => e.statusCode, 'statusCode', 401)),
        );

        // Valid manual override saved and takes precedence over Tier 2.
        final savedStatus = await discovery.testAndSaveCustomServer(
          baseUrl: 'https://custom-radio.example.net/',
          apiToken: 'rd_sess_manual',
        );
        expect(savedStatus.authenticated, isTrue);
        expect(discovery.activeTier, LiveRadioSourceTier.manualOverride);
        expect(discovery.activeBaseUrl, 'https://custom-radio.example.net');
        expect(discovery.customUrl, 'https://custom-radio.example.net');
        expect(discovery.hasCustomToken, isTrue);

        // Clearing custom server falls back cleanly to Tier 2 (`https://radio.home.ca`).
        await discovery.clearCustomServer();
        expect(discovery.customUrl, isNull);
        expect(discovery.hasCustomToken, isFalse);
        expect(discovery.isAvailable, isTrue);
        expect(discovery.activeTier, LiveRadioSourceTier.domainAutoDiscovery);
        expect(discovery.activeBaseUrl, 'https://radio.home.ca');
      },
    );

    test('reauthenticateOnUnauthorized clears revoked cached session token and rotates via Plex exchange', () async {
      var currentValidToken = 'rd_sess_first';
      var issuedCount = 0;

      final discovery = LiveRadioDiscoveryService(
        profileId: 'profile-rotate',
        prefsStore: InMemoryLiveRadioPrefsStore(),
        httpClientFactory: () => MockClient((request) async {
          if (request.url.path == '/api/v1/auth/me') {
            final authed = request.headers['Authorization'] == 'Bearer $currentValidToken';
            return http.Response(
              jsonEncode({
                'service': 'radiodeck',
                'role': authed ? 'token' : 'listener',
                'authenticated': authed,
                'requireAuthForListening': true,
                'plexAuthEnabled': true,
                'plexServerMachineId': 'm-1',
                'timeshiftWindowSeconds': 1800,
              }),
              200,
            );
          }
          if (request.method == 'POST' && request.url.path == '/api/v1/sessions/plex') {
            issuedCount++;
            final rotated = issuedCount == 1 ? 'rd_sess_first' : 'rd_sess_second';
            currentValidToken = rotated;
            return http.Response(
              jsonEncode({
                'sessionId': 's-$issuedCount',
                'token': rotated,
                'userKey': 'plex:u1',
                'userName': 'User',
                'label': 'User · Plezy TV',
              }),
              201,
            );
          }
          return http.Response('not found', 404);
        }),
        candidateServersProvider: () => const [
          LiveRadioCandidateServer(
            machineId: 'm-1',
            connectionUrls: ['https://plex.rotate.ca'],
            plexToken: 'plex-tok',
            isPlex: true,
          ),
        ],
      );

      await discovery.refresh();
      expect(discovery.authHeaders['Authorization'], 'Bearer rd_sess_first');
      expect(issuedCount, 1);

      // Simulate server-side session revocation followed by 1-shot reauthenticateOnUnauthorized.
      currentValidToken = 'revoked_on_server';
      final rotatedClient = await discovery.reauthenticateOnUnauthorized();
      expect(rotatedClient, isNotNull);
      expect(issuedCount, 2);
      expect(discovery.authHeaders['Authorization'], 'Bearer rd_sess_second');
    });

    test(
      'SharedPreferencesLiveRadioPrefsStore encrypts tokens at rest via CredentialVault & extracts connections',
      () async {
        resetSharedPreferencesForTest();
        CredentialVault.resetKeyForTesting();
        addTearDown(CredentialVault.resetKeyForTesting);

        final store = SharedPreferencesLiveRadioPrefsStore();
        await store.writeCustomUrl('p1', 'https://radio.quebec.ca');
        await store.writeCustomToken('p1', 'rd_sess_secret_custom');
        await store.writeSessionToken('p1', 'https://radio.quebec.ca/', 'rd_sess_secret_session');

        expect(await store.readCustomUrl('p1'), 'https://radio.quebec.ca');
        expect(await store.readCustomToken('p1'), 'rd_sess_secret_custom');
        expect(await store.readSessionToken('p1', 'https://radio.quebec.ca'), 'rd_sess_secret_session');
        expect(await store.readCustomToken('p2'), isNull);

        final rawCache = await BaseSharedPreferencesService.sharedCache();
        final rawCustomToken = rawCache.getString('user_p1_liveradio_custom_token');
        expect(rawCustomToken, isNotNull);
        expect(CredentialVault.isProtected(rawCustomToken), isTrue);
        expect(rawCustomToken!.contains('rd_sess_secret_custom'), isFalse);

        final now = DateTime.utc(2026, 12, 27);
        final connections = <Connection>[
          PlexAccountConnection(
            id: 'plex-acc-1',
            accountToken: 'plex-account-tok',
            clientIdentifier: 'dev-1',
            accountLabel: 'Crypt0',
            createdAt: now,
            servers: [
              PlexServer(
                name: 'Home Plex',
                clientIdentifier: 'machine-plex-1',
                accessToken: 'server-scoped-tok',
                owned: true,
                connections: [
                  PlexConnection(
                    protocol: 'https',
                    address: 'plex.quebec.ca',
                    port: 443,
                    uri: 'https://plex.quebec.ca:443',
                    local: false,
                    relay: false,
                    ipv6: false,
                  ),
                ],
              ),
            ],
          ),
          JellyfinConnection(
            id: 'jf-1/u-1',
            baseUrl: 'https://jellyfin.quebec.ca',
            serverName: 'Home JF',
            serverMachineId: 'machine-jf-1',
            userId: 'u-1',
            userName: 'Crypt0',
            accessToken: 'jf-tok',
            deviceId: 'dev-1',
            createdAt: now,
          ),
        ];

        final extracted = LiveRadioCandidateServer.fromConnections(connections);
        expect(extracted, hasLength(2));
        expect(extracted[0].isPlex, isTrue);
        expect(extracted[0].machineId, 'machine-plex-1');
        expect(extracted[0].plexToken, 'plex-account-tok');
        expect(extracted[0].connectionUrls, ['https://plex.quebec.ca:443']);
        expect(extracted[1].isPlex, isFalse);
        expect(extracted[1].machineId, 'machine-jf-1');
        expect(extracted[1].connectionUrls, ['https://jellyfin.quebec.ca']);
      },
    );
  });
}
