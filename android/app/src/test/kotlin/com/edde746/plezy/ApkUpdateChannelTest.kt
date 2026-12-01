package com.edde746.plezy

import android.app.Activity
import android.content.Intent
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class ApkUpdateChannelTest {

  @Test
  fun buildInstallIntentTargetsPackageArchiveViaFileProvider() {
    val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
    val updatesDir = File(activity.cacheDir, "updates").apply { mkdirs() }
    val apkFile = File(updatesDir, "plezy-tv-update.apk").apply { writeBytes(byteArrayOf(0x50, 0x4B)) }

    val channel = ApkUpdateChannel(activity)
    val intent = channel.buildInstallIntent(apkFile)

    assertEquals(Intent.ACTION_VIEW, intent.action)
    assertEquals("application/vnd.android.package-archive", intent.type)
    assertEquals("content", intent.data?.scheme)
    assertEquals("${activity.packageName}.fileprovider", intent.data?.authority)
    assertTrue((intent.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION) != 0)
    assertTrue((intent.flags and Intent.FLAG_ACTIVITY_NEW_TASK) != 0)
  }
}
