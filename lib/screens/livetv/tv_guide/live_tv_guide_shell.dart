import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../focus/dpad_navigator.dart';
import '../../../focus/dpad_select_long_press_controller.dart';
import '../../../i18n/strings.g.dart';
import '../../../models/livetv_channel.dart';
import '../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../mpv/mpv.dart';
import '../../../providers/multi_server_provider.dart';
import '../../../services/livetv/live_tv_history_store.dart';
import '../../../utils/platform_detector.dart';
import '../../../utils/snackbar_helper.dart';
import 'controllers/live_tv_guide_controller.dart';
import 'controllers/live_tv_player_controller.dart';
import 'overlays/bottom_info_bar.dart';
import 'overlays/preview_guide_overlay.dart';
import 'overlays/quick_settings_drawer.dart';
import 'overlays/side_channel_drawer.dart';
import 'overlays/transparent_epg_overlay.dart';
import 'overlays/zap_banner_overlay.dart';

/// Persistent full-window Live TV shell hosted inside a transparent [VideoPlayerRoute].
///
/// Keeps a single hardware-accelerated [Video] widget mounted across every overlay state
/// transition (Preview Guide ↔ Full-Screen ↔ Transparent EPG ↔ Side Channel List ↔
/// Bottom Info Bar ↔ Quick Settings) using native `setVideoRect` on both Android and Windows.
class LiveTvGuideShell extends StatefulWidget {
  final LiveTvGuideController? guideController;
  final LiveTvPlayerController? playerController;
  final bool autoLoad;

  const LiveTvGuideShell({super.key, this.guideController, this.playerController, this.autoLoad = true});

  @override
  State<LiveTvGuideShell> createState() => _LiveTvGuideShellState();
}

class _LiveTvGuideShellState extends State<LiveTvGuideShell> with WidgetsBindingObserver {
  final GlobalKey _videoKey = GlobalKey(debugLabel: 'persistent_live_tv_video');
  final FocusNode _fullscreenFocusNode = FocusNode(debugLabel: 'live_tv_fullscreen');
  final DpadSelectLongPressController _selectLongPress = DpadSelectLongPressController();

  late LiveTvGuideController _guide;
  late LiveTvPlayerController _player;
  bool _ownsGuide = false;
  bool _ownsPlayer = false;
  bool _initialized = false;
  bool _sidebarExpanded = false;
  Timer? _autoPreviewTimer;
  Timer? _epgRefreshTimer;
  int _lastShownErrorSeq = 0;
  bool _exiting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.guideController != null && widget.playerController != null) {
      _guide = widget.guideController!;
      _player = widget.playerController!;
      _guide.addListener(_onStateChanged);
      _player.addListener(_onStateChanged);
      _initialized = true;
      if (widget.autoLoad) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_bootstrapDataAndPreview());
        });
      }
    } else {
      unawaited(_initOwnedControllers());
    }
  }

  Future<void> _initOwnedControllers() async {
    final store = await LiveTvHistoryStore.load();
    if (!mounted) return;
    _guide = widget.guideController ?? LiveTvGuideController(historyStore: store);
    _ownsGuide = widget.guideController == null;
    _player = widget.playerController ?? LiveTvPlayerController(historyStore: store);
    _ownsPlayer = widget.playerController == null;
    _guide.addListener(_onStateChanged);
    _player.addListener(_onStateChanged);
    setState(() => _initialized = true);

    if (widget.autoLoad) {
      await _bootstrapDataAndPreview();
    }

    _epgRefreshTimer?.cancel();
    _epgRefreshTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      if (!mounted) return;
      final multiServer = context.read<MultiServerProvider?>();
      if (multiServer != null) unawaited(_guide.loadPrograms(multiServer));
    });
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
    _autoPreviewTimer?.cancel();
    _epgRefreshTimer?.cancel();
    _selectLongPress.dispose();
    _fullscreenFocusNode.dispose();
    if (_initialized) {
      _guide.removeListener(_onStateChanged);
      _player.removeListener(_onStateChanged);
      if (_ownsPlayer) _player.dispose();
      if (_ownsGuide) _guide.dispose();
    }
    super.dispose();
  }

  Future<void> _exitLiveTv() async {
    if (_exiting) return;
    _exiting = true;
    if (_initialized && _ownsPlayer) {
      await _player.shutdown();
    }
    if (mounted) {
      Navigator.of(context).pop(true);
    }
  }

  void _handleBack() {
    if (!_initialized) {
      unawaited(_exitLiveTv());
      return;
    }
    if (_guide.mode == LiveTvOverlayMode.previewGuide && _sidebarExpanded) {
      setState(() => _sidebarExpanded = false);
      return;
    }
    final shouldExit = _guide.handleBackPressed();
    if (shouldExit) {
      unawaited(_exitLiveTv());
    }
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

  List<LiveTvChannel> get _activeChannels =>
      _guide.channelsForGroup(_guide.selectedGroupId, recentScopeKeys: _player.recentScopeKeys);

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

    final multiServer = context.read<MultiServerProvider?>();
    final channels = _activeChannels.isNotEmpty ? _activeChannels : _guide.allChannels;

    // Up / Down: debounced channel zapping with instant OSD banner.
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.channelUp) {
      _player.zapByDelta(-1, channels: channels, multiServer: multiServer);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.channelDown) {
      _player.zapByDelta(1, channels: channels, multiServer: multiServer);
      return KeyEventResult.handled;
    }

    // Left: slide-out translucent side channel list.
    if (key == LogicalKeyboardKey.arrowLeft && event is KeyDownEvent) {
      _guide.openSideChannelList();
      return KeyEventResult.handled;
    }

    // Right: flip to previous channel, or open Bottom Info Bar if no previous channel yet.
    if (key == LogicalKeyboardKey.arrowRight && event is KeyDownEvent) {
      if (_player.previousChannel != null) {
        unawaited(_player.switchToPreviousChannel(multiServer: multiServer));
      } else {
        _guide.toggleBottomInfoBar();
      }
      return KeyEventResult.handled;
    }

    // Menu / M: Quick Settings drawer.
    if ((key == LogicalKeyboardKey.contextMenu || key == LogicalKeyboardKey.f1 || key == LogicalKeyboardKey.keyM) &&
        event is KeyDownEvent) {
      _guide.openQuickSettings();
      return KeyEventResult.handled;
    }

    // G / Guide key: toggle Full-Screen Transparent EPG.
    if ((key == LogicalKeyboardKey.keyG || key == LogicalKeyboardKey.guide) && event is KeyDownEvent) {
      _guide.toggleTransparentEpg();
      return KeyEventResult.handled;
    }

    // I / Info key: toggle Bottom Info Bar.
    if ((key == LogicalKeyboardKey.keyI || key == LogicalKeyboardKey.info) && event is KeyDownEvent) {
      _guide.toggleBottomInfoBar();
      return KeyEventResult.handled;
    }

    // P: switch to Preview Guide.
    if (key == LogicalKeyboardKey.keyP && event is KeyDownEvent) {
      _guide.enterPreviewGuide();
      return KeyEventResult.handled;
    }

    // Space / Media Play-Pause: play or pause live stream.
    if ((key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.mediaPlayPause) && event is KeyDownEvent) {
      unawaited(_player.togglePlayPause());
      return KeyEventResult.handled;
    }

    // Desktop keyboard volume shortcuts (+ / - / volume keys).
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
      if (key == LogicalKeyboardKey.audioVolumeMute && event is KeyDownEvent) {
        unawaited(_player.toggleMute());
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  KeyEventResult _handleGlobalOverlayKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key.isBackKey) {
      _handleBack();
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.contextMenu || key == LogicalKeyboardKey.keyM) &&
        _guide.mode != LiveTvOverlayMode.quickSettings) {
      _guide.openQuickSettings();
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
    );
    final visibleChannels = _activeChannels;
    final currentKey = _player.currentChannel == null ? null : liveTvChannelScopeKey(_player.currentChannel!);
    final recentChannels = _guide
        .resolveRecentChannels(_player.recentScopeKeys)
        .where((ch) => currentKey == null || liveTvChannelScopeKey(ch) != currentKey)
        .toList(growable: false);
    final displayChannel = _player.displayChannel;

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
                // Layer 1: Persistent Hardware Video Surface (Preview Box ↔ Full-Screen)
                if (mode == LiveTvOverlayMode.previewGuide)
                  Positioned.fromRect(rect: previewRect, child: videoLayer)
                else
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
                      onSidebarExpandedChanged: (expanded) => setState(() => _sidebarExpanded = expanded),
                      onSelectGroup: _guide.selectGroup,
                      onSelectChannel: _handlePreviewSelectChannel,
                      onFocusChannel: _handlePreviewFocusChannel,
                      onToggleFavorite: (ch) {
                        if (multiServer != null) unawaited(_guide.toggleFavorite(ch, multiServer));
                      },
                      onExpandPreviewToFullScreen: _guide.enterFullscreen,
                      onShiftTimeHours: (hours) {
                        if (multiServer != null) unawaited(_guide.shiftTimeWindow(hours, multiServer));
                      },
                      onJumpToNow: () {
                        if (multiServer != null) unawaited(_guide.jumpToNow(multiServer));
                      },
                      onReloadGuide: () {
                        if (multiServer != null) unawaited(_guide.loadAll(multiServer));
                      },
                      onExitLiveTv: () => unawaited(_exitLiveTv()),
                    ),
                  ),

                if (mode == LiveTvOverlayMode.transparentEpg)
                  Positioned.fill(
                    child: TransparentEpgOverlay(
                      channels: visibleChannels.isNotEmpty ? visibleChannels : _guide.allChannels,
                      programsForChannel: _guide.programsForChannel,
                      isFavorite: _guide.isFavorite,
                      playingChannel: _player.currentChannel,
                      gridStart: _guide.gridStart,
                      gridEnd: _guide.gridEnd,
                      isLoadingPrograms: _guide.isLoadingPrograms,
                      opacity: _guide.overlayOpacity,
                      enableBlur: _guide.enableFrostedBlur,
                      onSelectChannel: _handleTuneAndFullscreen,
                      onToggleFavorite: (ch) {
                        if (multiServer != null) unawaited(_guide.toggleFavorite(ch, multiServer));
                      },
                      onOpenSideChannelList: _guide.openSideChannelList,
                      onOpenPreviewGuide: _guide.enterPreviewGuide,
                      onOpenQuickSettings: _guide.openQuickSettings,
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
                      isFavorite: _guide.isFavorite,
                      opacity: _guide.overlayOpacity,
                      enableBlur: _guide.enableFrostedBlur,
                      onSelectGroup: _guide.selectGroup,
                      onSelectChannel: _handleTuneAndFullscreen,
                      onClose: _guide.enterFullscreen,
                    ),
                  ),

                if (mode == LiveTvOverlayMode.bottomInfoBar)
                  Positioned.fill(
                    child: BottomInfoBar(
                      channel: _player.currentChannel,
                      currentProgram: _player.currentChannel == null
                          ? null
                          : _guide.currentProgramFor(_player.currentChannel!),
                      nextProgram: _player.currentChannel == null
                          ? null
                          : _guide.nextProgramFor(_player.currentChannel!),
                      recentChannels: recentChannels,
                      isFavorite: _player.currentChannel != null && _guide.isFavorite(_player.currentChannel!),
                      isMuted: _player.isMuted,
                      hasPreviousChannel: _player.previousChannel != null,
                      opacity: _guide.overlayOpacity,
                      enableBlur: _guide.enableFrostedBlur,
                      volumeController: _player.volumeController,
                      onSelectRecent: _handleTuneAndFullscreen,
                      onPreviousChannel: () {
                        unawaited(_player.switchToPreviousChannel(multiServer: multiServer));
                        _guide.enterFullscreen();
                      },
                      onToggleFavorite: () {
                        final ch = _player.currentChannel;
                        if (ch != null && multiServer != null) {
                          unawaited(_guide.toggleFavorite(ch, multiServer));
                        }
                      },
                      onOpenTransparentEpg: _guide.toggleTransparentEpg,
                      onOpenPreviewGuide: _guide.enterPreviewGuide,
                      onOpenSideChannelList: _guide.openSideChannelList,
                      onToggleMute: () => unawaited(_player.toggleMute()),
                      onOpenQuickSettings: _guide.openQuickSettings,
                      onExitLiveTv: () => unawaited(_exitLiveTv()),
                      onClose: _guide.enterFullscreen,
                    ),
                  ),

                if (mode == LiveTvOverlayMode.quickSettings)
                  Positioned.fill(
                    child: QuickSettingsDrawer(
                      opacity: _guide.overlayOpacity,
                      enableBlur: _guide.rawBlurPreference,
                      autoPreviewOnFocus: _guide.autoPreviewOnFocus,
                      tracks: _player.tracks,
                      trackSelection: _player.trackSelection,
                      onOpacityChanged: (v) => unawaited(_guide.setOverlayOpacity(v)),
                      onBlurChanged: (v) => unawaited(_guide.setEnableFrostedBlur(v)),
                      onAutoPreviewChanged: (v) => unawaited(_guide.setAutoPreviewOnFocus(v)),
                      onSelectAudioTrack: (track) => unawaited(_player.selectAudioTrack(track)),
                      onSelectSubtitleTrack: (track) => unawaited(_player.selectSubtitleTrack(track)),
                      onOpenPreviewGuide: _guide.enterPreviewGuide,
                      onReloadGuide: () {
                        if (multiServer != null) unawaited(_guide.loadAll(multiServer));
                      },
                      onExitLiveTv: () => unawaited(_exitLiveTv()),
                      onClose: _guide.enterFullscreen,
                    ),
                  ),

                // Layer 4: Instant Zap / Tuning OSD Banner in Full-Screen Mode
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}
