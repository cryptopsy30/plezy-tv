import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/services/playback_coordinator.dart';

void main() {
  test('claimVideo stops and disposes both active music and active radio sessions without wedging on error', () async {
    final coordinator = PlaybackCoordinator.forTesting();
    var musicStops = 0;
    var radioStops = 0;

    Future<void> stopMusic() async {
      musicStops++;
    }

    Future<void> stopRadio() async {
      radioStops++;
      throw StateError('radio teardown error');
    }

    coordinator.registerMusicSession(stopAndDispose: stopMusic);
    coordinator.registerRadioSession(stopAndDispose: stopRadio);

    await coordinator.claimVideo();

    expect(musicStops, 1);
    expect(radioStops, 1);
  });

  test('claimMusic stops active radio session and stale unregisterRadioSession preserves replacement', () async {
    final coordinator = PlaybackCoordinator.forTesting();
    var oldRadioStops = 0;
    var activeRadioStops = 0;

    Future<void> stopOldRadio() async {
      oldRadioStops++;
    }

    Future<void> stopActiveRadio() async {
      activeRadioStops++;
    }

    coordinator.registerRadioSession(stopAndDispose: stopOldRadio);
    coordinator.registerRadioSession(stopAndDispose: stopActiveRadio);
    coordinator.unregisterRadioSession(stopOldRadio);

    await coordinator.claimMusic();

    expect(oldRadioStops, 0);
    expect(activeRadioStops, 1);
  });

  test('claimRadio stops active music session and exits or shuts down active video session', () async {
    final coordinator = PlaybackCoordinator.forTesting();
    var musicStops = 0;
    var videoExits = 0;
    var videoShutdowns = 0;

    Future<void> stopMusic() async {
      musicStops++;
    }

    Future<void> shutdownVideo() async {
      videoShutdowns++;
    }

    Future<bool> exitVideo() async {
      videoExits++;
      coordinator.unregisterVideoSession(shutdownVideo);
      return true;
    }

    coordinator.registerMusicSession(stopAndDispose: stopMusic);
    coordinator.registerVideoSession(shutdown: shutdownVideo, stopAndExit: exitVideo);

    await coordinator.claimRadio();

    expect(musicStops, 1);
    expect(videoExits, 1);
    expect(videoShutdowns, 0);

    // When a video owner registers shutdown without stopAndExit, claimRadio falls back to shutdownVideo.
    coordinator.registerVideoSession(shutdown: shutdownVideo);
    await coordinator.claimRadio();
    expect(videoShutdowns, 1);
  });
}
