import 'package:flutter/material.dart';

import '../../../i18n/strings.g.dart';

/// Broadcast red reserved strictly for Live Edge indicators per Plezy monochrome rules.
const kLiveRadioBroadcastRed = Color(0xFFE53935);

/// Formats a [Duration] as `MM:SS` (or `H:MM:SS` when an hour or longer).
String formatRadioDuration(Duration duration) {
  final totalSeconds = duration.inSeconds.abs();
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:$mm:$ss';
  }
  return '$mm:$ss';
}

/// Formats an ISO-8601 `observedAt` timestamp into local `HH:MM` wall-clock time.
String formatRadioObservedTime(String observedAt) {
  if (observedAt.isEmpty) return '';
  final parsed = DateTime.tryParse(observedAt)?.toLocal();
  if (parsed == null) return '';
  final hh = parsed.hour.toString().padLeft(2, '0');
  final mm = parsed.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}

/// Maps internal error codes to localized user-safe strings without leaking raw exceptions.
String localizedLiveRadioError(String? errorCode) {
  return switch (errorCode) {
    'auth_required' || 'unauthorized' || 'forbidden' => t.liveRadio.errorAuthRequired,
    'invalid_url' => t.liveRadio.errorInvalidUrl,
    'catalog_load_failed' || 'catalog_error' => t.liveRadio.errorCatalogLoad,
    'connection_failed' || 'unreachable' || 'not_radiodeck' => t.liveRadio.errorConnectionFailed,
    _ => t.liveRadio.errorPlayback,
  };
}
