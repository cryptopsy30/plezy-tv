import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../../focus/dpad_navigator.dart';
import '../../../../i18n/strings.g.dart';
import '../../../../models/livetv_channel.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../models/livetv_program.dart';
import '../../../../widgets/app_icon.dart';
import '../../../../widgets/clickable_cursor.dart';
import '../../../../widgets/system_clock.dart';
import '../widgets/channel_logo_badge.dart';
import '../widgets/channel_sort_label.dart';
import '../widgets/epg_grid_view.dart';

/// Full-screen translucent EPG floated directly over the full-screen live video.
///
/// Defaults to crisp translucent dark slate scrims with no GPU blur for smooth
/// 60fps Firestick playback; optional [BackdropFilter] blur is opt-in.
class TransparentEpgOverlay extends StatefulWidget {
  final List<LiveTvChannel> channels;
  final List<LiveTvProgram> Function(LiveTvChannel channel) programsForChannel;
  final bool Function(LiveTvChannel channel) isFavorite;
  final LiveTvChannel? playingChannel;
  final DateTime gridStart;
  final DateTime gridEnd;
  final bool isLoadingPrograms;
  final double opacity;
  final bool enableBlur;
  final LiveTvRowDensity rowDensity;
  final Color accentColor;
  final bool showChannelNumbers;
  final bool showChannelLogos;
  final bool? use24HourClock;
  final LiveTvChannelSortOrder channelSortOrder;
  final ValueChanged<LiveTvChannel> onSelectChannel;
  final ValueChanged<LiveTvChannel> onToggleFavorite;
  final VoidCallback onOpenSideChannelList;
  final VoidCallback onOpenPreviewGuide;
  final VoidCallback onOpenQuickSettings;
  final VoidCallback? onOpenSearch;
  final VoidCallback? onCycleChannelSort;
  final VoidCallback? onEnterPip;
  final bool Function(LiveTvChannel channel, LiveTvProgram program)? hasReminder;
  final void Function(LiveTvChannel channel, LiveTvProgram program)? onProgramOptions;
  final VoidCallback? onClose;
  final VoidCallback onExitLiveTv;
  final ValueChanged<int> onShiftTimeHours;
  final VoidCallback onJumpToNow;

  const TransparentEpgOverlay({
    super.key,
    required this.channels,
    required this.programsForChannel,
    required this.isFavorite,
    required this.playingChannel,
    required this.gridStart,
    required this.gridEnd,
    required this.isLoadingPrograms,
    required this.opacity,
    required this.enableBlur,
    this.rowDensity = LiveTvRowDensity.normal,
    this.accentColor = LiveTvGuidePalette.accent,
    this.showChannelNumbers = true,
    this.showChannelLogos = true,
    this.use24HourClock,
    this.channelSortOrder = LiveTvChannelSortOrder.custom,
    required this.onSelectChannel,
    required this.onToggleFavorite,
    required this.onOpenSideChannelList,
    required this.onOpenPreviewGuide,
    required this.onOpenQuickSettings,
    this.onOpenSearch,
    this.onCycleChannelSort,
    this.onEnterPip,
    this.hasReminder,
    this.onProgramOptions,
    this.onClose,
    required this.onExitLiveTv,
    required this.onShiftTimeHours,
    required this.onJumpToNow,
  });

  @override
  State<TransparentEpgOverlay> createState() => _TransparentEpgOverlayState();
}

class _TransparentEpgOverlayState extends State<TransparentEpgOverlay> {
  final FocusNode _toolbarFocusNode = FocusNode(debugLabel: 'transparent_epg_toolbar');
  final FocusNode _gridFocusNode = FocusNode(debugLabel: 'transparent_epg_grid');
  int _focusedToolbarIndex = 0;
  LiveTvChannel? _focusedChannel;
  LiveTvProgram? _focusedProgram;

  @override
  void initState() {
    super.initState();
    _focusedChannel = widget.playingChannel ?? widget.channels.firstOrNull;
    _scheduleGridFocusIfEligible();
  }

  bool _canRequestGridFocus() {
    if (!mounted || widget.channels.isEmpty || _toolbarFocusNode.hasFocus) return false;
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
  void didUpdateWidget(covariant TransparentEpgOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.channels.isEmpty && widget.channels.isNotEmpty) {
      _focusedChannel ??= widget.playingChannel ?? widget.channels.firstOrNull;
      if (!_toolbarFocusNode.hasFocus) {
        _scheduleGridFocusIfEligible();
      }
    }
  }

  @override
  void dispose() {
    _toolbarFocusNode.dispose();
    _gridFocusNode.dispose();
    super.dispose();
  }

  List<_TransparentToolbarAction> _toolbarActions() {
    return [
      if (widget.onOpenSearch != null) _TransparentToolbarAction(id: 'search', onActivate: widget.onOpenSearch!),
      if (widget.onCycleChannelSort != null)
        _TransparentToolbarAction(id: 'sort', onActivate: widget.onCycleChannelSort!),
      if (widget.onEnterPip != null) _TransparentToolbarAction(id: 'pip', onActivate: widget.onEnterPip!),
      _TransparentToolbarAction(id: 'preview_guide', onActivate: widget.onOpenPreviewGuide),
      _TransparentToolbarAction(id: 'quick_settings', onActivate: widget.onOpenQuickSettings),
      if (widget.onClose != null) _TransparentToolbarAction(id: 'close', onActivate: widget.onClose!),
      _TransparentToolbarAction(id: 'exit', onActivate: widget.onExitLiveTv),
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

  @override
  Widget build(BuildContext context) {
    final activeChannel = _focusedChannel ?? widget.playingChannel;
    final activeProgram = _focusedProgram;
    final timeRange = formatProgramTimeRange(activeProgram);
    final isCompact = MediaQuery.sizeOf(context).width < 760;

    final actions = _toolbarActions();
    final toolbarFocused = _toolbarFocusNode.hasFocus;
    final focusedId = toolbarFocused && actions.isNotEmpty
        ? actions[_focusedToolbarIndex.clamp(0, actions.length - 1)].id
        : null;

    final actionButtons = Focus(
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
          if (widget.onOpenSearch != null)
            _HeaderActionButton(
              icon: Symbols.search_rounded,
              tooltip: t.liveTvGuide.searchGuide,
              focused: focusedId == 'search',
              focusColor: widget.accentColor,
              onTap: widget.onOpenSearch!,
            ),
          if (widget.onCycleChannelSort != null)
            _HeaderActionButton(
              icon: Symbols.sort_rounded,
              tooltip: t.liveTvGuide.sortTooltip(order: liveTvChannelSortLabel(widget.channelSortOrder)),
              accentColor: widget.channelSortOrder != LiveTvChannelSortOrder.custom ? widget.accentColor : null,
              focused: focusedId == 'sort',
              focusColor: widget.accentColor,
              onTap: widget.onCycleChannelSort!,
            ),
          if (widget.onEnterPip != null)
            _HeaderActionButton(
              icon: Symbols.picture_in_picture_alt_rounded,
              tooltip: t.liveTvGuide.pictureInPicture,
              focused: focusedId == 'pip',
              focusColor: widget.accentColor,
              onTap: widget.onEnterPip!,
            ),
          _HeaderActionButton(
            icon: Symbols.featured_video_rounded,
            tooltip: t.liveTvGuide.previewGuide,
            focused: focusedId == 'preview_guide',
            focusColor: widget.accentColor,
            onTap: widget.onOpenPreviewGuide,
          ),
          _HeaderActionButton(
            icon: Symbols.tune_rounded,
            tooltip: t.liveTvGuide.quickSettings,
            focused: focusedId == 'quick_settings',
            focusColor: widget.accentColor,
            onTap: widget.onOpenQuickSettings,
          ),
          if (widget.onClose != null)
            Tooltip(
              message: t.common.close,
              child: ClickableCursor(
                child: GestureDetector(
                  onTap: widget.onClose,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: focusedId == 'close' ? LiveTvGuidePalette.cellFocused : const Color(0x28FFFFFF),
                      borderRadius: const BorderRadius.all(Radius.circular(8)),
                      border: focusedId == 'close'
                          ? Border.fromBorderSide(BorderSide(color: widget.accentColor, width: 2))
                          : null,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const AppIcon(Symbols.close_rounded, size: 16, color: LiveTvGuidePalette.textPrimary),
                        const SizedBox(width: 6),
                        Text(
                          t.common.close,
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
            ),
          ClickableCursor(
            child: GestureDetector(
              onTap: widget.onExitLiveTv,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: focusedId == 'exit' ? LiveTvGuidePalette.cellFocused : const Color(0x28FFFFFF),
                  borderRadius: const BorderRadius.all(Radius.circular(8)),
                  border: focusedId == 'exit'
                      ? Border.fromBorderSide(BorderSide(color: widget.accentColor, width: 2))
                      : null,
                ),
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
          const SystemClock(
            style: TextStyle(color: LiveTvGuidePalette.textPrimary, fontSize: 14, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );

    final synopsisRow = Row(
      children: [
        if (activeChannel != null) ...[
          ChannelLogoBadge(channel: activeChannel, width: isCompact ? 36 : 44, height: isCompact ? 26 : 30),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      activeProgram?.displayTitle ?? activeChannel?.displayName ?? t.liveTv.guide,
                      style: TextStyle(
                        color: LiveTvGuidePalette.textPrimary,
                        fontSize: isCompact ? 14 : 16,
                        fontWeight: FontWeight.w800,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (timeRange.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Text(
                      timeRange,
                      style: TextStyle(color: widget.accentColor, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 3),
              Text(
                activeProgram?.summary?.trim().isNotEmpty == true
                    ? activeProgram!.summary!.trim()
                    : t.liveTvGuide.overlayHint,
                style: const TextStyle(color: LiveTvGuidePalette.textSecondary, fontSize: 12),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        if (!isCompact) ...[const SizedBox(width: 12), actionButtons],
      ],
    );

    Widget content = Container(
      color: LiveTvGuidePalette.scrim(widget.opacity),
      child: SafeArea(
        child: Column(
          children: [
            // Compact Top Synopsis Bar (stacks actions on narrow/mobile screens)
            Container(
              padding: EdgeInsets.fromLTRB(isCompact ? 12 : 18, 10, isCompact ? 12 : 18, 10),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: LiveTvGuidePalette.borderSubtle)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  synopsisRow,
                  if (isCompact) ...[const SizedBox(height: 8), actionButtons],
                ],
              ),
            ),

            // Translucent EPG Grid
            Expanded(
              child: EpgGridView(
                focusNode: _gridFocusNode,
                channels: widget.channels,
                programsForChannel: widget.programsForChannel,
                isFavorite: widget.isFavorite,
                playingChannel: widget.playingChannel,
                gridStart: widget.gridStart,
                gridEnd: widget.gridEnd,
                isLoadingPrograms: widget.isLoadingPrograms,
                transparentCells: true,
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
                },
                onNavigateLeftEdge: widget.onOpenSideChannelList,
                onNavigateTopEdge: _focusToolbar,
                onShiftTimeHours: widget.onShiftTimeHours,
                onJumpToNow: widget.onJumpToNow,
              ),
            ),
          ],
        ),
      ),
    );

    if (widget.enableBlur) {
      content = ClipRect(
        child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10), child: content),
      );
    }

    return content;
  }
}

class _TransparentToolbarAction {
  final String id;
  final VoidCallback onActivate;

  const _TransparentToolbarAction({required this.id, required this.onActivate});
}

class _HeaderActionButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color? accentColor;
  final bool focused;
  final Color focusColor;
  final VoidCallback onTap;

  const _HeaderActionButton({
    required this.icon,
    required this.tooltip,
    this.accentColor,
    this.focused = false,
    this.focusColor = LiveTvGuidePalette.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: ClickableCursor(
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: focused ? LiveTvGuidePalette.cellFocused : const Color(0x28FFFFFF),
              borderRadius: const BorderRadius.all(Radius.circular(8)),
              border: focused
                  ? Border.fromBorderSide(BorderSide(color: focusColor, width: 2))
                  : accentColor != null
                  ? Border.fromBorderSide(BorderSide(color: accentColor!))
                  : null,
            ),
            alignment: Alignment.center,
            child: AppIcon(icon, size: 18, color: accentColor ?? LiveTvGuidePalette.textPrimary),
          ),
        ),
      ),
    );
  }
}
