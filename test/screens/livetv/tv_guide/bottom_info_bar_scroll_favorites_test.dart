import 'package:flutter/gestures.dart';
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
import 'package:plezy/mpv/player/platform/player_android.dart';
import 'package:plezy/screens/livetv/tv_guide/controllers/live_tv_guide_controller.dart';
import 'package:plezy/screens/livetv/tv_guide/controllers/live_tv_player_controller.dart';
import 'package:plezy/screens/livetv/tv_guide/live_tv_guide_shell.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/bottom_info_bar.dart';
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

LiveTvChannel _makeChannel(int index, {String prefix = 'Fav'}) {
  return LiveTvChannel(
    key: 'ch-$prefix-$index',
    identifier: 'ch-$prefix-$index',
    number: '${index + 1}.1',
    title: '$prefix Channel ${index + 1}',
    serverId: 'srv-1',
    serverName: 'Home Server',
    favoriteSource: 'server://srv-1/epg',
  );
}

Widget _buildBottomBarHarness({
  List<LiveTvChannel> favoriteChannels = const [],
  List<LiveTvChannel> recentChannels = const [],
  ValueChanged<LiveTvChannel>? onSelectFavorite,
  ValueChanged<LiveTvChannel>? onSelectRecent,
  VoidCallback? onClose,
}) {
  return TranslationProvider(
    child: MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        backgroundColor: Colors.black,
        body: BottomInfoBar(
          channel: _makeChannel(0, prefix: 'Live'),
          currentProgram: null,
          nextProgram: null,
          favoriteChannels: favoriteChannels,
          recentChannels: recentChannels,
          isFavorite: true,
          isMuted: false,
          hasPreviousChannel: false,
          opacity: 0.85,
          enableBlur: false,
          onSelectFavorite: onSelectFavorite,
          onSelectRecent: onSelectRecent ?? (_) {},
          onPreviousChannel: () {},
          onToggleFavorite: () {},
          onOpenTransparentEpg: () {},
          onOpenPreviewGuide: () {},
          onOpenSideChannelList: () {},
          onToggleMute: () {},
          onOpenQuickSettings: () {},
          onExitLiveTv: () {},
          onClose: onClose ?? () {},
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await initializeDateFormatting('en');
    await LocaleSettings.setLocale(AppLocale.en);
  });

  testWidgets('renders more than 5 favorites in Favorites ListView without a 5-item cap', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(2400, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final favorites = List.generate(10, (i) => _makeChannel(i, prefix: 'Fav'));
    LiveTvChannel? selectedFavorite;

    await tester.pumpWidget(
      _buildBottomBarHarness(favoriteChannels: favorites, onSelectFavorite: (ch) => selectedFavorite = ch),
    );
    await tester.pumpAndSettle();

    // All 10 favorite channels are rendered (no 5-item cap) in a horizontal ListView.
    expect(find.byType(ListView), findsOneWidget);
    for (var i = 0; i < 10; i++) {
      expect(find.text('Fav Channel ${i + 1}'), findsOneWidget);
    }

    // Mouse tap on the 9th favorite invokes onSelectFavorite.
    await tester.tap(find.text('Fav Channel 9'));
    await tester.pump();
    expect(selectedFavorite?.key, favorites[8].key);
  });

  testWidgets(
    'D-pad vertical navigation traverses Action Dock <-> Favorites <-> Recent Channels and skips empty Favorites',
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final favorites = List.generate(3, (i) => _makeChannel(i, prefix: 'Fav'));
      final recents = List.generate(3, (i) => _makeChannel(i, prefix: 'Rec'));
      LiveTvChannel? selectedFavorite;
      LiveTvChannel? selectedRecent;
      var closedCount = 0;

      await tester.pumpWidget(
        _buildBottomBarHarness(
          favoriteChannels: favorites,
          recentChannels: recents,
          onSelectFavorite: (ch) => selectedFavorite = ch,
          onSelectRecent: (ch) => selectedRecent = ch,
          onClose: () => closedCount++,
        ),
      );
      await tester.pumpAndSettle();

      // Initially on Action Dock Row 1 (at 1280x720 < 1480, Action Dock renders 2 rows: nav + util).
      // Down twice traverses Row 1 -> Row 2 -> Favorites bar.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(selectedFavorite?.key, favorites[0].key);
      expect(selectedRecent, isNull);

      // Down again moves from Favorites bar to Recent Channels bar.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(selectedRecent?.key, recents[0].key);

      // Up returns to Favorites -> Action Dock Row 2 -> Action Dock Row 1 -> closes HUD.
      selectedFavorite = null;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(selectedFavorite?.key, favorites[0].key);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(closedCount, 0);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(closedCount, 0);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(closedCount, 1);

      // When favoriteChannels is empty, Down from bottom Action Dock row (Row 2) skips directly to Recent Channels.
      selectedRecent = null;
      await tester.pumpWidget(
        _buildBottomBarHarness(
          favoriteChannels: const [],
          recentChannels: recents,
          onSelectRecent: (ch) => selectedRecent = ch,
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(selectedRecent?.key, recents[0].key);
    },
  );

  testWidgets('D-pad Right across 10 favorites scrolls Favorites ListView horizontally and selects 9th favorite', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(800, 720);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final favorites = List.generate(10, (i) => _makeChannel(i, prefix: 'Fav'));
    final recents = List.generate(10, (i) => _makeChannel(i, prefix: 'Rec'));
    LiveTvChannel? selectedFavorite;

    await tester.pumpWidget(
      _buildBottomBarHarness(
        favoriteChannels: favorites,
        recentChannels: recents,
        onSelectFavorite: (ch) => selectedFavorite = ch,
      ),
    );
    await tester.pumpAndSettle();

    final listViews = tester.widgetList<ListView>(find.byType(ListView)).toList();
    expect(listViews, hasLength(2));
    final favScrollController = listViews[0].controller;
    expect(favScrollController, isNotNull);
    expect(favScrollController!.offset, 0.0);

    // Move Down through 2-row Action Dock (at 800x720 < 1480) into Favorites bar,
    // then press D-pad Right 8 times to reach the 9th favorite (index 8).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }

    expect(favScrollController.offset, greaterThan(0.0));
    expect(find.text('Fav Channel 9'), findsOneWidget);

    // Pressing D-pad Left back to the 1st favorite scrolls the Favorites ListView back toward 0,
    // and Right back to the 9th favorite scrolls it into view again.
    for (var i = 0; i < 8; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
    }
    expect(favScrollController.offset, lessThanOrEqualTo(12.0));

    for (var i = 0; i < 8; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    expect(favScrollController.offset, greaterThan(0.0));

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(selectedFavorite?.key, favorites[8].key);
  });

  testWidgets('D-pad Right across 10 recent channels scrolls Recent Channels ListView horizontally', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(800, 720);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final favorites = List.generate(10, (i) => _makeChannel(i, prefix: 'Fav'));
    final recents = List.generate(10, (i) => _makeChannel(i, prefix: 'Rec'));
    LiveTvChannel? selectedRecent;

    await tester.pumpWidget(
      _buildBottomBarHarness(
        favoriteChannels: favorites,
        recentChannels: recents,
        onSelectRecent: (ch) => selectedRecent = ch,
      ),
    );
    await tester.pumpAndSettle();

    final listViews = tester.widgetList<ListView>(find.byType(ListView)).toList();
    expect(listViews, hasLength(2));
    final recentScrollController = listViews[1].controller;
    expect(recentScrollController, isNotNull);
    expect(recentScrollController!.offset, 0.0);

    // Move Down through 2-row Action Dock -> Favorites -> Recent Channels (at 800x720 < 1480),
    // then Right 8 times to index 8.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }

    expect(recentScrollController.offset, greaterThan(0.0));
    expect(find.text('Rec Channel 9'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(selectedRecent?.key, recents[8].key);

    // Desktop mouse wheel over Favorites strip also scrolls horizontally.
    final favScrollController = listViews[0].controller!;
    expect(favScrollController.offset, 0.0);
    await tester.sendEventToBinding(
      PointerScrollEvent(position: tester.getCenter(find.text('Fav Channel 1')), scrollDelta: const Offset(0, 120)),
    );
    await tester.pump();
    expect(favScrollController.offset, greaterThan(0.0));
  });

  testWidgets('fast-repeating D-pad Right across 20 wide favorites past cacheExtent never stalls', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(800, 720);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final favorites = List.generate(20, (i) => _makeChannel(i, prefix: 'Wide Entertainment HD'));
    LiveTvChannel? selectedFavorite;

    await tester.pumpWidget(
      _buildBottomBarHarness(favoriteChannels: favorites, onSelectFavorite: (ch) => selectedFavorite = ch),
    );
    await tester.pumpAndSettle();

    final favScrollController = tester.widget<ListView>(find.byType(ListView)).controller!;
    expect(favScrollController.offset, 0.0);
    // 20th favorite is well beyond ListView's initial cacheExtent.
    expect(find.text('Wide Entertainment HD Channel 20'), findsNothing);

    // Move Down through 2-row Action Dock (at 800x720 < 1480) into Favorites bar.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    for (var i = 0; i < 19; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    }
    await tester.pumpAndSettle();

    expect(favScrollController.offset, greaterThan(0.0));
    expect(find.text('Wide Entertainment HD Channel 20'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(selectedFavorite?.key, favorites[19].key);

    // Rapid Left back to index 0 also converges back to the start.
    for (var i = 0; i < 19; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    }
    await tester.pumpAndSettle();
    expect(favScrollController.offset, lessThanOrEqualTo(12.0));
    expect(find.text('Wide Entertainment HD Channel 1'), findsOneWidget);
  });

  testWidgets('LiveTvGuideShell passes >5 favoriteChannels to BottomInfoBar and tunes selected 8th favorite', (
    tester,
  ) async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    await SettingsService.getInstance();

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(800, 720);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final channels = List.generate(10, (i) => _makeChannel(i, prefix: 'ShellFav'));
    final favorites = [
      for (var i = 0; i < 8; i++)
        FavoriteChannel(source: 'server://srv-1/epg', id: channels[i].key, title: channels[i].displayName),
    ];

    final guide = LiveTvGuideController()..seedForTest(channels: channels, favorites: favorites);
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
          await tester.runAsync(() => playerCtrl.tuneChannel(channels[0]));

          await tester.pumpWidget(
            TranslationProvider(
              child: MaterialApp(
                home: LiveTvGuideShell(guideController: guide, playerController: playerCtrl, autoLoad: false),
              ),
            ),
          );
          await tester.pump();

          guide.setMode(LiveTvOverlayMode.bottomInfoBar);
          await tester.pump();

          final bottomBar = tester.widget<BottomInfoBar>(find.byType(BottomInfoBar));
          expect(bottomBar.favoriteChannels, hasLength(8));

          // Navigate Down through the Action Dock (at 800x720 under Ahem font, LiveTvGuideShell's
          // navActions and utilActions each wrap onto 2 lines, giving 4 visual dock rows) to Favorites,
          // then Right 7 times to 8th favorite (index 7), then Select.
          for (var i = 0; i < 4; i++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
            await tester.pump();
          }
          for (var i = 0; i < 7; i++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
            await tester.pump();
          }

          await tester.runAsync(() async {
            await tester.sendKeyEvent(LogicalKeyboardKey.select);
            await Future<void>.delayed(const Duration(milliseconds: 50));
          });
          await tester.pump();

          expect(guide.mode, LiveTvOverlayMode.fullscreen);
          expect(playerCtrl.currentChannel?.key, channels[7].key);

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
