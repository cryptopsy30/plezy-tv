import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/models/livetv_guide/live_tv_guide_models.dart';
import 'package:plezy/mpv/mpv.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/quick_settings_drawer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await LocaleSettings.setLocale(AppLocale.en);
  });

  Widget buildDrawer({
    VoidCallback? onEnterPip,
    VoidCallback? onExitLiveTv,
    VoidCallback? onClose,
    ValueChanged<LiveTvDefaultView>? onDefaultViewChanged,
    LiveTvDefaultView defaultView = LiveTvDefaultView.bottomInfoBar,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: QuickSettingsDrawer(
          opacity: 0.85,
          enableBlur: false,
          autoPreviewOnFocus: true,
          defaultView: defaultView,
          channelSortOrder: LiveTvChannelSortOrder.custom,
          startInLiveTvOnLaunch: false,
          rowDensity: LiveTvRowDensity.normal,
          accentPreset: LiveTvAccentPreset.monochrome,
          aspectMode: LiveTvAspectMode.fit,
          showChannelNumbers: true,
          showChannelLogos: true,
          use24HourClock: null,
          showClockOverlay: true,
          showStatsOverlay: false,
          isSleepTimerActive: false,
          timeshiftCacheMb: 64,
          maxTimeshiftCacheMb: 96,
          tracks: Tracks(
            audio: const [AudioTrack(id: '1', title: 'English', language: 'en')],
            subtitle: const [SubtitleTrack(id: '1', title: 'English CC', language: 'en')],
          ),
          trackSelection: const TrackSelection(),
          onOpacityChanged: (_) {},
          onBlurChanged: (_) {},
          onAutoPreviewChanged: (_) {},
          onDefaultViewChanged: onDefaultViewChanged ?? (_) {},
          onChannelSortOrderChanged: (_) {},
          onStartInLiveTvChanged: (_) {},
          onRowDensityChanged: (_) {},
          onAccentPresetChanged: (_) {},
          onCycleAspectMode: () {},
          onShowChannelNumbersChanged: (_) {},
          onShowChannelLogosChanged: (_) {},
          onUse24HourClockChanged: (_) {},
          onShowClockOverlayChanged: (_) {},
          onShowStatsOverlayChanged: (_) {},
          onTimeshiftCacheMbChanged: (_) {},
          onSelectAudioTrack: (_) {},
          onSelectSubtitleTrack: (_) {},
          onEnterPip: onEnterPip ?? () {},
          onEnterMultiview: () {},
          onOpenSleepTimer: () {},
          onOpenSearch: () {},
          onOpenGroupManager: () {},
          onOpenRemoteSettings: () {},
          onOpenRecordings: () {},
          onOpenPreviewGuide: () {},
          onReloadGuide: () {},
          onCheckForUpdates: () {},
          onExitLiveTv: onExitLiveTv ?? () {},
          onClose: onClose ?? () {},
        ),
      ),
    );
  }

  void configureFirestickViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  void expectStrictlyInsideViewport(WidgetTester tester, Finder itemFinder) {
    expect(itemFinder, findsOneWidget);
    final viewportRect = tester.getRect(find.byType(ListView));
    final itemRect = tester.getRect(itemFinder);
    expect(
      itemRect.top,
      greaterThanOrEqualTo(viewportRect.top),
      reason: 'Expected item top (${itemRect.top}) >= viewport top (${viewportRect.top})',
    );
    expect(
      itemRect.bottom,
      lessThanOrEqualTo(viewportRect.bottom),
      reason: 'Expected item bottom (${itemRect.bottom}) <= viewport bottom (${viewportRect.bottom})',
    );
  }

  testWidgets('D-pad Down scrolls to Exit Live TV and D-pad Up scrolls back to top at 960x540', (tester) async {
    configureFirestickViewport(tester);

    var pipActivated = false;
    var exitActivated = false;

    await tester.pumpWidget(
      buildDrawer(onEnterPip: () => pipActivated = true, onExitLiveTv: () => exitActivated = true),
    );
    await tester.pumpAndSettle();

    final firstTitle = find.text(t.liveTvGuide.pictureInPicture);
    final lastTitle = find.text(t.liveTvGuide.exitLiveTv);

    expectStrictlyInsideViewport(tester, firstTitle);
    // At 960x540, Exit Live TV is far below the initial viewport.
    expect(lastTitle, findsNothing);

    // Walk down through all 28 entries (extra presses safely clamp at the last entry).
    for (var i = 0; i < 32; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expectStrictlyInsideViewport(tester, lastTitle);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(exitActivated, isTrue);

    // Walk back up to index 0.
    for (var i = 0; i < 32; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expectStrictlyInsideViewport(tester, firstTitle);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(pipActivated, isTrue);
  });

  testWidgets('rapid D-pad key repeats scroll reliably to bottom and back to top without stalling', (tester) async {
    configureFirestickViewport(tester);

    await tester.pumpWidget(buildDrawer());
    await tester.pumpAndSettle();

    final firstTitle = find.text(t.liveTvGuide.pictureInPicture);
    final lastTitle = find.text(t.liveTvGuide.exitLiveTv);

    // Hold Down: initial KeyDownEvent followed by rapid KeyRepeatEvents without settling between repeats.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();

    expectStrictlyInsideViewport(tester, lastTitle);

    // Hold Up: return rapidly to index 0.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowUp);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();

    expectStrictlyInsideViewport(tester, firstTitle);
  });

  testWidgets('preserves Back/Left close, Right/Left step, and tap activation', (tester) async {
    configureFirestickViewport(tester);

    var closeCount = 0;
    var pipCount = 0;
    LiveTvDefaultView? updatedView;

    await tester.pumpWidget(
      buildDrawer(
        onClose: () => closeCount++,
        onEnterPip: () => pipCount++,
        onDefaultViewChanged: (view) => updatedView = view,
      ),
    );
    await tester.pumpAndSettle();

    // Index 0 (PiP) has no onStep, so Left closes the drawer.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(closeCount, 1);

    // Move to index 2 (Default Opening View), which supports Left/Right stepping.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(updatedView, LiveTvDefaultView.previewGuide);

    // Back key closes.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(closeCount, 2);

    // Tap focuses and activates entry.
    await tester.tap(find.text(t.liveTvGuide.pictureInPicture));
    await tester.pump();
    expect(pipCount, 1);
  });
}
