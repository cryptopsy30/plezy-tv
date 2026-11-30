import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../../../media/ids.dart';
import '../../../../models/livetv_channel.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../models/livetv_program.dart';
import '../../../../providers/multi_server_provider.dart';
import '../../../../widgets/app_icon.dart';
import '../../../../widgets/optimized_media_image.dart';

/// Compact channel logo tile with graceful fallback icon when no logo URL is available.
class ChannelLogoBadge extends StatelessWidget {
  final LiveTvChannel channel;
  final double width;
  final double height;

  const ChannelLogoBadge({super.key, required this.channel, this.width = 40, this.height = 28});

  @override
  Widget build(BuildContext context) {
    final thumb = channel.thumb;
    final serverId = channel.serverId;
    final client = serverId == null
        ? null
        : context.read<MultiServerProvider?>()?.getClientForServer(ServerId(serverId));

    return Container(
      width: width,
      height: height,
      decoration: const BoxDecoration(color: Color(0xFF1E293B), borderRadius: BorderRadius.all(Radius.circular(6))),
      clipBehavior: Clip.antiAlias,
      alignment: Alignment.center,
      child: thumb != null && thumb.isNotEmpty && client != null
          ? OptimizedMediaImage(
              client: client,
              imagePath: thumb,
              width: width,
              height: height,
              fit: BoxFit.contain,
              errorWidget: (_, _, _) =>
                  const AppIcon(Symbols.live_tv_rounded, size: 16, color: LiveTvGuidePalette.textSecondary),
            )
          : const AppIcon(Symbols.live_tv_rounded, size: 16, color: LiveTvGuidePalette.textSecondary),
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
