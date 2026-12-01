package com.edde746.plezy.multiview

import android.app.Activity
import android.view.Gravity
import android.view.SurfaceView
import android.view.View.MeasureSpec
import android.widget.FrameLayout
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import com.edde746.plezy.shared.PlayerSurfaceHost
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner

@UnstableApi
@RunWith(RobolectricTestRunner::class)
class MultiviewAspectRatioTest {

  @Test
  fun aspectRatioFrameLayoutPreserves16x9AcrossPaneResizes() {
    val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
    val root = FrameLayout(activity)
    activity.setContentView(root)
    root.layout(0, 0, 1920, 1080)

    val paneContainer = FrameLayout(activity).apply {
      layoutParams = FrameLayout.LayoutParams(1, 1, Gravity.TOP or Gravity.START)
      clipChildren = true
      clipToPadding = true
    }
    val aspectContainer = AspectRatioFrameLayout(activity).apply {
      layoutParams = FrameLayout.LayoutParams(
        FrameLayout.LayoutParams.MATCH_PARENT,
        FrameLayout.LayoutParams.MATCH_PARENT,
        Gravity.CENTER
      )
      resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
    }
    val surfaceView = SurfaceView(activity).apply {
      layoutParams = FrameLayout.LayoutParams(
        FrameLayout.LayoutParams.MATCH_PARENT,
        FrameLayout.LayoutParams.MATCH_PARENT
      )
    }
    aspectContainer.addView(surfaceView)
    paneContainer.addView(aspectContainer)
    root.addView(paneContainer)

    val videoAspect = 16f / 9f
    aspectContainer.setAspectRatio(videoAspect)

    fun measureAndLayout(left: Int, top: Int, right: Int, bottom: Int) {
      PlayerSurfaceHost.applyVideoRect(paneContainer, left, top, right, bottom)
      val w = right - left
      val h = bottom - top
      paneContainer.measure(
        MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY),
        MeasureSpec.makeMeasureSpec(h, MeasureSpec.EXACTLY)
      )
      paneContainer.layout(left, top, right, bottom)
    }

    // 2-up side-by-side on 1920x1080 (each pane is 958x1034, taller than 16:9) -> letterboxed to 958x538 (Media3 truncates 538.875).
    measureAndLayout(0, 0, 958, 1034)
    assertEquals(958, aspectContainer.measuredWidth)
    assertEquals((958f / videoAspect).toInt(), aspectContainer.measuredHeight)
    assertEquals(aspectContainer.measuredWidth, surfaceView.measuredWidth)
    assertEquals(aspectContainer.measuredHeight, surfaceView.measuredHeight)

    // Wide short pane (1200x400, wider than 16:9) -> pillarboxed to 711x400.
    measureAndLayout(0, 0, 1200, 400)
    assertEquals((400f * videoAspect).toInt(), aspectContainer.measuredWidth)
    assertEquals(400, aspectContainer.measuredHeight)
    assertEquals(aspectContainer.measuredWidth, surfaceView.measuredWidth)
    assertEquals(aspectContainer.measuredHeight, surfaceView.measuredHeight)
  }
}
