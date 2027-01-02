package com.pengstem.baidunetgo.data

import android.app.Application
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import androidx.test.core.app.ApplicationProvider
import com.pengstem.baidunetgo.R
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The 启动图标 mapping: every choice carries its own notification glyph and
 * accent colour, the notification large icon uses the choice's launcher art,
 * a fresh install falls back to Classic and switching the alias announces the
 * change so a running backup repaints its notification.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [33])
class LauncherIconTest {

    private val context: Context
        get() = ApplicationProvider.getApplicationContext()

    @Test
    fun everyChoiceMapsToItsOwnResources() {
        val expected = mapOf(
            LauncherIcon.Classic to Triple(
                R.mipmap.ic_launcher_classic,
                R.drawable.ic_stat_icon_classic,
                R.color.ic_stat_color_classic,
            ),
            LauncherIcon.International to Triple(
                R.mipmap.ic_launcher_intl,
                R.drawable.ic_stat_icon_intl,
                R.color.ic_stat_color_intl,
            ),
            LauncherIcon.Svip to Triple(
                R.mipmap.ic_launcher_svip,
                R.drawable.ic_stat_icon_svip,
                R.color.ic_stat_color_svip,
            ),
            LauncherIcon.NewYear to Triple(
                R.mipmap.ic_launcher_op,
                R.drawable.ic_stat_icon_op,
                R.color.ic_stat_color_op,
            ),
            LauncherIcon.Original to Triple(
                R.mipmap.ic_launcher,
                R.drawable.ic_stat_icon_original,
                R.color.ic_launcher_background,
            ),
        )
        assertEquals("every choice is covered", LauncherIcon.entries.toSet(), expected.keys)
        for (icon in LauncherIcon.entries) {
            val (large, status, color) = expected.getValue(icon)
            assertEquals("large icon of $icon", large, icon.largeIconRes)
            assertEquals("status glyph of $icon", status, icon.statusIconRes)
            assertEquals("notification colour of $icon", color, icon.notificationColorRes)
            assertTrue(
                "non-zero resources for $icon",
                listOf(icon.largeIconRes, icon.statusIconRes, icon.notificationColorRes)
                    .all { it != 0 },
            )
        }
        // The shade has to tell the choices apart: each ships its own glyph
        // and its own art, and each has its own colour resource.
        assertEquals(5, LauncherIcon.entries.map { it.statusIconRes }.toSet().size)
        assertEquals(5, LauncherIcon.entries.map { it.largeIconRes }.toSet().size)
        assertEquals(5, LauncherIcon.entries.map { it.notificationColorRes }.toSet().size)
    }

    @Test
    fun freshInstallFallsBackToClassic() {
        // No alias has an explicit component state yet; the manifest enables
        // only .LauncherClassic, so current() and active() must agree on it.
        assertEquals(LauncherIcon.Classic, LauncherIcons.current(context))
        assertEquals(LauncherIcon.Classic, LauncherIcons.active(context))
        assertEquals("com.pengstem.baidunetgo.LauncherClassic", LauncherIcon.Classic.alias)
    }

    @Test
    fun applySwitchesTheAliasAndAnnouncesIt() {
        val pm = context.packageManager
        val pkg = context.packageName

        assertEquals(LauncherIcon.Svip, LauncherIcons.apply(context, LauncherIcon.Svip))
        assertEquals(LauncherIcon.Svip, LauncherIcons.active(context))
        assertEquals(
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
            pm.getComponentEnabledSetting(ComponentName(pkg, LauncherIcon.Svip.alias)),
        )
        assertEquals(
            PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
            pm.getComponentEnabledSetting(ComponentName(pkg, LauncherIcon.Classic.alias)),
        )
        // The running backup service listens for this to repaint its
        // notification with the new icon instead of waiting for the next tick.
        val sent = shadowOf(ApplicationProvider.getApplicationContext<Application>())
            .broadcastIntents
        assertTrue(
            "switching the icon announces $LauncherIcons.ACTION_ICON_CHANGED",
            sent.any { it.action == LauncherIcons.ACTION_ICON_CHANGED && it.getPackage() == pkg },
        )

        // Switching again leaves exactly the new alias enabled.
        assertEquals(
            LauncherIcon.Original,
            LauncherIcons.apply(context, LauncherIcon.Original),
        )
        assertEquals(LauncherIcon.Original, LauncherIcons.active(context))
        assertEquals(
            PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
            pm.getComponentEnabledSetting(ComponentName(pkg, LauncherIcon.Svip.alias)),
        )
    }

    @Test
    fun artRendersEveryChoiceAsARoundedBitmap() {
        for (icon in LauncherIcon.entries) {
            val bitmap = LauncherIconArt.bitmap(context, icon, 96)
            assertNotNull("bitmap for $icon", bitmap)
            assertEquals("width for $icon", 96, bitmap!!.width)
            assertEquals("height for $icon", 96, bitmap.height)
        }
    }
}
