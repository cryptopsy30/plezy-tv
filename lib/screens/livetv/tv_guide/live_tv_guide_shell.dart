import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../focus/dpad_navigator.dart';
import '../../../focus/dpad_select_long_press_controller.dart';
import '../../../i18n/strings.g.dart';
import '../../../media/ids.dart';
import '../../../media/media_server_client.dart';
import '../../../models/livetv_channel.dart';
import '../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../models/livetv_program.dart';
import '../../../mpv/mpv.dart';
import '../../../navigation/navigation_tabs.dart';
import '../../../providers/multi_server_provider.dart';
import '../../../services/livetv/live_tv_history_store.dart';
import '../../../services/livetv/live_tv_pip_controller.dart';
import '../../../services/livetv/live_tv_reminder_service.dart';
import '../../../services/livetv/live_tv_remote_mapper.dart';
import '../../../services/settings_service.dart';
import '../../../services/sleep_timer_service.dart';
import '../../../services/update_service.dart';
import '../../../utils/platform_detector.dart';
import '../../../utils/snackbar_helper.dart';
import '../../../utils/update_dialog.dart';
import '../../../widgets/system_clock.dart';
import '../../../widgets/video_controls/widgets/performance_overlay/performance_overlay.dart';
import '../../../widgets/video_controls/widgets/sleep_timer_content.dart';
import '../livetv_recording_actions.dart';
import 'controllers/live_tv_guide_controller.dart';
import 'controllers/live_tv_multiview_controller.dart';
import 'controllers/live_tv_player_controller.dart';
import 'overlays/bottom_info_bar.dart';
import 'overlays/group_manager_overlay.dart';
import 'overlays/live_tv_search_overlay.dart';
import 'overlays/multiview_overlay.dart';
import 'overlays/preview_guide_overlay.dart';
import 'overlays/program_action_sheet.dart';
import 'overlays/quick_settings_drawer.dart';
import 'overlays/recordings_overlay.dart';
import 'overlays/reminder_banner_overlay.dart';
import 'overlays/remote_settings_overlay.dart';
import 'overlays/side_channel_drawer.dart';
import 'overlays/transparent_epg_overlay.dart';
import 'overlays/zap_banner_overlay.dart';

/// Persistent full-window Live TV shell hosted inside a transparent [VideoPlayerRoute].
///
/// Keeps a single hardware-accelerated [Video] widget mounted across every overlay state
/// transition (Preview Guide ↔ Full-Screen ↔ Transparent EPG ↔ Side Channel List ↔
/// Bottom Info Bar ↔ Quick Settings ↔ Search ↔ Group Manager ↔ Remote Settings)
/// using native `setVideoRect` on both Android and Windows.
class LiveTvGuideShell extends StatefulWidget {
  final LiveTvGuideController? guideController;
  final LiveTvPlayerController? playerController;
  final LiveTvRemoteMapper? remoteMapper;
  final LiveTvReminderService? reminderService;

  /// When true, this shell adopts ownership of provided [guideController] and
  /// [playerController] (used when expanding back out of in-app PiP).
  final bool adoptProvidedControllers;
  final bool autoLoad;

  const LiveTvGuideShell({
    super.key,
    this.guideController,
    this.playerController,
    this.remoteMapper,
    this.reminderService,
    this.adoptProvidedControllers = false,
    this.autoLoad = true,
  });

  @override
  State<LiveTvGuideShell> createState() => _LiveTvGuideShellState();
}

class _LiveTvGuideShellState extends State<LiveTvGuideShell> with WidgetsBindingObserver {
  // Android TV / Firestick remotes can dispatch both KeyDownEvent(goBack) to the
  // focus tree and a system route-pop invocation (PopScope.onPopInvokedWithResult)
  // for a single physical Back press; coalesce duplicates within 150ms so one press
  // never double-steps the overlay state machine or exits Live TV unexpectedly.
  static const Duration _duplicateBackGuardWindow = Duration(milliseconds: 150);

  final GlobalKey _videoKey = GlobalKey(debugLabel: 'persistent_live_tv_video');
  final FocusNode _fullscreenFocusNode = FocusNode(debugLabel: 'live_tv_fullscreen');
  final DpadSelectLongPressController _selectLongPress = DpadSelectLongPressController();
  final SleepTimerService _sleepTimer = SleepTimerService();
  final LiveTvMultiviewController _multiview = LiveTvMultiviewController();

  late LiveTvGuideController _guide;
  late LiveTvPlayerController _player;
  late LiveTvRemoteMapper _remoteMapper;
  late LiveTvReminderService _reminders;
  bool _ownsGuide = false;
  bool _ownsPlayer = false;
  bool _ownsMapper = false;
  bool _ownsReminders = false;
  bool _initialized = false;
  bool _sidebarExpanded = false;
  bool _handedOffToPip = false;
  LiveTvChannel? _actionSheetChannel;
  LiveTvProgram? _actionSheetProgram;
  final Set<String> _dvrForbiddenServerIds = {};
  Timer? _autoPreviewTimer;
  Timer? _epgRefreshTimer;
  DateTime? _lastBackHandledAt;
  Timer? _uiClockTickTimer;
  int _lastShownErrorSeq = 0;
  bool _exiting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sleepTimer.bindPlayback(owner: this, onComplete: () => unawaited(_exitLiveTv()));
    _sleepTimer.addListener(_onSleepTimerChanged);

    if (widget.guideController != null && widget.playerController != null) {
      _guide = widget.guideController!;
      _player = widget.playerController!;
      _ownsGuide = widget.adoptProvidedControllers;
      _ownsPlayer = widget.adoptProvidedControllers;
      _remoteMapper = widget.remoteMapper ?? LiveTvRemoteMapper();
      _ownsMapper = widget.remoteMapper == null;
      _reminders = widget.reminderService ?? LiveTvReminderService(onAutoSwitch: _handleAutoSwitchReminder);
      _ownsReminders = widget.reminderService == null;
      _guide.addListener(_onStateChanged);
      _player.addListener(_onStateChanged);
      _reminders.addListener(_onStateChanged);
      _initialized = true;
      _startRefreshTimers();
      if (widget.adoptProvidedControllers && (widget.remoteMapper == null || widget.reminderService == null)) {
        unawaited(_loadRemoteMapperFromStore());
      }
      if (widget.autoLoad) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_bootstrapDataAndPreview());
        });
      } else if (widget.adoptProvidedControllers) {
        // Refresh stale EPG immediately when expanding back out of in-app PiP.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _exiting) return;
          final multiServer = context.read<MultiServerProvider?>();
          if (multiServer != null) {
            unawaited(_guide.refreshSchedule(multiServer));
          } else if (_guide.advanceTimeRangeIfStale()) {
            setState(() {});
          }
        });
      }
    } else {
      unawaited(_initOwnedControllers());
    }
  }

  Future<void> _loadRemoteMapperFromStore() async {
    final store = await LiveTvHistoryStore.load();
    if (!mounted) return;
    if (widget.remoteMapper == null) {
      final replacement = LiveTvRemoteMapper(historyStore: store);
      if (_ownsMapper) _remoteMapper.dispose();
      _remoteMapper = replacement;
      _ownsMapper = true;
    }
    if (widget.reminderService == null) {
      final replacementReminders = LiveTvReminderService(historyStore: store, onAutoSwitch: _handleAutoSwitchReminder);
      _reminders.removeListener(_onStateChanged);
      if (_ownsReminders) _reminders.dispose();
      _reminders = replacementReminders;
      _ownsReminders = true;
      _reminders.addListener(_onStateChanged);
    }
    setState(() {});
  }

  Future<void> _initOwnedControllers() async {
    final store = await LiveTvHistoryStore.load();
    if (!mounted) return;
    _guide = widget.guideController ?? LiveTvGuideController(historyStore: store);
    _ownsGuide = widget.guideController == null || widget.adoptProvidedControllers;
    _player = widget.playerController ?? LiveTvPlayerController(historyStore: store);
    _ownsPlayer = widget.playerController == null || widget.adoptProvidedControllers;
    _remoteMapper = widget.remoteMapper ?? LiveTvRemoteMapper(historyStore: store);
    _ownsMapper = widget.remoteMapper == null;
    _reminders =
        widget.reminderService ?? LiveTvReminderService(historyStore: store, onAutoSwitch: _handleAutoSwitchReminder);
    _ownsReminders = widget.reminderService == null;
    _guide.addListener(_onStateChanged);
    _player.addListener(_onStateChanged);
    _reminders.addListener(_onStateChanged);
    setState(() => _initialized = true);
    _startRefreshTimers();

    if (widget.autoLoad) {
      await _bootstrapDataAndPreview();
    }
  }

  void _startRefreshTimers() {
    _epgRefreshTimer?.cancel();
    _epgRefreshTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      if (!mounted || !_initialized || _exiting) return;
      final multiServer = context.read<MultiServerProvider?>();
      if (multiServer != null) {
        unawaited(_guide.refreshSchedule(multiServer));
      } else if (_guide.advanceTimeRangeIfStale()) {
        setState(() {});
      }
    });

    _uiClockTickTimer?.cancel();
    _uiClockTickTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted || !_initialized || _exiting) return;
      if (_shouldTickGuideClock) {
        setState(() {});
      }
    });
  }

  /// True when an overlay showing live program progress, current-airing titles,
  /// or the EPG now-indicator is visible. Avoids idle full-screen rebuilds on
  /// low-end TV hardware while keeping program displays fresh across boundaries.
  bool get _shouldTickGuideClock {
    return switch (_guide.mode) {
      LiveTvOverlayMode.previewGuide ||
      LiveTvOverlayMode.transparentEpg ||
      LiveTvOverlayMode.sideChannelList ||
      LiveTvOverlayMode.bottomInfoBar ||
      LiveTvOverlayMode.multiview => true,
      LiveTvOverlayMode.fullscreen => _player.isZapBannerVisible || _player.isTuning,
      LiveTvOverlayMode.quickSettings ||
      LiveTvOverlayMode.search ||
      LiveTvOverlayMode.groupManager ||
      LiveTvOverlayMode.remoteSettings ||
      LiveTvOverlayMode.recordings => false,
    };
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted || !_initialized || _exiting) return;
    if (state == AppLifecycleState.resumed) {
      final multiServer = context.read<MultiServerProvider?>();
      if (multiServer != null) {
        unawaited(_guide.refreshSchedule(multiServer));
      } else if (_guide.advanceTimeRangeIfStale()) {
        setState(() {});
      }
    }
  }

  Future<void> _bootstrapDataAndPreview() async {
    final multiServer = context.read<MultiServerProvider?>();
    if (multiServer == null) return;
    await _guide.loadAll(multiServer);
    if (!mounted) return;
    final initial = _guide.resolveInitialPreviewChannel();
    if (initial != null && _player.currentChannel == null) {
      unawaited(_player.tuneChannel(initial, multiServer: multiServer));
    }
  }

  void _onSleepTimerChanged() {
    if (mounted) setState(() {});
  }

  void _onStateChanged() {
    if (!mounted) return;
    if (_player.errorSequence > _lastShownErrorSeq && _player.errorKey != null) {
      _lastShownErrorSeq = _player.errorSequence;
      final message = switch (_player.errorKey) {
        'failedToStartChannel' => t.liveTv.failedToStartChannel,
        'failedToBuildStreamUrl' => t.liveTv.failedToBuildStreamUrl,
        _ => t.liveTv.liveStreamFailed,
      };
      showErrorSnackBar(context, message);
    }
    setState(() {});
    if (_guide.mode == LiveTvOverlayMode.fullscreen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _guide.mode == LiveTvOverlayMode.fullscreen && !_fullscreenFocusNode.hasFocus) {
          _fullscreenFocusNode.requestFocus();
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sleepTimer.removeListener(_onSleepTimerChanged);
    _sleepTimer.unbindPlayback(this);
    _autoPreviewTimer?.cancel();
    _epgRefreshTimer?.cancel();
    _uiClockTickTimer?.cancel();
    _selectLongPress.dispose();
    _fullscreenFocusNode.dispose();
    _multiview.dispose();
    if (_initialized) {
      _guide.removeListener(_onStateChanged);
      _player.removeListener(_onStateChanged);
      _reminders.removeListener(_onStateChanged);
      if (_ownsMapper) _remoteMapper.dispose();
      if (_ownsReminders) _reminders.dispose();
      // Never shut down or dispose controllers handed off to in-app PiP!
      if (!_handedOffToPip) {
        if (_ownsPlayer) _player.dispose();
        if (_ownsGuide) _guide.dispose();
      }
    }
    super.dispose();
  }

  Future<void> _exitLiveTv() async {
    if (_exiting) return;
    _exiting = true;
    if (_multiview.isActive) {
      await _multiview.stopAll();
    }
    if (_initialized && _ownsPlayer && !_handedOffToPip) {
      await _player.shutdown();
    }
    if (mounted) {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _enterMultiview() async {
    if (!_initialized || _exiting || !_multiview.isSupported) return;
    final multiServer = context.read<MultiServerProvider?>();
    final pool = _activeChannels.isNotEmpty ? _activeChannels : _sortedAllChannels;
    final current = _player.currentChannel ?? pool.firstOrNull;
    final initial = <LiveTvChannel>[];
    if (current != null) initial.add(current);
    for (final ch in pool) {
      if (initial.length >= 2) break;
      if (current == null || liveTvChannelScopeKey(ch) != liveTvChannelScopeKey(current)) {
        initial.add(ch);
      }
    }

    final initialVolume = _player.volumeController?.value;
    final initialMuted = _player.isMuted;

    // Release the single-player native surface and Plex tuner cleanly BEFORE
    // spawning keyed multiview panes so surfaces never collide and tuners stay free.
    await _player.shutdown();
    if (!mounted || _exiting) return;
    _guide.enterMultiview();
    unawaited(
      _multiview.startMultiview(
        initialChannels: initial,
        multiServer: multiServer,
        initialVolume: initialVolume,
        initialMuted: initialMuted,
      ),
    );
  }

  Future<void> _exitMultiview({LiveTvChannel? expandChannel}) async {
    if (!_initialized || _exiting) return;
    final multiServer = context.read<MultiServerProvider?>();
    final target = expandChannel ?? _multiview.focusedPane?.channel ?? _guide.allChannels.firstOrNull;
    await _multiview.stopAll();
    if (!mounted || _exiting) return;
    _guide.enterFullscreen();
    if (target != null) {
      unawaited(_player.tuneChannel(target, multiServer: multiServer, showBanner: true));
    }
  }

  Future<void> _addMultiviewPane() async {
    final multiServer = context.read<MultiServerProvider?>();
    final pool = _activeChannels.isNotEmpty ? _activeChannels : _sortedAllChannels;
    final usedKeys = _multiview.panes
        .map((p) => p.channel)
        .whereType<LiveTvChannel>()
        .map(liveTvChannelScopeKey)
        .toSet();
    final nextChannel = pool.where((ch) => !usedKeys.contains(liveTvChannelScopeKey(ch))).firstOrNull;
    await _multiview.addPane(channel: nextChannel, multiServer: multiServer);
  }

  void _enterPip() {
    if (!_initialized || _exiting || _player.player == null) return;
    _exiting = true;
    _handedOffToPip = true;
    // Pop the full-screen VideoPlayerRoute FIRST so its Video widget unmounts
    // before LiveTvPipHost mounts the corner PiP Video and dispatches setVideoRect.
    if (mounted) {
      Navigator.of(context).pop(false);
    }
    LiveTvPipController.instance.enterPip(playerController: _player, guideController: _guide);
  }

  Future<void> _checkForUpdatesFromLiveTv() async {
    try {
      final updateInfo = await UpdateService.checkForUpdates();
      if (!mounted) return;
      if (updateInfo != null && updateInfo['hasUpdate'] == true) {
        await showUpdateAvailableDialog(
          context,
          updateInfo,
          title: t.settings.updateAvailable,
          dismissLabel: t.common.close,
          showSkipVersion: true,
        );
      } else {
        showAppSnackBar(context, t.update.latestVersion);
      }
    } catch (_) {
      if (mounted) showErrorSnackBar(context, t.update.checkFailed);
    }
  }

  Future<void> _openSleepTimerDialog() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: LiveTvGuidePalette.surface,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460, maxHeight: 420),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        t.videoSettings.sleepTimer,
                        style: const TextStyle(
                          color: LiveTvGuidePalette.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: Text(t.common.close)),
                  ],
                ),
                Flexible(
                  child: SleepTimerContent(sleepTimer: _sleepTimer, onCancel: () => Navigator.of(dialogContext).pop()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _handleBack() {
    if (!_initialized) {
      unawaited(_exitLiveTv());
      return;
    }
    final now = clock.now();
    final lastBack = _lastBackHandledAt;
    if (lastBack != null && now.difference(lastBack) < _duplicateBackGuardWindow) {
      return;
    }
    _lastBackHandledAt = now;

    if (_actionSheetChannel != null && _actionSheetProgram != null) {
      setState(() {
        _actionSheetChannel = null;
        _actionSheetProgram = null;
      });
      return;
    }
    if (_guide.mode == LiveTvOverlayMode.multiview) {
      unawaited(_exitMultiview());
      return;
    }
    if (_guide.mode == LiveTvOverlayMode.previewGuide && _sidebarExpanded) {
      setState(() => _sidebarExpanded = false);
      return;
    }
    final hasPlayingChannel = _player.currentChannel != null || _player.tuningChannel != null;
    final shouldExit = _guide.handleBackPressed(now: now, hasPlayingChannel: hasPlayingChannel);
    if (shouldExit) {
      unawaited(_exitLiveTv());
    }
  }

  /// Closes an active child overlay (from Back key, tap-outside, Close button, or
  /// directional dismiss) while stamping [_lastBackHandledAt] so a paired Firestick
  /// `PopScope.onPopInvokedWithResult` callback within [_duplicateBackGuardWindow]
  /// cannot double-step out of fullscreen into Transparent EPG or Preview Guide.
  ///
  /// Intentionally does not reject calls within [_duplicateBackGuardWindow] so
  /// intentional tap-outside / Close / D-pad Up dismissals right after another
  /// Back action are never swallowed.
  void _dismissOverlay() {
    if (!_initialized) return;
    final now = clock.now();
    final lastBack = _lastBackHandledAt;
    // Guard against reverse-order dual-dispatch (PopScope before KeyDownEvent)
    // transitioning quickSettings -> previewGuide -> exitLiveTv when no channel is playing.
    if (lastBack != null &&
        now.difference(lastBack) < _duplicateBackGuardWindow &&
        _guide.mode == LiveTvOverlayMode.previewGuide) {
      return;
    }
    _lastBackHandledAt = now;
    if (_guide.mode == LiveTvOverlayMode.fullscreen) return;
    final hasPlayingChannel = _player.currentChannel != null || _player.tuningChannel != null;
    final shouldExit = _guide.handleBackPressed(now: now, hasPlayingChannel: hasPlayingChannel);
    if (shouldExit) {
      unawaited(_exitLiveTv());
    }
  }

  void _handleAutoSwitchReminder(LiveTvProgramReminder reminder) {
    if (!mounted) return;
    _switchToReminder(reminder);
  }

  void _switchToReminder(LiveTvProgramReminder reminder) {
    final target = _guide.allChannels.where((c) => liveTvChannelScopeKey(c) == reminder.channelScopeKey).firstOrNull;
    unawaited(_reminders.cancelReminder(reminder.id));
    if (target != null) {
      _handleTuneAndFullscreen(target);
    }
  }

  void _openProgramActionSheet(LiveTvChannel channel, LiveTvProgram program) {
    setState(() {
      _actionSheetChannel = channel;
      _actionSheetProgram = program;
    });
  }

  void _closeProgramActionSheet() {
    if (_actionSheetChannel == null && _actionSheetProgram == null) return;
    _lastBackHandledAt = clock.now();
    setState(() {
      _actionSheetChannel = null;
      _actionSheetProgram = null;
    });
  }

  MediaServerClient? _clientForChannel(LiveTvChannel channel, MultiServerProvider? multiServer) {
    final serverId = channel.serverId;
    if (serverId == null || multiServer == null) return null;
    return multiServer.getClientForServer(ServerId(serverId));
  }

  bool _canRecordChannel(LiveTvChannel channel, MultiServerProvider? multiServer) {
    final serverId = channel.serverId;
    if (serverId == null || _dvrForbiddenServerIds.contains(serverId)) return false;
    final client = _clientForChannel(channel, multiServer);
    return client?.liveTvDvr != null;
  }

  bool _hasAnyDvrServer(MultiServerProvider? multiServer) {
    if (multiServer == null) return false;
    for (final ch in _guide.allChannels) {
      if (_canRecordChannel(ch, multiServer)) return true;
    }
    return false;
  }

  Future<void> _recordProgramFromSheet(LiveTvChannel channel, LiveTvProgram program) async {
    final multiServer = context.read<MultiServerProvider?>();
    final client = _clientForChannel(channel, multiServer);
    if (client == null) return;
    _closeProgramActionSheet();
    final outcome = await recordProgram(context, client, program);
    if (!mounted) return;
    if (outcome == RecordOutcome.adminRequired && channel.serverId != null) {
      setState(() => _dvrForbiddenServerIds.add(channel.serverId!));
      return;
    }
    if ((outcome == RecordOutcome.scheduled || outcome == RecordOutcome.updated) && multiServer != null) {
      unawaited(_guide.loadPrograms(multiServer));
    }
  }

  Future<void> _manageRecordingFromSheet(LiveTvChannel channel, LiveTvProgram program) async {
    final multiServer = context.read<MultiServerProvider?>();
    final client = _clientForChannel(channel, multiServer);
    final dvr = client?.liveTvDvr;
    final ruleKey = program.recordingRuleKey;
    _closeProgramActionSheet();
    if (client == null || dvr == null || ruleKey == null) {
      _guide.openRecordings();
      return;
    }
    try {
      final rules = await dvr.fetchRecordingRules();
      if (!mounted) return;
      final match = rules.where((r) => r.key == ruleKey).firstOrNull;
      if (match != null) {
        final outcome = await editRecordingRule(context, client, match);
        if (!mounted) return;
        if (outcome == RecordOutcome.adminRequired && channel.serverId != null) {
          setState(() => _dvrForbiddenServerIds.add(channel.serverId!));
          return;
        }
        if (outcome == RecordOutcome.updated && multiServer != null) {
          unawaited(_guide.loadPrograms(multiServer));
        }
        return;
      }
    } catch (_) {
      // Fall back to the full Recordings overlay if rule lookup fails.
    }
    if (mounted) _guide.openRecordings();
  }

  void _handlePreviewSelectChannel(LiveTvChannel channel) {
    final multiServer = context.read<MultiServerProvider?>();
    if (_guide.shouldExpandToFullscreenOnPreviewOk(channel, _player.currentChannel) && _player.errorKey == null) {
      final isSame =
          _player.currentChannel != null &&
          liveTvChannelScopeKey(_player.currentChannel!) == liveTvChannelScopeKey(channel);
      if (!isSame) {
        unawaited(_player.tuneChannel(channel, multiServer: multiServer, showBanner: true));
      }
      _guide.enterFullscreen();
    } else {
      unawaited(_player.tuneChannel(channel, multiServer: multiServer));
    }
  }

  void _handlePreviewFocusChannel(LiveTvChannel channel) {
    if (!_guide.autoPreviewOnFocus) return;
    _autoPreviewTimer?.cancel();
    _autoPreviewTimer = Timer(const Duration(milliseconds: 700), () {
      if (!mounted || _guide.mode != LiveTvOverlayMode.previewGuide) return;
      final playing = _player.currentChannel;
      if (playing != null && liveTvChannelScopeKey(playing) == liveTvChannelScopeKey(channel)) return;
      final multiServer = context.read<MultiServerProvider?>();
      unawaited(_player.tuneChannel(channel, multiServer: multiServer));
    });
  }

  void _handleTuneAndFullscreen(LiveTvChannel channel) {
    final multiServer = context.read<MultiServerProvider?>();
    final isSame =
        _player.currentChannel != null &&
        liveTvChannelScopeKey(_player.currentChannel!) == liveTvChannelScopeKey(channel);
    if (!isSame || _player.errorKey != null) {
      unawaited(_player.tuneChannel(channel, multiServer: multiServer, showBanner: true));
    }
    _guide.enterFullscreen();
  }

  void _handleSearchHitSelected(LiveTvSearchHit hit) {
    if (hit.isLiveMatch) {
      _handleTuneAndFullscreen(hit.channel);
      return;
    }
    final program = hit.program;
    final start = program?.startTime;
    final multiServer = context.read<MultiServerProvider?>();
    if (start != null && multiServer != null) {
      unawaited(_guide.jumpToProgramTime(start, multiServer));
    } else {
      _guide.enterPreviewGuide();
    }
    if (program != null) {
      _openProgramActionSheet(hit.channel, program);
    }
  }

  List<LiveTvChannel> get _activeChannels =>
      _guide.channelsForGroup(_guide.selectedGroupId, recentScopeKeys: _player.recentScopeKeys);

  List<LiveTvChannel> get _sortedAllChannels =>
      _guide.channelsForGroup(LiveTvGuideController.allGroupId, recentScopeKeys: _player.recentScopeKeys);

  Map<LiveTvSmartGenre, String> get _smartGenreLabels => {
    LiveTvSmartGenre.sports: t.liveTvGuide.genreSports,
    LiveTvSmartGenre.news: t.liveTvGuide.genreNews,
    LiveTvSmartGenre.movies: t.liveTvGuide.genreMovies,
    LiveTvSmartGenre.kids: t.liveTvGuide.genreKids,
    LiveTvSmartGenre.entertainment: t.liveTvGuide.genreEntertainment,
  };

  bool _dispatchRemoteAction(LiveTvRemoteAction action, {required bool isRepeat}) {
    final multiServer = context.read<MultiServerProvider?>();
    final channels = _activeChannels.isNotEmpty ? _activeChannels : _sortedAllChannels;

    switch (action) {
      case LiveTvRemoteAction.zapUp:
        _player.zapByDelta(-1, channels: channels, multiServer: multiServer);
        return true;
      case LiveTvRemoteAction.zapDown:
        _player.zapByDelta(1, channels: channels, multiServer: multiServer);
        return true;
      case LiveTvRemoteAction.openSideChannelList:
        if (isRepeat) return false;
        _guide.openSideChannelList();
        return true;
      case LiveTvRemoteAction.previousChannel:
        if (isRepeat) return false;
        if (_player.previousChannel != null) {
          unawaited(_player.switchToPreviousChannel(multiServer: multiServer));
        } else {
          _guide.toggleBottomInfoBar();
        }
        return true;
      case LiveTvRemoteAction.toggleTransparentEpg:
        if (isRepeat) return false;
        _guide.toggleTransparentEpg();
        return true;
      case LiveTvRemoteAction.openPreviewGuide:
        if (isRepeat) return false;
        _guide.enterPreviewGuide();
        return true;
      case LiveTvRemoteAction.toggleBottomInfo:
        if (isRepeat) return false;
        _guide.toggleBottomInfoBar();
        return true;
      case LiveTvRemoteAction.openQuickSettings:
        if (isRepeat) return false;
        _guide.openQuickSettings();
        return true;
      case LiveTvRemoteAction.openSearch:
        if (isRepeat) return false;
        _guide.openSearch();
        return true;
      case LiveTvRemoteAction.enterPip:
        if (isRepeat) return false;
        _enterPip();
        return true;
      case LiveTvRemoteAction.toggleMultiview:
        if (isRepeat) return false;
        if (_guide.mode == LiveTvOverlayMode.multiview) {
          unawaited(_exitMultiview());
        } else if (_multiview.isSupported) {
          unawaited(_enterMultiview());
        }
        return true;
      case LiveTvRemoteAction.cycleAspectRatio:
        if (isRepeat) return false;
        unawaited(_player.cycleAspectMode());
        return true;
      case LiveTvRemoteAction.toggleClockOverlay:
        if (isRepeat) return false;
        unawaited(_guide.setShowClockOverlay(!_guide.showClockOverlay));
        return true;
      case LiveTvRemoteAction.toggleStatsOverlay:
        if (isRepeat) return false;
        unawaited(_guide.setShowStatsOverlay(!_guide.showStatsOverlay));
        return true;
      case LiveTvRemoteAction.pausePlay:
        if (isRepeat) return false;
        unawaited(_player.togglePlayPause());
        return true;
      case LiveTvRemoteAction.toggleMute:
        if (isRepeat) return false;
        unawaited(_player.toggleMute());
        return true;
    }
  }

  KeyEventResult _handleFullscreenKey(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;

    if (key.isSelectKey) {
      return _selectLongPress.handleKeyEvent(
        event,
        isOwnerActive: () => mounted && _guide.mode == LiveTvOverlayMode.fullscreen,
        onShortPress: () => _guide.toggleBottomInfoBar(),
        onLongPress: () => _guide.toggleTransparentEpg(),
      );
    }

    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;

    if (key.isBackKey && event is KeyDownEvent) {
      _handleBack();
      return KeyEventResult.handled;
    }

    final mapped = _remoteMapper.resolveAction(LiveTvKeyContext.fullscreen, key);
    if (mapped != null && _dispatchRemoteAction(mapped, isRepeat: event is KeyRepeatEvent)) {
      return KeyEventResult.handled;
    }

    // Desktop keyboard volume shortcuts (+ / - / hardware volume keys).
    if (PlatformDetector.isDesktopOS()) {
      if (key == LogicalKeyboardKey.equal ||
          key == LogicalKeyboardKey.numpadAdd ||
          key == LogicalKeyboardKey.audioVolumeUp) {
        _player.adjustVolume(5.0);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.minus ||
          key == LogicalKeyboardKey.numpadSubtract ||
          key == LogicalKeyboardKey.audioVolumeDown) {
        _player.adjustVolume(-5.0);
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  KeyEventResult _handleGlobalOverlayKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    // Never hijack typing keys while the user is typing in Search, Group Manager, or Remote Capture.
    if (_guide.mode == LiveTvOverlayMode.search ||
        _guide.mode == LiveTvOverlayMode.groupManager ||
        _guide.mode == LiveTvOverlayMode.remoteSettings) {
      if (key.isBackKey) {
        _handleBack();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key.isBackKey) {
      _handleBack();
      return KeyEventResult.handled;
    }
    final mapped = _remoteMapper.resolveAction(LiveTvKeyContext.guide, key);
    if (mapped != null && _dispatchRemoteAction(mapped, isRepeat: false)) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    if (!_initialized) {
      return const Scaffold(
        backgroundColor: LiveTvGuidePalette.backdrop,
        body: Center(child: CircularProgressIndicator(color: LiveTvGuidePalette.accent)),
      );
    }

    final size = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final mode = _guide.mode;
    final previewRect = PreviewVideoLayout.computePreviewRect(
      screenSize: size,
      safePadding: safe,
      sidebarExpanded: _sidebarExpanded,
    );

    final activePlayer = _player.player;
    final multiServer = context.read<MultiServerProvider?>();
    final groups = _guide.buildGroups(
      allLabel: t.liveTvGuide.allChannels,
      favoritesLabel: t.liveTv.favorites,
      recentLabel: t.liveTvGuide.recentChannels,
      recentScopeKeys: _player.recentScopeKeys,
      smartGenreLabels: _smartGenreLabels,
    );
    final visibleChannels = _activeChannels;
    final displayChannel = _player.displayChannel;
    final activeKey = displayChannel == null ? null : liveTvChannelScopeKey(displayChannel);
    final favoriteChannels = _guide.channelsForGroup(
      LiveTvGuideController.favoritesGroupId,
      recentScopeKeys: _player.recentScopeKeys,
    );
    final recentChannels = _guide
        .resolveRecentChannels(_player.recentScopeKeys)
        .where((ch) => activeKey == null || liveTvChannelScopeKey(ch) != activeKey)
        .toList(growable: false);

    // Persistent video widget mounted once inside the Stack so Android & Windows
    // native video rects reposition smoothly without ever reloading the stream.
    final Widget videoLayer = activePlayer == null
        ? const ColoredBox(color: Colors.black)
        : Video(
            key: _videoKey,
            player: activePlayer,
            backgroundColor: Colors.black,
            hasFirstFrame: _player.hasFirstFrameListenable,
          );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        // Explicitly assert the standard arrow cursor on desktop so Windows'
        // FLUTTERVIEW (registered with hCursor = NULL) never leaves a stale
        // wait/spinner cursor stuck after channel switches or overlay changes.
        body: MouseRegion(
          cursor: PlatformDetector.isDesktopOS() ? SystemMouseCursors.basic : MouseCursor.defer,
          child: Focus(
            onKeyEvent: mode == LiveTvOverlayMode.fullscreen ? null : _handleGlobalOverlayKey,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Layer 1: Persistent Hardware Video Surface (Preview Box ↔ Full-Screen).
                // Omitted in Multiview because MultiviewPlugin owns its own keyed panes.
                if (mode == LiveTvOverlayMode.previewGuide)
                  Positioned.fromRect(rect: previewRect, child: videoLayer)
                else if (mode != LiveTvOverlayMode.multiview)
                  Positioned.fill(child: videoLayer),

                // Layer 2: Full-Screen Input Catcher (taps + D-pad + desktop wheel/shortcuts)
                if (mode == LiveTvOverlayMode.fullscreen)
                  Positioned.fill(
                    child: Focus(
                      focusNode: _fullscreenFocusNode,
                      autofocus: true,
                      onKeyEvent: _handleFullscreenKey,
                      child: Listener(
                        onPointerSignal: PlatformDetector.isDesktopOS()
                            ? (event) {
                                if (event is PointerScrollEvent && event.scrollDelta.dy != 0) {
                                  _player.adjustVolume(event.scrollDelta.dy < 0 ? 5.0 : -5.0);
                                }
                              }
                            : null,
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: _guide.toggleBottomInfoBar,
                          onDoubleTap: _guide.toggleTransparentEpg,
                          onLongPress: _guide.toggleTransparentEpg,
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  ),

                // Layer 3: Active Overlay Mode
                if (mode == LiveTvOverlayMode.previewGuide)
                  Positioned.fill(
                    child: PreviewGuideOverlay(
                      groups: groups,
                      selectedGroupId: _guide.selectedGroupId,
                      channels: visibleChannels,
                      programsForChannel: _guide.programsForChannel,
                      isFavorite: _guide.isFavorite,
                      playingChannel: _player.currentChannel,
                      isTuning: _player.isTuning,
                      gridStart: _guide.gridStart,
                      gridEnd: _guide.gridEnd,
                      isLoadingChannels: _guide.isLoadingChannels,
                      isLoadingPrograms: _guide.isLoadingPrograms,
                      loadError: _guide.loadError,
                      sidebarExpanded: _sidebarExpanded,
                      volumeController: _player.volumeController,
                      rowDensity: _guide.rowDensity,
                      accentColor: _guide.accentColor,
                      showChannelNumbers: _guide.showChannelNumbers,
                      showChannelLogos: _guide.showChannelLogos,
                      use24HourClock: _guide.use24HourClock,
                      channelSortOrder: _guide.channelSortOrder,
                      onSidebarExpandedChanged: (expanded) => setState(() => _sidebarExpanded = expanded),
                      onSelectGroup: _guide.selectGroup,
                      onSelectChannel: _handlePreviewSelectChannel,
                      onFocusChannel: _handlePreviewFocusChannel,
                      onToggleFavorite: (ch) {
                        if (multiServer != null) unawaited(_guide.toggleFavorite(ch, multiServer));
                      },
                      onExpandPreviewToFullScreen: _guide.enterFullscreen,
                      onOpenSearch: _guide.openSearch,
                      onCycleChannelSort: () => unawaited(_guide.cycleChannelSortOrder()),
                      onOpenQuickSettings: _guide.openQuickSettings,
                      onOpenRecordings: _hasAnyDvrServer(multiServer) ? _guide.openRecordings : null,
                      onEnterPip: activePlayer == null ? null : _enterPip,
                      hasReminder: _reminders.hasReminder,
                      onProgramOptions: _openProgramActionSheet,
                      onShiftTimeHours: (hours) {
                        if (multiServer != null) unawaited(_guide.shiftTimeWindow(hours, multiServer));
                      },
                      onJumpToNow: () {
                        if (multiServer != null) unawaited(_guide.jumpToNow(multiServer));
                      },
                      onReloadGuide: () {
                        if (multiServer != null) unawaited(_guide.reloadGuide(multiServer));
                      },
                      onExitLiveTv: () => unawaited(_exitLiveTv()),
                    ),
                  ),

                if (mode == LiveTvOverlayMode.transparentEpg)
                  Positioned.fill(
                    child: TransparentEpgOverlay(
                      channels: visibleChannels.isNotEmpty ? visibleChannels : _sortedAllChannels,
                      programsForChannel: _guide.programsForChannel,
                      isFavorite: _guide.isFavorite,
                      playingChannel: _player.currentChannel,
                      gridStart: _guide.gridStart,
                      gridEnd: _guide.gridEnd,
                      isLoadingPrograms: _guide.isLoadingPrograms,
                      opacity: _guide.overlayOpacity,
                      enableBlur: _guide.enableFrostedBlur,
                      rowDensity: _guide.rowDensity,
                      accentColor: _guide.accentColor,
                      showChannelNumbers: _guide.showChannelNumbers,
                      showChannelLogos: _guide.showChannelLogos,
                      use24HourClock: _guide.use24HourClock,
                      channelSortOrder: _guide.channelSortOrder,
                      onSelectChannel: _handleTuneAndFullscreen,
                      onToggleFavorite: (ch) {
                        if (multiServer != null) unawaited(_guide.toggleFavorite(ch, multiServer));
                      },
                      onOpenSideChannelList: _guide.openSideChannelList,
                      onOpenPreviewGuide: _guide.enterPreviewGuide,
                      onOpenQuickSettings: _guide.openQuickSettings,
                      onOpenSearch: _guide.openSearch,
                      onCycleChannelSort: () => unawaited(_guide.cycleChannelSortOrder()),
                      onEnterPip: activePlayer == null ? null : _enterPip,
                      hasReminder: _reminders.hasReminder,
                      onProgramOptions: _openProgramActionSheet,
                      onClose: _dismissOverlay,
                      onExitLiveTv: () => unawaited(_exitLiveTv()),
                      onShiftTimeHours: (hours) {
                        if (multiServer != null) unawaited(_guide.shiftTimeWindow(hours, multiServer));
                      },
                      onJumpToNow: () {
                        if (multiServer != null) unawaited(_guide.jumpToNow(multiServer));
                      },
                    ),
                  ),

                if (mode == LiveTvOverlayMode.sideChannelList)
                  Positioned.fill(
                    child: SideChannelDrawer(
                      groups: groups,
                      selectedGroupId: _guide.selectedGroupId,
                      channels: visibleChannels,
                      playingChannel: _player.currentChannel,
                      currentProgramFor: _guide.currentProgramFor,
                      programsForChannel: _guide.programsForChannel,
                      isFavorite: _guide.isFavorite,
                      hasReminder: _reminders.hasReminder,
                      opacity: _guide.overlayOpacity,
                      enableBlur: _guide.enableFrostedBlur,
                      accentColor: _guide.accentColor,
                      showChannelNumbers: _guide.showChannelNumbers,
                      showChannelLogos: _guide.showChannelLogos,
                      use24HourClock: _guide.use24HourClock,
                      channelSortOrder: _guide.channelSortOrder,
                      onSelectGroup: _guide.selectGroup,
                      onSelectChannel: _handleTuneAndFullscreen,
                      onCycleChannelSort: () => unawaited(_guide.cycleChannelSortOrder()),
                      onProgramOptions: _openProgramActionSheet,
                      onClose: _dismissOverlay,
                    ),
                  ),

                if (mode == LiveTvOverlayMode.bottomInfoBar)
                  Positioned.fill(
                    child: BottomInfoBar(
                      channel: displayChannel,
                      currentProgram: displayChannel == null ? null : _guide.currentProgramFor(displayChannel),
                      nextProgram: displayChannel == null ? null : _guide.nextProgramFor(displayChannel),
                      favoriteChannels: favoriteChannels,
                      recentChannels: recentChannels,
                      isFavorite: displayChannel != null && _guide.isFavorite(displayChannel),
                      isMuted: _player.isMuted,
                      hasPreviousChannel: _player.previousChannel != null,
                      opacity: _guide.overlayOpacity,
                      enableBlur: _guide.enableFrostedBlur,
                      accentColor: _guide.accentColor,
                      volumeController: _player.volumeController,
                      player: activePlayer,
                      captureBuffer: _player.effectiveCaptureBuffer,
                      epochForPosition: _player.epochForPosition,
                      isPaused: _player.isPaused,
                      isAtLiveEdge: _player.isAtLiveEdge,
                      behindLiveSeconds: _player.behindLiveSeconds,
                      onTogglePlayPause: activePlayer == null ? null : () => unawaited(_player.togglePlayPause()),
                      onSeekRelativeSeconds: activePlayer == null
                          ? null
                          : (delta) => unawaited(_player.seekRelative(delta)),
                      onSeekToEpoch: _player.hasServerCaptureBuffer
                          ? (epoch) => unawaited(_player.seekToEpoch(epoch))
                          : null,
                      onJumpToLive: activePlayer == null ? null : () => unawaited(_player.jumpToLive()),
                      onSelectFavorite: _handleTuneAndFullscreen,
                      onSelectRecent: _handleTuneAndFullscreen,
                      onRemoveRecent: (ch) => unawaited(_player.removeRecentChannel(ch)),
                      onPreviousChannel: () {
                        unawaited(_player.switchToPreviousChannel(multiServer: multiServer));
                        _guide.enterFullscreen();
                      },
                      onToggleFavorite: () {
                        final ch = displayChannel;
                        if (ch != null && multiServer != null) {
                          unawaited(_guide.toggleFavorite(ch, multiServer));
                        }
                      },
                      onOpenTransparentEpg: _guide.toggleTransparentEpg,
                      onOpenPreviewGuide: _guide.enterPreviewGuide,
                      onOpenSideChannelList: _guide.openSideChannelList,
                      onToggleMute: () => unawaited(_player.toggleMute()),
                      onOpenSearch: _guide.openSearch,
                      onEnterPip: activePlayer == null ? null : _enterPip,
                      onEnterMultiview: _multiview.isSupported ? () => unawaited(_enterMultiview()) : null,
                      onCycleAspectMode: () => unawaited(_player.cycleAspectMode()),
                      onOpenQuickSettings: _guide.openQuickSettings,
                      onExitLiveTv: () => unawaited(_exitLiveTv()),
                      onClose: _dismissOverlay,
                    ),
                  ),

                if (mode == LiveTvOverlayMode.quickSettings)
                  Positioned.fill(
                    child: QuickSettingsDrawer(
                      opacity: _guide.overlayOpacity,
                      enableBlur: _guide.rawBlurPreference,
                      autoPreviewOnFocus: _guide.autoPreviewOnFocus,
                      defaultView: _guide.defaultView,
                      channelSortOrder: _guide.channelSortOrder,
                      startInLiveTvOnLaunch:
                          SettingsService.instanceOrNull?.read(SettingsService.startupSection) ==
                          NavigationTabId.liveTv,
                      rowDensity: _guide.rowDensity,
                      accentPreset: _guide.accentPreset,
                      aspectMode: _player.aspectMode,
                      showChannelNumbers: _guide.showChannelNumbers,
                      showChannelLogos: _guide.showChannelLogos,
                      use24HourClock: _guide.use24HourClock,
                      showClockOverlay: _guide.showClockOverlay,
                      showStatsOverlay: _guide.showStatsOverlay,
                      isSleepTimerActive: _sleepTimer.isActive,
                      timeshiftCacheMb: _player.timeshiftCacheMb,
                      maxTimeshiftCacheMb: _player.maxAllowedTimeshiftCacheMb,
                      tracks: _player.tracks,
                      trackSelection: _player.trackSelection,
                      onOpacityChanged: (v) => unawaited(_guide.setOverlayOpacity(v)),
                      onBlurChanged: (v) => unawaited(_guide.setEnableFrostedBlur(v)),
                      onAutoPreviewChanged: (v) => unawaited(_guide.setAutoPreviewOnFocus(v)),
                      onDefaultViewChanged: (v) => unawaited(_guide.setDefaultView(v)),
                      onChannelSortOrderChanged: (v) => unawaited(_guide.setChannelSortOrder(v)),
                      onStartInLiveTvChanged: (enabled) {
                        final settings = SettingsService.instanceOrNull;
                        if (settings == null) return;
                        unawaited(
                          settings
                              .write(
                                SettingsService.startupSection,
                                enabled ? NavigationTabId.liveTv : NavigationTabId.discover,
                              )
                              .then((_) {
                                if (mounted) setState(() {});
                              }),
                        );
                      },
                      onRowDensityChanged: (v) => unawaited(_guide.setRowDensity(v)),
                      onAccentPresetChanged: (v) => unawaited(_guide.setAccentPreset(v)),
                      onCycleAspectMode: () => unawaited(_player.cycleAspectMode()),
                      onShowChannelNumbersChanged: (v) => unawaited(_guide.setShowChannelNumbers(v)),
                      onShowChannelLogosChanged: (v) => unawaited(_guide.setShowChannelLogos(v)),
                      onUse24HourClockChanged: (v) => unawaited(_guide.setUse24HourClock(v)),
                      onShowClockOverlayChanged: (v) => unawaited(_guide.setShowClockOverlay(v)),
                      onShowStatsOverlayChanged: (v) => unawaited(_guide.setShowStatsOverlay(v)),
                      onTimeshiftCacheMbChanged: (mb) => unawaited(_player.setTimeshiftCacheMb(mb)),
                      onSelectAudioTrack: (track) => unawaited(_player.selectAudioTrack(track)),
                      onSelectSubtitleTrack: (track) => unawaited(_player.selectSubtitleTrack(track)),
                      onEnterPip: _enterPip,
                      onEnterMultiview: _multiview.isSupported ? () => unawaited(_enterMultiview()) : null,
                      onOpenSleepTimer: () => unawaited(_openSleepTimerDialog()),
                      onOpenSearch: _guide.openSearch,
                      onOpenGroupManager: _guide.openGroupManager,
                      onOpenRemoteSettings: _guide.openRemoteSettings,
                      onOpenRecordings: _hasAnyDvrServer(multiServer) ? _guide.openRecordings : null,
                      onOpenPreviewGuide: _guide.enterPreviewGuide,
                      onReloadGuide: () {
                        if (multiServer != null) unawaited(_guide.reloadGuide(multiServer));
                      },
                      onCheckForUpdates: UpdateService.isUpdateCheckAvailable
                          ? () => unawaited(_checkForUpdatesFromLiveTv())
                          : null,
                      onExitLiveTv: () => unawaited(_exitLiveTv()),
                      onClose: _dismissOverlay,
                    ),
                  ),

                if (mode == LiveTvOverlayMode.search)
                  Positioned.fill(
                    child: LiveTvSearchOverlay(
                      onSearch: _guide.searchGuide,
                      opacity: _guide.overlayOpacity,
                      enableBlur: _guide.enableFrostedBlur,
                      accentColor: _guide.accentColor,
                      showChannelNumbers: _guide.showChannelNumbers,
                      showChannelLogos: _guide.showChannelLogos,
                      onSelectHit: _handleSearchHitSelected,
                      onClose: _handleBack,
                    ),
                  ),

                if (mode == LiveTvOverlayMode.groupManager)
                  Positioned.fill(
                    child: GroupManagerOverlay(
                      guide: _guide,
                      opacity: _guide.overlayOpacity,
                      enableBlur: _guide.enableFrostedBlur,
                      accentColor: _guide.accentColor,
                      onClose: _handleBack,
                    ),
                  ),

                if (mode == LiveTvOverlayMode.remoteSettings)
                  Positioned.fill(
                    child: RemoteSettingsOverlay(
                      mapper: _remoteMapper,
                      opacity: _guide.overlayOpacity,
                      enableBlur: _guide.enableFrostedBlur,
                      accentColor: _guide.accentColor,
                      onClose: _handleBack,
                    ),
                  ),

                if (mode == LiveTvOverlayMode.recordings)
                  Positioned.fill(
                    child: RecordingsOverlay(
                      opacity: _guide.overlayOpacity,
                      enableBlur: _guide.enableFrostedBlur,
                      accentColor: _guide.accentColor,
                      onClose: _handleBack,
                    ),
                  ),

                if (mode == LiveTvOverlayMode.multiview)
                  Positioned.fill(
                    child: MultiviewOverlay(
                      controller: _multiview,
                      groups: groups,
                      selectedGroupId: _guide.selectedGroupId,
                      channels: visibleChannels.isNotEmpty ? visibleChannels : _sortedAllChannels,
                      currentProgramFor: _guide.currentProgramFor,
                      isFavorite: _guide.isFavorite,
                      opacity: _guide.overlayOpacity,
                      enableBlur: _guide.enableFrostedBlur,
                      accentColor: _guide.accentColor,
                      showChannelNumbers: _guide.showChannelNumbers,
                      showChannelLogos: _guide.showChannelLogos,
                      onSelectGroup: _guide.selectGroup,
                      onExpandChannelToFullScreen: (ch) => unawaited(_exitMultiview(expandChannel: ch)),
                      onAssignChannelToPane: (paneIndex, ch) =>
                          unawaited(_multiview.setPaneChannel(paneIndex, ch, multiServer: multiServer)),
                      onRetryPane: (paneIndex) => unawaited(_multiview.retryPane(paneIndex, multiServer: multiServer)),
                      onAddPaneRequested: () => unawaited(_addMultiviewPane()),
                      onExitMultiview: () => unawaited(_exitMultiview()),
                    ),
                  ),

                if (_actionSheetChannel != null && _actionSheetProgram != null)
                  Positioned.fill(
                    child: ProgramActionSheet(
                      channel: _actionSheetChannel!,
                      program: _actionSheetProgram!,
                      existingReminder: _reminders.reminderFor(_actionSheetChannel!, _actionSheetProgram!),
                      canRecord: _canRecordChannel(_actionSheetChannel!, multiServer),
                      isRecordingScheduled: _actionSheetProgram!.recordingRuleKey != null,
                      opacity: _guide.overlayOpacity,
                      enableBlur: _guide.enableFrostedBlur,
                      accentColor: _guide.accentColor,
                      onWatchChannel: () {
                        final ch = _actionSheetChannel!;
                        _closeProgramActionSheet();
                        _handleTuneAndFullscreen(ch);
                      },
                      onSetReminder: () {
                        final ch = _actionSheetChannel!;
                        final prog = _actionSheetProgram!;
                        _closeProgramActionSheet();
                        unawaited(_reminders.scheduleReminder(channel: ch, program: prog, autoSwitch: false));
                        showSnackBar(
                          context,
                          t.liveTvGuide.reminderSet(title: prog.displayTitle),
                          type: SnackBarType.success,
                        );
                      },
                      onSetAutoSwitch: () {
                        final ch = _actionSheetChannel!;
                        final prog = _actionSheetProgram!;
                        _closeProgramActionSheet();
                        unawaited(_reminders.scheduleReminder(channel: ch, program: prog, autoSwitch: true));
                        showSnackBar(
                          context,
                          t.liveTvGuide.autoSwitchSet(title: prog.displayTitle),
                          type: SnackBarType.success,
                        );
                      },
                      onCancelReminder: () {
                        final existing = _reminders.reminderFor(_actionSheetChannel!, _actionSheetProgram!);
                        _closeProgramActionSheet();
                        if (existing != null) {
                          unawaited(_reminders.cancelReminder(existing.id));
                          showSnackBar(context, t.liveTvGuide.reminderCancelled);
                        }
                      },
                      onRecord: () {
                        final ch = _actionSheetChannel!;
                        final prog = _actionSheetProgram!;
                        unawaited(_recordProgramFromSheet(ch, prog));
                      },
                      onManageRecording: () {
                        final ch = _actionSheetChannel!;
                        final prog = _actionSheetProgram!;
                        unawaited(_manageRecordingFromSheet(ch, prog));
                      },
                      onClose: _closeProgramActionSheet,
                    ),
                  ),

                // Layer 4: Persistent Full-Screen Corner Clock & Stream Stats HUDs
                if (mode == LiveTvOverlayMode.fullscreen && _guide.showStatsOverlay && activePlayer != null)
                  Positioned(
                    left: safe.left + 16,
                    top: safe.top + 16,
                    child: IgnorePointer(child: PlayerPerformanceOverlay(player: activePlayer, active: true)),
                  ),

                if (mode == LiveTvOverlayMode.fullscreen && _guide.showClockOverlay)
                  Positioned(
                    right: safe.right + 20,
                    top: safe.top + 16,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: const BoxDecoration(
                          color: Color(0xBB000000),
                          borderRadius: BorderRadius.all(Radius.circular(8)),
                          border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
                        ),
                        child: const SystemClock(
                          style: TextStyle(
                            color: LiveTvGuidePalette.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),

                // Layer 5: Instant Zap / Tuning OSD Banner in Full-Screen Mode
                if (mode == LiveTvOverlayMode.fullscreen &&
                    displayChannel != null &&
                    (_player.isZapBannerVisible || _player.isTuning))
                  IgnorePointer(
                    child: ZapBannerOverlay(
                      channel: displayChannel,
                      currentProgram: _guide.currentProgramFor(displayChannel),
                      isTuning: _player.isTuning || _player.pendingZapChannel != null,
                    ),
                  ),

                // Layer 6: Floating Program Reminder / Auto-Switch Countdown Banner
                if (_reminders.activeAlert != null)
                  Positioned.fill(
                    child: ReminderBannerOverlay(
                      alert: _reminders.activeAlert!,
                      accentColor: _guide.accentColor,
                      onSwitchNow: () => _switchToReminder(_reminders.activeAlert!.reminder),
                      onDismiss: () => unawaited(_reminders.dismissActiveAlert()),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
