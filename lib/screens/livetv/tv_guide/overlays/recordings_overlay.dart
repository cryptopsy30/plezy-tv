import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../../focus/dpad_navigator.dart';
import '../../../../i18n/strings.g.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../widgets/app_icon.dart';
import '../../../../widgets/clickable_cursor.dart';
import '../../tabs/recordings_tab.dart';

/// Translucent overlay wrapping Plezy's existing [RecordingsTab] so users can
/// inspect, edit, and cancel scheduled Plex DVR recordings from the Live TV guide
/// without stopping live playback.
class RecordingsOverlay extends StatelessWidget {
  final double opacity;
  final bool enableBlur;
  final Color accentColor;
  final VoidCallback onClose;

  const RecordingsOverlay({
    super.key,
    required this.opacity,
    required this.enableBlur,
    this.accentColor = LiveTvGuidePalette.accent,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    Widget surface = Container(
      color: LiveTvGuidePalette.scrim(opacity),
      child: SafeArea(
        child: Focus(
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent && event.logicalKey.isBackKey) {
              onClose();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                child: Row(
                  children: [
                    AppIcon(Symbols.fiber_manual_record_rounded, size: 20, color: LiveTvGuidePalette.liveRed),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        t.liveTv.recordings,
                        style: const TextStyle(
                          color: LiveTvGuidePalette.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    ClickableCursor(
                      child: GestureDetector(
                        onTap: onClose,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: const BoxDecoration(
                            color: LiveTvGuidePalette.surfaceElevated,
                            borderRadius: BorderRadius.all(Radius.circular(8)),
                            border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const AppIcon(Symbols.close_rounded, size: 16, color: LiveTvGuidePalette.textPrimary),
                              const SizedBox(width: 5),
                              Text(
                                t.common.close,
                                style: const TextStyle(
                                  color: LiveTvGuidePalette.textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: LiveTvGuidePalette.borderSubtle),
              Expanded(child: RecordingsTab(onBack: onClose)),
            ],
          ),
        ),
      ),
    );

    if (enableBlur) {
      surface = ClipRect(
        child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14), child: surface),
      );
    }

    return surface;
  }
}
