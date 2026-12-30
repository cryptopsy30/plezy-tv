import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/live_tv_support.dart';
import 'package:plezy/media/media_source_info.dart';
import 'package:plezy/models/livetv_capture_buffer.dart';
import 'package:plezy/models/livetv_channel.dart';
import 'package:plezy/models/livetv_program.dart';
import 'package:plezy/mpv/player/platform/player_android.dart';
import 'package:plezy/screens/livetv/tv_guide/controllers/live_tv_guide_controller.dart';
import 'package:plezy/screens/livetv/tv_guide/controllers/live_tv_player_controller.dart';
import 'package:plezy/screens/livetv/tv_guide/live_tv_guide_shell.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/bottom_info_bar.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/group_manager_overlay.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/live_tv_search_overlay.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/preview_guide_overlay.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/quick_settings_drawer.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/remote_settings_overlay.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/side_channel_drawer.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/transparent_epg_overlay.dart';
import 'package:plezy/screens/livetv/tv_guide/widgets/epg_grid_view.dart';
import 'package:plezy/screens/livetv/tv_guide/widgets/live_tv_pip_host.dart';
import 'package:plezy/services/livetv/live_tv_pip_controller.dart';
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

typedef _ViewportCase = ({String name, Size logicalSize, double dpr});

const List<_ViewportCase> _viewportMatrix = [
  (name: 'Firestick / Android TV 1080p @ 1.0x', logicalSize: Size(1920, 1080), dpr: 1.0),
  (name: 'Windows Desktop 1280x720 @ 1.5x HiDPI', logicalSize: Size(1280, 720), dpr: 1.5),
  (name: 'Small Windows window 640x480 @ 1.25x', logicalSize: Size(640, 480), dpr: 1.25),
  (name: 'Android Mobile Portrait 390x844 @ 2.0x', logicalSize: Size(390, 844), dpr: 2.0),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    await SettingsService.getInstance();
    await initializeDateFormatting();
    await LocaleSettings.setLocale(AppLocale.en);
  });

  for (final vp in _viewportMatrix) {
    testWidgets('verifies setVideoRect alignment, wrapped bottom bar buttons, and all overlays on ${vp.name}', (
      tester,
    ) async {
      final physicalSize = Size(vp.logicalSize.width * vp.dpr, vp.logicalSize.height * vp.dpr);
      tester.view.physicalSize = physicalSize;
      tester.view.devicePixelRatio = vp.dpr;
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

      final sentRects = <Map<Object?, Object?>>[];

      await withMockPlayerChannels(
        methodChannelName: 'com.plezy/exo_player',
        eventChannelName: 'com.plezy/exo_player/events',
        methodHandler: (MethodCall call) async {
          if (call.method == 'setVideoRect' && call.arguments is Map) {
            sentRects.add(Map<Object?, Object?>.from(call.arguments as Map));
          }
          return call.method == 'initialize' ? true : null;
        },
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
            await tester.pump();

            // Starts in Bottom Info Bar over full-screen video by default; switch to Preview Guide to verify cutout rect.
            expect(find.byType(BottomInfoBar), findsOneWidget);
            guide.enterPreviewGuide();
            await tester.pump();
            await tester.pump();

            // 1. Preview Guide: native setVideoRect must exactly match PreviewVideoLayout physical pixels.
            expect(find.byType(PreviewGuideOverlay), findsOneWidget);
            expect(sentRects, isNotEmpty);
            final previewCall = sentRects.last;
            final expectedLogical = PreviewVideoLayout.computePreviewRect(
              screenSize: vp.logicalSize,
              safePadding: EdgeInsets.zero,
              sidebarExpanded: false,
            );
            expect(previewCall['left'], (expectedLogical.left * vp.dpr).floor());
            expect(previewCall['top'], (expectedLogical.top * vp.dpr).floor());
            expect(previewCall['right'], (expectedLogical.right * vp.dpr).ceil());
            expect(previewCall['bottom'], (expectedLogical.bottom * vp.dpr).ceil());
            expect(previewCall['devicePixelRatio'], vp.dpr);

            // 2. Full-Screen: native setVideoRect must expand to full physical window.
            guide.enterFullscreen();
            await tester.pump();
            await tester.pump();
            final fullCall = sentRects.last;
            expect(fullCall['left'], 0);
            expect(fullCall['top'], 0);
            expect(fullCall['right'], physicalSize.width.ceil());
            expect(fullCall['bottom'], physicalSize.height.ceil());

            // 3. Bottom Info Bar: every critical action button must remain on-screen (never clipped off right edge).
            guide.toggleBottomInfoBar();
            await tester.pump();
            expect(find.byType(BottomInfoBar), findsOneWidget);
            for (final label in [
              t.liveTvGuide.overlayGuide,
              t.liveTvGuide.channelList,
              t.liveTvGuide.previewGuide,
              t.liveTvGuide.quickSettings,
              t.liveTvGuide.exitLiveTv,
            ]) {
              final finder = find.text(label);
              expect(finder, findsOneWidget, reason: 'Missing "$label" on ${vp.name}');
              final rect = tester.getRect(finder);
              expect(rect.left, greaterThanOrEqualTo(0), reason: '"$label" clipped left on ${vp.name}');
              expect(
                rect.right,
                lessThanOrEqualTo(vp.logicalSize.width + 1.0),
                reason: '"$label" clipped right on ${vp.name}',
              );
              expect(
                rect.bottom,
                lessThanOrEqualTo(vp.logicalSize.height + 1.0),
                reason: '"$label" clipped bottom on ${vp.name}',
              );
            }

            // 4. Every remaining Phase 2 overlay renders cleanly with zero overflow errors,
            // including non-default channel sort indicators & sort controls.
            await tester.runAsync(() => guide.cycleChannelSortOrder());
            await tester.pump();

            guide.toggleTransparentEpg();
            await tester.pump();
            expect(find.byType(TransparentEpgOverlay), findsOneWidget);

            guide.openSideChannelList();
            await tester.pump();
            expect(find.byType(SideChannelDrawer), findsOneWidget);

            guide.openQuickSettings();
            await tester.pump();
            expect(find.byType(QuickSettingsDrawer), findsOneWidget);
            expect(find.text(t.liveTvGuide.channelSort), findsOneWidget);

            guide.openSearch();
            await tester.pump();
            expect(find.byType(LiveTvSearchOverlay), findsOneWidget);

            guide.openGroupManager();
            await tester.pump();
            expect(find.byType(GroupManagerOverlay), findsOneWidget);

            guide.openRemoteSettings();
            await tester.pump();
            expect(find.byType(RemoteSettingsOverlay), findsOneWidget);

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

  testWidgets('LiveTvPipHost positions corner setVideoRect at HiDPI and tears down cleanly on close', (tester) async {
    const logicalSize = Size(1280, 720);
    const dpr = 1.5;
    tester.view.physicalSize = Size(logicalSize.width * dpr, logicalSize.height * dpr);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ch1 = LiveTvChannel(key: '1', number: '2.1', callSign: 'NBC', title: 'NBC');
    final guide = LiveTvGuideController()..seedForTest(channels: [ch1]);
    final sentRects = <Map<Object?, Object?>>[];
    final navKey = GlobalKey<NavigatorState>();

    await withMockPlayerChannels(
      methodChannelName: 'com.plezy/exo_player',
      eventChannelName: 'com.plezy/exo_player/events',
      methodHandler: (MethodCall call) async {
        if (call.method == 'setVideoRect' && call.arguments is Map) {
          sentRects.add(Map<Object?, Object?>.from(call.arguments as Map));
        }
        return call.method == 'initialize' ? true : null;
      },
      testBody: () async {
        final playerCtrl = LiveTvPlayerController(
          playerFactory: ({required useExoPlayer, required hardwareDecoding}) => PlayerAndroid(),
          sessionStarterOverride: (_) async => _StubLiveSession(),
          manageCoordinator: false,
        );

        try {
          await tester.runAsync(() => playerCtrl.tuneChannel(ch1));
          LiveTvPipController.instance.enterPip(playerController: playerCtrl, guideController: guide);

          await tester.pumpWidget(
            TranslationProvider(
              child: MaterialApp(
                home: LiveTvPipHost(
                  navigatorKey: navKey,
                  child: const Scaffold(body: Center(child: Text('Plezy Home'))),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump();

          expect(find.text('Plezy Home'), findsOneWidget);
          expect(find.byTooltip(t.liveTvGuide.returnToLiveTv), findsOneWidget);
          expect(find.byTooltip(t.liveTvGuide.closePip), findsOneWidget);

          // Native PiP rect must sit cleanly in the bottom-right corner at 1.5x HiDPI.
          expect(sentRects, isNotEmpty);
          final pipCall = sentRects.last;
          final left = pipCall['left'] as int;
          final top = pipCall['top'] as int;
          final right = pipCall['right'] as int;
          final bottom = pipCall['bottom'] as int;
          expect(right - left, greaterThan(300));
          expect(bottom - top, greaterThan(150));
          expect(left, greaterThan(0));
          expect(top, greaterThan(0));
          expect(right, lessThanOrEqualTo((logicalSize.width * dpr).ceil()));
          expect(bottom, lessThanOrEqualTo((logicalSize.height * dpr).ceil()));

          // Close PiP cleanly while mock channels are still attached before unmounting.
          await tester.runAsync(() => LiveTvPipController.instance.closePip());
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        } finally {
          await tester.runAsync(() => LiveTvPipController.instance.closePip());
        }
      },
    );
  });

  testWidgets('LiveTvPipHost works on narrow Android portrait (360x800 @ 3.0x) without reparenting child state', (
    tester,
  ) async {
    const logicalSize = Size(360, 800);
    const dpr = 3.0;
    tester.view.devicePixelRatio = dpr;
    tester.view.physicalSize = Size(logicalSize.width * dpr, logicalSize.height * dpr);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final ch1 = LiveTvChannel(key: '1', number: '4.1', callSign: 'NBC', title: 'NBC HD');
    final guide = LiveTvGuideController()..seedForTest(channels: [ch1]);
    final navKey = GlobalKey<NavigatorState>();
    final sentRects = <Map<Object?, Object?>>[];
    var childInits = 0;
    var childDisposes = 0;

    await withMockPlayerChannels(
      methodChannelName: 'com.plezy/exo_player',
      eventChannelName: 'com.plezy/exo_player/events',
      methodHandler: (MethodCall call) async {
        if (call.method == 'setVideoRect' && call.arguments is Map) {
          sentRects.add(Map<Object?, Object?>.from(call.arguments as Map));
        }
        return call.method == 'initialize' ? true : null;
      },
      testBody: () async {
        final playerCtrl = LiveTvPlayerController(
          playerFactory: ({required useExoPlayer, required hardwareDecoding}) => PlayerAndroid(),
          sessionStarterOverride: (_) async => _StubLiveSession(),
          manageCoordinator: false,
        );

        try {
          await tester.runAsync(() => playerCtrl.tuneChannel(ch1));

          // Mount LiveTvPipHost while PiP is INACTIVE first (matches real app boot).
          await tester.pumpWidget(
            TranslationProvider(
              child: MaterialApp(
                home: LiveTvPipHost(
                  navigatorKey: navKey,
                  child: _ChildLifecycleProbe(onInit: () => childInits++, onDispose: () => childDisposes++),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(childInits, 1);
          expect(childDisposes, 0);

          // Activate PiP on narrow 360dp portrait phone: must NOT throw ArgumentError
          // from clamp() and must NOT dispose/reparent the hosted Navigator subtree.
          LiveTvPipController.instance.enterPip(playerController: playerCtrl, guideController: guide);
          await tester.pump();
          await tester.pump();

          expect(tester.takeException(), isNull);
          expect(childInits, 1);
          expect(childDisposes, 0);
          expect(find.text('Hosted Navigator'), findsOneWidget);
          expect(find.byTooltip(t.liveTvGuide.closePip), findsOneWidget);

          expect(sentRects, isNotEmpty);
          final pipCall = sentRects.last;
          final left = pipCall['left'] as int;
          final top = pipCall['top'] as int;
          final right = pipCall['right'] as int;
          final bottom = pipCall['bottom'] as int;
          expect(right - left, greaterThan(200));
          expect(bottom - top, greaterThan(100));
          expect(left, greaterThan(0));
          expect(top, greaterThan(0));
          expect(right, lessThanOrEqualTo((logicalSize.width * dpr).ceil()));
          expect(bottom, lessThanOrEqualTo((logicalSize.height * dpr).ceil()));

          // Closing PiP must also keep the hosted subtree mounted cleanly.
          await tester.runAsync(() => LiveTvPipController.instance.closePip());
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(childInits, 1);
          expect(childDisposes, 0);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        } finally {
          await tester.runAsync(() => LiveTvPipController.instance.closePip());
        }
      },
    );
  });

  testWidgets('TransparentEpgOverlay keeps partially scrolled current program title right of sticky channel column', (
    tester,
  ) async {
    const logicalSize = Size(1280, 720);
    tester.view.physicalSize = logicalSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    // Anchor grid 2 hours before now so _scrollToNow() scrolls far past the
    // start of a currently airing program that began 90 minutes ago.
    final gridStart = now.subtract(const Duration(hours: 2));
    final gridEnd = gridStart.add(const Duration(hours: 6));
    final channel = LiveTvChannel(key: '10', number: '10.1', callSign: 'TVA', title: 'TVA');
    final currentProgram = LiveTvProgram(
      title: 'Currently Airing Long Show Title',
      beginsAt: now.subtract(const Duration(minutes: 90)).millisecondsSinceEpoch ~/ 1000,
      endsAt: now.add(const Duration(minutes: 30)).millisecondsSinceEpoch ~/ 1000,
      channelIdentifier: '10',
    );
    final nextProgram = LiveTvProgram(
      title: 'Upcoming Next Show',
      beginsAt: now.add(const Duration(minutes: 30)).millisecondsSinceEpoch ~/ 1000,
      endsAt: now.add(const Duration(minutes: 90)).millisecondsSinceEpoch ~/ 1000,
      channelIdentifier: '10',
    );

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: TransparentEpgOverlay(
              channels: [channel],
              programsForChannel: (_) => [currentProgram, nextProgram],
              isFavorite: (_) => false,
              playingChannel: channel,
              gridStart: gridStart,
              gridEnd: gridEnd,
              isLoadingPrograms: false,
              opacity: 0.78,
              enableBlur: false,
              onSelectChannel: (_) {},
              onToggleFavorite: (_) {},
              onOpenSideChannelList: () {},
              onOpenPreviewGuide: () {},
              onOpenQuickSettings: () {},
              onExitLiveTv: () {},
              onShiftTimeHours: (_) {},
              onJumpToNow: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);

    // Sticky channel column width adapts to wide screens (276dp on >= 900dp);
    // the partially scrolled program title inside the grid must start to the
    // right of that column, not clipped behind the channel name.
    final titleFinder = find.text('Currently Airing Long Show Title');
    // The title appears once in the overlay header and once inside EpgGridView.
    expect(titleFinder, findsAtLeastNWidgets(1));
    final gridTitleRect = tester.getRect(titleFinder.last);
    final channelNameRect = tester.getRect(find.text('TVA').last);
    expect(gridTitleRect.left, greaterThanOrEqualTo(channelNameRect.right));
    expect(gridTitleRect.left, greaterThanOrEqualTo(EpgGridView.channelColumnWidthFor(logicalSize.width)));
  });

  testWidgets('EpgGridView allocates wide two-line space for long channel names on Firestick', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    final gridStart = now.subtract(const Duration(minutes: 30));
    final gridEnd = gridStart.add(const Duration(hours: 4));
    final longName = 'CA Canada TSN 1 Sports HD East';
    final channel = LiveTvChannel(key: '100', number: '1001', callSign: longName, title: longName);

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: EpgGridView(
              channels: [channel],
              programsForChannel: (_) => const [],
              isFavorite: (_) => false,
              playingChannel: channel,
              gridStart: gridStart,
              gridEnd: gridEnd,
              isLoadingPrograms: false,
              onSelectChannel: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    final nameFinder = find.text(longName);
    expect(nameFinder, findsOneWidget);
    final textWidget = tester.widget<Text>(nameFinder);
    expect(textWidget.maxLines, 2);
    expect(textWidget.softWrap, isTrue);
    final nameRect = tester.getRect(nameFinder);
    // Wide TV column (276dp) leaves well over 160dp for the channel title itself.
    expect(nameRect.width, greaterThanOrEqualTo(160.0));
  });
}

class _ChildLifecycleProbe extends StatefulWidget {
  final VoidCallback onInit;
  final VoidCallback onDispose;

  const _ChildLifecycleProbe({required this.onInit, required this.onDispose});

  @override
  State<_ChildLifecycleProbe> createState() => _ChildLifecycleProbeState();
}

class _ChildLifecycleProbeState extends State<_ChildLifecycleProbe> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: Text('Hosted Navigator')));
  }
}
