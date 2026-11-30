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
import '../widgets/channel_logo_badge.dart';

/// Program details and quick-action modal opened from Preview Guide,
/// Transparent EPG, or Search for recording (Plex DVR) and reminders/auto-switch.
class ProgramActionSheet extends StatefulWidget {
  final LiveTvChannel channel;
  final LiveTvProgram program;
  final LiveTvProgramReminder? existingReminder;
  final bool canRecord;
  final bool isRecordingScheduled;
  final double opacity;
  final bool enableBlur;
  final Color accentColor;
  final VoidCallback onWatchChannel;
  final VoidCallback? onSetReminder;
  final VoidCallback? onSetAutoSwitch;
  final VoidCallback? onCancelReminder;
  final VoidCallback? onRecord;
  final VoidCallback? onManageRecording;
  final VoidCallback onClose;

  const ProgramActionSheet({
    super.key,
    required this.channel,
    required this.program,
    this.existingReminder,
    this.canRecord = false,
    this.isRecordingScheduled = false,
    required this.opacity,
    required this.enableBlur,
    this.accentColor = LiveTvGuidePalette.accent,
    required this.onWatchChannel,
    this.onSetReminder,
    this.onSetAutoSwitch,
    this.onCancelReminder,
    this.onRecord,
    this.onManageRecording,
    required this.onClose,
  });

  @override
  State<ProgramActionSheet> createState() => _ProgramActionSheetState();
}

class _ProgramActionSheetState extends State<ProgramActionSheet> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'program_action_sheet');
  int _focusedIndex = 0;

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

  bool get _isFutureProgram {
    final beginsAt = widget.program.beginsAt;
    if (beginsAt == null) return false;
    return beginsAt * 1000 > DateTime.now().millisecondsSinceEpoch;
  }

  List<_ProgramSheetAction> _buildActions() {
    final actions = <_ProgramSheetAction>[];

    actions.add(
      _ProgramSheetAction(
        icon: Symbols.play_arrow_rounded,
        label: widget.program.isCurrentlyAiring ? t.liveTv.watchLive : t.liveTv.watchChannel,
        primary: true,
        onPressed: widget.onWatchChannel,
      ),
    );

    if (_isFutureProgram) {
      if (widget.existingReminder != null && widget.onCancelReminder != null) {
        actions.add(
          _ProgramSheetAction(
            icon: Symbols.notifications_off_rounded,
            label: t.liveTvGuide.cancelReminder,
            onPressed: widget.onCancelReminder!,
          ),
        );
      } else {
        if (widget.onSetReminder != null) {
          actions.add(
            _ProgramSheetAction(
              icon: Symbols.notifications_active_rounded,
              label: t.liveTvGuide.setReminder,
              onPressed: widget.onSetReminder!,
            ),
          );
        }
        if (widget.onSetAutoSwitch != null) {
          actions.add(
            _ProgramSheetAction(
              icon: Symbols.schedule_send_rounded,
              label: t.liveTvGuide.autoSwitch,
              onPressed: widget.onSetAutoSwitch!,
            ),
          );
        }
      }
    }

    if (widget.canRecord) {
      if (widget.isRecordingScheduled && widget.onManageRecording != null) {
        actions.add(
          _ProgramSheetAction(
            icon: Symbols.fiber_manual_record_rounded,
            label: t.liveTv.manageRecording,
            iconColor: LiveTvGuidePalette.liveRed,
            onPressed: widget.onManageRecording!,
          ),
        );
      } else if (widget.onRecord != null) {
        actions.add(
          _ProgramSheetAction(
            icon: Symbols.fiber_manual_record_rounded,
            label: t.liveTv.record,
            iconColor: LiveTvGuidePalette.liveRed,
            onPressed: widget.onRecord!,
          ),
        );
      }
    }

    actions.add(_ProgramSheetAction(icon: Symbols.close_rounded, label: t.common.close, onPressed: widget.onClose));
    return actions;
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final actions = _buildActions();

    if (key.isBackKey && event is KeyDownEvent) {
      widget.onClose();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowRight) {
      if (_focusedIndex < actions.length - 1) {
        setState(() => _focusedIndex++);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowLeft) {
      if (_focusedIndex > 0) {
        setState(() => _focusedIndex--);
      }
      return KeyEventResult.handled;
    }
    if (key.isSelectKey && event is KeyDownEvent && actions.isNotEmpty) {
      actions[_focusedIndex.clamp(0, actions.length - 1)].onPressed();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final actions = _buildActions();
    final activeIdx = _focusedIndex.clamp(0, actions.length - 1);
    final timeRange = formatProgramTimeRange(widget.program);
    final isCompact = MediaQuery.sizeOf(context).width < 520;

    Widget card = Container(
      constraints: const BoxConstraints(maxWidth: 560),
      margin: EdgeInsets.all(isCompact ? 16 : 24),
      padding: EdgeInsets.all(isCompact ? 16 : 22),
      decoration: BoxDecoration(
        color: LiveTvGuidePalette.surface.withValues(alpha: 0.96),
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        border: const Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ChannelLogoBadge(channel: widget.channel, width: 44, height: 32),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.channel.number != null && widget.channel.number!.isNotEmpty
                            ? '${widget.channel.number}  ${widget.channel.displayName}'
                            : widget.channel.displayName,
                        style: TextStyle(color: widget.accentColor, fontSize: 13, fontWeight: FontWeight.w700),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (timeRange.isNotEmpty)
                        Text(timeRange, style: const TextStyle(color: LiveTvGuidePalette.textSecondary, fontSize: 12)),
                    ],
                  ),
                ),
                Text(
                  t.liveTvGuide.programOptions,
                  style: const TextStyle(
                    color: LiveTvGuidePalette.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              widget.program.displayTitle,
              style: const TextStyle(color: LiveTvGuidePalette.textPrimary, fontSize: 18, fontWeight: FontWeight.w800),
            ),
            if (widget.program.summary != null && widget.program.summary!.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                widget.program.summary!.trim(),
                style: const TextStyle(color: LiveTvGuidePalette.textSecondary, fontSize: 13, height: 1.4),
                maxLines: 5,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const SizedBox(height: 16),
            for (var i = 0; i < actions.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _ProgramActionTile(
                action: actions[i],
                focused: i == activeIdx,
                accentColor: widget.accentColor,
                onTap: () {
                  setState(() => _focusedIndex = i);
                  actions[i].onPressed();
                },
              ),
            ],
          ],
        ),
      ),
    );

    if (widget.enableBlur) {
      card = ClipRRect(
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14), child: card),
      );
    }

    return Focus(
      focusNode: _focusNode,
      onKeyEvent: _handleKeyEvent,
      child: GestureDetector(
        onTap: widget.onClose,
        child: Container(
          color: LiveTvGuidePalette.scrim(widget.opacity * 0.85),
          alignment: Alignment.center,
          child: GestureDetector(onTap: () {}, child: card),
        ),
      ),
    );
  }
}

class _ProgramSheetAction {
  final IconData icon;
  final String label;
  final bool primary;
  final Color? iconColor;
  final VoidCallback onPressed;

  const _ProgramSheetAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.iconColor,
  });
}

class _ProgramActionTile extends StatelessWidget {
  final _ProgramSheetAction action;
  final bool focused;
  final Color accentColor;
  final VoidCallback onTap;

  const _ProgramActionTile({
    required this.action,
    required this.focused,
    required this.accentColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ClickableCursor(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: focused
                ? LiveTvGuidePalette.cellFocused
                : action.primary
                ? LiveTvGuidePalette.surfaceElevated
                : LiveTvGuidePalette.cellDefault,
            borderRadius: const BorderRadius.all(Radius.circular(10)),
            border: Border.fromBorderSide(
              BorderSide(color: focused ? accentColor : LiveTvGuidePalette.borderSubtle, width: focused ? 2 : 1),
            ),
          ),
          child: Row(
            children: [
              AppIcon(
                action.icon,
                size: 18,
                color: action.iconColor ?? (focused ? accentColor : LiveTvGuidePalette.textPrimary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  action.label,
                  style: const TextStyle(
                    color: LiveTvGuidePalette.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
