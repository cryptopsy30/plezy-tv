import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/media/live_tv_support.dart';
import 'package:plezy/media/media_source_info.dart';
import 'package:plezy/models/livetv_capture_buffer.dart';
import 'package:plezy/models/livetv_channel.dart';
import 'package:plezy/mpv/player/platform/player_android.dart';
import 'package:plezy/screens/livetv/tv_guide/controllers/live_tv_player_controller.dart';
import 'package:plezy/services/livetv/live_tv_history_store.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../test_helpers/mock_player_channels.dart';
import '../../../test_helpers/prefs.dart';

class _FakeLiveSession implements LiveTvPlaybackSession {
  final String channelKey;
  int discardCount = 0;
  final List<String> reportedStates = [];

  _FakeLiveSession(this.channelKey);

  @override
  LiveTvBackgroundPolicy get backgroundPolicy => LiveTvBackgroundPolicy.retainSession;

  @override
  bool get canTimeShift => false;

  @override
  CaptureBuffer? get captureBuffer => null;

  @override
  LiveProgramInfo get program => const LiveProgramInfo(id: 'prog-1', durationMs: 1800000);

  @override
  List<MediaSubtitleTrack> get subtitleTracks => const [];

  @override
  Future<void> discard() async {
    discardCount++;
  }

  @override
  Future<LiveTvPlaybackSession?> recover({required bool directStream, required bool directStreamAudio}) async {
    return this;
  }

  @override
  Future<LiveTimelineUpdate?> reportTimeline({
    required String state,
    required int positionMs,
    required int durationMs,
  }) async {
    reportedStates.add(state);
    return null;
  }

  @override
  Future<String?> streamUrlAt({int? offsetSeconds, MediaSubtitleTrack? subtitleTrack}) async {
    return 'http://plex.local/livetv/$channelKey/index.m3u8';
  }
}

LiveTvChannel _channel(String key, String number, String name) =>
    LiveTvChannel(key: key, number: number, callSign: name, title: name, serverId: 'srv-1', liveDvrKey: 'dvr-1');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    await SettingsService.getInstance();
  });

  test('debounced Up/Down zapping coalesces rapid presses into a single backend tune', () async {
    final channels = [
      _channel('ch-1', '1', 'News 1'),
      _channel('ch-2', '2', 'Sports 2'),
      _channel('ch-3', '3', 'Movies 3'),
      _channel('ch-4', '4', 'Kids 4'),
      _channel('ch-5', '5', 'Music 5'),
    ];
    final startedKeys = <String>[];
    final sessions = <_FakeLiveSession>[];
    final prefs = await SharedPreferences.getInstance();
    final store = LiveTvHistoryStore(prefs);

    await withMockPlayerChannels(
      methodChannelName: 'com.plezy/exo_player',
      eventChannelName: 'com.plezy/exo_player/events',
      methodHandler: (MethodCall call) async => call.method == 'initialize' ? true : null,
      testBody: () async {
        final controller = LiveTvPlayerController(
          historyStore: store,
          playerFactory: ({required useExoPlayer, required hardwareDecoding}) => PlayerAndroid(),
          sessionStarterOverride: (channel) async {
            startedKeys.add(channel.key);
            final session = _FakeLiveSession(channel.key);
            sessions.add(session);
            return session;
          },
          zapDebounce: const Duration(milliseconds: 400),
          manageCoordinator: false,
        );

        try {
          await controller.tuneChannel(channels[0]);
          expect(startedKeys, ['ch-1']);

          fakeAsync((async) {
            // Rapidly press Down 4 times within 200ms -> should jump straight from ch-1 to ch-5!
            controller.zapByDelta(1, channels: channels);
            expect(controller.displayChannel?.key, 'ch-2');
            expect(controller.isZapBannerVisible, isTrue);

            async.elapse(const Duration(milliseconds: 50));
            controller.zapByDelta(1, channels: channels);
            expect(controller.displayChannel?.key, 'ch-3');

            async.elapse(const Duration(milliseconds: 50));
            controller.zapByDelta(1, channels: channels);
            expect(controller.displayChannel?.key, 'ch-4');

            async.elapse(const Duration(milliseconds: 50));
            controller.zapByDelta(1, channels: channels);
            expect(controller.displayChannel?.key, 'ch-5');

            // Still no intermediate backend tunes fired!
            expect(startedKeys, ['ch-1']);

            // Advance past debounce settle window -> single tune fires for ch-5!
            async.elapse(const Duration(milliseconds: 450));
          });

          await Future<void>.delayed(const Duration(milliseconds: 20));
          expect(startedKeys, ['ch-1', 'ch-5']);
          expect(controller.currentChannel?.key, 'ch-5');
          expect(controller.previousChannel?.key, 'ch-1');
          // Previous session received stopped timeline so Plex frees the tuner.
          expect(sessions.first.reportedStates, contains('stopped'));
        } finally {
          await controller.shutdown();
        }
      },
    );
  });

  test('previous-channel flip swaps back and records history in LiveTvHistoryStore', () async {
    final channels = [_channel('ch-1', '1', 'News 1'), _channel('ch-2', '2', 'Sports 2')];
    final prefs = await SharedPreferences.getInstance();
    final store = LiveTvHistoryStore(prefs);

    await withMockPlayerChannels(
      methodChannelName: 'com.plezy/exo_player',
      eventChannelName: 'com.plezy/exo_player/events',
      methodHandler: (MethodCall call) async => call.method == 'initialize' ? true : null,
      testBody: () async {
        final controller = LiveTvPlayerController(
          historyStore: store,
          playerFactory: ({required useExoPlayer, required hardwareDecoding}) => PlayerAndroid(),
          sessionStarterOverride: (channel) async => _FakeLiveSession(channel.key),
          manageCoordinator: false,
        );

        try {
          await controller.tuneChannel(channels[0]);
          await controller.tuneChannel(channels[1]);
          expect(controller.currentChannel?.key, 'ch-2');
          expect(controller.previousChannel?.key, 'ch-1');

          final flipped = await controller.switchToPreviousChannel();
          expect(flipped, isTrue);
          expect(controller.currentChannel?.key, 'ch-1');
          expect(controller.previousChannel?.key, 'ch-2');
          expect(store.lastChannelScopeKey, liveTvChannelScopeKey(channels[0]));
          expect(store.recentChannelScopeKeys.first, liveTvChannelScopeKey(channels[0]));
        } finally {
          await controller.shutdown();
        }
      },
    );
  });

  test(
    'releases outgoing single-tuner session before tuning next channel and preserves currentChannel on failure',
    () async {
      final channels = [
        _channel('ch-1', '1', 'News 1'),
        _channel('ch-2', '2', 'Sports 2'),
        _channel('ch-3', '3', 'Broken 3'),
      ];
      final events = <String>[];
      var tunerInUse = false;

      await withMockPlayerChannels(
        methodChannelName: 'com.plezy/exo_player',
        eventChannelName: 'com.plezy/exo_player/events',
        methodHandler: (MethodCall call) async {
          if (call.method == 'stop') events.add('player:stop');
          if (call.method == 'open') events.add('player:open');
          return call.method == 'initialize' ? true : null;
        },
        testBody: () async {
          final controller = LiveTvPlayerController(
            playerFactory: ({required useExoPlayer, required hardwareDecoding}) => PlayerAndroid(),
            sessionStarterOverride: (channel) async {
              events.add('tune:${channel.key}');
              if (channel.key == 'ch-3') return null; // Simulate tune error
              // Single-tuner enforcement: refuse if previous session was not stopped first!
              if (tunerInUse) return null;
              tunerInUse = true;
              return _SingleTunerSession(
                channel.key,
                onStopped: () {
                  events.add('stopped:${channel.key}');
                  tunerInUse = false;
                },
              );
            },
            manageCoordinator: false,
          );

          try {
            await controller.tuneChannel(channels[0]);
            expect(controller.currentChannel?.key, 'ch-1');
            expect(controller.hasFirstFrameListenable.value, isFalse);

            // Switching to ch-2 must stop player & send stopped timeline BEFORE tuning ch-2.
            await controller.tuneChannel(channels[1]);
            expect(controller.currentChannel?.key, 'ch-2');
            expect(controller.hasFirstFrameListenable.value, isFalse);
            expect(events.indexOf('stopped:ch-1'), lessThan(events.indexOf('tune:ch-2')));
            expect(events.indexOf('player:stop'), lessThan(events.indexOf('tune:ch-2')));

            // Failed tune must NOT overwrite currentChannel and must increment errorSequence.
            final seqBefore = controller.errorSequence;
            await controller.tuneChannel(channels[2]);
            expect(controller.currentChannel?.key, 'ch-2');
            expect(controller.tuningChannel, isNull);
            expect(controller.errorKey, 'failedToStartChannel');
            expect(controller.errorSequence, seqBefore + 1);

            // Volume controller adjusts, mutes, and restores preferred volume.
            expect(controller.volumeController, isNotNull);
            controller.adjustVolume(-25.0);
            await controller.volumeController!.idle;
            expect(controller.volumeController!.value, 75.0);
            expect(controller.isMuted, isFalse);

            await controller.toggleMute();
            await controller.volumeController!.idle;
            expect(controller.volumeController!.value, 0.0);
            expect(controller.isMuted, isTrue);

            await controller.toggleMute();
            await controller.volumeController!.idle;
            expect(controller.volumeController!.value, 75.0);
            expect(controller.isMuted, isFalse);
          } finally {
            await controller.shutdown();
          }
        },
      );
    },
  );
}

class _SingleTunerSession extends _FakeLiveSession {
  final void Function() onStopped;

  _SingleTunerSession(super.channelKey, {required this.onStopped});

  @override
  Future<LiveTimelineUpdate?> reportTimeline({
    required String state,
    required int positionMs,
    required int durationMs,
  }) async {
    await super.reportTimeline(state: state, positionMs: positionMs, durationMs: durationMs);
    if (state == 'stopped') onStopped();
    return null;
  }
}
