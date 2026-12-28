import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../focus/focusable_action_bar.dart';
import '../../../focus/focusable_wrapper.dart';
import '../../../i18n/strings.g.dart';
import '../../../models/liveradio/live_radio_models.dart';
import '../../../theme/mono_tokens.dart';
import '../../../widgets/liveradio/live_radio_station_artwork.dart';
import 'live_radio_formatters.dart';

/// Compact docked player bar rendered at the bottom of [LiveRadioScreen] on
/// narrow viewports (`< 840px`), expanding into the full Now Playing sheet on tap.
class LiveRadioCompactBar extends StatefulWidget {
  final LiveRadioPlaybackController playback;
  final LiveRadioDiscoveryController? discovery;
  final VoidCallback onExpand;
  final VoidCallback? onNavigateLeft;

  const LiveRadioCompactBar({
    super.key,
    required this.playback,
    required this.discovery,
    required this.onExpand,
    this.onNavigateLeft,
  });

  @override
  State<LiveRadioCompactBar> createState() => _LiveRadioCompactBarState();
}

class _LiveRadioCompactBarState extends State<LiveRadioCompactBar> {
  final FocusNode _detailsNode = FocusNode(debugLabel: 'radio_compact_details');
  final GlobalKey<FocusableActionBarState> _actionsKey = GlobalKey<FocusableActionBarState>();

  @override
  void dispose() {
    _detailsNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final station = widget.playback.currentStation;
    if (!widget.playback.hasActiveSession || station == null) {
      return const SizedBox.shrink();
    }

    final tk = tokens(context);
    final nowPlaying = widget.playback.currentNowPlaying ?? station.nowPlaying;
    final subtitle = widget.playback.status == LiveRadioPlaybackStatus.loading
        ? t.liveRadio.buffering
        : (nowPlaying?.displayTitle.isNotEmpty == true ? nowPlaying!.displayTitle : station.region);
    final isLive = widget.playback.isAtLiveEdge;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      decoration: BoxDecoration(
        color: tk.surface,
        borderRadius: BorderRadius.all(Radius.circular(tk.radiusLg)),
        border: Border.fromBorderSide(BorderSide(color: tk.outline)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: FocusableWrapper(
              focusNode: _detailsNode,
              onSelect: widget.onExpand,
              onNavigateLeft: widget.onNavigateLeft,
              onNavigateRight: () => _actionsKey.currentState?.requestFocusOnFirst(),
              borderRadius: tk.radiusMd,
              useBackgroundFocus: true,
              disableScale: true,
              descendantsAreFocusable: false,
              semanticLabel: t.liveRadio.expandNowPlaying,
              semanticValue: station.name,
              child: InkWell(
                canRequestFocus: false,
                onTap: widget.onExpand,
                borderRadius: BorderRadius.all(Radius.circular(tk.radiusMd)),
                child: Row(
                  children: [
                    LiveRadioStationArtwork(
                      station: station,
                      discovery: widget.discovery,
                      size: 46,
                      borderRadius: tk.radiusSm,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  station.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: tk.text),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                decoration: BoxDecoration(
                                  color: isLive ? kLiveRadioBroadcastRed : tk.text.withValues(alpha: 0.14),
                                  borderRadius: const BorderRadius.all(Radius.circular(4)),
                                ),
                                child: Text(
                                  isLive
                                      ? t.liveRadio.liveBadge
                                      : '-${formatRadioDuration(widget.playback.offsetFromLiveEdge)}',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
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
          ),
          FocusableActionBar(
            key: _actionsKey,
            onNavigateLeft: _detailsNode.requestFocus,
            actions: [
              FocusableAction(
                debugLabel: 'compact_radio_play_pause',
                icon: widget.playback.isPlaying ? Symbols.pause_rounded : Symbols.play_arrow_rounded,
                iconColor: tk.text,
                tooltip: widget.playback.isPlaying ? t.common.pause : t.common.play,
                onPressed: () => unawaited(widget.playback.togglePlayPause()),
              ),
              FocusableAction(
                debugLabel: 'compact_radio_stop',
                icon: Symbols.stop_rounded,
                iconColor: tk.textMuted,
                tooltip: t.liveRadio.stopPlayback,
                onPressed: () => unawaited(widget.playback.stop()),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
