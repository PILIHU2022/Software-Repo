@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.screens

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.rememberTransformableState
import androidx.compose.foundation.gestures.transformable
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
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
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
import com.pengstem.baidunetgo.ui.icons.MageIcons
import com.pengstem.baidunetgo.ui.redactNetdiskAddresses
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Longest decoded side; bigger originals are downsampled in [decodePreviewBitmap]. */
private const val IMAGE_PREVIEW_MAX_DIMENSION = 2048

private const val IMAGE_PREVIEW_MAX_SCALE = 5f
private const val IMAGE_PREVIEW_DOUBLE_TAP_SCALE = 2.5f

/**
 * Full-screen picture preview over the Go stream server. The bytes come from
 * [fetchPreviewBytes] (plain loopback HTTP; the address carries its own token)
 * and are decoded off the main thread, so no Coil network configuration is
 * involved. Pinch zooms 1×–5×, double tap toggles 1× / 2.5×.
 *
 * Errors (including formats the platform decoder cannot read, such as SVG or
 * some TIFF/HEIF builds) keep the dialog open with 重试 and, when the caller
 * supplies it, 用其他应用打开 — the old external-viewer path through the
 * view model's cache copy. The same open-external and 下载 actions sit in the
 * top bar at all times.
 */
@Composable
internal fun ImagePreviewDialog(
    entry: RemoteFile,
    url: String,
    onDismiss: () -> Unit,
    onDownload: () -> Unit,
    onOpenExternally: (() -> Unit)? = null,
) {
    val context = LocalContext.current
    var bitmap by remember(url) { mutableStateOf<ImageBitmap?>(null) }
    var failure by remember(url) { mutableStateOf<String?>(null) }
    var attempt by remember(url) { mutableIntStateOf(0) }
    var scale by remember(url) { mutableFloatStateOf(1f) }
    var offset by remember(url) { mutableStateOf(Offset.Zero) }
    var viewport by remember(url) { mutableStateOf(IntSize.Zero) }

    LaunchedEffect(url, attempt) {
        bitmap = null
        failure = null
        try {
            val bytes = fetchPreviewBytes(url)
            val decoded = withContext(Dispatchers.Default) {
                decodePreviewBitmap(bytes, maxDimension = IMAGE_PREVIEW_MAX_DIMENSION)
            }
            if (decoded == null) {
                failure = context.getString(R.string.preview_image_failed)
            } else {
                bitmap = decoded
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = context.getString(
                R.string.preview_failed,
                redactNetdiskAddresses(e.message ?: e.javaClass.simpleName),
            )
        }
    }

    // A newly decoded image always starts fitted at 1×.
    LaunchedEffect(bitmap) {
        scale = 1f
        offset = Offset.Zero
    }

    val transformState = rememberTransformableState { zoomChange, panChange, _ ->
        val nextScale = (scale * zoomChange).coerceIn(1f, IMAGE_PREVIEW_MAX_SCALE)
        scale = nextScale
        if (nextScale <= 1f) {
            offset = Offset.Zero
        } else {
            // Keep the scaled image from being dragged off the viewport; the
            // drawn image is fitted in the same box, so these are the bounds.
            val maxX = viewport.width * (nextScale - 1f) / 2f
            val maxY = viewport.height * (nextScale - 1f) / 2f
            offset = Offset(
                (offset.x + panChange.x).coerceIn(-maxX, maxX),
                (offset.y + panChange.y).coerceIn(-maxY, maxY),
            )
        }
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = false,
        ),
    ) {
        Surface(modifier = Modifier.fillMaxSize(), color = Color.Black) {
            Box(modifier = Modifier.fillMaxSize()) {
                val image = bitmap
                val error = failure
                when {
                    image != null -> {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .onSizeChanged { viewport = it }
                                .pointerInput(url) {
                                    detectTapGestures(
                                        onDoubleTap = {
                                            if (scale > 1.05f) {
                                                scale = 1f
                                                offset = Offset.Zero
                                            } else {
                                                scale = IMAGE_PREVIEW_DOUBLE_TAP_SCALE
                                                offset = Offset.Zero
                                            }
                                        },
                                    )
                                }
                                .transformable(state = transformState)
                                .graphicsLayer {
                                    scaleX = scale
                                    scaleY = scale
                                    translationX = offset.x
                                    translationY = offset.y
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            Image(
                                bitmap = image,
                                contentDescription = entry.name,
                                contentScale = ContentScale.Fit,
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                        Text(
                            text = stringResource(R.string.preview_image_zoom_hint),
                            style = MaterialTheme.typography.labelSmall,
                            color = Color.White.copy(alpha = 0.75f),
                            modifier = Modifier
                                .align(Alignment.BottomCenter)
                                .navigationBarsPadding()
                                .padding(bottom = 16.dp)
                                .background(Color.Black.copy(alpha = 0.45f), CircleShape)
                                .padding(horizontal = 12.dp, vertical = 6.dp),
                        )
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
                        modifier = Modifier.align(Alignment.Center),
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
                    }
                }

                // Top bar overlay: name plus the actions outside the image
                // transform (system open / download / close).
                Row(
                    modifier = Modifier
                        .align(Alignment.TopCenter)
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
