package com.pengstem.baidunetgo.service

import android.app.Notification
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import androidx.core.content.ContextCompat
import androidx.test.core.app.ApplicationProvider
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.LauncherIcon
import com.pengstem.baidunetgo.data.LauncherIcons
import com.pengstem.baidunetgo.data.RunKind
import com.pengstem.baidunetgo.data.RunSnapshot
import com.pengstem.baidunetgo.data.TransferRecord
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class BackupNotificationsTest {



    private fun selectAlias(icon: LauncherIcon) {
        val pm = context.packageManager
        for (entry in LauncherIcon.entries) {
            pm.setComponentEnabledSetting(
                ComponentName(context, entry.alias),
                if (entry == icon) PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                PackageManager.DONT_KILL_APP,
            )
        }
    }

    private fun allEntryNotifications(icon: LauncherIcon): Map<String, android.app.Notification> {
        val snapshot = RunSnapshot(
            kind = RunKind.Folder,
            label = "DCIM",
            file = "DCIM/a.jpg",
            percent = 0.35f,
            done = 0L,
            total = 0L,
            uploaded = 2,
            skipped = 1,
            failed = 0,
            bytesPerSecond = 1024L,
            stepIndex = 0,
            stepCount = 1,
        )
        val record = TransferRecord(
            id = "1",
            kind = "folder",
            label = "DCIM",
            finishedAt = 1L,
            uploaded = 3,
            skipped = 1,
            failed = 0,
            bytes = 0L,
        )
        return mapOf(
            "progress" to BackupNotifications.progress(context, snapshot),
            "autoProgress" to BackupNotifications.autoProgress(context, snapshot),
            "autoPreparing" to BackupNotifications.autoPreparing(context),
            "result" to BackupNotifications.result(context, RunKind.Folder, record),
            "failed" to BackupNotifications.failed(context, RunKind.Folder, "network error"),
            "paused" to BackupNotifications.paused(context, RunKind.Folder),
        )
    }

    @Test
    fun allSixNotificationEntriesUseSelectedStatusIconColorAndNoLargeIcon() {
        for (icon in LauncherIcon.entries) {
            selectAlias(icon)
            val expectedColor = ContextCompat.getColor(context, icon.notificationColorRes)
            val notifications = allEntryNotifications(icon)
            assertEquals(6, notifications.size)
            for ((entryName, notification) in notifications) {
                assertEquals("$entryName smallIcon for $icon", icon.statusIconRes, notification.smallIcon.resId)
                assertNull("$entryName largeIcon must stay null for $icon", notification.largeIcon)
                assertEquals(
                    "$entryName color for $icon",
                    expectedColor,
                    notification.color,
                )
                val pi = notification.contentIntent
                assertTrue("$entryName contentIntent non-null for $icon", pi != null)
                val intent: Intent = shadowOf(pi).savedIntent
                assertEquals(
                    "$entryName contentIntent alias for $icon",
                    icon.alias,
                    intent.component?.className,
                )
                assertEquals("$entryName contentIntent action", Intent.ACTION_MAIN, intent.action)
                assertTrue(
                    "$entryName contentIntent category",
                    intent.categories?.contains(Intent.CATEGORY_LAUNCHER) == true,
                )
            }
            assertEquals(icon, LauncherIcons.active(context))
        }
    }

    @Test
    fun contentIntentTargetsSelectedLauncherAlias() {
        selectAlias(LauncherIcon.Svip)
        val notification = BackupNotifications.progress(
            context,
            RunSnapshot(
                kind = RunKind.Folder,
                label = "DCIM",
                file = "",
                percent = 0.1f,
                done = 0L,
                total = 0L,
                uploaded = 0,
                skipped = 0,
                failed = 0,
                bytesPerSecond = 0L,
                stepIndex = 0,
                stepCount = 1,
            ),
        )
        val intent: Intent = shadowOf(notification.contentIntent).savedIntent
        assertEquals(context.packageName + ".LauncherSvip", intent.component?.className)
        assertEquals(Intent.ACTION_MAIN, intent.action)
        assertTrue(intent.categories?.contains(Intent.CATEGORY_LAUNCHER) == true)
    }

    @Test
    fun manifestKeepsApplicationIconUnsetSoColorOsCannotHijackSmallIcon() {
        // ColorOS OplusNotificationFixHelper rewrites notification smallIcon to
        // <application android:icon> when applicationInfo.icon != 0.
        assertEquals(0, context.applicationInfo.icon)
        assertEquals(
            0,
            context.packageManager.getApplicationInfo(
                context.packageName,
                PackageManager.MATCH_DISABLED_COMPONENTS,
            ).icon,
        )

        val pm = context.packageManager
        val components = LauncherIcon.entries.map { ComponentName(context, it.alias) } +
            ComponentName(context, "com.pengstem.baidunetgo.MainActivity")
        for (component in components) {
            val info = pm.getActivityInfo(component, PackageManager.MATCH_DISABLED_COMPONENTS)
            assertTrue("entry point $component must declare its own icon", info.icon != 0)
        }
    }

    @Test
    fun clearStaleNotificationsCancelsResultAlwaysAndProgressOnIconChange() {
        val nm = context.getSystemService(android.app.NotificationManager::class.java)
        val shadow = shadowOf(nm)
        nm.notify(BackupNotifications.PROGRESS_NOTIFICATION_ID, BackupNotifications.autoPreparing(context))
        nm.notify(BackupNotifications.RESULT_NOTIFICATION_ID, BackupNotifications.failed(context, RunKind.Folder, "x"))
        assertEquals(2, nm.activeNotifications.size)

        BackupNotifications.clearStaleNotifications(context, includeProgress = false)
        assertNull(nm.activeNotifications.firstOrNull { it.id == BackupNotifications.RESULT_NOTIFICATION_ID })
        assertTrue(nm.activeNotifications.any { it.id == BackupNotifications.PROGRESS_NOTIFICATION_ID })

        BackupNotifications.clearStaleNotifications(context, includeProgress = true)
        assertTrue(nm.activeNotifications.none { it.id in setOf(BackupNotifications.PROGRESS_NOTIFICATION_ID, BackupNotifications.AUTO_NOTIFICATION_ID, BackupNotifications.RESULT_NOTIFICATION_ID) })
    }

    @Test
    fun v31SplashBaseThemeFallsBackToAliasAndChildThemesPinSelectedIcon() {
        assertEquals(
            Configuration.UI_MODE_NIGHT_NO,
            context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK,
        )
        assertV31SplashThemeContract()
    }

    @Test
    @Config(sdk = [33], qualifiers = "night")
    fun nightV31SplashThemeKeepsTheSameBaseFallbackAndChildIcons() {
        assertEquals(
            Configuration.UI_MODE_NIGHT_YES,
            context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK,
        )
        assertV31SplashThemeContract()
    }

    /**
     * Day and night v31 themes share one contract: the base must not pin a
     * splash icon or icon card colour (the PMS-missing fallback takes the
     * current activity-alias's adaptive icon), while every Splash child pins
     * its own icon on a non-transparent card that differs from the inherited
     * windowSplashScreenBackground.
     */
    private fun assertV31SplashThemeContract() {
        val splashAttrs = intArrayOf(
            android.R.attr.windowSplashScreenAnimatedIcon,
            android.R.attr.windowSplashScreenIconBackgroundColor,
            android.R.attr.windowSplashScreenBackground,
            android.R.attr.windowBackground,
        )
        val baseWrapper = android.view.ContextThemeWrapper(context, R.style.Theme_BaiduNetGo)
        val baseWindowBg = baseWrapper.theme.obtainStyledAttributes(splashAttrs).use {
            assertEquals(
                "base Theme.BaiduNetGo must fall back to the activity-alias adaptive icon",
                0,
                it.getResourceId(0, 0),
            )
            assertEquals(
                "base Theme.BaiduNetGo must leave the icon card colour transparent so the " +
                    "fallback keeps the alias icon's own background",
                0,
                it.getColor(1, 0),
            )
            assertEquals(R.color.window_background, it.getResourceId(2, 0))
            it.getResourceId(3, 0)
        }

        val resolvedIcons = mutableSetOf<Int>()
        for (icon in LauncherIcon.entries) {
            val wrapper = android.view.ContextThemeWrapper(context, icon.splashThemeRes)
            wrapper.theme.obtainStyledAttributes(splashAttrs).use { ta ->
                assertEquals(
                    "splash icon of $icon",
                    icon.splashIconRes,
                    ta.getResourceId(0, 0),
                )
                val iconBgColor = ta.getColor(1, 0)
                val windowBgColor = ta.getColor(2, 0)
                assertNotEquals(
                    "$icon iconBackgroundColor must be non-transparent",
                    0,
                    iconBgColor,
                )
                assertNotEquals(
                    "$icon iconBackgroundColor must differ from windowSplashScreenBackground " +
                        "so SplashscreenContentDrawer skips mNoBackgroundScale (1.2)",
                    windowBgColor,
                    iconBgColor,
                )
                assertEquals(
                    "$icon must inherit Theme.BaiduNetGo windowBackground",
                    baseWindowBg,
                    ta.getResourceId(3, 0),
                )
            }
            resolvedIcons.add(icon.splashIconRes)
            assertTrue(
                "splashIconRes should be plain drawable ic_splash_*, not adaptive mipmap",
                context.resources.getResourceEntryName(icon.splashIconRes).startsWith("ic_splash_"),
            )
        }
        assertEquals(5, resolvedIcons.size)
    }

    private val context: Context = ApplicationProvider.getApplicationContext()

    private fun snapshot(
        kind: RunKind = RunKind.Album,
        label: String = "旅行相册",
        file: String = "",
        percent: Float = 0.4f,
    ) = RunSnapshot(
        kind = kind,
        label = label,
        file = file,
        percent = percent,
        done = 0,
        total = 0,
        uploaded = 1,
        skipped = 2,
        failed = 3,
        bytesPerSecond = 0,
        stepIndex = 2,
        stepCount = 3,
    )

    private fun Notification.title(): String =
        extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()

    private fun Notification.text(): String =
        extras.getCharSequence(Notification.EXTRA_TEXT)?.toString().orEmpty()

    private fun Notification.subText(): String =
        extras.getCharSequence(Notification.EXTRA_SUB_TEXT)?.toString().orEmpty()

    @Test
    fun albumProgressShowsTheFileNotTheAlbumName() {
        val n = BackupNotifications.progress(
            context,
            snapshot(file = "DCIM/旅行相册/IMG_0001.jpg"),
        )
        assertEquals("相册备份", n.title())
        assertTrue(n.text().contains("IMG_0001.jpg"))
        assertFalse(n.title().contains("旅行相册"))
        assertFalse(n.text().contains("旅行相册"))
        assertFalse(n.subText().contains("旅行相册"))
        assertEquals("已上传 1 个 · 跳过 2 个 · 失败 3 个", n.subText())
    }

    @Test
    fun albumProgressWithoutFilePreparesInsteadOfTheAlbumName() {
        val n = BackupNotifications.progress(context, snapshot(file = ""))
        assertEquals("相册备份", n.title())
        assertEquals("正在准备…", n.text())
        assertFalse(n.title().contains("旅行相册"))
        assertFalse(n.text().contains("旅行相册"))
    }

    @Test
    fun autoAlbumProgressStaysFixedAsWell() {
        val n = BackupNotifications.autoProgress(context, snapshot(file = ""))
        assertEquals("自动备份", n.title())
        assertEquals("正在准备…", n.text())
        assertFalse(n.title().contains("旅行相册"))
        assertFalse(n.text().contains("旅行相册"))
    }

    @Test
    fun folderProgressKeepsTheFolderSubtitle() {
        val n = BackupNotifications.progress(
            context,
            snapshot(kind = RunKind.Folder, label = "文档", file = ""),
        )
        assertEquals("文件夹备份 · 文档", n.title())
        assertTrue(n.text().contains("文档"))
    }
}
