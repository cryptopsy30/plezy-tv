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

/// Visual tokens aligned with Plezy's monochrome black / OLED theme.
abstract final class LiveTvGuidePalette {
  static const Color backdrop = Color(0xFF000000);
  static const Color surface = Color(0xFF0D0D0F);
  static const Color surfaceElevated = Color(0xFF1A1A1D);
  static const Color cellDefault = Color(0xFF0E0E10);
  static const Color cellCurrent = Color(0xFF18181B);
  static const Color cellFocused = Color(0xFF27272B);
  static const Color accent = Color(0xFFEDEDED);
  static const Color liveRed = Color(0xFFE53935);
  static const Color borderSubtle = Color(0x1FFFFFFF);
  static const Color textPrimary = Color(0xFFEDEDED);
  static const Color textSecondary = Color(0x99EDEDED);
  static const Color textMuted = Color(0x66EDEDED);

  static Color scrim(double opacity) => backdrop.withValues(alpha: opacity.clamp(0.4, 0.96));
}
