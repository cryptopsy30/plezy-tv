import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/ids.dart';
import 'package:plezy/media/live_tv_support.dart';
import 'package:plezy/media/media_source_info.dart';
import 'package:plezy/models/livetv_capture_buffer.dart';
import 'package:plezy/models/livetv_channel.dart';
import 'package:plezy/models/livetv_guide/live_tv_guide_models.dart';
import 'package:plezy/models/plex/plex_config.dart';
import 'package:plezy/screens/livetv/tv_guide/controllers/live_tv_multiview_controller.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/multiview_overlay.dart';
import 'package:plezy/services/livetv/live_tv_multiview_bridge.dart';
import 'package:plezy/services/plex_api_cache.dart';

import '../../../test_helpers/backend_client_fixtures.dart';

class _FakeMultiviewBridge implements LiveTvMultiviewBridge {
  final StreamController<MultiviewPaneNativeEvent> controller = StreamController<MultiviewPaneNativeEvent>.broadcast();
  final List<String> createdPanes = [];
  final Map<String, String> openedUrls = {};
  final Map<String, Map<String, String>> openedHeaders = {};
  final Map<String, ({double volume, bool muted})> volumes = {};
  final Map<String, ({int left, int top, int right, int bottom, double dpr})> rects = {};
  final List<String> disposedPanes = [];
  int disposeAllCalls = 0;

  @override
  bool get isSupported => true;

  @override
  Stream<MultiviewPaneNativeEvent> get events => controller.stream;

  @override
  Future<bool> createPane(String paneId) async {
    createdPanes.add(paneId);
    return true;
  }

  @override
  Future<void> openPane({required String paneId, required String url, Map<String, String>? headers}) async {
    openedUrls[paneId] = url;
    if (headers != null) openedHeaders[paneId] = Map<String, String>.from(headers);
    controller.add(MultiviewPaneNativeEvent(paneId: paneId, type: 'playing'));
  }

  @override
  Future<void> setPaneRect({
    required String paneId,
    required int left,
    required int top,
    required int right,
    required int bottom,
    required double devicePixelRatio,
  }) async {
    rects[paneId] = (left: left, top: top, right: right, bottom: bottom, dpr: devicePixelRatio);
  }

  @override
  Future<void> setPaneVolume({required String paneId, required double volume, required bool muted}) async {
    volumes[paneId] = (volume: volume, muted: muted);
  }

  @override
  Future<void> disposePane(String paneId) async {
    disposedPanes.add(paneId);
  }

  @override
  Future<void> disposeAll() async {
    disposeAllCalls++;
  }

  @override
  void dispose() {
    unawaited(controller.close());
  }
}

class _FakeMultiviewSession extends LiveTvPlaybackSession {
  final String channelKey;
  final List<String> reportedStates = [];

  _FakeMultiviewSession(this.channelKey);

  @override
  LiveProgramInfo get program => const LiveProgramInfo(id: 'mv-prog', durationMs: 1800000);

  @override
  LiveTvBackgroundPolicy get backgroundPolicy => LiveTvBackgroundPolicy.retainSession;

  @override
  CaptureBuffer? get captureBuffer => null;

  @override
  List<MediaSubtitleTrack> get subtitleTracks => const [];

  @override
  bool get canTimeShift => false;

  @override
  Future<String?> streamUrlAt({int? offsetSeconds, MediaSubtitleTrack? subtitleTrack}) async =>
      'http://127.0.0.1:32400/live/$channelKey.m3u8?X-Plex-Client-Identifier=client-$channelKey';

  @override
  Future<LiveTimelineUpdate?> reportTimeline({
    required String state,
    required int positionMs,
    required int durationMs,
  }) async {
    reportedStates.add(state);
    return null;
  }

  @override
  Future<void> discard() async {}

  @override
  Future<LiveTvPlaybackSession?> recover({required bool directStream, required bool directStreamAudio}) async => this;
}

LiveTvChannel _ch(String key, String number, String name) =>
    LiveTvChannel(key: key, identifier: key, number: number, title: name, serverId: 'srv-1');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await initializeDateFormatting('en');
    await LocaleSettings.setLocale(AppLocale.en);
  });

  group('LiveTvMultiviewLayout geometry', () {
    test('computes exact non-overlapping rects for 2-up, 1+2, 1+3, and 2x2 layouts', () {
      const bounds = Rect.fromLTWH(0, 0, 1920, 1034);

      final twoUp = LiveTvMultiviewLayout.sideBySide.computePaneRects(bounds, 2, gap: 4);
      expect(twoUp.length, 2);
      expect(twoUp[0].right, lessThan(twoUp[1].left));
      expect(twoUp[1].right, closeTo(1920, 0.01));

      final oneBigTwo = LiveTvMultiviewLayout.oneBigTwoSmall.computePaneRects(bounds, 3, gap: 4);
      expect(oneBigTwo.length, 3);
      expect(oneBigTwo[0].width, greaterThan(oneBigTwo[1].width));
      expect(oneBigTwo[1].bottom, lessThan(oneBigTwo[2].top));

      final grid2x2 = LiveTvMultiviewLayout.grid2x2.computePaneRects(bounds, 4, gap: 4);
      expect(grid2x2.length, 4);
      expect(grid2x2[0].right, lessThan(grid2x2[1].left));
      expect(grid2x2[0].bottom, lessThan(grid2x2[2].top));
      expect(grid2x2[3].right, closeTo(1920, 0.01));
      expect(grid2x2[3].bottom, closeTo(1034, 0.01));

      // Portrait phone stacks 2-up vertically.
      const portrait = Rect.fromLTWH(0, 0, 390, 798);
      final portraitTwo = LiveTvMultiviewLayout.sideBySide.computePaneRects(portrait, 2, gap: 4);
      expect(portraitTwo[0].width, closeTo(390, 0.01));
      expect(portraitTwo[0].bottom, lessThan(portraitTwo[1].top));
    });
  });

  group('LiveTvMultiviewController lifecycle & error isolation', () {
    test('enforces focus-follows-audio, isolates per-pane errors, and releases all tuners on exit', () async {
      final bridge = _FakeMultiviewBridge();
      final sessions = <_FakeMultiviewSession>[];
      final ctrl = LiveTvMultiviewController(
        bridge: bridge,
        sessionStarterOverride: (ch) async {
          final s = _FakeMultiviewSession(ch.key);
          sessions.add(s);
          return s;
        },
        forceLowEndWarningForTest: true,
      );
      addTearDown(ctrl.dispose);

      final channels = [_ch('c1', '2.1', 'CBS'), _ch('c2', '4.1', 'NBC'), _ch('c3', '7.1', 'ABC')];
      await ctrl.startMultiview(initialChannels: [channels[0], channels[1]]);
      await Future<void>.delayed(Duration.zero);

      expect(ctrl.isActive, isTrue);
      expect(ctrl.panes.length, 2);
      expect(ctrl.shouldWarnBeforeAddingPane, isTrue);

      final p0Id = ctrl.panes[0].paneId;
      final p1Id = ctrl.panes[1].paneId;
      expect(bridge.volumes[p0Id], (volume: 100.0, muted: false));
      expect(bridge.volumes[p1Id], (volume: 0.0, muted: true));

      // Focus-follows-audio switches immediately to pane 1.
      await ctrl.focusPane(1);
      expect(bridge.volumes[p0Id], (volume: 0.0, muted: true));
      expect(bridge.volumes[p1Id], (volume: 100.0, muted: false));

      // Add a 3rd pane (auto-upgrades layout to 1 Large + 2 Small).
      await ctrl.addPane(channel: channels[2]);
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.panes.length, 3);
      expect(ctrl.layout, LiveTvMultiviewLayout.oneBigTwoSmall);
      final p2Id = ctrl.panes[2].paneId;
      expect(bridge.volumes[p2Id], (volume: 100.0, muted: false));
      expect(bridge.volumes[p1Id], (volume: 0.0, muted: true));

      // Native decoder error on Pane 3 must NOT disturb Panes 1 & 2 and records diagnostic detail.
      bridge.controller.add(MultiviewPaneNativeEvent(paneId: p2Id, type: 'error', message: 'DECODER_INIT_FAILED'));
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.panes[2].hasError, isTrue);
      expect(ctrl.panes[2].errorDetail, 'DECODER_INIT_FAILED');
      expect(ctrl.panes[0].hasError, isFalse);
      expect(ctrl.panes[0].isPlaying, isTrue);
      expect(ctrl.panes[1].hasError, isFalse);
      expect(ctrl.panes[1].isPlaying, isTrue);

      // Swap focused pane promotes Pane 2 into primary slot 0.
      await ctrl.swapFocusedPane();
      expect(ctrl.panes[0].paneId, p2Id);
      expect(ctrl.focusedPaneIndex, 0);

      // Stopping Multiview sends stopped timelines to EVERY server session and disposes native panes.
      await ctrl.stopAll();
      expect(ctrl.isActive, isFalse);
      expect(bridge.disposeAllCalls, greaterThanOrEqualTo(1));
      for (final s in sessions) {
        expect(s.reportedStates, contains('stopped'));
      }
    });

    test('allocates bounded reusable client slots (mv1..mv4) and forwards X-Plex-Client-Identifier header', () async {
      final bridge = _FakeMultiviewBridge();
      final ctrl = LiveTvMultiviewController(
        bridge: bridge,
        sessionStarterOverride: (ch) async => _FakeMultiviewSession(ch.key),
      );
      addTearDown(ctrl.dispose);

      final channels = [_ch('c1', '2.1', 'CBS'), _ch('c2', '4.1', 'NBC'), _ch('c3', '7.1', 'ABC')];
      await ctrl.startMultiview(initialChannels: [channels[0], channels[1]]);
      await Future<void>.delayed(Duration.zero);

      expect(ctrl.panes.map((p) => p.clientSlotId).toList(), ['mv1', 'mv2']);
      expect(bridge.openedHeaders[ctrl.panes[0].paneId]?['X-Plex-Client-Identifier'], 'client-c1');
      expect(bridge.openedHeaders[ctrl.panes[1].paneId]?['X-Plex-Client-Identifier'], 'client-c2');

      await ctrl.addPane(channel: channels[2]);
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.panes.map((p) => p.clientSlotId).toList(), ['mv1', 'mv2', 'mv3']);

      // Removing pane at index 1 frees `mv2`, which the next addPane reuses instead of growing unbounded.
      await ctrl.removePane(1);
      expect(ctrl.panes.map((p) => p.clientSlotId).toList(), ['mv1', 'mv3']);

      await ctrl.addPane(channel: channels[1]);
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.panes.map((p) => p.clientSlotId).toList(), ['mv1', 'mv3', 'mv2']);
    });

    test('adjusts volume, toggles mute, preserves level across focus switches, and inherits initial volume', () async {
      final bridge = _FakeMultiviewBridge();
      final ctrl = LiveTvMultiviewController(
        bridge: bridge,
        sessionStarterOverride: (ch) async => _FakeMultiviewSession(ch.key),
      );
      addTearDown(ctrl.dispose);

      final channels = [_ch('c1', '2.1', 'CBS'), _ch('c2', '4.1', 'NBC')];
      await ctrl.startMultiview(initialChannels: channels, initialVolume: 65.0);
      await Future<void>.delayed(Duration.zero);

      final p0 = ctrl.panes[0].paneId;
      final p1 = ctrl.panes[1].paneId;
      expect(ctrl.volume, 65.0);
      expect(ctrl.isMuted, isFalse);
      expect(bridge.volumes[p0], (volume: 65.0, muted: false));
      expect(bridge.volumes[p1], (volume: 0.0, muted: true));

      // Adjusting volume updates only the focused pane.
      await ctrl.adjustVolume(-15.0);
      expect(ctrl.volume, 50.0);
      expect(bridge.volumes[p0], (volume: 50.0, muted: false));
      expect(bridge.volumes[p1], (volume: 0.0, muted: true));

      // Switching focus carries the user's chosen volume (50%) to the newly focused pane.
      await ctrl.focusPane(1);
      expect(bridge.volumes[p0], (volume: 0.0, muted: true));
      expect(bridge.volumes[p1], (volume: 50.0, muted: false));

      // Toggling mute mutes all panes, then unmuting restores 50% on the focused pane.
      await ctrl.toggleMute();
      expect(ctrl.isMuted, isTrue);
      expect(ctrl.volume, 0.0);
      expect(bridge.volumes[p0], (volume: 0.0, muted: true));
      expect(bridge.volumes[p1], (volume: 0.0, muted: true));

      await ctrl.toggleMute();
      expect(ctrl.isMuted, isFalse);
      expect(ctrl.volume, 50.0);
      expect(bridge.volumes[p1], (volume: 50.0, muted: false));
    });
  });

  group('Plex Multiview client-identifier isolation', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      PlexApiCache.initialize(db);
    });

    tearDown(() async {
      await db.close();
    });

    Map<String, dynamic> tunePayload(String sessionKey) => {
      'MediaContainer': {
        'MediaSubscription': [
          {
            'MediaGrabOperation': [
              {
                'Metadata': {
                  'ratingKey': 'prog-$sessionKey',
                  'key': '/livetv/sessions/$sessionKey',
                  'type': 'clip',
                  'duration': 1800000,
                },
              },
            ],
          },
        ],
      },
    };

    test('isolates X-Plex-Client-Identifier across tune, decision, stream URL, timeline, and recover', () async {
      final recorded = <http.Request>[];
      final client = testPlexClient(
        config: PlexConfig(
          baseUrl: 'https://plex.example.com',
          token: 'tok',
          clientIdentifier: 'plezy-main',
          product: 'Plezy',
          version: '1.0',
          machineIdentifier: 'srv-1',
        ),
        serverId: ServerId('srv-1'),
        httpClient: MockClient((request) async {
          recorded.add(request);
          if (request.url.path.endsWith('/tune')) {
            final ch = request.url.pathSegments[request.url.pathSegments.length - 2];
            return http.Response(jsonEncode(tunePayload(ch)), 200, headers: {'content-type': 'application/json'});
          }
          if (request.url.path.endsWith('/decision')) {
            return http.Response('<MediaContainer/>', 200, headers: {'content-type': 'text/xml'});
          }
          if (request.url.path == '/:/timeline') {
            return http.Response(
              jsonEncode({'MediaContainer': {}}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('not found', 404);
        }),
      );
      addTearDown(client.close);

      final s1 = (await client.startPlaybackWithClientSuffix('ch-1', dvrKey: 'dvr-1', clientIdentifierSuffix: 'mv1'))!;
      final s2 = (await client.startPlaybackWithClientSuffix('ch-2', dvrKey: 'dvr-1', clientIdentifierSuffix: 'mv2'))!;
      final baseSession = (await client.liveTv.startPlayback('ch-3', dvrKey: 'dvr-1'))!;

      final url1 = (await s1.streamUrlAt())!;
      final url2 = (await s2.streamUrlAt())!;
      final baseUrl = (await baseSession.streamUrlAt())!;

      expect(Uri.parse(url1).queryParameters['X-Plex-Client-Identifier'], 'plezy-main-mv1');
      expect(Uri.parse(url2).queryParameters['X-Plex-Client-Identifier'], 'plezy-main-mv2');
      expect(Uri.parse(baseUrl).queryParameters['X-Plex-Client-Identifier'], 'plezy-main');

      await s1.reportTimeline(state: 'playing', positionMs: 3000, durationMs: 1800000);
      await s2.reportTimeline(state: 'stopped', positionMs: 3000, durationMs: 1800000);
      final recovered = (await s1.recover(directStream: true, directStreamAudio: true))!;
      final recoveredUrl = (await recovered.streamUrlAt())!;
      expect(Uri.parse(recoveredUrl).queryParameters['X-Plex-Client-Identifier'], 'plezy-main-mv1');

      final tuneReqs = recorded.where((r) => r.url.path.endsWith('/tune')).toList();
      expect(tuneReqs.length, 4);
      expect(tuneReqs[0].headers['X-Plex-Client-Identifier'], 'plezy-main-mv1');
      expect(tuneReqs[1].headers['X-Plex-Client-Identifier'], 'plezy-main-mv2');
      expect(tuneReqs[2].headers['X-Plex-Client-Identifier'], 'plezy-main');
      expect(tuneReqs[3].headers['X-Plex-Client-Identifier'], 'plezy-main-mv1');

      final decisionReqs = recorded.where((r) => r.url.path.endsWith('/decision')).toList();
      expect(decisionReqs.map((r) => r.url.queryParameters['X-Plex-Client-Identifier']).toList(), [
        'plezy-main-mv1',
        'plezy-main-mv2',
        'plezy-main',
        'plezy-main-mv1',
      ]);

      final timelineReqs = recorded.where((r) => r.url.path == '/:/timeline').toList();
      expect(timelineReqs.length, 2);
      expect(timelineReqs[0].headers['X-Plex-Client-Identifier'], 'plezy-main-mv1');
      expect(timelineReqs[1].headers['X-Plex-Client-Identifier'], 'plezy-main-mv2');
    });

    test('reports Plex tune HTTP error detail via onDiagnostic callback', () async {
      String? capturedDiagnostic;
      final client = testPlexClient(
        config: PlexConfig(
          baseUrl: 'https://plex.example.com',
          token: 'tok',
          clientIdentifier: 'plezy-main',
          product: 'Plezy',
          version: '1.0',
          machineIdentifier: 'srv-1',
        ),
        serverId: ServerId('srv-1'),
        httpClient: MockClient((request) async {
          return http.Response(
            jsonEncode({
              'MediaContainer': {'status': 1005, 'message': 'No tuners available'},
            }),
            500,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.close);

      final session = await client.startPlaybackWithClientSuffix(
        'ch-2',
        dvrKey: 'dvr-1',
        clientIdentifierSuffix: 'mv2',
        onDiagnostic: (d) => capturedDiagnostic = d,
      );
      expect(session, isNull);
      expect(capturedDiagnostic, 'tune HTTP 500: No tuners available');
    });
  });

  group('MultiviewOverlay responsive & TV safeguard tests', () {
    final viewports = <({String name, Size size, double dpr})>[
      (name: 'TV 1080p', size: const Size(1920, 1080), dpr: 1.0),
      (name: 'Desktop 1280x720', size: const Size(1280, 720), dpr: 1.5),
      (name: 'Mobile Portrait 390x844', size: const Size(390, 844), dpr: 2.0),
    ];

    for (final vp in viewports) {
      testWidgets('renders MultiviewOverlay cleanly and sends physical rects on ${vp.name}', (tester) async {
        tester.view.devicePixelRatio = vp.dpr;
        tester.view.physicalSize = Size(vp.size.width * vp.dpr, vp.size.height * vp.dpr);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final bridge = _FakeMultiviewBridge();
        final ctrl = LiveTvMultiviewController(
          bridge: bridge,
          sessionStarterOverride: (ch) async => _FakeMultiviewSession(ch.key),
          forceLowEndWarningForTest: true,
        );
        addTearDown(ctrl.dispose);

        final channels = [_ch('c1', '2.1', 'CBS'), _ch('c2', '4.1', 'NBC'), _ch('c3', '7.1', 'ABC')];
        await tester.runAsync(() async {
          await ctrl.startMultiview(initialChannels: [channels[0], channels[1]]);
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });

        var addedCalled = false;
        await tester.pumpWidget(
          TranslationProvider(
            child: MaterialApp(
              theme: ThemeData.dark(),
              home: Scaffold(
                backgroundColor: Colors.transparent,
                body: MultiviewOverlay(
                  controller: ctrl,
                  groups: const [],
                  selectedGroupId: 'all',
                  channels: channels,
                  currentProgramFor: (_) => null,
                  isFavorite: (_) => false,
                  opacity: 0.8,
                  enableBlur: false,
                  onSelectGroup: (_) {},
                  onExpandChannelToFullScreen: (_) {},
                  onAssignChannelToPane: (_, _) {},
                  onRetryPane: (_) {},
                  onAddPaneRequested: () => addedCalled = true,
                  onExitMultiview: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(bridge.rects.length, 2);

        // Tapping Add Screen on low-end/TV hardware must show the soft warning dialog first.
        await tester.tap(find.text(t.liveTvGuide.addScreen));
        await tester.pumpAndSettle();
        expect(find.text(t.liveTvGuide.multiviewTvLimitTitle), findsOneWidget);
        expect(addedCalled, isFalse);

        // Confirming "Add Anyway" proceeds cleanly.
        await tester.tap(find.text(t.liveTvGuide.multiviewContinue));
        await tester.pumpAndSettle();
        expect(addedCalled, isTrue);

        await tester.runAsync(() => ctrl.stopAll());
      });
    }
  });
}
