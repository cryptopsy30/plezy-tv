import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../../focus/dpad_navigator.dart';
import '../../../../focus/dpad_select_long_press_controller.dart';
import '../../../../i18n/strings.g.dart';
import '../../../../models/livetv_capture_buffer.dart';
import '../../../../models/livetv_channel.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../models/livetv_program.dart';
import '../../../../mpv/mpv.dart';
import '../../../../services/video_volume_controller.dart';
import '../../../../utils/platform_detector.dart';
import '../../../../widgets/app_icon.dart';
import '../../../../widgets/clickable_cursor.dart';
import '../../../../widgets/video_controls/widgets/live_timeline_bar.dart';
import '../../../../widgets/video_controls/widgets/volume_control.dart';
import '../widgets/channel_logo_badge.dart';

/// Translucent bottom HUD shown on OK during full-screen playback.
///
/// Organizes the channel header (with right-anchored Volume & Exit Live TV),
/// hybrid timeshift transport / scrubber, cleanly grouped navigation vs.
/// playback utility rows, and the horizontal recent-channels strip.
class BottomInfoBar extends StatefulWidget {
  final LiveTvChannel? channel;
  final LiveTvProgram? currentProgram;
  final LiveTvProgram? nextProgram;
  final List<LiveTvChannel> favoriteChannels;
  final List<LiveTvChannel> recentChannels;
  final bool isFavorite;
  final bool isMuted;
  final bool hasPreviousChannel;
  final double opacity;
  final bool enableBlur;
  final Color accentColor;
  final VideoVolumeController? volumeController;

  // Phase 3 hybrid timeshift inputs (optional for backwards-compatible tests).
  final Player? player;
  final CaptureBuffer? captureBuffer;
  final int Function(Duration position)? epochForPosition;
  final bool isPaused;
  final bool isAtLiveEdge;
  final int behindLiveSeconds;
  final VoidCallback? onTogglePlayPause;
  final ValueChanged<int>? onSeekRelativeSeconds;
  final ValueChanged<int>? onSeekToEpoch;
  final VoidCallback? onJumpToLive;

  final ValueChanged<LiveTvChannel>? onSelectFavorite;
  final ValueChanged<LiveTvChannel> onSelectRecent;
  final ValueChanged<LiveTvChannel>? onRemoveRecent;
  final VoidCallback onPreviousChannel;
  final VoidCallback onToggleFavorite;
  final VoidCallback onOpenTransparentEpg;
  final VoidCallback onOpenPreviewGuide;
  final VoidCallback onOpenSideChannelList;
  final VoidCallback onToggleMute;
  final VoidCallback? onOpenSearch;
  final VoidCallback? onEnterPip;
  final VoidCallback? onEnterMultiview;
  final VoidCallback? onCycleAspectMode;
  final VoidCallback onOpenQuickSettings;
  final VoidCallback onExitLiveTv;
  final VoidCallback onClose;

  const BottomInfoBar({
    super.key,
    required this.channel,
    required this.currentProgram,
    required this.nextProgram,
    this.favoriteChannels = const [],
    required this.recentChannels,
    required this.isFavorite,
    required this.isMuted,
    required this.hasPreviousChannel,
    required this.opacity,
    required this.enableBlur,
    this.accentColor = LiveTvGuidePalette.accent,
    this.volumeController,
    this.player,
    this.captureBuffer,
    this.epochForPosition,
    this.isPaused = false,
    this.isAtLiveEdge = true,
    this.behindLiveSeconds = 0,
    this.onTogglePlayPause,
    this.onSeekRelativeSeconds,
    this.onSeekToEpoch,
    this.onJumpToLive,
    this.onSelectFavorite,
    required this.onSelectRecent,
    this.onRemoveRecent,
    required this.onPreviousChannel,
    required this.onToggleFavorite,
    required this.onOpenTransparentEpg,
    required this.onOpenPreviewGuide,
    required this.onOpenSideChannelList,
    required this.onToggleMute,
    this.onOpenSearch,
    this.onEnterPip,
    this.onEnterMultiview,
    this.onCycleAspectMode,
    required this.onOpenQuickSettings,
    required this.onExitLiveTv,
    required this.onClose,
  });

  @override
  State<BottomInfoBar> createState() => _BottomInfoBarState();
}

enum _BottomBarSection { actions, favorites, recents }

enum _ChipScrollStatus { settled, adjusted, unmounted }

class _BottomInfoBarState extends State<BottomInfoBar> {
  static final Expando<bool> _horizontalStripScrollConsumed = Expando<bool>();
  static const double _stripEdgePadding = 28.0;
  static const double _scrollTolerance = 0.5;
  static const int _maxScrollSettleAttempts = 12;

  final FocusNode _focusNode = FocusNode(debugLabel: 'bottom_info_bar');
  final ScrollController _outerScrollController = ScrollController();
  final ScrollController _favoritesScrollController = ScrollController();
  final ScrollController _recentScrollController = ScrollController();
  final GlobalKey _favoritesSectionKey = GlobalKey();
  final GlobalKey _recentsSectionKey = GlobalKey();
  final List<GlobalKey> _actionItemKeys = [];
  final List<GlobalKey> _favoriteItemKeys = [];
  final List<GlobalKey> _recentItemKeys = [];
  final DpadSelectLongPressController _selectLongPress = DpadSelectLongPressController();

  _BottomBarSection _focusedSection = _BottomBarSection.actions;
  int _focusedActionIndex = 0;
  int _focusedFavoriteIndex = 0;
  int _focusedRecentIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void didUpdateWidget(covariant BottomInfoBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final totalActions = _buildAllActions().length;
    if (_actionItemKeys.length > totalActions) {
      _actionItemKeys.removeRange(totalActions, _actionItemKeys.length);
    }
    if (totalActions > 0) {
      _focusedActionIndex = _focusedActionIndex.clamp(0, totalActions - 1);
    } else {
      _focusedActionIndex = 0;
    }
    if (_favoriteItemKeys.length > widget.favoriteChannels.length) {
      _favoriteItemKeys.removeRange(widget.favoriteChannels.length, _favoriteItemKeys.length);
    }
    if (_recentItemKeys.length > widget.recentChannels.length) {
      _recentItemKeys.removeRange(widget.recentChannels.length, _recentItemKeys.length);
    }
    if (widget.favoriteChannels.isNotEmpty) {
      _focusedFavoriteIndex = _focusedFavoriteIndex.clamp(0, widget.favoriteChannels.length - 1);
    } else {
      _focusedFavoriteIndex = 0;
      if (_focusedSection == _BottomBarSection.favorites) {
        _focusedSection = widget.recentChannels.isNotEmpty ? _BottomBarSection.recents : _BottomBarSection.actions;
      }
    }
    if (widget.recentChannels.isNotEmpty) {
      _focusedRecentIndex = _focusedRecentIndex.clamp(0, widget.recentChannels.length - 1);
    } else {
      _focusedRecentIndex = 0;
      if (_focusedSection == _BottomBarSection.recents) {
        _focusedSection = widget.favoriteChannels.isNotEmpty ? _BottomBarSection.favorites : _BottomBarSection.actions;
        _selectLongPress.reset();
      }
    }
    if (widget.favoriteChannels.length != oldWidget.favoriteChannels.length ||
        widget.recentChannels.length != oldWidget.recentChannels.length) {
      _ensureFocusedSectionAndChipVisible();
    }
  }

  @override
  void dispose() {
    _outerScrollController.dispose();
    _favoritesScrollController.dispose();
    _recentScrollController.dispose();
    _selectLongPress.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  GlobalKey _itemKeyAt(List<GlobalKey> pool, int index) {
    while (pool.length <= index) {
      pool.add(GlobalKey());
    }
    return pool[index];
  }

  void _ensureFocusedSectionAndChipVisible() {
    _ensureSectionVisible(_focusedSection);
    if (_focusedSection == _BottomBarSection.favorites && widget.favoriteChannels.isNotEmpty) {
      _ensureChipVisible(
        _favoritesScrollController,
        _favoriteItemKeys,
        _focusedFavoriteIndex,
        section: _BottomBarSection.favorites,
      );
    } else if (_focusedSection == _BottomBarSection.recents && widget.recentChannels.isNotEmpty) {
      _ensureChipVisible(
        _recentScrollController,
        _recentItemKeys,
        _focusedRecentIndex,
        section: _BottomBarSection.recents,
      );
    }
  }

  void _ensureSectionVisible(_BottomBarSection section) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _focusedSection != section || !_outerScrollController.hasClients) return;
      final GlobalKey? key;
      if (section == _BottomBarSection.actions) {
        key = (_focusedActionIndex >= 0 && _focusedActionIndex < _actionItemKeys.length)
            ? _actionItemKeys[_focusedActionIndex]
            : null;
      } else {
        key = section == _BottomBarSection.favorites ? _favoritesSectionKey : _recentsSectionKey;
      }
      final sectionContext = key?.currentContext;
      final scrollableContext = _outerScrollController.position.context.notificationContext;
      if (sectionContext == null || scrollableContext == null) {
        if (section == _BottomBarSection.actions && _outerScrollController.offset > _scrollTolerance) {
          _outerScrollController.jumpTo(0.0);
        }
        return;
      }
      final sectionBox = sectionContext.findRenderObject() as RenderBox?;
      final viewportBox = scrollableContext.findRenderObject() as RenderBox?;
      if (sectionBox == null || viewportBox == null || !sectionBox.hasSize || !viewportBox.hasSize) return;

      final sectionTop = sectionBox.localToGlobal(Offset.zero, ancestor: viewportBox).dy;
      final sectionBottom = sectionTop + sectionBox.size.height;
      final viewportHeight = viewportBox.size.height;

      double? targetOffset;
      if (sectionTop < 0) {
        targetOffset = _outerScrollController.offset + sectionTop;
      } else if (sectionBottom > viewportHeight) {
        targetOffset = _outerScrollController.offset + (sectionBottom - viewportHeight);
      }
      if (targetOffset != null) {
        final clamped = targetOffset.clamp(0.0, _outerScrollController.position.maxScrollExtent);
        if ((clamped - _outerScrollController.offset).abs() > _scrollTolerance) {
          _outerScrollController.jumpTo(clamped);
        }
      }
    });
  }

  _ChipScrollStatus _measureAndScrollChip(ScrollController controller, List<GlobalKey> keys, int index) {
    if (!controller.hasClients || index < 0 || index >= keys.length) return _ChipScrollStatus.unmounted;
    final chipContext = keys[index].currentContext;
    final scrollableContext = controller.position.context.notificationContext;
    if (chipContext == null || scrollableContext == null) return _ChipScrollStatus.unmounted;
    final chipBox = chipContext.findRenderObject() as RenderBox?;
    final viewportBox = scrollableContext.findRenderObject() as RenderBox?;
    if (chipBox == null || viewportBox == null || !chipBox.hasSize || !viewportBox.hasSize) {
      return _ChipScrollStatus.unmounted;
    }

    final chipLeft = chipBox.localToGlobal(Offset.zero, ancestor: viewportBox).dx;
    final chipWidth = chipBox.size.width;
    final chipRight = chipLeft + chipWidth;
    final viewportWidth = viewportBox.size.width;
    final maxExtent = controller.position.maxScrollExtent;

    // Shrink look-ahead padding gracefully if a single chip is nearly as wide as the viewport
    // so left/right adjustments never oscillate.
    final effectivePadding = chipWidth >= viewportWidth - (_stripEdgePadding * 2)
        ? ((viewportWidth - chipWidth) / 2).clamp(0.0, _stripEdgePadding)
        : _stripEdgePadding;

    double? targetOffset;
    if (chipLeft < effectivePadding - _scrollTolerance) {
      targetOffset = controller.offset + chipLeft - effectivePadding;
    } else if (chipRight > viewportWidth - effectivePadding + _scrollTolerance) {
      targetOffset = controller.offset + (chipRight - (viewportWidth - effectivePadding));
    }

    if (targetOffset == null) {
      return _ChipScrollStatus.settled;
    }

    final clamped = targetOffset.clamp(0.0, maxExtent);
    if ((clamped - controller.offset).abs() > _scrollTolerance) {
      controller.jumpTo(clamped);
      // Re-verify post-frame: lazy ListView.separated may expand maxScrollExtent
      // after laying out newly scrolled-in chips.
      return _ChipScrollStatus.adjusted;
    }

    // Already at a scroll boundary (0.0 or maxScrollExtent). Only treat as settled
    // if the chip is genuinely inside the viewport bounds; otherwise wait for layout
    // to refresh maxScrollExtent on the next frame.
    if (chipLeft >= -_scrollTolerance && chipRight <= viewportWidth + _scrollTolerance) {
      return _ChipScrollStatus.settled;
    }
    return _ChipScrollStatus.adjusted;
  }

  void _ensureChipVisible(
    ScrollController controller,
    List<GlobalKey> keys,
    int index, {
    required _BottomBarSection section,
    int remainingAttempts = _maxScrollSettleAttempts,
    bool immediateAttempt = true,
  }) {
    bool isStillTarget() {
      if (!mounted || _focusedSection != section) return false;
      final currentIndex = section == _BottomBarSection.favorites ? _focusedFavoriteIndex : _focusedRecentIndex;
      return currentIndex == index;
    }

    // Attempt an immediate jump for snappy feedback when the chip is already mounted,
    // but always verify post-frame after setState's layout pass and lazy extent updates.
    if (immediateAttempt) {
      _measureAndScrollChip(controller, keys, index);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!isStillTarget() || !controller.hasClients) return;
      final status = _measureAndScrollChip(controller, keys, index);
      if (status == _ChipScrollStatus.settled || remainingAttempts <= 0) return;

      if (status == _ChipScrollStatus.unmounted) {
        // Target chip is outside ListView's current cacheExtent (not yet built).
        // Estimate direction and stride from currently mounted chips so jumping
        // past many wide or narrow items converges reliably without stalling.
        int? firstMounted;
        int? lastMounted;
        double totalWidth = 0;
        int measuredCount = 0;
        for (var i = 0; i < keys.length; i++) {
          final ctx = keys[i].currentContext;
          if (ctx == null) continue;
          final box = ctx.findRenderObject() as RenderBox?;
          if (box == null || !box.hasSize) continue;
          firstMounted ??= i;
          lastMounted = i;
          totalWidth += box.size.width + 8.0;
          measuredCount++;
        }

        final avgStride = measuredCount > 0 ? (totalWidth / measuredCount) : 132.0;
        final double targetOffset;
        if (lastMounted != null && index > lastMounted) {
          targetOffset = controller.offset + (index - lastMounted) * avgStride;
        } else if (firstMounted != null && index < firstMounted) {
          targetOffset = controller.offset - (firstMounted - index) * avgStride;
        } else {
          targetOffset = index * avgStride;
        }

        final clamped = targetOffset.clamp(0.0, controller.position.maxScrollExtent);
        if ((clamped - controller.offset).abs() <= _scrollTolerance) {
          if (remainingAttempts > 1 && lastMounted != null && index > lastMounted) {
            _ensureChipVisible(
              controller,
              keys,
              index,
              section: section,
              remainingAttempts: remainingAttempts - 1,
              immediateAttempt: false,
            );
          }
          return;
        }
        controller.jumpTo(clamped);
      }

      _ensureChipVisible(
        controller,
        keys,
        index,
        section: section,
        remainingAttempts: remainingAttempts - 1,
        immediateAttempt: false,
      );
    });
  }

  void _selectFavorite(LiveTvChannel channel) {
    final callback = widget.onSelectFavorite ?? widget.onSelectRecent;
    callback(channel);
  }

  bool get _showDesktopVolumeSlider => PlatformDetector.isDesktopOS() && widget.volumeController != null;

  bool get _hasUsableTimelineScrubber =>
      widget.captureBuffer != null &&
      widget.captureBuffer!.seekableDurationSeconds >= 15 &&
      widget.player != null &&
      widget.epochForPosition != null;

  bool get _showTimeshiftRow =>
      widget.onTogglePlayPause != null || widget.onSeekRelativeSeconds != null || _hasUsableTimelineScrubber;

  List<_QuickActionItem> _buildNavigationActions() => [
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
    if (widget.onOpenSearch != null)
      _QuickActionItem(icon: Symbols.search_rounded, label: t.common.search, onPressed: widget.onOpenSearch!),
  ];

  List<_QuickActionItem> _buildUtilityActions() => [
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
    if (widget.onEnterPip != null)
      _QuickActionItem(
        icon: Symbols.picture_in_picture_alt_rounded,
        label: t.liveTvGuide.pictureInPicture,
        onPressed: widget.onEnterPip!,
      ),
    if (widget.onEnterMultiview != null)
      _QuickActionItem(
        icon: Symbols.splitscreen_rounded,
        label: t.liveTvGuide.multiview,
        onPressed: widget.onEnterMultiview!,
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
  ];

  _QuickActionItem _buildExitAction() => _QuickActionItem(
    icon: Symbols.exit_to_app_rounded,
    label: t.liveTvGuide.exitLiveTv,
    destructive: true,
    onPressed: widget.onExitLiveTv,
  );

  List<_QuickActionItem> _buildAllActions() => [
    ..._buildNavigationActions(),
    ..._buildUtilityActions(),
    _buildExitAction(),
  ];

  // Groups dock action pills (excluding header Exit Live TV) into visual rows
  // from rendered geometry so Up/Down follows actual 2D rows even when Wrap
  // breaks utility buttons onto an extra line on narrow screens.
  List<List<_MeasuredActionPill>> _resolveActionDockRows(int navCount, int utilCount) {
    final dockCount = navCount + utilCount;
    if (dockCount <= 0) return const [];

    final measured = <_MeasuredActionPill>[];
    for (var i = 0; i < dockCount; i++) {
      if (i >= _actionItemKeys.length) break;
      final box = _actionItemKeys[i].currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) break;
      final topLeft = box.localToGlobal(Offset.zero);
      measured.add(
        _MeasuredActionPill(
          index: i,
          centerX: topLeft.dx + box.size.width / 2,
          centerY: topLeft.dy + box.size.height / 2,
        ),
      );
    }

    if (measured.length == dockCount) {
      measured.sort((a, b) {
        final dy = a.centerY.compareTo(b.centerY);
        return dy != 0 ? dy : a.centerX.compareTo(b.centerX);
      });
      const rowTolerance = 12.0;
      final rows = <List<_MeasuredActionPill>>[];
      for (final pill in measured) {
        if (rows.isEmpty || (pill.centerY - rows.last.first.centerY).abs() > rowTolerance) {
          rows.add([pill]);
        } else {
          rows.last.add(pill);
        }
      }
      for (final row in rows) {
        row.sort((a, b) => a.centerX.compareTo(b.centerX));
      }
      return rows;
    }

    // Fallback before first layout: mirror the isWide single-row vs 2-row dock split.
    final isWide = MediaQuery.sizeOf(context).width >= 1480;
    if (isWide) {
      return [
        [for (var i = 0; i < dockCount; i++) _MeasuredActionPill(index: i, centerX: i.toDouble(), centerY: 0)],
      ];
    }
    return [
      if (navCount > 0)
        [for (var i = 0; i < navCount; i++) _MeasuredActionPill(index: i, centerX: i.toDouble(), centerY: 0)],
      if (utilCount > 0)
        [
          for (var i = 0; i < utilCount; i++)
            _MeasuredActionPill(index: navCount + i, centerX: i.toDouble(), centerY: 1),
        ],
    ];
  }

  double? _measuredActionCenterX(int index) {
    if (index < 0 || index >= _actionItemKeys.length) return null;
    final box = _actionItemKeys[index].currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero).dx + box.size.width / 2;
  }

  ({int row, int col})? _findActionPosition(List<List<_MeasuredActionPill>> rows, int actionIndex) {
    for (var r = 0; r < rows.length; r++) {
      for (var c = 0; c < rows[r].length; c++) {
        if (rows[r][c].index == actionIndex) return (row: r, col: c);
      }
    }
    return null;
  }

  _MeasuredActionPill _nearestPillInRow(List<_MeasuredActionPill> row, double targetX) {
    var best = row.first;
    var bestDist = (best.centerX - targetX).abs();
    for (var i = 1; i < row.length; i++) {
      final candidate = row[i];
      final dist = (candidate.centerX - targetX).abs();
      if (dist < bestDist) {
        best = candidate;
        bestDist = dist;
      }
    }
    return best;
  }

  int _bottomDockRowActionIndex(List<List<_MeasuredActionPill>> rows) {
    if (rows.isEmpty || rows.last.isEmpty) return 0;
    final bottomRow = rows.last;
    for (final pill in bottomRow) {
      if (pill.index == _focusedActionIndex) return _focusedActionIndex;
    }
    final currentX = _measuredActionCenterX(_focusedActionIndex);
    if (currentX != null) return _nearestPillInRow(bottomRow, currentX).index;
    return bottomRow.first.index;
  }

  static String _formatBehindOffset(int seconds) {
    final safe = seconds < 0 ? 0 : seconds;
    final mins = safe ~/ 60;
    final secs = safe % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  void _selectFocusedRecent() {
    if (widget.recentChannels.isEmpty) return;
    final idx = _focusedRecentIndex.clamp(0, widget.recentChannels.length - 1);
    widget.onSelectRecent(widget.recentChannels[idx]);
  }

  void _removeFocusedRecent() {
    final onRemove = widget.onRemoveRecent;
    if (onRemove == null || widget.recentChannels.isEmpty) return;
    final idx = _focusedRecentIndex.clamp(0, widget.recentChannels.length - 1);
    final target = widget.recentChannels[idx];
    final remainingCount = widget.recentChannels.length - 1;
    setState(() {
      if (remainingCount <= 0) {
        _focusedSection = widget.favoriteChannels.isNotEmpty ? _BottomBarSection.favorites : _BottomBarSection.actions;
        _focusedRecentIndex = 0;
      } else if (_focusedRecentIndex >= remainingCount) {
        _focusedRecentIndex = remainingCount - 1;
      }
    });
    onRemove(target);
    _ensureFocusedSectionAndChipVisible();
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;

    if (key.isSelectKey) {
      if (SelectKeyUpSuppressor.consumeIfSuppressed(event)) {
        if (event is KeyUpEvent) _selectLongPress.reset();
        return KeyEventResult.handled;
      }
      if (_focusedSection == _BottomBarSection.recents && widget.recentChannels.isNotEmpty) {
        if (widget.onRemoveRecent != null) {
          return _selectLongPress.handleKeyEvent(
            event,
            isOwnerActive: () =>
                mounted &&
                _focusNode.hasFocus &&
                _focusedSection == _BottomBarSection.recents &&
                widget.recentChannels.isNotEmpty,
            onShortPress: _selectFocusedRecent,
            onLongPress: _removeFocusedRecent,
          );
        }
        if (event is KeyDownEvent) {
          _selectFocusedRecent();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }
    }

    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final navActions = _buildNavigationActions();
    final utilActions = _buildUtilityActions();
    final exitAction = _buildExitAction();
    final actions = [...navActions, ...utilActions, exitAction];
    final exitIndex = navActions.length + utilActions.length;

    if (key.isBackKey && event is KeyDownEvent) {
      _selectLongPress.reset();
      widget.onClose();
      return KeyEventResult.handled;
    }

    if (_focusedSection == _BottomBarSection.recents &&
        widget.recentChannels.isNotEmpty &&
        widget.onRemoveRecent != null &&
        event is KeyDownEvent &&
        (key.isContextMenuKey || key == LogicalKeyboardKey.delete || key == LogicalKeyboardKey.backspace)) {
      _selectLongPress.reset();
      _removeFocusedRecent();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowDown) {
      _selectLongPress.reset();
      if (_focusedSection == _BottomBarSection.actions) {
        final rows = _resolveActionDockRows(navActions.length, utilActions.length);
        if (_focusedActionIndex == exitIndex && rows.isNotEmpty && rows.first.isNotEmpty) {
          final exitX = _measuredActionCenterX(exitIndex);
          final target = exitX != null ? _nearestPillInRow(rows.first, exitX) : rows.first.last;
          setState(() => _focusedActionIndex = target.index);
          _ensureSectionVisible(_BottomBarSection.actions);
          return KeyEventResult.handled;
        }
        final pos = _findActionPosition(rows, _focusedActionIndex);
        if (pos != null && pos.row < rows.length - 1) {
          final nextPill = _nearestPillInRow(rows[pos.row + 1], rows[pos.row][pos.col].centerX);
          setState(() => _focusedActionIndex = nextPill.index);
          _ensureSectionVisible(_BottomBarSection.actions);
          return KeyEventResult.handled;
        }
        if (widget.favoriteChannels.isNotEmpty) {
          setState(() {
            _focusedSection = _BottomBarSection.favorites;
            _focusedFavoriteIndex = _focusedFavoriteIndex.clamp(0, widget.favoriteChannels.length - 1);
          });
          _ensureFocusedSectionAndChipVisible();
        } else if (widget.recentChannels.isNotEmpty) {
          setState(() {
            _focusedSection = _BottomBarSection.recents;
            _focusedRecentIndex = _focusedRecentIndex.clamp(0, widget.recentChannels.length - 1);
          });
          _ensureFocusedSectionAndChipVisible();
        }
      } else if (_focusedSection == _BottomBarSection.favorites && widget.recentChannels.isNotEmpty) {
        setState(() {
          _focusedSection = _BottomBarSection.recents;
          _focusedRecentIndex = _focusedRecentIndex.clamp(0, widget.recentChannels.length - 1);
        });
        _ensureFocusedSectionAndChipVisible();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _selectLongPress.reset();
      if (_focusedSection == _BottomBarSection.recents) {
        if (widget.favoriteChannels.isNotEmpty) {
          setState(() {
            _focusedSection = _BottomBarSection.favorites;
            _focusedFavoriteIndex = _focusedFavoriteIndex.clamp(0, widget.favoriteChannels.length - 1);
          });
          _ensureFocusedSectionAndChipVisible();
        } else {
          final rows = _resolveActionDockRows(navActions.length, utilActions.length);
          setState(() {
            _focusedSection = _BottomBarSection.actions;
            _focusedActionIndex = _bottomDockRowActionIndex(rows);
          });
          _ensureSectionVisible(_BottomBarSection.actions);
        }
      } else if (_focusedSection == _BottomBarSection.favorites) {
        final rows = _resolveActionDockRows(navActions.length, utilActions.length);
        setState(() {
          _focusedSection = _BottomBarSection.actions;
          _focusedActionIndex = _bottomDockRowActionIndex(rows);
        });
        _ensureSectionVisible(_BottomBarSection.actions);
      } else {
        if (_focusedActionIndex == exitIndex) {
          if (event is KeyDownEvent) widget.onClose();
          return KeyEventResult.handled;
        }
        final rows = _resolveActionDockRows(navActions.length, utilActions.length);
        final pos = _findActionPosition(rows, _focusedActionIndex);
        if (pos != null && pos.row > 0) {
          final prevPill = _nearestPillInRow(rows[pos.row - 1], rows[pos.row][pos.col].centerX);
          setState(() => _focusedActionIndex = prevPill.index);
          _ensureSectionVisible(_BottomBarSection.actions);
        } else if (event is KeyDownEvent) {
          widget.onClose();
        }
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _selectLongPress.reset();
      if (_focusedSection == _BottomBarSection.actions) {
        final rows = _resolveActionDockRows(navActions.length, utilActions.length);
        if (_focusedActionIndex == exitIndex) {
          if (rows.isNotEmpty && rows.first.isNotEmpty) {
            setState(() => _focusedActionIndex = rows.first.last.index);
          }
        } else {
          final pos = _findActionPosition(rows, _focusedActionIndex);
          if (pos != null && pos.col > 0) {
            setState(() => _focusedActionIndex = rows[pos.row][pos.col - 1].index);
          }
        }
      } else if (_focusedSection == _BottomBarSection.favorites && _focusedFavoriteIndex > 0) {
        setState(() => _focusedFavoriteIndex--);
        _ensureChipVisible(
          _favoritesScrollController,
          _favoriteItemKeys,
          _focusedFavoriteIndex,
          section: _BottomBarSection.favorites,
        );
      } else if (_focusedSection == _BottomBarSection.recents && _focusedRecentIndex > 0) {
        setState(() => _focusedRecentIndex--);
        _ensureChipVisible(
          _recentScrollController,
          _recentItemKeys,
          _focusedRecentIndex,
          section: _BottomBarSection.recents,
        );
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _selectLongPress.reset();
      if (_focusedSection == _BottomBarSection.actions) {
        if (_focusedActionIndex != exitIndex) {
          final rows = _resolveActionDockRows(navActions.length, utilActions.length);
          final pos = _findActionPosition(rows, _focusedActionIndex);
          if (pos != null) {
            if (pos.col < rows[pos.row].length - 1) {
              setState(() => _focusedActionIndex = rows[pos.row][pos.col + 1].index);
            } else if (pos.row == 0) {
              // Right past the end of the topmost dock row reaches header Exit Live TV
              // without interfering with Up-from-topmost-row closing the overlay.
              setState(() => _focusedActionIndex = exitIndex);
            }
          }
        }
      } else if (_focusedSection == _BottomBarSection.favorites &&
          _focusedFavoriteIndex < widget.favoriteChannels.length - 1) {
        setState(() => _focusedFavoriteIndex++);
        _ensureChipVisible(
          _favoritesScrollController,
          _favoriteItemKeys,
          _focusedFavoriteIndex,
          section: _BottomBarSection.favorites,
        );
      } else if (_focusedSection == _BottomBarSection.recents &&
          _focusedRecentIndex < widget.recentChannels.length - 1) {
        setState(() => _focusedRecentIndex++);
        _ensureChipVisible(
          _recentScrollController,
          _recentItemKeys,
          _focusedRecentIndex,
          section: _BottomBarSection.recents,
        );
      }
      return KeyEventResult.handled;
    }
    if (key.isSelectKey && event is KeyDownEvent) {
      if (_focusedSection == _BottomBarSection.actions && actions.isNotEmpty) {
        actions[_focusedActionIndex.clamp(0, actions.length - 1)].onPressed();
      } else if (_focusedSection == _BottomBarSection.favorites && widget.favoriteChannels.isNotEmpty) {
        _selectFavorite(widget.favoriteChannels[_focusedFavoriteIndex.clamp(0, widget.favoriteChannels.length - 1)]);
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final navActions = _buildNavigationActions();
    final utilActions = _buildUtilityActions();
    final exitAction = _buildExitAction();
    final totalActions = navActions.length + utilActions.length + 1;
    final activeActionIdx = _focusedActionIndex.clamp(0, totalActions - 1);
    final exitIndex = totalActions - 1;

    final channel = widget.channel;
    final progress = programProgress(widget.currentProgram);
    final timeRange = formatProgramTimeRange(widget.currentProgram);
    final screenSize = MediaQuery.sizeOf(context);
    final isCompact = screenSize.width < 680;
    final isShort = screenSize.height < 560;
    final isWide = screenSize.width >= 1480;
    final behindLive = !widget.isAtLiveEdge || widget.isPaused || widget.behindLiveSeconds > 12;

    Widget buildActionPill(_QuickActionItem item, int index) {
      return _ActionPill(
        key: _itemKeyAt(_actionItemKeys, index),
        item: item,
        focused: _focusedSection == _BottomBarSection.actions && index == activeActionIdx,
        accentColor: widget.accentColor,
        compact: isCompact,
        onTap: () {
          setState(() {
            _focusedSection = _BottomBarSection.actions;
            _focusedActionIndex = index;
          });
          item.onPressed();
        },
      );
    }

    Widget buildHorizontalChannelStrip({
      required List<LiveTvChannel> channels,
      required ScrollController scrollController,
      required List<GlobalKey> itemKeys,
      required _BottomBarSection section,
      required int focusedIndex,
      required ValueChanged<int> onFocusIndex,
      required ValueChanged<LiveTvChannel> onSelect,
      ValueChanged<LiveTvChannel>? onRemove,
    }) {
      final scrollBehavior = ScrollConfiguration.of(context).copyWith(
        dragDevices: {
          ...ScrollConfiguration.of(context).dragDevices,
          PointerDeviceKind.mouse,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.touch,
        },
      );

      return Listener(
        onPointerSignal: (event) {
          if (event is PointerScrollEvent && scrollController.hasClients) {
            if (event.scrollDelta.dx != 0 || event.scrollDelta.dy != 0) {
              _horizontalStripScrollConsumed[event] = true;
            }
            // Translate vertical mouse-wheel scrolling into horizontal strip scrolling;
            // horizontal deltas (dx != 0) are already handled natively by ListView.
            if (event.scrollDelta.dx == 0 && event.scrollDelta.dy != 0) {
              GestureBinding.instance.pointerSignalResolver.register(event, (resolvedEvent) {
                if (!mounted || !scrollController.hasClients) return;
                final scrollEvent = resolvedEvent as PointerScrollEvent;
                final next = (scrollController.offset + scrollEvent.scrollDelta.dy).clamp(
                  0.0,
                  scrollController.position.maxScrollExtent,
                );
                scrollController.jumpTo(next);
              });
            }
          }
        },
        child: SizedBox(
          height: 42,
          child: ScrollConfiguration(
            behavior: scrollBehavior,
            child: ListView.separated(
              controller: scrollController,
              scrollDirection: Axis.horizontal,
              itemCount: channels.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final item = channels[index];
                final focused = _focusedSection == section && index == focusedIndex;
                return ClickableCursor(
                  key: _itemKeyAt(itemKeys, index),
                  child: GestureDetector(
                    onTap: () {
                      setState(() {
                        _focusedSection = section;
                        onFocusIndex(index);
                      });
                      onSelect(item);
                    },
                    child: Container(
                      padding: EdgeInsets.fromLTRB(10, 6, onRemove != null ? 6 : 10, 6),
                      decoration: BoxDecoration(
                        color: focused ? LiveTvGuidePalette.cellFocused : LiveTvGuidePalette.surfaceElevated,
                        borderRadius: const BorderRadius.all(Radius.circular(10)),
                        border: Border.fromBorderSide(
                          BorderSide(
                            color: focused ? widget.accentColor : LiveTvGuidePalette.borderSubtle,
                            width: focused ? 2 : 1,
                          ),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ChannelLogoBadge(channel: item, width: 28, height: 20),
                          const SizedBox(width: 8),
                          Text(
                            item.displayName,
                            style: const TextStyle(
                              color: LiveTvGuidePalette.textPrimary,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (onRemove != null) ...[
                            const SizedBox(width: 4),
                            Tooltip(
                              message: t.common.delete,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => onRemove(item),
                                child: const Padding(
                                  padding: EdgeInsets.all(4),
                                  child: AppIcon(
                                    Symbols.close_rounded,
                                    size: 14,
                                    color: LiveTvGuidePalette.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
    }

    Widget buildGroupContainer(List<Widget> children) {
      return Container(
        padding: EdgeInsets.all(isCompact ? 5 : 6),
        decoration: const BoxDecoration(
          color: LiveTvGuidePalette.surface,
          borderRadius: BorderRadius.all(Radius.circular(12)),
          border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
        ),
        child: Wrap(spacing: 6, runSpacing: 6, children: children),
      );
    }

    Widget bar = Container(
      width: double.infinity,
      constraints: BoxConstraints(maxHeight: screenSize.height * (isShort ? 0.86 : 0.74)),
      padding: EdgeInsets.fromLTRB(
        isCompact ? 14 : 24,
        isShort
            ? 8
            : isCompact
            ? 12
            : 16,
        isCompact ? 14 : 24,
        isShort
            ? 10
            : isCompact
            ? 14
            : 18,
      ),
      decoration: BoxDecoration(
        color: LiveTvGuidePalette.scrim(widget.opacity),
        border: const Border(top: BorderSide(color: LiveTvGuidePalette.borderSubtle)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          controller: _outerScrollController,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Channel + Airing Info Header, with Volume & Exit Live TV anchored cleanly on the right.
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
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
                                decoration: BoxDecoration(
                                  color: behindLive ? LiveTvGuidePalette.surfaceElevated : LiveTvGuidePalette.liveRed,
                                  borderRadius: const BorderRadius.all(Radius.circular(4)),
                                  border: behindLive
                                      ? const Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle))
                                      : null,
                                ),
                                child: Text(
                                  widget.isPaused
                                      ? t.liveTvGuide.timeshiftPaused
                                      : behindLive && widget.behindLiveSeconds > 0
                                      ? t.liveTvGuide.behindLive(offset: _formatBehindOffset(widget.behindLiveSeconds))
                                      : t.liveTv.live,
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
                          if (widget.nextProgram != null && !isShort) ...[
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
                  if (!isCompact) ...[
                    const SizedBox(width: 16),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_showDesktopVolumeSlider) ...[
                          Container(
                            padding: const EdgeInsets.only(right: 12),
                            decoration: const BoxDecoration(
                              color: LiveTvGuidePalette.surfaceElevated,
                              borderRadius: BorderRadius.all(Radius.circular(10)),
                              border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
                            ),
                            child: VolumeControl(volumeController: widget.volumeController!),
                          ),
                          const SizedBox(width: 10),
                        ],
                        buildActionPill(exitAction, exitIndex),
                      ],
                    ),
                  ],
                ],
              ),

              if (isCompact) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_showDesktopVolumeSlider)
                      Container(
                        padding: const EdgeInsets.only(right: 12),
                        decoration: const BoxDecoration(
                          color: LiveTvGuidePalette.surfaceElevated,
                          borderRadius: BorderRadius.all(Radius.circular(10)),
                          border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
                        ),
                        child: VolumeControl(volumeController: widget.volumeController!),
                      ),
                    buildActionPill(exitAction, exitIndex),
                  ],
                ),
              ],

              // Hybrid Timeshift Transport & Plex CaptureBuffer Scrubber
              if (_showTimeshiftRow) ...[
                SizedBox(height: isShort ? 6 : 10),
                Container(
                  padding: EdgeInsets.symmetric(horizontal: isCompact ? 8 : 12, vertical: isShort ? 4 : 6),
                  decoration: const BoxDecoration(
                    color: LiveTvGuidePalette.surface,
                    borderRadius: BorderRadius.all(Radius.circular(10)),
                    border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (isCompact && _hasUsableTimelineScrubber) ...[
                        LiveTimelineBar(
                          player: widget.player!,
                          captureBuffer: widget.captureBuffer!,
                          epochForPosition: widget.epochForPosition!,
                          isAtLiveEdge: widget.isAtLiveEdge,
                          onSeekEnd: widget.onSeekToEpoch,
                        ),
                        const SizedBox(height: 6),
                      ],
                      if (isCompact)
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (widget.onTogglePlayPause != null)
                                  _TransportMiniButton(
                                    icon: widget.isPaused ? Symbols.play_arrow_rounded : Symbols.pause_rounded,
                                    label: t.liveTvGuide.actionPausePlay,
                                    iconOnly: true,
                                    onTap: widget.onTogglePlayPause!,
                                  ),
                                if (widget.onSeekRelativeSeconds != null) ...[
                                  const SizedBox(width: 6),
                                  _TransportMiniButton(
                                    icon: Symbols.replay_10_rounded,
                                    label: t.liveTvGuide.rewind10s,
                                    onTap: () => widget.onSeekRelativeSeconds!(-10),
                                  ),
                                  const SizedBox(width: 6),
                                  _TransportMiniButton(
                                    icon: Symbols.forward_10_rounded,
                                    label: t.liveTvGuide.forward10s,
                                    onTap: () => widget.onSeekRelativeSeconds!(10),
                                  ),
                                ],
                              ],
                            ),
                            if (behindLive && widget.onJumpToLive != null)
                              ClickableCursor(
                                child: GestureDetector(
                                  onTap: widget.onJumpToLive,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                    decoration: const BoxDecoration(
                                      color: LiveTvGuidePalette.liveRed,
                                      borderRadius: BorderRadius.all(Radius.circular(8)),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const AppIcon(Symbols.sensors_rounded, size: 14, color: Colors.white),
                                        const SizedBox(width: 5),
                                        Text(
                                          t.liveTv.goToLive,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        )
                      else
                        Row(
                          children: [
                            if (widget.onTogglePlayPause != null)
                              _TransportMiniButton(
                                icon: widget.isPaused ? Symbols.play_arrow_rounded : Symbols.pause_rounded,
                                label: t.liveTvGuide.actionPausePlay,
                                iconOnly: true,
                                onTap: widget.onTogglePlayPause!,
                              ),
                            if (widget.onSeekRelativeSeconds != null) ...[
                              const SizedBox(width: 6),
                              _TransportMiniButton(
                                icon: Symbols.replay_10_rounded,
                                label: t.liveTvGuide.rewind10s,
                                onTap: () => widget.onSeekRelativeSeconds!(-10),
                              ),
                              const SizedBox(width: 6),
                              _TransportMiniButton(
                                icon: Symbols.forward_10_rounded,
                                label: t.liveTvGuide.forward10s,
                                onTap: () => widget.onSeekRelativeSeconds!(10),
                              ),
                            ],
                            if (_hasUsableTimelineScrubber) ...[
                              const SizedBox(width: 10),
                              Expanded(
                                child: LiveTimelineBar(
                                  player: widget.player!,
                                  captureBuffer: widget.captureBuffer!,
                                  epochForPosition: widget.epochForPosition!,
                                  isAtLiveEdge: widget.isAtLiveEdge,
                                  onSeekEnd: widget.onSeekToEpoch,
                                ),
                              ),
                            ] else
                              const Spacer(),
                            if (behindLive && widget.onJumpToLive != null) ...[
                              const SizedBox(width: 8),
                              ClickableCursor(
                                child: GestureDetector(
                                  onTap: widget.onJumpToLive,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                    decoration: const BoxDecoration(
                                      color: LiveTvGuidePalette.liveRed,
                                      borderRadius: BorderRadius.all(Radius.circular(8)),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const AppIcon(Symbols.sensors_rounded, size: 14, color: Colors.white),
                                        const SizedBox(width: 5),
                                        Text(
                                          t.liveTv.goToLive,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                    ],
                  ),
                ),
              ],

              SizedBox(height: isShort ? 6 : 10),

              // Structured Action Dock: keep Guide Navigation cleanly separated from Playback Utilities
              // so buttons never wrap into displaced, mixed rows on resized windows or phones.
              if (isWide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    buildGroupContainer([
                      for (var i = 0; i < navActions.length; i++) buildActionPill(navActions[i], i),
                    ]),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: buildGroupContainer([
                          for (var i = 0; i < utilActions.length; i++)
                            buildActionPill(utilActions[i], navActions.length + i),
                        ]),
                      ),
                    ),
                  ],
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    buildGroupContainer([
                      for (var i = 0; i < navActions.length; i++) buildActionPill(navActions[i], i),
                    ]),
                    const SizedBox(height: 8),
                    buildGroupContainer([
                      for (var i = 0; i < utilActions.length; i++)
                        buildActionPill(utilActions[i], navActions.length + i),
                    ]),
                  ],
                ),

              // Favorites Quick-Switch Strip
              if (widget.favoriteChannels.isNotEmpty) ...[
                const SizedBox(height: 12),
                Column(
                  key: _favoritesSectionKey,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        AppIcon(Symbols.star_rounded, size: 13, color: widget.accentColor),
                        const SizedBox(width: 5),
                        Text(
                          t.liveTv.favorites,
                          style: const TextStyle(
                            color: LiveTvGuidePalette.textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    buildHorizontalChannelStrip(
                      channels: widget.favoriteChannels,
                      scrollController: _favoritesScrollController,
                      itemKeys: _favoriteItemKeys,
                      section: _BottomBarSection.favorites,
                      focusedIndex: _focusedFavoriteIndex,
                      onFocusIndex: (idx) => _focusedFavoriteIndex = idx,
                      onSelect: _selectFavorite,
                    ),
                  ],
                ),
              ],

              // Recent Channels Quick-Switch Strip
              if (widget.recentChannels.isNotEmpty) ...[
                const SizedBox(height: 12),
                Column(
                  key: _recentsSectionKey,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      t.liveTvGuide.recentChannels,
                      style: const TextStyle(
                        color: LiveTvGuidePalette.textSecondary,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    buildHorizontalChannelStrip(
                      channels: widget.recentChannels,
                      scrollController: _recentScrollController,
                      itemKeys: _recentItemKeys,
                      section: _BottomBarSection.recents,
                      focusedIndex: _focusedRecentIndex,
                      onFocusIndex: (idx) => _focusedRecentIndex = idx,
                      onSelect: widget.onSelectRecent,
                      onRemove: widget.onRemoveRecent,
                    ),
                  ],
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
          if (event is PointerScrollEvent &&
              event.scrollDelta.dy != 0 &&
              _horizontalStripScrollConsumed[event] != true) {
            widget.volumeController?.adjust(event.scrollDelta.dy < 0 ? 5.0 : -5.0);
          }
        },
        child: bar,
      );
    }

    return Focus(
      focusNode: _focusNode,
      onFocusChange: (hasFocus) {
        if (!hasFocus) _selectLongPress.reset();
      },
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

class _MeasuredActionPill {
  final int index;
  final double centerX;
  final double centerY;

  const _MeasuredActionPill({required this.index, required this.centerX, required this.centerY});
}

class _QuickActionItem {
  final IconData icon;
  final String label;
  final bool active;
  final bool destructive;
  final VoidCallback onPressed;

  const _QuickActionItem({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.active = false,
    this.destructive = false,
  });
}

class _ActionPill extends StatelessWidget {
  final _QuickActionItem item;
  final bool focused;
  final Color accentColor;
  final bool compact;
  final VoidCallback onTap;

  const _ActionPill({
    super.key,
    required this.item,
    required this.focused,
    required this.accentColor,
    required this.compact,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final borderColor = focused
        ? accentColor
        : item.destructive
        ? const Color(0x66E53935)
        : LiveTvGuidePalette.borderSubtle;

    return ClickableCursor(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: compact ? 6 : 8),
          decoration: BoxDecoration(
            color: focused
                ? LiveTvGuidePalette.cellFocused
                : item.destructive
                ? const Color(0x26E53935)
                : LiveTvGuidePalette.surfaceElevated,
            borderRadius: const BorderRadius.all(Radius.circular(9)),
            border: Border.fromBorderSide(BorderSide(color: borderColor, width: focused ? 2 : 1)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(
                item.icon,
                size: compact ? 15 : 16,
                color: item.active
                    ? const Color(0xFFFACC15)
                    : item.destructive
                    ? LiveTvGuidePalette.liveRed
                    : focused
                    ? accentColor
                    : LiveTvGuidePalette.textPrimary,
              ),
              SizedBox(width: compact ? 5 : 7),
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

class _TransportMiniButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool iconOnly;
  final VoidCallback onTap;

  const _TransportMiniButton({required this.icon, required this.label, required this.onTap, this.iconOnly = false});

  @override
  Widget build(BuildContext context) {
    return ClickableCursor(
      child: Tooltip(
        message: label,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: iconOnly ? 8 : 9, vertical: 5),
            decoration: const BoxDecoration(
              color: LiveTvGuidePalette.surfaceElevated,
              borderRadius: BorderRadius.all(Radius.circular(8)),
              border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(icon, size: 15, color: LiveTvGuidePalette.textPrimary),
                if (!iconOnly) ...[
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: const TextStyle(
                      color: LiveTvGuidePalette.textPrimary,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
