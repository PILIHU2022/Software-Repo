package com.pengstem.baidunetgo.ui.screens

import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.ui.NetworkUi
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The 「当前网络」row's text, mirroring Flutter's `_networkText`. */
class NetworkUiTextTest {

    @Test
    fun disconnectedShowsNoNetwork() {
        assertEquals("无网络", networkText(NetworkUi()))
        // connected=false wins over the other flags.
        assertEquals(
            "无网络",
            networkText(NetworkUi(wifi = true, metered = true, powerSave = true)),
        )
    }

    @Test
    fun wifiShowsWifiAndPowerSave() {
        assertEquals(
            "Wi-Fi · 省电模式开启",
            networkText(NetworkUi(connected = true, wifi = true, powerSave = true)),
        )
        assertEquals(
            "Wi-Fi · 省电模式关闭",
            networkText(NetworkUi(connected = true, wifi = true, powerSave = false)),
        )
    }

    @Test
    fun meteredShowsCellular() {
        assertEquals(
            "移动流量 · 省电模式关闭",
            networkText(NetworkUi(connected = true, metered = true)),
        )
        assertEquals(
            "移动流量 · 省电模式开启",
            networkText(NetworkUi(connected = true, metered = true, powerSave = true)),
        )
    }

    @Test
    fun otherConnectedNetworkIsOther() {
        assertEquals("其他网络 · 省电模式关闭", networkText(NetworkUi(connected = true)))
    }

    @Test
    fun onCellularNeedsConnectedAndMetered() {
        assertTrue(NetworkUi(connected = true, metered = true).onCellular)
        assertFalse(NetworkUi(connected = true, metered = false).onCellular)
        assertFalse(NetworkUi(connected = false, metered = true).onCellular)
    }

    @Test
    fun autoBlockedReasonPicksTheFlutterWording() {
        assertEquals(
            R.string.backup_auto_blocked_power_save,
            autoBlockedTextRes("power-save"),
        )
        assertEquals(R.string.backup_auto_blocked_mobile, autoBlockedTextRes("mobile"))
    }
}
