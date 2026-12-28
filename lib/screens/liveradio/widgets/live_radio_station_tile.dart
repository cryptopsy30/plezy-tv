import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../focus/focusable_button.dart';
import '../../../focus/focusable_wrapper.dart';
import '../../../i18n/strings.g.dart';
import '../../../models/liveradio/live_radio_models.dart';
import '../../../theme/mono_tokens.dart';
import '../../../widgets/app_icon.dart';
import '../../../widgets/liveradio/live_radio_station_artwork.dart';
import '../../../widgets/music/equalizer_icon.dart';
import 'live_radio_formatters.dart';

/// Single Station row/card in the Live Radio catalog list.
///
/// Supports both D-pad (Select to tune, long-press Select or Right -> Star button
/// to toggle favorite, Left to return to Plezy's main left sidebar) and desktop
/// pointer interactions.
class LiveRadioStationTile extends StatefulWidget {
  final RadioStation station;
  final LiveRadioDiscoveryController? discovery;
  final bool isActive;
  final bool isPlaying;
  final bool isAtLiveEdge;
  final bool isFavorite;
  final RadioNowPlaying? activeNowPlaying;
  final FocusNode? focusNode;
  final BorderRadius borderRadius;
  final VoidCallback onTune;
  final VoidCallback onToggleFavorite;
  final VoidCallback? onNavigateSidebar;
  final VoidCallback? onNavigateDeck;
  final VoidCallback? onNavigateUp;

  const LiveRadioStationTile({
    super.key,
    required this.station,
    required this.discovery,
    required this.isActive,
    required this.isPlaying,
    required this.isAtLiveEdge,
    required this.isFavorite,
    this.activeNowPlaying,
    this.focusNode,
    required this.borderRadius,
    required this.onTune,
    required this.onToggleFavorite,
    this.onNavigateSidebar,
    this.onNavigateDeck,
    this.onNavigateUp,
  });

  @override
  State<LiveRadioStationTile> createState() => _LiveRadioStationTileState();
}

class _LiveRadioStationTileState extends State<LiveRadioStationTile> {
  FocusNode? _ownedRowNode;
  late final FocusNode _starNode = FocusNode(debugLabel: 'station_fav_${widget.station.id}');

  FocusNode get _rowNode =>
      widget.focusNode ?? (_ownedRowNode ??= FocusNode(debugLabel: 'station_${widget.station.id}'));

  @override
  void didUpdateWidget(covariant LiveRadioStationTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusNode != null && _ownedRowNode != null) {
      _ownedRowNode!.dispose();
      _ownedRowNode = null;
    }
  }

  @override
  void dispose() {
    _ownedRowNode?.dispose();
    _starNode.dispose();
    super.dispose();
  }

  String _buildMetaLine() {
    final parts = <String>[if (widget.station.region.isNotEmpty) widget.station.region, ...widget.station.tags.take(3)];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final tk = tokens(context);
    final metaLine = _buildMetaLine();
    final nowPlaying = widget.isActive
        ? (widget.activeNowPlaying ?? widget.station.nowPlaying)
        : widget.station.nowPlaying;
    final liveTitle = nowPlaying?.displayTitle ?? '';
    final favTooltip = widget.isFavorite ? t.liveRadio.removeFavorite : t.liveRadio.addFavorite;

    return Container(
      decoration: BoxDecoration(
        color: widget.isActive ? tk.text.withValues(alpha: 0.1) : tk.surface,
        borderRadius: widget.borderRadius,
        border: Border.fromBorderSide(
          BorderSide(color: widget.isActive ? tk.accent.withValues(alpha: 0.45) : tk.outline),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          Expanded(
            child: FocusableWrapper(
              focusNode: _rowNode,
              onSelect: widget.onTune,
              enableLongPress: true,
              onLongPress: widget.onToggleFavorite,
              onNavigateLeft: widget.onNavigateSidebar,
              onNavigateRight: _starNode.requestFocus,
              onNavigateUp: widget.onNavigateUp,
              borderRadii: widget.borderRadius,
              useBackgroundFocus: true,
              disableScale: true,
              descendantsAreFocusable: false,
              semanticLabel: widget.station.name,
              semanticValue: liveTitle.isNotEmpty ? liveTitle : metaLine,
              child: InkWell(
                canRequestFocus: false,
                onTap: widget.onTune,
                onLongPress: widget.onToggleFavorite,
                borderRadius: widget.borderRadius,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    children: [
                      LiveRadioStationArtwork(
                        station: widget.station,
                        discovery: widget.discovery,
                        size: 52,
                        borderRadius: tk.radiusSm,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                if (widget.isActive) ...[
                                  EqualizerIcon(animate: widget.isPlaying, color: tk.accent),
                                  const SizedBox(width: 8),
                                ],
                                Flexible(
                                  child: Text(
                                    widget.station.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: widget.isActive ? FontWeight.w700 : FontWeight.w600,
                                      color: tk.text,
                                    ),
                                  ),
                                ),
                                if (widget.isActive && widget.isAtLiveEdge) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: const BoxDecoration(
                                      color: kLiveRadioBroadcastRed,
                                      borderRadius: BorderRadius.all(Radius.circular(4)),
                                    ),
                                    child: Text(
                                      t.liveRadio.liveBadge,
                                      style: const TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                        letterSpacing: 0.5,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            if (metaLine.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                metaLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: tk.textMuted),
                              ),
                            ],
                            if (liveTitle.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                liveTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: widget.isActive ? tk.text : tk.textMuted,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: FocusableButton(
              focusNode: _starNode,
              onPressed: widget.onToggleFavorite,
              onNavigateLeft: _rowNode.requestFocus,
              onNavigateRight: widget.onNavigateDeck,
              useBackgroundFocus: true,
              autoScroll: false,
              child: IconButton(
                tooltip: favTooltip,
                onPressed: widget.onToggleFavorite,
                icon: AppIcon(
                  Symbols.star_rounded,
                  fill: widget.isFavorite ? 1.0 : 0.0,
                  size: 22,
                  color: widget.isFavorite ? tk.accent : tk.textMuted,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
