import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/ids.dart';
import 'package:plezy/media/live_tv_support.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_server_client.dart';
import 'package:plezy/media/media_source_info.dart';
import 'package:plezy/media/server_capabilities.dart';
import 'package:plezy/models/livetv_capture_buffer.dart';
import 'package:plezy/models/livetv_channel.dart';
import 'package:plezy/models/livetv_guide/live_tv_guide_models.dart';
import 'package:plezy/models/livetv_program.dart';
import 'package:plezy/mpv/player/platform/player_android.dart';
import 'package:plezy/providers/multi_server_provider.dart';
import 'package:plezy/screens/livetv/tv_guide/controllers/live_tv_guide_controller.dart';
import 'package:plezy/screens/livetv/tv_guide/controllers/live_tv_player_controller.dart';
import 'package:plezy/screens/livetv/tv_guide/live_tv_guide_shell.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/bottom_info_bar.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/preview_guide_overlay.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/quick_settings_drawer.dart';
import 'package:plezy/services/multi_server_manager.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:provider/provider.dart';

import '../../../test_helpers/mock_player_channels.dart';
import '../../../test_helpers/multi_server_fixtures.dart';
import '../../../test_helpers/prefs.dart';

class _StubLiveSession implements LiveTvPlaybackSession {
  @override
  LiveTvBackgroundPolicy get backgroundPolicy => LiveTvBackgroundPolicy.retainSession;

  @override
  bool get canTimeShift => false;

  @override
  CaptureBuffer? get captureBuffer => null;

  @override
  LiveProgramInfo get program => LiveProgramInfo.none;

  @override
  List<MediaSubtitleTrack> get subtitleTracks => const [];

  @override
  Future<void> discard() async {}

  @override
  Future<LiveTvPlaybackSession?> recover({required bool directStream, required bool directStreamAudio}) async => this;

  @override
  Future<LiveTimelineUpdate?> reportTimeline({
    required String state,
    required int positionMs,
    required int durationMs,
  }) async => null;

  @override
  Future<String?> streamUrlAt({int? offsetSeconds, MediaSubtitleTrack? subtitleTrack}) async =>
      'http://plex.local/live.m3u8';
}

class _FakeLiveTvSupport implements LiveTvSupport {
  _FakeLiveTvSupport({
    this.serverId = 'srv-1',
    this.dvr,
    List<LiveTvChannel>? channels,
    this.scheduleBuilder,
    this.asyncScheduleBuilder,
  }) : _channels =
           channels ?? [LiveTvChannel(key: 'ch-1', number: '2.1', callSign: 'NBC', title: 'NBC', serverId: serverId)];

  final String serverId;
  List<LiveTvChannel> _channels;
  final List<LiveTvProgram> Function(DateTime? from, DateTime? to)? scheduleBuilder;
  final Future<List<LiveTvProgram>> Function(DateTime? from, DateTime? to)? asyncScheduleBuilder;
  final List<({DateTime? from, DateTime? to})> scheduleRequests = [];
  int channelFetchCount = 0;

  @override
  final LiveTvDvrSupport? dvr;

  @override
  String get favoriteStoreKey => 'store-$serverId';

  @override
  FavoriteChannelPersistenceMode get favoritePersistenceMode => FavoriteChannelPersistenceMode.serverSlice;

  @override
  Future<String> buildFavoriteChannelSource({String? lineup}) async => 'server://$serverId/${lineup ?? 'epg'}';

  @override
  Future<List<LiveTvChannel>> fetchChannels({String? lineup}) async {
    channelFetchCount++;
    return _channels;
  }

  @override
  Future<List<LiveTvProgram>> fetchSchedule({DateTime? from, DateTime? to}) async {
    scheduleRequests.add((from: from, to: to));
    if (asyncScheduleBuilder != null) {
      return asyncScheduleBuilder!(from, to);
    }
    return scheduleBuilder?.call(from, to) ?? const [];
  }

  @override
  Future<List<FavoriteChannel>> fetchFavoriteChannels({bool migrate = true, void Function()? checkCurrent}) async =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeLiveTvDvrSupport implements LiveTvDvrSupport {
  _FakeLiveTvDvrSupport({this.reloadError});

  final Object? reloadError;
  final List<String> reloadedDvrKeys = [];

  @override
  bool get supportsRuleProcessing => false;

  @override
  Future<void> reloadGuide(String dvrId) async {
    reloadedDvrKeys.add(dvrId);
    if (reloadError != null) throw reloadError!;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeMediaServerClient implements MediaServerClient {
  _FakeMediaServerClient(this.liveTv, {String id = 'srv-1'}) : serverId = ServerId(id);

  @override
  final LiveTvSupport liveTv;

  @override
  final ServerId serverId;

  @override
  String? get serverName => 'Server ${serverId.value}';

  @override
  MediaBackend get backend => MediaBackend.plex;

  @override
  ServerCapabilities get capabilities => ServerCapabilities(liveTv: true, liveTvDvr: liveTv.dvr != null);

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

({MultiServerManager manager, MultiServerProvider provider}) _buildProviderWithServers(
  List<({_FakeMediaServerClient client, String dvrKey})> entries,
) {
  final manager = MultiServerManager();
  for (final entry in entries) {
    manager.debugRegisterClientForTesting(entry.client);
  }
  final provider = testMultiServerProvider(manager);
  provider.debugSetLiveTvServersForTesting([
    for (final entry in entries)
      LiveTvServerInfo(serverId: entry.client.serverId.value, dvrKey: entry.dvrKey, lineup: 'lineup-${entry.dvrKey}'),
  ]);
  addTearDown(() {
    provider.dispose();
    manager.dispose();
  });
  return (manager: manager, provider: provider);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    await SettingsService.getInstance();
    await initializeDateFormatting();
    await LocaleSettings.setLocale(AppLocale.en);
  });

  test(
    'advanceTimeRangeIfStale advances grid window at 1h and 8h, honors injected clock, and respects user-shifted window unless forced',
    () async {
      var currentClock = DateTime(2026, 12, 1, 12, 10);
      final controller = LiveTvGuideController(now: () => currentClock);
      addTearDown(controller.dispose);

      // Initialized around 12:10 -> aligned 12:00 - 30m = 11:30..17:30.
      expect(controller.gridStart, DateTime(2026, 12, 1, 11, 30));
      expect(controller.gridEnd, DateTime(2026, 12, 1, 17, 30));

      // Within the same 30-min bucket (12:25), window is not stale.
      currentClock = DateTime(2026, 12, 1, 12, 25);
      expect(controller.advanceTimeRangeIfStale(), isFalse);
      expect(controller.gridStart, DateTime(2026, 12, 1, 11, 30));

      // 1 hour later (13:10) -> advances to 12:30..18:30.
      currentClock = DateTime(2026, 12, 1, 13, 10);
      expect(controller.advanceTimeRangeIfStale(), isTrue);
      expect(controller.gridStart, DateTime(2026, 12, 1, 12, 30));
      expect(controller.gridEnd, DateTime(2026, 12, 1, 18, 30));

      // 8 hours later (21:10) -> advances past previous gridEnd to 20:30..02:30 (+1d).
      currentClock = DateTime(2026, 12, 1, 21, 10);
      expect(controller.advanceTimeRangeIfStale(), isTrue);
      expect(controller.gridStart, DateTime(2026, 12, 1, 20, 30));
      expect(controller.gridEnd, DateTime(2026, 12, 2, 2, 30));

      // Manual time-window shift (+6h) locks out automatic advancement until forced or jumpToNow.
      final liveTv = _FakeLiveTvSupport();
      final (:provider, manager: _) = _buildProviderWithServers([
        (client: _FakeMediaServerClient(liveTv), dvrKey: '1'),
      ]);
      await controller.shiftTimeWindow(6, provider);
      expect(controller.gridStart, DateTime(2026, 12, 2, 2, 30));

      currentClock = DateTime(2026, 12, 1, 22, 45);
      expect(controller.advanceTimeRangeIfStale(), isFalse);
      expect(controller.gridStart, DateTime(2026, 12, 2, 2, 30));

      // force: true resets back to current clock (22:45 -> aligned 22:30 - 30m = 22:00..04:00).
      expect(controller.advanceTimeRangeIfStale(force: true), isTrue);
      expect(controller.gridStart, DateTime(2026, 12, 1, 22, 0));
      expect(controller.gridEnd, DateTime(2026, 12, 2, 4, 0));

      // jumpToProgramTime also marks user-shifted, and jumpToNow clears it.
      await controller.jumpToProgramTime(DateTime(2026, 12, 2, 8, 0), provider);
      expect(controller.gridStart, DateTime(2026, 12, 2, 7, 30));
      currentClock = DateTime(2026, 12, 1, 23, 45);
      expect(controller.advanceTimeRangeIfStale(), isFalse);

      await controller.jumpToNow(provider);
      expect(controller.gridStart, DateTime(2026, 12, 1, 23, 0));
      currentClock = DateTime(2026, 12, 2, 0, 45);
      expect(controller.advanceTimeRangeIfStale(), isTrue);
      expect(controller.gridStart, DateTime(2026, 12, 2, 0, 0));

      // currentProgramFor and nextProgramFor use injected _now() by default.
      final ch = LiveTvChannel(key: 'ch-1', number: '2.1', title: 'NBC', serverId: 'srv-1');
      final p1Start = DateTime(2026, 12, 2, 0, 0).millisecondsSinceEpoch ~/ 1000;
      final p1End = DateTime(2026, 12, 2, 1, 0).millisecondsSinceEpoch ~/ 1000;
      final p2End = DateTime(2026, 12, 2, 2, 0).millisecondsSinceEpoch ~/ 1000;
      final prog1 = LiveTvProgram(title: 'Midnight Show', beginsAt: p1Start, endsAt: p1End, channelIdentifier: 'ch-1');
      final prog2 = LiveTvProgram(title: 'Late Show', beginsAt: p1End, endsAt: p2End, channelIdentifier: 'ch-1');
      controller.seedForTest(channels: [ch], programs: [prog1, prog2]);

      expect(controller.currentProgramFor(ch)?.title, 'Midnight Show');
      expect(controller.nextProgramFor(ch)?.title, 'Late Show');

      currentClock = DateTime(2026, 12, 2, 1, 15);
      expect(controller.currentProgramFor(ch)?.title, 'Late Show');
      expect(controller.nextProgramFor(ch), isNull);
    },
  );

  test('refreshSchedule and loadAll advance stale window and fetch schedule with updated UTC timestamps', () async {
    var currentClock = DateTime.utc(2026, 12, 1, 10, 5);
    final controller = LiveTvGuideController(now: () => currentClock);
    addTearDown(controller.dispose);

    final liveTv = _FakeLiveTvSupport(
      scheduleBuilder: (from, to) => [
        LiveTvProgram(
          title: 'Show @ ${from?.toIso8601String()}',
          beginsAt: (from ?? currentClock).millisecondsSinceEpoch ~/ 1000,
          endsAt: (from ?? currentClock).add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000,
          channelIdentifier: 'ch-1',
        ),
      ],
    );
    final (:provider, manager: _) = _buildProviderWithServers([(client: _FakeMediaServerClient(liveTv), dvrKey: '1')]);

    // Time advances 2 hours before initial loadAll runs -> loadAll must fetch 11:30..17:30 UTC, not 09:30..15:30.
    currentClock = DateTime.utc(2026, 12, 1, 12, 5);
    await controller.loadAll(provider);

    expect(controller.gridStart, DateTime.utc(2026, 12, 1, 11, 30));
    expect(controller.gridEnd, DateTime.utc(2026, 12, 1, 17, 30));
    expect(liveTv.scheduleRequests.last.from, DateTime.utc(2026, 12, 1, 11, 30));
    expect(liveTv.scheduleRequests.last.to, DateTime.utc(2026, 12, 1, 17, 30));
    expect(controller.programs.single.title, 'Show @ 2026-12-01T11:30:00.000Z');

    // Time advances 8 hours (sleeping device) -> refreshSchedule advances window to 19:30..01:30 UTC and fetches it.
    currentClock = DateTime.utc(2026, 12, 1, 20, 15);
    await controller.refreshSchedule(provider);

    expect(controller.gridStart, DateTime.utc(2026, 12, 1, 19, 30));
    expect(controller.gridEnd, DateTime.utc(2026, 12, 2, 1, 30));
    expect(liveTv.scheduleRequests.last.from, DateTime.utc(2026, 12, 1, 19, 30));
    expect(liveTv.scheduleRequests.last.to, DateTime.utc(2026, 12, 2, 1, 30));
    expect(controller.programs.single.title, 'Show @ 2026-12-01T19:30:00.000Z');

    // User shifts window +6h -> background refreshSchedule keeps shifted window unless forceWindowReset: true.
    await controller.shiftTimeWindow(6, provider);
    expect(controller.gridStart, DateTime.utc(2026, 12, 2, 1, 30));

    currentClock = DateTime.utc(2026, 12, 1, 21, 15);
    await controller.refreshSchedule(provider);
    expect(liveTv.scheduleRequests.last.from, DateTime.utc(2026, 12, 2, 1, 30));

    await controller.refreshSchedule(provider, forceWindowReset: true);
    expect(controller.gridStart, DateTime.utc(2026, 12, 1, 20, 30));
    expect(liveTv.scheduleRequests.last.from, DateTime.utc(2026, 12, 1, 20, 30));
  });

  test(
    'reloadGuide resets shifted window, invokes server DVR reloadGuide best-effort (ignoring errors & empty dvrKey), and reloads channels and programs',
    () async {
      var currentClock = DateTime.utc(2026, 12, 1, 12, 10);
      final controller = LiveTvGuideController(now: () => currentClock);
      addTearDown(controller.dispose);

      final dvrOk = _FakeLiveTvDvrSupport();
      final dvrForbidden = _FakeLiveTvDvrSupport(reloadError: StateError('403 Forbidden'));
      final dvrEmptyKey = _FakeLiveTvDvrSupport();

      final liveTv1 = _FakeLiveTvSupport(
        serverId: 'srv-1',
        dvr: dvrOk,
        scheduleBuilder: (from, _) => [
          LiveTvProgram(
            title: 'Reloaded Show 1 @ ${from?.toIso8601String()}',
            beginsAt: (from ?? currentClock).millisecondsSinceEpoch ~/ 1000,
            endsAt: (from ?? currentClock).add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000,
            channelIdentifier: 'ch-1',
          ),
        ],
      );
      final liveTv2 = _FakeLiveTvSupport(
        serverId: 'srv-2',
        dvr: dvrForbidden,
        channels: [LiveTvChannel(key: 'ch-2', number: '4.1', callSign: 'CBS', title: 'CBS', serverId: 'srv-2')],
      );
      final liveTv3 = _FakeLiveTvSupport(
        serverId: 'srv-3',
        dvr: dvrEmptyKey,
        channels: [LiveTvChannel(key: 'ch-3', number: '7.1', callSign: 'ABC', title: 'ABC', serverId: 'srv-3')],
      );

      final (:provider, manager: _) = _buildProviderWithServers([
        (client: _FakeMediaServerClient(liveTv1, id: 'srv-1'), dvrKey: 'dvr-1'),
        (client: _FakeMediaServerClient(liveTv2, id: 'srv-2'), dvrKey: 'dvr-2'),
        (client: _FakeMediaServerClient(liveTv3, id: 'srv-3'), dvrKey: '   '),
      ]);

      await controller.loadAll(provider);
      await controller.shiftTimeWindow(6, provider);
      expect(controller.gridStart, DateTime.utc(2026, 12, 1, 17, 30));

      // Add a new channel on srv-1 and advance clock by 3 hours before reloading guide.
      liveTv1._channels = [
        LiveTvChannel(key: 'ch-1', number: '2.1', callSign: 'NBC', title: 'NBC', serverId: 'srv-1'),
        LiveTvChannel(key: 'ch-9', number: '9.1', callSign: 'PBS', title: 'PBS', serverId: 'srv-1'),
      ];
      currentClock = DateTime.utc(2026, 12, 1, 15, 20);

      await controller.reloadGuide(provider);

      // Server DVR reload attempted for non-empty dvrKeys; throwing DVR did not abort reload.
      expect(dvrOk.reloadedDvrKeys, ['dvr-1']);
      expect(dvrForbidden.reloadedDvrKeys, ['dvr-2']);
      expect(dvrEmptyKey.reloadedDvrKeys, isEmpty);

      // Shifted time window was reset to currentClock (15:20 -> 14:30..20:30 UTC) and channels + programs reloaded.
      expect(controller.gridStart, DateTime.utc(2026, 12, 1, 14, 30));
      expect(controller.gridEnd, DateTime.utc(2026, 12, 1, 20, 30));
      expect(liveTv1.scheduleRequests.last.from, DateTime.utc(2026, 12, 1, 14, 30));
      expect(controller.allChannels.map((c) => c.key), containsAll(['ch-1', 'ch-2', 'ch-3', 'ch-9']));
      expect(controller.programs.map((p) => p.title), contains('Reloaded Show 1 @ 2026-12-01T14:30:00.000Z'));

      // Subsequent automatic advancement works again because _userShiftedTimeWindow was cleared.
      currentClock = DateTime.utc(2026, 12, 1, 16, 40);
      expect(controller.advanceTimeRangeIfStale(), isTrue);
      expect(controller.gridStart, DateTime.utc(2026, 12, 1, 16, 0));
    },
  );

  test(
    'overlapping loadPrograms ignores stale out-of-order responses and overlapping reloadGuide coalesces cleanly',
    () async {
      final currentClock = DateTime.utc(2026, 12, 1, 12, 10);
      final controller = LiveTvGuideController(now: () => currentClock);
      addTearDown(controller.dispose);

      final firstFetch = Completer<List<LiveTvProgram>>();
      final secondFetch = Completer<List<LiveTvProgram>>();
      var fetchIndex = 0;

      final dvr = _FakeLiveTvDvrSupport();
      final liveTv = _FakeLiveTvSupport(
        serverId: 'srv-1',
        dvr: dvr,
        asyncScheduleBuilder: (from, to) {
          fetchIndex++;
          if (fetchIndex == 1) return firstFetch.future;
          if (fetchIndex == 2) return secondFetch.future;
          return Future.value(const []);
        },
      );
      final (:provider, manager: _) = _buildProviderWithServers([
        (client: _FakeMediaServerClient(liveTv, id: 'srv-1'), dvrKey: 'dvr-1'),
      ]);

      await controller.loadChannels(provider);

      // Start a slow background refresh, then immediately trigger a +6h shift.
      final staleFuture = controller.refreshSchedule(provider);
      final newerFuture = controller.shiftTimeWindow(6, provider);

      // Newer fetch completes first -> populates programs and clears loading flag.
      final newerStart = DateTime.utc(2026, 12, 1, 18, 0).millisecondsSinceEpoch ~/ 1000;
      secondFetch.complete([
        LiveTvProgram(
          title: 'Evening News',
          beginsAt: newerStart,
          endsAt: newerStart + 3600,
          channelIdentifier: 'ch-1',
        ),
      ]);
      await newerFuture;
      expect(controller.isLoadingPrograms, isFalse);
      expect(controller.programs.single.title, 'Evening News');

      // Stale fetch completes second -> must NOT overwrite Evening News.
      final staleStart = DateTime.utc(2026, 12, 1, 12, 0).millisecondsSinceEpoch ~/ 1000;
      firstFetch.complete([
        LiveTvProgram(
          title: 'Stale Noon Show',
          beginsAt: staleStart,
          endsAt: staleStart + 3600,
          channelIdentifier: 'ch-1',
        ),
      ]);
      await staleFuture;
      expect(controller.programs.single.title, 'Evening News');

      // Overlapping reloadGuide calls only invoke DVR reload once while in flight.
      final reload1 = controller.reloadGuide(provider);
      final reload2 = controller.reloadGuide(provider);
      await Future.wait([reload1, reload2]);
      expect(dvr.reloadedDvrKeys, ['dvr-1']);
    },
  );

  testWidgets(
    'LiveTvGuideShell refreshes EPG on AppLifecycleState.resumed, runs 5m EPG & 30s clock timers, wires Reload Guide, and cleans up timers on dispose',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var currentClock = DateTime.utc(2026, 12, 1, 12, 15);
      final dvr = _FakeLiveTvDvrSupport();
      final ch1 = LiveTvChannel(key: 'ch-1', number: '2.1', callSign: 'NBC', title: 'NBC', serverId: 'srv-1');

      LiveTvProgram prog(String title, DateTime start, DateTime end) => LiveTvProgram(
        title: title,
        beginsAt: start.millisecondsSinceEpoch ~/ 1000,
        endsAt: end.millisecondsSinceEpoch ~/ 1000,
        channelIdentifier: 'ch-1',
      );

      final liveTv = _FakeLiveTvSupport(
        serverId: 'srv-1',
        dvr: dvr,
        channels: [ch1],
        scheduleBuilder: (from, to) {
          final anchor = from ?? currentClock;
          return [
            prog('Early News', DateTime.utc(2026, 12, 1, 12, 0), DateTime.utc(2026, 12, 1, 12, 30)),
            prog('Midday Live', DateTime.utc(2026, 12, 1, 12, 30), DateTime.utc(2026, 12, 1, 13, 0)),
            prog(
              'Prime Slot @ ${anchor.hour}:${anchor.minute.toString().padLeft(2, '0')}',
              anchor,
              anchor.add(const Duration(hours: 1)),
            ),
          ];
        },
      );
      final (:provider, manager: _) = _buildProviderWithServers([
        (client: _FakeMediaServerClient(liveTv, id: 'srv-1'), dvrKey: 'dvr-1'),
      ]);

      final guide = LiveTvGuideController(now: () => currentClock)
        ..seedForTest(
          channels: [ch1],
          programs: [
            prog('Early News', DateTime.utc(2026, 12, 1, 12, 0), DateTime.utc(2026, 12, 1, 12, 30)),
            prog('Midday Live', DateTime.utc(2026, 12, 1, 12, 30), DateTime.utc(2026, 12, 1, 13, 0)),
          ],
        );
      addTearDown(guide.dispose);

      await withMockPlayerChannels(
        methodChannelName: 'com.plezy/exo_player',
        eventChannelName: 'com.plezy/exo_player/events',
        methodHandler: (MethodCall call) async => call.method == 'initialize' ? true : null,
        testBody: () async {
          final playerCtrl = LiveTvPlayerController(
            playerFactory: ({required useExoPlayer, required hardwareDecoding}) => PlayerAndroid(),
            sessionStarterOverride: (_) async => _StubLiveSession(),
            manageCoordinator: false,
          );

          try {
            await tester.runAsync(() => playerCtrl.tuneChannel(ch1));

            await tester.pumpWidget(
              TranslationProvider(
                child: ChangeNotifierProvider<MultiServerProvider>.value(
                  value: provider,
                  child: MaterialApp(
                    home: LiveTvGuideShell(guideController: guide, playerController: playerCtrl, autoLoad: false),
                  ),
                ),
              ),
            );
            await tester.pump();

            // 1. 30-second UI clock tick updates currentProgramFor across program boundaries without waiting 5m.
            guide.setMode(LiveTvOverlayMode.bottomInfoBar);
            await tester.pump();
            expect(find.byType(BottomInfoBar), findsOneWidget);
            expect(tester.widget<BottomInfoBar>(find.byType(BottomInfoBar)).currentProgram?.title, 'Early News');

            currentClock = DateTime.utc(2026, 12, 1, 12, 31);
            await tester.pump(const Duration(seconds: 30));
            expect(tester.widget<BottomInfoBar>(find.byType(BottomInfoBar)).currentProgram?.title, 'Midday Live');
            expect(liveTv.scheduleRequests, isEmpty);

            // 2. 5-minute periodic EPG refresh runs even on the provided/adopted controller path.
            currentClock = DateTime.utc(2026, 12, 1, 12, 35);
            await tester.pump(const Duration(minutes: 5));
            await tester.pump();
            expect(liveTv.scheduleRequests, hasLength(1));
            expect(liveTv.scheduleRequests.last.from, DateTime.utc(2026, 12, 1, 12, 0));

            // 3. AppLifecycleState.resumed (e.g. waking Firestick hours later) immediately advances window & refreshes EPG.
            currentClock = DateTime.utc(2026, 12, 1, 20, 40);
            tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
            tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
            await tester.pump();
            await tester.pump();

            expect(guide.gridStart, DateTime.utc(2026, 12, 1, 20, 0));
            expect(liveTv.scheduleRequests, hasLength(2));
            expect(liveTv.scheduleRequests.last.from, DateTime.utc(2026, 12, 1, 20, 0));

            // 4. Reload Guide in PreviewGuideOverlay and QuickSettingsDrawer calls guide.reloadGuide (server DVR + window reset).
            await guide.shiftTimeWindow(6, provider);
            expect(guide.gridStart, DateTime.utc(2026, 12, 2, 2, 0));

            guide.enterPreviewGuide();
            await tester.pump();
            tester.widget<PreviewGuideOverlay>(find.byType(PreviewGuideOverlay)).onReloadGuide();
            await tester.pump();
            await tester.pump();

            expect(dvr.reloadedDvrKeys, ['dvr-1']);
            expect(guide.gridStart, DateTime.utc(2026, 12, 1, 20, 0));

            guide.openQuickSettings();
            await tester.pump();
            tester.widget<QuickSettingsDrawer>(find.byType(QuickSettingsDrawer)).onReloadGuide();
            await tester.pump();
            await tester.pump();
            expect(dvr.reloadedDvrKeys, ['dvr-1', 'dvr-1']);

            // 5. Disposing LiveTvGuideShell cancels both refresh timers cleanly with zero leaks.
            final requestsBeforeDispose = liveTv.scheduleRequests.length;
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
            await tester.pump(const Duration(minutes: 10));
            expect(liveTv.scheduleRequests.length, requestsBeforeDispose);
          } finally {
            await tester.runAsync(() => playerCtrl.shutdown());
            playerCtrl.dispose();
          }
        },
      );
    },
  );
}
