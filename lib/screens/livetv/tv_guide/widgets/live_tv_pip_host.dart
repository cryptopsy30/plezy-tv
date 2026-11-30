import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../../i18n/strings.g.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../mpv/mpv.dart';
import '../../../../services/livetv/live_tv_pip_controller.dart';
import '../../../../utils/platform_detector.dart';
import '../../../../utils/video_player_navigation.dart';
import '../../../../widgets/app_icon.dart';
import '../../../../widgets/clickable_cursor.dart';
import '../live_tv_guide_shell.dart';

/// Root host wrapping Plezy's profile navigator so an active Live TV PiP stream
/// punches cleanly through opaque Plezy screens down to the hardware video plane.
///
/// When PiP is inactive this widget is a zero-cost passthrough. When active:
/// 1. The persistent [Video] widget is positioned at the corner PiP rect (moving
///    the native HWND / SurfaceView via [VideoRectSupport] without reloading).
/// 2. The underlying Plezy navigator is clipped with an even-odd rect cutout at
///    the exact same PiP rect so normal opaque screens never cover the video.
/// 3. Floating PiP chrome sits on top of the cutout for dragging, mute, expand,
///    and closing (which frees the Plex tuner immediately).
class LiveTvPipHost extends StatefulWidget {
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  const LiveTvPipHost({super.key, required this.navigatorKey, required this.child});

  @override
  State<LiveTvPipHost> createState() => _LiveTvPipHostState();
}

class _LiveTvPipHostState extends State<LiveTvPipHost> {
  final LiveTvPipController _pip = LiveTvPipController.instance;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _pip.addListener(_onPipChanged);
  }

  @override
  void dispose() {
    _pip.removeListener(_onPipChanged);
    if (_pip.isActive) {
      unawaited(_pip.closePip());
    }
    super.dispose();
  }

  void _onPipChanged() {
    if (mounted) setState(() {});
  }

  Rect _computePipRect(Size screenSize, EdgeInsets safePadding) {
    final isDesktop = PlatformDetector.isDesktopOS();
    final width = (isDesktop ? 340.0 : 256.0).clamp(180.0, screenSize.width * 0.45);
    final height = width * (9.0 / 16.0);
    const margin = 20.0;
    final minX = safePadding.left + margin;
    final minY = safePadding.top + margin;
    final maxX = (screenSize.width - safePadding.right - width - margin).clamp(minX, screenSize.width);
    final maxY = (screenSize.height - safePadding.bottom - height - margin).clamp(minY, screenSize.height);

    final custom = _pip.customTopLeft;
    final left = custom == null ? maxX : custom.dx.clamp(minX, maxX);
    final top = custom == null ? maxY : custom.dy.clamp(minY, maxY);
    return Rect.fromLTWH(left, top, width, height);
  }

  Future<void> _expandToLiveTv() async {
    final nav = widget.navigatorKey.currentState;
    if (nav == null) return;
    final adopted = _pip.takeSessionForShell();
    if (adopted == null) return;
    adopted.guideController.enterFullscreen();
    final route = VideoPlayerRoute(
      builder: (_) => LiveTvGuideShell(
        guideController: adopted.guideController,
        playerController: adopted.playerController,
        adoptProvidedControllers: true,
        autoLoad: false,
      ),
    );
    await route.push(nav);
  }

  @override
  Widget build(BuildContext context) {
    if (!_pip.isActive) return widget.child;

    final playerCtrl = _pip.playerController;
    final activePlayer = playerCtrl?.player;
    if (playerCtrl == null || activePlayer == null) return widget.child;

    final size = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final pipRect = _computePipRect(size, safe);
    final channel = playerCtrl.currentChannel ?? playerCtrl.displayChannel;

    return Stack(
      fit: StackFit.expand,
      children: [
        // 1. Hardware video surface positioned at the corner PiP rect.
        Positioned.fromRect(
          rect: pipRect,
          child: Video(
            player: activePlayer,
            backgroundColor: Colors.black,
            hasFirstFrame: playerCtrl.hasFirstFrameListenable,
          ),
        ),

        // 2. Underlying Plezy app UI with a transparent cutout punched at pipRect.
        ClipPath(clipper: _PipCutoutClipper(pipRect), child: widget.child),

        // 3. Interactive PiP border, drag surface, and quick controls.
        Positioned.fromRect(
          rect: pipRect,
          child: MouseRegion(
            cursor: PlatformDetector.isDesktopOS() ? SystemMouseCursors.move : MouseCursor.defer,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: Listener(
              onPointerSignal: PlatformDetector.isDesktopOS()
                  ? (event) {
                      if (event is PointerScrollEvent && event.scrollDelta.dy != 0) {
                        playerCtrl.adjustVolume(event.scrollDelta.dy < 0 ? 5.0 : -5.0);
                      }
                    }
                  : null,
              child: GestureDetector(
                onDoubleTap: () => unawaited(_expandToLiveTv()),
                onPanUpdate: PlatformDetector.isDesktopOS()
                    ? (details) {
                        _pip.updatePosition(Offset(pipRect.left + details.delta.dx, pipRect.top + details.delta.dy));
                      }
                    : null,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.transparent,
                    borderRadius: const BorderRadius.all(Radius.circular(10)),
                    border: Border.fromBorderSide(
                      BorderSide(
                        color: _hovered ? LiveTvGuidePalette.accent : const Color(0x88EDEDED),
                        width: _hovered ? 2 : 1.5,
                      ),
                    ),
                  ),
                  child: Stack(
                    children: [
                      // Top-left channel badge
                      Positioned(
                        left: 8,
                        top: 8,
                        right: 92,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: const BoxDecoration(
                            color: Color(0xCC000000),
                            borderRadius: BorderRadius.all(Radius.circular(6)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: const BoxDecoration(
                                  color: LiveTvGuidePalette.liveRed,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  channel?.displayName ?? t.liveTv.live,
                                  style: const TextStyle(
                                    color: LiveTvGuidePalette.textPrimary,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      // Top-right actions: Mute, Expand to Live TV, Close PiP
                      Positioned(
                        right: 6,
                        top: 6,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _PipIconButton(
                              icon: playerCtrl.isMuted ? Symbols.volume_off_rounded : Symbols.volume_up_rounded,
                              tooltip: playerCtrl.isMuted ? t.liveTvGuide.unmute : t.liveTvGuide.mute,
                              onTap: () => unawaited(playerCtrl.toggleMute()),
                            ),
                            const SizedBox(width: 4),
                            _PipIconButton(
                              icon: Symbols.open_in_full_rounded,
                              tooltip: t.liveTvGuide.returnToLiveTv,
                              onTap: () => unawaited(_expandToLiveTv()),
                            ),
                            const SizedBox(width: 4),
                            _PipIconButton(
                              icon: Symbols.close_rounded,
                              tooltip: t.liveTvGuide.closePip,
                              onTap: () => unawaited(_pip.closePip()),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PipIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _PipIconButton({required this.icon, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: ClickableCursor(
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            width: 26,
            height: 26,
            decoration: const BoxDecoration(
              color: Color(0xCC000000),
              borderRadius: BorderRadius.all(Radius.circular(6)),
              border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
            ),
            alignment: Alignment.center,
            child: AppIcon(icon, size: 15, color: LiveTvGuidePalette.textPrimary),
          ),
        ),
      ),
    );
  }
}

class _PipCutoutClipper extends CustomClipper<Path> {
  final Rect cutout;

  const _PipCutoutClipper(this.cutout);

  @override
  Path getClip(Size size) {
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(RRect.fromRectAndRadius(cutout, const Radius.circular(10)));
  }

  @override
  bool shouldReclip(_PipCutoutClipper oldClipper) => oldClipper.cutout != cutout;
}
