import 'player_base.dart';

/// Players whose video lives in a native surface behind the Flutter window,
/// and so must be told where to put it.
///
/// Constrained to [PlayerBase] so both [PlayerNative] backends (Windows child
/// HWND, Linux Wayland subsurface, Android mpv SurfaceView) and [PlayerAndroid]
/// (ExoPlayer SurfaceView) share the exact same geometry contract. `Video` keys
/// its layout reporting off this type: mixing it in is what says the player has
/// a surface worth positioning.
mixin VideoRectSupport on PlayerBase {
  Future<void> setVideoRect({
    required int left,
    required int top,
    required int right,
    required int bottom,
    required double devicePixelRatio,
  }) async {
    await invoke('setVideoRect', {
      'left': left,
      'top': top,
      'right': right,
      'bottom': bottom,
      'devicePixelRatio': devicePixelRatio,
    });
  }
}
