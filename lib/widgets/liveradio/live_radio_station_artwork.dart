import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../models/liveradio/live_radio_models.dart';
import '../../services/liveradio/live_radio_artwork_cache.dart';
import '../../theme/mono_tokens.dart';
import '../app_icon.dart';

/// Renders a RadioDeck Station logo (both vector `.svg` and raster
/// `.png`/`.jpg`/`.webp`) resolved against [discovery] with auth headers,
/// falling back cleanly to a monochrome radio glyph when absent or unreachable.
class LiveRadioStationArtwork extends StatefulWidget {
  final RadioStation station;
  final LiveRadioDiscoveryController? discovery;
  final LiveRadioArtworkCache? artworkCache;
  final double size;
  final double borderRadius;

  const LiveRadioStationArtwork({
    super.key,
    required this.station,
    required this.discovery,
    this.artworkCache,
    this.size = 48,
    this.borderRadius = 8,
  });

  @override
  State<LiveRadioStationArtwork> createState() => _LiveRadioStationArtworkState();
}

class _LiveRadioStationArtworkState extends State<LiveRadioStationArtwork> {
  LiveRadioArtworkData? _artwork;
  String? _loadedUrl;
  Map<String, String> _loadedHeaders = const {};
  int _fetchGeneration = 0;

  LiveRadioArtworkCache get _cache => widget.artworkCache ?? LiveRadioArtworkCache.instance;

  @override
  void initState() {
    super.initState();
    _syncArtwork();
  }

  @override
  void didUpdateWidget(covariant LiveRadioStationArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextUrl = widget.discovery?.resolveAssetUrl(widget.station.logoUrl);
    final nextHeaders = widget.discovery?.authHeaders ?? const <String, String>{};
    final cacheChanged = oldWidget.artworkCache != widget.artworkCache;
    if (cacheChanged || nextUrl != _loadedUrl || !mapEquals(nextHeaders, _loadedHeaders)) {
      _syncArtwork();
    }
  }

  void _syncArtwork() {
    final resolvedUrl = widget.discovery?.resolveAssetUrl(widget.station.logoUrl);
    final headers = widget.discovery?.authHeaders ?? const <String, String>{};
    _loadedUrl = resolvedUrl;
    _loadedHeaders = headers;
    final generation = ++_fetchGeneration;

    if (resolvedUrl == null || resolvedUrl.isEmpty) {
      _artwork = null;
      return;
    }

    final cached = _cache.peek(resolvedUrl, headers: headers);
    if (cached != null) {
      _artwork = cached;
      return;
    }

    _artwork = null;
    unawaited(
      _cache.fetch(resolvedUrl, headers: headers).then((data) {
        if (!mounted || generation != _fetchGeneration) return;
        setState(() {
          _artwork = data;
        });
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tk = tokens(context);
    final radius = BorderRadius.all(Radius.circular(widget.borderRadius));

    Widget fallback() {
      return Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          color: tk.text.withValues(alpha: 0.08),
          borderRadius: radius,
          border: Border.fromBorderSide(BorderSide(color: tk.outline)),
        ),
        alignment: Alignment.center,
        child: AppIcon(Symbols.radio_rounded, size: widget.size * 0.48, color: tk.textMuted),
      );
    }

    final data = _artwork;
    if (data == null) {
      return fallback();
    }

    final Widget imageWidget = switch (data.format) {
      LiveRadioArtworkFormat.svg => SvgPicture(
        SvgBytesLoader(data.bytes),
        width: widget.size,
        height: widget.size,
        fit: BoxFit.cover,
        placeholderBuilder: (_) => fallback(),
        errorBuilder: (_, _, _) => fallback(),
      ),
      LiveRadioArtworkFormat.raster => Image.memory(
        data.bytes,
        width: widget.size,
        height: widget.size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallback(),
      ),
    };

    return ClipRRect(borderRadius: radius, child: imageWidget);
  }
}
