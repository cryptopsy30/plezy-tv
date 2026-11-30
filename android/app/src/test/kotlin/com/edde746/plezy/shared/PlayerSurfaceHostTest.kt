package com.edde746.plezy.shared

import android.app.Activity
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.view.Gravity
import android.view.SurfaceHolder
import android.view.ViewGroup
import android.widget.FrameLayout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class PlayerSurfaceHostTest {

  @Test
  fun scaffoldCreatesFullScreenBlackVideoLayerBehindFlutterContent() {
    val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
    activity.setContentView(FrameLayout(activity))
    val callback = object : SurfaceHolder.Callback {
      override fun surfaceCreated(holder: SurfaceHolder) = Unit
      override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit
      override fun surfaceDestroyed(holder: SurfaceHolder) = Unit
    }

    val container = PlayerSurfaceHost.createContainer(activity, clipChildren = true)
    val surface = PlayerSurfaceHost.createVideoSurface(activity, callback)
    container.addView(surface)
    val content = PlayerSurfaceHost.attachToContent(activity, container)

    assertSame(content, container.parent)
    assertEquals(0, content.indexOfChild(container))
    assertEquals(ViewGroup.LayoutParams.MATCH_PARENT, container.layoutParams.width)
    assertEquals(ViewGroup.LayoutParams.MATCH_PARENT, container.layoutParams.height)
    assertEquals(Color.BLACK, (container.background as ColorDrawable).color)
    assertTrue(container.clipChildren)
    assertEquals(FrameLayout.LayoutParams.MATCH_PARENT, surface.layoutParams.width)
    assertEquals(FrameLayout.LayoutParams.MATCH_PARENT, surface.layoutParams.height)
  }

  @Test
  fun applyVideoRectPositionsPreviewBoxDeduplicatesAndSnapsBackToFullScreen() {
    val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
    val root = FrameLayout(activity)
    activity.setContentView(root)

    val container = PlayerSurfaceHost.createContainer(activity, clipChildren = true)
    val content = PlayerSurfaceHost.attachToContent(activity, container)
    content.layout(0, 0, 1920, 1080)

    // Preview box in top-left quadrant
    assertTrue(PlayerSurfaceHost.applyVideoRect(container, left = 40, top = 24, right = 680, bottom = 384))
    val previewParams = container.layoutParams as FrameLayout.LayoutParams
    assertEquals(640, previewParams.width)
    assertEquals(360, previewParams.height)
    assertEquals(40, previewParams.leftMargin)
    assertEquals(24, previewParams.topMargin)
    assertEquals(Gravity.TOP or Gravity.START, previewParams.gravity)

    // Identical rect is a no-op (prevents redundant layout churn)
    assertFalse(PlayerSurfaceHost.applyVideoRect(container, left = 40, top = 24, right = 680, bottom = 384))

    // Degenerate zero-area rect is ignored
    assertFalse(PlayerSurfaceHost.applyVideoRect(container, left = 40, top = 24, right = 40, bottom = 384))

    // Full-screen bounds snap back to MATCH_PARENT
    assertTrue(PlayerSurfaceHost.applyVideoRect(container, left = 0, top = 0, right = 1920, bottom = 1080))
    val fullParams = container.layoutParams as FrameLayout.LayoutParams
    assertEquals(ViewGroup.LayoutParams.MATCH_PARENT, fullParams.width)
    assertEquals(ViewGroup.LayoutParams.MATCH_PARENT, fullParams.height)
    assertEquals(0, fullParams.leftMargin)
    assertEquals(0, fullParams.topMargin)
  }
}
