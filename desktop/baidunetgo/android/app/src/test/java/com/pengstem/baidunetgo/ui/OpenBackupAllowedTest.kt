package com.pengstem.baidunetgo.ui

import com.pengstem.baidunetgo.data.AppSettings
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The pure launch-backup gate: WiFi preference plus Go's power-save gate. */
class OpenBackupAllowedTest {

    @Test
    fun wifiOnlyBlocksMeteredNetworks() {
        val settings = AppSettings(wifiOnly = true, noBackupOnPowerSave = false)
        val metered = NetworkUi(connected = true, wifi = false, metered = true)
        assertFalse(openBackupAllowed(settings, metered, unmetered = false))
        assertTrue(openBackupAllowed(settings, metered, unmetered = true))
    }

    @Test
    fun powerSaveBlocksWhenTheSwitchIsOn() {
        val settings = AppSettings(wifiOnly = false, noBackupOnPowerSave = true)
        val powerSave = NetworkUi(connected = true, wifi = true, metered = false, powerSave = true)
        assertFalse(openBackupAllowed(settings, powerSave, unmetered = true))
        assertTrue(openBackupAllowed(settings, powerSave.copy(powerSave = false), unmetered = true))
        assertTrue(
            openBackupAllowed(
                settings.copy(noBackupOnPowerSave = false),
                powerSave,
                unmetered = true,
            ),
        )
    }

    @Test
    fun bothGatesMustPass() {
        val settings = AppSettings(wifiOnly = true, noBackupOnPowerSave = true)
        val blocked = NetworkUi(connected = true, wifi = false, metered = true, powerSave = true)
        assertFalse(openBackupAllowed(settings, blocked, unmetered = false))
        assertFalse(openBackupAllowed(settings, blocked, unmetered = true))
        assertTrue(
            openBackupAllowed(
                settings,
                blocked.copy(wifi = true, metered = false, powerSave = false),
                unmetered = true,
            ),
        )
    }
}
