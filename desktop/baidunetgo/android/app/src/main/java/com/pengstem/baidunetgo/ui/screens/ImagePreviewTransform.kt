package com.pengstem.baidunetgo.ui.screens

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.unit.IntSize
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.min

internal const val IMAGE_PREVIEW_MIN_SCALE = 1f
internal const val IMAGE_PREVIEW_MAX_SCALE = 5f
internal const val IMAGE_PREVIEW_DOUBLE_TAP_SCALE = 2.5f
internal const val IMAGE_PREVIEW_MIN_GESTURE_SCALE = 0.85f
internal const val IMAGE_PREVIEW_MAX_GESTURE_SCALE = 6f

/** Scale plus viewport translation in pixels of the fitted preview image. */
internal data class ImagePreviewTransform(
    val scale: Float = IMAGE_PREVIEW_MIN_SCALE,
    val offset: Offset = Offset.Zero,
)

/** Size of a [ContentScale.Fit]-style fitted image centered in [viewport]. */
internal fun fittedImageSize(bitmapWidth: Int, bitmapHeight: Int, viewport: IntSize): Size {
    if (bitmapWidth <= 0 || bitmapHeight <= 0 || viewport.width <= 0 || viewport.height <= 0) {
        return Size(
            viewport.width.coerceAtLeast(0).toFloat(),
            viewport.height.coerceAtLeast(0).toFloat(),
        )
    }
    val factor = min(
        viewport.width.toFloat() / bitmapWidth.toFloat(),
        viewport.height.toFloat() / bitmapHeight.toFloat(),
    )
    return Size(bitmapWidth * factor, bitmapHeight * factor)
}

/**
 * Largest translation (in px) allowed for a fitted image scaled by [scale]
 * inside [viewport]. Unlike viewport-only bounds, this respects the letterbox
 * bars of portrait/landscape photos so they cannot be dragged into empty space.
 */
internal fun maxPreviewOffset(scale: Float, fitted: Size, viewport: IntSize): Offset {
    val maxX = ((fitted.width * scale - viewport.width) / 2f).coerceAtLeast(0f)
    val maxY = ((fitted.height * scale - viewport.height) / 2f).coerceAtLeast(0f)
    return Offset(maxX, maxY)
}

internal fun coercePreviewOffset(
    offset: Offset,
    scale: Float,
    fitted: Size,
    viewport: IntSize,
): Offset {
    val max = maxPreviewOffset(scale, fitted, viewport)
    return Offset(
        offset.x.coerceIn(-max.x, max.x),
        offset.y.coerceIn(-max.y, max.y),
    )
}

private fun lerpFloat(start: Float, stop: Float, fraction: Float): Float =
    start + (stop - start) * fraction

/** Offset that keeps the viewport point [pivot] over the same image pixel. */
private fun pivotPinnedOffset(
    startScale: Float,
    startOffset: Offset,
    nextScale: Float,
    pivot: Offset,
    viewport: IntSize,
): Offset {
    val s0 = startScale.coerceAtLeast(0.05f)
    val ratio = nextScale / s0
    val dx = pivot.x - viewport.width / 2f
    val dy = pivot.y - viewport.height / 2f
    return Offset(
        startOffset.x * ratio + dx * (1f - ratio),
        startOffset.y * ratio + dy * (1f - ratio),
    )
}

/**
 * Applies one pinch/pan step around [centroid] (viewport-local coordinates).
 * Scale is allowed a little below 1× and above 5× (and out-of-bounds pan is
 * damped by [rubberBand]) so finger gestures feel elastic; call
 * [settledPreviewTransform] when the gesture ends.
 */
internal fun applyPreviewGesture(
    current: ImagePreviewTransform,
    pan: Offset,
    zoom: Float,
    centroid: Offset,
    viewport: IntSize,
    fitted: Size,
    rubberBand: Float = 0.35f,
): ImagePreviewTransform {
    val nextScale = (current.scale * zoom).coerceIn(
        IMAGE_PREVIEW_MIN_GESTURE_SCALE,
        IMAGE_PREVIEW_MAX_GESTURE_SCALE,
    )
    val rawOffset = pivotPinnedOffset(current.scale, current.offset, nextScale, centroid, viewport) + pan
    val bounded = coercePreviewOffset(rawOffset, nextScale, fitted, viewport)
    val offset = Offset(
        bounded.x + (rawOffset.x - bounded.x) * rubberBand,
        bounded.y + (rawOffset.y - bounded.y) * rubberBand,
    )
    return ImagePreviewTransform(nextScale, offset)
}

/** Resting state after fingers lift: scale inside [1×, 5×] and offset inside bounds. */
internal fun settledPreviewTransform(
    current: ImagePreviewTransform,
    viewport: IntSize,
    fitted: Size,
): ImagePreviewTransform {
    val scale = current.scale.coerceIn(IMAGE_PREVIEW_MIN_SCALE, IMAGE_PREVIEW_MAX_SCALE)
    return ImagePreviewTransform(scale, coercePreviewOffset(current.offset, scale, fitted, viewport))
}

/** Zoomed target keeping [focal] (viewport-local coordinates) pinned, inside bounds. */
internal fun previewZoomTarget(
    current: ImagePreviewTransform,
    focal: Offset,
    targetScale: Float,
    viewport: IntSize,
    fitted: Size,
): ImagePreviewTransform {
    if (targetScale <= IMAGE_PREVIEW_MIN_SCALE + 0.001f) {
        return ImagePreviewTransform(IMAGE_PREVIEW_MIN_SCALE, Offset.Zero)
    }
    val rawOffset = pivotPinnedOffset(current.scale, current.offset, targetScale, focal, viewport)
    return ImagePreviewTransform(targetScale, coercePreviewOffset(rawOffset, targetScale, fitted, viewport))
}

/**
 * Double-tap toggle anchored at [tapPosition] (viewport-local coordinates).
 * When zoomed in, returns to 1× fitted; otherwise zooms to [zoomedScale]
 * keeping the tapped spot under the finger and inside the image bounds.
 */
internal fun doubleTapPreviewTarget(
    current: ImagePreviewTransform,
    tapPosition: Offset,
    viewport: IntSize,
    fitted: Size,
    zoomedScale: Float = IMAGE_PREVIEW_DOUBLE_TAP_SCALE,
): ImagePreviewTransform {
    if (current.scale > 1.05f) {
        return ImagePreviewTransform(IMAGE_PREVIEW_MIN_SCALE, Offset.Zero)
    }
    val targetScale = zoomedScale.coerceIn(IMAGE_PREVIEW_MIN_SCALE, IMAGE_PREVIEW_MAX_SCALE)
    return previewZoomTarget(current, tapPosition, targetScale, viewport, fitted)
}

/**
 * Smooth zoom/pan interpolation: scale moves in log space (so 1→5× and 5→1×
 * feel symmetric) while offset blends the pivot-pinned path toward the target
 * offset, hitting both endpoints exactly even when [progress] is outside 0..1
 * (small spring overshoot).
 */
internal fun interpolatePreviewTransform(
    from: ImagePreviewTransform,
    to: ImagePreviewTransform,
    progress: Float,
    pivot: Offset,
    viewport: IntSize,
): ImagePreviewTransform {
    val p = progress.coerceIn(-0.15f, 1.2f)
    val s0 = from.scale.coerceAtLeast(0.05f)
    val s1 = to.scale.coerceAtLeast(0.05f)
    val logScale = exp(ln(s1.toDouble() / s0.toDouble()) * p.toDouble()).toFloat()
    val scale = (s0 * logScale).coerceIn(0.4f, 8f)
    val offset = if (to.scale <= IMAGE_PREVIEW_MIN_SCALE + 0.001f) {
        Offset(
            lerpFloat(from.offset.x, to.offset.x, p),
            lerpFloat(from.offset.y, to.offset.y, p),
        )
    } else {
        val pin = pivotPinnedOffset(s0, from.offset, scale, pivot, viewport)
        Offset(
            lerpFloat(pin.x, to.offset.x, p),
            lerpFloat(pin.y, to.offset.y, p),
        )
    }
    return ImagePreviewTransform(scale, offset)
}
