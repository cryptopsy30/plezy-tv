import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:plezy/focus/dpad_navigator.dart';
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
import 'package:plezy/services/livetv/live_tv_history_store.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../test_helpers/mock_player_channels.dart';
import '../../../test_helpers/prefs.dart';

LiveTvChannel _channel(String key, String number, String name) =>
    LiveTvChannel(key: key, number: number, callSign: name, title: name, serverId: 'srv-1', liveDvrKey: 'dvr-1');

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

class _BottomInfoBarHarness extends StatefulWidget {
  final LiveTvChannel currentChannel;
  final List<LiveTvChannel> initialRecents;
  final ValueChanged<LiveTvChannel> onSelected;
  final ValueChanged<LiveTvChannel>? onRemoved;
  final bool enableRemove;
  final VoidCallback? onOpenOverlayGuide;
  final VoidCallback? onToggleFavorite;

  const _BottomInfoBarHarness({
    required this.currentChannel,
    required this.initialRecents,
    required this.onSelected,
    this.onRemoved,
    this.enableRemove = true,
    this.onOpenOverlayGuide,
    this.onToggleFavorite,
  });

  @override
  State<_BottomInfoBarHarness> createState() => _BottomInfoBarHarnessState();
}

class _BottomInfoBarHarnessState extends State<_BottomInfoBarHarness> {
  late List<LiveTvChannel> _recents = List<LiveTvChannel>.of(widget.initialRecents);

  @override
  Widget build(BuildContext context) {
    return TranslationProvider(
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          backgroundColor: Colors.black,
          body: BottomInfoBar(
            channel: widget.currentChannel,
            currentProgram: null,
            nextProgram: null,
            recentChannels: _recents,
            isFavorite: false,
            isMuted: false,
            hasPreviousChannel: false,
            opacity: 0.8,
            enableBlur: false,
            onSelectRecent: widget.onSelected,
            onRemoveRecent: widget.enableRemove
                ? (ch) {
                    widget.onRemoved?.call(ch);
                    setState(() {
                      _recents = _recents
                          .where((existing) => liveTvChannelScopeKey(existing) != liveTvChannelScopeKey(ch))
                          .toList();
                    });
                  }
                : null,
            onPreviousChannel: () {},
            onToggleFavorite: widget.onToggleFavorite ?? () {},
            onOpenTransparentEpg: widget.onOpenOverlayGuide ?? () {},
            onOpenPreviewGuide: () {},
            onOpenSideChannelList: () {},
            onToggleMute: () {},
            onOpenQuickSettings: () {},
            onExitLiveTv: () {},
            onClose: () {},
          ),
        ),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SelectKeyUpSuppressor.clearSuppression();
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    await SettingsService.getInstance();
    await initializeDateFormatting();
    await LocaleSettings.setLocale(AppLocale.en);
  });

  group('LiveTvHistoryStore.removeRecentChannel', () {
    test('removes individual channel scope key and persists across reloads while preserving lastChannel', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = LiveTvHistoryStore(prefs);

      await store.recordChannelWatched('srv-1:ch-1');
      await store.recordChannelWatched('srv-1:ch-2');
      await store.recordChannelWatched('srv-1:ch-3');

      expect(store.recentChannelScopeKeys, ['srv-1:ch-3', 'srv-1:ch-2', 'srv-1:ch-1']);
      expect(store.lastChannelScopeKey, 'srv-1:ch-3');

      await store.removeRecentChannel('srv-1:ch-2');

      expect(store.recentChannelScopeKeys, ['srv-1:ch-3', 'srv-1:ch-1']);
      expect(store.lastChannelScopeKey, 'srv-1:ch-3');

      // Reload from the underlying SharedPreferences instance to verify persistence.
      final reloaded = await LiveTvHistoryStore.load();
      expect(reloaded.recentChannelScopeKeys, ['srv-1:ch-3', 'srv-1:ch-1']);
      expect(reloaded.lastChannelScopeKey, 'srv-1:ch-3');

      // Removing empty or absent keys is a safe no-op.
      await reloaded.removeRecentChannel('');
      await reloaded.removeRecentChannel('srv-1:missing');
      expect(reloaded.recentChannelScopeKeys, ['srv-1:ch-3', 'srv-1:ch-1']);
    });
  });

  group('LiveTvPlayerController.removeRecentChannel', () {
    test('removes channel from recentScopeKeys, persists to store, and notifies listeners', () async {
      final ch1 = _channel('ch-1', '1', 'News 1');
      final ch2 = _channel('ch-2', '2', 'Sports 2');
      final ch3 = _channel('ch-3', '3', 'Movies 3');
      final prefs = await SharedPreferences.getInstance();
      final store = LiveTvHistoryStore(prefs);

      await store.recordChannelWatched(liveTvChannelScopeKey(ch1));
      await store.recordChannelWatched(liveTvChannelScopeKey(ch2));
      await store.recordChannelWatched(liveTvChannelScopeKey(ch3));

      final controller = LiveTvPlayerController(historyStore: store, manageCoordinator: false);
      addTearDown(controller.dispose);

      var notifications = 0;
      controller.addListener(() => notifications++);

      expect(controller.recentScopeKeys, [
        liveTvChannelScopeKey(ch3),
        liveTvChannelScopeKey(ch2),
        liveTvChannelScopeKey(ch1),
      ]);

      await controller.removeRecentChannel(ch2);

      expect(controller.recentScopeKeys, [liveTvChannelScopeKey(ch3), liveTvChannelScopeKey(ch1)]);
      expect(store.recentChannelScopeKeys, [liveTvChannelScopeKey(ch3), liveTvChannelScopeKey(ch1)]);
      expect(notifications, 1);

      // Removing a channel that is not in recentScopeKeys is a no-op without redundant notifications.
      await controller.removeRecentChannel(ch2);
      expect(notifications, 1);
    });
  });

  group('BottomInfoBar recent channel deletion', () {
    testWidgets('clicking close button removes recent channel without calling onSelectRecent', (tester) async {
      final current = _channel('ch-1', '1', 'News 1');
      final rec1 = _channel('ch-2', '2', 'Sports 2');
      final rec2 = _channel('ch-3', '3', 'Movies 3');
      final selected = <String>[];
      final removed = <String>[];

      await tester.pumpWidget(
        _BottomInfoBarHarness(
          currentChannel: current,
          initialRecents: [rec1, rec2],
          onSelected: (ch) => selected.add(ch.key),
          onRemoved: (ch) => removed.add(ch.key),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Sports 2'), findsOneWidget);
      expect(find.text('Movies 3'), findsOneWidget);
      expect(find.byIcon(Symbols.close_rounded), findsNWidgets(2));

      // Click the first chip's close button -> removes Sports 2 without tuning it.
      await tester.tap(find.byIcon(Symbols.close_rounded).first);
      await tester.pumpAndSettle();

      expect(removed, ['ch-2']);
      expect(selected, isEmpty);
      expect(find.text('Sports 2'), findsNothing);
      expect(find.text('Movies 3'), findsOneWidget);

      // Tapping the remaining chip's label tunes Movies 3 without removing it.
      await tester.tap(find.text('Movies 3'));
      await tester.pumpAndSettle();

      expect(selected, ['ch-3']);
      expect(removed, ['ch-2']);
    });

    testWidgets('pressing ContextMenu or Delete on a focused recent chip removes it and clamps focus safely', (
      tester,
    ) async {
      final current = _channel('ch-1', '1', 'News 1');
      final rec1 = _channel('ch-2', '2', 'Sports 2');
      final rec2 = _channel('ch-3', '3', 'Movies 3');
      final rec3 = _channel('ch-4', '4', 'Kids 4');
      final selected = <String>[];
      final removed = <String>[];
      var toggledFavorite = 0;

      await tester.pumpWidget(
        _BottomInfoBarHarness(
          currentChannel: current,
          initialRecents: [rec1, rec2, rec3],
          onSelected: (ch) => selected.add(ch.key),
          onRemoved: (ch) => removed.add(ch.key),
          onToggleFavorite: () => toggledFavorite++,
        ),
      );
      await tester.pumpAndSettle();

      // Move focus down through 2-row Action Dock (default 800x600 < 1480) into recent channels strip,
      // then right twice onto Kids 4 (last chip).
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();

      // Press Firestick Menu / ContextMenu key -> removes Kids 4 and clamps focus to Movies 3 (index 1).
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(removed, ['ch-4']);
      expect(selected, isEmpty);

      // Press Delete key -> removes newly-clamped Movies 3 and clamps focus to Sports 2 (index 0).
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      expect(removed, ['ch-4', 'ch-3']);

      // Press Backspace key -> removes last remaining recent channel (Sports 2) and returns focus to Action Dock Row 2.
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(removed, ['ch-4', 'ch-3', 'ch-2']);
      expect(find.text(t.liveTvGuide.recentChannels), findsNothing);

      // Focus safely returned to the last focused action pill (Row 2: Favorites toggle), so Select activates it.
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(toggledFavorite, 1);
      expect(selected, isEmpty);
    });

    testWidgets('long-pressing Select on a focused recent chip removes it while short-pressing tunes it', (
      tester,
    ) async {
      final current = _channel('ch-1', '1', 'News 1');
      final rec1 = _channel('ch-2', '2', 'Sports 2');
      final rec2 = _channel('ch-3', '3', 'Movies 3');
      final selected = <String>[];
      final removed = <String>[];

      await tester.pumpWidget(
        _BottomInfoBarHarness(
          currentChannel: current,
          initialRecents: [rec1, rec2],
          onSelected: (ch) => selected.add(ch.key),
          onRemoved: (ch) => removed.add(ch.key),
        ),
      );
      await tester.pumpAndSettle();

      // Focus first recent channel (Sports 2) across 2-row Action Dock (default 800x600 < 1480).
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();

      // Long-press Select (>500ms) -> removes Sports 2 and does NOT tune on release.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();

      expect(removed, ['ch-2']);
      expect(selected, isEmpty);
      expect(find.text('Sports 2'), findsNothing);
      expect(find.text('Movies 3'), findsOneWidget);

      // Short-press Select (<500ms) on remaining chip (Movies 3) -> tunes Movies 3 without removing it.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();

      expect(selected, ['ch-3']);
      expect(removed, ['ch-2']);
    });

    testWidgets(
      'long-pressing Select on the only remaining recent chip returns focus to section 0 without triggering it on release',
      (tester) async {
        final current = _channel('ch-1', '1', 'News 1');
        final rec1 = _channel('ch-2', '2', 'Sports 2');
        final selected = <String>[];
        final removed = <String>[];
        var openedOverlayGuide = 0;
        var toggledFavorite = 0;

        await tester.pumpWidget(
          _BottomInfoBarHarness(
            currentChannel: current,
            initialRecents: [rec1],
            onSelected: (ch) => selected.add(ch.key),
            onRemoved: (ch) => removed.add(ch.key),
            onOpenOverlayGuide: () => openedOverlayGuide++,
            onToggleFavorite: () => toggledFavorite++,
          ),
        );
        await tester.pumpAndSettle();

        // Traverse 2-row Action Dock (default 800x600 < 1480) into Recent Channels.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();

        // Long-press Select (>500ms) -> removes the only recent chip and moves focus to Action Dock.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
        await tester.pump(const Duration(milliseconds: 600));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();

        expect(removed, ['ch-2']);
        expect(selected, isEmpty);
        expect(openedOverlayGuide, 0);
        expect(toggledFavorite, 0);
        expect(find.text(t.liveTvGuide.recentChannels), findsNothing);
      },
    );

    testWidgets('omits close buttons and tunes directly on Select when onRemoveRecent is null', (tester) async {
      final current = _channel('ch-1', '1', 'News 1');
      final rec1 = _channel('ch-2', '2', 'Sports 2');
      final selected = <String>[];

      await tester.pumpWidget(
        _BottomInfoBarHarness(
          currentChannel: current,
          initialRecents: [rec1],
          enableRemove: false,
          onSelected: (ch) => selected.add(ch.key),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Symbols.close_rounded), findsNothing);

      // Traverse 2-row Action Dock (default 800x600 < 1480) into Recent Channels.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();

      expect(selected, ['ch-2']);
    });

    testWidgets('LiveTvGuideShell wires BottomInfoBar onRemoveRecent to LiveTvPlayerController', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final ch1 = _channel('ch-1', '1', 'News 1');
      final ch2 = _channel('ch-2', '2', 'Sports 2');
      final ch3 = _channel('ch-3', '3', 'Movies 3');
      final prefs = await SharedPreferences.getInstance();
      final store = LiveTvHistoryStore(prefs);
      final guide = LiveTvGuideController(historyStore: store)..seedForTest(channels: [ch1, ch2, ch3], programs: []);
      addTearDown(guide.dispose);

      await withMockPlayerChannels(
        methodChannelName: 'com.plezy/exo_player',
        eventChannelName: 'com.plezy/exo_player/events',
        methodHandler: (MethodCall call) async => call.method == 'initialize' ? true : null,
        testBody: () async {
          final playerCtrl = LiveTvPlayerController(
            historyStore: store,
            playerFactory: ({required useExoPlayer, required hardwareDecoding}) => PlayerAndroid(),
            sessionStarterOverride: (_) async => _StubLiveSession(),
            manageCoordinator: false,
          );

          try {
            await tester.runAsync(() async {
              await playerCtrl.tuneChannel(ch1);
              await playerCtrl.tuneChannel(ch2);
              await playerCtrl.tuneChannel(ch3);
            });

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
            expect(find.byType(BottomInfoBar), findsOneWidget);
            // ch3 is currently playing; ch2 and ch1 appear in Recent strip.
            expect(find.text('Sports 2'), findsOneWidget);
            expect(find.text('News 1'), findsOneWidget);

            await tester.tap(find.byIcon(Symbols.close_rounded).first);
            await tester.pump();

            expect(find.text('Sports 2'), findsNothing);
            expect(find.text('News 1'), findsOneWidget);
            expect(playerCtrl.recentScopeKeys, [liveTvChannelScopeKey(ch3), liveTvChannelScopeKey(ch1)]);
            expect(store.recentChannelScopeKeys, [liveTvChannelScopeKey(ch3), liveTvChannelScopeKey(ch1)]);

            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
          } finally {
            await tester.runAsync(() => playerCtrl.shutdown());
            playerCtrl.dispose();
          }
        },
      );
    });
  });
}
