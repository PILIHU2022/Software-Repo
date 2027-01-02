package com.pengstem.baidunetgo.data

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * PackageManager behaviour of [LauncherIcons]: multiple explicitly enabled
 * aliases are collapsed onto the target, an explicitly enabled non-default
 * alias wins over manifest-default Classic, and re-applying the active target
 * is idempotent.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class LauncherIconsApplyTest {

    private val context: Context
        get() = ApplicationProvider.getApplicationContext()

    private fun setState(icon: LauncherIcon, state: Int) {
        context.packageManager.setComponentEnabledSetting(
            ComponentName(context.packageName, icon.alias),
            state,
            PackageManager.DONT_KILL_APP,
        )
    }

    @Test
    fun applyCollapsesMultipleExplicitlyEnabledAliasesToTarget() {
        setState(LauncherIcon.Classic, PackageManager.COMPONENT_ENABLED_STATE_ENABLED)
        setState(LauncherIcon.International, PackageManager.COMPONENT_ENABLED_STATE_ENABLED)

        assertEquals(LauncherIcon.Svip, LauncherIcons.apply(context, LauncherIcon.Svip))

        val pm = context.packageManager
        val pkg = context.packageName
        for (icon in LauncherIcon.entries) {
            val state = pm.getComponentEnabledSetting(ComponentName(pkg, icon.alias))
            if (icon == LauncherIcon.Svip) {
                assertEquals(PackageManager.COMPONENT_ENABLED_STATE_ENABLED, state)
            } else {
                assertNotEquals("only target may be ENABLED (${icon.alias})", PackageManager.COMPONENT_ENABLED_STATE_ENABLED, state)
            }
        }
        // The two aliases that were explicitly enabled are explicitly disabled now.
        assertEquals(
            PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
            pm.getComponentEnabledSetting(ComponentName(pkg, LauncherIcon.Classic.alias)),
        )
        assertEquals(
            PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
            pm.getComponentEnabledSetting(ComponentName(pkg, LauncherIcon.International.alias)),
        )
        assertEquals(LauncherIcon.Svip, LauncherIcons.current(context))
        assertEquals(LauncherIcon.Svip, LauncherIcons.active(context))
    }

    @Test
    fun explicitAliasWinsOverDefaultClassicInCurrentAndActive() {
        setState(LauncherIcon.Classic, PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)
        setState(LauncherIcon.International, PackageManager.COMPONENT_ENABLED_STATE_DISABLED)
        setState(LauncherIcon.Svip, PackageManager.COMPONENT_ENABLED_STATE_ENABLED)

        assertEquals(LauncherIcon.Svip, LauncherIcons.current(context))
        assertEquals(LauncherIcon.Svip, LauncherIcons.active(context))
    }

    @Test
    fun applyToAlreadyEnabledTargetIsIdempotent() {
        setState(LauncherIcon.Classic, PackageManager.COMPONENT_ENABLED_STATE_DISABLED)
        setState(LauncherIcon.Svip, PackageManager.COMPONENT_ENABLED_STATE_ENABLED)

        assertEquals(LauncherIcon.Svip, LauncherIcons.apply(context, LauncherIcon.Svip))
        assertEquals(LauncherIcon.Svip, LauncherIcons.apply(context, LauncherIcon.Svip))

        val pm = context.packageManager
        val pkg = context.packageName
        for (icon in LauncherIcon.entries) {
            val state = pm.getComponentEnabledSetting(ComponentName(pkg, icon.alias))
            val expected = when (icon) {
                LauncherIcon.Svip -> PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                LauncherIcon.Classic -> PackageManager.COMPONENT_ENABLED_STATE_DISABLED
                else -> PackageManager.COMPONENT_ENABLED_STATE_DEFAULT
            }
            assertEquals("state of ${icon.alias}", expected, state)
        }
    }
}
