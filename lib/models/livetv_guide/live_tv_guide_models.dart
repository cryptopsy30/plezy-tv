import 'package:flutter/material.dart';

/// Active presentation layer inside the persistent Live TV shell.
enum LiveTvOverlayMode {
  /// Guide-first entry view: live video box + program synopsis above the EPG grid.
  previewGuide,

  /// Clean full-screen live playback (with optional transient zap banner).
  fullscreen,

  /// Full-screen translucent EPG grid floated over full-screen live video.
  transparentEpg,

  /// Translucent left-edge channel & category switcher floated over live video.
  sideChannelList,

  /// Translucent bottom HUD with program progress, Up Next, recents, and quick actions.
  bottomInfoBar,

  /// Right-edge translucent quick settings drawer (opacity, blur, audio, subtitles, exit).
  quickSettings,
}

/// Built-in channel group categories shown in the guide sidebar and side drawer.
enum LiveTvGuideGroupKind { all, favorites, recent, server }

/// A selectable channel group in the Live TV sidebar / side drawer.
@immutable
class LiveTvGuideGroup {
  final String id;
  final String label;
  final LiveTvGuideGroupKind kind;
  final String? serverId;
  final String? dvrKey;
  final int channelCount;

  const LiveTvGuideGroup({
    required this.id,
    required this.label,
    required this.kind,
    this.serverId,
    this.dvrKey,
    this.channelCount = 0,
  });
}

/// Visual tokens for the dark slate translucent Live TV guide & overlays.
abstract final class LiveTvGuidePalette {
  static const Color backdrop = Color(0xFF0A0E17);
  static const Color surface = Color(0xFF111827);
  static const Color surfaceElevated = Color(0xFF1A2333);
  static const Color cellDefault = Color(0xFF141C2B);
  static const Color cellCurrent = Color(0xFF1B273D);
  static const Color cellFocused = Color(0xFF1E3A5F);
  static const Color accent = Color(0xFF38BDF8);
  static const Color liveRed = Color(0xFFE11D48);
  static const Color borderSubtle = Color(0x2EFFFFFF);
  static const Color textPrimary = Color(0xFFF8FAFC);
  static const Color textSecondary = Color(0xFF94A3B8);
  static const Color textMuted = Color(0xFF64748B);

  static Color scrim(double opacity) => backdrop.withValues(alpha: opacity.clamp(0.4, 0.96));
}
