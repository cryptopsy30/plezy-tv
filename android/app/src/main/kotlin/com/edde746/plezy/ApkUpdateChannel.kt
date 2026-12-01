package com.edde746.plezy

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Log
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Native bridge for self-updating sideloaded Plezy TV APKs on Fire TV Stick
 * and Android devices without leaving the app or re-entering Downloader codes.
 */
internal class ApkUpdateChannel(private val activity: Activity) : MethodChannel.MethodCallHandler {

  companion object {
    private const val TAG = "ApkUpdateChannel"
    private const val CHANNEL = "com.plezy/apk_updater"
    private const val APK_MIME_TYPE = "application/vnd.android.package-archive"
  }

  private var channel: MethodChannel? = null

  fun attach(messenger: BinaryMessenger) {
    channel = MethodChannel(messenger, CHANNEL).also {
      it.setMethodCallHandler(this)
    }
  }

  fun dispose() {
    channel?.setMethodCallHandler(null)
    channel = null
  }

  override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
      "getSupportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
      "canRequestPackageInstalls" -> result.success(canRequestPackageInstalls())
      "openUnknownSourcesSettings" -> result.success(openUnknownSourcesSettings())
      "installApk" -> {
        val path = call.argument<String>("path")
        if (path.isNullOrEmpty()) {
          result.error("INVALID_ARGS", "Missing 'path'", null)
          return
        }
        handleInstallApk(path, result)
      }
      else -> result.notImplemented()
    }
  }

  internal fun canRequestPackageInstalls(): Boolean {
    return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
      activity.packageManager.canRequestPackageInstalls()
    } else {
      true
    }
  }

  internal fun openUnknownSourcesSettings(): Boolean {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
    return try {
      val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
        data = Uri.parse("package:${activity.packageName}")
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
      }
      activity.startActivity(intent)
      true
    } catch (t: Throwable) {
      Log.w(TAG, "Failed to open unknown-sources settings", t)
      false
    }
  }

  internal fun fileProviderAuthority(): String = "${activity.packageName}.fileprovider"

  internal fun buildInstallIntent(uri: Uri): Intent = Intent(Intent.ACTION_VIEW).apply {
    setDataAndType(uri, APK_MIME_TYPE)
    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
  }

  private fun handleInstallApk(path: String, result: MethodChannel.Result) {
    val file = File(path)
    if (!file.exists() || !file.isFile) {
      result.error("FILE_NOT_FOUND", "APK file not found", null)
      return
    }
    try {
      val uri = FileProvider.getUriForFile(activity, fileProviderAuthority(), file)
      activity.startActivity(buildInstallIntent(uri))
      result.success(true)
    } catch (t: Throwable) {
      Log.e(TAG, "Failed to launch APK installer", t)
      result.error("INSTALL_FAILED", t.message ?: "Failed to launch APK installer", null)
    }
  }
}
