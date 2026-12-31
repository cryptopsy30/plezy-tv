import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/models/livetv_channel.dart';
import 'package:plezy/models/livetv_guide/live_tv_guide_models.dart';
import 'package:plezy/models/livetv_program.dart';
import 'package:plezy/screens/livetv/tv_guide/controllers/live_tv_guide_controller.dart';
import 'package:plezy/services/livetv/live_tv_history_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../test_helpers/prefs.dart';

LiveTvChannel _ch(String key, String number, String name, {String serverId = 'srv-1', String sourceTitle = 'Antenna'}) {
  return LiveTvChannel(
    key: key,
    number: number,
    callSign: name,
    title: name,
    serverId: serverId,
    serverName: sourceTitle,
    liveDvrKey: 'dvr-$serverId',
    liveTvSourceTitle: sourceTitle,
    favoriteSource: 'server://$serverId/epg',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    resetSharedPreferencesForTest();
  });

  test('two-step OK policy previews first, expands on second OK, and honors autoPreviewOnFocus', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LiveTvHistoryStore(prefs);
    final controller = LiveTvGuideController(historyStore: store);
    addTearDown(controller.dispose);

    final ch1 = _ch('1', '2.1', 'NBC');
    final ch2 = _ch('2', '4.1', 'CBS');

    // Different channel -> 1st OK previews (returns false)
    expect(controller.shouldExpandToFullscreenOnPreviewOk(ch2, ch1), isFalse);
    // Same channel already playing in preview -> 2nd OK expands full-screen (returns true)
    expect(controller.shouldExpandToFullscreenOnPreviewOk(ch1, ch1), isTrue);

    // With autoPreviewOnFocus enabled -> 1st OK expands directly
    await controller.setAutoPreviewOnFocus(true);
    expect(controller.shouldExpandToFullscreenOnPreviewOk(ch2, ch1), isTrue);
    expect(store.autoPreviewOnFocus, isTrue);
  });

  test('safe Back state transitions never exit from fullscreen unexpectedly', () {
    final controller = LiveTvGuideController();
    addTearDown(controller.dispose);

    expect(controller.defaultView, LiveTvDefaultView.bottomInfoBar);
    expect(controller.mode, LiveTvOverlayMode.bottomInfoBar);

    // Back from initial Bottom Info Bar dismisses HUD into Fullscreen
    final t0 = DateTime(2026, 11, 30, 12, 0, 0);
    expect(controller.handleBackPressed(now: t0), isFalse);
    expect(controller.mode, LiveTvOverlayMode.fullscreen);

    // Fullscreen -> 1st Back opens Transparent EPG
    expect(controller.handleBackPressed(now: t0.add(const Duration(milliseconds: 100))), isFalse);
    expect(controller.mode, LiveTvOverlayMode.transparentEpg);

    // Back from Transparent EPG returns to Fullscreen
    expect(controller.handleBackPressed(now: t0.add(const Duration(milliseconds: 300))), isFalse);
    expect(controller.mode, LiveTvOverlayMode.fullscreen);

    // Rapid second Back in Fullscreen (within 1.2s) returns to Preview Guide
    expect(controller.handleBackPressed(now: t0.add(const Duration(milliseconds: 600))), isFalse);
    expect(controller.mode, LiveTvOverlayMode.previewGuide);

    // Back from Preview Guide exits Live TV cleanly back to Plezy Home
    expect(controller.handleBackPressed(now: t0.add(const Duration(seconds: 2))), isTrue);
  });

  test(
    'handleBackPressed from quickSettings, search, and recordings returns to fullscreen when a channel is playing',
    () {
      final controller = LiveTvGuideController();
      addTearDown(controller.dispose);
      final t0 = DateTime(2026, 12, 30, 21, 0, 0);

      // Opened from previewGuide with a channel playing -> Back returns to fullscreen, not previewGuide.
      for (final open in [controller.openQuickSettings, controller.openSearch, controller.openRecordings]) {
        controller.enterPreviewGuide();
        open();
        expect(controller.handleBackPressed(now: t0, hasPlayingChannel: true), isFalse);
        expect(controller.mode, LiveTvOverlayMode.fullscreen);
      }

      // groupManager / remoteSettings still step back to quickSettings first, then fullscreen when playing.
      controller.enterPreviewGuide();
      controller.openQuickSettings();
      controller.openGroupManager();
      expect(controller.handleBackPressed(now: t0, hasPlayingChannel: true), isFalse);
      expect(controller.mode, LiveTvOverlayMode.quickSettings);
      controller.openRemoteSettings();
      expect(controller.handleBackPressed(now: t0, hasPlayingChannel: true), isFalse);
      expect(controller.mode, LiveTvOverlayMode.quickSettings);
      expect(controller.handleBackPressed(now: t0, hasPlayingChannel: true), isFalse);
      expect(controller.mode, LiveTvOverlayMode.fullscreen);

      // Opened from previewGuide with NO channel playing -> Back safely returns to previewGuide.
      for (final open in [controller.openQuickSettings, controller.openSearch, controller.openRecordings]) {
        controller.enterPreviewGuide();
        open();
        expect(controller.handleBackPressed(now: t0, hasPlayingChannel: false), isFalse);
        expect(controller.mode, LiveTvOverlayMode.previewGuide);
      }

      // enterFullscreen resets stale _returnMode so subsequent Back does not jump back to previewGuide.
      controller.enterPreviewGuide();
      controller.openQuickSettings();
      controller.enterFullscreen();
      controller.setMode(LiveTvOverlayMode.quickSettings);
      expect(controller.handleBackPressed(now: t0, hasPlayingChannel: false), isFalse);
      expect(controller.mode, LiveTvOverlayMode.fullscreen);
    },
  );

  test('buildGroups creates All, Favorites, Recent, and per-server groups when multi-server', () {
    final controller = LiveTvGuideController();
    addTearDown(controller.dispose);

    final c1 = _ch('1', '2.1', 'NBC', serverId: 'srv-1', sourceTitle: 'Living Room HDHR');
    final c2 = _ch('2', '7.1', 'ABC', serverId: 'srv-2', sourceTitle: 'Basement Tuner');
    controller.seedForTest(
      channels: [c1, c2],
      favorites: [FavoriteChannel(source: 'server://srv-1/epg', id: '1', title: 'NBC')],
    );

    final groups = controller.buildGroups(
      allLabel: 'All Channels',
      favoritesLabel: 'Favorites',
      recentLabel: 'Recent',
      recentScopeKeys: [liveTvChannelScopeKey(c2)],
    );

    expect(groups.map((g) => g.kind), [
      LiveTvGuideGroupKind.all,
      LiveTvGuideGroupKind.favorites,
      LiveTvGuideGroupKind.recent,
      LiveTvGuideGroupKind.server,
      LiveTvGuideGroupKind.server,
    ]);
    expect(
      controller.channelsForGroup(LiveTvGuideController.favoritesGroupId, recentScopeKeys: const []),
      hasLength(1),
    );
    expect(
      controller
          .channelsForGroup(LiveTvGuideController.recentGroupId, recentScopeKeys: [liveTvChannelScopeKey(c2)])
          .single
          .key,
      '2',
    );
  });

  test('default opening view defaults to bottomInfoBar, persists, and initializes controller mode', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LiveTvHistoryStore(prefs);
    expect(store.defaultView, LiveTvDefaultView.bottomInfoBar);
    expect(LiveTvDefaultView.fromStorage(null), LiveTvDefaultView.bottomInfoBar);
    expect(LiveTvDefaultView.fromStorage('unknown_mode'), LiveTvDefaultView.bottomInfoBar);
    expect(LiveTvDefaultView.fromStorage('bottomInfoBar'), LiveTvDefaultView.bottomInfoBar);
    expect(LiveTvDefaultView.bottomInfoBar.toOverlayMode(), LiveTvOverlayMode.bottomInfoBar);

    final first = LiveTvGuideController(historyStore: store);
    addTearDown(first.dispose);

    expect(first.defaultView, LiveTvDefaultView.bottomInfoBar);
    expect(first.mode, LiveTvOverlayMode.bottomInfoBar);
    await first.setDefaultView(LiveTvDefaultView.fullscreen);
    expect(store.defaultView, LiveTvDefaultView.fullscreen);

    final reopened = LiveTvGuideController(historyStore: store);
    addTearDown(reopened.dispose);
    expect(reopened.mode, LiveTvOverlayMode.fullscreen);
  });

  test(
    'resolveInitialPreviewChannel resumes last watched channel, falling back to recent then first channel',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final store = LiveTvHistoryStore(prefs);
      final controller = LiveTvGuideController(historyStore: store);
      addTearDown(controller.dispose);

      expect(controller.resolveInitialPreviewChannel(), isNull);

      final c1 = _ch('1', '2.1', 'NBC');
      final c2 = _ch('2', '4.1', 'CBS');
      final c3 = _ch('3', '7.1', 'ABC');
      controller.seedForTest(channels: [c1, c2, c3]);

      // Fresh history -> falls back to first visible channel.
      expect(controller.resolveInitialPreviewChannel()?.key, '1');

      // Watched c2 then c3 -> resumes c3 (last watched).
      await store.recordChannelWatched(liveTvChannelScopeKey(c2));
      await store.recordChannelWatched(liveTvChannelScopeKey(c3));
      expect(controller.resolveInitialPreviewChannel()?.key, '3');

      // If last watched channel c3 is hidden/unavailable, falls back to most recent available channel (c2).
      await controller.toggleChannelHidden(c3);
      expect(controller.resolveInitialPreviewChannel()?.key, '2');

      // If lastChannelKey is cleared/stale while recents remain unavailable, falls back to first visible channel (c1).
      await controller.toggleChannelHidden(c2);
      expect(controller.resolveInitialPreviewChannel()?.key, '1');
    },
  );

  test('smart EPG genre groups, custom groups CRUD, hidden channels, reordering, and search work cleanly', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LiveTvHistoryStore(prefs);
    final controller = LiveTvGuideController(historyStore: store);
    addTearDown(controller.dispose);

    final nowEpoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final c1 = _ch('1', '2.1', 'ESPN');
    final c2 = _ch('2', '4.1', 'CNN');
    final c3 = _ch('3', '7.1', 'HBO');

    final p1 = LiveTvProgram.fromJson({
      'title': 'Championship Game',
      'summary': 'Live playoff action',
      'beginsAt': nowEpoch - 600,
      'endsAt': nowEpoch + 3000,
      'channelIdentifier': '1',
      'Genre': [
        {'tag': 'Sports'},
        {'tag': 'Basketball'},
      ],
    });
    final p2 = LiveTvProgram.fromJson({
      'title': 'Evening Headlines',
      'summary': 'World news briefing',
      'beginsAt': nowEpoch - 600,
      'endsAt': nowEpoch + 3000,
      'channelIdentifier': '2',
      'Genre': [
        {'tag': 'News'},
      ],
    });
    final p3 = LiveTvProgram.fromJson({
      'title': 'Sci-Fi Blockbuster',
      'type': 'movie',
      'beginsAt': nowEpoch + 3600,
      'endsAt': nowEpoch + 9000,
      'channelIdentifier': '3',
      'Genre': [
        {'tag': 'Movie'},
      ],
    });

    expect(p1.genres, ['Sports', 'Basketball']);
    controller.seedForTest(channels: [c1, c2, c3], programs: [p1, p2, p3]);

    // Smart EPG genre auto-groups
    final groups = controller.buildGroups(
      allLabel: 'All',
      favoritesLabel: 'Favorites',
      recentLabel: 'Recent',
      recentScopeKeys: const [],
      smartGenreLabels: const {LiveTvSmartGenre.sports: 'Sports', LiveTvSmartGenre.news: 'News'},
    );
    expect(groups.any((g) => g.id == LiveTvSmartGenre.sports.groupId && g.channelCount == 1), isTrue);
    expect(groups.any((g) => g.id == LiveTvSmartGenre.news.groupId && g.channelCount == 1), isTrue);
    expect(controller.channelsForGroup(LiveTvSmartGenre.sports.groupId, recentScopeKeys: const []).single.key, '1');

    // Custom local group CRUD + membership
    final custom = await controller.createCustomGroup('Weekend');
    await controller.toggleChannelInCustomGroup(custom.id, c1);
    await controller.toggleChannelInCustomGroup(custom.id, c3);
    expect(controller.channelsForGroup(custom.groupId, recentScopeKeys: const []).map((c) => c.key), ['1', '3']);
    await controller.renameCustomGroup(custom.id, 'Top Picks');
    expect(controller.customGroups.single.name, 'Top Picks');

    // Channel reordering & hiding
    await controller.moveChannel(2, 0);
    expect(controller.allChannels.map((c) => c.key), ['3', '1', '2']);
    await controller.toggleChannelHidden(c2);
    expect(controller.allChannels.map((c) => c.key), ['3', '1']);
    expect(controller.allChannelsIncludingHidden.map((c) => c.key), ['3', '1', '2']);
    await controller.toggleChannelHidden(c2);
    await controller.resetChannelOrder();
    expect(controller.allChannels.map((c) => c.key), ['1', '2', '3']);

    // Universal channel & EPG search
    final channelHits = controller.searchGuide('espn');
    expect(channelHits.single.channel.key, '1');
    expect(channelHits.single.isLiveMatch, isTrue);

    final upcomingHits = controller.searchGuide('blockbuster');
    expect(upcomingHits.single.channel.key, '3');
    expect(upcomingHits.single.isLiveMatch, isFalse);

    await controller.deleteCustomGroup(custom.id);
    expect(controller.customGroups, isEmpty);
  });

  test('channel sorting supports custom, number, alphabetical A-Z/Z-A, recent, and persists across restarts', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LiveTvHistoryStore(prefs);
    final controller = LiveTvGuideController(historyStore: store);
    addTearDown(controller.dispose);

    final cTen = _ch('10', '10.1', 'Alpha');
    final cTwo = _ch('2', '2.1', 'zeta');
    final cFour = _ch('4', '4.1', 'Bravo');
    final cUnnumbered = LiveTvChannel(
      key: '99',
      number: '',
      callSign: 'Middle',
      title: 'Middle',
      serverId: 'srv-1',
      serverName: 'Antenna',
      liveDvrKey: 'dvr-srv-1',
      liveTvSourceTitle: 'Antenna',
      favoriteSource: 'server://srv-1/epg',
    );
    controller.seedForTest(channels: [cTen, cTwo, cFour, cUnnumbered]);

    final recents = [liveTvChannelScopeKey(cFour), liveTvChannelScopeKey(cUnnumbered)];

    // Default custom order starts in seed order.
    expect(controller.channelSortOrder, LiveTvChannelSortOrder.custom);
    expect(controller.channelsForGroup(LiveTvGuideController.allGroupId, recentScopeKeys: recents).map((c) => c.key), [
      '10',
      '2',
      '4',
      '99',
    ]);

    // Numeric order sorts 2.1 < 4.1 < 10.1 and puts unnumbered channels last.
    await controller.setChannelSortOrder(LiveTvChannelSortOrder.number);
    expect(controller.channelsForGroup(LiveTvGuideController.allGroupId, recentScopeKeys: recents).map((c) => c.key), [
      '2',
      '4',
      '10',
      '99',
    ]);

    // Alphabetical A-Z (case-insensitive).
    await controller.setChannelSortOrder(LiveTvChannelSortOrder.nameAsc);
    expect(controller.channelsForGroup(LiveTvGuideController.allGroupId, recentScopeKeys: recents).map((c) => c.key), [
      '10',
      '4',
      '99',
      '2',
    ]);

    // Alphabetical Z-A (case-insensitive).
    await controller.setChannelSortOrder(LiveTvChannelSortOrder.nameDesc);
    expect(controller.channelsForGroup(LiveTvGuideController.allGroupId, recentScopeKeys: recents).map((c) => c.key), [
      '2',
      '99',
      '4',
      '10',
    ]);

    // Recently Watched pins recent channels in watch-recency order, preserving
    // base order for remaining channels.
    await controller.setChannelSortOrder(LiveTvChannelSortOrder.recent);
    expect(controller.channelsForGroup(LiveTvGuideController.allGroupId, recentScopeKeys: recents).map((c) => c.key), [
      '4',
      '99',
      '10',
      '2',
    ]);

    // Dedicated Recent group always preserves watch-recency order even under Z-A sort.
    await controller.setChannelSortOrder(LiveTvChannelSortOrder.nameDesc);
    expect(
      controller.channelsForGroup(LiveTvGuideController.recentGroupId, recentScopeKeys: recents).map((c) => c.key),
      ['4', '99'],
    );

    // Persistence across restart + forward/backward cycling wrap-around.
    expect(store.channelSortOrder, LiveTvChannelSortOrder.nameDesc);
    final reopened = LiveTvGuideController(historyStore: store);
    addTearDown(reopened.dispose);
    expect(reopened.channelSortOrder, LiveTvChannelSortOrder.nameDesc);

    await reopened.cycleChannelSortOrder(1);
    expect(reopened.channelSortOrder, LiveTvChannelSortOrder.recent);
    await reopened.cycleChannelSortOrder(1);
    expect(reopened.channelSortOrder, LiveTvChannelSortOrder.custom);
    await reopened.cycleChannelSortOrder(-1);
    expect(reopened.channelSortOrder, LiveTvChannelSortOrder.recent);

    // Manual channel reordering switches back to custom sort so edits apply immediately.
    await controller.moveChannel(0, 2);
    expect(controller.channelSortOrder, LiveTvChannelSortOrder.custom);
    expect(store.channelSortOrder, LiveTvChannelSortOrder.custom);
    expect(controller.channelsForGroup(LiveTvGuideController.allGroupId, recentScopeKeys: recents).map((c) => c.key), [
      '2',
      '4',
      '10',
      '99',
    ]);
  });
}
