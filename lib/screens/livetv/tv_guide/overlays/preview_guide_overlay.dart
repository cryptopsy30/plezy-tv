import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../../focus/dpad_navigator.dart';
import '../../../../i18n/strings.g.dart';
import '../../../../models/livetv_channel.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../models/livetv_program.dart';
import '../../../../services/video_volume_controller.dart';
import '../../../../utils/platform_detector.dart';
import '../../../../widgets/app_icon.dart';
import '../../../../widgets/clickable_cursor.dart';
import '../../../../widgets/system_clock.dart';
import '../../../../widgets/video_controls/widgets/volume_control.dart';
import '../widgets/channel_logo_badge.dart';
import '../widgets/channel_sort_label.dart';
import '../widgets/epg_grid_view.dart';

/// Geometry metrics shared between [PreviewGuideOverlay] and the persistent
/// [Video] widget so the live video sits cleanly inside the preview cutout on
/// wide desktop/TV screens as well as narrow desktop windows and mobile phones.
class PreviewVideoLayout {
  static const double sidebarWidth = 196.0;
  static const double headerHeight = 236.0;
  static const double headerPadding = 16.0;

  static bool isCompactWidth(Size screenSize) => screenSize.width < 680;

  static Rect computePreviewRect({
    required Size screenSize,
    required EdgeInsets safePadding,
    required bool sidebarExpanded,
  }) {
    final compact = isCompactWidth(screenSize);
    final pad = compact ? 10.0 : headerPadding;
    final sidebarOffset = sidebarExpanded && !compact ? sidebarWidth : 0.0;
    final leftBase = safePadding.left + sidebarOffset + pad;
    final top = safePadding.top + pad;

    if (compact) {
      final availableWidth = math.max(120.0, screenSize.width - safePadding.left - safePadding.right - pad * 2);
      final maxHeight = math.max(110.0, screenSize.height * 0.28);
      final height = math.min(availableWidth * (9.0 / 16.0), maxHeight);
      final width = math.min(availableWidth, height * (16.0 / 9.0));
      final centeredLeft = safePadding.left + (screenSize.width - safePadding.left - safePadding.right - width) / 2;
      return Rect.fromLTWH(centeredLeft, top, width, height);
    }

    final maxHeight = math.max(120.0, screenSize.height * 0.38);
    final minHeight = math.min(140.0, maxHeight);
    final height = (headerHeight - headerPadding * 2).clamp(minHeight, maxHeight);
    final maxWidth = math.max(160.0, screenSize.width * 0.36);
    final minWidth = math.min(220.0, maxWidth);
    final width = (height * (16.0 / 9.0)).clamp(minWidth, maxWidth);
    return Rect.fromLTWH(leftBase, top, width, height);
  }
}

/// Guide-first entry screen with a live video preview cutout + rich program
/// synopsis on top, collapsible Groups sidebar on the left, and the 2D EPG
/// timeline grid below.
class PreviewGuideOverlay extends StatefulWidget {
  final List<LiveTvGuideGroup> groups;
  final String selectedGroupId;
  final List<LiveTvChannel> channels;
  final List<LiveTvProgram> Function(LiveTvChannel channel) programsForChannel;
  final bool Function(LiveTvChannel channel) isFavorite;
  final LiveTvChannel? playingChannel;
  final bool isTuning;
  final DateTime gridStart;
  final DateTime gridEnd;
  final bool isLoadingChannels;
  final bool isLoadingPrograms;
  final String? loadError;
  final bool sidebarExpanded;
  final VideoVolumeController? volumeController;
  final LiveTvRowDensity rowDensity;
  final Color accentColor;
  final bool showChannelNumbers;
  final bool showChannelLogos;
  final bool? use24HourClock;
  final LiveTvChannelSortOrder channelSortOrder;
  final ValueChanged<bool> onSidebarExpandedChanged;
  final ValueChanged<String> onSelectGroup;
  final ValueChanged<LiveTvChannel> onSelectChannel;
  final ValueChanged<LiveTvChannel> onFocusChannel;
  final ValueChanged<LiveTvChannel> onToggleFavorite;
  final VoidCallback onExpandPreviewToFullScreen;
  final VoidCallback? onOpenSearch;
  final VoidCallback? onCycleChannelSort;
  final VoidCallback? onOpenQuickSettings;
  final VoidCallback? onOpenRecordings;
  final VoidCallback? onEnterPip;
  final bool Function(LiveTvChannel channel, LiveTvProgram program)? hasReminder;
  final void Function(LiveTvChannel channel, LiveTvProgram program)? onProgramOptions;
  final ValueChanged<int> onShiftTimeHours;
  final VoidCallback onJumpToNow;
  final VoidCallback onReloadGuide;
  final VoidCallback onExitLiveTv;

  const PreviewGuideOverlay({
    super.key,
    required this.groups,
    required this.selectedGroupId,
    required this.channels,
    required this.programsForChannel,
    required this.isFavorite,
    required this.playingChannel,
    required this.isTuning,
    required this.gridStart,
    required this.gridEnd,
    required this.isLoadingChannels,
    required this.isLoadingPrograms,
    required this.loadError,
    required this.sidebarExpanded,
    this.volumeController,
    this.rowDensity = LiveTvRowDensity.normal,
    this.accentColor = LiveTvGuidePalette.accent,
    this.showChannelNumbers = true,
    this.showChannelLogos = true,
    this.use24HourClock,
    this.channelSortOrder = LiveTvChannelSortOrder.custom,
    required this.onSidebarExpandedChanged,
    required this.onSelectGroup,
    required this.onSelectChannel,
    required this.onFocusChannel,
    required this.onToggleFavorite,
    required this.onExpandPreviewToFullScreen,
    this.onOpenSearch,
    this.onCycleChannelSort,
    this.onOpenQuickSettings,
    this.onOpenRecordings,
    this.onEnterPip,
    this.hasReminder,
    this.onProgramOptions,
    required this.onShiftTimeHours,
    required this.onJumpToNow,
    required this.onReloadGuide,
    required this.onExitLiveTv,
  });

  @override
  State<PreviewGuideOverlay> createState() => _PreviewGuideOverlayState();
}

class _PreviewGuideOverlayState extends State<PreviewGuideOverlay> {
  final FocusNode _sidebarFocusNode = FocusNode(debugLabel: 'preview_guide_sidebar');
  final FocusNode _toolbarFocusNode = FocusNode(debugLabel: 'preview_guide_toolbar');
  final FocusNode _gridFocusNode = FocusNode(debugLabel: 'preview_guide_grid');

  int _focusedGroupIndex = 0;
  int _focusedToolbarIndex = 0;
  LiveTvChannel? _focusedChannel;
  LiveTvProgram? _focusedProgram;

  @override
  void initState() {
    super.initState();
    _focusedChannel = widget.playingChannel ?? widget.channels.firstOrNull;
    final groupIdx = widget.groups.indexWhere((g) => g.id == widget.selectedGroupId);
    if (groupIdx >= 0) _focusedGroupIndex = groupIdx;
    _scheduleGridFocusIfEligible();
  }

  bool _canRequestGridFocus() {
    if (!mounted || widget.isLoadingChannels || widget.channels.isEmpty || widget.sidebarExpanded) return false;
    if (_sidebarFocusNode.hasFocus || _toolbarFocusNode.hasFocus) return false;
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    final primary = FocusManager.instance.primaryFocus;
    return primary == null || primary is FocusScopeNode || primary == _gridFocusNode;
  }

  void _scheduleGridFocusIfEligible() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_canRequestGridFocus()) {
        _gridFocusNode.requestFocus();
      }
    });
  }

  @override
  void didUpdateWidget(covariant PreviewGuideOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    // EpgGridView is unmounted while channels are loading or empty, so the
    // initial post-frame requestFocus() cannot keep _gridFocusNode focused across
    // async loads/reloads. Re-acquire grid focus once channels become available,
    // without stealing focus from the sidebar, toolbar, or another overlay/route.
    if ((oldWidget.isLoadingChannels && !widget.isLoadingChannels) ||
        (oldWidget.channels.isEmpty && widget.channels.isNotEmpty)) {
      _focusedChannel ??= widget.playingChannel ?? widget.channels.firstOrNull;
      if (!widget.sidebarExpanded && !_sidebarFocusNode.hasFocus && !_toolbarFocusNode.hasFocus) {
        _scheduleGridFocusIfEligible();
      }
    }
  }

  @override
  void dispose() {
    _sidebarFocusNode.dispose();
    _toolbarFocusNode.dispose();
    _gridFocusNode.dispose();
    super.dispose();
  }

  List<_ToolbarAction> _toolbarActions() {
    return [
      _ToolbarAction(id: 'exit', onActivate: widget.onExitLiveTv),
      _ToolbarAction(
        id: 'groups',
        onActivate: () {
          if (widget.sidebarExpanded) {
            _closeSidebarToGrid();
          } else {
            _openSidebar();
          }
        },
      ),
      if (widget.onOpenSearch != null) _ToolbarAction(id: 'search', onActivate: widget.onOpenSearch!),
      if (widget.onCycleChannelSort != null) _ToolbarAction(id: 'sort', onActivate: widget.onCycleChannelSort!),
      if (widget.onEnterPip != null) _ToolbarAction(id: 'pip', onActivate: widget.onEnterPip!),
      if (widget.onOpenQuickSettings != null)
        _ToolbarAction(id: 'quick_settings', onActivate: widget.onOpenQuickSettings!),
    ];
  }

  void _focusToolbar() {
    final actions = _toolbarActions();
    if (actions.isEmpty) return;
    final preferredIdx = actions.indexWhere((a) => a.id == 'search');
    final fallbackIdx = preferredIdx >= 0 ? preferredIdx : actions.indexWhere((a) => a.id == 'sort');
    setState(() => _focusedToolbarIndex = fallbackIdx >= 0 ? fallbackIdx : 0);
    _toolbarFocusNode.requestFocus();
  }

  void _returnFocusToGrid() {
    _gridFocusNode.requestFocus();
  }

  KeyEventResult _handleToolbarKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final actions = _toolbarActions();
    if (actions.isEmpty) return KeyEventResult.ignored;
    final clampedIndex = _focusedToolbarIndex.clamp(0, actions.length - 1);
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.arrowLeft) {
      if (clampedIndex > 0) {
        setState(() => _focusedToolbarIndex = clampedIndex - 1);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (clampedIndex < actions.length - 1) {
        setState(() => _focusedToolbarIndex = clampedIndex + 1);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown || (key.isBackKey && event is KeyDownEvent)) {
      _returnFocusToGrid();
      return KeyEventResult.handled;
    }
    if (key.isSelectKey && event is KeyDownEvent) {
      actions[clampedIndex].onActivate();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _openSidebar() {
    if (!widget.sidebarExpanded) widget.onSidebarExpandedChanged(true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sidebarFocusNode.requestFocus();
    });
  }

  void _closeSidebarToGrid() {
    if (widget.sidebarExpanded) widget.onSidebarExpandedChanged(false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _gridFocusNode.requestFocus();
    });
  }

  KeyEventResult _handleSidebarKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown && _focusedGroupIndex < widget.groups.length - 1) {
      setState(() => _focusedGroupIndex++);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && _focusedGroupIndex > 0) {
      setState(() => _focusedGroupIndex--);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight || (key.isBackKey && event is KeyDownEvent)) {
      _closeSidebarToGrid();
      return KeyEventResult.handled;
    }
    if (key.isSelectKey && event is KeyDownEvent && widget.groups.isNotEmpty) {
      widget.onSelectGroup(widget.groups[_focusedGroupIndex].id);
      _closeSidebarToGrid();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final isCompact = PreviewVideoLayout.isCompactWidth(size);
    final previewRect = PreviewVideoLayout.computePreviewRect(
      screenSize: size,
      safePadding: safe,
      sidebarExpanded: widget.sidebarExpanded,
    );

    final activeChannel = _focusedChannel ?? widget.playingChannel;
    final activeProgram = _focusedProgram;
    final isFocusedPlaying =
        activeChannel != null &&
        widget.playingChannel != null &&
        liveTvChannelScopeKey(activeChannel) == liveTvChannelScopeKey(widget.playingChannel!);

    Widget buildPreviewCutout() => SizedBox(
      height: previewRect.height,
      width: previewRect.width,
      child: ClickableCursor(
        child: GestureDetector(
          onTap: widget.onExpandPreviewToFullScreen,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.transparent,
              border: Border.fromBorderSide(BorderSide(color: widget.accentColor, width: 1.5)),
            ),
            child: Stack(
              children: [
                if (widget.isTuning)
                  Center(child: CircularProgressIndicator(strokeWidth: 2.5, color: widget.accentColor)),
                Positioned(
                  left: 8,
                  top: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: const BoxDecoration(
                      color: Color(0xCC000000),
                      borderRadius: BorderRadius.all(Radius.circular(4)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(color: LiveTvGuidePalette.liveRed, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          widget.playingChannel?.displayName ?? t.liveTv.live,
                          style: const TextStyle(
                            color: LiveTvGuidePalette.textPrimary,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (isFocusedPlaying)
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: const BoxDecoration(
                        color: Color(0xCC000000),
                        borderRadius: BorderRadius.all(Radius.circular(6)),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        t.liveTvGuide.selectToWatchFullScreen,
                        style: TextStyle(color: widget.accentColor, fontSize: 11, fontWeight: FontWeight.w700),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    final sidebarWidget = Focus(
      focusNode: _sidebarFocusNode,
      onKeyEvent: _handleSidebarKey,
      child: Container(
        width: safe.left + PreviewVideoLayout.sidebarWidth,
        height: double.infinity,
        padding: EdgeInsets.only(left: safe.left, top: safe.top, bottom: safe.bottom),
        decoration: const BoxDecoration(
          color: Color(0xFA08080A),
          border: Border(right: BorderSide(color: LiveTvGuidePalette.borderSubtle)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 12, 12),
              child: Row(
                children: [
                  AppIcon(Symbols.live_tv_rounded, size: 20, color: widget.accentColor),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      t.liveTvGuide.groups,
                      style: const TextStyle(
                        color: LiveTvGuidePalette.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: widget.groups.length,
                itemBuilder: (context, index) {
                  final group = widget.groups[index];
                  final focused = _sidebarFocusNode.hasFocus && index == _focusedGroupIndex;
                  final selected = group.id == widget.selectedGroupId;
                  return ClickableCursor(
                    child: GestureDetector(
                      onTap: () {
                        setState(() => _focusedGroupIndex = index);
                        widget.onSelectGroup(group.id);
                        if (isCompact) widget.onSidebarExpandedChanged(false);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                        decoration: BoxDecoration(
                          color: focused
                              ? LiveTvGuidePalette.cellFocused
                              : selected
                              ? const Color(0x22FFFFFF)
                              : Colors.transparent,
                          border: Border(
                            left: BorderSide(
                              color: selected || focused ? widget.accentColor : Colors.transparent,
                              width: 3,
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                group.label,
                                style: TextStyle(
                                  color: focused || selected
                                      ? LiveTvGuidePalette.textPrimary
                                      : LiveTvGuidePalette.textSecondary,
                                  fontSize: 13,
                                  fontWeight: focused || selected ? FontWeight.w700 : FontWeight.w500,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Text(
                              '${group.channelCount}',
                              style: const TextStyle(color: LiveTvGuidePalette.textMuted, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const Divider(height: 1, color: LiveTvGuidePalette.borderSubtle),
            if (widget.onOpenRecordings != null)
              _SidebarFooterAction(
                icon: Symbols.fiber_manual_record_rounded,
                label: t.liveTv.recordings,
                onTap: widget.onOpenRecordings!,
              ),
            _SidebarFooterAction(
              icon: Symbols.refresh_rounded,
              label: t.liveTv.reloadGuide,
              onTap: widget.onReloadGuide,
            ),
            _SidebarFooterAction(
              icon: Symbols.exit_to_app_rounded,
              label: t.liveTvGuide.exitLiveTv,
              onTap: widget.onExitLiveTv,
            ),
          ],
        ),
      ),
    );

    final Widget epgBody = Expanded(
      child: Container(
        color: LiveTvGuidePalette.backdrop,
        padding: EdgeInsets.only(
          left: widget.sidebarExpanded && !isCompact ? 0 : safe.left,
          right: safe.right,
          bottom: safe.bottom,
        ),
        child: widget.isLoadingChannels
            ? Center(child: CircularProgressIndicator(color: widget.accentColor))
            : widget.loadError != null && widget.channels.isEmpty
            ? Center(
                child: Text(
                  t.liveTv.noDvr,
                  style: const TextStyle(color: LiveTvGuidePalette.textSecondary, fontSize: 16),
                ),
              )
            : EpgGridView(
                focusNode: _gridFocusNode,
                channels: widget.channels,
                programsForChannel: widget.programsForChannel,
                isFavorite: widget.isFavorite,
                playingChannel: widget.playingChannel,
                gridStart: widget.gridStart,
                gridEnd: widget.gridEnd,
                isLoadingPrograms: widget.isLoadingPrograms,
                rowDensity: widget.rowDensity,
                accentColor: widget.accentColor,
                showChannelNumbers: widget.showChannelNumbers,
                showChannelLogos: widget.showChannelLogos,
                use24HourClock: widget.use24HourClock,
                onSelectChannel: widget.onSelectChannel,
                onLongPressChannel: widget.onToggleFavorite,
                hasReminder: widget.hasReminder,
                onProgramOptions: widget.onProgramOptions,
                onFocusChanged: (ch, prog) {
                  setState(() {
                    _focusedChannel = ch;
                    _focusedProgram = prog;
                  });
                  widget.onFocusChannel(ch);
                },
                onNavigateLeftEdge: _openSidebar,
                onNavigateTopEdge: _focusToolbar,
                onShiftTimeHours: widget.onShiftTimeHours,
                onJumpToNow: widget.onJumpToNow,
              ),
      ),
    );

    if (isCompact) {
      final rightStripWidth = math.max(0.0, size.width - previewRect.right);
      return Stack(
        children: [
          Column(
            children: [
              Container(height: previewRect.top, color: LiveTvGuidePalette.backdrop),
              SizedBox(
                height: previewRect.height,
                child: Row(
                  children: [
                    Container(width: previewRect.left, color: LiveTvGuidePalette.backdrop),
                    buildPreviewCutout(),
                    Container(width: rightStripWidth, color: LiveTvGuidePalette.backdrop),
                  ],
                ),
              ),
              Container(
                width: double.infinity,
                color: LiveTvGuidePalette.backdrop,
                padding: EdgeInsets.fromLTRB(12 + safe.left, 10, 12 + safe.right, 10),
                child: _buildCompactSynopsis(activeChannel, activeProgram),
              ),
              epgBody,
            ],
          ),
          if (widget.sidebarExpanded)
            Positioned.fill(
              child: Row(
                children: [
                  sidebarWidget,
                  Expanded(
                    child: GestureDetector(
                      onTap: () => widget.onSidebarExpandedChanged(false),
                      child: Container(color: const Color(0x88000000)),
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    }

    // Wide layout: paint ONLY the regions AROUND previewRect opaque black
    // so the previewRect cutout stays 100% transparent down to the hardware Video layer!
    return Row(
      children: [
        if (widget.sidebarExpanded) sidebarWidget,
        Expanded(
          child: Column(
            children: [
              if (safe.top > 0) Container(height: safe.top, color: LiveTvGuidePalette.backdrop),
              SizedBox(
                height: PreviewVideoLayout.headerHeight,
                child: Row(
                  children: [
                    Container(
                      width: (widget.sidebarExpanded ? 0 : safe.left) + PreviewVideoLayout.headerPadding,
                      color: LiveTvGuidePalette.backdrop,
                    ),
                    SizedBox(
                      width: previewRect.width,
                      child: Column(
                        children: [
                          Container(height: PreviewVideoLayout.headerPadding, color: LiveTvGuidePalette.backdrop),
                          buildPreviewCutout(),
                          Expanded(child: Container(color: LiveTvGuidePalette.backdrop)),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Container(
                        color: LiveTvGuidePalette.backdrop,
                        padding: EdgeInsets.fromLTRB(18, 16, 18 + safe.right, 12),
                        child: _buildSynopsis(activeChannel, activeProgram),
                      ),
                    ),
                  ],
                ),
              ),
              epgBody,
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCompactSynopsis(LiveTvChannel? channel, LiveTvProgram? program) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildToolbarWrap(compact: true),
        if (channel != null || program != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              if (channel != null) ...[
                ChannelLogoBadge(channel: channel, width: 28, height: 20),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  program?.displayTitle ?? channel?.displayName ?? '',
                  style: const TextStyle(
                    color: LiveTvGuidePalette.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildToolbarWrap({required bool compact}) {
    final actions = _toolbarActions();
    final toolbarFocused = _toolbarFocusNode.hasFocus;
    final focusedId = toolbarFocused && actions.isNotEmpty
        ? actions[_focusedToolbarIndex.clamp(0, actions.length - 1)].id
        : null;

    BoxDecoration pillDecoration({required bool focused, bool accentBorder = false}) {
      return BoxDecoration(
        color: focused ? LiveTvGuidePalette.cellFocused : LiveTvGuidePalette.surfaceElevated,
        borderRadius: const BorderRadius.all(Radius.circular(8)),
        border: Border.fromBorderSide(
          BorderSide(
            color: focused || accentBorder ? widget.accentColor : LiveTvGuidePalette.borderSubtle,
            width: focused ? 2 : 1,
          ),
        ),
      );
    }

    return Focus(
      focusNode: _toolbarFocusNode,
      onFocusChange: (_) {
        if (mounted) setState(() {});
      },
      onKeyEvent: _handleToolbarKey,
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ClickableCursor(
            child: GestureDetector(
              onTap: widget.onExitLiveTv,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: pillDecoration(focused: focusedId == 'exit'),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const AppIcon(Symbols.arrow_back_rounded, size: 16, color: LiveTvGuidePalette.textPrimary),
                    const SizedBox(width: 6),
                    Text(
                      t.liveTvGuide.exitLiveTv,
                      style: const TextStyle(
                        color: LiveTvGuidePalette.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          ClickableCursor(
            child: GestureDetector(
              onTap: () => widget.onSidebarExpandedChanged(!widget.sidebarExpanded),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: pillDecoration(focused: focusedId == 'groups'),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppIcon(Symbols.menu_rounded, size: 16, color: widget.accentColor),
                    const SizedBox(width: 6),
                    Text(
                      t.liveTvGuide.groups,
                      style: const TextStyle(
                        color: LiveTvGuidePalette.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (widget.onOpenSearch != null)
            Tooltip(
              message: t.liveTvGuide.searchGuide,
              child: ClickableCursor(
                child: GestureDetector(
                  onTap: widget.onOpenSearch,
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: pillDecoration(focused: focusedId == 'search'),
                    alignment: Alignment.center,
                    child: AppIcon(Symbols.search_rounded, size: 17, color: widget.accentColor),
                  ),
                ),
              ),
            ),
          if (widget.onCycleChannelSort != null)
            Tooltip(
              message: t.liveTvGuide.sortTooltip(order: liveTvChannelSortLabel(widget.channelSortOrder)),
              child: ClickableCursor(
                child: GestureDetector(
                  onTap: widget.onCycleChannelSort,
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: pillDecoration(
                      focused: focusedId == 'sort',
                      accentBorder: widget.channelSortOrder != LiveTvChannelSortOrder.custom,
                    ),
                    alignment: Alignment.center,
                    child: AppIcon(
                      Symbols.sort_rounded,
                      size: 17,
                      color: widget.channelSortOrder != LiveTvChannelSortOrder.custom
                          ? widget.accentColor
                          : LiveTvGuidePalette.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
          if (widget.onEnterPip != null)
            Tooltip(
              message: t.liveTvGuide.pictureInPicture,
              child: ClickableCursor(
                child: GestureDetector(
                  onTap: widget.onEnterPip,
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: pillDecoration(focused: focusedId == 'pip'),
                    alignment: Alignment.center,
                    child: const AppIcon(
                      Symbols.picture_in_picture_alt_rounded,
                      size: 17,
                      color: LiveTvGuidePalette.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
          if (widget.onOpenQuickSettings != null)
            Tooltip(
              message: t.liveTvGuide.quickSettings,
              child: ClickableCursor(
                child: GestureDetector(
                  onTap: widget.onOpenQuickSettings,
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: pillDecoration(focused: focusedId == 'quick_settings'),
                    alignment: Alignment.center,
                    child: const AppIcon(Symbols.tune_rounded, size: 17, color: LiveTvGuidePalette.textPrimary),
                  ),
                ),
              ),
            ),
          if (!compact &&
              PlatformDetector.isDesktopOS() &&
              widget.volumeController != null &&
              MediaQuery.sizeOf(context).width >= 960)
            Container(
              padding: const EdgeInsets.only(right: 10),
              decoration: const BoxDecoration(
                color: LiveTvGuidePalette.surfaceElevated,
                borderRadius: BorderRadius.all(Radius.circular(8)),
                border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
              ),
              child: VolumeControl(volumeController: widget.volumeController!),
            ),
          const SystemClock(
            style: TextStyle(color: LiveTvGuidePalette.textPrimary, fontSize: 14, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  Widget _buildSynopsis(LiveTvChannel? channel, LiveTvProgram? program) {
    final progress = programProgress(program);
    final timeRange = formatProgramTimeRange(program);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildToolbarWrap(compact: false),
        const SizedBox(height: 10),
        if (channel != null)
          Row(
            children: [
              ChannelLogoBadge(channel: channel, width: 34, height: 24),
              const SizedBox(width: 8),
              if (channel.number != null && channel.number!.isNotEmpty) ...[
                Text(
                  channel.number!,
                  style: const TextStyle(color: LiveTvGuidePalette.accent, fontSize: 13, fontWeight: FontWeight.w800),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  channel.displayName,
                  style: const TextStyle(
                    color: LiveTvGuidePalette.textSecondary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (channel.hd)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: const BoxDecoration(
                    color: Color(0x24FFFFFF),
                    borderRadius: BorderRadius.all(Radius.circular(4)),
                  ),
                  child: Text(
                    t.liveTvGuide.hdBadge,
                    style: const TextStyle(color: LiveTvGuidePalette.accent, fontSize: 10, fontWeight: FontWeight.w800),
                  ),
                ),
            ],
          ),
        const SizedBox(height: 6),
        Text(
          program?.displayTitle ?? t.liveTv.noPrograms,
          style: const TextStyle(color: LiveTvGuidePalette.textPrimary, fontSize: 20, fontWeight: FontWeight.w800),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (timeRange.isNotEmpty) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              Text(
                timeRange,
                style: const TextStyle(color: LiveTvGuidePalette.accent, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              if (program?.premiere == true) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: const BoxDecoration(
                    color: LiveTvGuidePalette.liveRed,
                    borderRadius: BorderRadius.all(Radius.circular(3)),
                  ),
                  child: Text(
                    t.liveTv.premiereBadge,
                    style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ],
          ),
        ],
        if (progress != null) ...[
          const SizedBox(height: 6),
          SizedBox(
            width: 220,
            child: ClipRRect(
              borderRadius: const BorderRadius.all(Radius.circular(2)),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 3,
                backgroundColor: const Color(0x33FFFFFF),
                color: LiveTvGuidePalette.accent,
              ),
            ),
          ),
        ],
        const SizedBox(height: 8),
        Expanded(
          child: Text(
            program?.summary?.trim() ?? '',
            style: const TextStyle(color: LiveTvGuidePalette.textSecondary, fontSize: 13, height: 1.35),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Text(
          t.liveTvGuide.previewHint,
          style: const TextStyle(color: LiveTvGuidePalette.textMuted, fontSize: 11),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

class _ToolbarAction {
  final String id;
  final VoidCallback onActivate;

  const _ToolbarAction({required this.id, required this.onActivate});
}

class _SidebarFooterAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _SidebarFooterAction({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            AppIcon(icon, size: 16, color: LiveTvGuidePalette.textSecondary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(color: LiveTvGuidePalette.textSecondary, fontSize: 13),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
