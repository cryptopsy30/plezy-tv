import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/models/livetv_channel.dart';
import 'package:plezy/models/livetv_guide/live_tv_guide_models.dart';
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

    expect(controller.mode, LiveTvOverlayMode.previewGuide);

    // Fullscreen -> 1st Back opens Transparent EPG
    controller.enterFullscreen();
    final t0 = DateTime(2026, 11, 30, 12, 0, 0);
    expect(controller.handleBackPressed(now: t0), isFalse);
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
}
