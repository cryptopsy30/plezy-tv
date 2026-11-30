import 'dart:math' as math;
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
import '../widgets/channel_logo_badge.dart';

/// Translucent left-edge channel switcher over live video.
///
/// Pressing Left inside the channel list expands the Groups rail beside it;
/// pressing Right or Back closes cleanly back to full-screen playback.
class SideChannelDrawer extends StatefulWidget {
  final List<LiveTvGuideGroup> groups;
  final String selectedGroupId;
  final List<LiveTvChannel> channels;
  final LiveTvChannel? playingChannel;
  final LiveTvProgram? Function(LiveTvChannel channel) currentProgramFor;
  final bool Function(LiveTvChannel channel) isFavorite;
  final double opacity;
  final bool enableBlur;
  final Color accentColor;
  final bool showChannelNumbers;
  final bool showChannelLogos;
  final ValueChanged<String> onSelectGroup;
  final ValueChanged<LiveTvChannel> onSelectChannel;
  final VoidCallback onClose;

  const SideChannelDrawer({
    super.key,
    required this.groups,
    required this.selectedGroupId,
    required this.channels,
    required this.playingChannel,
    required this.currentProgramFor,
    required this.isFavorite,
    required this.opacity,
    required this.enableBlur,
    this.accentColor = LiveTvGuidePalette.accent,
    this.showChannelNumbers = true,
    this.showChannelLogos = true,
    required this.onSelectGroup,
    required this.onSelectChannel,
    required this.onClose,
  });

  @override
  State<SideChannelDrawer> createState() => _SideChannelDrawerState();
}

class _SideChannelDrawerState extends State<SideChannelDrawer> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'side_channel_drawer');
  final ScrollController _channelScroll = ScrollController();

  bool _showingGroups = false;
  int _focusedGroupIndex = 0;
  int _focusedChannelIndex = 0;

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
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _channelScroll.dispose();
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
  }

  void _scrollChannelIntoView(int index) {
    if (!_channelScroll.hasClients) return;
    const itemHeight = 64.0;
    final top = index * itemHeight;
    final bottom = top + itemHeight;
    final offset = _channelScroll.offset;
    final viewport = _channelScroll.position.viewportDimension;
    if (top < offset) {
      _channelScroll.jumpTo(top.clamp(0.0, _channelScroll.position.maxScrollExtent));
    } else if (bottom > offset + viewport) {
      _channelScroll.jumpTo((bottom - viewport).clamp(0.0, _channelScroll.position.maxScrollExtent));
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;

    if (key.isBackKey && event is KeyDownEvent) {
      if (_showingGroups) {
        setState(() => _showingGroups = false);
      } else {
        widget.onClose();
      }
      return KeyEventResult.handled;
    }

    if (_showingGroups) {
      if (key == LogicalKeyboardKey.arrowDown && _focusedGroupIndex < widget.groups.length - 1) {
        setState(() => _focusedGroupIndex++);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp && _focusedGroupIndex > 0) {
        setState(() => _focusedGroupIndex--);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        setState(() => _showingGroups = false);
        return KeyEventResult.handled;
      }
      if (key.isSelectKey && event is KeyDownEvent && widget.groups.isNotEmpty) {
        widget.onSelectGroup(widget.groups[_focusedGroupIndex].id);
        setState(() {
          _showingGroups = false;
          _focusedChannelIndex = 0;
        });
        return KeyEventResult.handled;
      }
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowDown && _focusedChannelIndex < widget.channels.length - 1) {
      setState(() => _focusedChannelIndex++);
      _scrollChannelIntoView(_focusedChannelIndex);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && _focusedChannelIndex > 0) {
      setState(() => _focusedChannelIndex--);
      _scrollChannelIntoView(_focusedChannelIndex);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      setState(() => _showingGroups = true);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      widget.onClose();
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
    final groupsWidth = _showingGroups ? math.min(185.0, maxTotalWidth * 0.44) : 0.0;
    final availableChannelsWidth = math.max(160.0, maxTotalWidth - groupsWidth);
    final channelsWidth = math.min((screenWidth * 0.34).clamp(240.0, 400.0), availableChannelsWidth);
    final selectedGroup = widget.groups.where((g) => g.id == widget.selectedGroupId).firstOrNull;

    Widget panel = Container(
      width: groupsWidth + channelsWidth,
      height: double.infinity,
      decoration: BoxDecoration(
        color: LiveTvGuidePalette.scrim(widget.opacity),
        border: const Border(right: BorderSide(color: LiveTvGuidePalette.borderSubtle)),
      ),
      child: Row(
        children: [
          if (_showingGroups)
            Container(
              width: groupsWidth,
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
                        style: const TextStyle(
                          color: LiveTvGuidePalette.accent,
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    Expanded(
                      child: ListView.builder(
                        itemCount: widget.groups.length,
                        itemBuilder: (context, index) {
                          final group = widget.groups[index];
                          final focused = index == _focusedGroupIndex;
                          final active = group.id == widget.selectedGroupId;
                          return GestureDetector(
                            onTap: () {
                              widget.onSelectGroup(group.id);
                              setState(() {
                                _focusedGroupIndex = index;
                                _showingGroups = false;
                                _focusedChannelIndex = 0;
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              decoration: BoxDecoration(
                                color: focused ? LiveTvGuidePalette.cellFocused : Colors.transparent,
                                border: Border(
                                  left: BorderSide(
                                    color: active ? LiveTvGuidePalette.accent : Colors.transparent,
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
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: SafeArea(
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
                    child: Row(
                      children: [
                        GestureDetector(
                          onTap: () => setState(() => _showingGroups = !_showingGroups),
                          child: const AppIcon(Symbols.menu_rounded, size: 20, color: LiveTvGuidePalette.accent),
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
                      ],
                    ),
                  ),
                  Expanded(
                    child: widget.channels.isEmpty
                        ? Center(
                            child: Text(
                              t.liveTv.noChannels,
                              style: const TextStyle(color: LiveTvGuidePalette.textSecondary),
                            ),
                          )
                        : ListView.builder(
                            controller: _channelScroll,
                            itemExtent: 64,
                            itemCount: widget.channels.length,
                            itemBuilder: (context, index) => _buildChannelRow(widget.channels[index], index),
                          ),
                  ),
                ],
              ),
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

  Widget _buildChannelRow(LiveTvChannel channel, int index) {
    final focused = !_showingGroups && index == _focusedChannelIndex;
    final playing =
        widget.playingChannel != null &&
        liveTvChannelScopeKey(widget.playingChannel!) == liveTvChannelScopeKey(channel);
    final program = widget.currentProgramFor(channel);
    final progress = programProgress(program);

    return GestureDetector(
      onTap: () => widget.onSelectChannel(channel),
      child: Container(
        height: 64,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: focused
              ? LiveTvGuidePalette.cellFocused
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
                        color: LiveTvGuidePalette.accent,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
