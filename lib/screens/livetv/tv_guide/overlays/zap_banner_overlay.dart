import 'package:flutter/material.dart';

import '../../../../i18n/strings.g.dart';
import '../../../../models/livetv_channel.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../models/livetv_program.dart';
import '../widgets/channel_logo_badge.dart';

/// Instant lightweight OSD banner shown during Up/Down channel zapping or while tuning.
class ZapBannerOverlay extends StatelessWidget {
  final LiveTvChannel channel;
  final LiveTvProgram? currentProgram;
  final bool isTuning;

  const ZapBannerOverlay({super.key, required this.channel, required this.currentProgram, required this.isTuning});

  @override
  Widget build(BuildContext context) {
    final progress = programProgress(currentProgram);
    return Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        margin: const EdgeInsets.only(left: 28, right: 28, bottom: 28),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        constraints: const BoxConstraints(maxWidth: 680),
        decoration: const BoxDecoration(
          color: Color(0xE008080A),
          borderRadius: BorderRadius.all(Radius.circular(14)),
          border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.accent, width: 1.5)),
        ),
        child: Row(
          children: [
            ChannelLogoBadge(channel: channel, width: 52, height: 36),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (channel.number != null && channel.number!.isNotEmpty) ...[
                        Text(
                          channel.number!,
                          style: const TextStyle(
                            color: LiveTvGuidePalette.accent,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Text(
                          channel.displayName,
                          style: const TextStyle(
                            color: LiveTvGuidePalette.textPrimary,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (channel.hd)
                        Container(
                          margin: const EdgeInsets.only(left: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: const BoxDecoration(
                            color: Color(0x24FFFFFF),
                            borderRadius: BorderRadius.all(Radius.circular(4)),
                          ),
                          child: Text(
                            t.liveTvGuide.hdBadge,
                            style: const TextStyle(
                              color: LiveTvGuidePalette.accent,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    isTuning
                        ? t.liveTvGuide.tuning(channel: channel.displayName)
                        : (currentProgram?.displayTitle ?? t.liveTv.live),
                    style: const TextStyle(color: LiveTvGuidePalette.textSecondary, fontSize: 13),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (progress != null) ...[
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: const BorderRadius.all(Radius.circular(2)),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 3,
                        backgroundColor: const Color(0x33FFFFFF),
                        color: LiveTvGuidePalette.accent,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (isTuning) ...[
              const SizedBox(width: 14),
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2.2, color: LiveTvGuidePalette.accent),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
