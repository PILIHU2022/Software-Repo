package com.pengstem.baidunetgo.data

import org.junit.Assert.assertEquals
import org.junit.Test

/** Pure JVM tests for [planBootLauncherIcon]'s four decision branches. */
class LauncherIconReconcileTest {

    @Test
    fun failedReadNeverTouchesPackageManagerAndUsesCurrentAlias() {
        assertEquals(
            BootIconPlan(
                targetForPm = null,
                effectiveForUi = LauncherIcon.Svip,
                shouldPersist = false,
            ),
            planBootLauncherIcon(
                readSucceeded = false,
                hasExplicitKey = false,
                explicitIcon = null,
                currentAliasIcon = LauncherIcon.Svip,
            ),
        )
        // Even with a Classic fallback value inside settings, no apply happens.
        assertEquals(
            BootIconPlan(
                targetForPm = null,
                effectiveForUi = LauncherIcon.International,
                shouldPersist = false,
            ),
            planBootLauncherIcon(
                readSucceeded = false,
                hasExplicitKey = true,
                explicitIcon = LauncherIcon.Classic,
                currentAliasIcon = LauncherIcon.International,
            ),
        )
        assertEquals(
            LauncherIcon.Classic,
            planBootLauncherIcon(
                readSucceeded = false,
                hasExplicitKey = false,
                explicitIcon = null,
                currentAliasIcon = null,
            ).effectiveForUi,
        )
    }

    @Test
    fun validExplicitKeyAppliesExplicitIcon() {
        assertEquals(
            BootIconPlan(
                targetForPm = LauncherIcon.Svip,
                effectiveForUi = LauncherIcon.Svip,
                shouldPersist = true,
            ),
            planBootLauncherIcon(
                readSucceeded = true,
                hasExplicitKey = true,
                explicitIcon = LauncherIcon.Svip,
                currentAliasIcon = LauncherIcon.Classic,
            ),
        )
        // Same explicit icon already enabled: still re-assert PM (reinstalls can
        // leave stray aliases), but nothing new to persist.
        assertEquals(
            BootIconPlan(
                targetForPm = LauncherIcon.NewYear,
                effectiveForUi = LauncherIcon.NewYear,
                shouldPersist = false,
            ),
            planBootLauncherIcon(
                readSucceeded = true,
                hasExplicitKey = true,
                explicitIcon = LauncherIcon.NewYear,
                currentAliasIcon = LauncherIcon.NewYear,
            ),
        )
    }

    @Test
    fun missingKeyKeepsCurrentAliasAndPersistsIt() {
        assertEquals(
            BootIconPlan(
                targetForPm = null,
                effectiveForUi = LauncherIcon.International,
                shouldPersist = true,
            ),
            planBootLauncherIcon(
                readSucceeded = true,
                hasExplicitKey = false,
                explicitIcon = null,
                currentAliasIcon = LauncherIcon.International,
            ),
        )
        // current() null (e.g. PM query failed): fall back to Classic for UI,
        // and do not write an unverified guess.
        assertEquals(
            BootIconPlan(
                targetForPm = null,
                effectiveForUi = LauncherIcon.Classic,
                shouldPersist = false,
            ),
            planBootLauncherIcon(
                readSucceeded = true,
                hasExplicitKey = false,
                explicitIcon = null,
                currentAliasIcon = null,
            ),
        )
    }

    @Test
    fun invalidExplicitValueDoesNotTouchPmOrPersist() {
        assertEquals(
            BootIconPlan(
                targetForPm = null,
                effectiveForUi = LauncherIcon.Original,
                shouldPersist = false,
            ),
            planBootLauncherIcon(
                readSucceeded = true,
                hasExplicitKey = true,
                explicitIcon = null,
                currentAliasIcon = LauncherIcon.Original,
            ),
        )
        assertEquals(
            BootIconPlan(
                targetForPm = null,
                effectiveForUi = LauncherIcon.Classic,
                shouldPersist = false,
            ),
            planBootLauncherIcon(
                readSucceeded = true,
                hasExplicitKey = true,
                explicitIcon = null,
                currentAliasIcon = null,
            ),
        )
    }

    @Test
    fun launcherIconOrNullRecognisesAliasesAndRejectsUnknown() {
        assertEquals(LauncherIcon.International, SettingsMapper.launcherIconOrNull("intl"))
        assertEquals(LauncherIcon.NewYear, SettingsMapper.launcherIconOrNull("new_year"))
        assertEquals(LauncherIcon.NewYear, SettingsMapper.launcherIconOrNull("NEWYEAR"))
        assertEquals(LauncherIcon.Svip, SettingsMapper.launcherIconOrNull(" SVIP "))
        assertEquals(LauncherIcon.Classic, SettingsMapper.launcherIconOrNull("classic"))
        assertEquals(LauncherIcon.Original, SettingsMapper.launcherIconOrNull("original"))
        assertEquals(null, SettingsMapper.launcherIconOrNull("weird"))
        assertEquals(null, SettingsMapper.launcherIconOrNull(null))
    }
}
