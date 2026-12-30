import 'package:flutter/material.dart';

import '../livetv_channel.dart';
import '../livetv_program.dart';

/// Active presentation layer inside the persistent Live TV shell.
enum LiveTvOverlayMode {
  /// Guide-first entry view: live video box + program synopsis above the EPG grid.
  previewGuide,

  /// Clean full-screen live playback (with optional transient zap banner / HUD).
  fullscreen,

  /// Full-screen translucent EPG grid floated over full-screen live video.
  transparentEpg,

  /// Translucent left-edge channel & category switcher floated over live video.
  sideChannelList,

  /// Translucent bottom HUD with program progress, Up Next, recents, and quick actions.
  bottomInfoBar,

  /// Right-edge translucent quick settings drawer (appearance, tracks, exit, etc.).
  quickSettings,

  /// Universal channel & EPG program search overlay.
  search,

  /// Custom local groups, hidden channels, and channel reordering manager.
  groupManager,

  /// Remote control & keyboard action remapping overlay.
  remoteSettings,

  /// Scheduled Plex DVR recordings & recording rules overlay.
  recordings,

  /// Multi-channel split-screen Multiview (2-up to 4-up) with focus-follows-audio.
  multiview,
}

/// Configurable opening view when first entering the Live TV section.
enum LiveTvDefaultView {
  bottomInfoBar,
  previewGuide,
  transparentEpg,
  sideChannelList,
  fullscreen;

  LiveTvOverlayMode toOverlayMode() => switch (this) {
    LiveTvDefaultView.bottomInfoBar => LiveTvOverlayMode.bottomInfoBar,
    LiveTvDefaultView.previewGuide => LiveTvOverlayMode.previewGuide,
    LiveTvDefaultView.transparentEpg => LiveTvOverlayMode.transparentEpg,
    LiveTvDefaultView.sideChannelList => LiveTvOverlayMode.sideChannelList,
    LiveTvDefaultView.fullscreen => LiveTvOverlayMode.fullscreen,
  };

  static LiveTvDefaultView fromStorage(String? value) {
    for (final v in values) {
      if (v.name == value) return v;
    }
    return LiveTvDefaultView.bottomInfoBar;
  }
}

/// EPG row height & typography density preset.
enum LiveTvRowDensity {
  compact(rowHeight: 50, titleFontSize: 12, subtitleFontSize: 10),
  normal(rowHeight: 62, titleFontSize: 13, subtitleFontSize: 11),
  large(rowHeight: 76, titleFontSize: 15, subtitleFontSize: 12);

  final double rowHeight;
  final double titleFontSize;
  final double subtitleFontSize;

  const LiveTvRowDensity({required this.rowHeight, required this.titleFontSize, required this.subtitleFontSize});

  static LiveTvRowDensity fromStorage(String? value) {
    for (final v in values) {
      if (v.name == value) return v;
    }
    return LiveTvRowDensity.normal;
  }
}

/// Selectable accent preset for Live TV focus rings & highlights.
/// Defaults to Plezy's monochrome white/silver (`#EDEDED`).
enum LiveTvAccentPreset {
  monochrome(Color(0xFFEDEDED)),
  crimson(Color(0xFFEF4444)),
  amber(Color(0xFFF59E0B)),
  emerald(Color(0xFF10B981)),
  cobalt(Color(0xFF60A5FA));

  final Color color;

  const LiveTvAccentPreset(this.color);

  static LiveTvAccentPreset fromStorage(String? value) {
    for (final v in values) {
      if (v.name == value) return v;
    }
    return LiveTvAccentPreset.monochrome;
  }
}

/// Live video aspect ratio & zoom modes.
enum LiveTvAspectMode {
  fit,
  fill,
  stretch,
  ratio16x9,
  ratio4x3;

  LiveTvAspectMode get next => values[(index + 1) % values.length];
}

/// Persistent channel sort order applied across Live TV guide views and zapping.
enum LiveTvChannelSortOrder {
  /// Preserves user-defined manual ordering (falling back to numeric channel order).
  custom,

  /// Ascending numeric channel order (e.g. 2.1, 4.1, 10.1), ignoring manual order.
  number,

  /// Alphabetical A–Z by channel display name.
  nameAsc,

  /// Alphabetical Z–A by channel display name.
  nameDesc,

  /// Recently watched channels pinned to the top in watch-recency order,
  /// followed by remaining channels in their existing order.
  recent;

  LiveTvChannelSortOrder step(int delta) => values[(index + delta) % values.length];

  static LiveTvChannelSortOrder fromStorage(String? value) {
    for (final v in values) {
      if (v.name == value) return v;
    }
    return LiveTvChannelSortOrder.custom;
  }
}

/// Split-screen layout geometry presets for Phase 4 Multiview.
enum LiveTvMultiviewLayout {
  sideBySide(2),
  oneBigTwoSmall(3),
  oneBigThreeSmall(4),
  grid2x2(4);

  /// Maximum visible panes in this layout.
  final int maxPanes;

  const LiveTvMultiviewLayout(this.maxPanes);

  /// Cycle layouts matching or expanding from the active pane count.
  LiveTvMultiviewLayout nextForPaneCount(int paneCount) {
    final candidates = [if (paneCount <= 2) sideBySide, if (paneCount <= 3) oneBigTwoSmall, oneBigThreeSmall, grid2x2];
    final idx = candidates.indexOf(this);
    if (idx < 0) return candidates.first;
    return candidates[(idx + 1) % candidates.length];
  }

  /// Compute exact non-overlapping logical rects inside [bounds] (with thin
  /// [gap] dividers between panes) so Flutter borders and native video surfaces
  /// share identical pixel coordinates across Windows & Android.
  List<Rect> computePaneRects(Rect bounds, int paneCount, {double gap = 3.0}) {
    final count = paneCount.clamp(1, 4);
    if (count == 1) return [bounds];

    final l = bounds.left;
    final t = bounds.top;
    final w = bounds.width;
    final h = bounds.height;
    final halfW = (w - gap) / 2.0;
    final halfH = (h - gap) / 2.0;

    if (count == 2) {
      // Portrait phone stacks 2-up vertically; landscape/TV/desktop splits side-by-side.
      if (h > w * 1.15) {
        return [Rect.fromLTWH(l, t, w, halfH), Rect.fromLTWH(l, t + halfH + gap, w, halfH)];
      }
      return [Rect.fromLTWH(l, t, halfW, h), Rect.fromLTWH(l + halfW + gap, t, halfW, h)];
    }

    if (this == LiveTvMultiviewLayout.grid2x2 || (count == 4 && this == LiveTvMultiviewLayout.sideBySide)) {
      return [
        Rect.fromLTWH(l, t, halfW, halfH),
        Rect.fromLTWH(l + halfW + gap, t, halfW, halfH),
        Rect.fromLTWH(l, t + halfH + gap, halfW, halfH),
        if (count >= 4) Rect.fromLTWH(l + halfW + gap, t + halfH + gap, halfW, halfH),
      ];
    }

    // L-layouts: 1 Large primary pane on the left (~67% width) + 2 or 3 stacked on the right.
    final rightCount = count - 1;
    final primaryW = (w - gap) * 0.67;
    final sideW = w - gap - primaryW;
    final sideH = (h - gap * (rightCount - 1)) / rightCount;
    return [
      Rect.fromLTWH(l, t, primaryW, h),
      for (var i = 0; i < rightCount; i++) Rect.fromLTWH(l + primaryW + gap, t + i * (sideH + gap), sideW, sideH),
    ];
  }
}

/// Dynamic EPG genre smart groups inferred from airing program metadata.
enum LiveTvSmartGenre {
  sports,
  news,
  movies,
  kids,
  entertainment;

  String get groupId => 'genre:$name';

  bool matchesProgram(LiveTvProgram program) {
    final normalizedTags = program.genres.map((g) => g.toLowerCase()).toList(growable: false);
    final programType = (program.type ?? '').toLowerCase();
    bool hasAny(List<String> keywords) {
      for (final tag in normalizedTags) {
        for (final kw in keywords) {
          if (tag.contains(kw)) return true;
        }
      }
      return false;
    }

    return switch (this) {
      LiveTvSmartGenre.sports => hasAny(const [
        'sport',
        'football',
        'basketball',
        'baseball',
        'hockey',
        'soccer',
        'golf',
        'tennis',
        'racing',
        'wrestling',
        'mma',
        'boxing',
      ]),
      LiveTvSmartGenre.news => hasAny(const [
        'news',
        'public affairs',
        'weather',
        'politics',
        'business',
        'newsmagazine',
      ]),
      LiveTvSmartGenre.movies => programType == 'movie' || hasAny(const ['movie', 'film', 'cinema']),
      LiveTvSmartGenre.kids => hasAny(const ['kid', 'children', 'animation', 'cartoon', 'family', 'anime']),
      LiveTvSmartGenre.entertainment => hasAny(const [
        'comedy',
        'drama',
        'reality',
        'talk',
        'variety',
        'music',
        'game show',
        'entertainment',
        'sci-fi',
        'action',
        'thriller',
        'documentary',
      ]),
    };
  }
}

/// Built-in and user-defined channel group categories shown in the sidebar & side drawer.
enum LiveTvGuideGroupKind { all, favorites, recent, genre, custom, server }

/// A selectable channel group in the Live TV sidebar / side drawer.
@immutable
class LiveTvGuideGroup {
  final String id;
  final String label;
  final LiveTvGuideGroupKind kind;
  final String? serverId;
  final String? dvrKey;
  final LiveTvSmartGenre? smartGenre;
  final int channelCount;

  const LiveTvGuideGroup({
    required this.id,
    required this.label,
    required this.kind,
    this.serverId,
    this.dvrKey,
    this.smartGenre,
    this.channelCount = 0,
  });
}

/// User-created local channel group persisted via [LiveTvHistoryStore].
@immutable
class LiveTvCustomGroup {
  final String id;
  final String name;
  final List<String> channelScopeKeys;

  const LiveTvCustomGroup({required this.id, required this.name, this.channelScopeKeys = const []});

  String get groupId => 'custom:$id';

  LiveTvCustomGroup copyWith({String? name, List<String>? channelScopeKeys}) {
    return LiveTvCustomGroup(
      id: id,
      name: name ?? this.name,
      channelScopeKeys: channelScopeKeys ?? this.channelScopeKeys,
    );
  }

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'channels': channelScopeKeys};

  static LiveTvCustomGroup? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString().trim();
    final name = raw['name']?.toString().trim();
    if (id == null || id.isEmpty || name == null || name.isEmpty) return null;
    final rawChannels = raw['channels'] as List?;
    final channels = rawChannels == null
        ? const <String>[]
        : rawChannels.map((e) => e.toString()).where((s) => s.isNotEmpty).toList(growable: false);
    return LiveTvCustomGroup(id: id, name: name, channelScopeKeys: channels);
  }
}

/// Search match returned by universal channel & EPG search.
@immutable
class LiveTvSearchHit {
  final LiveTvChannel channel;
  final LiveTvProgram? program;
  final bool isLiveMatch;

  const LiveTvSearchHit({required this.channel, this.program, required this.isLiveMatch});
}

/// Persisted reminder or auto-switch alarm for an upcoming EPG airing.
@immutable
class LiveTvProgramReminder {
  final String id;
  final String channelScopeKey;
  final String channelName;
  final String? channelNumber;
  final String programTitle;

  /// Airing start time in epoch seconds.
  final int beginsAt;

  /// Optional airing end time in epoch seconds.
  final int? endsAt;

  /// When true, automatically tunes the channel after a 10-second countdown.
  final bool autoSwitch;

  const LiveTvProgramReminder({
    required this.id,
    required this.channelScopeKey,
    required this.channelName,
    this.channelNumber,
    required this.programTitle,
    required this.beginsAt,
    this.endsAt,
    this.autoSwitch = false,
  });

  /// Stable composite identifier linking an EPG cell to its reminder.
  static String keyFor(String channelScopeKey, int beginsAt, String programTitle) =>
      '$channelScopeKey::$beginsAt::${programTitle.trim().toLowerCase()}';

  LiveTvProgramReminder copyWith({bool? autoSwitch}) => LiveTvProgramReminder(
    id: id,
    channelScopeKey: channelScopeKey,
    channelName: channelName,
    channelNumber: channelNumber,
    programTitle: programTitle,
    beginsAt: beginsAt,
    endsAt: endsAt,
    autoSwitch: autoSwitch ?? this.autoSwitch,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'channelScopeKey': channelScopeKey,
    'channelName': channelName,
    if (channelNumber != null) 'channelNumber': channelNumber,
    'programTitle': programTitle,
    'beginsAt': beginsAt,
    if (endsAt != null) 'endsAt': endsAt,
    'autoSwitch': autoSwitch,
  };

  static LiveTvProgramReminder? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString().trim();
    final channelScopeKey = raw['channelScopeKey']?.toString().trim();
    final channelName = raw['channelName']?.toString().trim();
    final programTitle = raw['programTitle']?.toString().trim();
    final beginsAt = raw['beginsAt'] is num ? (raw['beginsAt'] as num).toInt() : int.tryParse('${raw['beginsAt']}');
    if (id == null ||
        id.isEmpty ||
        channelScopeKey == null ||
        channelScopeKey.isEmpty ||
        channelName == null ||
        channelName.isEmpty ||
        programTitle == null ||
        programTitle.isEmpty ||
        beginsAt == null) {
      return null;
    }
    final rawEndsAt = raw['endsAt'];
    final endsAt = rawEndsAt is num ? rawEndsAt.toInt() : int.tryParse('$rawEndsAt');
    return LiveTvProgramReminder(
      id: id,
      channelScopeKey: channelScopeKey,
      channelName: channelName,
      channelNumber: raw['channelNumber']?.toString(),
      programTitle: programTitle,
      beginsAt: beginsAt,
      endsAt: endsAt,
      autoSwitch: raw['autoSwitch'] == true,
    );
  }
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
