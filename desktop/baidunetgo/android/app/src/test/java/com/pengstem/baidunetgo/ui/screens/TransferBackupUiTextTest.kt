package com.pengstem.baidunetgo.ui.screens

import androidx.compose.ui.test.junit4.createComposeRule
import com.pengstem.baidunetgo.goapi.BackupFileProgress
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [33])
class TransferBackupUiTextTest {
    @get:Rule
    val composeTestRule = createComposeRule()

    @Test
    fun phaseElapsedUsesSecondsBelowOneMinute() {
        composeTestRule.setContent {
            assertEquals("上传中", phaseElapsedText("上传中", 1))
            assertEquals("上传中 · 已 2 秒", phaseElapsedText("上传中", 2))
            assertEquals("上传中 · 已 59 秒", phaseElapsedText("上传中", 59))
        }
    }

    @Test
    fun phaseElapsedSwitchesToMinutesAndHours() {
        composeTestRule.setContent {
            assertEquals("上传中 · 已 1 分钟", phaseElapsedText("上传中", 60))
            assertEquals("上传中 · 已 1 分钟", phaseElapsedText("上传中", 119))
            assertEquals("上传中 · 已 2 分钟", phaseElapsedText("上传中", 120))
            assertEquals("上传中 · 已 59 分钟", phaseElapsedText("上传中", 3599))
            assertEquals("上传中 · 已 1 小时", phaseElapsedText("上传中", 3600))
            assertEquals("上传中 · 已 2 小时", phaseElapsedText("上传中", 7325))
        }
    }

    @Test
    fun busyCountsSeparateUploadingHashingAndPausedFromFinishedRows() {
        val files = listOf(
            BackupFileProgress(state = "uploading"),
            BackupFileProgress(state = ""),
            BackupFileProgress(state = "hashing"),
            BackupFileProgress(state = "paused"),
            BackupFileProgress(state = "skipped"),
            BackupFileProgress(state = "failed"),
            BackupFileProgress(state = "canceled"),
        )
        assertEquals(
            BackupBusyCounts(uploading = 2, hashing = 1, paused = 1),
            backupFileBusyCounts(files),
        )
    }
}
