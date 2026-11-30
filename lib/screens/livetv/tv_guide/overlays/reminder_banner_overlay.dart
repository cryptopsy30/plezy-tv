import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../../i18n/strings.g.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../services/livetv/live_tv_reminder_service.dart';
import '../../../../widgets/app_icon.dart';
import '../../../../widgets/clickable_cursor.dart';

/// Non-blocking floating alert shown when a program reminder fires (1 minute
/// before start) or when an auto-switch countdown is active (10 seconds left).
class ReminderBannerOverlay extends StatelessWidget {
  final LiveTvActiveReminderAlert alert;
  final Color accentColor;
  final VoidCallback onSwitchNow;
  final VoidCallback onDismiss;

  const ReminderBannerOverlay({
    super.key,
    required this.alert,
    this.accentColor = LiveTvGuidePalette.accent,
    required this.onSwitchNow,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final reminder = alert.reminder;
    final channelLabel = reminder.channelNumber != null && reminder.channelNumber!.isNotEmpty
        ? '${reminder.channelNumber} ${reminder.channelName}'
        : reminder.channelName;
    final countdown = alert.autoSwitchCountdownSeconds;
    final headerText = countdown != null
        ? t.liveTvGuide.autoSwitchingIn(channel: channelLabel, seconds: countdown)
        : t.liveTvGuide.reminderStartingSoon(channel: channelLabel);

    return SafeArea(
      child: Align(
        alignment: Alignment.topRight,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          margin: const EdgeInsets.all(16),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: LiveTvGuidePalette.surface.withValues(alpha: 0.95),
            borderRadius: const BorderRadius.all(Radius.circular(14)),
            border: Border.fromBorderSide(
              BorderSide(color: countdown != null ? LiveTvGuidePalette.liveRed : accentColor, width: 1.5),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  AppIcon(
                    countdown != null ? Symbols.schedule_send_rounded : Symbols.notifications_active_rounded,
                    size: 18,
                    color: countdown != null ? LiveTvGuidePalette.liveRed : const Color(0xFFF59E0B),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      headerText,
                      style: const TextStyle(
                        color: LiveTvGuidePalette.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                reminder.programTitle,
                style: const TextStyle(
                  color: LiveTvGuidePalette.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (countdown != null) ...[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: const BorderRadius.all(Radius.circular(3)),
                  child: LinearProgressIndicator(
                    value: (countdown / LiveTvReminderService.autoSwitchCountdownWindowSeconds).clamp(0.0, 1.0),
                    minHeight: 4,
                    backgroundColor: const Color(0x33FFFFFF),
                    color: LiveTvGuidePalette.liveRed,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.end,
                children: [
                  ClickableCursor(
                    child: GestureDetector(
                      onTap: onDismiss,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: const BoxDecoration(
                          color: LiveTvGuidePalette.surfaceElevated,
                          borderRadius: BorderRadius.all(Radius.circular(8)),
                          border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
                        ),
                        child: Text(
                          countdown != null ? t.common.cancel : t.liveTvGuide.dismiss,
                          style: const TextStyle(
                            color: LiveTvGuidePalette.textPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                  ClickableCursor(
                    child: GestureDetector(
                      onTap: onSwitchNow,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: accentColor,
                          borderRadius: const BorderRadius.all(Radius.circular(8)),
                        ),
                        child: Text(
                          t.liveTvGuide.switchNow,
                          style: const TextStyle(color: Colors.black, fontSize: 12, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
