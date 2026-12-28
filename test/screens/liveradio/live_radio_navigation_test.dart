import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/ids.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_item.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/models/liveradio/live_radio_models.dart';
import 'package:plezy/navigation/navigation_tabs.dart';
import 'package:plezy/providers/hidden_libraries_provider.dart';
import 'package:plezy/providers/libraries_provider.dart';
import 'package:plezy/providers/multi_server_provider.dart';
import 'package:plezy/services/multi_server_manager.dart';
import 'package:plezy/services/music/music_playback_service.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/utils/platform_detector.dart';
import 'package:plezy/widgets/liveradio/live_radio_mini_player.dart';
import 'package:plezy/widgets/music/equalizer_icon.dart';
import 'package:plezy/widgets/side_navigation_rail.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/multi_server_fixtures.dart';
import '../../test_helpers/prefs.dart';
import '../../test_helpers/theme.dart';
import 'fake_live_radio_controllers.dart';

class _StubMusicPlaybackService extends ChangeNotifier implements MusicPlaybackService {
  MediaItem? track;

  @override
  MediaItem? get currentTrack => track;

  @override
  bool get isPlaying => track != null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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

  group('NavigationTab Live Radio seam', () {
    test('hides liveRadio when unavailable and places it directly below liveTv when available', () {
      final withoutRadio = NavigationTab.getVisibleTabs(isOffline: false, hasLiveTv: true, hasLiveRadio: false);
      expect(withoutRadio.map((tab) => tab.id), isNot(contains(NavigationTabId.liveRadio)));

      final withRadio = NavigationTab.getVisibleTabs(isOffline: false, hasLiveTv: true, hasLiveRadio: true);
      final ids = withRadio.map((tab) => tab.id).toList();
      final liveTvIndex = ids.indexOf(NavigationTabId.liveTv);
      expect(liveTvIndex, greaterThanOrEqualTo(0));
      expect(ids[liveTvIndex + 1], NavigationTabId.liveRadio);

      final offline = NavigationTab.getVisibleTabs(isOffline: true, hasLiveTv: true, hasLiveRadio: true);
      expect(offline.map((tab) => tab.id), isNot(contains(NavigationTabId.liveRadio)));
    });

    test('startupSectionTabs lists liveRadio right after liveTv and resolveDefaultTab honors it', () {
      final liveTvIdx = startupSectionTabs.indexOf(NavigationTabId.liveTv);
      expect(liveTvIdx, greaterThanOrEqualTo(0));
      expect(startupSectionTabs[liveTvIdx + 1], NavigationTabId.liveRadio);

      expect(
        NavigationTab.resolveDefaultTab(
          isOffline: false,
          hasLiveTv: false,
          hasLiveRadio: false,
          preferredStartup: NavigationTabId.liveRadio,
        ),
        NavigationTabId.discover,
      );

      expect(
        NavigationTab.resolveDefaultTab(
          isOffline: false,
          hasLiveTv: false,
          hasLiveRadio: true,
          preferredStartup: NavigationTabId.liveRadio,
        ),
        NavigationTabId.liveRadio,
      );
    });
  });

  group('SideNavigationRail Live Radio & Now Playing seam', () {
    testWidgets('shows Live Radio tab and animated Now Playing item when radio session is active', (tester) async {
      await SettingsService.getInstance();

      final librariesProvider = LibrariesProvider();
      addTearDown(librariesProvider.dispose);
      final hiddenLibrariesProvider = HiddenLibrariesProvider();
      await hiddenLibrariesProvider.ensureInitialized();
      addTearDown(hiddenLibrariesProvider.dispose);
      final manager = MultiServerManager();
      final multiServerProvider = testMultiServerProvider(manager);
      addTearDown(multiServerProvider.dispose);

      final discovery = FakeLiveRadioDiscoveryController(isAvailable: true);
      addTearDown(discovery.dispose);
      final station = FakeLiveRadioPlaybackController.sampleStations().first;
      final playback = FakeLiveRadioPlaybackController(
        currentStation: station,
        status: LiveRadioPlaybackStatus.playing,
        currentNowPlaying: station.nowPlaying,
      );
      addTearDown(playback.dispose);

      NavigationTabId? selectedDestination;

      await tester.pumpWidget(
        TranslationProvider(
          child: MultiProvider(
            providers: [
              ChangeNotifierProvider<LibrariesProvider>.value(value: librariesProvider),
              ChangeNotifierProvider<HiddenLibrariesProvider>.value(value: hiddenLibrariesProvider),
              ChangeNotifierProvider<MultiServerProvider>.value(value: multiServerProvider),
              ChangeNotifierProvider<LiveRadioDiscoveryController>.value(value: discovery),
              ChangeNotifierProvider<LiveRadioPlaybackController>.value(value: playback),
            ],
            child: MaterialApp(
              theme: ThemeData(extensions: const [testMonoTokens]),
              home: Scaffold(
                body: SideNavigationRail(
                  selectedTab: NavigationTabId.discover,
                  alwaysExpanded: true,
                  onDestinationSelected: (tab) => selectedDestination = tab,
                  onLibrarySelected: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Live Radio'), findsOneWidget);
      expect(find.byType(EqualizerIcon), findsOneWidget);
      expect(find.text('Now Playing'), findsOneWidget);
      expect(find.textContaining('FIP National'), findsOneWidget);

      await tester.tap(find.text('Now Playing'));
      await tester.pump();
      expect(selectedDestination, NavigationTabId.liveRadio);
    });
  });

  group('LiveRadioMiniPlayerOverlay seam', () {
    testWidgets('renders active radio session on non-TV layouts, controls transport, and hides when music plays', (
      tester,
    ) async {
      await SettingsService.getInstance();

      final discovery = FakeLiveRadioDiscoveryController(isAvailable: true);
      addTearDown(discovery.dispose);
      final station = FakeLiveRadioPlaybackController.sampleStations().first;
      final playback = FakeLiveRadioPlaybackController(
        currentStation: station,
        status: LiveRadioPlaybackStatus.playing,
        currentNowPlaying: station.nowPlaying,
      );
      addTearDown(playback.dispose);
      final music = _StubMusicPlaybackService();
      addTearDown(music.dispose);

      var openRadioTapped = 0;

      await tester.pumpWidget(
        TranslationProvider(
          child: MultiProvider(
            providers: [
              ChangeNotifierProvider<LiveRadioDiscoveryController>.value(value: discovery),
              ChangeNotifierProvider<LiveRadioPlaybackController>.value(value: playback),
              ChangeNotifierProvider<MusicPlaybackService>.value(value: music),
            ],
            child: MaterialApp(
              theme: ThemeData(extensions: const [testMonoTokens]),
              home: Scaffold(
                body: Stack(
                  children: [Positioned.fill(child: LiveRadioMiniPlayerOverlay(onTap: () => openRadioTapped++))],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('FIP National'), findsOneWidget);
      expect(find.text('Miles Davis — So What'), findsOneWidget);

      await tester.tap(find.text('FIP National'));
      await tester.pump();
      expect(openRadioTapped, 1);

      await tester.tap(find.byTooltip('Pause'));
      await tester.pump();
      expect(playback.status, LiveRadioPlaybackStatus.paused);

      // When MusicPlaybackService has an active track, Live Radio mini-player yields to Music.
      music.track = MediaItem(
        id: 'track-1',
        backend: MediaBackend.plex,
        serverId: ServerId('srv-1'),
        kind: MediaKind.track,
        title: 'Album Track',
      );
      music.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('FIP National'), findsNothing);
    });
  });
}
