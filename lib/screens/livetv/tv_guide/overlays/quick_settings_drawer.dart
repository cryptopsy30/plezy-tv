import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../../focus/dpad_navigator.dart';
import '../../../../i18n/strings.g.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../mpv/mpv.dart';
import '../../../../widgets/app_icon.dart';

/// Right-edge translucent quick settings drawer opened with Menu or from the Bottom Info Bar.
class QuickSettingsDrawer extends StatefulWidget {
  final double opacity;
  final bool enableBlur;
  final bool autoPreviewOnFocus;
  final Tracks tracks;
  final TrackSelection trackSelection;
  final ValueChanged<double> onOpacityChanged;
  final ValueChanged<bool> onBlurChanged;
  final ValueChanged<bool> onAutoPreviewChanged;
  final ValueChanged<AudioTrack> onSelectAudioTrack;
  final ValueChanged<SubtitleTrack> onSelectSubtitleTrack;
  final VoidCallback onOpenPreviewGuide;
  final VoidCallback onReloadGuide;
  final VoidCallback onExitLiveTv;
  final VoidCallback onClose;

  const QuickSettingsDrawer({
    super.key,
    required this.opacity,
    required this.enableBlur,
    required this.autoPreviewOnFocus,
    required this.tracks,
    required this.trackSelection,
    required this.onOpacityChanged,
    required this.onBlurChanged,
    required this.onAutoPreviewChanged,
    required this.onSelectAudioTrack,
    required this.onSelectSubtitleTrack,
    required this.onOpenPreviewGuide,
    required this.onReloadGuide,
    required this.onExitLiveTv,
    required this.onClose,
  });

  @override
  State<QuickSettingsDrawer> createState() => _QuickSettingsDrawerState();
}

class _QuickSettingsDrawerState extends State<QuickSettingsDrawer> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'quick_settings_drawer');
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

  List<_SettingsEntry> _buildEntries() {
    final audioTracks = widget.tracks.audio;
    final subtitleTracks = widget.tracks.subtitle;
    final currentAudio = widget.trackSelection.audio;
    final currentSub = widget.trackSelection.subtitle;

    return [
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
        icon: Symbols.featured_video_rounded,
        title: t.liveTvGuide.previewGuide,
        onActivate: widget.onOpenPreviewGuide,
      ),
      _SettingsEntry(icon: Symbols.refresh_rounded, title: t.liveTv.reloadGuide, onActivate: widget.onReloadGuide),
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
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && _focusedIndex > 0) {
      setState(() => _focusedIndex--);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      final entry = entries[_focusedIndex.clamp(0, entries.length - 1)];
      if (entry.onStep != null) {
        entry.onStep!(-1);
      } else {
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
    Widget panel = Container(
      width: 340,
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
                  const AppIcon(Symbols.tune_rounded, size: 20, color: LiveTvGuidePalette.accent),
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
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  final focused = index == _focusedIndex.clamp(0, entries.length - 1);
                  return GestureDetector(
                    onTap: () {
                      setState(() => _focusedIndex = index);
                      entry.onActivate();
                    },
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      decoration: BoxDecoration(
                        color: focused ? LiveTvGuidePalette.cellFocused : Colors.transparent,
                        borderRadius: const BorderRadius.all(Radius.circular(10)),
                        border: Border.fromBorderSide(
                          BorderSide(color: focused ? LiveTvGuidePalette.accent : Colors.transparent, width: 1.5),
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
                                ? LiveTvGuidePalette.accent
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
                                    fontSize: 14,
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
                              activeThumbColor: LiveTvGuidePalette.accent,
                              onChanged: (_) => entry.onActivate(),
                            )
                          else if (entry.trailingText != null)
                            Text(
                              entry.trailingText!,
                              style: const TextStyle(
                                color: LiveTvGuidePalette.accent,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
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
    this.toggleValue,
    this.destructive = false,
    this.onStep,
  });
}
