import 'dart:ui';

import 'package:flutter/gestures.dart';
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
import '../../../../widgets/video_controls/widgets/volume_control.dart';
import '../widgets/channel_logo_badge.dart';

/// Translucent bottom HUD shown on OK during full-screen playback.
///
/// Displays current channel, airing progress, Up Next preview, horizontal
/// recent channels quick-switch strip, and quick action buttons.
class BottomInfoBar extends StatefulWidget {
  final LiveTvChannel? channel;
  final LiveTvProgram? currentProgram;
  final LiveTvProgram? nextProgram;
  final List<LiveTvChannel> recentChannels;
  final bool isFavorite;
  final bool isMuted;
  final bool hasPreviousChannel;
  final double opacity;
  final bool enableBlur;
  final Color accentColor;
  final VideoVolumeController? volumeController;
  final ValueChanged<LiveTvChannel> onSelectRecent;
  final VoidCallback onPreviousChannel;
  final VoidCallback onToggleFavorite;
  final VoidCallback onOpenTransparentEpg;
  final VoidCallback onOpenPreviewGuide;
  final VoidCallback onOpenSideChannelList;
  final VoidCallback onToggleMute;
  final VoidCallback? onOpenSearch;
  final VoidCallback? onEnterPip;
  final VoidCallback? onCycleAspectMode;
  final VoidCallback onOpenQuickSettings;
  final VoidCallback onExitLiveTv;
  final VoidCallback onClose;

  const BottomInfoBar({
    super.key,
    required this.channel,
    required this.currentProgram,
    required this.nextProgram,
    required this.recentChannels,
    required this.isFavorite,
    required this.isMuted,
    required this.hasPreviousChannel,
    required this.opacity,
    required this.enableBlur,
    this.accentColor = LiveTvGuidePalette.accent,
    this.volumeController,
    required this.onSelectRecent,
    required this.onPreviousChannel,
    required this.onToggleFavorite,
    required this.onOpenTransparentEpg,
    required this.onOpenPreviewGuide,
    required this.onOpenSideChannelList,
    required this.onToggleMute,
    this.onOpenSearch,
    this.onEnterPip,
    this.onCycleAspectMode,
    required this.onOpenQuickSettings,
    required this.onExitLiveTv,
    required this.onClose,
  });

  @override
  State<BottomInfoBar> createState() => _BottomInfoBarState();
}

class _BottomInfoBarState extends State<BottomInfoBar> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'bottom_info_bar');
  // Row 0 = quick action buttons, Row 1 = recent channels strip (when non-empty).
  int _focusedSection = 0;
  int _focusedActionIndex = 0;
  int _focusedRecentIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  bool get _showDesktopVolumeSlider => PlatformDetector.isDesktopOS() && widget.volumeController != null;

  List<_QuickActionItem> _buildActions() => [
    _QuickActionItem(
      icon: Symbols.grid_view_rounded,
      label: t.liveTvGuide.overlayGuide,
      onPressed: widget.onOpenTransparentEpg,
    ),
    _QuickActionItem(
      icon: Symbols.view_list_rounded,
      label: t.liveTvGuide.channelList,
      onPressed: widget.onOpenSideChannelList,
    ),
    _QuickActionItem(
      icon: Symbols.featured_video_rounded,
      label: t.liveTvGuide.previewGuide,
      onPressed: widget.onOpenPreviewGuide,
    ),
    if (widget.hasPreviousChannel)
      _QuickActionItem(
        icon: Symbols.history_rounded,
        label: t.liveTvGuide.previousChannel,
        onPressed: widget.onPreviousChannel,
      ),
    _QuickActionItem(
      icon: Symbols.star_rounded,
      label: t.liveTv.favorites,
      active: widget.isFavorite,
      onPressed: widget.onToggleFavorite,
    ),
    if (!_showDesktopVolumeSlider)
      _QuickActionItem(
        icon: widget.isMuted ? Symbols.volume_off_rounded : Symbols.volume_up_rounded,
        label: widget.isMuted ? t.liveTvGuide.unmute : t.liveTvGuide.mute,
        active: widget.isMuted,
        onPressed: widget.onToggleMute,
      ),
    if (widget.onOpenSearch != null)
      _QuickActionItem(icon: Symbols.search_rounded, label: t.liveTvGuide.searchGuide, onPressed: widget.onOpenSearch!),
    if (widget.onEnterPip != null)
      _QuickActionItem(
        icon: Symbols.picture_in_picture_alt_rounded,
        label: t.liveTvGuide.pictureInPicture,
        onPressed: widget.onEnterPip!,
      ),
    if (widget.onCycleAspectMode != null)
      _QuickActionItem(
        icon: Symbols.aspect_ratio_rounded,
        label: t.liveTvGuide.aspectRatio,
        onPressed: widget.onCycleAspectMode!,
      ),
    _QuickActionItem(
      icon: Symbols.tune_rounded,
      label: t.liveTvGuide.quickSettings,
      onPressed: widget.onOpenQuickSettings,
    ),
    _QuickActionItem(
      icon: Symbols.exit_to_app_rounded,
      label: t.liveTvGuide.exitLiveTv,
      onPressed: widget.onExitLiveTv,
    ),
  ];

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final actions = _buildActions();

    if (key.isBackKey && event is KeyDownEvent) {
      widget.onClose();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowDown) {
      if (_focusedSection == 0 && widget.recentChannels.isNotEmpty) {
        setState(() {
          _focusedSection = 1;
          _focusedRecentIndex = _focusedRecentIndex.clamp(0, widget.recentChannels.length - 1);
        });
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (_focusedSection == 1) {
        setState(() => _focusedSection = 0);
      } else {
        widget.onClose();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      setState(() {
        if (_focusedSection == 0 && _focusedActionIndex > 0) {
          _focusedActionIndex--;
        } else if (_focusedSection == 1 && _focusedRecentIndex > 0) {
          _focusedRecentIndex--;
        }
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      setState(() {
        if (_focusedSection == 0 && _focusedActionIndex < actions.length - 1) {
          _focusedActionIndex++;
        } else if (_focusedSection == 1 && _focusedRecentIndex < widget.recentChannels.length - 1) {
          _focusedRecentIndex++;
        }
      });
      return KeyEventResult.handled;
    }
    if (key.isSelectKey && event is KeyDownEvent) {
      if (_focusedSection == 0 && actions.isNotEmpty) {
        actions[_focusedActionIndex.clamp(0, actions.length - 1)].onPressed();
      } else if (_focusedSection == 1 && widget.recentChannels.isNotEmpty) {
        widget.onSelectRecent(widget.recentChannels[_focusedRecentIndex.clamp(0, widget.recentChannels.length - 1)]);
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final actions = _buildActions();
    final channel = widget.channel;
    final progress = programProgress(widget.currentProgram);
    final timeRange = formatProgramTimeRange(widget.currentProgram);
    final screenSize = MediaQuery.sizeOf(context);
    final isCompact = screenSize.width < 680;

    Widget bar = Container(
      width: double.infinity,
      constraints: BoxConstraints(maxHeight: screenSize.height * 0.72),
      padding: EdgeInsets.fromLTRB(isCompact ? 14 : 24, isCompact ? 12 : 18, isCompact ? 14 : 24, isCompact ? 14 : 20),
      decoration: BoxDecoration(
        color: LiveTvGuidePalette.scrim(widget.opacity),
        border: const Border(top: BorderSide(color: LiveTvGuidePalette.borderSubtle)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Channel + Airing Info Header (plus desktop Volume slider on the right when wide)
              if (channel != null || _showDesktopVolumeSlider)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (channel != null) ...[
                      ChannelLogoBadge(channel: channel, width: isCompact ? 44 : 56, height: isCompact ? 32 : 40),
                      SizedBox(width: isCompact ? 10 : 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                if (channel.number != null && channel.number!.isNotEmpty) ...[
                                  Text(
                                    channel.number!,
                                    style: TextStyle(
                                      color: widget.accentColor,
                                      fontSize: isCompact ? 14 : 16,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                Flexible(
                                  child: Text(
                                    channel.displayName,
                                    style: TextStyle(
                                      color: LiveTvGuidePalette.textPrimary,
                                      fontSize: isCompact ? 15 : 18,
                                      fontWeight: FontWeight.w800,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: const BoxDecoration(
                                    color: LiveTvGuidePalette.liveRed,
                                    borderRadius: BorderRadius.all(Radius.circular(4)),
                                  ),
                                  child: Text(
                                    t.liveTv.live,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                if (channel.hd) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: const BoxDecoration(
                                      color: Color(0x24FFFFFF),
                                      borderRadius: BorderRadius.all(Radius.circular(4)),
                                    ),
                                    child: Text(
                                      t.liveTvGuide.hdBadge,
                                      style: TextStyle(
                                        color: widget.accentColor,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    widget.currentProgram?.displayTitle ?? t.liveTv.noPrograms,
                                    style: const TextStyle(
                                      color: LiveTvGuidePalette.textPrimary,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (timeRange.isNotEmpty) ...[
                                  const SizedBox(width: 12),
                                  Text(
                                    timeRange,
                                    style: const TextStyle(color: LiveTvGuidePalette.textSecondary, fontSize: 12),
                                  ),
                                ],
                              ],
                            ),
                            if (progress != null) ...[
                              const SizedBox(height: 6),
                              ClipRRect(
                                borderRadius: const BorderRadius.all(Radius.circular(3)),
                                child: LinearProgressIndicator(
                                  value: progress,
                                  minHeight: 4,
                                  backgroundColor: const Color(0x33FFFFFF),
                                  color: widget.accentColor,
                                ),
                              ),
                            ],
                            if (widget.nextProgram != null) ...[
                              const SizedBox(height: 5),
                              Text(
                                t.liveTvGuide.upNext(title: widget.nextProgram!.displayTitle),
                                style: const TextStyle(color: LiveTvGuidePalette.textSecondary, fontSize: 12),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ] else
                      const Spacer(),
                    if (_showDesktopVolumeSlider && !isCompact) ...[
                      const SizedBox(width: 18),
                      Container(
                        padding: const EdgeInsets.only(right: 12),
                        decoration: const BoxDecoration(
                          color: LiveTvGuidePalette.surfaceElevated,
                          borderRadius: BorderRadius.all(Radius.circular(10)),
                          border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
                        ),
                        child: VolumeControl(volumeController: widget.volumeController!),
                      ),
                    ],
                  ],
                ),

              if (_showDesktopVolumeSlider && isCompact) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.only(right: 12),
                  decoration: const BoxDecoration(
                    color: LiveTvGuidePalette.surfaceElevated,
                    borderRadius: BorderRadius.all(Radius.circular(10)),
                    border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
                  ),
                  child: VolumeControl(volumeController: widget.volumeController!),
                ),
              ],

              const SizedBox(height: 12),

              // Quick Action Buttons wrap across rows on narrower windows & phones so
              // buttons like Guide, Settings, and Exit Live TV are never clipped off-screen.
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < actions.length; i++)
                    _ActionPill(
                      item: actions[i],
                      focused: _focusedSection == 0 && i == _focusedActionIndex.clamp(0, actions.length - 1),
                      accentColor: widget.accentColor,
                      compact: isCompact,
                      onTap: () {
                        setState(() {
                          _focusedSection = 0;
                          _focusedActionIndex = i;
                        });
                        actions[i].onPressed();
                      },
                    ),
                ],
              ),

              // Recent Channels Quick-Switch Strip
              if (widget.recentChannels.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  t.liveTvGuide.recentChannels,
                  style: const TextStyle(
                    color: LiveTvGuidePalette.textSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 44,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: widget.recentChannels.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final recent = widget.recentChannels[index];
                      final focused = _focusedSection == 1 && index == _focusedRecentIndex;
                      return ClickableCursor(
                        child: GestureDetector(
                          onTap: () => widget.onSelectRecent(recent),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: focused ? LiveTvGuidePalette.cellFocused : LiveTvGuidePalette.surfaceElevated,
                              borderRadius: const BorderRadius.all(Radius.circular(10)),
                              border: Border.fromBorderSide(
                                BorderSide(
                                  color: focused ? LiveTvGuidePalette.accent : LiveTvGuidePalette.borderSubtle,
                                  width: focused ? 2 : 1,
                                ),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ChannelLogoBadge(channel: recent, width: 28, height: 20),
                                const SizedBox(width: 8),
                                Text(
                                  recent.displayName,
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
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (widget.enableBlur) {
      bar = ClipRect(
        child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12), child: bar),
      );
    }

    if (_showDesktopVolumeSlider) {
      bar = Listener(
        onPointerSignal: (event) {
          if (event is PointerScrollEvent && event.scrollDelta.dy != 0) {
            widget.volumeController?.adjust(event.scrollDelta.dy < 0 ? 5.0 : -5.0);
          }
        },
        child: bar,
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
          Align(alignment: Alignment.bottomCenter, child: bar),
        ],
      ),
    );
  }
}

class _QuickActionItem {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onPressed;

  const _QuickActionItem({required this.icon, required this.label, required this.onPressed, this.active = false});
}

class _ActionPill extends StatelessWidget {
  final _QuickActionItem item;
  final bool focused;
  final Color accentColor;
  final bool compact;
  final VoidCallback onTap;

  const _ActionPill({
    required this.item,
    required this.focused,
    required this.accentColor,
    required this.compact,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ClickableCursor(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 14, vertical: compact ? 7 : 9),
          decoration: BoxDecoration(
            color: focused ? LiveTvGuidePalette.cellFocused : LiveTvGuidePalette.surfaceElevated,
            borderRadius: const BorderRadius.all(Radius.circular(10)),
            border: Border.fromBorderSide(
              BorderSide(color: focused ? accentColor : LiveTvGuidePalette.borderSubtle, width: focused ? 2 : 1),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(
                item.icon,
                size: compact ? 15 : 16,
                color: item.active
                    ? const Color(0xFFFACC15)
                    : focused
                    ? accentColor
                    : LiveTvGuidePalette.textPrimary,
              ),
              SizedBox(width: compact ? 6 : 8),
              Text(
                item.label,
                style: TextStyle(
                  color: LiveTvGuidePalette.textPrimary,
                  fontSize: compact ? 12 : 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
