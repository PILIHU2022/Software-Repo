package com.pengstem.baidunetgo.ui

import com.pengstem.baidunetgo.data.AppSettings
import com.pengstem.baidunetgo.data.LauncherIcon
import com.pengstem.baidunetgo.data.ThemeMode
import org.junit.Assert.assertEquals
import org.junit.Test

/** Pure JVM tests for the launcher_icon merge used by the settings write queue. */
class QueuedSettingsMergeTest {

    @Test
    fun staleSnapshotKeepsTheCurrentLauncherIconAndItsOwnOtherFields() {
        val snapshot = AppSettings(
            theme = ThemeMode.Dark,
            autoFolder = true,
            launcherIcon = LauncherIcon.Classic,
        )
        val current = AppSettings(
            theme = ThemeMode.Light,
            autoFolder = false,
            launcherIcon = LauncherIcon.Svip,
        )

        val saved = queuedSettingsForSave(snapshot, current, booting = false)

        assertEquals(LauncherIcon.Svip, saved.launcherIcon)
        // Only launcher_icon is taken from the current state; the snapshot is
        // still the latest edit for every other setting.
        assertEquals(ThemeMode.Dark, saved.theme)
        assertEquals(true, saved.autoFolder)
    }

    @Test
    fun bootingSnapshotKeepsItsOwnIconUntilTheBootReconcileIsPublished() {
        val snapshot = AppSettings(launcherIcon = LauncherIcon.International)
        val current = AppSettings(launcherIcon = LauncherIcon.Classic)

        assertEquals(
            LauncherIcon.International,
            queuedSettingsForSave(snapshot, current, booting = true).launcherIcon,
        )
        assertEquals(
            LauncherIcon.Classic,
            queuedSettingsForSave(snapshot, current, booting = false).launcherIcon,
        )
    }
}
