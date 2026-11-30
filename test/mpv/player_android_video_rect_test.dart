import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/mpv/player/platform/player_android.dart';
import 'package:plezy/mpv/player/video_rect_support.dart';
import 'package:plezy/services/settings_service.dart';

import '../test_helpers/mock_player_channels.dart';
import '../test_helpers/prefs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    await SettingsService.getInstance();
  });

  test('PlayerAndroid mixes in VideoRectSupport and forwards setVideoRect to exo_player', () async {
    final calls = <MethodCall>[];
    await withMockPlayerChannels(
      methodChannelName: 'com.plezy/exo_player',
      eventChannelName: 'com.plezy/exo_player/events',
      methodHandler: (call) async {
        calls.add(call);
        return call.method == 'initialize' ? true : null;
      },
      testBody: () async {
        final player = PlayerAndroid();
        try {
          expect(player, isA<VideoRectSupport>());
          await player.setVideoRect(left: 40, top: 24, right: 680, bottom: 384, devicePixelRatio: 2.0);
          final call = calls.singleWhere((c) => c.method == 'setVideoRect');
          expect(call.arguments, {
            'left': 40,
            'top': 24,
            'right': 680,
            'bottom': 384,
            'devicePixelRatio': 2.0,
          });
        } finally {
          await player.dispose();
        }
      },
    );
  });

  test('PlayerAndroidMpv mixes in VideoRectSupport and forwards setVideoRect to mpv_player', () async {
    final calls = <MethodCall>[];
    await withMockPlayerChannels(
      methodChannelName: 'com.plezy/mpv_player',
      eventChannelName: 'com.plezy/mpv_player/events',
      methodHandler: (call) async {
        calls.add(call);
        return call.method == 'initialize' ? true : null;
      },
      testBody: () async {
        final player = PlayerAndroidMpv(hardwareDecoding: true);
        try {
          expect(player, isA<VideoRectSupport>());
          await player.setVideoRect(left: 0, top: 0, right: 1920, bottom: 1080, devicePixelRatio: 1.5);
          final call = calls.singleWhere((c) => c.method == 'setVideoRect');
          expect(call.arguments, {
            'left': 0,
            'top': 0,
            'right': 1920,
            'bottom': 1080,
            'devicePixelRatio': 1.5,
          });
        } finally {
          await player.dispose();
        }
      },
    );
  });
}
