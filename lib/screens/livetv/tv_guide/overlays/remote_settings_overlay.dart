import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../../focus/dpad_navigator.dart';
import '../../../../i18n/strings.g.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../services/livetv/live_tv_remote_mapper.dart';
import '../../../../widgets/app_icon.dart';
import '../../../../widgets/clickable_cursor.dart';

/// Remote control & keyboard action remapping overlay for Full-Screen and TV Guide modes.
class RemoteSettingsOverlay extends StatefulWidget {
  final LiveTvRemoteMapper mapper;
  final double opacity;
  final bool enableBlur;
  final Color accentColor;
  final VoidCallback onClose;

  const RemoteSettingsOverlay({
    super.key,
    required this.mapper,
    required this.opacity,
    required this.enableBlur,
    required this.accentColor,
    required this.onClose,
  });

  @override
  State<RemoteSettingsOverlay> createState() => _RemoteSettingsOverlayState();
}

class _RemoteSettingsOverlayState extends State<RemoteSettingsOverlay> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'live_tv_remote_settings');
  LiveTvKeyContext _selectedContext = LiveTvKeyContext.fullscreen;
  int _focusedIndex = 0;
  LiveTvRemoteAction? _capturingAction;

  @override
  void initState() {
    super.initState();
    widget.mapper.addListener(_onMapperChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    widget.mapper.removeListener(_onMapperChanged);
    _focusNode.dispose();
    super.dispose();
  }

  void _onMapperChanged() {
    if (mounted) setState(() {});
  }

  String _actionLabel(LiveTvRemoteAction action) => switch (action) {
    LiveTvRemoteAction.zapUp => t.liveTvGuide.actionZapUp,
    LiveTvRemoteAction.zapDown => t.liveTvGuide.actionZapDown,
    LiveTvRemoteAction.toggleTransparentEpg => t.liveTvGuide.overlayGuide,
    LiveTvRemoteAction.openPreviewGuide => t.liveTvGuide.previewGuide,
    LiveTvRemoteAction.openSideChannelList => t.liveTvGuide.channelList,
    LiveTvRemoteAction.toggleBottomInfo => t.liveTvGuide.actionBottomInfo,
    LiveTvRemoteAction.previousChannel => t.liveTvGuide.previousChannel,
    LiveTvRemoteAction.openQuickSettings => t.liveTvGuide.quickSettings,
    LiveTvRemoteAction.openSearch => t.liveTvGuide.searchGuide,
    LiveTvRemoteAction.enterPip => t.liveTvGuide.pictureInPicture,
    LiveTvRemoteAction.toggleMultiview => t.liveTvGuide.multiview,
    LiveTvRemoteAction.cycleAspectRatio => t.liveTvGuide.aspectRatio,
    LiveTvRemoteAction.toggleClockOverlay => t.liveTvGuide.clockOverlay,
    LiveTvRemoteAction.toggleStatsOverlay => t.liveTvGuide.streamStatsHud,
    LiveTvRemoteAction.pausePlay => t.liveTvGuide.actionPausePlay,
    LiveTvRemoteAction.toggleMute => t.liveTvGuide.mute,
  };

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;

    if (_capturingAction != null) {
      if (key.isBackKey) {
        setState(() => _capturingAction = null);
        return KeyEventResult.handled;
      }
      final action = _capturingAction!;
      setState(() => _capturingAction = null);
      unawaited(widget.mapper.bindKey(_selectedContext, action, key));
      return KeyEventResult.handled;
    }

    final actions = widget.mapper.actionsForContext(_selectedContext);
    if (key.isBackKey) {
      widget.onClose();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown && _focusedIndex < actions.length - 1) {
      setState(() => _focusedIndex++);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && _focusedIndex > 0) {
      setState(() => _focusedIndex--);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) {
      setState(() {
        _selectedContext = _selectedContext == LiveTvKeyContext.fullscreen
            ? LiveTvKeyContext.guide
            : LiveTvKeyContext.fullscreen;
        _focusedIndex = 0;
      });
      return KeyEventResult.handled;
    }
    if (key.isSelectKey && actions.isNotEmpty) {
      setState(() => _capturingAction = actions[_focusedIndex.clamp(0, actions.length - 1)]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final actions = widget.mapper.actionsForContext(_selectedContext);

    Widget surface = Container(
      color: LiveTvGuidePalette.scrim(widget.opacity),
      child: SafeArea(
        child: Focus(
          focusNode: _focusNode,
          onKeyEvent: _handleKeyEvent,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AppIcon(Symbols.settings_remote_rounded, size: 22, color: widget.accentColor),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                t.liveTvGuide.remoteAndKeys,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: LiveTvGuidePalette.textPrimary,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            ClickableCursor(
                              child: TextButton.icon(
                                onPressed: () => unawaited(widget.mapper.resetToDefaults()),
                                icon: const AppIcon(Symbols.restart_alt_rounded, size: 16),
                                label: Text(t.liveTvGuide.resetDefaults),
                              ),
                            ),
                            ClickableCursor(
                              child: GestureDetector(
                                onTap: widget.onClose,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  decoration: const BoxDecoration(
                                    color: LiveTvGuidePalette.surfaceElevated,
                                    borderRadius: BorderRadius.all(Radius.circular(8)),
                                    border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const AppIcon(
                                        Symbols.close_rounded,
                                        size: 16,
                                        color: LiveTvGuidePalette.textPrimary,
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        t.common.close,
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
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _ContextTab(
                          label: t.liveTvGuide.fullScreenControls,
                          selected: _selectedContext == LiveTvKeyContext.fullscreen,
                          accent: widget.accentColor,
                          onTap: () => setState(() {
                            _selectedContext = LiveTvKeyContext.fullscreen;
                            _focusedIndex = 0;
                            _capturingAction = null;
                          }),
                        ),
                        _ContextTab(
                          label: t.liveTvGuide.guideControls,
                          selected: _selectedContext == LiveTvKeyContext.guide,
                          accent: widget.accentColor,
                          onTap: () => setState(() {
                            _selectedContext = LiveTvKeyContext.guide;
                            _focusedIndex = 0;
                            _capturingAction = null;
                          }),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: ListView.separated(
                        itemCount: actions.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (context, index) {
                          final action = actions[index];
                          final focused = index == _focusedIndex.clamp(0, actions.length - 1);
                          final capturing = _capturingAction == action;
                          final boundKey = widget.mapper.keyForAction(_selectedContext, action);
                          return ClickableCursor(
                            child: GestureDetector(
                              onTap: () => setState(() {
                                _focusedIndex = index;
                                _capturingAction = action;
                              }),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                                decoration: BoxDecoration(
                                  color: focused ? LiveTvGuidePalette.cellFocused : LiveTvGuidePalette.surface,
                                  borderRadius: const BorderRadius.all(Radius.circular(10)),
                                  border: Border.fromBorderSide(
                                    BorderSide(
                                      color: capturing
                                          ? LiveTvGuidePalette.liveRed
                                          : focused
                                          ? widget.accentColor
                                          : LiveTvGuidePalette.borderSubtle,
                                      width: focused || capturing ? 1.5 : 1,
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        _actionLabel(action),
                                        style: const TextStyle(
                                          color: LiveTvGuidePalette.textPrimary,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: capturing
                                            ? LiveTvGuidePalette.liveRed
                                            : LiveTvGuidePalette.surfaceElevated,
                                        borderRadius: const BorderRadius.all(Radius.circular(6)),
                                        border: const Border.fromBorderSide(
                                          BorderSide(color: LiveTvGuidePalette.borderSubtle),
                                        ),
                                      ),
                                      child: Text(
                                        capturing
                                            ? t.liveTvGuide.pressAnyKeyToBind
                                            : LiveTvRemoteMapper.formatKeyLabel(boundKey),
                                        style: TextStyle(
                                          color: capturing ? Colors.white : widget.accentColor,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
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
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.enableBlur) {
      surface = ClipRect(
        child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14), child: surface),
      );
    }

    return surface;
  }
}

class _ContextTab extends StatelessWidget {
  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  const _ContextTab({required this.label, required this.selected, required this.accent, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ClickableCursor(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? LiveTvGuidePalette.cellFocused : LiveTvGuidePalette.surfaceElevated,
            borderRadius: const BorderRadius.all(Radius.circular(8)),
            border: Border.fromBorderSide(
              BorderSide(color: selected ? accent : LiveTvGuidePalette.borderSubtle, width: selected ? 1.5 : 1),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? accent : LiveTvGuidePalette.textPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}
