package com.edde746.plezy.multiview

import android.app.Activity
import android.graphics.Color
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Gravity
import android.view.SurfaceView
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.AspectRatioFrameLayout
import com.edde746.plezy.shared.FlutterOverlayHelper
import com.edde746.plezy.shared.PlayerSurfaceHost
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Manages up to 4 keyed [ExoPlayer] + [SurfaceView] panes inside a shared
 * background [FrameLayout] behind Flutter for Phase 4 Live TV Multiview.
 *
 * Each pane owns its own player, listener, and positioned container so a tuner
 * failure or hardware decoder limit on one pane never disrupts other panes.
 */
@OptIn(UnstableApi::class)
class MultiviewPlugin :
  FlutterPlugin,
  ActivityAware,
  MethodChannel.MethodCallHandler,
  EventChannel.StreamHandler {

  companion object {
    private const val TAG = "MultiviewPlugin"
    private const val METHOD_CHANNEL = "com.plezy/multiview_exo"
    private const val EVENT_CHANNEL = "com.plezy/multiview_exo/events"
    private const val MAX_PANES = 4
  }

  private data class PaneRect(val left: Int, val top: Int, val right: Int, val bottom: Int)

  private data class PaneSession(
    val paneId: String,
    val container: FrameLayout,
    val aspectContainer: AspectRatioFrameLayout,
    val surfaceView: SurfaceView,
    val player: ExoPlayer,
    val listener: Player.Listener
  )

  private val mainHandler = Handler(Looper.getMainLooper())
  private var methodChannel: MethodChannel? = null
  private var eventChannel: EventChannel? = null
  private var eventSink: EventChannel.EventSink? = null
  private var activity: Activity? = null

  private var rootContainer: FrameLayout? = null
  private val panes = LinkedHashMap<String, PaneSession>()
  private val pendingRects = LinkedHashMap<String, PaneRect>()

  override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    methodChannel = MethodChannel(binding.binaryMessenger, METHOD_CHANNEL).also {
      it.setMethodCallHandler(this)
    }
    eventChannel = EventChannel(binding.binaryMessenger, EVENT_CHANNEL).also {
      it.setStreamHandler(this)
    }
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    methodChannel?.setMethodCallHandler(null)
    methodChannel = null
    eventChannel?.setStreamHandler(null)
    eventChannel = null
    eventSink = null
    runOnMain { disposeAllPanes() }
  }

  override fun onAttachedToActivity(binding: ActivityPluginBinding) {
    activity = binding.activity
  }

  override fun onDetachedFromActivityForConfigChanges() {
    runOnMain { disposeAllPanes() }
    activity = null
  }

  override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
    activity = binding.activity
  }

  override fun onDetachedFromActivity() {
    runOnMain { disposeAllPanes() }
    activity = null
  }

  override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
    eventSink = events
  }

  override fun onCancel(arguments: Any?) {
    eventSink = null
  }

  override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    if (call.method == "disposeAll") {
      runOnMain {
        disposeAllPanes()
        result.success(null)
      }
      return
    }

    val paneId = call.argument<String>("paneId")
    if (paneId.isNullOrEmpty()) {
      result.error("INVALID_ARGS", "Missing paneId", null)
      return
    }

    when (call.method) {
      "createPane" -> runOnMain { handleCreatePane(paneId, result) }
      "openPane" -> {
        val url = call.argument<String>("url")
        @Suppress("UNCHECKED_CAST")
        val headers = call.argument<Map<String, String>>("headers")
        if (url.isNullOrEmpty()) {
          result.error("INVALID_ARGS", "Missing url", null)
          return
        }
        runOnMain { handleOpenPane(paneId, url, headers, result) }
      }
      "setPaneRect" -> {
        val left = (call.argument<Number>("left"))?.toInt()
        val top = (call.argument<Number>("top"))?.toInt()
        val right = (call.argument<Number>("right"))?.toInt()
        val bottom = (call.argument<Number>("bottom"))?.toInt()
        if (left == null || top == null || right == null || bottom == null) {
          result.error("INVALID_ARGS", "Missing rect bounds", null)
          return
        }
        runOnMain { handleSetPaneRect(paneId, PaneRect(left, top, right, bottom), result) }
      }
      "setPaneVolume" -> {
        val volume = (call.argument<Number>("volume"))?.toFloat() ?: 100f
        val muted = call.argument<Boolean>("muted") ?: false
        runOnMain { handleSetPaneVolume(paneId, volume, muted, result) }
      }
      "disposePane" -> runOnMain {
        disposePane(paneId)
        result.success(null)
      }
      else -> result.notImplemented()
    }
  }

  private fun runOnMain(block: () -> Unit) {
    if (Looper.myLooper() == Looper.getMainLooper()) {
      block()
    } else {
      mainHandler.post(block)
    }
  }

  private fun ensureRootContainer(act: Activity): FrameLayout {
    rootContainer?.let { existing ->
      if (existing.parent != null) return existing
    }
    val container = FrameLayout(act).apply {
      layoutParams = ViewGroup.LayoutParams(
        ViewGroup.LayoutParams.MATCH_PARENT,
        ViewGroup.LayoutParams.MATCH_PARENT
      )
      setBackgroundColor(Color.BLACK)
      clipChildren = true
    }
    PlayerSurfaceHost.attachToContent(act, container)
    rootContainer = container
    return container
  }

  private fun handleCreatePane(paneId: String, result: MethodChannel.Result) {
    val act = activity
    if (act == null || act.isFinishing || act.isDestroyed) {
      result.error("NO_ACTIVITY", "Activity unavailable", null)
      return
    }
    if (panes.containsKey(paneId)) {
      result.success(true)
      return
    }
    if (panes.size >= MAX_PANES) {
      result.error("PANE_LIMIT", "Maximum $MAX_PANES multiview panes reached", null)
      return
    }

    try {
      val root = ensureRootContainer(act)
      val paneContainer = FrameLayout(act).apply {
        layoutParams = FrameLayout.LayoutParams(1, 1, Gravity.TOP or Gravity.START)
        setBackgroundColor(Color.BLACK)
        clipChildren = true
        clipToPadding = true
      }
      // Wrap each pane's SurfaceView in a centered AspectRatioFrameLayout
      // (RESIZE_MODE_FIT) so video always preserves its intrinsic aspect ratio
      // with black letterbox/pillarbox bars across layout and channel changes.
      val aspectContainer = AspectRatioFrameLayout(act).apply {
        layoutParams = FrameLayout.LayoutParams(
          FrameLayout.LayoutParams.MATCH_PARENT,
          FrameLayout.LayoutParams.MATCH_PARENT,
          Gravity.CENTER
        )
        resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
      }
      val surfaceView = SurfaceView(act).apply {
        layoutParams = FrameLayout.LayoutParams(
          FrameLayout.LayoutParams.MATCH_PARENT,
          FrameLayout.LayoutParams.MATCH_PARENT
        )
        setZOrderOnTop(false)
        setZOrderMediaOverlay(false)
        FlutterOverlayHelper.applyCompositionOrder(this, -2)
      }
      aspectContainer.addView(surfaceView)
      paneContainer.addView(aspectContainer)
      root.addView(paneContainer)

      val contentView = act.findViewById<ViewGroup>(android.R.id.content)
      PlayerSurfaceHost.ensureFlutterOverlayOnTop(contentView, root)

      // Conservative per-pane buffer limits keep 2-4 concurrent live streams
      // stable on Firestick / 2GB Android TV hardware without OOM kills.
      val loadControl = DefaultLoadControl.Builder()
        .setBufferDurationsMs(
          /* minBufferMs = */ 2_000,
          /* maxBufferMs = */ 10_000,
          /* bufferForPlaybackMs = */ 1_000,
          /* bufferForPlaybackAfterRebufferMs = */ 2_000
        )
        .build()

      val player = ExoPlayer.Builder(act)
        .setLoadControl(loadControl)
        .build()
      player.setVideoSurfaceView(surfaceView)
      player.volume = 0f // Start muted; focus-follows-audio unmutes focused pane.
      player.playWhenReady = true

      val listener = object : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
          when (playbackState) {
            Player.STATE_READY -> emitEvent(paneId, "playing")
            Player.STATE_BUFFERING -> emitEvent(paneId, "buffering")
          }
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
          if (videoSize.width > 0 && videoSize.height > 0) {
            val videoAspect = (videoSize.width * videoSize.pixelWidthHeightRatio) / videoSize.height
            runOnMain {
              aspectContainer.setAspectRatio(videoAspect)
              aspectContainer.requestLayout()
            }
          }
        }

        override fun onPlayerError(error: PlaybackException) {
          val cause = error.cause
          val detail = when (cause) {
            is HttpDataSource.InvalidResponseCodeException -> "${error.errorCodeName} (HTTP ${cause.responseCode})"
            else -> error.errorCodeName
          }
          Log.w(TAG, "Multiview pane $paneId playback error: $detail", error)
          emitEvent(paneId, "error", detail)
        }
      }
      player.addListener(listener)

      panes[paneId] = PaneSession(paneId, paneContainer, aspectContainer, surfaceView, player, listener)
      pendingRects[paneId]?.let { rect ->
        PlayerSurfaceHost.applyVideoRect(paneContainer, rect.left, rect.top, rect.right, rect.bottom)
        aspectContainer.requestLayout()
      }
      result.success(true)
    } catch (t: Throwable) {
      Log.e(TAG, "Failed to create multiview pane $paneId", t)
      result.error("INIT_FAILED", t.message ?: "Failed to create pane", null)
    }
  }

  private fun handleOpenPane(
    paneId: String,
    url: String,
    headers: Map<String, String>?,
    result: MethodChannel.Result
  ) {
    val pane = panes[paneId]
    if (pane == null) {
      result.error("NOT_INITIALIZED", "Multiview pane $paneId not initialized", null)
      return
    }
    try {
      val httpFactory = DefaultHttpDataSource.Factory()
        .setAllowCrossProtocolRedirects(true)
      if (!headers.isNullOrEmpty()) {
        httpFactory.setDefaultRequestProperties(headers)
      }
      val mediaSourceFactory = DefaultMediaSourceFactory(httpFactory)
      val mediaItem = MediaItem.fromUri(Uri.parse(url))
      pane.player.setMediaSource(mediaSourceFactory.createMediaSource(mediaItem))
      pane.player.prepare()
      pane.player.playWhenReady = true
      result.success(null)
    } catch (t: Throwable) {
      Log.e(TAG, "Failed to open multiview pane $paneId", t)
      emitEvent(paneId, "error", t.message)
      result.error("OPEN_FAILED", t.message ?: "Failed to open pane", null)
    }
  }

  private fun handleSetPaneRect(paneId: String, rect: PaneRect, result: MethodChannel.Result) {
    pendingRects[paneId] = rect
    panes[paneId]?.let { pane ->
      if (PlayerSurfaceHost.applyVideoRect(pane.container, rect.left, rect.top, rect.right, rect.bottom)) {
        pane.aspectContainer.requestLayout()
      }
    }
    result.success(null)
  }

  private fun handleSetPaneVolume(paneId: String, volume: Float, muted: Boolean, result: MethodChannel.Result) {
    panes[paneId]?.let { pane ->
      pane.player.volume = if (muted) 0f else (volume / 100f).coerceIn(0f, 1f)
    }
    result.success(null)
  }

  private fun disposePane(paneId: String) {
    pendingRects.remove(paneId)
    val pane = panes.remove(paneId) ?: return
    try {
      pane.player.removeListener(pane.listener)
      pane.player.stop()
      pane.player.clearVideoSurfaceView(pane.surfaceView)
      pane.player.release()
    } catch (t: Throwable) {
      Log.w(TAG, "Error releasing multiview pane $paneId", t)
    }
    (pane.container.parent as? ViewGroup)?.removeView(pane.container)
    if (panes.isEmpty()) {
      detachRootContainer()
    }
  }

  private fun disposeAllPanes() {
    val ids = panes.keys.toList()
    for (id in ids) {
      disposePane(id)
    }
    pendingRects.clear()
    detachRootContainer()
  }

  private fun detachRootContainer() {
    rootContainer?.let { root ->
      (root.parent as? ViewGroup)?.removeView(root)
    }
    rootContainer = null
  }

  private fun emitEvent(paneId: String, type: String, message: String? = null) {
    runOnMain {
      val payload = HashMap<String, Any>(3).apply {
        put("paneId", paneId)
        put("type", type)
        if (!message.isNullOrEmpty()) put("message", message)
      }
      eventSink?.success(payload)
    }
  }
}
