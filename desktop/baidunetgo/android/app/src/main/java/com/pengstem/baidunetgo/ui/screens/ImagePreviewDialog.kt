@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.screens

import android.os.SystemClock
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutLinearInEasing
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculateCentroidSize
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import android.provider.Settings
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.RemoteFile
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.ByteRateTracker
import com.pengstem.baidunetgo.ui.icons.MageIcons
import com.pengstem.baidunetgo.ui.redactNetdiskAddresses
import com.pengstem.baidunetgo.ui.theme.softProgressIndicatorColor
import com.pengstem.baidunetgo.ui.theme.softProgressTrackColor
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.abs
import kotlin.math.roundToInt

/** Longest decoded side; bigger originals are downsampled in [decodePreviewBitmap]. */
private const val IMAGE_PREVIEW_MAX_DIMENSION = 2048

internal const val IMAGE_PREVIEW_CANVAS_TAG = "image_preview_canvas"
internal const val IMAGE_PREVIEW_ZOOM_PERCENT_TAG = "image_preview_zoom_percent"

/**
 * Full-screen picture preview over the Go stream server. The bytes come from
 * [fetchPreviewBytes] (plain loopback HTTP; the address carries its own token)
 * and are decoded off the main thread, so no Coil network configuration is
 * involved.
 *
 * Motion & gestures (all animations respect the system animator duration
 * scale through Compose's MotionDurationScale):
 * - Pinch zooms 1×–5× around the fingers' centroid with rubber-band overshoot
 *   and a spring settle back into bounds when fingers lift.
 * - Double tap smoothly zooms to 2.5× anchored at the tapped point (or back to
 *   1×), keeping the tapped image feature in place.
 * - Single tap fades and slides the top and bottom bars in/out.
 * - The bottom capsule offers zoom out / live percentage reset / zoom in.
 *
 * Errors (including formats the platform decoder cannot read, such as SVG or
 * some TIFF/HEIF builds) keep the dialog open with 重试 and, when the caller
 * supplies it, 用其他应用打开 — the old external-viewer path through the
 * view model's cache copy. The same open-external and 下载 actions sit in the
 * top bar while the bars are visible.
 */
@Composable
internal fun ImagePreviewDialog(
    entry: RemoteFile,
    url: String,
    onDismiss: () -> Unit,
    onDownload: () -> Unit,
    onOpenExternally: (() -> Unit)? = null,
    bitmapForTesting: ImageBitmap? = null,
) {
    val resources = LocalResources.current
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val motionDurationScale = remember(context) {
        Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f)
    }
    var bitmap by remember(url) { mutableStateOf<ImageBitmap?>(bitmapForTesting) }
    var failure by remember(url) { mutableStateOf<String?>(null) }
    var attempt by remember(url) { mutableIntStateOf(0) }
    var transform by remember(url) { mutableStateOf(ImagePreviewTransform()) }
    var viewport by remember(url) { mutableStateOf(IntSize.Zero) }
    var chromeVisible by remember(url) { mutableStateOf(true) }
    var fetched by remember(url) { mutableLongStateOf(0L) }
    var totalBytes by remember(url) { mutableLongStateOf(entry.size.coerceAtLeast(0L)) }
    var downloadSpeed by remember(url) { mutableLongStateOf(0L) }
    val rateTracker = remember(url) { ByteRateTracker() }
    var zoomAnimationJob by remember(url) { mutableStateOf<Job?>(null) }
    val contentAlpha = remember(url) { Animatable(0f) }

    LaunchedEffect(url, attempt) {
        if (bitmapForTesting != null) {
            bitmap = bitmapForTesting
            failure = null
            return@LaunchedEffect
        }
        bitmap = null
        failure = null
        fetched = 0L
        totalBytes = entry.size.coerceAtLeast(0L)
        downloadSpeed = 0L
        rateTracker.reset()
        try {
            val bytes = fetchPreviewBytes(url, onProgress = { done, total ->
                fetched = done
                if (total > 0L) totalBytes = total
                downloadSpeed = rateTracker.update(done, SystemClock.elapsedRealtime())
            })
            val decoded = withContext(Dispatchers.Default) {
                decodePreviewBitmap(bytes, maxDimension = IMAGE_PREVIEW_MAX_DIMENSION)
            }
            if (decoded == null) {
                failure = resources.getString(R.string.preview_image_failed)
            } else {
                bitmap = decoded
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = resources.getString(
                R.string.preview_failed,
                redactNetdiskAddresses(e.message ?: e.javaClass.simpleName),
            )
        }
    }

    // While the picture is still loading, tick the rate tracker so a stalled
    // download drops its old speed after the tracker's staleness window.
    val loading = bitmap == null && failure == null
    LaunchedEffect(url, attempt, loading) {
        if (!loading) return@LaunchedEffect
        while (true) {
            downloadSpeed = rateTracker.update(fetched, SystemClock.elapsedRealtime())
            delay(500L)
        }
    }

    // Fade the viewer surface in on open; `tween` scales with the system
    // animator duration scale via MotionDurationScale, and duration 0 snaps.
    LaunchedEffect(contentAlpha, motionDurationScale) {
        contentAlpha.animateTo(
            targetValue = 1f,
            animationSpec = tween(
                durationMillis = if (motionDurationScale <= 0f) 0 else 220,
                easing = LinearOutSlowInEasing,
            ),
        )
    }

    val image = bitmap
    val fitted = fittedImageSize(image?.width ?: 0, image?.height ?: 0, viewport)
    val viewportCenter = Offset(viewport.width / 2f, viewport.height / 2f)
    val latestViewport by rememberUpdatedState(viewport)
    val latestFitted by rememberUpdatedState(fitted)

    fun cancelZoomAnimation() {
        zoomAnimationJob?.cancel()
        zoomAnimationJob = null
    }

    /**
     * Animate from the current visual transform to [target] on a single shared
     * spring progress so scale and offset never drift apart mid-flight.
     */
    fun animateTransformTo(target: ImagePreviewTransform, pivot: Offset, stiffness: Float) {
        val from = transform
        if (
            abs(from.scale - target.scale) < 0.001f &&
            (from.offset - target.offset).getDistance() < 0.5f
        ) {
            transform = target
            return
        }
        cancelZoomAnimation()
        if (motionDurationScale <= 0f) {
            transform = target
            return
        }
        zoomAnimationJob = scope.launch {
            Animatable(0f).animateTo(
                targetValue = 1f,
                animationSpec = spring(
                    dampingRatio = Spring.DampingRatioNoBouncy,
                    stiffness = stiffness,
                ),
            ) {
                transform = interpolatePreviewTransform(from, target, value, pivot, viewport)
            }
            transform = target
        }
    }

    fun stepZoom(factor: Float) {
        val targetScale = (transform.scale * factor).coerceIn(IMAGE_PREVIEW_MIN_SCALE, IMAGE_PREVIEW_MAX_SCALE)
        val target = previewZoomTarget(transform, viewportCenter, targetScale, viewport, fitted)
        animateTransformTo(target, viewportCenter, Spring.StiffnessMedium)
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = false,
        ),
    ) {
        Surface(
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer { alpha = contentAlpha.value },
            color = Color.Black,
        ) {
            Box(modifier = Modifier.fillMaxSize()) {
                val error = failure
                when {
                    image != null -> {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .testTag(IMAGE_PREVIEW_CANVAS_TAG)
                                .onSizeChanged { size ->
                                    viewport = size
                                    transform = settledPreviewTransform(
                                        transform,
                                        size,
                                        fittedImageSize(image.width, image.height, size),
                                    )
                                }
                                .pointerInput(url) {
                                    detectTapGestures(
                                        onTap = {
                                            chromeVisible = !chromeVisible
                                        },
                                        onDoubleTap = { tapPosition ->
                                            val target = doubleTapPreviewTarget(
                                                current = transform,
                                                tapPosition = tapPosition,
                                                viewport = latestViewport,
                                                fitted = latestFitted,
                                            )
                                            animateTransformTo(
                                                target = target,
                                                pivot = tapPosition,
                                                stiffness = Spring.StiffnessMediumLow,
                                            )
                                        },
                                    )
                                }
                                .pointerInput(url) {
                                    detectPreviewTransformGestures(
                                        onTransform = { pan, zoom, centroid ->
                                            cancelZoomAnimation()
                                            transform = applyPreviewGesture(
                                                current = transform,
                                                pan = pan,
                                                zoom = zoom,
                                                centroid = centroid,
                                                viewport = latestViewport,
                                                fitted = latestFitted,
                                            )
                                        },
                                        onTransformEnd = {
                                            val currentViewport = latestViewport
                                            animateTransformTo(
                                                target = settledPreviewTransform(transform, currentViewport, latestFitted),
                                                pivot = Offset(currentViewport.width / 2f, currentViewport.height / 2f),
                                                stiffness = Spring.StiffnessMediumLow,
                                            )
                                        },
                                    )
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            Image(
                                bitmap = image,
                                contentDescription = entry.name,
                                contentScale = ContentScale.Fit,
                                modifier = Modifier
                                    .fillMaxSize()
                                    .graphicsLayer {
                                        scaleX = transform.scale
                                        scaleY = transform.scale
                                        translationX = transform.offset.x
                                        translationY = transform.offset.y
                                    },
                            )
                        }

                        AnimatedVisibility(
                            visible = chromeVisible,
                            enter = fadeIn(tween(200, easing = LinearOutSlowInEasing)) +
                                slideInVertically(tween(220, easing = LinearOutSlowInEasing)) { it },
                            exit = fadeOut(tween(140, easing = FastOutLinearInEasing)) +
                                slideOutVertically(tween(160, easing = FastOutLinearInEasing)) { it },
                            modifier = Modifier.align(Alignment.BottomCenter),
                        ) {
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                                modifier = Modifier
                                    .navigationBarsPadding()
                                    .padding(bottom = 16.dp),
                            ) {
                                Text(
                                    text = stringResource(R.string.preview_image_zoom_hint),
                                    style = MaterialTheme.typography.labelSmall,
                                    color = Color.White.copy(alpha = 0.78f),
                                    modifier = Modifier
                                        .background(Color.Black.copy(alpha = 0.45f), CircleShape)
                                        .padding(horizontal = 12.dp, vertical = 6.dp),
                                )
                                Surface(
                                    shape = CircleShape,
                                    color = Color(0xCC1F1F1F),
                                    tonalElevation = 6.dp,
                                ) {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
                                    ) {
                                        IconButton(
                                            onClick = { stepZoom(0.8f) },
                                            enabled = transform.scale > IMAGE_PREVIEW_MIN_SCALE + 0.01f,
                                        ) {
                                            Icon(
                                                painter = painterResource(MageIcons.ZoomOut),
                                                contentDescription = stringResource(R.string.preview_image_zoom_out),
                                                tint = Color.White.copy(
                                                    alpha = if (transform.scale > IMAGE_PREVIEW_MIN_SCALE + 0.01f) 1f else 0.38f,
                                                ),
                                            )
                                        }
                                        TextButton(
                                            onClick = {
                                                animateTransformTo(
                                                    ImagePreviewTransform(),
                                                    viewportCenter,
                                                    Spring.StiffnessMedium,
                                                )
                                            },
                                            modifier = Modifier
                                                .width(72.dp)
                                                .testTag(IMAGE_PREVIEW_ZOOM_PERCENT_TAG),
                                        ) {
                                            Text(
                                                text = "${(transform.scale * 100).roundToInt()}%",
                                                color = Color.White,
                                                style = MaterialTheme.typography.labelLarge,
                                            )
                                        }
                                        IconButton(
                                            onClick = { stepZoom(1.25f) },
                                            enabled = transform.scale < IMAGE_PREVIEW_MAX_SCALE - 0.01f,
                                        ) {
                                            Icon(
                                                painter = painterResource(MageIcons.Plus),
                                                contentDescription = stringResource(R.string.preview_image_zoom_in),
                                                tint = Color.White.copy(
                                                    alpha = if (transform.scale < IMAGE_PREVIEW_MAX_SCALE - 0.01f) 1f else 0.38f,
                                                ),
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }

                    error != null -> Column(
                        modifier = Modifier
                            .align(Alignment.Center)
                            .padding(28.dp)
                            .background(
                                color = Color(0xFF241A1A),
                                shape = RoundedCornerShape(28.dp),
                            )
                            .padding(horizontal = 24.dp, vertical = 22.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(14.dp),
                    ) {
                        Icon(
                            painter = painterResource(MageIcons.ExclamationCircle),
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.error,
                            modifier = Modifier.size(36.dp),
                        )
                        Text(
                            text = error,
                            style = MaterialTheme.typography.bodyLarge,
                            color = Color.White,
                            textAlign = TextAlign.Center,
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Button(onClick = { attempt++ }) {
                                Text(stringResource(R.string.preview_retry))
                            }
                            if (onOpenExternally != null) {
                                TextButton(onClick = onOpenExternally) {
                                    Text(
                                        text = stringResource(R.string.preview_image_open_external),
                                        color = Color.White,
                                    )
                                }
                            }
                        }
                    }

                    else -> Column(
                        modifier = Modifier
                            .align(Alignment.Center)
                            .padding(horizontal = 32.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        LoadingIndicator(
                            modifier = Modifier.size(48.dp),
                            color = Color.White,
                        )
                        Text(
                            text = stringResource(R.string.preview_image_loading),
                            style = MaterialTheme.typography.bodyMedium,
                            color = Color.White.copy(alpha = 0.85f),
                        )
                        val fraction = if (totalBytes > 0L) {
                            (fetched.toFloat() / totalBytes.toFloat()).coerceIn(0f, 1f)
                        } else {
                            0f
                        }
                        if (totalBytes > 0L) {
                            LinearProgressIndicator(
                                progress = { fraction },
                                modifier = Modifier.fillMaxWidth(),
                                color = softProgressIndicatorColor(),
                                trackColor = softProgressTrackColor(),
                            )
                        } else {
                            LinearProgressIndicator(
                                modifier = Modifier.fillMaxWidth(),
                                color = softProgressIndicatorColor(),
                                trackColor = softProgressTrackColor(),
                            )
                        }
                        val detail = when {
                            fetched > 0L && totalBytes > 0L && downloadSpeed > 0L -> stringResource(
                                R.string.preview_image_progress,
                                AppFormat.bytes(fetched),
                                AppFormat.bytes(totalBytes),
                                AppFormat.speed(downloadSpeed),
                            )
                            fetched > 0L && totalBytes > 0L -> stringResource(
                                R.string.preview_image_progress_no_speed,
                                AppFormat.bytes(fetched),
                                AppFormat.bytes(totalBytes),
                            )
                            fetched > 0L && downloadSpeed > 0L -> stringResource(
                                R.string.preview_image_progress_unknown_total,
                                AppFormat.bytes(fetched),
                                AppFormat.speed(downloadSpeed),
                            )
                            fetched > 0L -> stringResource(
                                R.string.preview_image_progress_cached,
                                AppFormat.bytes(fetched),
                            )
                            else -> null
                        }
                        if (detail != null) {
                            Text(
                                text = detail,
                                style = MaterialTheme.typography.labelSmall,
                                color = Color.White.copy(alpha = 0.78f),
                            )
                        }
                    }
                }

                AnimatedVisibility(
                    visible = chromeVisible,
                    enter = fadeIn(tween(200, easing = LinearOutSlowInEasing)) +
                        slideInVertically(tween(220, easing = LinearOutSlowInEasing)) { -it },
                    exit = fadeOut(tween(140, easing = FastOutLinearInEasing)) +
                        slideOutVertically(tween(160, easing = FastOutLinearInEasing)) { -it },
                    modifier = Modifier.align(Alignment.TopCenter),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .statusBarsPadding()
                            .background(Color.Black.copy(alpha = 0.55f))
                            .padding(start = 16.dp, end = 4.dp, top = 4.dp, bottom = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = entry.name,
                            style = MaterialTheme.typography.titleMedium,
                            color = Color.White,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        if (onOpenExternally != null) {
                            IconButton(onClick = onOpenExternally) {
                                Icon(
                                    painter = painterResource(MageIcons.ExternalLink),
                                    contentDescription = stringResource(R.string.preview_image_open_external),
                                    tint = Color.White,
                                )
                            }
                        }
                        IconButton(onClick = onDownload) {
                            Icon(
                                painter = painterResource(MageIcons.Save),
                                contentDescription = stringResource(R.string.preview_download),
                                tint = Color.White,
                            )
                        }
                        IconButton(onClick = onDismiss) {
                            Icon(
                                painter = painterResource(MageIcons.Multiply),
                                contentDescription = stringResource(R.string.action_close),
                                tint = Color.White,
                            )
                        }
                    }
                }
            }
        }
    }
}

/**
 * Two-finger pinch and post-zoom drag tracking: waits for touch slop so taps and
 * double taps pass through untouched, then streams pan/zoom/centroid events and
 * calls [onTransformEnd] once all fingers lift.
 */
private suspend fun PointerInputScope.detectPreviewTransformGestures(
    onTransform: (pan: Offset, zoom: Float, centroid: Offset) -> Unit,
    onTransformEnd: () -> Unit,
) {
    val touchSlop = viewConfiguration.touchSlop
    awaitEachGesture {
        awaitFirstDown(requireUnconsumed = false)
        var pastTouchSlop = false
        var transformed = false
        var active = true
        while (active) {
            val event = awaitPointerEvent()
            val changes = event.changes
            if (event.changes.none { it.pressed }) {
                active = false
            } else {
                val zoomChange = event.calculateZoom()
                val panChange = event.calculatePan()
                val centroidSize = event.calculateCentroidSize(useCurrent = false)
                val zoomMotion = abs(1f - zoomChange) * centroidSize
                val panMotion = panChange.getDistance()
                if (pastTouchSlop || zoomMotion + panMotion > touchSlop) {
                    pastTouchSlop = true
                    transformed = true
                    onTransform(panChange, zoomChange, event.calculateCentroid(useCurrent = true))
                    changes.forEach { change ->
                        if (change.positionChanged()) change.consume()
                    }
                }
            }
        }
        if (transformed) onTransformEnd()
    }
}
