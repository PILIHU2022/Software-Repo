package com.pengstem.baidunetgo.ui.screens

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.unit.IntSize
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.sqrt

class ImagePreviewTransformTest {
    @Test
    fun fittedImageSizeLetterboxesPortraitIntoLandscapeViewport() {
        val fitted = fittedImageSize(1000, 2000, IntSize(2000, 1000))
        assertEquals(500f, fitted.width, 0.001f)
        assertEquals(1000f, fitted.height, 0.001f)
        val landscape = fittedImageSize(2000, 1000, IntSize(1000, 1000))
        assertEquals(1000f, landscape.width, 0.001f)
        assertEquals(500f, landscape.height, 0.001f)
    }

    @Test
    fun maxOffsetAccountsForLetterboxBars() {
        // Portrait image fitted into a wide landscape viewport: width 500,
        // height 1000. At 2× its width is 1000 < viewport 2000, so horizontal
        // offset must stay 0 while vertical has 500 px of travel.
        val fitted = Size(500f, 1000f)
        val max = maxPreviewOffset(2f, fitted, IntSize(2000, 1000))
        assertEquals(0f, max.x, 0.001f)
        assertEquals(500f, max.y, 0.001f)
    }

    @Test
    fun pinchZoomKeepsFocalPointStationaryWhenInsideBounds() {
        val viewport = IntSize(1000, 1000)
        val fitted = Size(1000f, 1000f)
        val center = Offset(500f, 500f)
        val pivot = Offset(700f, 400f)
        val start = ImagePreviewTransform(1f, Offset.Zero)
        val next = applyPreviewGesture(start, Offset.Zero, 2f, pivot, viewport, fitted)

        assertEquals(2f, next.scale, 0.001f)
        // Screen position of the pixel originally under `pivot`:
        // center + (pivot - center) * newScale + offset.
        val screenX = center.x + (pivot.x - center.x) * next.scale + next.offset.x
        val screenY = center.y + (pivot.y - center.y) * next.scale + next.offset.y
        assertEquals(pivot.x, screenX, 0.001f)
        assertEquals(pivot.y, screenY, 0.001f)
    }

    @Test
    fun pinchOvershootRubberBandsAndSettlesBackToFiveTimes() {
        val viewport = IntSize(1000, 1000)
        val fitted = Size(1000f, 1000f)
        var state = ImagePreviewTransform()
        repeat(20) {
            state = applyPreviewGesture(
                current = state,
                pan = Offset.Zero,
                zoom = 1.3f,
                centroid = Offset(500f, 500f),
                viewport = viewport,
                fitted = fitted,
            )
        }
        assertTrue(state.scale > IMAGE_PREVIEW_MAX_SCALE)
        assertTrue(state.scale <= IMAGE_PREVIEW_MAX_GESTURE_SCALE)

        val settled = settledPreviewTransform(state, viewport, fitted)
        assertEquals(IMAGE_PREVIEW_MAX_SCALE, settled.scale, 0.0001f)
    }

    @Test
    fun draggingPastEdgeDampsAndSettlesToBounds() {
        val viewport = IntSize(1000, 1000)
        val fitted = Size(1000f, 1000f)
        val zoomed = ImagePreviewTransform(2f, Offset.Zero)
        val dragged = applyPreviewGesture(
            current = zoomed,
            pan = Offset(1200f, 0f),
            zoom = 1f,
            centroid = Offset(500f, 500f),
            viewport = viewport,
            fitted = fitted,
        )
        // Max legal x offset at 2× is (1000*2 - 1000)/2 = 500.
        assertTrue(dragged.offset.x > 500f)
        assertTrue(dragged.offset.x < 1700f)

        val settled = settledPreviewTransform(dragged, viewport, fitted)
        assertEquals(500f, settled.offset.x, 0.001f)
    }

    @Test
    fun doubleTapZoomsAnchoredAtTapAndRestoresFitOnSecondTap() {
        val viewport = IntSize(1000, 1000)
        val fitted = Size(1000f, 1000f)
        val tap = Offset(300f, 420f)
        val zoomed = doubleTapPreviewTarget(ImagePreviewTransform(), tap, viewport, fitted)
        assertEquals(IMAGE_PREVIEW_DOUBLE_TAP_SCALE, zoomed.scale, 0.0001f)

        // Tapped pixel stays under the tap position after zooming (if in bounds).
        val center = Offset(500f, 500f)
        val screenX = center.x + (tap.x - center.x) * zoomed.scale + zoomed.offset.x
        val screenY = center.y + (tap.y - center.y) * zoomed.scale + zoomed.offset.y
        assertEquals(tap.x, screenX, 0.001f)
        assertEquals(tap.y, screenY, 0.001f)

        val restored = doubleTapPreviewTarget(zoomed, tap, viewport, fitted)
        assertEquals(ImagePreviewTransform(), restored)
    }

    @Test
    fun interpolationUsesGeometricScaleAndExactEndpoints() {
        val viewport = IntSize(1000, 1000)
        val from = ImagePreviewTransform(1f, Offset.Zero)
        val to = ImagePreviewTransform(4f, Offset(50f, -30f))
        val pivot = Offset(600f, 500f)

        assertEquals(from, interpolatePreviewTransform(from, to, 0f, pivot, viewport))
        val end = interpolatePreviewTransform(from, to, 1f, pivot, viewport)
        assertEquals(to.scale, end.scale, 0.001f)
        assertEquals(to.offset.x, end.offset.x, 0.001f)
        assertEquals(to.offset.y, end.offset.y, 0.001f)

        val mid = interpolatePreviewTransform(from, to, 0.5f, pivot, viewport)
        assertEquals(sqrt(4f), mid.scale, 0.001f)
    }
}
