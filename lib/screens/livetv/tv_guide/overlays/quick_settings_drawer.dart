import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../../focus/dpad_navigator.dart';
import '../../../../i18n/strings.g.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../mpv/mpv.dart';
import '../../../../widgets/app_icon.dart';
import '../../../../widgets/clickable_cursor.dart';
import '../widgets/channel_sort_label.dart';

/// Right-edge translucent quick settings drawer opened with Menu or from the Bottom Info Bar.
class QuickSettingsDrawer extends StatefulWidget {
  final double opacity;
  final bool enableBlur;
  final bool autoPreviewOnFocus;
  final LiveTvDefaultView defaultView;
  final LiveTvChannelSortOrder channelSortOrder;
  final bool startInLiveTvOnLaunch;
  final LiveTvRowDensity rowDensity;
  final LiveTvAccentPreset accentPreset;
  final LiveTvAspectMode aspectMode;
  final bool showChannelNumbers;
  final bool showChannelLogos;
  final bool? use24HourClock;
  final bool showClockOverlay;
  final bool showStatsOverlay;
  final bool isSleepTimerActive;
  final int timeshiftCacheMb;
  final int maxTimeshiftCacheMb;
  final Tracks tracks;
  final TrackSelection trackSelection;
  final ValueChanged<double> onOpacityChanged;
  final ValueChanged<bool> onBlurChanged;
  final ValueChanged<bool> onAutoPreviewChanged;
  final ValueChanged<LiveTvDefaultView> onDefaultViewChanged;
  final ValueChanged<LiveTvChannelSortOrder>? onChannelSortOrderChanged;
  final ValueChanged<bool>? onStartInLiveTvChanged;
  final ValueChanged<LiveTvRowDensity> onRowDensityChanged;
  final ValueChanged<LiveTvAccentPreset> onAccentPresetChanged;
  final VoidCallback onCycleAspectMode;
  final ValueChanged<bool> onShowChannelNumbersChanged;
  final ValueChanged<bool> onShowChannelLogosChanged;
  final ValueChanged<bool?> onUse24HourClockChanged;
  final ValueChanged<bool> onShowClockOverlayChanged;
  final ValueChanged<bool> onShowStatsOverlayChanged;
  final ValueChanged<int>? onTimeshiftCacheMbChanged;
  final ValueChanged<AudioTrack> onSelectAudioTrack;
  final ValueChanged<SubtitleTrack> onSelectSubtitleTrack;
  final VoidCallback onEnterPip;
  final VoidCallback? onEnterMultiview;
  final VoidCallback onOpenSleepTimer;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenGroupManager;
  final VoidCallback onOpenRemoteSettings;
  final VoidCallback? onOpenRecordings;
  final VoidCallback onOpenPreviewGuide;
  final VoidCallback onReloadGuide;
  final VoidCallback? onCheckForUpdates;
  final VoidCallback onExitLiveTv;
  final VoidCallback onClose;

  const QuickSettingsDrawer({
    super.key,
    required this.opacity,
    required this.enableBlur,
    required this.autoPreviewOnFocus,
    required this.defaultView,
    this.channelSortOrder = LiveTvChannelSortOrder.custom,
    this.startInLiveTvOnLaunch = false,
    required this.rowDensity,
    required this.accentPreset,
    required this.aspectMode,
    required this.showChannelNumbers,
    required this.showChannelLogos,
    required this.use24HourClock,
    required this.showClockOverlay,
    required this.showStatsOverlay,
    required this.isSleepTimerActive,
    this.timeshiftCacheMb = 64,
    this.maxTimeshiftCacheMb = 96,
    required this.tracks,
    required this.trackSelection,
    required this.onOpacityChanged,
    required this.onBlurChanged,
    required this.onAutoPreviewChanged,
    required this.onDefaultViewChanged,
    this.onChannelSortOrderChanged,
    this.onStartInLiveTvChanged,
    required this.onRowDensityChanged,
    required this.onAccentPresetChanged,
    required this.onCycleAspectMode,
    required this.onShowChannelNumbersChanged,
    required this.onShowChannelLogosChanged,
    required this.onUse24HourClockChanged,
    required this.onShowClockOverlayChanged,
    required this.onShowStatsOverlayChanged,
    this.onTimeshiftCacheMbChanged,
    required this.onSelectAudioTrack,
    required this.onSelectSubtitleTrack,
    required this.onEnterPip,
    this.onEnterMultiview,
    required this.onOpenSleepTimer,
    required this.onOpenSearch,
    required this.onOpenGroupManager,
    required this.onOpenRemoteSettings,
    this.onOpenRecordings,
    required this.onOpenPreviewGuide,
    required this.onReloadGuide,
    this.onCheckForUpdates,
    required this.onExitLiveTv,
    required this.onClose,
  });

  @override
  State<QuickSettingsDrawer> createState() => _QuickSettingsDrawerState();
}

class _QuickSettingsDrawerState extends State<QuickSettingsDrawer> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'quick_settings_drawer');
  final ScrollController _scrollController = ScrollController();
  final List<GlobalKey> _itemKeys = [];
  int _focusedIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void didUpdateWidget(covariant QuickSettingsDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final entryCount = _buildEntries().length;
    if (_itemKeys.length > entryCount) {
      _itemKeys.removeRange(entryCount, _itemKeys.length);
    }
    if (entryCount > 0) {
      _focusedIndex = _focusedIndex.clamp(0, entryCount - 1);
    } else {
      _focusedIndex = 0;
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  GlobalKey _itemKeyAt(int index) {
    while (_itemKeys.length <= index) {
      _itemKeys.add(GlobalKey());
    }
    return _itemKeys[index];
  }

  /// Scrolls [index] into the drawer viewport with vertical edge padding when
  /// its widget is mounted. Returns `settled: false` after a jump so a
  /// post-frame check can re-verify once variable-height `ListView.builder`
  /// layout updates `maxScrollExtent`.
  ({bool mounted, bool settled}) _scrollItemIntoViewNow(int index) {
    if (!_scrollController.hasClients || index < 0 || index >= _itemKeys.length) {
      return (mounted: false, settled: false);
    }
    final itemContext = _itemKeys[index].currentContext;
    final scrollableContext = _scrollController.position.context.notificationContext;
    if (itemContext == null || scrollableContext == null) {
      return (mounted: false, settled: false);
    }
    final itemBox = itemContext.findRenderObject() as RenderBox?;
    final viewportBox = scrollableContext.findRenderObject() as RenderBox?;
    if (itemBox == null || viewportBox == null || !itemBox.hasSize || !viewportBox.hasSize) {
      return (mounted: false, settled: false);
    }

    final itemTop = itemBox.localToGlobal(Offset.zero, ancestor: viewportBox).dy;
    final itemBottom = itemTop + itemBox.size.height;
    final viewportHeight = viewportBox.size.height;
    const edgePadding = 12.0;

    double? targetOffset;
    if (itemTop < edgePadding) {
      targetOffset = _scrollController.offset + itemTop - edgePadding;
    } else if (itemBottom > viewportHeight - edgePadding) {
      targetOffset = _scrollController.offset + (itemBottom - (viewportHeight - edgePadding));
    }

    if (targetOffset != null) {
      final clamped = targetOffset.clamp(0.0, _scrollController.position.maxScrollExtent);
      if ((clamped - _scrollController.offset).abs() > 0.5) {
        _scrollController.jumpTo(clamped);
        return (mounted: true, settled: false);
      }
      // If clamped at a stale lazy maxScrollExtent while the row is still
      // clipped past the viewport, allow a post-frame pass after layout expands.
      final stillClipped = itemTop < -0.5 || itemBottom > viewportHeight + 0.5;
      return (mounted: true, settled: !stillClipped);
    }
    return (mounted: true, settled: true);
  }

  void _ensureFocusedItemVisible(int index, {int remainingAttempts = 6, bool immediateAttempt = true}) {
    if (immediateAttempt && _scrollItemIntoViewNow(index).settled) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _focusedIndex != index || !_scrollController.hasClients) return;
      final status = _scrollItemIntoViewNow(index);
      if (status.settled || remainingAttempts <= 0) return;

      if (status.mounted) {
        _ensureFocusedItemVisible(index, remainingAttempts: remainingAttempts - 1, immediateAttempt: false);
        return;
      }

      // Target row is outside ListView's current cacheExtent (not yet built).
      // Estimate direction and stride from mounted rows so rapid D-pad repeats
      // across variable-height entries converge without stalling.
      int? firstMounted;
      int? lastMounted;
      double totalHeight = 0;
      int measuredCount = 0;
      for (var i = 0; i < _itemKeys.length; i++) {
        final ctx = _itemKeys[i].currentContext;
        if (ctx == null) continue;
        final box = ctx.findRenderObject() as RenderBox?;
        if (box == null || !box.hasSize) continue;
        firstMounted ??= i;
        lastMounted = i;
        totalHeight += box.size.height;
        measuredCount++;
      }

      final avgStride = measuredCount > 0 ? (totalHeight / measuredCount) : 56.0;
      final double targetOffset;
      if (lastMounted != null && index > lastMounted) {
        targetOffset = _scrollController.offset + (index - lastMounted) * avgStride;
      } else if (firstMounted != null && index < firstMounted) {
        targetOffset = _scrollController.offset - (firstMounted - index) * avgStride;
      } else {
        targetOffset = index * avgStride;
      }

      final clamped = targetOffset.clamp(0.0, _scrollController.position.maxScrollExtent);
      if ((clamped - _scrollController.offset).abs() > 0.5) {
        _scrollController.jumpTo(clamped);
      } else if (lastMounted == null || index <= lastMounted) {
        return;
      }

      _ensureFocusedItemVisible(index, remainingAttempts: remainingAttempts - 1, immediateAttempt: false);
    });
  }

  String _defaultViewLabel(LiveTvDefaultView view) => switch (view) {
    LiveTvDefaultView.bottomInfoBar => t.liveTvGuide.actionBottomInfo,
    LiveTvDefaultView.previewGuide => t.liveTvGuide.previewGuide,
    LiveTvDefaultView.transparentEpg => t.liveTvGuide.overlayGuide,
    LiveTvDefaultView.sideChannelList => t.liveTvGuide.channelList,
    LiveTvDefaultView.fullscreen => t.liveTvGuide.directFullScreen,
  };

  String _densityLabel(LiveTvRowDensity density) => switch (density) {
    LiveTvRowDensity.compact => t.liveTvGuide.densityCompact,
    LiveTvRowDensity.normal => t.liveTvGuide.densityNormal,
    LiveTvRowDensity.large => t.liveTvGuide.densityLarge,
  };

  String _accentLabel(LiveTvAccentPreset preset) => switch (preset) {
    LiveTvAccentPreset.monochrome => t.liveTvGuide.accentMonochrome,
    LiveTvAccentPreset.crimson => t.liveTvGuide.accentCrimson,
    LiveTvAccentPreset.amber => t.liveTvGuide.accentAmber,
    LiveTvAccentPreset.emerald => t.liveTvGuide.accentEmerald,
    LiveTvAccentPreset.cobalt => t.liveTvGuide.accentCobalt,
  };

  String _aspectLabel(LiveTvAspectMode mode) => switch (mode) {
    LiveTvAspectMode.fit => t.liveTvGuide.aspectFit,
    LiveTvAspectMode.fill => t.liveTvGuide.aspectFill,
    LiveTvAspectMode.stretch => t.liveTvGuide.aspectStretch,
    LiveTvAspectMode.ratio16x9 => '16:9',
    LiveTvAspectMode.ratio4x3 => '4:3',
  };

  String _clockFormatLabel(bool? use24h) => switch (use24h) {
    null => t.liveTvGuide.clockAuto,
    false => t.liveTvGuide.clock12h,
    true => t.liveTvGuide.clock24h,
  };

  void _cycleDefaultView(int delta) {
    const values = LiveTvDefaultView.values;
    final next = values[(widget.defaultView.index + delta) % values.length];
    widget.onDefaultViewChanged(next);
  }

  void _cycleChannelSort(int delta) {
    final onChanged = widget.onChannelSortOrderChanged;
    if (onChanged == null) return;
    onChanged(widget.channelSortOrder.step(delta));
  }

  void _cycleDensity(int delta) {
    const values = LiveTvRowDensity.values;
    final next = values[(widget.rowDensity.index + delta) % values.length];
    widget.onRowDensityChanged(next);
  }

  void _cycleAccent(int delta) {
    const values = LiveTvAccentPreset.values;
    final next = values[(widget.accentPreset.index + delta) % values.length];
    widget.onAccentPresetChanged(next);
  }

  void _cycleClockFormat() {
    final next = switch (widget.use24HourClock) {
      null => false,
      false => true,
      true => null,
    };
    widget.onUse24HourClockChanged(next);
  }

  void _cycleTimeshiftCache(int delta) {
    final onChanged = widget.onTimeshiftCacheMbChanged;
    if (onChanged == null) return;
    final options = widget.maxTimeshiftCacheMb <= 96 ? const [32, 64, 96] : const [128, 256, 384, 512];
    final currentIdx = options.indexWhere((mb) => mb >= widget.timeshiftCacheMb);
    final baseIdx = currentIdx < 0 ? options.length - 1 : currentIdx;
    final next = options[(baseIdx + delta) % options.length];
    onChanged(next);
  }

  List<_SettingsEntry> _buildEntries() {
    final audioTracks = widget.tracks.audio;
    final subtitleTracks = widget.tracks.subtitle;
    final currentAudio = widget.trackSelection.audio;
    final currentSub = widget.trackSelection.subtitle;

    return [
      _SettingsEntry(
        icon: Symbols.picture_in_picture_alt_rounded,
        title: t.liveTvGuide.pictureInPicture,
        subtitle: t.liveTvGuide.pictureInPictureSubtitle,
        onActivate: widget.onEnterPip,
      ),
      if (widget.onEnterMultiview != null)
        _SettingsEntry(
          icon: Symbols.splitscreen_rounded,
          title: t.liveTvGuide.multiview,
          subtitle: t.liveTvGuide.multiviewSubtitle,
          onActivate: widget.onEnterMultiview!,
        ),
      _SettingsEntry(
        icon: Symbols.home_rounded,
        title: t.liveTvGuide.defaultOpeningView,
        trailingText: _defaultViewLabel(widget.defaultView),
        onActivate: () => _cycleDefaultView(1),
        onStep: _cycleDefaultView,
      ),
      if (widget.onChannelSortOrderChanged != null)
        _SettingsEntry(
          icon: Symbols.sort_rounded,
          title: t.liveTvGuide.channelSort,
          trailingText: liveTvChannelSortLabel(widget.channelSortOrder),
          onActivate: () => _cycleChannelSort(1),
          onStep: _cycleChannelSort,
        ),
      if (widget.onStartInLiveTvChanged != null)
        _SettingsEntry(
          icon: Symbols.power_settings_new_rounded,
          title: t.liveTvGuide.startInLiveTvOnLaunch,
          subtitle: t.liveTvGuide.startInLiveTvSubtitle,
          toggleValue: widget.startInLiveTvOnLaunch,
          onActivate: () => widget.onStartInLiveTvChanged!(!widget.startInLiveTvOnLaunch),
        ),
      _SettingsEntry(
        icon: Symbols.aspect_ratio_rounded,
        title: t.liveTvGuide.aspectRatio,
        trailingText: _aspectLabel(widget.aspectMode),
        onActivate: widget.onCycleAspectMode,
      ),
      _SettingsEntry(
        icon: Symbols.bedtime_rounded,
        title: t.videoSettings.sleepTimer,
        trailingText: widget.isSleepTimerActive ? t.liveTvGuide.active : t.liveTvGuide.off,
        onActivate: widget.onOpenSleepTimer,
      ),
      if (audioTracks.isNotEmpty)
        _SettingsEntry(
          icon: Symbols.audiotrack_rounded,
          title: t.liveTvGuide.audioTrack,
          trailingText: currentAudio?.title ?? currentAudio?.language ?? audioTracks.first.id,
          onActivate: () {
            final idx = audioTracks.indexWhere((track) => track.id == currentAudio?.id);
            final next = audioTracks[(idx + 1) % audioTracks.length];
            widget.onSelectAudioTrack(next);
          },
        ),
      if (subtitleTracks.isNotEmpty)
        _SettingsEntry(
          icon: Symbols.subtitles_rounded,
          title: t.liveTvGuide.subtitles,
          trailingText: currentSub == null || currentSub.id == SubtitleTrack.off.id
              ? t.liveTvGuide.off
              : (currentSub.title ?? currentSub.language ?? currentSub.id),
          onActivate: () {
            final all = [SubtitleTrack.off, ...subtitleTracks];
            final idx = all.indexWhere((track) => track.id == (currentSub?.id ?? SubtitleTrack.off.id));
            final next = all[(idx + 1) % all.length];
            widget.onSelectSubtitleTrack(next);
          },
        ),
      _SettingsEntry(
        icon: Symbols.schedule_rounded,
        title: t.liveTvGuide.clockOverlay,
        toggleValue: widget.showClockOverlay,
        onActivate: () => widget.onShowClockOverlayChanged(!widget.showClockOverlay),
      ),
      _SettingsEntry(
        icon: Symbols.query_stats_rounded,
        title: t.liveTvGuide.streamStatsHud,
        toggleValue: widget.showStatsOverlay,
        onActivate: () => widget.onShowStatsOverlayChanged(!widget.showStatsOverlay),
      ),
      _SettingsEntry(
        icon: Symbols.opacity_rounded,
        title: t.liveTvGuide.guideOpacity,
        trailingText: '${(widget.opacity * 100).round()}%',
        onActivate: () {
          final next = widget.opacity >= 0.92 ? 0.55 : (widget.opacity + 0.1).clamp(0.45, 0.95);
          widget.onOpacityChanged(next);
        },
        onStep: (delta) => widget.onOpacityChanged((widget.opacity + delta * 0.05).clamp(0.45, 0.95)),
      ),
      _SettingsEntry(
        icon: Symbols.density_medium_rounded,
        title: t.liveTvGuide.rowDensity,
        trailingText: _densityLabel(widget.rowDensity),
        onActivate: () => _cycleDensity(1),
        onStep: _cycleDensity,
      ),
      _SettingsEntry(
        icon: Symbols.palette_rounded,
        title: t.liveTvGuide.accentColor,
        trailingText: _accentLabel(widget.accentPreset),
        trailingColor: widget.accentPreset.color,
        onActivate: () => _cycleAccent(1),
        onStep: _cycleAccent,
      ),
      _SettingsEntry(
        icon: Symbols.tag_rounded,
        title: t.liveTvGuide.showChannelNumbers,
        toggleValue: widget.showChannelNumbers,
        onActivate: () => widget.onShowChannelNumbersChanged(!widget.showChannelNumbers),
      ),
      _SettingsEntry(
        icon: Symbols.image_rounded,
        title: t.liveTvGuide.showChannelLogos,
        toggleValue: widget.showChannelLogos,
        onActivate: () => widget.onShowChannelLogosChanged(!widget.showChannelLogos),
      ),
      _SettingsEntry(
        icon: Symbols.access_time_rounded,
        title: t.liveTvGuide.clockFormat,
        trailingText: _clockFormatLabel(widget.use24HourClock),
        onActivate: _cycleClockFormat,
      ),
      _SettingsEntry(
        icon: Symbols.visibility_rounded,
        title: t.liveTvGuide.autoPreviewOnFocus,
        subtitle: t.liveTvGuide.autoPreviewSubtitle,
        toggleValue: widget.autoPreviewOnFocus,
        onActivate: () => widget.onAutoPreviewChanged(!widget.autoPreviewOnFocus),
      ),
      _SettingsEntry(
        icon: Symbols.blur_on_rounded,
        title: t.liveTvGuide.frostedBlur,
        subtitle: t.liveTvGuide.frostedBlurSubtitle,
        toggleValue: widget.enableBlur,
        onActivate: () => widget.onBlurChanged(!widget.enableBlur),
      ),
      if (widget.onTimeshiftCacheMbChanged != null)
        _SettingsEntry(
          icon: Symbols.history_toggle_off_rounded,
          title: t.liveTvGuide.timeshiftBuffer,
          trailingText: t.liveTvGuide.timeshiftBufferValue(mb: widget.timeshiftCacheMb),
          onActivate: () => _cycleTimeshiftCache(1),
          onStep: _cycleTimeshiftCache,
        ),
      if (widget.onOpenRecordings != null)
        _SettingsEntry(
          icon: Symbols.fiber_manual_record_rounded,
          title: t.liveTv.recordings,
          onActivate: widget.onOpenRecordings!,
        ),
      _SettingsEntry(icon: Symbols.search_rounded, title: t.liveTvGuide.searchGuide, onActivate: widget.onOpenSearch),
      _SettingsEntry(
        icon: Symbols.folder_managed_rounded,
        title: t.liveTvGuide.manageGroupsAndChannels,
        onActivate: widget.onOpenGroupManager,
      ),
      _SettingsEntry(
        icon: Symbols.settings_remote_rounded,
        title: t.liveTvGuide.remoteAndKeys,
        onActivate: widget.onOpenRemoteSettings,
      ),
      _SettingsEntry(
        icon: Symbols.featured_video_rounded,
        title: t.liveTvGuide.previewGuide,
        onActivate: widget.onOpenPreviewGuide,
      ),
      _SettingsEntry(icon: Symbols.refresh_rounded, title: t.liveTv.reloadGuide, onActivate: widget.onReloadGuide),
      if (widget.onCheckForUpdates != null)
        _SettingsEntry(
          icon: Symbols.system_update_rounded,
          title: t.settings.checkForUpdates,
          onActivate: widget.onCheckForUpdates!,
        ),
      _SettingsEntry(
        icon: Symbols.exit_to_app_rounded,
        title: t.liveTvGuide.exitLiveTv,
        destructive: true,
        onActivate: widget.onExitLiveTv,
      ),
    ];
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final entries = _buildEntries();

    if (key.isBackKey && event is KeyDownEvent) {
      widget.onClose();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown && _focusedIndex < entries.length - 1) {
      setState(() => _focusedIndex++);
      _ensureFocusedItemVisible(_focusedIndex);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && _focusedIndex > 0) {
      setState(() => _focusedIndex--);
      _ensureFocusedItemVisible(_focusedIndex);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      final entry = entries[_focusedIndex.clamp(0, entries.length - 1)];
      if (entry.onStep != null) {
        entry.onStep!(-1);
      } else if (event is KeyDownEvent) {
        widget.onClose();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      final entry = entries[_focusedIndex.clamp(0, entries.length - 1)];
      entry.onStep?.call(1);
      return KeyEventResult.handled;
    }
    if (key.isSelectKey && event is KeyDownEvent && entries.isNotEmpty) {
      entries[_focusedIndex.clamp(0, entries.length - 1)].onActivate();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final entries = _buildEntries();
    final accent = widget.accentPreset.color;
    final drawerWidth = math.min(370.0, MediaQuery.sizeOf(context).width * 0.9);
    Widget panel = Container(
      width: drawerWidth,
      height: double.infinity,
      decoration: BoxDecoration(
        color: LiveTvGuidePalette.scrim(widget.opacity),
        border: const Border(left: BorderSide(color: LiveTvGuidePalette.borderSubtle)),
      ),
      child: SafeArea(
        left: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(18, 16, 16, 14),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: LiveTvGuidePalette.borderSubtle)),
              ),
              child: Row(
                children: [
                  AppIcon(Symbols.tune_rounded, size: 20, color: accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      t.liveTvGuide.quickSettings,
                      style: const TextStyle(
                        color: LiveTvGuidePalette.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                controller: _scrollController,
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  final focused = index == _focusedIndex.clamp(0, entries.length - 1);
                  return KeyedSubtree(
                    key: _itemKeyAt(index),
                    child: ClickableCursor(
                      child: GestureDetector(
                        onTap: () {
                          setState(() => _focusedIndex = index);
                          _ensureFocusedItemVisible(index);
                          entry.onActivate();
                        },
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                          decoration: BoxDecoration(
                            color: focused ? LiveTvGuidePalette.cellFocused : Colors.transparent,
                            borderRadius: const BorderRadius.all(Radius.circular(10)),
                            border: Border.fromBorderSide(
                              BorderSide(color: focused ? accent : Colors.transparent, width: 1.5),
                            ),
                          ),
                          child: Row(
                            children: [
                              AppIcon(
                                entry.icon,
                                size: 18,
                                color: entry.destructive
                                    ? LiveTvGuidePalette.liveRed
                                    : focused
                                    ? accent
                                    : LiveTvGuidePalette.textSecondary,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      entry.title,
                                      style: TextStyle(
                                        color: entry.destructive
                                            ? LiveTvGuidePalette.liveRed
                                            : LiveTvGuidePalette.textPrimary,
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (entry.subtitle != null) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        entry.subtitle!,
                                        style: const TextStyle(color: LiveTvGuidePalette.textMuted, fontSize: 11),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (entry.toggleValue != null)
                                Switch(
                                  value: entry.toggleValue!,
                                  activeThumbColor: accent,
                                  onChanged: (_) => entry.onActivate(),
                                )
                              else if (entry.trailingText != null)
                                Text(
                                  entry.trailingText!,
                                  style: TextStyle(
                                    color: entry.trailingColor ?? accent,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                            ],
                          ),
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
          Align(alignment: Alignment.centerRight, child: panel),
        ],
      ),
    );
  }
}

class _SettingsEntry {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? trailingText;
  final Color? trailingColor;
  final bool? toggleValue;
  final bool destructive;
  final VoidCallback onActivate;
  final ValueChanged<int>? onStep;

  const _SettingsEntry({
    required this.icon,
    required this.title,
    required this.onActivate,
    this.subtitle,
    this.trailingText,
    this.trailingColor,
    this.toggleValue,
    this.destructive = false,
    this.onStep,
  });
}
