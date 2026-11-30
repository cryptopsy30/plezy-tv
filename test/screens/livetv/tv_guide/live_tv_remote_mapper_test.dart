import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/services/livetv/live_tv_history_store.dart';
import 'package:plezy/services/livetv/live_tv_remote_mapper.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../test_helpers/prefs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    resetSharedPreferencesForTest();
  });

  test('resolves defaults, remaps without conflicts, persists across reloads, and resets cleanly', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LiveTvHistoryStore(prefs);
    final mapper = LiveTvRemoteMapper(historyStore: store);
    addTearDown(mapper.dispose);

    expect(mapper.resolveAction(LiveTvKeyContext.fullscreen, LogicalKeyboardKey.arrowUp), LiveTvRemoteAction.zapUp);
    expect(mapper.resolveAction(LiveTvKeyContext.fullscreen, LogicalKeyboardKey.channelUp), LiveTvRemoteAction.zapUp);
    expect(mapper.resolveAction(LiveTvKeyContext.guide, LogicalKeyboardKey.slash), LiveTvRemoteAction.openSearch);

    // Rebind enterPip to keyG (previously toggleTransparentEpg) -> clears conflict cleanly.
    await mapper.bindKey(LiveTvKeyContext.fullscreen, LiveTvRemoteAction.enterPip, LogicalKeyboardKey.keyG);
    expect(mapper.resolveAction(LiveTvKeyContext.fullscreen, LogicalKeyboardKey.keyG), LiveTvRemoteAction.enterPip);
    expect(mapper.keyForAction(LiveTvKeyContext.fullscreen, LiveTvRemoteAction.toggleTransparentEpg), isNull);

    // Persisted across new mapper instance
    final reloaded = LiveTvRemoteMapper(historyStore: store);
    addTearDown(reloaded.dispose);
    expect(reloaded.resolveAction(LiveTvKeyContext.fullscreen, LogicalKeyboardKey.keyG), LiveTvRemoteAction.enterPip);

    // Reset restores defaults
    await reloaded.resetToDefaults();
    expect(
      reloaded.resolveAction(LiveTvKeyContext.fullscreen, LogicalKeyboardKey.keyG),
      LiveTvRemoteAction.toggleTransparentEpg,
    );
    expect(reloaded.resolveAction(LiveTvKeyContext.fullscreen, LogicalKeyboardKey.keyW), LiveTvRemoteAction.enterPip);
  });
}
