import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../../focus/dpad_navigator.dart';
import '../../../../focus/dpad_select_long_press_controller.dart';
import '../../../../i18n/strings.g.dart';
import '../../../../models/livetv_channel.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../models/livetv_program.dart';
import '../../../../utils/platform_detector.dart';
import '../../../../widgets/app_icon.dart';
import '../../../../widgets/clickable_cursor.dart';
import '../controllers/live_tv_multiview_controller.dart';
import 'side_channel_drawer.dart';

/// Phase 4 Multiview overlay (2-up to 4-up split screen) drawn transparently
/// above keyed hardware video panes on Windows (`com.plezy/multiview_mpv`) and
/// Android / Firestick (`com.plezy/multiview_exo`).
///
/// Focus-follows-audio: D-pad navigation or tapping any pane moves the glowing
/// focus border and immediately unmutes only that pane.
class MultiviewOverlay extends StatefulWidget {
  final LiveTvMultiviewController controller;
  final List<LiveTvGuideGroup> groups;
  final String selectedGroupId;
  final List<LiveTvChannel> channels;
  final LiveTvProgram? Function(LiveTvChannel channel) currentProgramFor;
  final bool Function(LiveTvChannel channel) isFavorite;
  final double opacity;
  final bool enableBlur;
  final Color accentColor;
  final bool showChannelNumbers;
  final bool showChannelLogos;
  final ValueChanged<String> onSelectGroup;
  final ValueChanged<LiveTvChannel> onExpandChannelToFullScreen;
  final void Function(int paneIndex, LiveTvChannel channel) onAssignChannelToPane;
  final ValueChanged<int> onRetryPane;
  final VoidCallback onAddPaneRequested;
  final VoidCallback onExitMultiview;

  const MultiviewOverlay({
    super.key,
    required this.controller,
    required this.groups,
    required this.selectedGroupId,
    required this.channels,
    required this.currentProgramFor,
    required this.isFavorite,
    required this.opacity,
    required this.enableBlur,
    this.accentColor = LiveTvGuidePalette.accent,
    this.showChannelNumbers = true,
    this.showChannelLogos = true,
    required this.onSelectGroup,
    required this.onExpandChannelToFullScreen,
    required this.onAssignChannelToPane,
    required this.onRetryPane,
    required this.onAddPaneRequested,
    required this.onExitMultiview,
  });

  @override
  State<MultiviewOverlay> createState() => _MultiviewOverlayState();
}

class _MultiviewOverlayState extends State<MultiviewOverlay> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'multiview_overlay');
  final DpadSelectLongPressController _longPress = DpadSelectLongPressController();

  bool _showPaneMenu = false;
  bool _pickingChannel = false;
  int _menuFocusedIndex = 0;
  DateTime? _lastSelectAt;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    _longPress.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  String _layoutLabel(LiveTvMultiviewLayout layout) => switch (layout) {
    LiveTvMultiviewLayout.sideBySide => t.liveTvGuide.layoutSideBySide,
    LiveTvMultiviewLayout.oneBigTwoSmall => t.liveTvGuide.layoutOneBigTwoSmall,
    LiveTvMultiviewLayout.oneBigThreeSmall => t.liveTvGuide.layoutOneBigThreeSmall,
    LiveTvMultiviewLayout.grid2x2 => t.liveTvGuide.layoutGrid2x2,
  };

  Future<void> _confirmAndAddScreen() async {
    if (!widget.controller.canAddPane) return;
    if (widget.controller.shouldWarnBeforeAddingPane) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          backgroundColor: LiveTvGuidePalette.surface,
          title: Text(
            t.liveTvGuide.multiviewTvLimitTitle,
            style: const TextStyle(color: LiveTvGuidePalette.textPrimary, fontWeight: FontWeight.w800),
          ),
          content: Text(
            t.liveTvGuide.multiviewTvLimitMessage,
            style: const TextStyle(color: LiveTvGuidePalette.textSecondary),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogCtx).pop(false), child: Text(t.common.cancel)),
            FilledButton(
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              child: Text(t.liveTvGuide.multiviewContinue),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
    }
    setState(() => _showPaneMenu = false);
    widget.onAddPaneRequested();
  }

  void _expandFocusedPane() {
    final pane = widget.controller.focusedPane;
    final channel = pane?.channel ?? widget.channels.firstOrNull;
    if (channel != null) {
      widget.onExpandChannelToFullScreen(channel);
    } else {
      widget.onExitMultiview();
    }
  }

  List<_PaneMenuAction> _buildMenuActions() {
    final ctrl = widget.controller;
    return [
      _PaneMenuAction(
        icon: Symbols.fullscreen_rounded,
        label: t.liveTvGuide.directFullScreen,
        onPressed: () {
          setState(() => _showPaneMenu = false);
          _expandFocusedPane();
        },
      ),
      _PaneMenuAction(
        icon: Symbols.swap_horiz_rounded,
        label: t.liveTvGuide.changeChannel,
        onPressed: () => setState(() {
          _showPaneMenu = false;
          _pickingChannel = true;
        }),
      ),
      if (ctrl.panes.length >= 2)
        _PaneMenuAction(
          icon: Symbols.compare_arrows_rounded,
          label: t.liveTvGuide.swapPosition,
          onPressed: () {
            setState(() => _showPaneMenu = false);
            unawaited(ctrl.swapFocusedPane());
          },
        ),
      _PaneMenuAction(
        icon: Symbols.dashboard_rounded,
        label: '${t.liveTvGuide.changeLayout}: ${_layoutLabel(ctrl.layout)}',
        onPressed: ctrl.cycleLayout,
      ),
      _PaneMenuAction(
        icon: ctrl.isMuted ? Symbols.volume_up_rounded : Symbols.volume_off_rounded,
        label: ctrl.isMuted ? t.liveTvGuide.unmute : t.liveTvGuide.mute,
        onPressed: () => unawaited(ctrl.toggleMute()),
      ),
      if (ctrl.canAddPane)
        _PaneMenuAction(
          icon: Symbols.add_to_queue_rounded,
          label: t.liveTvGuide.addScreen,
          onPressed: () => unawaited(_confirmAndAddScreen()),
        ),
      if (ctrl.panes.length > 1)
        _PaneMenuAction(
          icon: Symbols.remove_from_queue_rounded,
          label: t.liveTvGuide.removeScreen,
          onPressed: () {
            setState(() => _showPaneMenu = false);
            unawaited(ctrl.removePane(ctrl.focusedPaneIndex));
          },
        ),
      _PaneMenuAction(
        icon: Symbols.exit_to_app_rounded,
        label: t.liveTvGuide.exitMultiview,
        destructive: true,
        onPressed: () {
          setState(() => _showPaneMenu = false);
          widget.onExitMultiview();
        },
      ),
    ];
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (_pickingChannel) return KeyEventResult.ignored;

    final key = event.logicalKey;
    if (_showPaneMenu) {
      if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
      final actions = _buildMenuActions();
      if (key.isBackKey && event is KeyDownEvent) {
        setState(() => _showPaneMenu = false);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        if (_menuFocusedIndex < actions.length - 1) setState(() => _menuFocusedIndex++);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        if (_menuFocusedIndex > 0) setState(() => _menuFocusedIndex--);
        return KeyEventResult.handled;
      }
      if (key.isSelectKey && event is KeyDownEvent && actions.isNotEmpty) {
        actions[_menuFocusedIndex.clamp(0, actions.length - 1)].onPressed();
        return KeyEventResult.handled;
      }
      return KeyEventResult.handled;
    }

    if (key.isSelectKey) {
      return _longPress.handleKeyEvent(
        event,
        isOwnerActive: () => mounted && !_showPaneMenu && !_pickingChannel,
        onShortPress: () {
          final now = DateTime.now();
          if (_lastSelectAt != null && now.difference(_lastSelectAt!) <= const Duration(milliseconds: 450)) {
            _lastSelectAt = null;
            _expandFocusedPane();
            return;
          }
          _lastSelectAt = now;
          setState(() {
            _menuFocusedIndex = 0;
            _showPaneMenu = true;
          });
        },
        onLongPress: _expandFocusedPane,
      );
    }

    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;

    if (key.isBackKey && event is KeyDownEvent) {
      widget.onExitMultiview();
      return KeyEventResult.handled;
    }

    final count = widget.controller.panes.length;
    if (count > 1) {
      final idx = widget.controller.focusedPaneIndex;
      if (key == LogicalKeyboardKey.arrowRight) {
        unawaited(widget.controller.focusPane((idx + 1) % count));
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft) {
        unawaited(widget.controller.focusPane((idx - 1 + count) % count));
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        final next = count == 4 && widget.controller.layout == LiveTvMultiviewLayout.grid2x2
            ? (idx + 2) % 4
            : (idx + 1) % count;
        unawaited(widget.controller.focusPane(next));
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        final prev = count == 4 && widget.controller.layout == LiveTvMultiviewLayout.grid2x2
            ? (idx + 2) % 4
            : (idx - 1 + count) % count;
        unawaited(widget.controller.focusPane(prev));
        return KeyEventResult.handled;
      }
    }

    if ((key == LogicalKeyboardKey.contextMenu || key == LogicalKeyboardKey.keyM) && event is KeyDownEvent) {
      setState(() {
        _menuFocusedIndex = 0;
        _showPaneMenu = true;
      });
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.numpadAdd ||
        (PlatformDetector.isDesktopOS() && key == LogicalKeyboardKey.audioVolumeUp)) {
      unawaited(widget.controller.adjustVolume(5.0));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract ||
        (PlatformDetector.isDesktopOS() && key == LogicalKeyboardKey.audioVolumeDown)) {
      unawaited(widget.controller.adjustVolume(-5.0));
      return KeyEventResult.handled;
    }
    if (PlatformDetector.isDesktopOS() && key == LogicalKeyboardKey.audioVolumeMute && event is KeyDownEvent) {
      unawaited(widget.controller.toggleMute());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final panes = ctrl.panes;
    final size = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    const toolbarHeight = 46.0;
    final gridBounds = Rect.fromLTWH(
      safe.left,
      safe.top,
      (size.width - safe.left - safe.right).clamp(1.0, size.width),
      (size.height - safe.top - safe.bottom - toolbarHeight).clamp(1.0, size.height),
    );
    final paneRects = ctrl.layout.computePaneRects(gridBounds, panes.length);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ctrl.syncPaneRects(gridBounds, dpr);
    });

    final isCompact = size.width < 720;

    return Listener(
      onPointerSignal: (signal) {
        if (_showPaneMenu || _pickingChannel) return;
        if (signal is PointerScrollEvent && signal.scrollDelta.dy != 0) {
          final delta = signal.scrollDelta.dy < 0 ? 5.0 : -5.0;
          unawaited(ctrl.adjustVolume(delta));
        }
      },
      child: Focus(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: _handleKeyEvent,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Top / left / right safe-area bars painted opaque black around the video grid.
            if (safe.top > 0)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: safe.top,
                child: const ColoredBox(color: Colors.black),
              ),
            if (safe.left > 0)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: safe.left,
                child: const ColoredBox(color: Colors.black),
              ),
            if (safe.right > 0)
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                width: safe.right,
                child: const ColoredBox(color: Colors.black),
              ),

            // Transparent pane overlays (borders, corner badges, error/empty recovery cards).
            for (var i = 0; i < panes.length && i < paneRects.length; i++)
              Positioned.fromRect(
                rect: paneRects[i],
                child: _MultiviewPaneChrome(
                  pane: panes[i],
                  focused: i == ctrl.focusedPaneIndex,
                  audioMuted: ctrl.isMuted,
                  accentColor: widget.accentColor,
                  showChannelNumbers: widget.showChannelNumbers,
                  onFocus: () => unawaited(ctrl.focusPane(i)),
                  onDoubleTap: () {
                    unawaited(ctrl.focusPane(i));
                    final ch = panes[i].channel;
                    if (ch != null) widget.onExpandChannelToFullScreen(ch);
                  },
                  onOpenMenu: () {
                    unawaited(ctrl.focusPane(i));
                    setState(() {
                      _menuFocusedIndex = 0;
                      _showPaneMenu = true;
                    });
                  },
                  onPickChannel: () {
                    unawaited(ctrl.focusPane(i));
                    setState(() => _pickingChannel = true);
                  },
                  onRetry: () => widget.onRetryPane(i),
                ),
              ),

            // Bottom Multiview Control Strip (always painted opaque black below gridBounds).
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: toolbarHeight + safe.bottom,
              child: Container(
                padding: EdgeInsets.fromLTRB(isCompact ? 10 : 18, 6, isCompact ? 10 : 18, 6 + safe.bottom),
                decoration: const BoxDecoration(
                  color: LiveTvGuidePalette.surface,
                  border: Border(top: BorderSide(color: LiveTvGuidePalette.borderSubtle)),
                ),
                child: Row(
                  children: [
                    AppIcon(Symbols.grid_view_rounded, size: 17, color: widget.accentColor),
                    const SizedBox(width: 8),
                    if (!isCompact) ...[
                      Text(
                        t.liveTvGuide.multiview,
                        style: const TextStyle(
                          color: LiveTvGuidePalette.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          t.liveTvGuide.multiviewFocusHint,
                          style: const TextStyle(color: LiveTvGuidePalette.textSecondary, fontSize: 11),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    Expanded(
                      flex: isCompact ? 1 : 0,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _MultiviewVolumeStrip(
                                volume: ctrl.volume,
                                maxVolume: ctrl.maxVolume,
                                isMuted: ctrl.isMuted,
                                accentColor: widget.accentColor,
                                compact: isCompact,
                                showSlider: size.width >= 560,
                                onToggleMute: () => unawaited(ctrl.toggleMute()),
                                onPreviewVolume: (v) => unawaited(ctrl.setVolume(v, persist: false)),
                                onCommitVolume: (v) => unawaited(ctrl.setVolume(v, persist: true)),
                              ),
                              const SizedBox(width: 6),
                              _ToolbarChip(
                                icon: Symbols.dashboard_rounded,
                                label: isCompact ? t.liveTvGuide.changeLayout : _layoutLabel(ctrl.layout),
                                onTap: ctrl.cycleLayout,
                              ),
                              if (ctrl.canAddPane) ...[
                                const SizedBox(width: 6),
                                _ToolbarChip(
                                  icon: Symbols.add_to_queue_rounded,
                                  label: t.liveTvGuide.addScreen,
                                  onTap: () => unawaited(_confirmAndAddScreen()),
                                ),
                              ],
                              const SizedBox(width: 6),
                              _ToolbarChip(
                                icon: Symbols.exit_to_app_rounded,
                                label: t.liveTvGuide.exitMultiview,
                                destructive: true,
                                onTap: widget.onExitMultiview,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Lightweight Pane Action Menu Modal
            if (_showPaneMenu)
              Positioned.fill(
                child: GestureDetector(
                  onTap: () => setState(() => _showPaneMenu = false),
                  child: Container(
                    color: const Color(0xAA000000),
                    alignment: Alignment.center,
                    child: GestureDetector(
                      onTap: () {},
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 360),
                        margin: const EdgeInsets.all(20),
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: LiveTvGuidePalette.surface.withValues(alpha: 0.96),
                          borderRadius: const BorderRadius.all(Radius.circular(14)),
                          border: const Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
                        ),
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                ctrl.focusedPane?.channel?.displayName ?? t.liveTvGuide.multiview,
                                style: const TextStyle(
                                  color: LiveTvGuidePalette.textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 12),
                              for (var i = 0; i < _buildMenuActions().length; i++) ...[
                                if (i > 0) const SizedBox(height: 6),
                                _PaneMenuTile(
                                  action: _buildMenuActions()[i],
                                  focused: i == _menuFocusedIndex.clamp(0, _buildMenuActions().length - 1),
                                  accentColor: widget.accentColor,
                                  onTap: () {
                                    setState(() => _menuFocusedIndex = i);
                                    _buildMenuActions()[i].onPressed();
                                  },
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

            // Channel Picker Drawer for the Focused Pane
            if (_pickingChannel)
              Positioned.fill(
                child: SideChannelDrawer(
                  groups: widget.groups,
                  selectedGroupId: widget.selectedGroupId,
                  channels: widget.channels,
                  playingChannel: ctrl.focusedPane?.channel,
                  currentProgramFor: widget.currentProgramFor,
                  isFavorite: widget.isFavorite,
                  opacity: widget.opacity,
                  enableBlur: widget.enableBlur,
                  accentColor: widget.accentColor,
                  showChannelNumbers: widget.showChannelNumbers,
                  showChannelLogos: widget.showChannelLogos,
                  onSelectGroup: widget.onSelectGroup,
                  onSelectChannel: (channel) {
                    setState(() => _pickingChannel = false);
                    widget.onAssignChannelToPane(ctrl.focusedPaneIndex, channel);
                  },
                  onClose: () => setState(() => _pickingChannel = false),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MultiviewPaneChrome extends StatelessWidget {
  final MultiviewPaneState pane;
  final bool focused;
  final bool audioMuted;
  final Color accentColor;
  final bool showChannelNumbers;
  final VoidCallback onFocus;
  final VoidCallback onDoubleTap;
  final VoidCallback onOpenMenu;
  final VoidCallback onPickChannel;
  final VoidCallback onRetry;

  const _MultiviewPaneChrome({
    required this.pane,
    required this.focused,
    required this.audioMuted,
    required this.accentColor,
    required this.showChannelNumbers,
    required this.onFocus,
    required this.onDoubleTap,
    required this.onOpenMenu,
    required this.onPickChannel,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final ch = pane.channel;
    final showOpaquePlaceholder = ch == null || pane.hasError || pane.isTuning;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: onFocus,
      onDoubleTap: onDoubleTap,
      onLongPress: onOpenMenu,
      onSecondaryTap: onOpenMenu,
      child: Container(
        decoration: BoxDecoration(
          color: showOpaquePlaceholder ? const Color(0xE0000000) : Colors.transparent,
          border: Border.fromBorderSide(
            BorderSide(color: focused ? accentColor : LiveTvGuidePalette.borderSubtle, width: focused ? 2.5 : 1),
          ),
        ),
        child: Stack(
          children: [
            if (pane.isTuning)
              Center(child: CircularProgressIndicator(color: accentColor, strokeWidth: 2.5))
            else if (pane.hasError)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const AppIcon(Symbols.error_outline_rounded, size: 28, color: LiveTvGuidePalette.liveRed),
                      const SizedBox(height: 6),
                      Text(
                        t.liveTvGuide.multiviewPaneError,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: LiveTvGuidePalette.textPrimary, fontSize: 12),
                      ),
                      if (pane.errorDetail != null && pane.errorDetail!.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          pane.errorDetail!,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: LiveTvGuidePalette.textMuted, fontSize: 10),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        alignment: WrapAlignment.center,
                        children: [
                          _ToolbarChip(icon: Symbols.refresh_rounded, label: t.common.retry, onTap: onRetry),
                          _ToolbarChip(
                            icon: Symbols.swap_horiz_rounded,
                            label: t.liveTvGuide.changeChannel,
                            onTap: onPickChannel,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              )
            else if (ch == null)
              Center(
                child: _ToolbarChip(
                  icon: Symbols.add_rounded,
                  label: t.liveTvGuide.selectChannel,
                  onTap: onPickChannel,
                ),
              ),

            // Top-left channel & audio-focus indicator
            Positioned(
              left: 8,
              top: 8,
              right: 44,
              child: Align(
                alignment: Alignment.topLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: const BoxDecoration(
                    color: Color(0xBB000000),
                    borderRadius: BorderRadius.all(Radius.circular(6)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppIcon(
                        focused && !audioMuted ? Symbols.volume_up_rounded : Symbols.volume_off_rounded,
                        size: 13,
                        color: focused && !audioMuted ? accentColor : LiveTvGuidePalette.textMuted,
                      ),
                      const SizedBox(width: 5),
                      if (ch != null && showChannelNumbers && ch.number != null && ch.number!.isNotEmpty) ...[
                        Text(
                          ch.number!,
                          style: TextStyle(color: accentColor, fontSize: 11, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(width: 5),
                      ],
                      Flexible(
                        child: Text(
                          ch?.displayName ?? t.liveTvGuide.selectChannel,
                          style: const TextStyle(
                            color: LiveTvGuidePalette.textPrimary,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Top-right pane menu button
            Positioned(
              right: 8,
              top: 8,
              child: ClickableCursor(
                child: GestureDetector(
                  onTap: onOpenMenu,
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: const BoxDecoration(
                      color: Color(0xBB000000),
                      borderRadius: BorderRadius.all(Radius.circular(6)),
                      border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
                    ),
                    alignment: Alignment.center,
                    child: const AppIcon(Symbols.more_vert_rounded, size: 16, color: LiveTvGuidePalette.textPrimary),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToolbarChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool destructive;
  final VoidCallback onTap;

  const _ToolbarChip({required this.icon, required this.label, this.destructive = false, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ClickableCursor(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: destructive ? const Color(0x28E53935) : LiveTvGuidePalette.surfaceElevated,
            borderRadius: const BorderRadius.all(Radius.circular(8)),
            border: Border.fromBorderSide(
              BorderSide(color: destructive ? const Color(0x66E53935) : LiveTvGuidePalette.borderSubtle),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(icon, size: 14, color: destructive ? LiveTvGuidePalette.liveRed : LiveTvGuidePalette.textPrimary),
              const SizedBox(width: 5),
              Text(
                label,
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
    );
  }
}

class _PaneMenuAction {
  final IconData icon;
  final String label;
  final bool destructive;
  final VoidCallback onPressed;

  const _PaneMenuAction({required this.icon, required this.label, required this.onPressed, this.destructive = false});
}

class _PaneMenuTile extends StatelessWidget {
  final _PaneMenuAction action;
  final bool focused;
  final Color accentColor;
  final VoidCallback onTap;

  const _PaneMenuTile({required this.action, required this.focused, required this.accentColor, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ClickableCursor(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: focused ? LiveTvGuidePalette.cellFocused : LiveTvGuidePalette.surfaceElevated,
            borderRadius: const BorderRadius.all(Radius.circular(9)),
            border: Border.fromBorderSide(
              BorderSide(color: focused ? accentColor : LiveTvGuidePalette.borderSubtle, width: focused ? 2 : 1),
            ),
          ),
          child: Row(
            children: [
              AppIcon(
                action.icon,
                size: 17,
                color: action.destructive
                    ? LiveTvGuidePalette.liveRed
                    : focused
                    ? accentColor
                    : LiveTvGuidePalette.textPrimary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  action.label,
                  style: const TextStyle(
                    color: LiveTvGuidePalette.textPrimary,
                    fontSize: 13,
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

class _MultiviewVolumeStrip extends StatelessWidget {
  final double volume;
  final double maxVolume;
  final bool isMuted;
  final Color accentColor;
  final bool compact;
  final bool showSlider;
  final VoidCallback onToggleMute;
  final ValueChanged<double> onPreviewVolume;
  final ValueChanged<double> onCommitVolume;

  const _MultiviewVolumeStrip({
    required this.volume,
    required this.maxVolume,
    required this.isMuted,
    required this.accentColor,
    required this.compact,
    required this.showSlider,
    required this.onToggleMute,
    required this.onPreviewVolume,
    required this.onCommitVolume,
  });

  @override
  Widget build(BuildContext context) {
    final safeMax = maxVolume < 100.0 ? 100.0 : maxVolume;
    final clamped = (isMuted ? 0.0 : volume).clamp(0.0, safeMax);
    final icon = isMuted || clamped <= 0
        ? Symbols.volume_off_rounded
        : clamped < 50
        ? Symbols.volume_down_rounded
        : Symbols.volume_up_rounded;
    final muteTooltip = isMuted ? t.videoControls.unmuteButton : t.videoControls.muteButton;

    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: const BoxDecoration(
        color: LiveTvGuidePalette.surfaceElevated,
        borderRadius: BorderRadius.all(Radius.circular(8)),
        border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: muteTooltip,
            child: ClickableCursor(
              child: GestureDetector(
                onTap: onToggleMute,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
                  child: AppIcon(icon, size: 16, color: isMuted ? LiveTvGuidePalette.textMuted : accentColor),
                ),
              ),
            ),
          ),
          if (showSlider) ...[
            SizedBox(
              width: compact ? 76 : 104,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  activeTrackColor: accentColor,
                  inactiveTrackColor: LiveTvGuidePalette.borderSubtle,
                  thumbColor: accentColor,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 11),
                  overlayColor: accentColor.withValues(alpha: 0.2),
                ),
                child: Semantics(
                  label: t.videoControls.volumeSlider,
                  child: Slider(
                    value: clamped,
                    min: 0,
                    max: safeMax,
                    onChanged: onPreviewVolume,
                    onChangeEnd: onCommitVolume,
                  ),
                ),
              ),
            ),
            if (!compact)
              SizedBox(
                width: 32,
                child: Text(
                  '${clamped.round()}%',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    color: LiveTvGuidePalette.textSecondary,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
