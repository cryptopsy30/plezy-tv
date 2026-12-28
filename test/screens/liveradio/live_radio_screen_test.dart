import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/models/liveradio/live_radio_models.dart';
import 'package:plezy/screens/liveradio/live_radio_screen.dart';
import 'package:plezy/screens/liveradio/live_radio_settings_screen.dart';
import 'package:plezy/screens/main_screen.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/utils/platform_detector.dart';
import 'package:plezy/widgets/overlay_sheet.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/prefs.dart';
import '../../test_helpers/theme.dart';
import 'fake_live_radio_controllers.dart';

Future<void> _settleUi(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _pumpLiveRadioScreen(
  WidgetTester tester, {
  required FakeLiveRadioDiscoveryController discovery,
  required FakeLiveRadioPlaybackController playback,
  Size viewport = const Size(1280, 800),
  VoidCallback? onFocusSidebar,
}) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  await SettingsService.getInstance();

  await tester.pumpWidget(
    TranslationProvider(
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider<LiveRadioDiscoveryController>.value(value: discovery),
          ChangeNotifierProvider<LiveRadioPlaybackController>.value(value: playback),
        ],
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [testMonoTokens]),
          home: MainScreenFocusScope(
            focusSidebar: onFocusSidebar ?? () {},
            sideNavigationWidth: 80,
            reservedSideNavigationWidth: 80,
            foregroundLeft: 80,
            foregroundWidth: viewport.width - 80,
            viewportWidth: viewport.width,
            selectLibrary: (_) {},
            openSettings: () {},
            child: const OverlaySheetHost(child: LiveRadioScreen()),
          ),
        ),
      ),
    ),
  );
  await _settleUi(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    TvDetectionService.debugSetAppleTVOverride(null);
    TvDetectionService.setForceTVSync(false);
    LocaleSettings.setLocaleSync(AppLocale.en);
  });

  group('LiveRadioScreen browse-first & filtering seam', () {
    testWidgets('loads catalog browse-first without auto-tuning and offers quick-resume for lastPlayedStation', (
      tester,
    ) async {
      final discovery = FakeLiveRadioDiscoveryController();
      addTearDown(discovery.dispose);
      final fip = FakeLiveRadioPlaybackController.sampleStations().first;
      final playback = FakeLiveRadioPlaybackController(lastPlayedStation: fip);
      addTearDown(playback.dispose);

      await _pumpLiveRadioScreen(tester, discovery: discovery, playback: playback);

      expect(playback.loadCatalogCalls, 1);
      expect(playback.tunedStations, isEmpty);
      expect(playback.hasActiveSession, isFalse);

      // Quick-resume banner is visible and tunes lastPlayedStation when tapped.
      expect(find.text('Resume FIP National'), findsWidgets);
      await tester.tap(find.text('Resume FIP National').first);
      await _settleUi(tester);

      expect(playback.tunedStations.map((s) => s.id), ['fip']);
      expect(playback.hasActiveSession, isTrue);
    });

    testWidgets('filters stations by Favorites, Region, Tag, and Search query, and tunes on tap', (tester) async {
      final discovery = FakeLiveRadioDiscoveryController();
      addTearDown(discovery.dispose);
      final playback = FakeLiveRadioPlaybackController();
      addTearDown(playback.dispose);

      await _pumpLiveRadioScreen(tester, discovery: discovery, playback: playback);

      // All three sample stations are visible initially.
      expect(find.text('FIP National'), findsOneWidget);
      expect(find.text('KEXP 90.3 FM'), findsOneWidget);
      expect(find.text('ICI Musique Montreal'), findsOneWidget);

      // Toggle favorite on KEXP and filter by Favorites.
      await playback.toggleFavorite('kexp');
      await _settleUi(tester);

      await tester.tap(find.text('Favorites (1)'));
      await _settleUi(tester);
      expect(find.text('KEXP 90.3 FM'), findsOneWidget);
      expect(find.text('FIP National'), findsNothing);

      // Filter by Region -> France.
      await tester.tap(find.text('Region'));
      await _settleUi(tester);
      await tester.tap(find.text('France'));
      await _settleUi(tester);
      expect(find.text('FIP National'), findsOneWidget);
      expect(find.text('KEXP 90.3 FM'), findsNothing);

      // Filter by Tag -> Francophone.
      await tester.tap(find.text('Tag'));
      await _settleUi(tester);
      await tester.tap(find.text('Francophone'));
      await _settleUi(tester);
      expect(find.text('ICI Musique Montreal'), findsOneWidget);
      expect(find.text('FIP National'), findsNothing);

      // Reset to All Stations and filter via search query.
      await tester.tap(find.text('All Stations'));
      await _settleUi(tester);
      await tester.enterText(find.byType(TextField).first, 'KEXP');
      await _settleUi(tester);
      expect(find.text('KEXP 90.3 FM'), findsOneWidget);
      expect(find.text('ICI Musique Montreal'), findsNothing);

      // Tune KEXP by tapping the station row.
      await tester.tap(find.text('KEXP 90.3 FM'));
      await _settleUi(tester);
      expect(playback.currentStation?.id, 'kexp');
      expect(playback.isPlaying, isTrue);
    });

    testWidgets('pressing D-pad Left from leftmost station list returns focus to main sidebar', (tester) async {
      final discovery = FakeLiveRadioDiscoveryController();
      addTearDown(discovery.dispose);
      final playback = FakeLiveRadioPlaybackController();
      addTearDown(playback.dispose);

      var sidebarFocused = 0;
      await _pumpLiveRadioScreen(
        tester,
        discovery: discovery,
        playback: playback,
        onFocusSidebar: () => sidebarFocused++,
      );

      // Move focus onto All Stations filter chip (leftmost chip) and press ArrowLeft.
      final allStationsFinder = find.text('All Stations');
      final focusNode = Focus.of(tester.element(allStationsFinder));
      focusNode.requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(sidebarFocused, 1);
    });
  });

  group('LiveRadioScreen Now Playing, Timeshift Buffer, Sleep Timer & Track Log deck', () {
    testWidgets('renders live metadata, Track Log, -15s/+15s timeshift stepping, LIVE jump, and Sleep Timer', (
      tester,
    ) async {
      final discovery = FakeLiveRadioDiscoveryController();
      addTearDown(discovery.dispose);
      final fip = FakeLiveRadioPlaybackController.sampleStations().first;
      final playback = FakeLiveRadioPlaybackController(
        currentStation: fip,
        status: LiveRadioPlaybackStatus.playing,
        currentNowPlaying: fip.nowPlaying,
        bufferedDuration: const Duration(minutes: 30),
        offsetFromLiveEdge: Duration.zero,
        trackLog: const [
          RadioNowPlaying(
            id: 10,
            rawTitle: 'Miles Davis - So What',
            artist: 'Miles Davis',
            title: 'So What',
            observedAt: '2026-12-27T23:00:00Z',
          ),
          RadioNowPlaying(
            id: 9,
            rawTitle: 'John Coltrane - Blue Train',
            artist: 'John Coltrane',
            title: 'Blue Train',
            observedAt: '2026-12-27T22:55:00Z',
          ),
        ],
      );
      addTearDown(playback.dispose);

      await _pumpLiveRadioScreen(tester, discovery: discovery, playback: playback);

      // Live metadata & Track Log entries are displayed.
      expect(find.text('Miles Davis — So What'), findsWidgets);
      expect(find.text('John Coltrane — Blue Train'), findsOneWidget);
      expect(find.text('LIVE'), findsWidgets);

      // Step -15s back into the Timeshift Buffer.
      await tester.tap(find.byTooltip('Rewind 15 seconds'));
      await _settleUi(tester);
      expect(playback.seekRelativeCalls, [const Duration(seconds: -15)]);
      expect(playback.offsetFromLiveEdge, const Duration(seconds: 15));
      expect(find.text('-00:15'), findsOneWidget);

      // Step -15s again -> -00:30, then +15s -> -00:15.
      await tester.tap(find.byTooltip('Rewind 15 seconds'));
      await _settleUi(tester);
      expect(find.text('-00:30'), findsOneWidget);

      await tester.tap(find.byTooltip('Forward 15 seconds'));
      await _settleUi(tester);
      expect(find.text('-00:15'), findsOneWidget);

      // One-press Jump to Live returns to Live Edge.
      await tester.tap(find.byTooltip('Jump to Live'));
      await _settleUi(tester);
      expect(playback.jumpToLiveEdgeCalls, 1);
      expect(playback.isAtLiveEdge, isTrue);

      // Select 30-minute Sleep Timer.
      await tester.tap(find.byTooltip('Sleep Timer'));
      await _settleUi(tester);
      await tester.tap(find.text('30 minutes'));
      await _settleUi(tester);
      expect(playback.sleepTimerPreset, const Duration(minutes: 30));
      expect(find.text('Sleep in 30:00'), findsOneWidget);
    });

    testWidgets('renders compact bottom player bar on narrow viewports and opens Now Playing sheet', (tester) async {
      final discovery = FakeLiveRadioDiscoveryController();
      addTearDown(discovery.dispose);
      final fip = FakeLiveRadioPlaybackController.sampleStations().first;
      final playback = FakeLiveRadioPlaybackController(
        currentStation: fip,
        status: LiveRadioPlaybackStatus.playing,
        currentNowPlaying: fip.nowPlaying,
      );
      addTearDown(playback.dispose);

      await _pumpLiveRadioScreen(tester, discovery: discovery, playback: playback, viewport: const Size(420, 800));

      // Docked Track Log is not on screen until the compact bottom bar is expanded.
      expect(find.text('Track Log'), findsNothing);

      // Tap the compact bar (second occurrence of station name below the catalog row) to open the adaptive sheet.
      await tester.tap(find.text('FIP National').last);
      await _settleUi(tester);
      expect(find.text('Track Log'), findsOneWidget);
    });
  });

  group('LiveRadioSettingsScreen custom server override seam', () {
    testWidgets('displays discovery status, tests & saves a custom RadioDeck URL, and resets to automatic', (
      tester,
    ) async {
      await SettingsService.getInstance();
      final discovery = FakeLiveRadioDiscoveryController();
      addTearDown(discovery.dispose);
      final playback = FakeLiveRadioPlaybackController();
      addTearDown(playback.dispose);

      await tester.pumpWidget(
        TranslationProvider(
          child: MultiProvider(
            providers: [
              ChangeNotifierProvider<LiveRadioDiscoveryController>.value(value: discovery),
              ChangeNotifierProvider<LiveRadioPlaybackController>.value(value: playback),
            ],
            child: MaterialApp(
              theme: ThemeData.dark().copyWith(extensions: const [testMonoTokens]),
              home: const LiveRadioSettingsScreen(),
            ),
          ),
        ),
      );
      await _settleUi(tester);

      // Initial automatic discovery tier & active URL are visible.
      expect(find.text('Auto-connected via Plex Domain'), findsOneWidget);
      expect(find.text('Active URL: https://radio.example.com'), findsOneWidget);
      expect(find.text('Authenticated (listener)'), findsOneWidget);

      // Enter custom RadioDeck URL and API token, then tap Test & Save.
      final textFields = find.byType(TextField);
      expect(textFields, findsNWidgets(2));
      await tester.enterText(textFields.at(0), 'https://custom-radio.local:8443');
      await tester.enterText(textFields.at(1), 'secret-curator-token');
      await _settleUi(tester);

      await tester.tap(find.text('Test & Save'));
      await _settleUi(tester);

      expect(discovery.testAndSaveCalls.length, 1);
      expect(discovery.testAndSaveCalls.single.baseUrl, 'https://custom-radio.local:8443');
      expect(discovery.testAndSaveCalls.single.apiToken, 'secret-curator-token');
      expect(find.text('Custom RadioDeck Server'), findsOneWidget);
      expect(find.text('Active URL: https://custom-radio.local:8443'), findsOneWidget);
      expect(find.text('Authenticated (curator)'), findsOneWidget);

      // Reset back to automatic discovery.
      await tester.tap(find.text('Reset to Automatic'));
      await _settleUi(tester);

      expect(discovery.clearCustomServerCalls, 1);
      expect(find.text('Auto-connected via Plex Domain'), findsOneWidget);
      expect(find.text('Active URL: https://radio.example.com'), findsOneWidget);
    });
  });
}
