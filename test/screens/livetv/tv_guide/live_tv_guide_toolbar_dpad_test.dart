import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/models/livetv_channel.dart';
import 'package:plezy/models/livetv_guide/live_tv_guide_models.dart';
import 'package:plezy/models/livetv_program.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/preview_guide_overlay.dart';
import 'package:plezy/screens/livetv/tv_guide/overlays/transparent_epg_overlay.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await initializeDateFormatting();
    await LocaleSettings.setLocale(AppLocale.en);
  });

  List<LiveTvChannel> sampleChannels() => [
    LiveTvChannel(key: '1', number: '2.1', callSign: 'NBC', title: 'NBC'),
    LiveTvChannel(key: '2', number: '4.1', callSign: 'CBS', title: 'CBS'),
  ];

  List<LiveTvProgram> Function(LiveTvChannel) samplePrograms() {
    final nowEpoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final p1 = LiveTvProgram(
      title: 'Evening News',
      beginsAt: nowEpoch - 600,
      endsAt: nowEpoch + 1200,
      channelIdentifier: '1',
    );
    final p2 = LiveTvProgram(
      title: 'Sports Center',
      beginsAt: nowEpoch - 600,
      endsAt: nowEpoch + 1200,
      channelIdentifier: '2',
    );
    return (ch) => ch.key == '1' ? [p1] : [p2];
  }

  testWidgets('PreviewGuideOverlay D-pad Up from first channel reaches Search and Sort toolbar actions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final channels = sampleChannels();
    final now = DateTime.now();
    var searchOpened = 0;
    var sortCycled = 0;
    var selectedCount = 0;

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: PreviewGuideOverlay(
              groups: const [
                LiveTvGuideGroup(id: 'all', label: 'All Channels', kind: LiveTvGuideGroupKind.all, channelCount: 2),
              ],
              selectedGroupId: 'all',
              channels: channels,
              programsForChannel: samplePrograms(),
              isFavorite: (_) => false,
              playingChannel: channels.first,
              isTuning: false,
              gridStart: now.subtract(const Duration(minutes: 30)),
              gridEnd: now.add(const Duration(hours: 3)),
              isLoadingChannels: false,
              isLoadingPrograms: false,
              loadError: null,
              sidebarExpanded: false,
              onSidebarExpandedChanged: (_) {},
              onSelectGroup: (_) {},
              onSelectChannel: (_) => selectedCount++,
              onFocusChannel: (_) {},
              onToggleFavorite: (_) {},
              onExpandPreviewToFullScreen: () {},
              onOpenSearch: () => searchOpened++,
              onCycleChannelSort: () => sortCycled++,
              onOpenQuickSettings: () {},
              onShiftTimeHours: (_) {},
              onJumpToNow: () {},
              onReloadGuide: () {},
              onExitLiveTv: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Focused on first channel (row 0). Pressing Up enters the top toolbar on Search.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();

    // Select triggers Search.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(searchOpened, 1);
    expect(selectedCount, 0);

    // Right moves to Sort, Select cycles sort order.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(sortCycled, 1);

    // Down returns focus to the EPG grid so Select tunes the channel again.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(selectedCount, 1);
  });

  testWidgets('PreviewGuideOverlay D-pad Up from second channel moves to first channel before toolbar', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final channels = sampleChannels();
    final now = DateTime.now();
    var searchOpened = 0;

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: PreviewGuideOverlay(
              groups: const [
                LiveTvGuideGroup(id: 'all', label: 'All Channels', kind: LiveTvGuideGroupKind.all, channelCount: 2),
              ],
              selectedGroupId: 'all',
              channels: channels,
              programsForChannel: samplePrograms(),
              isFavorite: (_) => false,
              playingChannel: channels.last,
              isTuning: false,
              gridStart: now.subtract(const Duration(minutes: 30)),
              gridEnd: now.add(const Duration(hours: 3)),
              isLoadingChannels: false,
              isLoadingPrograms: false,
              loadError: null,
              sidebarExpanded: false,
              onSidebarExpandedChanged: (_) {},
              onSelectGroup: (_) {},
              onSelectChannel: (_) {},
              onFocusChannel: (_) {},
              onToggleFavorite: (_) {},
              onExpandPreviewToFullScreen: () {},
              onOpenSearch: () => searchOpened++,
              onCycleChannelSort: () {},
              onOpenQuickSettings: () {},
              onShiftTimeHours: (_) {},
              onJumpToNow: () {},
              onReloadGuide: () {},
              onExitLiveTv: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Row 1 -> Row 0 (still in grid).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(searchOpened, 0);

    // Row 0 -> Toolbar (Search).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(searchOpened, 1);
  });

  testWidgets('TransparentEpgOverlay D-pad Up from first channel reaches Search and Sort, Back returns to grid', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final channels = sampleChannels();
    final now = DateTime.now();
    var searchOpened = 0;
    var sortCycled = 0;
    var selectedCount = 0;

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: TransparentEpgOverlay(
              channels: channels,
              programsForChannel: samplePrograms(),
              isFavorite: (_) => false,
              playingChannel: channels.first,
              gridStart: now.subtract(const Duration(minutes: 30)),
              gridEnd: now.add(const Duration(hours: 3)),
              isLoadingPrograms: false,
              opacity: 0.85,
              enableBlur: false,
              onSelectChannel: (_) => selectedCount++,
              onToggleFavorite: (_) {},
              onOpenSideChannelList: () {},
              onOpenPreviewGuide: () {},
              onOpenQuickSettings: () {},
              onOpenSearch: () => searchOpened++,
              onCycleChannelSort: () => sortCycled++,
              onExitLiveTv: () {},
              onShiftTimeHours: (_) {},
              onJumpToNow: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Up from row 0 enters top action bar on Search.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(searchOpened, 1);

    // Right moves to Sort, Select cycles sort order.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(sortCycled, 1);

    // Escape/Back returns focus to the grid without exiting.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(selectedCount, 1);
  });

  testWidgets(
    'PreviewGuideOverlay acquires grid focus after async channel load so D-pad Up immediately reaches Search',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final channels = sampleChannels();
      final programs = samplePrograms();
      final now = DateTime.now();
      var searchOpened = 0;
      var selectedCount = 0;

      Widget buildOverlay({required bool isLoadingChannels, required List<LiveTvChannel> loadedChannels}) {
        return TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: PreviewGuideOverlay(
                groups: [
                  LiveTvGuideGroup(
                    id: 'all',
                    label: 'All Channels',
                    kind: LiveTvGuideGroupKind.all,
                    channelCount: loadedChannels.length,
                  ),
                ],
                selectedGroupId: 'all',
                channels: loadedChannels,
                programsForChannel: programs,
                isFavorite: (_) => false,
                playingChannel: loadedChannels.firstOrNull,
                isTuning: false,
                gridStart: now.subtract(const Duration(minutes: 30)),
                gridEnd: now.add(const Duration(hours: 3)),
                isLoadingChannels: isLoadingChannels,
                isLoadingPrograms: false,
                loadError: null,
                sidebarExpanded: false,
                onSidebarExpandedChanged: (_) {},
                onSelectGroup: (_) {},
                onSelectChannel: (_) => selectedCount++,
                onFocusChannel: (_) {},
                onToggleFavorite: (_) {},
                onExpandPreviewToFullScreen: () {},
                onOpenSearch: () => searchOpened++,
                onCycleChannelSort: () {},
                onOpenQuickSettings: () {},
                onShiftTimeHours: (_) {},
                onJumpToNow: () {},
                onReloadGuide: () {},
                onExitLiveTv: () {},
              ),
            ),
          ),
        );
      }

      // Mount while guide channels are still loading asynchronously, then complete load,
      // then simulate an async guide reload before any toolbar interaction.
      await tester.pumpWidget(buildOverlay(isLoadingChannels: true, loadedChannels: const []));
      await tester.pump();
      await tester.pumpWidget(buildOverlay(isLoadingChannels: false, loadedChannels: channels));
      await tester.pump();
      await tester.pumpWidget(buildOverlay(isLoadingChannels: true, loadedChannels: const []));
      await tester.pump();
      await tester.pumpWidget(buildOverlay(isLoadingChannels: false, loadedChannels: channels));
      await tester.pump();

      // Without any manual tap/focus call, pressing Up from row 0 moves focus to Search in the top toolbar.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(searchOpened, 1);
      expect(selectedCount, 0);

      // Down returns focus to the grid so Select tunes the channel.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(selectedCount, 1);
    },
  );

  testWidgets(
    'TransparentEpgOverlay acquires grid focus after async channel load so D-pad Up reaches Search and Down returns to grid',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final channels = sampleChannels();
      final programs = samplePrograms();
      final now = DateTime.now();
      var searchOpened = 0;
      var selectedCount = 0;

      Widget buildOverlay(List<LiveTvChannel> loadedChannels) {
        return TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: TransparentEpgOverlay(
                channels: loadedChannels,
                programsForChannel: programs,
                isFavorite: (_) => false,
                playingChannel: loadedChannels.firstOrNull,
                gridStart: now.subtract(const Duration(minutes: 30)),
                gridEnd: now.add(const Duration(hours: 3)),
                isLoadingPrograms: false,
                opacity: 0.85,
                enableBlur: false,
                onSelectChannel: (_) => selectedCount++,
                onToggleFavorite: (_) {},
                onOpenSideChannelList: () {},
                onOpenPreviewGuide: () {},
                onOpenQuickSettings: () {},
                onOpenSearch: () => searchOpened++,
                onCycleChannelSort: () {},
                onExitLiveTv: () {},
                onShiftTimeHours: (_) {},
                onJumpToNow: () {},
              ),
            ),
          ),
        );
      }

      // Mount with empty channels, populate asynchronously, and survive an empty -> populated cycle.
      await tester.pumpWidget(buildOverlay(const []));
      await tester.pump();
      await tester.pumpWidget(buildOverlay(channels));
      await tester.pump();
      await tester.pumpWidget(buildOverlay(const []));
      await tester.pump();
      await tester.pumpWidget(buildOverlay(channels));
      await tester.pump();

      // Pressing Up from row 0 focuses Search in the top toolbar.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(searchOpened, 1);
      expect(selectedCount, 0);

      // Pressing Down returns focus to the EPG grid.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(selectedCount, 1);
    },
  );

  testWidgets('PreviewGuideOverlay does not steal focus from a sibling overlay when async channel load finishes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final channels = sampleChannels();
    final programs = samplePrograms();
    final now = DateTime.now();
    final siblingFocusNode = FocusNode(debugLabel: 'sibling_overlay');
    addTearDown(siblingFocusNode.dispose);

    Widget buildStack({required bool isLoadingChannels, required List<LiveTvChannel> loadedChannels}) {
      return TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                PreviewGuideOverlay(
                  groups: [
                    LiveTvGuideGroup(
                      id: 'all',
                      label: 'All Channels',
                      kind: LiveTvGuideGroupKind.all,
                      channelCount: loadedChannels.length,
                    ),
                  ],
                  selectedGroupId: 'all',
                  channels: loadedChannels,
                  programsForChannel: programs,
                  isFavorite: (_) => false,
                  playingChannel: loadedChannels.firstOrNull,
                  isTuning: false,
                  gridStart: now.subtract(const Duration(minutes: 30)),
                  gridEnd: now.add(const Duration(hours: 3)),
                  isLoadingChannels: isLoadingChannels,
                  isLoadingPrograms: false,
                  loadError: null,
                  sidebarExpanded: false,
                  onSidebarExpandedChanged: (_) {},
                  onSelectGroup: (_) {},
                  onSelectChannel: (_) {},
                  onFocusChannel: (_) {},
                  onToggleFavorite: (_) {},
                  onExpandPreviewToFullScreen: () {},
                  onOpenSearch: () {},
                  onCycleChannelSort: () {},
                  onOpenQuickSettings: () {},
                  onShiftTimeHours: (_) {},
                  onJumpToNow: () {},
                  onReloadGuide: () {},
                  onExitLiveTv: () {},
                ),
                Focus(focusNode: siblingFocusNode, autofocus: true, child: const SizedBox.expand()),
              ],
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(buildStack(isLoadingChannels: true, loadedChannels: const []));
    await tester.pump();
    expect(siblingFocusNode.hasFocus, isTrue);

    await tester.pumpWidget(buildStack(isLoadingChannels: false, loadedChannels: channels));
    await tester.pump();
    expect(siblingFocusNode.hasFocus, isTrue);
  });

  testWidgets('PreviewGuideOverlay keeps D-pad Up to toolbar working after switching groups in sidebar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final allChannels = sampleChannels();
    final newsChannels = [LiveTvChannel(key: '3', number: '7.1', callSign: 'ABC', title: 'ABC News')];
    final programs = samplePrograms();
    final now = DateTime.now();
    var searchOpened = 0;

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: _GroupSwitchPreviewHarness(
              allChannels: allChannels,
              newsChannels: newsChannels,
              programsForChannel: programs,
              now: now,
              onOpenSearch: () => searchOpened++,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Left from row 0 opens sidebar, Down selects News group, Select switches group & closes sidebar.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();

    // Up from row 0 in the new group reaches Search in the top toolbar.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(searchOpened, 1);
  });
}

class _GroupSwitchPreviewHarness extends StatefulWidget {
  final List<LiveTvChannel> allChannels;
  final List<LiveTvChannel> newsChannels;
  final List<LiveTvProgram> Function(LiveTvChannel) programsForChannel;
  final DateTime now;
  final VoidCallback onOpenSearch;

  const _GroupSwitchPreviewHarness({
    required this.allChannels,
    required this.newsChannels,
    required this.programsForChannel,
    required this.now,
    required this.onOpenSearch,
  });

  @override
  State<_GroupSwitchPreviewHarness> createState() => _GroupSwitchPreviewHarnessState();
}

class _GroupSwitchPreviewHarnessState extends State<_GroupSwitchPreviewHarness> {
  String _selectedGroupId = 'all';
  bool _sidebarExpanded = false;

  @override
  Widget build(BuildContext context) {
    final activeChannels = _selectedGroupId == 'news' ? widget.newsChannels : widget.allChannels;
    return PreviewGuideOverlay(
      groups: [
        LiveTvGuideGroup(
          id: 'all',
          label: 'All Channels',
          kind: LiveTvGuideGroupKind.all,
          channelCount: widget.allChannels.length,
        ),
        LiveTvGuideGroup(
          id: 'news',
          label: 'News',
          kind: LiveTvGuideGroupKind.genre,
          channelCount: widget.newsChannels.length,
        ),
      ],
      selectedGroupId: _selectedGroupId,
      channels: activeChannels,
      programsForChannel: widget.programsForChannel,
      isFavorite: (_) => false,
      playingChannel: widget.allChannels.first,
      isTuning: false,
      gridStart: widget.now.subtract(const Duration(minutes: 30)),
      gridEnd: widget.now.add(const Duration(hours: 3)),
      isLoadingChannels: false,
      isLoadingPrograms: false,
      loadError: null,
      sidebarExpanded: _sidebarExpanded,
      onSidebarExpandedChanged: (expanded) => setState(() => _sidebarExpanded = expanded),
      onSelectGroup: (groupId) => setState(() => _selectedGroupId = groupId),
      onSelectChannel: (_) {},
      onFocusChannel: (_) {},
      onToggleFavorite: (_) {},
      onExpandPreviewToFullScreen: () {},
      onOpenSearch: widget.onOpenSearch,
      onCycleChannelSort: () {},
      onOpenQuickSettings: () {},
      onShiftTimeHours: (_) {},
      onJumpToNow: () {},
      onReloadGuide: () {},
      onExitLiveTv: () {},
    );
  }

  testWidgets('EpgGridView syncs focus and scrolls to playingChannel after async tune unless user moved focus', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    final nowEpoch = now.millisecondsSinceEpoch ~/ 1000;
    final channels = [
      for (var i = 1; i <= 25; i++) LiveTvChannel(key: '$i', number: '$i.1', callSign: 'CH $i', title: 'CH $i'),
    ];
    List<LiveTvProgram> programsFor(LiveTvChannel ch) => [
      LiveTvProgram(
        title: 'Show ${ch.key}',
        beginsAt: nowEpoch - 600,
        endsAt: nowEpoch + 1200,
        channelIdentifier: ch.key,
      ),
    ];

    LiveTvChannel? selectedChannel;
    Widget buildOverlay({required Key key, required LiveTvChannel? playing}) {
      return TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: TransparentEpgOverlay(
              key: key,
              channels: channels,
              programsForChannel: programsFor,
              isFavorite: (_) => false,
              playingChannel: playing,
              gridStart: now.subtract(const Duration(minutes: 30)),
              gridEnd: now.add(const Duration(hours: 3)),
              isLoadingPrograms: false,
              opacity: 0.85,
              enableBlur: false,
              onSelectChannel: (ch) => selectedChannel = ch,
              onToggleFavorite: (_) {},
              onOpenSideChannelList: () {},
              onOpenPreviewGuide: () {},
              onOpenQuickSettings: () {},
              onExitLiveTv: () {},
              onShiftTimeHours: (_) {},
              onJumpToNow: () {},
            ),
          ),
        ),
      );
    }

    // Case 1: No manual focus movement before async tune finishes -> jumps & scrolls to CH 25.
    await tester.pumpWidget(buildOverlay(key: const ValueKey('auto_sync'), playing: null));
    await tester.pump();
    expect(find.text('CH 25'), findsNothing);

    await tester.pumpWidget(buildOverlay(key: const ValueKey('auto_sync'), playing: channels[24]));
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('CH 25'), findsWidgets);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(selectedChannel?.key, '25');

    // Case 2: User manually presses Down to CH 2 before async tune finishes -> preserves manual focus on CH 2.
    selectedChannel = null;
    await tester.pumpWidget(buildOverlay(key: const ValueKey('manual_move'), playing: null));
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();

    await tester.pumpWidget(buildOverlay(key: const ValueKey('manual_move'), playing: channels[24]));
    await tester.pump();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(selectedChannel?.key, '2');
  });
}
