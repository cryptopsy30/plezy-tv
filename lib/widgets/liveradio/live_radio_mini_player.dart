import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../focus/focusable_action_bar.dart';
import '../../focus/focusable_wrapper.dart';
import '../../i18n/strings.g.dart';
import '../../models/liveradio/live_radio_models.dart';
import '../../navigation/profile_navigation_scope.dart';
import '../../services/music/music_playback_service.dart';
import '../../theme/mono_motion.dart';
import '../../theme/mono_tokens.dart';
import '../../utils/platform_detector.dart';
import '../music/mini_player.dart';
import '../overlay_sheet.dart';
import 'live_radio_station_artwork.dart';

/// Lightweight navigation bridge between [LiveRadioMiniPlayerOverlay] (which
/// can sit above the profile navigator) and [MainScreen].
class LiveRadioNavigation {
  LiveRadioNavigation._();

  static VoidCallback? _opener;

  /// True while [MainScreen] is at the root route with the Live Radio tab
  /// actively visible, so the floating overlay yields to the screen's own
  /// Now Playing deck / bottom bar.
  static final ValueNotifier<bool> isLiveRadioTabVisible = ValueNotifier<bool>(false);

  static void registerOpener(VoidCallback opener) {
    _opener = opener;
  }

  static void unregisterOpener(VoidCallback opener) {
    if (identical(_opener, opener)) {
      _opener = null;
    }
  }

  static void setLiveRadioTabVisible(bool visible) {
    if (isLiveRadioTabVisible.value == visible) return;
    isLiveRadioTabVisible.value = visible;
  }

  static void open(BuildContext context) {
    final nav = ProfileNavigationScope.maybeOf(context)?.navigatorKey.currentState;
    nav?.popUntil((route) => route.isFirst);
    _opener?.call();
  }
}

/// Compact floating mini-player card for non-TV layouts when a Live Radio
/// session is active and no Music track is currently playing.
class LiveRadioMiniPlayerOverlay extends StatefulWidget {
  final VoidCallback? onTap;

  const LiveRadioMiniPlayerOverlay({super.key, this.onTap});

  @override
  State<LiveRadioMiniPlayerOverlay> createState() => _LiveRadioMiniPlayerOverlayState();
}

class _LiveRadioMiniPlayerOverlayState extends State<LiveRadioMiniPlayerOverlay> {
  static const double _cardHeight = 64;
  static final ValueNotifier<bool> _noSuppression = ValueNotifier<bool>(false);

  RadioStation? _lastStation;
  bool _dismissed = false;

  void _handleStop(LiveRadioPlaybackController playback) {
    setState(() => _dismissed = true);
    unawaited(playback.stop());
  }

  @override
  Widget build(BuildContext context) {
    if (PlatformDetector.isTV()) return const SizedBox.shrink();

    final playback = context.watch<LiveRadioPlaybackController?>();
    final discovery = context.watch<LiveRadioDiscoveryController?>();
    final musicTrack = context.select<MusicPlaybackService?, Object?>((s) => s?.currentTrack);

    final activeStation = (playback != null && playback.hasActiveSession) ? playback.currentStation : null;
    if (activeStation == null) {
      _dismissed = false;
    } else if (_lastStation != null && activeStation.id != _lastStation!.id) {
      _dismissed = false;
    }
    if (activeStation != null) {
      _lastStation = activeStation;
    }

    if (_lastStation == null || playback == null) return const SizedBox.shrink();

    final suppress = context.read<MusicUiRouteObserver?>()?.suppress ?? _noSuppression;
    final openSheets = OverlaySheetController.openSheetCount;
    final tabVisible = LiveRadioNavigation.isLiveRadioTabVisible;

    return ListenableBuilder(
      listenable: Listenable.merge([suppress, openSheets, tabVisible]),
      builder: (context, _) {
        final hideForActiveTab = widget.onTap == null && tabVisible.value;
        final hasSession =
            activeStation != null && musicTrack == null && !suppress.value && !hideForActiveTab && !_dismissed;
        final visible = hasSession && openSheets.value == 0;
        final useSideNav = PlatformDetector.shouldUseSideNavigation(context);

        final Widget child = visible
            ? _LiveRadioMiniPlayerCard(
                key: const ValueKey('live_radio_mini_player_card'),
                station: activeStation,
                nowPlaying: playback.currentNowPlaying ?? activeStation.nowPlaying,
                isPlaying: playback.isPlaying,
                isLoading: playback.status == LiveRadioPlaybackStatus.loading,
                discovery: discovery,
                onTap: widget.onTap ?? () => LiveRadioNavigation.open(context),
                onPlayPause: () => unawaited(playback.togglePlayPause()),
                onStop: () => _handleStop(playback),
              )
            : const SizedBox.shrink(key: ValueKey('live_radio_mini_player_hidden'));

        final switcher = AnimatedSwitcher(
          duration: MonoMotion.shape(context),
          switchInCurve: MonoMotion.emphasized,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(begin: const Offset(0, 0.4), end: Offset.zero).animate(animation),
              child: child,
            ),
          ),
          child: child,
        );

        if (useSideNav) {
          return Stack(children: [Positioned(right: 16, bottom: 16, width: 380, child: switcher)]);
        }

        final (bottomInset, startInset) = context.select<MiniPlayerInsetController?, (double, double)>(
          (c) => (c?.bottomInset ?? 0, c?.startInset ?? 0),
        );
        final padding = MediaQuery.paddingOf(context);
        final isLtr = Directionality.of(context) == TextDirection.ltr;
        final safeStart = isLtr ? padding.left : padding.right;
        final safeEnd = isLtr ? padding.right : padding.left;
        final start = startInset > safeStart ? startInset : safeStart;
        final bottom = 12 + (bottomInset > 0 ? bottomInset : padding.bottom);

        return Stack(
          children: [
            AnimatedPositionedDirectional(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              start: 12 + start,
              end: 12 + safeEnd,
              bottom: bottom,
              child: switcher,
            ),
          ],
        );
      },
    );
  }
}

class _LiveRadioMiniPlayerCard extends StatefulWidget {
  final RadioStation station;
  final RadioNowPlaying? nowPlaying;
  final bool isPlaying;
  final bool isLoading;
  final LiveRadioDiscoveryController? discovery;
  final VoidCallback onTap;
  final VoidCallback onPlayPause;
  final VoidCallback onStop;

  const _LiveRadioMiniPlayerCard({
    super.key,
    required this.station,
    required this.nowPlaying,
    required this.isPlaying,
    required this.isLoading,
    required this.discovery,
    required this.onTap,
    required this.onPlayPause,
    required this.onStop,
  });

  @override
  State<_LiveRadioMiniPlayerCard> createState() => _LiveRadioMiniPlayerCardState();
}

class _LiveRadioMiniPlayerCardState extends State<_LiveRadioMiniPlayerCard> {
  final _detailsFocusNode = FocusNode(debugLabel: 'live_radio_mini_player_details');
  final _transportKey = GlobalKey<FocusableActionBarState>();

  @override
  void dispose() {
    _detailsFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tk = tokens(context);
    final subtitle = widget.isLoading
        ? t.liveRadio.buffering
        : (widget.nowPlaying != null && widget.nowPlaying!.displayTitle.isNotEmpty)
        ? widget.nowPlaying!.displayTitle
        : widget.station.region;
    final cardRadius = BorderRadius.all(Radius.circular(tk.radiusLg));

    Widget card = Material(
      color: tk.surface,
      clipBehavior: Clip.antiAlias,
      borderRadius: cardRadius,
      child: InkWell(
        canRequestFocus: false,
        mouseCursor: SystemMouseCursors.click,
        onTap: widget.onTap,
        child: SizedBox(
          height: _LiveRadioMiniPlayerOverlayState._cardHeight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Expanded(
                  child: FocusableWrapper(
                    focusNode: _detailsFocusNode,
                    onSelect: widget.onTap,
                    onNavigateRight: () => _transportKey.currentState?.requestFocusOnFirst(),
                    semanticLabel: widget.station.name,
                    semanticValue: subtitle.isNotEmpty ? subtitle : null,
                    descendantsAreFocusable: false,
                    disableScale: true,
                    useBackgroundFocus: true,
                    borderRadius: tk.radiusLg,
                    child: Row(
                      children: [
                        LiveRadioStationArtwork(
                          station: widget.station,
                          discovery: widget.discovery,
                          size: 48,
                          borderRadius: tk.radiusSm,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.station.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: tk.text),
                              ),
                              if (subtitle.isNotEmpty)
                                Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12, color: tk.textMuted),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                FocusableActionBar(
                  key: _transportKey,
                  onNavigateLeft: _detailsFocusNode.requestFocus,
                  actions: [
                    FocusableAction(
                      debugLabel: 'radio_mini_play_pause',
                      icon: widget.isPlaying ? Symbols.pause_rounded : Symbols.play_arrow_rounded,
                      iconColor: tk.text,
                      tooltip: widget.isPlaying ? t.common.pause : t.common.play,
                      onPressed: widget.onPlayPause,
                    ),
                    FocusableAction(
                      debugLabel: 'radio_mini_stop',
                      icon: Symbols.close_rounded,
                      iconColor: tk.textMuted,
                      iconSize: 20,
                      tooltip: t.liveRadio.stopPlayback,
                      onPressed: widget.onStop,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    card = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: cardRadius,
        border: Border.fromBorderSide(BorderSide(color: tk.outline)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 16, offset: const Offset(0, 4))],
      ),
      child: card,
    );

    return Dismissible(
      key: const ValueKey('live_radio_mini_player_dismiss'),
      direction: DismissDirection.horizontal,
      onDismissed: (_) => widget.onStop(),
      child: card,
    );
  }
}
