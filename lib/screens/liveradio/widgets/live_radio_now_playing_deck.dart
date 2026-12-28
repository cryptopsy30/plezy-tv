import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../focus/focusable_action_bar.dart';
import '../../../focus/focusable_button.dart';
import '../../../focus/focusable_slider.dart';
import '../../../focus/focusable_wrapper.dart';
import '../../../i18n/strings.g.dart';
import '../../../models/liveradio/live_radio_models.dart';
import '../../../theme/mono_tokens.dart';
import '../../../widgets/app_icon.dart';
import '../../../widgets/bottom_sheet_header.dart';
import '../../../widgets/focusable_list_tile.dart';
import '../../../widgets/liveradio/live_radio_station_artwork.dart';
import '../../../widgets/overlay_sheet.dart';
import 'live_radio_formatters.dart';

/// Shows an adaptive Sleep Timer selection sheet (`15 / 30 / 45 / 60 min` + off).
void showLiveRadioSleepTimerSheet(BuildContext context, LiveRadioPlaybackController playback) {
  final tk = tokens(context);
  const presetsMinutes = [15, 30, 45, 60];

  OverlaySheetController.showAdaptive<void>(
    context,
    backgroundColor: tk.surface,
    showDragHandle: true,
    builder: (sheetContext) {
      final hasActiveTimer = playback.sleepTimerRemaining != null || playback.sleepTimerPreset != null;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          BottomSheetHeader(title: t.liveRadio.sleepTimer, icon: Symbols.bedtime_rounded),
          Flexible(
            child: ListView(
              children: [
                for (final minutes in presetsMinutes)
                  FocusableListTile(
                    leading: const AppIcon(Symbols.timer_rounded, fill: 1),
                    title: Text(t.liveRadio.sleepTimerMinutes(minutes: minutes)),
                    trailing: playback.sleepTimerPreset == Duration(minutes: minutes)
                        ? AppIcon(Symbols.check_rounded, fill: 1, color: tk.accent)
                        : null,
                    onTap: () {
                      playback.setSleepTimer(Duration(minutes: minutes));
                      OverlaySheetController.closeAdaptive(sheetContext);
                    },
                  ),
                if (hasActiveTimer)
                  FocusableListTile(
                    leading: const AppIcon(Symbols.timer_off_rounded, fill: 1),
                    title: Text(t.liveRadio.sleepTimerOff),
                    onTap: () {
                      playback.setSleepTimer(null);
                      OverlaySheetController.closeAdaptive(sheetContext);
                    },
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

/// Docked or sheet-presented Live Radio Now Playing, Timeshift Buffer,
/// Sleep Timer, and Track Log deck.
class LiveRadioNowPlayingDeck extends StatefulWidget {
  final LiveRadioPlaybackController playback;
  final LiveRadioDiscoveryController? discovery;
  final VoidCallback? onNavigateList;
  final GlobalKey<FocusableActionBarState>? actionBarKey;

  const LiveRadioNowPlayingDeck({
    super.key,
    required this.playback,
    required this.discovery,
    this.onNavigateList,
    this.actionBarKey,
  });

  @override
  State<LiveRadioNowPlayingDeck> createState() => _LiveRadioNowPlayingDeckState();
}

class _LiveRadioNowPlayingDeckState extends State<LiveRadioNowPlayingDeck> {
  final FocusNode _sliderFocusNode = FocusNode(debugLabel: 'radio_timeshift_slider');
  final FocusNode _jumpLiveFocusNode = FocusNode(debugLabel: 'radio_jump_live');
  final FocusNode _idleResumeFocusNode = FocusNode(debugLabel: 'radio_deck_resume');

  @override
  void dispose() {
    _sliderFocusNode.dispose();
    _jumpLiveFocusNode.dispose();
    _idleResumeFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tk = tokens(context);
    final playback = widget.playback;
    final cardRadius = BorderRadius.all(Radius.circular(tk.radiusLg));

    if (!playback.hasActiveSession || playback.currentStation == null) {
      return _buildIdleDeck(context, tk, cardRadius);
    }

    final station = playback.currentStation!;
    final nowPlaying = playback.currentNowPlaying ?? station.nowPlaying;
    final liveDisplay = playback.status == LiveRadioPlaybackStatus.loading
        ? t.liveRadio.buffering
        : (nowPlaying?.displayTitle ?? '');
    final isFav = playback.isFavorite(station.id);
    final bufferedMs = playback.bufferedDuration.inMilliseconds;
    final maxSliderMs = bufferedMs > 0 ? bufferedMs.toDouble() : 1000.0;
    final offsetMs = playback.offsetFromLiveEdge.inMilliseconds.clamp(0, maxSliderMs.round());
    final currentSliderMs = (maxSliderMs - offsetMs).clamp(0.0, maxSliderMs);

    return Container(
      decoration: BoxDecoration(
        color: tk.surface,
        borderRadius: cardRadius,
        border: Border.fromBorderSide(BorderSide(color: tk.outline)),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildStationHeader(tk, station, liveDisplay),
          if (playback.playbackErrorCode != null) ...[
            const SizedBox(height: 12),
            _buildErrorBanner(tk, localizedLiveRadioError(playback.playbackErrorCode)),
          ],
          if (playback.sleepTimerRemaining != null) ...[
            const SizedBox(height: 12),
            _buildSleepCountdownChip(tk, playback.sleepTimerRemaining!),
          ],
          const SizedBox(height: 18),
          _buildTimeshiftSection(tk, playback, maxSliderMs, currentSliderMs),
          const SizedBox(height: 12),
          Center(
            child: FocusableActionBar(
              key: widget.actionBarKey,
              spacing: 4,
              onNavigateLeft: widget.onNavigateList,
              onNavigateUp: _sliderFocusNode.requestFocus,
              actions: [
                FocusableAction(
                  debugLabel: 'radio_rewind_15',
                  icon: Symbols.fast_rewind_rounded,
                  iconColor: tk.text,
                  tooltip: t.liveRadio.rewind15s,
                  onPressed: () => unawaited(playback.seekRelative(const Duration(seconds: -15))),
                ),
                FocusableAction(
                  debugLabel: 'radio_play_pause',
                  icon: playback.isPlaying ? Symbols.pause_rounded : Symbols.play_arrow_rounded,
                  iconSize: 28,
                  iconColor: tk.text,
                  tooltip: playback.isPlaying ? t.common.pause : t.common.play,
                  onPressed: () => unawaited(playback.togglePlayPause()),
                ),
                FocusableAction(
                  debugLabel: 'radio_forward_15',
                  icon: Symbols.fast_forward_rounded,
                  iconColor: tk.text,
                  tooltip: t.liveRadio.forward15s,
                  onPressed: () => unawaited(playback.seekRelative(const Duration(seconds: 15))),
                ),
                FocusableAction(
                  debugLabel: 'radio_stop',
                  icon: Symbols.stop_rounded,
                  iconColor: tk.textMuted,
                  tooltip: t.liveRadio.stopPlayback,
                  onPressed: () => unawaited(playback.stop()),
                ),
                FocusableAction(
                  debugLabel: 'radio_favorite',
                  icon: Symbols.star_rounded,
                  iconFill: isFav ? 1.0 : 0.0,
                  iconColor: isFav ? tk.accent : tk.textMuted,
                  tooltip: isFav ? t.liveRadio.removeFavorite : t.liveRadio.addFavorite,
                  onPressed: () => unawaited(playback.toggleFavorite(station.id)),
                ),
                FocusableAction(
                  debugLabel: 'radio_sleep_timer',
                  icon: playback.sleepTimerRemaining != null ? Symbols.timer_rounded : Symbols.bedtime_rounded,
                  iconColor: playback.sleepTimerRemaining != null ? tk.accent : tk.textMuted,
                  tooltip: t.liveRadio.sleepTimer,
                  onPressed: () => showLiveRadioSleepTimerSheet(context, playback),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Divider(height: 1, color: tk.outline),
          const SizedBox(height: 14),
          Text(
            t.liveRadio.trackLog,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: tk.text, letterSpacing: 0.3),
          ),
          const SizedBox(height: 10),
          Expanded(child: _buildTrackLogList(tk, playback.trackLog)),
        ],
      ),
    );
  }

  Widget _buildIdleDeck(BuildContext context, MonoTokens tk, BorderRadius cardRadius) {
    final lastStation = widget.playback.lastPlayedStation;
    return Container(
      decoration: BoxDecoration(
        color: tk.surface,
        borderRadius: cardRadius,
        border: Border.fromBorderSide(BorderSide(color: tk.outline)),
      ),
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AppIcon(Symbols.radio_rounded, size: 44, color: tk.textMuted),
          const SizedBox(height: 14),
          Text(
            t.liveRadio.selectStationPrompt,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: tk.text),
          ),
          const SizedBox(height: 8),
          Text(
            t.liveRadio.selectStationHint,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: tk.textMuted),
          ),
          if (lastStation != null) ...[
            const SizedBox(height: 20),
            FocusableWrapper(
              focusNode: _idleResumeFocusNode,
              onSelect: () => unawaited(widget.playback.tuneStation(lastStation)),
              onNavigateLeft: widget.onNavigateList,
              borderRadius: MonoTokens.radiusFull,
              disableScale: true,
              descendantsAreFocusable: false,
              child: Material(
                color: tk.text.withValues(alpha: 0.14),
                borderRadius: const BorderRadius.all(Radius.circular(MonoTokens.radiusFull)),
                child: InkWell(
                  canRequestFocus: false,
                  borderRadius: const BorderRadius.all(Radius.circular(MonoTokens.radiusFull)),
                  onTap: () => unawaited(widget.playback.tuneStation(lastStation)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppIcon(Symbols.play_arrow_rounded, size: 20, fill: 1, color: tk.text),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            t.liveRadio.resumeStation(station: lastStation.name),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: tk.text),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStationHeader(MonoTokens tk, RadioStation station, String liveDisplay) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LiveRadioStationArtwork(station: station, discovery: widget.discovery, size: 72, borderRadius: tk.radiusMd),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                station.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: tk.text),
              ),
              if (station.region.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  station.region,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: tk.textMuted),
                ),
              ],
              if (station.tags.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final tag in station.tags.take(4))
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: tk.text.withValues(alpha: 0.08),
                          borderRadius: const BorderRadius.all(Radius.circular(MonoTokens.radiusFull)),
                          border: Border.fromBorderSide(BorderSide(color: tk.outline)),
                        ),
                        child: Text(tag, style: TextStyle(fontSize: 11, color: tk.textMuted)),
                      ),
                  ],
                ),
              ],
              if (liveDisplay.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  liveDisplay,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: tk.text),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildErrorBanner(MonoTokens tk, String message) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: kLiveRadioBroadcastRed.withValues(alpha: 0.16),
        borderRadius: BorderRadius.all(Radius.circular(tk.radiusSm)),
        border: const Border.fromBorderSide(BorderSide(color: kLiveRadioBroadcastRed)),
      ),
      child: Row(
        children: [
          const AppIcon(Symbols.error_rounded, size: 18, color: kLiveRadioBroadcastRed),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message, style: TextStyle(fontSize: 12, color: tk.text)),
          ),
        ],
      ),
    );
  }

  Widget _buildSleepCountdownChip(MonoTokens tk, Duration remaining) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: tk.text.withValues(alpha: 0.1),
          borderRadius: const BorderRadius.all(Radius.circular(MonoTokens.radiusFull)),
          border: Border.fromBorderSide(BorderSide(color: tk.outline)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(Symbols.bedtime_rounded, size: 14, color: tk.accent),
            const SizedBox(width: 6),
            Text(
              t.liveRadio.sleepTimerActive(remaining: formatRadioDuration(remaining)),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: tk.text),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTimeshiftSection(
    MonoTokens tk,
    LiveRadioPlaybackController playback,
    double maxSliderMs,
    double currentSliderMs,
  ) {
    final isLive = playback.isAtLiveEdge;
    final offsetLabel = '-${formatRadioDuration(playback.offsetFromLiveEdge)}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          t.liveRadio.timeshiftBuffer,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: tk.text, letterSpacing: 0.3),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                t.liveRadio.bufferedWindow(duration: formatRadioDuration(playback.bufferedDuration)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: tk.textMuted),
              ),
            ),
            if (!isLive) ...[
              Text(
                offsetLabel,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: tk.text),
              ),
              const SizedBox(width: 8),
            ],
            FocusableButton(
              focusNode: _jumpLiveFocusNode,
              onPressed: () => unawaited(playback.jumpToLiveEdge()),
              onNavigateLeft: widget.onNavigateList,
              onNavigateDown: _sliderFocusNode.requestFocus,
              autoScroll: false,
              useBackgroundFocus: true,
              child: Tooltip(
                message: t.liveRadio.jumpToLive,
                child: InkWell(
                  canRequestFocus: false,
                  borderRadius: const BorderRadius.all(Radius.circular(MonoTokens.radiusFull)),
                  onTap: () => unawaited(playback.jumpToLiveEdge()),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: isLive ? kLiveRadioBroadcastRed : tk.text.withValues(alpha: 0.12),
                      borderRadius: const BorderRadius.all(Radius.circular(MonoTokens.radiusFull)),
                      border: Border.fromBorderSide(BorderSide(color: isLive ? kLiveRadioBroadcastRed : tk.outline)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isLive ? Colors.white : kLiveRadioBroadcastRed,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          t.liveRadio.liveBadge,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                            color: isLive ? Colors.white : tk.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        FocusableSlider(
          focusNode: _sliderFocusNode,
          value: currentSliderMs,
          min: 0.0,
          max: maxSliderMs,
          divisions: 120,
          activeColor: tk.accent,
          inactiveColor: tk.text.withValues(alpha: 0.18),
          onChanged: (value) {
            final targetOffsetMs = (maxSliderMs - value).round().clamp(0, maxSliderMs.round());
            unawaited(playback.seekToOffsetFromLive(Duration(milliseconds: targetOffsetMs)));
          },
        ),
      ],
    );
  }

  Widget _buildTrackLogList(MonoTokens tk, List<RadioNowPlaying> entries) {
    if (entries.isEmpty) {
      return Center(
        child: Text(
          t.liveRadio.trackLogEmpty,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: tk.textMuted),
        ),
      );
    }

    return ListView.separated(
      itemCount: entries.length,
      separatorBuilder: (context, index) => Divider(height: 12, color: tk.outline.withValues(alpha: 0.5)),
      itemBuilder: (context, index) {
        final item = entries[index];
        final timeStr = formatRadioObservedTime(item.observedAt);
        return Row(
          children: [
            Expanded(
              child: Text(
                item.displayTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: index == 0 ? FontWeight.w600 : FontWeight.w400,
                  color: index == 0 ? tk.text : tk.textMuted,
                ),
              ),
            ),
            if (timeStr.isNotEmpty) ...[
              const SizedBox(width: 8),
              Text(timeStr, style: TextStyle(fontSize: 11, color: tk.textMuted)),
            ],
          ],
        );
      },
    );
  }
}
