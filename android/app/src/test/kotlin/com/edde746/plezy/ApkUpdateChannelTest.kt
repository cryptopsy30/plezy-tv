package com.edde746.plezy

import android.app.Activity
import android.content.Intent
import android.net.Uri
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class ApkUpdateChannelTest {

  @Test
  fun buildInstallIntentTargetsPackageArchiveWithReadGrant() {
    val activity = Robolectric.buildActivity(Activity::class.java).get()
    val channel = ApkUpdateChannel(activity)
    val authority = channel.fileProviderAuthority()
    assertEquals("${activity.packageName}.fileprovider", authority)

    val uri = Uri.parse("content://$authority/cache/updates/plezy-tv-update.apk")
    val intent = channel.buildInstallIntent(uri)

    assertEquals(Intent.ACTION_VIEW, intent.action)
    assertEquals("application/vnd.android.package-archive", intent.type)
    assertEquals(uri, intent.data)
    assertTrue((intent.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION) != 0)
    assertTrue((intent.flags and Intent.FLAG_ACTIVITY_NEW_TASK) != 0)
  }
}
