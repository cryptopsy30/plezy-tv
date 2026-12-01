import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/live_tv_support.dart';
import 'package:plezy/media/media_source_info.dart';
import 'package:plezy/models/livetv_capture_buffer.dart';
import 'package:plezy/models/livetv_channel.dart';
import 'package:plezy/models/livetv_guide/live_tv_guide_models.dart';
import 'package:plezy/models/livetv_program.dart';
import 'package:plezy/mpv/player/platform/player_android.dart';
import 'package:plezy/mpv/player/platform/player_windows.dart';
import 'package:plezy/screens/livetv/tv_guide/controllers/live_tv_player_controller.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/bottom_info_bar.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/program_action_sheet.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/reminder_banner_overlay.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/side_channel_drawer.dart';
import 'package:plezy/services/livetv/live_tv_history_store.dart';
import 'package:plezy/services/livetv/live_tv_reminder_service.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../test_helpers/prefs.dart';

class _Phase3MockSession extends LiveTvPlaybackSession {
  final CaptureBuffer? initialBuffer;
  final List<int?> requestedOffsets = [];

  _Phase3MockSession({this.initialBuffer});

  @override
  LiveProgramInfo get program => const LiveProgramInfo(id: 'prog-1', durationMs: 3600000);

  @override
  LiveTvBackgroundPolicy get backgroundPolicy => LiveTvBackgroundPolicy.retainSession;

  @override
  CaptureBuffer? get captureBuffer => initialBuffer;

  @override
  List<MediaSubtitleTrack> get subtitleTracks => const [];

  @override
  bool get canTimeShift => initialBuffer != null;

  @override
  Future<String?> streamUrlAt({int? offsetSeconds, MediaSubtitleTrack? subtitleTrack}) async {
    requestedOffsets.add(offsetSeconds);
    return offsetSeconds == null
        ? 'http://127.0.0.1:32400/live/edge.m3u8'
        : 'http://127.0.0.1:32400/live/offset_$offsetSeconds.m3u8';
  }

  @override
  Future<LiveTimelineUpdate?> reportTimeline({
    required String state,
    required int positionMs,
    required int durationMs,
  }) async {
    if (initialBuffer == null) return null;
    return LiveTimelineUpdate(captureBuffer: initialBuffer, playbackStream: initialBuffer);
  }

  @override
  Future<void> discard() async {}

  @override
  Future<LiveTvPlaybackSession?> recover({required bool directStream, required bool directStreamAudio}) async => this;
}

LiveTvChannel _sampleChannel({String key = 'ch1', String number = '4.1', String name = 'NBC HD'}) {
  return LiveTvChannel(
    key: key,
    identifier: key,
    title: name,
    number: number,
    hd: true,
    serverId: 'srv-1',
    serverName: 'Home Plex',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const exoChannel = MethodChannel('com.plezy/exo_player');
  const mpvChannel = MethodChannel('com.plezy/mpv_player');
  const mpvEvents = MethodChannel('com.plezy/mpv_player/events');
  const exoEvents = MethodChannel('com.plezy/exo_player/events');
  final Map<String, String> recordedProps = {};
  final List<List<String>> recordedCommands = [];

  setUpAll(() async {
    await initializeDateFormatting('en');
    await LocaleSettings.setLocale(AppLocale.en);
  });

  setUp(() async {
    recordedProps.clear();
    recordedCommands.clear();
    resetSharedPreferencesForTest();
    SharedPreferences.setMockInitialValues({});
    SettingsService.resetForTesting();
    await SettingsService.getInstance();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(exoEvents, (_) async {
      return null;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(mpvEvents, (_) async {
      return null;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(exoChannel, (
      call,
    ) async {
      if (call.method == 'setProperty' && call.arguments is Map) {
        final args = Map<Object?, Object?>.from(call.arguments as Map);
        recordedProps['${args['name']}'] = '${args['value']}';
      } else if (call.method == 'command' && call.arguments is Map) {
        final args = Map<Object?, Object?>.from(call.arguments as Map);
        final list = (args['args'] as List?)?.map((e) => '$e').toList() ?? const <String>[];
        recordedCommands.add(list);
      }
      return call.method == 'initialize' ? true : null;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(mpvChannel, (
      call,
    ) async {
      if (call.method == 'setProperty' && call.arguments is Map) {
        final args = Map<Object?, Object?>.from(call.arguments as Map);
        recordedProps['${args['name']}'] = '${args['value']}';
      } else if (call.method == 'command' && call.arguments is Map) {
        final args = Map<Object?, Object?>.from(call.arguments as Map);
        final list = (args['args'] as List?)?.map((e) => '$e').toList() ?? const <String>[];
        recordedCommands.add(list);
      }
      return call.method == 'initialize' ? true : null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(exoChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(mpvChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(exoEvents, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(mpvEvents, null);
  });

  group('LiveTvReminderService', () {
    test('fires 1-minute reminder, runs 10s auto-switch countdown, and persists across restarts', () async {
      var fakeNow = DateTime.fromMillisecondsSinceEpoch(1_700_000_000_000);
      final switched = <LiveTvProgramReminder>[];
      final store = await LiveTvHistoryStore.load();

      final service = LiveTvReminderService(historyStore: store, now: () => fakeNow, onAutoSwitch: switched.add);
      addTearDown(service.dispose);

      final channel = _sampleChannel();
      final futureStandard = LiveTvProgram(
        title: 'Evening News',
        beginsAt: 1_700_000_120, // T+120s
        endsAt: 1_700_001_920,
      );
      final futureAuto = LiveTvProgram(
        title: 'Big Game',
        beginsAt: 1_700_000_200, // T+200s
        endsAt: 1_700_003_800,
      );

      await service.scheduleReminder(channel: channel, program: futureStandard, autoSwitch: false);
      await service.scheduleReminder(channel: channel, program: futureAuto, autoSwitch: true);
      expect(service.hasReminder(channel, futureStandard), isTrue);
      expect(service.hasReminder(channel, futureAuto), isTrue);
      expect(service.activeAlert, isNull);

      // Verify persistence round-trip before alerts fire.
      final reloaded = LiveTvReminderService(historyStore: store, now: () => fakeNow);
      addTearDown(reloaded.dispose);
      expect(reloaded.reminders.length, 2);

      // Advance to T+75s (45s before Evening News): standard alert must fire.
      fakeNow = DateTime.fromMillisecondsSinceEpoch(1_700_000_075_000);
      service.evaluateNow();
      expect(service.activeAlert, isNotNull);
      expect(service.activeAlert!.reminder.programTitle, 'Evening News');
      expect(service.activeAlert!.isAutoSwitchCountdown, isFalse);

      // Dismiss standard alert.
      await service.dismissActiveAlert();
      expect(service.activeAlert, isNull);
      expect(service.hasReminder(channel, futureStandard), isFalse);

      // Advance to T+192s (8s before Big Game): auto-switch countdown must show 8s.
      fakeNow = DateTime.fromMillisecondsSinceEpoch(1_700_000_192_000);
      service.evaluateNow();
      expect(service.activeAlert, isNotNull);
      expect(service.activeAlert!.isAutoSwitchCountdown, isTrue);
      expect(service.activeAlert!.autoSwitchCountdownSeconds, 8);
      expect(switched, isEmpty);

      // Advance to T+200s (program start): auto-switch must trigger and clear reminder.
      fakeNow = DateTime.fromMillisecondsSinceEpoch(1_700_000_200_000);
      service.evaluateNow();
      expect(switched.length, 1);
      expect(switched.first.programTitle, 'Big Game');
      expect(service.activeAlert, isNull);
      expect(service.reminders, isEmpty);
    });
  });

  group('LiveTvPlayerController Hybrid Timeshift', () {
    test('uses server CaptureBuffer when available and seeks/jumps back to live edge', () async {
      var fakeNow = DateTime.fromMillisecondsSinceEpoch(1_700_000_300_000);
      final store = await LiveTvHistoryStore.load();
      final buffer = const CaptureBuffer(startedAt: 1_700_000_000, seekStartSeconds: 0, seekEndSeconds: 300);
      final session = _Phase3MockSession(initialBuffer: buffer);

      final controller = LiveTvPlayerController(
        historyStore: store,
        playerFactory: ({required useExoPlayer, required hardwareDecoding}) => PlayerWindows(),
        sessionStarterOverride: (_) async => session,
        manageCoordinator: false,
        now: () => fakeNow,
      );
      addTearDown(controller.dispose);

      await controller.tuneChannel(_sampleChannel());
      expect(controller.hasServerCaptureBuffer, isTrue);
      expect(controller.isAtLiveEdge, isTrue);
      expect(controller.behindLiveSeconds, 0);
      expect(recordedProps['force-seekable'], 'no');
      expect(recordedProps['cache'], 'yes');
      expect(int.tryParse(recordedProps['demuxer-max-bytes'] ?? ''), greaterThan(0));

      // Watching live while time advances between 10s heartbeats must stay pinned
      // at the live edge (100%) instead of sawtoothing full <-> almost-full.
      fakeNow = fakeNow.add(const Duration(seconds: 6));
      final liveEnd = controller.effectiveCaptureBuffer!.seekableEndEpoch;
      expect(liveEnd, 1_700_000_306);
      expect(controller.epochForPosition(Duration.zero), liveEnd);
      expect(controller.isAtLiveEdge, isTrue);
      expect(controller.behindLiveSeconds, 0);

      // Seek 120 seconds behind live edge (epoch 1_700_000_186 -> offset 186s).
      final ok = await controller.seekToEpoch(1_700_000_186);
      expect(ok, isTrue);
      expect(session.requestedOffsets.last, 186);
      expect(controller.isAtLiveEdge, isFalse);
      expect(controller.behindLiveSeconds, closeTo(120, 2));

      // Jump back to live edge requests offsetSeconds == null and re-pins to 100%.
      await controller.jumpToLive();
      expect(session.requestedOffsets.last, isNull);
      expect(controller.isAtLiveEdge, isTrue);
      expect(controller.behindLiveSeconds, 0);
      expect(controller.epochForPosition(Duration.zero), controller.effectiveCaptureBuffer!.seekableEndEpoch);
    });

    test('tracks local pause/rewind offset when no CaptureBuffer exists and persists cache cap', () async {
      var fakeNow = DateTime.fromMillisecondsSinceEpoch(1_700_000_000_000);
      final store = await LiveTvHistoryStore.load();
      final session = _Phase3MockSession(initialBuffer: null);

      final controller = LiveTvPlayerController(
        historyStore: store,
        playerFactory: ({required useExoPlayer, required hardwareDecoding}) => PlayerAndroid(),
        sessionStarterOverride: (_) async => session,
        manageCoordinator: false,
        now: () => fakeNow,
      );
      addTearDown(controller.dispose);

      await controller.tuneChannel(_sampleChannel());
      expect(controller.hasServerCaptureBuffer, isFalse);
      expect(controller.isAtLiveEdge, isTrue);

      await controller.togglePlayPause();
      expect(controller.isPaused, isTrue);
      fakeNow = fakeNow.add(const Duration(seconds: 45));
      expect(controller.behindLiveSeconds, 45);
      expect(controller.isAtLiveEdge, isFalse);

      await controller.togglePlayPause();
      expect(controller.isPaused, isFalse);
      expect(controller.behindLiveSeconds, 45);

      await controller.seekRelative(-10);
      expect(controller.behindLiveSeconds, 55);

      await controller.jumpToLive();
      expect(controller.behindLiveSeconds, 0);
      expect(controller.isAtLiveEdge, isTrue);

      await controller.setTimeshiftCacheMb(128);
      expect(store.timeshiftCacheMb, isNotNull);
    });
  });

  group('Phase 3 Overlays & Redesigned BottomInfoBar Layout', () {
    final viewports = <({String name, Size size, double dpr})>[
      (name: 'TV 1080p', size: const Size(1920, 1080), dpr: 1.0),
      (name: 'Desktop 1280x720', size: const Size(1280, 720), dpr: 1.5),
      (name: 'Small window 640x480', size: const Size(640, 480), dpr: 1.25),
      (name: 'Mobile Portrait 390x844', size: const Size(390, 844), dpr: 2.0),
    ];

    for (final vp in viewports) {
      testWidgets('redesigned BottomInfoBar + timeshift bar fits cleanly on ${vp.name}', (tester) async {
        tester.view.devicePixelRatio = vp.dpr;
        tester.view.physicalSize = Size(vp.size.width * vp.dpr, vp.size.height * vp.dpr);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final player = PlayerAndroid();
        addTearDown(player.dispose);

        final nowEpoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final currentProg = LiveTvProgram(title: 'Live Match', beginsAt: nowEpoch - 900, endsAt: nowEpoch + 2700);
        final nextProg = LiveTvProgram(title: 'Postgame Show', beginsAt: nowEpoch + 2700, endsAt: nowEpoch + 4500);
        final buffer = CaptureBuffer(startedAt: (nowEpoch - 600).toDouble(), seekStartSeconds: 0, seekEndSeconds: 600);

        await tester.pumpWidget(
          TranslationProvider(
            child: MaterialApp(
              theme: ThemeData.dark(),
              home: Scaffold(
                backgroundColor: Colors.black,
                body: BottomInfoBar(
                  channel: _sampleChannel(),
                  currentProgram: currentProg,
                  nextProgram: nextProg,
                  recentChannels: [_sampleChannel(key: 'ch2', number: '7.1', name: 'ABC HD')],
                  isFavorite: true,
                  isMuted: false,
                  hasPreviousChannel: true,
                  opacity: 0.82,
                  enableBlur: false,
                  player: player,
                  captureBuffer: buffer,
                  epochForPosition: (_) => nowEpoch - 75,
                  isPaused: false,
                  isAtLiveEdge: false,
                  behindLiveSeconds: 75,
                  onTogglePlayPause: () {},
                  onSeekRelativeSeconds: (_) {},
                  onSeekToEpoch: (_) {},
                  onJumpToLive: () {},
                  onSelectRecent: (_) {},
                  onPreviousChannel: () {},
                  onToggleFavorite: () {},
                  onOpenTransparentEpg: () {},
                  onOpenPreviewGuide: () {},
                  onOpenSideChannelList: () {},
                  onToggleMute: () {},
                  onOpenSearch: () {},
                  onEnterPip: () {},
                  onCycleAspectMode: () {},
                  onOpenQuickSettings: () {},
                  onExitLiveTv: () {},
                  onClose: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        for (final label in [
          t.liveTvGuide.overlayGuide,
          t.liveTvGuide.previewGuide,
          t.liveTvGuide.quickSettings,
          t.liveTvGuide.exitLiveTv,
          t.liveTv.goToLive,
        ]) {
          final finder = find.text(label);
          expect(finder, findsOneWidget);
          final rect = tester.getRect(finder);
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(vp.size.width + 0.5));
          expect(rect.bottom, lessThanOrEqualTo(vp.size.height + 0.5));
        }
      });
    }

    testWidgets('ProgramActionSheet respects DVR permission gating and ReminderBannerOverlay renders countdown', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 2.0;
      tester.view.physicalSize = const Size(390 * 2.0, 844 * 2.0);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final futureEpoch = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
      final futureProgram = LiveTvProgram(
        title: 'Championship Finals',
        summary: 'Live coverage from the stadium.',
        beginsAt: futureEpoch,
        endsAt: futureEpoch + 7200,
      );

      // Permission-gated: canRecord == false hides Record button.
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: Stack(
                children: [
                  ProgramActionSheet(
                    channel: _sampleChannel(),
                    program: futureProgram,
                    canRecord: false,
                    opacity: 0.85,
                    enableBlur: false,
                    onWatchChannel: () {},
                    onSetReminder: () {},
                    onSetAutoSwitch: () {},
                    onRecord: () {},
                    onClose: () {},
                  ),
                  ReminderBannerOverlay(
                    alert: LiveTvActiveReminderAlert(
                      reminder: LiveTvProgramReminder(
                        id: 'r1',
                        channelScopeKey: 'srv-1::ch1',
                        channelName: 'NBC HD',
                        channelNumber: '4.1',
                        programTitle: 'Championship Finals',
                        beginsAt: futureEpoch,
                        autoSwitch: true,
                      ),
                      autoSwitchCountdownSeconds: 7,
                    ),
                    onSwitchNow: () {},
                    onDismiss: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text(t.liveTvGuide.setReminder), findsOneWidget);
      expect(find.text(t.liveTvGuide.autoSwitch), findsOneWidget);
      expect(find.text(t.liveTv.record), findsNothing);
      expect(find.text(t.liveTvGuide.switchNow), findsOneWidget);
    });

    testWidgets('SideChannelDrawer shows two-column vertical schedule with D-pad navigation', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1920, 1080);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final nowEpoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final ch1 = _sampleChannel(key: 'ch1', number: '4.1', name: 'NBC HD');
      final ch2 = _sampleChannel(key: 'ch2', number: '7.1', name: 'ABC HD');
      final endedProg = LiveTvProgram(title: 'Old Broadcast', beginsAt: nowEpoch - 7200, endsAt: nowEpoch - 3600);
      final liveProg1 = LiveTvProgram(title: 'Evening News', beginsAt: nowEpoch - 600, endsAt: nowEpoch + 1200);
      final nextProg1 = LiveTvProgram(title: 'Prime Drama', beginsAt: nowEpoch + 1200, endsAt: nowEpoch + 4800);
      final liveProg2 = LiveTvProgram(title: 'Sports Center', beginsAt: nowEpoch - 300, endsAt: nowEpoch + 3300);

      LiveTvChannel? tunedChannel;
      LiveTvProgram? optionedProgram;
      var closed = false;

      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              backgroundColor: Colors.black,
              body: SideChannelDrawer(
                groups: const [
                  LiveTvGuideGroup(id: 'all', label: 'All Channels', kind: LiveTvGuideGroupKind.all, channelCount: 2),
                ],
                selectedGroupId: 'all',
                channels: [ch1, ch2],
                playingChannel: ch1,
                currentProgramFor: (ch) => ch.key == 'ch1' ? liveProg1 : liveProg2,
                programsForChannel: (ch) => ch.key == 'ch1' ? [endedProg, liveProg1, nextProg1] : [liveProg2],
                isFavorite: (_) => false,
                opacity: 0.8,
                enableBlur: false,
                use24HourClock: true,
                onSelectGroup: (_) {},
                onSelectChannel: (ch) => tunedChannel = ch,
                onProgramOptions: (_, p) => optionedProgram = p,
                onClose: () => closed = true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      // Ended past programs are filtered out; current & upcoming programs appear in the schedule column.
      expect(find.text('Old Broadcast'), findsNothing);
      expect(find.text('Prime Drama'), findsOneWidget);

      // Right moves focus into the vertical schedule, Down focuses the upcoming program, Enter opens program options.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(optionedProgram?.title, 'Prime Drama');

      // Up returns to live program; Enter tunes the channel immediately.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(tunedChannel?.key, 'ch1');

      // Left returns to Channels; Down switches preview schedule to ch2; Right -> Right closes drawer.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(find.text('Prime Drama'), findsNothing);
      expect(find.text('Sports Center'), findsAtLeastNWidgets(2));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(closed, isTrue);
    });
  });
}
