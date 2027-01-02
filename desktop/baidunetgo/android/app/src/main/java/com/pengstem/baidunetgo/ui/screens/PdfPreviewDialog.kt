@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.screens

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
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
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.RemoteFile
import com.pengstem.baidunetgo.goapi.BngApi
import com.pengstem.baidunetgo.goapi.PdfDoc
import com.pengstem.baidunetgo.goapi.PreviewProgress
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.components.RowDivider
import com.pengstem.baidunetgo.ui.icons.MageIcons
import com.pengstem.baidunetgo.ui.redactNetdiskAddresses
import com.pengstem.baidunetgo.ui.theme.softProgressIndicatorColor
import com.pengstem.baidunetgo.ui.theme.softProgressTrackColor
import kotlin.math.roundToInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Longest decoded side of one rendered page; the Go core already renders it at [renderWidth]. */
private const val PDF_PAGE_MAX_DIMENSION = 3000
private const val PDF_RENDER_MIN_WIDTH = 800
private const val PDF_RENDER_MAX_WIDTH = 1600

/** Ratio used when a page's size is missing from `/api/pdf/info`: an upright A4 sheet. */
private const val PDF_A4_ASPECT = 1f / 1.414f

/**
 * In-app PDF reader, mirroring Flutter's `pdf_viewer.dart`: `/api/pdf/info`
 * downloads and parses the document through the Go core (PDFium/wazero) and
 * returns each page's size; the LazyColumn then asks for page PNGs via
 * `/api/pdf/page` only as they scroll into view, so a long document never
 * renders every page up front. The top bar shows the current page, a page
 * that fails to render has its own 重试, and the document failure/empty states
 * offer 重试 + 下载.
 *
 * While the document is being fetched/parsed (the first `/api/pdf/info` can
 * take up to two minutes), `/api/preview/progress` is polled for the phase,
 * bytes and speed shown in the loading view.
 */
@Composable
internal fun PdfPreviewDialog(
    entry: RemoteFile,
    path: String,
    api: BngApi,
    onDismiss: () -> Unit,
    onDownload: () -> Unit,
) {
    val configuration = LocalConfiguration.current
    val density = LocalDensity.current
    // Render at the screen's pixel width (with a sensible floor/ceiling) so the
    // page stays sharp on phones without asking the core for huge PNGs.
    val renderWidth = remember(configuration.screenWidthDp, density) {
        (configuration.screenWidthDp * density.density).roundToInt()
            .coerceIn(PDF_RENDER_MIN_WIDTH, PDF_RENDER_MAX_WIDTH)
    }

    var doc by remember(path) { mutableStateOf<PdfDoc?>(null) }
    var loading by remember(path) { mutableStateOf(true) }
    var failure by remember(path) { mutableStateOf<String?>(null) }
    var progress by remember(path) { mutableStateOf<PreviewProgress?>(null) }
    var attempt by remember(path) { mutableIntStateOf(0) }

    // One attempt at /api/pdf/info (which starts the download + parse) with a
    // child job polling /api/preview/progress until it settles.
    LaunchedEffect(path, attempt) {
        loading = true
        failure = null
        doc = null
        progress = null
        val poller = launch {
            while (true) {
                try {
                    progress = api.previewProgress(path)
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    // The core has not recorded this preview yet; ask again next tick.
                }
                delay(PREVIEW_PROGRESS_POLL_MS)
            }
        }
        try {
            doc = api.pdfInfo(path)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = redactNetdiskAddresses(e.message ?: e.javaClass.simpleName)
        } finally {
            poller.cancel()
            loading = false
        }
    }

    val listState = rememberLazyListState()
    val document = doc
    val errorMessage = failure
    val pageCount = document?.count ?: 0
    // The page whose top edge is nearest the viewport top; updates while scrolling.
    val currentPage by remember(document) {
        derivedStateOf {
            val count = document?.count ?: 0
            if (count <= 0) 0 else (listState.firstVisibleItemIndex + 1).coerceIn(1, count)
        }
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = false,
        ),
    ) {
        Surface(modifier = Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.surface) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .statusBarsPadding()
                    .navigationBarsPadding(),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 16.dp, end = 4.dp, top = 4.dp, bottom = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(
                        painter = painterResource(MageIcons.FileText),
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.size(22.dp),
                    )
                    Spacer(Modifier.width(10.dp))
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = entry.name,
                            style = MaterialTheme.typography.titleMedium,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (document != null && pageCount > 0) {
                            Text(
                                text = stringResource(
                                    R.string.preview_pdf_page_indicator,
                                    currentPage.coerceAtLeast(1),
                                    pageCount,
                                ),
                                style = MaterialTheme.typography.labelMedium,
                                color = MaterialTheme.colorScheme.primary,
                            )
                        }
                    }
                    IconButton(onClick = onDownload) {
                        Icon(
                            painter = painterResource(MageIcons.Save),
                            contentDescription = stringResource(R.string.preview_download),
                        )
                    }
                    IconButton(onClick = onDismiss) {
                        Icon(
                            painter = painterResource(MageIcons.Multiply),
                            contentDescription = stringResource(R.string.action_close),
                        )
                    }
                }
                RowDivider()
                Box(modifier = Modifier.fillMaxSize()) {
                    when {
                        loading -> PdfLoading(progress = progress)
                        errorMessage != null -> PdfFailure(
                            message = errorMessage,
                            onRetry = { attempt++ },
                            onDownload = onDownload,
                        )
                        document == null || pageCount <= 0 -> PdfEmpty()
                        else -> LazyColumn(
                            state = listState,
                            modifier = Modifier.fillMaxSize(),
                            contentPadding = PaddingValues(horizontal = 12.dp, vertical = 12.dp),
                            verticalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            items(
                                count = pageCount,
                                key = { index -> index },
                            ) { index ->
                                PdfPageItem(
                                    api = api,
                                    path = path,
                                    index = index,
                                    renderWidth = renderWidth,
                                    aspect = pageAspect(document, index),
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

/** The loading view: the current phase, a determinate bar when the total is known, or a spinner. */
@Composable
private fun PdfLoading(progress: PreviewProgress?) {
    val active = progress?.takeIf { it.active }
    val label = when {
        active?.isParsing == true -> stringResource(R.string.preview_parsing)
        active?.isFetching == true -> stringResource(R.string.preview_fetching)
        else -> stringResource(R.string.preview_pdf_loading)
    }
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        if (active != null && active.total > 0L) {
            Text(
                text = label,
                style = MaterialTheme.typography.titleSmall,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(12.dp))
            LinearProgressIndicator(
                progress = { active.fraction.toFloat() },
                modifier = Modifier.fillMaxWidth(0.8f),
                color = softProgressIndicatorColor(),
                trackColor = softProgressTrackColor(),
            )
            Spacer(Modifier.height(8.dp))
            Text(
                text = stringResource(
                    R.string.preview_progress_detail,
                    AppFormat.bytes(active.done),
                    AppFormat.bytes(active.total),
                    AppFormat.speed(active.speed.toLong()),
                ),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        } else {
            LoadingIndicator(modifier = Modifier.size(48.dp))
            Spacer(Modifier.height(12.dp))
            Text(
                text = label,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

/** `/api/pdf/info` failed: explain, then allow a retry or a normal download. */
@Composable
private fun PdfFailure(
    message: String,
    onRetry: () -> Unit,
    onDownload: () -> Unit,
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(28.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Icon(
            painter = painterResource(MageIcons.FileText),
            contentDescription = null,
            tint = MaterialTheme.colorScheme.error,
            modifier = Modifier.size(42.dp),
        )
        Spacer(Modifier.height(12.dp))
        Text(
            text = stringResource(R.string.preview_pdf_failed_title),
            style = MaterialTheme.typography.titleMedium,
        )
        Spacer(Modifier.height(6.dp))
        Text(
            text = stringResource(R.string.preview_failed, message),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(16.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Button(onClick = onRetry) { Text(stringResource(R.string.preview_retry)) }
            TextButton(onClick = onDownload) { Text(stringResource(R.string.preview_download)) }
        }
    }
}

/** The document parsed but holds no pages. */
@Composable
private fun PdfEmpty() {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(28.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Icon(
            painter = painterResource(MageIcons.FileText),
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.size(42.dp),
        )
        Spacer(Modifier.height(12.dp))
        Text(
            text = stringResource(R.string.preview_pdf_empty),
            style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

/**
 * One page of the document. Its height is reserved from the page aspect so
 * scrolling does not jump while the PNG loads; a failure stays on this page
 * with a local 重试 (only this page is fetched again).
 */
@Composable
private fun PdfPageItem(
    api: BngApi,
    path: String,
    index: Int,
    renderWidth: Int,
    aspect: Float,
) {
    var attempt by remember(path, index, renderWidth) { mutableIntStateOf(0) }
    var bitmap by remember(path, index, renderWidth) { mutableStateOf<ImageBitmap?>(null) }
    var failure by remember(path, index, renderWidth) { mutableStateOf(false) }

    LaunchedEffect(path, index, renderWidth, attempt) {
        bitmap = null
        failure = false
        try {
            // BngApi handles the loopback call + token on its own IO dispatcher;
            // only the PNG decode needs a worker here.
            val bytes = api.pdfPage(path, index, renderWidth)
            val decoded = withContext(Dispatchers.Default) {
                decodePreviewBitmap(bytes, maxDimension = PDF_PAGE_MAX_DIMENSION)
            }
            if (decoded == null) failure = true else bitmap = decoded
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = true
        }
    }

    val image = bitmap
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .aspectRatio(aspect)
            .background(
                color = MaterialTheme.colorScheme.surfaceContainerLow,
                shape = MaterialTheme.shapes.medium,
            ),
        contentAlignment = Alignment.Center,
    ) {
        when {
            image != null -> Image(
                bitmap = image,
                contentDescription = stringResource(R.string.preview_pdf_page_desc, index + 1),
                contentScale = ContentScale.Fit,
                modifier = Modifier.fillMaxSize(),
            )

            failure -> Column(
                modifier = Modifier.padding(12.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center,
            ) {
                Text(
                    text = stringResource(R.string.preview_pdf_page_failed, index + 1),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.error,
                    textAlign = TextAlign.Center,
                )
                Spacer(Modifier.height(8.dp))
                TextButton(onClick = { attempt++ }) {
                    Text(stringResource(R.string.preview_retry))
                }
            }

            else -> Column(
                modifier = Modifier.padding(12.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center,
            ) {
                LoadingIndicator(modifier = Modifier.size(32.dp))
                Spacer(Modifier.height(8.dp))
                Text(
                    text = stringResource(R.string.preview_pdf_page_loading, index + 1),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

/** Page aspect ratio from `/api/pdf/info`, falling back to A4 when it is missing. */
private fun pageAspect(doc: PdfDoc?, index: Int): Float {
    val aspect = doc?.pages?.getOrNull(index)?.aspect ?: 0.0
    return if (aspect > 0.0) aspect.toFloat() else PDF_A4_ASPECT
}
