import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/models/livetv_channel.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/bottom_info_bar.dart';

LiveTvChannel _channel(int index, {String prefix = 'Ch'}) {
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

Widget _buildHarness({
  List<LiveTvChannel> favoriteChannels = const [],
  List<LiveTvChannel> recentChannels = const [],
  bool hasPreviousChannel = true,
  bool includeSearch = true,
  bool includePip = true,
  bool includeMultiview = true,
  bool includeAspect = true,
  required List<String> invokedActions,
  VoidCallback? onClose,
}) {
  return TranslationProvider(
    child: MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        backgroundColor: Colors.black,
        body: BottomInfoBar(
          channel: _channel(0, prefix: 'Live'),
          currentProgram: null,
          nextProgram: null,
          favoriteChannels: favoriteChannels,
          recentChannels: recentChannels,
          isFavorite: false,
          isMuted: false,
          hasPreviousChannel: hasPreviousChannel,
          opacity: 0.85,
          enableBlur: false,
          onSelectFavorite: (ch) => invokedActions.add('fav:${ch.key}'),
          onSelectRecent: (ch) => invokedActions.add('rec:${ch.key}'),
          onPreviousChannel: () => invokedActions.add('previous'),
          onToggleFavorite: () => invokedActions.add('toggleFavorite'),
          onOpenTransparentEpg: () => invokedActions.add('overlayGuide'),
          onOpenPreviewGuide: () => invokedActions.add('previewGuide'),
          onOpenSideChannelList: () => invokedActions.add('channelList'),
          onToggleMute: () => invokedActions.add('mute'),
          onOpenSearch: includeSearch ? () => invokedActions.add('search') : null,
          onEnterPip: includePip ? () => invokedActions.add('pip') : null,
          onEnterMultiview: includeMultiview ? () => invokedActions.add('multiview') : null,
          onCycleAspectMode: includeAspect ? () => invokedActions.add('aspect') : null,
          onOpenQuickSettings: () => invokedActions.add('quickSettings'),
          onExitLiveTv: () => invokedActions.add('exit'),
          onClose: onClose ?? () => invokedActions.add('close'),
        ),
      ),
    ),
  );
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await initializeDateFormatting('en');
    await LocaleSettings.setLocale(AppLocale.en);
  });

  group('BottomInfoBar 2D D-pad navigation at Firestick 960x540', () {
    testWidgets('Down from Row 1 lands on Row 2, Up returns to Row 1, Up from Row 1 closes bar', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(960, 540);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final invoked = <String>[];
      final favorites = [_channel(0, prefix: 'Fav'), _channel(1, prefix: 'Fav')];
      final recents = [_channel(0, prefix: 'Rec'), _channel(1, prefix: 'Rec')];

      await tester.pumpWidget(
        _buildHarness(
          favoriteChannels: favorites,
          recentChannels: recents,
          includePip: false,
          includeAspect: false,
          invokedActions: invoked,
        ),
      );
      await tester.pumpAndSettle();

      // Initial focus is Row 1, first item (Overlay Guide).
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked, ['overlayGuide']);

      // Down from Row 1 (Overlay Guide) moves to Row 2's horizontally nearest pill (Previous).
      invoked.clear();
      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked, ['previous']);

      // Up from Row 2 moves back up to Row 1 (Overlay Guide) without closing the bar.
      invoked.clear();
      await _press(tester, LogicalKeyboardKey.arrowUp);
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked, ['overlayGuide']);

      // Up from topmost action row (Row 1) closes the BottomInfoBar.
      invoked.clear();
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(invoked, ['close']);
    });

    testWidgets('Down from Row 1 across horizontal columns lands on horizontally nearest Row 2 pill', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(960, 540);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final invoked = <String>[];
      // Omit optional PiP/Aspect pills so utilActions stays on a single visual row under Ahem test font.
      await tester.pumpWidget(_buildHarness(includePip: false, includeAspect: false, invokedActions: invoked));
      await tester.pumpAndSettle();

      // Confirm utilActions is on a single visual row below navActions.
      final prevY = tester.getCenter(find.text(t.liveTvGuide.previousChannel)).dy;
      final quickSettingsY = tester.getCenter(find.text(t.liveTvGuide.quickSettings)).dy;
      expect((prevY - quickSettingsY).abs(), lessThan(8.0));

      // Move Right on Row 1: Overlay Guide -> Channel List -> Preview Guide -> Search.
      await _press(tester, LogicalKeyboardKey.arrowRight);
      await _press(tester, LogicalKeyboardKey.select);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      await _press(tester, LogicalKeyboardKey.select);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked, ['channelList', 'previewGuide', 'search']);

      // Verify Search is on Row 1 and Down lands on the horizontally nearest pill on Row 2 (not Previous).
      invoked.clear();
      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked, hasLength(1));
      expect(invoked.single, isNot('previous'));
      expect(invoked.single, isIn(['mute', 'multiview', 'quickSettings']));

      // Moving Left on Row 2 stays within Row 2 and clamps at the first Row 2 item (Previous).
      for (var i = 0; i < 10; i++) {
        await _press(tester, LogicalKeyboardKey.arrowLeft);
      }
      invoked.clear();
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked, ['previous']);

      // Moving Right on Row 2 stays within Row 2 and clamps at Quick Settings (does not jump to Exit Live TV).
      for (var i = 0; i < 10; i++) {
        await _press(tester, LogicalKeyboardKey.arrowRight);
      }
      invoked.clear();
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked, ['quickSettings']);
    });

    testWidgets('Exit Live TV is reachable via Right at end of Row 1 and navigates cleanly Left/Down/Up', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(960, 540);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final invoked = <String>[];
      await tester.pumpWidget(_buildHarness(invokedActions: invoked));
      await tester.pumpAndSettle();

      // Traverse Row 1 (4 items) + 1 more Right -> Exit Live TV.
      for (var i = 0; i < 4; i++) {
        await _press(tester, LogicalKeyboardKey.arrowRight);
      }
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked, ['exit']);

      // Left from Exit Live TV returns to the last item of Row 1 (Search).
      invoked.clear();
      await _press(tester, LogicalKeyboardKey.arrowLeft);
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked, ['search']);

      // Right back to Exit Live TV, then Down lands on Row 1 (Search, horizontally nearest).
      invoked.clear();
      await _press(tester, LogicalKeyboardKey.arrowRight);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked, ['search']);

      // Right back to Exit Live TV, then Up closes BottomInfoBar.
      invoked.clear();
      await _press(tester, LogicalKeyboardKey.arrowRight);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(invoked, ['close']);
    });

    testWidgets('traverses Row 1 -> Row 2 -> Favorites -> Recents and back Up symmetrically', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(960, 540);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final invoked = <String>[];
      final favorites = [_channel(0, prefix: 'Fav'), _channel(1, prefix: 'Fav')];
      final recents = [_channel(0, prefix: 'Rec'), _channel(1, prefix: 'Rec')];

      await tester.pumpWidget(
        _buildHarness(
          favoriteChannels: favorites,
          recentChannels: recents,
          includePip: false,
          includeAspect: false,
          invokedActions: invoked,
        ),
      );
      await tester.pumpAndSettle();

      // Row 1 -> Row 2 -> Favorites -> Recents.
      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.select);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.select);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked, ['previous', 'fav:ch-Fav-0', 'rec:ch-Rec-0']);

      // Up: Recents -> Favorites -> Row 2 -> Row 1 -> Close.
      invoked.clear();
      await _press(tester, LogicalKeyboardKey.arrowUp);
      await _press(tester, LogicalKeyboardKey.select);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      await _press(tester, LogicalKeyboardKey.select);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      await _press(tester, LogicalKeyboardKey.select);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(invoked, ['fav:ch-Fav-0', 'previous', 'overlayGuide', 'close']);
    });

    testWidgets('skips empty Favorites from Row 2 directly to Recents and returns to Row 2 on Up', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(960, 540);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final invoked = <String>[];
      final recents = [_channel(0, prefix: 'Rec')];

      await tester.pumpWidget(
        _buildHarness(recentChannels: recents, includePip: false, includeAspect: false, invokedActions: invoked),
      );
      await tester.pumpAndSettle();

      // Row 1 -> Row 2 -> Recents.
      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked, ['rec:ch-Rec-0']);

      // Up from Recents returns to Row 2 (not Row 1), and Up again returns to Row 1.
      invoked.clear();
      await _press(tester, LogicalKeyboardKey.arrowUp);
      await _press(tester, LogicalKeyboardKey.select);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked, ['previous', 'overlayGuide']);
    });
  });

  group('BottomInfoBar 2D D-pad navigation when utilActions wraps onto 2 visual lines', () {
    testWidgets('navigates across wrapped utility rows before entering Favorites', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(960, 540);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final invoked = <String>[];
      final favorites = [_channel(0, prefix: 'Fav')];

      // All 7 utility actions enabled at 960x540 wraps utilActions onto 2 visual lines (3 dock rows total).
      await tester.pumpWidget(_buildHarness(favoriteChannels: favorites, invokedActions: invoked));
      await tester.pumpAndSettle();

      // Verify navActions is 1 row and utility actions wrapped onto 2 visual lines below it.
      final overlayY = tester.getCenter(find.text(t.liveTvGuide.overlayGuide)).dy;
      final searchY = tester.getCenter(find.text(t.common.search)).dy;
      final prevY = tester.getCenter(find.text(t.liveTvGuide.previousChannel)).dy;
      final quickSettingsY = tester.getCenter(find.text(t.liveTvGuide.quickSettings)).dy;
      expect((overlayY - searchY).abs(), lessThan(8.0));
      expect(prevY, greaterThan(overlayY + 12));
      expect(quickSettingsY, greaterThan(prevY + 12));

      // Row 1 (Overlay Guide) -> Down to Row 2 (Previous) -> Down to Row 3 (Multiview) -> Down to Favorites.
      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked.last, 'previous');

      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked.last, 'multiview');

      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked.last, 'fav:ch-Fav-0');

      // Up reverses through Row 3 -> Row 2 -> Row 1.
      invoked.clear();
      await _press(tester, LogicalKeyboardKey.arrowUp);
      await _press(tester, LogicalKeyboardKey.select);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      await _press(tester, LogicalKeyboardKey.select);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked, ['multiview', 'previous', 'overlayGuide']);
    });
  });

  group('BottomInfoBar 2D D-pad navigation on wide screens (>= 1480px)', () {
    testWidgets('single visual action row traverses nav + util with Right and goes straight to Favorites on Down', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1.0;
      // Wide enough for all 11 pills to fit on a single visual row under Flutter's wide Ahem test font.
      tester.view.physicalSize = const Size(2200, 900);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final invoked = <String>[];
      final favorites = [_channel(0, prefix: 'Fav')];
      final recents = [_channel(0, prefix: 'Rec')];

      await tester.pumpWidget(
        _buildHarness(favoriteChannels: favorites, recentChannels: recents, invokedActions: invoked),
      );
      await tester.pumpAndSettle();

      // Confirm navActions and utilActions share the same visual row.
      final overlayY = tester.getCenter(find.text(t.liveTvGuide.overlayGuide)).dy;
      final quickSettingsY = tester.getCenter(find.text(t.liveTvGuide.quickSettings)).dy;
      expect((overlayY - quickSettingsY).abs(), lessThan(8.0));

      // Right traverses smoothly across navActions (4) into utilActions (7) and then Exit Live TV.
      for (var i = 0; i < 4; i++) {
        await _press(tester, LogicalKeyboardKey.arrowRight);
      }
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked, ['previous']);

      // Traverse to the end of utilActions (Quick Settings) and one more Right to Exit Live TV.
      invoked.clear();
      for (var i = 0; i < 6; i++) {
        await _press(tester, LogicalKeyboardKey.arrowRight);
      }
      await _press(tester, LogicalKeyboardKey.select);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked, ['quickSettings', 'exit']);

      // Left back to Quick Settings, then 1 Down goes straight to Favorites, 2nd Down to Recents.
      invoked.clear();
      await _press(tester, LogicalKeyboardKey.arrowLeft);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.select);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.select);
      expect(invoked, ['fav:ch-Fav-0', 'rec:ch-Rec-0']);

      // Up -> Favorites -> Action Row -> Close.
      invoked.clear();
      await _press(tester, LogicalKeyboardKey.arrowUp);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      await _press(tester, LogicalKeyboardKey.select);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(invoked, ['quickSettings', 'close']);
    });
  });
}
