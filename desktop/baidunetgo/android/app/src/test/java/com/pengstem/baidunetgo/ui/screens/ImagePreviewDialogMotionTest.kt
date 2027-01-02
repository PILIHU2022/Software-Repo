package com.pengstem.baidunetgo.ui.screens

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.click
import androidx.compose.ui.test.doubleClick
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import com.pengstem.baidunetgo.data.RemoteFile
import com.pengstem.baidunetgo.ui.theme.BaiduNetGoTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [33], qualifiers = "w411dp-h891dp-xhdpi")
class ImagePreviewDialogMotionTest {

    @get:Rule
    val compose = createComposeRule()

    private val entry = RemoteFile(
        name = "测试照片.jpg",
        isDir = false,
        size = 1024L,
        fsId = 1L,
        md5 = "",
        modified = 1_767_225_600L,
    )

    private val squareBitmap: ImageBitmap by lazy { ImageBitmap(600, 600) }

    private fun showPreview() {
        compose.mainClock.autoAdvance = true
        compose.setContent {
            BaiduNetGoTheme(darkTheme = true, dynamicColor = false) {
                ImagePreviewDialog(
                    entry = entry,
                    url = "http://127.0.0.1:1/preview",
                    onDismiss = {},
                    onDownload = {},
                    bitmapForTesting = squareBitmap,
                )
            }
        }
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(500L)
        compose.waitForIdle()
    }

    private fun settle() {
        compose.mainClock.autoAdvance = true
        compose.mainClock.advanceTimeBy(2_000L)
        compose.waitForIdle()
    }

    @Test
    fun doubleTapAnimatesInsteadOfJumpingAndRestoresOnSecondDoubleTap() {
        showPreview()
        compose.mainClock.autoAdvance = false
        compose.onNodeWithText("100%").assertIsDisplayed()

        val canvas = compose.onNodeWithTag(IMAGE_PREVIEW_CANVAS_TAG)
        val center = canvas.fetchSemanticsNode().boundsInRoot.center
        canvas.performTouchInput { doubleClick(center) }
        compose.mainClock.advanceTimeByFrame()
        compose.waitForIdle()

        // Shortly after the double tap the spring must be strictly mid-flight.
        compose.mainClock.advanceTimeBy(80L)
        compose.waitForIdle()
        val midwayPercent = percentShown()
        assertTrue(
            "double tap should pass through intermediate zooms, got $midwayPercent%",
            midwayPercent in 105..245,
        )

        settle()
        assertEquals(250, percentShown())

        compose.onNodeWithTag(IMAGE_PREVIEW_CANVAS_TAG).performTouchInput {
            doubleClick(center)
        }
        settle()
        compose.onNodeWithText("100%").assertIsDisplayed()
        compose.mainClock.autoAdvance = true
    }

    @Test
    fun zoomCapsuleZoomsResetsAndDisablesAtMinScale() {
        showPreview()
        val zoomIn = compose.onNodeWithContentDescription("放大")
        val zoomOut = compose.onNodeWithContentDescription("缩小")
        zoomOut.assertIsNotEnabled()

        zoomIn.performClick()
        settle()
        val afterZoomIn = percentShown()
        assertTrue("zoom in button should increase scale, got $afterZoomIn", afterZoomIn > 120)

        compose.onNodeWithTag(IMAGE_PREVIEW_ZOOM_PERCENT_TAG).performTouchInput { click() }
        settle()
        compose.onNodeWithText("100%").assertIsDisplayed()
        zoomOut.assertIsNotEnabled()
    }

    @Test
    fun singleTapHidesAndRestoresChromeWithButtons() {
        showPreview()
        compose.onNodeWithContentDescription("放大").assertIsDisplayed()

        val canvas = compose.onNodeWithTag(IMAGE_PREVIEW_CANVAS_TAG)
        val tapPoint = canvas.fetchSemanticsNode().boundsInRoot.center
        canvas.performTouchInput { click(tapPoint) }
        // Single-tap `onTap` fires after the double-tap timeout window.
        compose.mainClock.advanceTimeBy(700L)
        compose.waitForIdle()
        compose.onNodeWithContentDescription("放大").assertDoesNotExist()
        compose.onNodeWithText("100%").assertDoesNotExist()

        canvas.performTouchInput { click(tapPoint) }
        compose.mainClock.advanceTimeBy(700L)
        compose.waitForIdle()
        settle()
        compose.onNodeWithContentDescription("放大").assertIsDisplayed()
        compose.onNodeWithText("100%").assertIsDisplayed()
    }

    @Test
    fun pinchOvershootsAboveFiveTimesAndSpringsBack() {
        showPreview()
        val canvas = compose.onNodeWithTag(IMAGE_PREVIEW_CANVAS_TAG)
        val center = canvas.fetchSemanticsNode().boundsInRoot.center
        canvas.performTouchInput {
            val startA = center - Offset(40f, 0f)
            val startB = center + Offset(40f, 0f)
            down(0, startA)
            down(1, startB)
            advanceEventTime(50L)
            moveTo(0, center - Offset(200f, 0f))
            moveTo(1, center + Offset(200f, 0f))
            advanceEventTime(50L)
            moveTo(0, center - Offset(600f, 0f))
            moveTo(1, center + Offset(600f, 0f))
            advanceEventTime(50L)
        }
        compose.waitForIdle()
        assertTrue(
            "pinch should exceed resting 5× during overshoot, got ${percentShown()}",
            percentShown() > 500,
        )

        compose.onNodeWithTag(IMAGE_PREVIEW_CANVAS_TAG).performTouchInput {
            up(0)
            up(1)
        }
        settle()
        assertEquals(500, percentShown())
        compose.onNodeWithContentDescription("放大").assertIsNotEnabled()
        compose.onNodeWithContentDescription("缩小").assertIsEnabled()
    }

    private fun percentShown(): Int {
        val node = compose.onNodeWithTag(IMAGE_PREVIEW_ZOOM_PERCENT_TAG).fetchSemanticsNode()
        val texts = node.config[SemanticsProperties.Text]
        for (annotated in texts) {
            val match = Regex("""(\d+)%""").find(annotated.text)
            if (match != null) return match.groupValues[1].toInt()
        }
        error("no percentage text on zoom percent node: $texts")
    }
}
