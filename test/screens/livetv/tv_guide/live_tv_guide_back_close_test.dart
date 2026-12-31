import 'dart:async';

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
import 'package:plezy/screens/livetv/tv_guide/controllers/live_tv_guide_controller.dart';
import 'package:plezy/screens/livetv/tv_guide/controllers/live_tv_player_controller.dart';
import 'package:plezy/screens/livetv/tv_guide/live_tv_guide_shell.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/bottom_info_bar.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/preview_guide_overlay.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/quick_settings_drawer.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/side_channel_drawer.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/transparent_epg_overlay.dart';
import 'package:plezy/services/settings_service.dart';

import '../../../test_helpers/mock_player_channels.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    await SettingsService.getInstance();
    await initializeDateFormatting();
    await LocaleSettings.setLocale(AppLocale.en);
  });

  test('LiveTvGuideController.handleBackPressed closes transparentEpg and previewGuide when playing a channel', () {
    final controller = LiveTvGuideController();
    addTearDown(controller.dispose);

    final t0 = DateTime(2026, 12, 30, 20, 0, 0);

    // Back while transparentEpg is open returns to fullscreen video without exiting Live TV.
    controller.setMode(LiveTvOverlayMode.transparentEpg);
    expect(controller.handleBackPressed(now: t0, hasPlayingChannel: true), isFalse);
    expect(controller.mode, LiveTvOverlayMode.fullscreen);

    // Back while previewGuide is open WITH an active/tuning channel dismisses the guide to fullscreen.
    controller.enterPreviewGuide();
    expect(controller.mode, LiveTvOverlayMode.previewGuide);
    expect(
      controller.handleBackPressed(now: t0.add(const Duration(milliseconds: 500)), hasPlayingChannel: true),
      isFalse,
    );
    expect(controller.mode, LiveTvOverlayMode.fullscreen);

    // Back while previewGuide is open WITHOUT a playing channel exits Live TV.
    controller.enterPreviewGuide();
    expect(controller.handleBackPressed(now: t0.add(const Duration(seconds: 1)), hasPlayingChannel: false), isTrue);
  });

  testWidgets('TransparentEpgOverlay Close button invokes onClose without invoking onExitLiveTv', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    final nowEpoch = now.millisecondsSinceEpoch ~/ 1000;
    final ch1 = LiveTvChannel(key: '1', number: '2.1', callSign: 'NBC', title: 'NBC');
    final prog1 = LiveTvProgram(
      title: 'Evening News',
      beginsAt: nowEpoch - 600,
      endsAt: nowEpoch + 1200,
      channelIdentifier: '1',
    );

    var closeCalls = 0;
    var exitCalls = 0;

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: TransparentEpgOverlay(
              channels: [ch1],
              programsForChannel: (_) => [prog1],
              isFavorite: (_) => false,
              playingChannel: ch1,
              gridStart: now.subtract(const Duration(minutes: 30)),
              gridEnd: now.add(const Duration(hours: 3)),
              isLoadingPrograms: false,
              opacity: 0.85,
              enableBlur: false,
              onSelectChannel: (_) {},
              onToggleFavorite: (_) {},
              onOpenSideChannelList: () {},
              onOpenPreviewGuide: () {},
              onOpenQuickSettings: () {},
              onClose: () => closeCalls++,
              onExitLiveTv: () => exitCalls++,
              onShiftTimeHours: (_) {},
              onJumpToNow: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text(t.common.close), findsOneWidget);
    expect(find.text(t.liveTvGuide.exitLiveTv), findsOneWidget);

    // Clicking Close invokes onClose without touching onExitLiveTv.
    await tester.tap(find.text(t.common.close));
    await tester.pump();
    expect(closeCalls, 1);
    expect(exitCalls, 0);

    // D-pad Up into toolbar -> navigate Right to Close -> Select also invokes onClose.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    // Toolbar items without optional search/sort/pip: preview_guide (0), quick_settings (1), close (2), exit (3).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(closeCalls, 2);
    expect(exitCalls, 0);
  });

  testWidgets(
    'LiveTvGuideShell Firestick Back closes transparentEpg and previewGuide to fullscreen without popping route on dual dispatch',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nowEpoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final ch1 = LiveTvChannel(key: '1', number: '2.1', callSign: 'NBC', title: 'NBC', hd: true);
      final prog1 = LiveTvProgram(
        title: 'Evening News',
        beginsAt: nowEpoch - 600,
        endsAt: nowEpoch + 1200,
        channelIdentifier: '1',
      );

      final guide = LiveTvGuideController()..seedForTest(channels: [ch1], programs: [prog1]);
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

            final navKey = GlobalKey<NavigatorState>();
            var routePopped = false;

            await tester.pumpWidget(
              TranslationProvider(
                child: MaterialApp(
                  navigatorKey: navKey,
                  home: const Scaffold(body: Text('Plezy Home')),
                ),
              ),
            );
            await tester.pump();

            unawaited(
              navKey.currentState!
                  .push<bool>(
                    MaterialPageRoute(
                      builder: (_) =>
                          LiveTvGuideShell(guideController: guide, playerController: playerCtrl, autoLoad: false),
                    ),
                  )
                  .then((_) => routePopped = true),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 350));

            expect(find.byType(LiveTvGuideShell), findsOneWidget);

            // 1. Enter fullscreen, then press Back once (after 200ms) to open TransparentEpgOverlay.
            guide.enterFullscreen();
            await tester.pump(const Duration(milliseconds: 200));
            await tester.sendKeyEvent(LogicalKeyboardKey.goBack, physicalKey: PhysicalKeyboardKey.escape);
            await tester.pump();
            expect(guide.mode, LiveTvOverlayMode.transparentEpg);
            expect(find.byType(TransparentEpgOverlay), findsOneWidget);
            expect(find.text(t.common.close), findsOneWidget);

            // 2. Advance 300ms (still within the 1.2s fullscreen double-back window!), then simulate
            // Firestick dual dispatch: KeyDownEvent(goBack) + immediate system popRoute (< 150ms).
            await tester.pump(const Duration(milliseconds: 300));
            await tester.sendKeyEvent(LogicalKeyboardKey.goBack, physicalKey: PhysicalKeyboardKey.escape);
            await tester.binding.handlePopRoute();
            await tester.pump(const Duration(milliseconds: 50));

            // Must close TransparentEpgOverlay to fullscreen and NEVER double-step or pop the route!
            expect(guide.mode, LiveTvOverlayMode.fullscreen);
            expect(find.byType(TransparentEpgOverlay), findsNothing);
            expect(find.byType(PreviewGuideOverlay), findsNothing);
            expect(routePopped, isFalse);
            expect(find.byType(LiveTvGuideShell), findsOneWidget);

            // 2b. Legitimate second Back in fullscreen within the 1200ms window (after >150ms) still opens
            // PreviewGuideOverlay without exiting Live TV.
            await tester.pump(const Duration(milliseconds: 250));
            await tester.sendKeyEvent(LogicalKeyboardKey.goBack, physicalKey: PhysicalKeyboardKey.escape);
            await tester.binding.handlePopRoute();
            await tester.pump(const Duration(milliseconds: 50));
            expect(guide.mode, LiveTvOverlayMode.previewGuide);
            expect(find.byType(PreviewGuideOverlay), findsOneWidget);
            expect(routePopped, isFalse);

            // 3. Open TransparentEpgOverlay, navigate D-pad Up into its toolbar, and press Back ->
            // closes cleanly to fullscreen without exiting to Plezy.
            guide.enterFullscreen();
            await tester.pump();
            guide.toggleTransparentEpg();
            await tester.pump(const Duration(milliseconds: 200));
            expect(find.byType(TransparentEpgOverlay), findsOneWidget);
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
            await tester.pump();
            await tester.sendKeyEvent(LogicalKeyboardKey.goBack, physicalKey: PhysicalKeyboardKey.escape);
            await tester.binding.handlePopRoute();
            await tester.pump(const Duration(milliseconds: 50));
            expect(guide.mode, LiveTvOverlayMode.fullscreen);
            expect(routePopped, isFalse);

            // 3b. Open TransparentEpgOverlay and tap its wired Close button -> returns to fullscreen.
            guide.toggleTransparentEpg();
            await tester.pump(const Duration(milliseconds: 200));
            expect(find.byType(TransparentEpgOverlay), findsOneWidget);
            await tester.tap(find.text(t.common.close));
            await tester.pump();
            expect(guide.mode, LiveTvOverlayMode.fullscreen);
            expect(routePopped, isFalse);

            // 4. Open PreviewGuideOverlay while ch1 is playing and simulate Firestick dual-dispatch Back ->
            // closes guide to fullscreen instead of exiting to Plezy Home!
            guide.enterPreviewGuide();
            await tester.pump(const Duration(milliseconds: 200));
            expect(find.byType(PreviewGuideOverlay), findsOneWidget);
            await tester.sendKeyEvent(LogicalKeyboardKey.goBack, physicalKey: PhysicalKeyboardKey.escape);
            await tester.binding.handlePopRoute();
            await tester.pump(const Duration(milliseconds: 50));

            expect(guide.mode, LiveTvOverlayMode.fullscreen);
            expect(find.byType(PreviewGuideOverlay), findsNothing);
            expect(routePopped, isFalse);
            expect(find.byType(LiveTvGuideShell), findsOneWidget);

            // 5. Explicit Exit Live TV in PreviewGuideOverlay while ch1 is playing still exits cleanly.
            guide.enterPreviewGuide();
            await tester.pump(const Duration(milliseconds: 200));
            expect(find.byType(PreviewGuideOverlay), findsOneWidget);
            await tester.tap(find.text(t.liveTvGuide.exitLiveTv));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 350));
            expect(routePopped, isTrue);
            expect(find.text('Plezy Home'), findsOneWidget);

            // Unmount before shutting down mock channels.
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
          } finally {
            await tester.runAsync(() => playerCtrl.shutdown());
            playerCtrl.dispose();
          }
        },
      );
    },
  );

  testWidgets(
    'LiveTvGuideShell Firestick dual-dispatch Back from QuickSettings, BottomInfoBar, and SideChannelDrawer stays fullscreen',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nowEpoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final ch1 = LiveTvChannel(key: '1', number: '2.1', callSign: 'NBC', title: 'NBC', hd: true);
      final prog1 = LiveTvProgram(
        title: 'Evening News',
        beginsAt: nowEpoch - 600,
        endsAt: nowEpoch + 1200,
        channelIdentifier: '1',
      );

      final guide = LiveTvGuideController()..seedForTest(channels: [ch1], programs: [prog1]);
      guide.enterPreviewGuide();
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
            final navKey = GlobalKey<NavigatorState>();
            var routePopped = false;

            await tester.pumpWidget(
              TranslationProvider(
                child: MaterialApp(
                  navigatorKey: navKey,
                  home: const Scaffold(body: Text('Plezy Home')),
                ),
              ),
            );
            await tester.pump();

            unawaited(
              navKey.currentState!
                  .push<bool>(
                    MaterialPageRoute(
                      builder: (_) =>
                          LiveTvGuideShell(guideController: guide, playerController: playerCtrl, autoLoad: false),
                    ),
                  )
                  .then((_) => routePopped = true),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 350));

            // 1. Exact Firestick flow: start on Preview Guide -> select channel twice to go fullscreen.
            expect(guide.mode, LiveTvOverlayMode.previewGuide);
            expect(find.byType(PreviewGuideOverlay), findsOneWidget);
            final previewOverlay = tester.widget<PreviewGuideOverlay>(find.byType(PreviewGuideOverlay));
            await tester.runAsync(() async {
              previewOverlay.onSelectChannel(ch1);
              await Future<void>.delayed(const Duration(milliseconds: 20));
            });
            await tester.pump();
            expect(playerCtrl.currentChannel?.key, ch1.key);
            expect(guide.mode, LiveTvOverlayMode.previewGuide);

            // Second select expands to fullscreen.
            tester.widget<PreviewGuideOverlay>(find.byType(PreviewGuideOverlay)).onSelectChannel(ch1);
            await tester.pump();
            expect(guide.mode, LiveTvOverlayMode.fullscreen);

            // 2. Open QuickSettingsDrawer -> Firestick dual-dispatch Back (KeyDownEvent(goBack) + handlePopRoute).
            guide.openQuickSettings();
            await tester.pump(const Duration(milliseconds: 200));
            expect(find.byType(QuickSettingsDrawer), findsOneWidget);

            await tester.sendKeyEvent(LogicalKeyboardKey.goBack, physicalKey: PhysicalKeyboardKey.escape);
            await tester.binding.handlePopRoute();
            await tester.pump(const Duration(milliseconds: 50));

            expect(guide.mode, LiveTvOverlayMode.fullscreen);
            expect(find.byType(QuickSettingsDrawer), findsNothing);
            expect(find.byType(PreviewGuideOverlay), findsNothing);
            expect(find.byType(TransparentEpgOverlay), findsNothing);
            expect(routePopped, isFalse);

            // 2b. Tap-outside on QuickSettingsDrawer immediately (<150ms) after Back still closes cleanly.
            guide.openQuickSettings();
            await tester.pump(const Duration(milliseconds: 20));
            expect(find.byType(QuickSettingsDrawer), findsOneWidget);
            await tester.tapAt(const Offset(50, 360));
            await tester.pump();
            expect(guide.mode, LiveTvOverlayMode.fullscreen);
            expect(find.byType(QuickSettingsDrawer), findsNothing);

            // 3. BottomInfoBar -> Firestick dual-dispatch Back stays fullscreen (never opens transparentEpg).
            await tester.pump(const Duration(milliseconds: 200));
            guide.toggleBottomInfoBar();
            await tester.pump();
            expect(find.byType(BottomInfoBar), findsOneWidget);

            await tester.sendKeyEvent(LogicalKeyboardKey.goBack, physicalKey: PhysicalKeyboardKey.escape);
            await tester.binding.handlePopRoute();
            await tester.pump(const Duration(milliseconds: 50));

            expect(guide.mode, LiveTvOverlayMode.fullscreen);
            expect(find.byType(BottomInfoBar), findsNothing);
            expect(find.byType(TransparentEpgOverlay), findsNothing);
            expect(find.byType(PreviewGuideOverlay), findsNothing);
            expect(routePopped, isFalse);

            // 3b. D-pad Up on BottomInfoBar immediately (<150ms) after Back still closes cleanly.
            guide.toggleBottomInfoBar();
            await tester.pump(const Duration(milliseconds: 20));
            expect(find.byType(BottomInfoBar), findsOneWidget);
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
            await tester.pump();
            expect(guide.mode, LiveTvOverlayMode.fullscreen);
            expect(find.byType(BottomInfoBar), findsNothing);

            // 4. SideChannelDrawer -> Firestick dual-dispatch Back stays fullscreen (never opens transparentEpg).
            await tester.pump(const Duration(milliseconds: 200));
            guide.openSideChannelList();
            await tester.pump();
            expect(find.byType(SideChannelDrawer), findsOneWidget);

            await tester.sendKeyEvent(LogicalKeyboardKey.goBack, physicalKey: PhysicalKeyboardKey.escape);
            await tester.binding.handlePopRoute();
            await tester.pump(const Duration(milliseconds: 50));

            expect(guide.mode, LiveTvOverlayMode.fullscreen);
            expect(find.byType(SideChannelDrawer), findsNothing);
            expect(find.byType(TransparentEpgOverlay), findsNothing);
            expect(find.byType(PreviewGuideOverlay), findsNothing);
            expect(routePopped, isFalse);

            // Unmount before shutting down mock channels.
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
          } finally {
            await tester.runAsync(() => playerCtrl.shutdown());
            playerCtrl.dispose();
          }
        },
      );
    },
  );
}
