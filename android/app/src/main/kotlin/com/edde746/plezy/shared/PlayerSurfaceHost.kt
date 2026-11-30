package com.edde746.plezy.shared

import android.app.Activity
import android.graphics.Color
import android.graphics.PixelFormat
import android.view.Gravity
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.ViewGroup
import android.widget.FrameLayout
import com.edde746.plezy.mpv.OsdPlanePolicy

/** Shared Android view scaffold beneath the ExoPlayer and mpv cores. */
internal object PlayerSurfaceHost {
  /**
   * The black background is only ever visible where no below-window
   * SurfaceView punches the window: the GL-vo mpv paths, which hide the OSD
   * plane. With a full-size OSD/ASS plane in the container the whole player
   * is punched out of the window and the letterbox is that plane's pixels
   * instead; see [createOsdSurface].
   */
  fun createContainer(activity: Activity, clipChildren: Boolean = false): FrameLayout = FrameLayout(activity).apply {
    layoutParams = ViewGroup.LayoutParams(
      ViewGroup.LayoutParams.MATCH_PARENT,
      ViewGroup.LayoutParams.MATCH_PARENT
    )
    setBackgroundColor(Color.BLACK)
    this.clipChildren = clipChildren
  }

  fun createVideoSurface(activity: Activity, callback: SurfaceHolder.Callback): SurfaceView = SurfaceView(activity).apply {
    layoutParams = FrameLayout.LayoutParams(
      FrameLayout.LayoutParams.MATCH_PARENT,
      FrameLayout.LayoutParams.MATCH_PARENT
    )
    holder.addCallback(callback)
    setZOrderOnTop(false)
    setZOrderMediaOverlay(false)
    FlutterOverlayHelper.applyCompositionOrder(this, -2)
  }

  /**
   * Transparent plane directly above the video surface for the mpv
   * `vo=mediacodec` subtitle/OSD output. Media-overlay z-order keeps it above
   * the video SurfaceView but still beneath the Flutter window content.
   *
   * Being a full-size below-window SurfaceView, it punches the whole
   * container out of the window canvas, so the letterbox around the picture
   * is whatever this plane shows there. Which black survives HDR/Dolby Vision
   * output depends on the device, and any extra layer to paint the bars
   * demotes the video plane to GPU composition and drops the HDR output
   * (#2287), so the plane itself carries them:
   * - By default the fork fills the margins opaque black (mpv-build patch
   *   0106). A transparent margin scans out as the compositor's own
   *   background, which MediaTek TV pipelines render above black (gray
   *   bars, #2163). Subtitles placed in the margins draw over the fill in
   *   the same buffer.
   * - Where [DeviceQuirks.raisesGraphicsBlackInDolbyVision] holds (Amlogic
   *   Google TV boxes), that fill comes out gray and a transparent margin
   *   stays black (#2926), so mpv runs with
   *   `vo-mediacodec-letterbox-fill=no`, which leaves the margins as
   *   ExoPlayer's overlay leaves them.
   *
   * [renderScale] < 1 gives the plane a fixed buffer size below its view size
   * (see [OsdPlanePolicy]); mpv then rasterizes at that size and the
   * compositor scales the plane to the view. Re-applied on every layout so a
   * container resize keeps the ratio.
   */
  fun createOsdSurface(activity: Activity, callback: SurfaceHolder.Callback, renderScale: Float = 1f): SurfaceView = SurfaceView(activity).apply {
    layoutParams = FrameLayout.LayoutParams(
      FrameLayout.LayoutParams.MATCH_PARENT,
      FrameLayout.LayoutParams.MATCH_PARENT
    )
    holder.addCallback(callback)
    holder.setFormat(PixelFormat.TRANSLUCENT)
    setZOrderOnTop(false)
    setZOrderMediaOverlay(true)
    FlutterOverlayHelper.applyCompositionOrder(this, -1)
    if (renderScale < 1f) {
      addOnLayoutChangeListener { view, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom ->
        if (right - left == oldRight - oldLeft && bottom - top == oldBottom - oldTop) return@addOnLayoutChangeListener
        val size = OsdPlanePolicy.fixedSizeFor(right - left, bottom - top, renderScale) ?: return@addOnLayoutChangeListener
        (view as SurfaceView).holder.setFixedSize(size.width, size.height)
      }
    }
  }

  fun attachToContent(activity: Activity, container: FrameLayout): ViewGroup {
    val contentView = activity.findViewById<ViewGroup>(android.R.id.content)
    contentView.addView(container, 0)
    ensureFlutterOverlayOnTop(contentView, container)
    return contentView
  }

  fun ensureFlutterOverlayOnTop(contentView: ViewGroup, surfaceContainer: ViewGroup?): Boolean {
    val flutterContainer = FlutterOverlayHelper.findFlutterContainer(contentView, surfaceContainer)
      ?: return false
    if (contentView.getChildAt(contentView.childCount - 1) !== flutterContainer) {
      FlutterOverlayHelper.configureFlutterZOrder(contentView, flutterContainer, compositionOrder = 1)
    }
    return true
  }

  /**
   * Positions [container] at physical pixel bounds `[left, top, right, bottom]` inside its parent
   * content view (matching Flutter's `Video._updateVideoRect` coordinates). Snaps back to
   * `MATCH_PARENT` whenever the requested rect covers the entire parent so full-screen playback
   * survives orientation/display changes cleanly. Returns `true` only when layout params actually
   * changed, preventing redundant layout passes.
   */
  fun applyVideoRect(container: FrameLayout, left: Int, top: Int, right: Int, bottom: Int): Boolean {
    val width = right - left
    val height = bottom - top
    if (width <= 0 || height <= 0) return false

    val parent = container.parent as? ViewGroup
    val isFullScreen = parent != null &&
      parent.width > 0 &&
      parent.height > 0 &&
      left <= 0 &&
      top <= 0 &&
      right >= parent.width &&
      bottom >= parent.height

    val targetWidth = if (isFullScreen) ViewGroup.LayoutParams.MATCH_PARENT else width
    val targetHeight = if (isFullScreen) ViewGroup.LayoutParams.MATCH_PARENT else height
    val targetLeft = if (isFullScreen) 0 else left.coerceAtLeast(0)
    val targetTop = if (isFullScreen) 0 else top.coerceAtLeast(0)
    val targetGravity = Gravity.TOP or Gravity.START

    val current = container.layoutParams as? FrameLayout.LayoutParams
    if (current != null &&
      current.width == targetWidth &&
      current.height == targetHeight &&
      current.leftMargin == targetLeft &&
      current.topMargin == targetTop &&
      current.gravity == targetGravity
    ) {
      return false
    }

    container.layoutParams = FrameLayout.LayoutParams(targetWidth, targetHeight, targetGravity).apply {
      leftMargin = targetLeft
      topMargin = targetTop
    }
    container.requestLayout()
    return true
  }
}
