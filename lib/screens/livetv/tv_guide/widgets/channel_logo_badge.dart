import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../../../media/ids.dart';
import '../../../../media/media_server_client.dart';
import '../../../../models/livetv_channel.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../models/livetv_program.dart';
import '../../../../providers/multi_server_provider.dart';
import '../../../../services/livetv/live_tv_logo_cache.dart';
import '../../../../widgets/app_icon.dart';

const Set<String> _kBroadcastSuffixes = {'HD', 'FHD', 'UHD', 'SD', 'DT', 'TV'};
final RegExp _kAlphanumericWord = RegExp(r'[A-Za-z0-9]+');

/// Derives a compact 1–4 character uppercase call-sign or monogram for
/// [channel], or `null` when neither `callSign` nor `title` contains
/// alphanumeric characters.
String? channelMonogram(LiveTvChannel channel) {
  String? pickSource(String? candidate) {
    if (candidate == null) return null;
    return _kAlphanumericWord.hasMatch(candidate) ? candidate : null;
  }

  final source = pickSource(channel.callSign) ?? pickSource(channel.title);
  if (source == null) return null;

  final tokens = _kAlphanumericWord.allMatches(source).map((m) => m.group(0)!.toUpperCase()).toList();
  if (tokens.isEmpty) return null;

  while (tokens.length > 1 && _kBroadcastSuffixes.contains(tokens.last)) {
    tokens.removeLast();
  }

  if (tokens.length == 1) {
    final word = tokens.first;
    return word.length <= 4 ? word : word.substring(0, 4);
  }

  final joined = tokens.join();
  if (joined.length <= 4) {
    return joined;
  }

  final count = tokens.length < 4 ? tokens.length : 4;
  final buffer = StringBuffer();
  for (var i = 0; i < count; i++) {
    buffer.write(tokens[i][0]);
  }
  return buffer.toString();
}

/// Compact channel logo tile supporting both raster images and vector SVGs via
/// [LiveTvLogoCache], with a crisp monochrome monogram/call-sign fallback when
/// a channel has no working logo URL.
class ChannelLogoBadge extends StatefulWidget {
  final LiveTvChannel channel;
  final double width;
  final double height;
  final LiveTvLogoCache? logoCache;
  final MediaServerClient? client;

  const ChannelLogoBadge({
    super.key,
    required this.channel,
    this.width = 40,
    this.height = 28,
    this.logoCache,
    this.client,
  });

  @override
  State<ChannelLogoBadge> createState() => _ChannelLogoBadgeState();
}

class _ChannelLogoBadgeState extends State<ChannelLogoBadge> {
  LiveTvLogoData? _logoData;
  MediaServerClient? _resolvedClient;
  String? _loadedThumb;
  String? _loadedServerId;
  int _fetchGeneration = 0;
  bool _initialized = false;

  LiveTvLogoCache get _cache => widget.logoCache ?? LiveTvLogoCache.instance;

  MediaServerClient? _lookupClient(BuildContext context, {required bool listen}) {
    if (widget.client != null) return widget.client;
    final parsedServerId = ServerId.tryParse(widget.channel.serverId);
    if (parsedServerId == null) return null;
    return Provider.of<MultiServerProvider?>(context, listen: listen)?.getClientForServer(parsedServerId);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextClient = _lookupClient(context, listen: true);
    if (!_initialized ||
        nextClient != _resolvedClient ||
        widget.channel.thumb != _loadedThumb ||
        widget.channel.serverId != _loadedServerId) {
      _initialized = true;
      _syncLogo(nextClient);
    }
  }

  @override
  void didUpdateWidget(covariant ChannelLogoBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextClient = _lookupClient(context, listen: false);
    if (oldWidget.logoCache != widget.logoCache ||
        nextClient != _resolvedClient ||
        widget.channel.thumb != _loadedThumb ||
        widget.channel.serverId != _loadedServerId) {
      _syncLogo(nextClient);
    }
  }

  void _syncLogo(MediaServerClient? client) {
    _resolvedClient = client;
    _loadedThumb = widget.channel.thumb;
    _loadedServerId = widget.channel.serverId;
    final generation = ++_fetchGeneration;

    final rawThumb = widget.channel.thumb?.trim() ?? '';
    if (rawThumb.isEmpty) {
      _logoData = null;
      return;
    }

    final resident = _cache.peek(widget.channel, client: client);
    if (resident != null) {
      _logoData = resident;
      return;
    }

    _logoData = null;
    if (_cache.isNegativelyCached(widget.channel, client: client)) {
      return;
    }

    unawaited(
      _cache.fetch(widget.channel, client: client).then((data) {
        if (!mounted || generation != _fetchGeneration) return;
        if (data != null) {
          setState(() {
            _logoData = data;
          });
        }
      }),
    );
  }

  Widget _buildFallback() {
    final monogram = channelMonogram(widget.channel);
    if (monogram != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            monogram,
            maxLines: 1,
            style: const TextStyle(
              color: LiveTvGuidePalette.textSecondary,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
              height: 1.0,
            ),
          ),
        ),
      );
    }
    return AppIcon(
      Symbols.live_tv_rounded,
      size: (widget.height * 0.58).clamp(12.0, 18.0),
      color: LiveTvGuidePalette.textSecondary,
    );
  }

  @override
  Widget build(BuildContext context) {
    final fallback = _buildFallback();
    final data = _logoData;

    final Widget child;
    if (data == null) {
      child = fallback;
    } else {
      child = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1.5),
        child: switch (data.format) {
          LiveTvLogoFormat.svg => SvgPicture.memory(
            data.bytes,
            width: widget.width,
            height: widget.height,
            fit: BoxFit.contain,
            placeholderBuilder: (_) => fallback,
            errorBuilder: (_, _, _) => fallback,
          ),
          LiveTvLogoFormat.raster => Image.memory(
            data.bytes,
            width: widget.width,
            height: widget.height,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => fallback,
          ),
        },
      );
    }

    return Container(
      width: widget.width,
      height: widget.height,
      decoration: const BoxDecoration(
        color: LiveTvGuidePalette.surfaceElevated,
        borderRadius: BorderRadius.all(Radius.circular(6)),
        border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle, width: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      alignment: Alignment.center,
      child: child,
    );
  }
}

/// Computes normalized 0..1 airing progress for [program] at [now], or null if not currently airing.
double? programProgress(LiveTvProgram? program, {DateTime? now}) {
  if (program == null) return null;
  final start = program.beginsAt;
  final end = program.endsAt;
  if (start == null || end == null || end <= start) return null;
  final epoch = (now ?? DateTime.now()).millisecondsSinceEpoch / 1000.0;
  if (epoch < start || epoch > end) return null;
  return ((epoch - start) / (end - start)).clamp(0.0, 1.0);
}

/// Formats an airing's local start–end time window (e.g., `8:00 PM – 9:00 PM`).
String formatProgramTimeRange(LiveTvProgram? program) {
  if (program == null || program.beginsAt == null) return '';
  final fmt = DateFormat.jm();
  final start = DateTime.fromMillisecondsSinceEpoch(program.beginsAt! * 1000);
  if (program.endsAt == null) return fmt.format(start);
  final end = DateTime.fromMillisecondsSinceEpoch(program.endsAt! * 1000);
  return '${fmt.format(start)} – ${fmt.format(end)}';
}
