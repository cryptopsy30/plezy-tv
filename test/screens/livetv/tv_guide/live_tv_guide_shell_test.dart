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
import 'package:plezy/screens/livetv/tv_guide/overlays/group_manager_overlay.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/live_tv_search_overlay.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/preview_guide_overlay.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/remote_settings_overlay.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/side_channel_drawer.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/transparent_epg_overlay.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/widgets/video_controls/widgets/volume_control.dart';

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

  testWidgets(
    'LiveTvGuideShell transitions seamlessly across Preview, Fullscreen, Transparent EPG, Side List, and Bottom Bar',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nowEpoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final ch1 = LiveTvChannel(key: '1', number: '2.1', callSign: 'NBC', title: 'NBC', hd: true);
      final ch2 = LiveTvChannel(key: '2', number: '4.1', callSign: 'CBS', title: 'CBS');
      final prog1 = LiveTvProgram(
        title: 'Evening News',
        summary: 'Live breaking coverage.',
        beginsAt: nowEpoch - 600,
        endsAt: nowEpoch + 1200,
        channelIdentifier: '1',
      );

      final guide = LiveTvGuideController()..seedForTest(channels: [ch1, ch2], programs: [prog1]);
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
                child: MaterialApp(
                  home: LiveTvGuideShell(guideController: guide, playerController: playerCtrl, autoLoad: false),
                ),
              ),
            );
            await tester.pump();

            // Starts in Preview Guide mode with channel, airing title, and desktop volume slider visible
            expect(find.byType(PreviewGuideOverlay), findsOneWidget);
            expect(find.text('Evening News'), findsWidgets);
            expect(find.byType(VolumeControl), findsOneWidget);

            // Expand to Full-Screen
            guide.enterFullscreen();
            await tester.pump();
            expect(find.byType(PreviewGuideOverlay), findsNothing);

            // Open Full-Screen Transparent EPG Overlay
            guide.toggleTransparentEpg();
            await tester.pump();
            expect(find.byType(TransparentEpgOverlay), findsOneWidget);

            // Open Slide-Out Side Channel List
            guide.openSideChannelList();
            await tester.pump();
            expect(find.byType(SideChannelDrawer), findsOneWidget);

            // Open Bottom Info Bar (also renders desktop volume slider)
            guide.toggleBottomInfoBar();
            await tester.pump();
            expect(find.byType(BottomInfoBar), findsOneWidget);
            expect(find.byType(VolumeControl), findsOneWidget);
            expect(guide.mode, LiveTvOverlayMode.bottomInfoBar);

            // Open Search, Group Manager, and Remote Settings overlays cleanly
            guide.openSearch();
            await tester.pump();
            expect(find.byType(LiveTvSearchOverlay), findsOneWidget);

            guide.openGroupManager();
            await tester.pump();
            expect(find.byType(GroupManagerOverlay), findsOneWidget);

            guide.openRemoteSettings();
            await tester.pump();
            expect(find.byType(RemoteSettingsOverlay), findsOneWidget);

            // Unmount before shutting down mock channels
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

  testWidgets('LiveTvGuideShell renders cleanly on narrow mobile/window widths without overflow', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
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
          await tester.pumpWidget(
            TranslationProvider(
              child: MaterialApp(
                home: LiveTvGuideShell(guideController: guide, playerController: playerCtrl, autoLoad: false),
              ),
            ),
          );
          await tester.pump();
          expect(find.byType(PreviewGuideOverlay), findsOneWidget);

          guide.toggleBottomInfoBar();
          await tester.pump();
          expect(find.byType(BottomInfoBar), findsOneWidget);
          // Exit Live TV and Overlay Guide buttons remain visible (wrapped, never clipped off-screen).
          expect(find.text(t.liveTvGuide.exitLiveTv), findsOneWidget);
          expect(find.text(t.liveTvGuide.overlayGuide), findsOneWidget);

          guide.toggleTransparentEpg();
          await tester.pump();
          expect(find.byType(TransparentEpgOverlay), findsOneWidget);

          guide.openGroupManager();
          await tester.pump();
          expect(find.byType(GroupManagerOverlay), findsOneWidget);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        } finally {
          await tester.runAsync(() => playerCtrl.shutdown());
          playerCtrl.dispose();
        }
      },
    );
  });
}
