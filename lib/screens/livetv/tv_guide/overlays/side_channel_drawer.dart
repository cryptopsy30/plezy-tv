import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../../focus/dpad_navigator.dart';
import '../../../../i18n/strings.g.dart';
import '../../../../models/livetv_channel.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../models/livetv_program.dart';
import '../../../../widgets/app_icon.dart';
import '../../../../widgets/clickable_cursor.dart';
import '../widgets/channel_logo_badge.dart';
import '../widgets/channel_sort_label.dart';

enum _SideDrawerPane { groups, channels, schedule }

/// Translucent left-edge channel switcher & vertical program schedule over live video.
///
/// On wide viewports (`>= 640dp`, TV / Firestick / Desktop / Tablet), shows a
/// two-column layout: `[Channels] | [Vertical Schedule for focused channel]`.
/// Pressing Left inside Channels expands the Groups rail; pressing Right moves
/// focus into the focused channel's vertical program schedule (and Right again
/// closes back to full-screen). On narrow portrait phones (`< 640dp`), shows
/// one column at a time with a header button to toggle the vertical schedule.
class SideChannelDrawer extends StatefulWidget {
  final List<LiveTvGuideGroup> groups;
  final String selectedGroupId;
  final List<LiveTvChannel> channels;
  final LiveTvChannel? playingChannel;
  final LiveTvProgram? Function(LiveTvChannel channel) currentProgramFor;
  final List<LiveTvProgram> Function(LiveTvChannel channel)? programsForChannel;
  final bool Function(LiveTvChannel channel) isFavorite;
  final bool Function(LiveTvChannel channel, LiveTvProgram program)? hasReminder;
  final double opacity;
  final bool enableBlur;
  final Color accentColor;
  final bool showChannelNumbers;
  final bool showChannelLogos;
  final bool? use24HourClock;
  final LiveTvChannelSortOrder channelSortOrder;
  final ValueChanged<String> onSelectGroup;
  final ValueChanged<LiveTvChannel> onSelectChannel;
  final VoidCallback? onCycleChannelSort;
  final void Function(LiveTvChannel channel, LiveTvProgram program)? onProgramOptions;
  final VoidCallback onClose;

  const SideChannelDrawer({
    super.key,
    required this.groups,
    required this.selectedGroupId,
    required this.channels,
    required this.playingChannel,
    required this.currentProgramFor,
    this.programsForChannel,
    required this.isFavorite,
    this.hasReminder,
    required this.opacity,
    required this.enableBlur,
    this.accentColor = LiveTvGuidePalette.accent,
    this.showChannelNumbers = true,
    this.showChannelLogos = true,
    this.use24HourClock,
    this.channelSortOrder = LiveTvChannelSortOrder.custom,
    required this.onSelectGroup,
    required this.onSelectChannel,
    this.onCycleChannelSort,
    this.onProgramOptions,
    required this.onClose,
  });

  @override
  State<SideChannelDrawer> createState() => _SideChannelDrawerState();
}

class _SideChannelDrawerState extends State<SideChannelDrawer> {
  static const double _channelRowHeight = 64.0;
  static const double _scheduleRowHeight = 76.0;
  static const double _twoColumnBreakpoint = 640.0;

  final FocusNode _focusNode = FocusNode(debugLabel: 'side_channel_drawer');
  final ScrollController _channelScroll = ScrollController();
  final ScrollController _scheduleScroll = ScrollController();

  _SideDrawerPane _activePane = _SideDrawerPane.channels;
  bool _compactShowingSchedule = false;
  int _focusedGroupIndex = 0;
  int _focusedChannelIndex = 0;
  int _focusedProgramIndex = 0;

  bool get _hasScheduleSupport => widget.programsForChannel != null;
  bool get _showingGroups => _activePane == _SideDrawerPane.groups;

  LiveTvChannel? get _focusedChannel =>
      widget.channels.isEmpty ? null : widget.channels[_focusedChannelIndex.clamp(0, widget.channels.length - 1)];

  List<LiveTvProgram> _scheduleFor(LiveTvChannel? channel, {DateTime? now}) {
    if (channel == null || widget.programsForChannel == null) return const [];
    final raw = widget.programsForChannel!(channel);
    if (raw.isEmpty) return const [];
    final nowEpoch = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    // Keep currently airing and upcoming programs (Plex + Threadfin do not
    // provide retroactive catch-up playback for ended broadcasts).
    final upcoming = raw.where((p) => p.endsAt == null || p.endsAt! > nowEpoch).toList(growable: false);
    final list = upcoming.isNotEmpty ? upcoming : raw;
    return List<LiveTvProgram>.of(list)..sort((a, b) => (a.beginsAt ?? 0).compareTo(b.beginsAt ?? 0));
  }

  @override
  void initState() {
    super.initState();
    _syncSelection();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void didUpdateWidget(covariant SideChannelDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.channels.isNotEmpty && _focusedChannelIndex >= widget.channels.length) {
      _focusedChannelIndex = widget.channels.length - 1;
    }
    final programs = _scheduleFor(_focusedChannel);
    if (programs.isNotEmpty && _focusedProgramIndex >= programs.length) {
      _focusedProgramIndex = programs.length - 1;
    } else if (programs.isEmpty) {
      _focusedProgramIndex = 0;
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _channelScroll.dispose();
    _scheduleScroll.dispose();
    super.dispose();
  }

  void _syncSelection() {
    final groupIdx = widget.groups.indexWhere((g) => g.id == widget.selectedGroupId);
    if (groupIdx >= 0) _focusedGroupIndex = groupIdx;
    final playing = widget.playingChannel;
    if (playing != null) {
      final playingKey = liveTvChannelScopeKey(playing);
      final idx = widget.channels.indexWhere((c) => liveTvChannelScopeKey(c) == playingKey);
      if (idx >= 0) _focusedChannelIndex = idx;
    }
    _resetScheduleFocus();
  }

  void _resetScheduleFocus() {
    _focusedProgramIndex = 0;
    if (_scheduleScroll.hasClients) {
      _scheduleScroll.jumpTo(0);
    }
  }

  void _scrollIntoView(ScrollController controller, int index, double itemHeight) {
    if (!controller.hasClients) return;
    final top = index * itemHeight;
    final bottom = top + itemHeight;
    final offset = controller.offset;
    final viewport = controller.position.viewportDimension;
    if (top < offset) {
      controller.jumpTo(top.clamp(0.0, controller.position.maxScrollExtent));
    } else if (bottom > offset + viewport) {
      controller.jumpTo((bottom - viewport).clamp(0.0, controller.position.maxScrollExtent));
    }
  }

  void _activateProgram(LiveTvChannel channel, LiveTvProgram program) {
    final nowEpoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final isFuture = program.beginsAt != null && program.beginsAt! > nowEpoch;
    if (isFuture && widget.onProgramOptions != null) {
      widget.onProgramOptions!(channel, program);
      return;
    }
    widget.onSelectChannel(channel);
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;

    if (key.isBackKey && event is KeyDownEvent) {
      if (_activePane == _SideDrawerPane.groups || _activePane == _SideDrawerPane.schedule) {
        setState(() {
          _activePane = _SideDrawerPane.channels;
          _compactShowingSchedule = false;
        });
      } else {
        widget.onClose();
      }
      return KeyEventResult.handled;
    }

    if (_activePane == _SideDrawerPane.groups) {
      if (key == LogicalKeyboardKey.arrowDown && _focusedGroupIndex < widget.groups.length - 1) {
        setState(() => _focusedGroupIndex++);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp && _focusedGroupIndex > 0) {
        setState(() => _focusedGroupIndex--);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        setState(() => _activePane = _SideDrawerPane.channels);
        return KeyEventResult.handled;
      }
      if (key.isSelectKey && event is KeyDownEvent && widget.groups.isNotEmpty) {
        widget.onSelectGroup(widget.groups[_focusedGroupIndex].id);
        setState(() {
          _activePane = _SideDrawerPane.channels;
          _focusedChannelIndex = 0;
          _resetScheduleFocus();
        });
        return KeyEventResult.handled;
      }
      return KeyEventResult.handled;
    }

    if (_activePane == _SideDrawerPane.schedule) {
      final channel = _focusedChannel;
      final programs = _scheduleFor(channel);
      if (key == LogicalKeyboardKey.arrowDown && _focusedProgramIndex < programs.length - 1) {
        setState(() => _focusedProgramIndex++);
        _scrollIntoView(_scheduleScroll, _focusedProgramIndex, _scheduleRowHeight);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp && _focusedProgramIndex > 0) {
        setState(() => _focusedProgramIndex--);
        _scrollIntoView(_scheduleScroll, _focusedProgramIndex, _scheduleRowHeight);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft) {
        setState(() {
          _activePane = _SideDrawerPane.channels;
          _compactShowingSchedule = false;
        });
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        widget.onClose();
        return KeyEventResult.handled;
      }
      if (key.isSelectKey && event is KeyDownEvent && channel != null && programs.isNotEmpty) {
        _activateProgram(channel, programs[_focusedProgramIndex.clamp(0, programs.length - 1)]);
        return KeyEventResult.handled;
      }
      return KeyEventResult.handled;
    }

    // Active pane: Channels
    if (key == LogicalKeyboardKey.arrowDown && _focusedChannelIndex < widget.channels.length - 1) {
      setState(() {
        _focusedChannelIndex++;
        _resetScheduleFocus();
      });
      _scrollIntoView(_channelScroll, _focusedChannelIndex, _channelRowHeight);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && _focusedChannelIndex > 0) {
      setState(() {
        _focusedChannelIndex--;
        _resetScheduleFocus();
      });
      _scrollIntoView(_channelScroll, _focusedChannelIndex, _channelRowHeight);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      setState(() => _activePane = _SideDrawerPane.groups);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      final programs = _scheduleFor(_focusedChannel);
      if (_hasScheduleSupport && programs.isNotEmpty) {
        setState(() {
          _activePane = _SideDrawerPane.schedule;
          _compactShowingSchedule = true;
          _focusedProgramIndex = _focusedProgramIndex.clamp(0, programs.length - 1);
        });
      } else {
        widget.onClose();
      }
      return KeyEventResult.handled;
    }
    if (key.isSelectKey && event is KeyDownEvent && widget.channels.isNotEmpty) {
      widget.onSelectChannel(widget.channels[_focusedChannelIndex]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final maxTotalWidth = screenWidth * 0.92;
    final isWide = screenWidth >= _twoColumnBreakpoint;
    final showScheduleColumn = _hasScheduleSupport && (isWide || _compactShowingSchedule);
    final showChannelsColumn = isWide || !_compactShowingSchedule;

    final groupsWidth = _showingGroups ? math.min(185.0, maxTotalWidth * 0.34) : 0.0;
    final remaining = math.max(160.0, maxTotalWidth - groupsWidth);

    double channelsWidth = 0.0;
    double scheduleWidth = 0.0;
    if (showChannelsColumn && showScheduleColumn) {
      // Wide two-column mode: Channels beside the focused channel's vertical schedule.
      final targetChannels = (screenWidth * 0.28).clamp(230.0, 340.0);
      final targetSchedule = (screenWidth * 0.30).clamp(240.0, 370.0);
      final combined = targetChannels + targetSchedule;
      if (combined <= remaining) {
        channelsWidth = targetChannels;
        scheduleWidth = targetSchedule;
      } else {
        channelsWidth = remaining * 0.48;
        scheduleWidth = remaining - channelsWidth;
      }
    } else if (showChannelsColumn) {
      channelsWidth = math.min((screenWidth * 0.34).clamp(240.0, 400.0), remaining);
    } else if (showScheduleColumn) {
      scheduleWidth = math.min((screenWidth * 0.88).clamp(240.0, 420.0), remaining);
    }

    final selectedGroup = widget.groups.where((g) => g.id == widget.selectedGroupId).firstOrNull;
    final focusedChannel = _focusedChannel;
    final now = DateTime.now();
    final schedulePrograms = showScheduleColumn ? _scheduleFor(focusedChannel, now: now) : const <LiveTvProgram>[];
    final use24h = widget.use24HourClock ?? MediaQuery.alwaysUse24HourFormatOf(context);
    final timeFmt = use24h ? DateFormat.Hm() : DateFormat.jm();

    Widget panel = Container(
      width: groupsWidth + channelsWidth + scheduleWidth,
      height: double.infinity,
      decoration: BoxDecoration(
        color: LiveTvGuidePalette.scrim(widget.opacity),
        border: const Border(right: BorderSide(color: LiveTvGuidePalette.borderSubtle)),
      ),
      child: Row(
        children: [
          if (_showingGroups) _buildGroupsColumn(groupsWidth),
          if (showChannelsColumn && showScheduleColumn)
            SizedBox(
              width: channelsWidth,
              child: _buildChannelsColumn(
                selectedGroup: selectedGroup,
                showCompactScheduleButton: !isWide && _hasScheduleSupport,
              ),
            )
          else if (showChannelsColumn)
            Expanded(
              child: _buildChannelsColumn(
                selectedGroup: selectedGroup,
                showCompactScheduleButton: !isWide && _hasScheduleSupport,
              ),
            ),
          if (showScheduleColumn)
            Expanded(
              child: _buildScheduleColumn(
                channel: focusedChannel,
                programs: schedulePrograms,
                timeFmt: timeFmt,
                now: now,
                showBackToChannels: !isWide,
              ),
            ),
        ],
      ),
    );

    if (widget.enableBlur) {
      panel = ClipRect(
        child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12), child: panel),
      );
    }

    return Focus(
      focusNode: _focusNode,
      onKeyEvent: _handleKeyEvent,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: widget.onClose,
              child: const SizedBox.expand(),
            ),
          ),
          Align(alignment: Alignment.centerLeft, child: panel),
        ],
      ),
    );
  }

  Widget _buildGroupsColumn(double width) {
    return Container(
      width: width,
      decoration: const BoxDecoration(
        color: Color(0x88000000),
        border: Border(right: BorderSide(color: LiveTvGuidePalette.borderSubtle)),
      ),
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 12, 10),
              child: Text(
                t.liveTvGuide.groups,
                style: const TextStyle(color: LiveTvGuidePalette.accent, fontSize: 13, fontWeight: FontWeight.w800),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: widget.groups.length,
                itemBuilder: (context, index) {
                  final group = widget.groups[index];
                  final focused = index == _focusedGroupIndex;
                  final active = group.id == widget.selectedGroupId;
                  return ClickableCursor(
                    child: GestureDetector(
                      onTap: () {
                        widget.onSelectGroup(group.id);
                        setState(() {
                          _focusedGroupIndex = index;
                          _activePane = _SideDrawerPane.channels;
                          _focusedChannelIndex = 0;
                          _resetScheduleFocus();
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: focused ? LiveTvGuidePalette.cellFocused : Colors.transparent,
                          border: Border(
                            left: BorderSide(color: active ? LiveTvGuidePalette.accent : Colors.transparent, width: 3),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                group.label,
                                style: TextStyle(
                                  color: focused || active
                                      ? LiveTvGuidePalette.textPrimary
                                      : LiveTvGuidePalette.textSecondary,
                                  fontSize: 13,
                                  fontWeight: focused || active ? FontWeight.w700 : FontWeight.w500,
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
          ],
        ),
      ),
    );
  }

  Widget _buildChannelsColumn({required LiveTvGuideGroup? selectedGroup, required bool showCompactScheduleButton}) {
    final isNonDefaultSort = widget.channelSortOrder != LiveTvChannelSortOrder.custom;
    final sortTooltip = t.liveTvGuide.sortTooltip(order: liveTvChannelSortLabel(widget.channelSortOrder));
    return SafeArea(
      left: !_showingGroups,
      right: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: LiveTvGuidePalette.borderSubtle)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    ClickableCursor(
                      child: GestureDetector(
                        onTap: () => setState(() {
                          _activePane = _showingGroups ? _SideDrawerPane.channels : _SideDrawerPane.groups;
                        }),
                        child: const AppIcon(Symbols.menu_rounded, size: 20, color: LiveTvGuidePalette.accent),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        selectedGroup?.label ?? t.liveTvGuide.allChannels,
                        style: const TextStyle(
                          color: LiveTvGuidePalette.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      '${widget.channels.length}',
                      style: const TextStyle(
                        color: LiveTvGuidePalette.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (widget.onCycleChannelSort != null) ...[
                      const SizedBox(width: 8),
                      Tooltip(
                        message: sortTooltip,
                        child: ClickableCursor(
                          child: GestureDetector(
                            onTap: widget.onCycleChannelSort,
                            child: AppIcon(
                              Symbols.sort_rounded,
                              size: 19,
                              color: isNonDefaultSort ? widget.accentColor : LiveTvGuidePalette.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (showCompactScheduleButton && _focusedChannel != null) ...[
                      const SizedBox(width: 8),
                      Tooltip(
                        message: t.liveTv.guide,
                        child: ClickableCursor(
                          child: GestureDetector(
                            onTap: () => setState(() {
                              _compactShowingSchedule = true;
                              _activePane = _SideDrawerPane.schedule;
                            }),
                            child: const AppIcon(
                              Symbols.view_agenda_rounded,
                              size: 19,
                              color: LiveTvGuidePalette.accent,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (isNonDefaultSort) ...[
                  const SizedBox(height: 4),
                  Text(
                    sortTooltip,
                    style: TextStyle(color: widget.accentColor, fontSize: 11, fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: widget.channels.isEmpty
                ? Center(
                    child: Text(t.liveTv.noChannels, style: const TextStyle(color: LiveTvGuidePalette.textSecondary)),
                  )
                : ListView.builder(
                    controller: _channelScroll,
                    itemExtent: _channelRowHeight,
                    itemCount: widget.channels.length,
                    itemBuilder: (context, index) => _buildChannelRow(widget.channels[index], index),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildChannelRow(LiveTvChannel channel, int index) {
    final isSelectedChannel = index == _focusedChannelIndex;
    final focused = _activePane == _SideDrawerPane.channels && isSelectedChannel;
    final playing =
        widget.playingChannel != null &&
        liveTvChannelScopeKey(widget.playingChannel!) == liveTvChannelScopeKey(channel);
    final program = widget.currentProgramFor(channel);
    final progress = programProgress(program);

    return MouseRegion(
      onEnter: (_) {
        if (_focusedChannelIndex != index) {
          setState(() {
            _focusedChannelIndex = index;
            _resetScheduleFocus();
          });
        }
      },
      child: ClickableCursor(
        child: GestureDetector(
          onTap: () => widget.onSelectChannel(channel),
          child: Container(
            height: _channelRowHeight,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: focused
                  ? LiveTvGuidePalette.cellFocused
                  : isSelectedChannel && _activePane == _SideDrawerPane.schedule
                  ? const Color(0x36FFFFFF)
                  : playing
                  ? const Color(0x28FFFFFF)
                  : Colors.transparent,
              border: focused
                  ? Border.fromBorderSide(BorderSide(color: widget.accentColor, width: 1.5))
                  : const Border(bottom: BorderSide(color: Color(0x18FFFFFF))),
            ),
            child: Row(
              children: [
                if (widget.showChannelNumbers && channel.number != null && channel.number!.isNotEmpty)
                  SizedBox(
                    width: 38,
                    child: Text(
                      channel.number!,
                      style: TextStyle(
                        color: focused || playing ? widget.accentColor : LiveTvGuidePalette.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                if (widget.showChannelLogos) ...[
                  ChannelLogoBadge(channel: channel, width: 36, height: 26),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              channel.displayName,
                              style: const TextStyle(
                                color: LiveTvGuidePalette.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (widget.isFavorite(channel))
                            const AppIcon(Symbols.star_rounded, size: 13, color: Color(0xFFFACC15)),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        program?.displayTitle ?? t.liveTv.noPrograms,
                        style: const TextStyle(color: LiveTvGuidePalette.textSecondary, fontSize: 11),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (progress != null) ...[
                        const SizedBox(height: 4),
                        ClipRRect(
                          borderRadius: const BorderRadius.all(Radius.circular(2)),
                          child: LinearProgressIndicator(
                            value: progress,
                            minHeight: 2.5,
                            backgroundColor: const Color(0x33FFFFFF),
                            color: widget.accentColor,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildScheduleColumn({
    required LiveTvChannel? channel,
    required List<LiveTvProgram> programs,
    required DateFormat timeFmt,
    required DateTime now,
    required bool showBackToChannels,
  }) {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0x55000000),
        border: Border(left: BorderSide(color: LiveTvGuidePalette.borderSubtle)),
      ),
      child: SafeArea(
        left: showBackToChannels,
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(12, 14, 14, 12),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: LiveTvGuidePalette.borderSubtle)),
              ),
              child: Row(
                children: [
                  if (showBackToChannels) ...[
                    ClickableCursor(
                      child: GestureDetector(
                        onTap: () => setState(() {
                          _compactShowingSchedule = false;
                          _activePane = _SideDrawerPane.channels;
                        }),
                        child: const AppIcon(Symbols.arrow_back_rounded, size: 19, color: LiveTvGuidePalette.accent),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  if (channel != null && widget.showChannelLogos) ...[
                    ChannelLogoBadge(channel: channel, width: 28, height: 20),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      channel?.displayName ?? t.liveTv.guide,
                      style: const TextStyle(
                        color: LiveTvGuidePalette.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: channel == null || programs.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          t.liveTv.noPrograms,
                          style: const TextStyle(color: LiveTvGuidePalette.textSecondary, fontSize: 12),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : ListView.builder(
                      controller: _scheduleScroll,
                      itemExtent: _scheduleRowHeight,
                      itemCount: programs.length,
                      itemBuilder: (context, index) => _buildScheduleRow(
                        channel: channel,
                        program: programs[index],
                        index: index,
                        timeFmt: timeFmt,
                        now: now,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScheduleRow({
    required LiveTvChannel channel,
    required LiveTvProgram program,
    required int index,
    required DateFormat timeFmt,
    required DateTime now,
  }) {
    final focused = _activePane == _SideDrawerPane.schedule && index == _focusedProgramIndex;
    final progress = programProgress(program, now: now);
    final isLive = progress != null;
    final isRecording = program.recordingRuleKey != null;
    final isSeriesRule = program.grandparentSubscriptionId?.trim().isNotEmpty ?? false;
    final isReminded = widget.hasReminder?.call(channel, program) ?? false;

    final startTime = program.startTime?.toLocal();
    final endTime = program.endTime?.toLocal();
    final timeRange = startTime != null && endTime != null
        ? '${timeFmt.format(startTime)} – ${timeFmt.format(endTime)}'
        : startTime != null
        ? timeFmt.format(startTime)
        : '';

    final subtitle = (program.summary != null && program.summary!.trim().isNotEmpty)
        ? program.summary!.trim()
        : program.genres.take(2).join(' · ');

    return ClickableCursor(
      child: GestureDetector(
        onTap: () {
          setState(() {
            _activePane = _SideDrawerPane.schedule;
            _focusedProgramIndex = index;
          });
          _activateProgram(channel, program);
        },
        child: Container(
          height: _scheduleRowHeight,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: focused
                ? LiveTvGuidePalette.cellFocused
                : isLive
                ? const Color(0x22FFFFFF)
                : Colors.transparent,
            border: focused
                ? Border.fromBorderSide(BorderSide(color: widget.accentColor, width: 1.5))
                : const Border(bottom: BorderSide(color: Color(0x16FFFFFF))),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (timeRange.isNotEmpty)
                    Expanded(
                      child: Text(
                        timeRange,
                        style: TextStyle(
                          color: isLive || focused ? widget.accentColor : LiveTvGuidePalette.textMuted,
                          fontSize: 11,
                          fontWeight: isLive ? FontWeight.w700 : FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    )
                  else
                    const Spacer(),
                  if (isLive) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: const BoxDecoration(
                        color: LiveTvGuidePalette.liveRed,
                        borderRadius: BorderRadius.all(Radius.circular(3)),
                      ),
                      child: Text(
                        t.liveTv.live.toUpperCase(),
                        style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                  if (isRecording) ...[
                    const SizedBox(width: 5),
                    AppIcon(
                      isSeriesRule ? Symbols.video_library_rounded : Symbols.fiber_manual_record_rounded,
                      size: 12,
                      color: LiveTvGuidePalette.liveRed,
                    ),
                  ],
                  if (isReminded) ...[
                    const SizedBox(width: 5),
                    const AppIcon(Symbols.notifications_active_rounded, size: 12, color: Color(0xFFF59E0B)),
                  ],
                ],
              ),
              const SizedBox(height: 3),
              Text(
                program.displayTitle,
                style: TextStyle(
                  color: focused || isLive ? LiveTvGuidePalette.textPrimary : LiveTvGuidePalette.textSecondary,
                  fontSize: 13,
                  fontWeight: isLive || focused ? FontWeight.w700 : FontWeight.w600,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (progress != null) ...[
                const SizedBox(height: 5),
                ClipRRect(
                  borderRadius: const BorderRadius.all(Radius.circular(2)),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 2.5,
                    backgroundColor: const Color(0x33FFFFFF),
                    color: widget.accentColor,
                  ),
                ),
              ] else if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(color: LiveTvGuidePalette.textMuted, fontSize: 11),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
