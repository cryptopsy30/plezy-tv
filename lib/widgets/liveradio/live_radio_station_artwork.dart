import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../models/liveradio/live_radio_models.dart';
import '../../theme/mono_tokens.dart';
import '../app_icon.dart';

/// Renders a RadioDeck station logo resolved against [discovery] with auth headers,
/// falling back cleanly to a monochrome radio glyph when absent or unreachable.
class LiveRadioStationArtwork extends StatelessWidget {
  final RadioStation station;
  final LiveRadioDiscoveryController? discovery;
  final double size;
  final double borderRadius;

  const LiveRadioStationArtwork({
    super.key,
    required this.station,
    required this.discovery,
    this.size = 48,
    this.borderRadius = 8,
  });

  @override
  Widget build(BuildContext context) {
    final tk = tokens(context);
    final resolvedUrl = discovery?.resolveAssetUrl(station.logoUrl);
    final headers = discovery?.authHeaders;
    final radius = BorderRadius.all(Radius.circular(borderRadius));

    Widget fallback() {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: tk.text.withValues(alpha: 0.08),
          borderRadius: radius,
          border: Border.fromBorderSide(BorderSide(color: tk.outline)),
        ),
        alignment: Alignment.center,
        child: AppIcon(Symbols.radio_rounded, size: size * 0.48, color: tk.textMuted),
      );
    }

    if (resolvedUrl == null || resolvedUrl.isEmpty) {
      return fallback();
    }

    return ClipRRect(
      borderRadius: radius,
      child: Image.network(
        resolvedUrl,
        width: size,
        height: size,
        fit: BoxFit.cover,
        headers: headers != null && headers.isNotEmpty ? headers : null,
        errorBuilder: (context, error, stackTrace) => fallback(),
      ),
    );
  }
}
