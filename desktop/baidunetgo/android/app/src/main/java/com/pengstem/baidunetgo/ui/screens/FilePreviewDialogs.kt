@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.screens

import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.annotation.DrawableRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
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
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.pengstem.baidunetgo.BaiduNetGoApplication
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.RemoteFile
import com.pengstem.baidunetgo.goapi.BngApi
import com.pengstem.baidunetgo.goapi.PreviewInfo
import com.pengstem.baidunetgo.goapi.PreviewProgress
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.components.ConfirmDialog
import com.pengstem.baidunetgo.ui.components.ExpressiveDialog
import com.pengstem.baidunetgo.ui.components.RowDivider
import com.pengstem.baidunetgo.ui.icons.MageIcons
import com.pengstem.baidunetgo.ui.redactNetdiskAddresses
import com.pengstem.baidunetgo.ui.theme.softProgressIndicatorColor
import com.pengstem.baidunetgo.ui.theme.softProgressTrackColor
import java.io.ByteArrayOutputStream
import java.io.IOException
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

/**
 * The in-app file previews behind 文件's 打开 / 预览 action, mirroring Flutter's
 * `files.dart` `_preview` + `_PreviewDialog`:
 *
 * - image / audio: the Go core's `/api/preview` hands back a loopback stream
 *   address (which carries its own random token), shown by [ImagePreviewDialog]
 *   and played by [AudioPlayerDialog];
 * - PDF: [PdfPreviewDialog] asks `/api/pdf/info` for the page sizes and loads
 *   page PNGs one at a time as they scroll into view;
 * - text: shown in a selectable monospace dialog;
 * - `tooLarge`: a message with a 下载 button;
 * - unknown kinds keep the existing details dialog.
 *
 * `/api/preview` is requested again for every open (its text/PDF work can take
 * a while), so the dialog first shows the progress the Go core reports through
 * `/api/preview/progress`. Nothing here touches the shared app view model for
 * the preview itself: the API comes from the container, exactly like 更多.
 */
@Composable
internal fun FilePreviewHost(
    target: PreviewTarget,
    onDismiss: () -> Unit,
    /** A video (also a `.wmv` the Go core classifies as video) goes to the Media3 player. */
    onPlayVideo: (RemoteFile, String) -> Unit,
    /** Unknown kinds fall back to the existing details dialog. */
    onShowDetails: (RemoteFile) -> Unit,
    /** Starts the existing download queue for the previewed file. */
    onDownload: () -> Unit,
    /** Opens the current picture in a system viewer (the old row-tap behavior). */
    onOpenExternally: (() -> Unit)? = null,
    /** Saves edited text; returns true when the upload finished and the listing refreshed. */
    onSaveText: (suspend (content: String) -> Boolean)? = null,
) {
    val context = LocalContext.current
    val api = remember(context) {
        runCatching {
            (context.applicationContext as? BaiduNetGoApplication)?.container?.bngApi
        }.getOrNull()
    }
    if (api == null) {
        PreviewMessageDialog(
            title = stringResource(R.string.preview_core_unavailable_title),
            message = stringResource(R.string.preview_core_unavailable_hint),
            icon = MageIcons.ExclamationCircle,
            onDismiss = onDismiss,
        )
        return
    }
    PreviewHostContent(
        target = target,
        api = api,
        onDismiss = onDismiss,
        onPlayVideo = onPlayVideo,
        onShowDetails = onShowDetails,
        onDownload = onDownload,
        onOpenExternally = onOpenExternally,
        onSaveText = onSaveText,
    )
}

/** The one file an open action asked to preview. [path] is its full netdisk path. */
internal data class PreviewTarget(val entry: RemoteFile, val path: String)

/** A labelled action for [PreviewMessageDialog]. */
internal data class PreviewAction(val label: String, val onClick: () -> Unit)

/** How often the opening and PDF dialogs poll `/api/preview/progress` while a request runs. */
internal const val PREVIEW_PROGRESS_POLL_MS = 300L

/**
 * Plain loopback HTTP client for the Go stream server and the PDF page renders:
 * every address carries its own token and needs no netdisk cookie or API header.
 * Shared with [AudioPlayerDialog]'s Media3 data source, like the video player's
 * client.
 */
internal val previewMediaClient: OkHttpClient by lazy { BngApi.defaultClient() }

@Composable
private fun PreviewHostContent(
    target: PreviewTarget,
    api: BngApi,
    onDismiss: () -> Unit,
    onPlayVideo: (RemoteFile, String) -> Unit,
    onShowDetails: (RemoteFile) -> Unit,
    onDownload: () -> Unit,
    onOpenExternally: (() -> Unit)?,
    onSaveText: (suspend (String) -> Boolean)?,
) {
    var info by remember(target.path) { mutableStateOf<PreviewInfo?>(null) }
    var failure by remember(target.path) { mutableStateOf<String?>(null) }
    var progress by remember(target.path) { mutableStateOf<PreviewProgress?>(null) }
    var attempt by remember(target.path) { mutableIntStateOf(0) }

    // One open (or retry): ask /api/preview afresh while polling the core's
    // download/parse progress. The poller is a child job so it is always
    // cancelled when the request settles or the dialog goes away.
    LaunchedEffect(target.path, attempt) {
        info = null
        failure = null
        progress = null
        val poller = launch {
            while (true) {
                try {
                    progress = api.previewProgress(target.path)
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    // The core has not recorded this preview yet; ask again next tick.
                }
                delay(PREVIEW_PROGRESS_POLL_MS)
            }
        }
        try {
            val result = api.preview(target.path)
            when {
                // Text above the core's preview limit comes back as kind "text"
                // with tooLarge, so it is checked before the kind.
                result.tooLarge -> info = result
                result.kind == "video" -> {
                    onPlayVideo(target.entry, target.path)
                    onDismiss()
                }
                // Unknown types keep the old details dialog, which also offers 下载.
                result.kind == "other" -> {
                    onShowDetails(target.entry)
                    onDismiss()
                }
                else -> info = result
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = redactNetdiskAddresses(e.message ?: e.javaClass.simpleName)
        } finally {
            poller.cancel()
        }
    }

    val current = info
    val currentFailure = failure
    when {
        current != null -> PreviewContent(
            target = target,
            info = current,
            api = api,
            onDismiss = onDismiss,
            onDownload = onDownload,
            onOpenExternally = onOpenExternally,
            onSaveText = onSaveText,
        )

        currentFailure != null -> PreviewMessageDialog(
            title = stringResource(R.string.preview_load_failed_title),
            message = stringResource(R.string.preview_failed, currentFailure),
            icon = MageIcons.ExclamationCircle,
            onDismiss = onDismiss,
            primary = PreviewAction(
                label = stringResource(R.string.preview_retry),
                onClick = { attempt++ },
            ),
            secondary = PreviewAction(
                label = stringResource(R.string.preview_download),
                onClick = onDownload,
            ),
        )

        else -> PreviewLoadingDialog(
            entryName = target.entry.name,
            progress = progress,
            onCancel = onDismiss,
        )
    }
}

/** Picks the concrete dialog for [info] once `/api/preview` answered. */
@Composable
private fun PreviewContent(
    target: PreviewTarget,
    info: PreviewInfo,
    api: BngApi,
    onDismiss: () -> Unit,
    onDownload: () -> Unit,
    onOpenExternally: (() -> Unit)?,
    onSaveText: (suspend (String) -> Boolean)?,
) {
    when {
        info.tooLarge -> PreviewMessageDialog(
            title = stringResource(R.string.preview_too_large_title),
            message = stringResource(R.string.preview_too_large_hint),
            icon = MageIcons.ExclamationTriangle,
            onDismiss = onDismiss,
            primary = PreviewAction(
                label = stringResource(R.string.preview_download),
                onClick = onDownload,
            ),
        )

        info.isImage && info.url.isNotBlank() -> ImagePreviewDialog(
            entry = target.entry,
            url = info.url,
            onDismiss = onDismiss,
            onDownload = onDownload,
            onOpenExternally = onOpenExternally,
        )

        info.isAudio && info.url.isNotBlank() -> AudioPlayerDialog(
            entry = target.entry,
            url = info.url,
            mime = info.mime,
            onDismiss = onDismiss,
        )

        info.isPdf -> PdfPreviewDialog(
            entry = target.entry,
            path = target.path,
            api = api,
            onDismiss = onDismiss,
            onDownload = onDownload,
        )

        info.isText -> TextPreviewDialog(
            entry = target.entry,
            text = info.text,
            onDismiss = onDismiss,
            onDownload = onDownload,
            editable = info.kind == "text" && !info.tooLarge,
            onSaveText = onSaveText,
        )

        // An image/audio without a stream address (or a kind the core adds
        // later) still offers the download instead of failing silently.
        else -> PreviewMessageDialog(
            title = stringResource(R.string.preview_unsupported_title),
            message = stringResource(R.string.preview_unsupported_hint),
            icon = MageIcons.ExclamationTriangle,
            onDismiss = onDismiss,
            primary = PreviewAction(
                label = stringResource(R.string.preview_download),
                onClick = onDownload,
            ),
        )
    }
}

/** Centered dialog shown while `/api/preview` (text/PDF download) is in flight. */
@Composable
private fun PreviewLoadingDialog(
    entryName: String,
    progress: PreviewProgress?,
    onCancel: () -> Unit,
) {
    val active = progress?.takeIf { it.active }
    val label = when {
        active?.isParsing == true -> stringResource(R.string.preview_parsing)
        active?.isFetching == true -> stringResource(R.string.preview_fetching)
        else -> stringResource(R.string.preview_loading)
    }
    ExpressiveDialog(
        onDismissRequest = onCancel,
        title = {
            Text(
                text = entryName,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        },
        text = {
            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    LoadingIndicator(modifier = Modifier.size(24.dp))
                    Text(text = label, style = MaterialTheme.typography.bodyMedium)
                }
                if (active != null && active.total > 0L) {
                    LinearProgressIndicator(
                        progress = { active.fraction.toFloat() },
                        modifier = Modifier.fillMaxWidth(),
                        color = softProgressIndicatorColor(),
                        trackColor = softProgressTrackColor(),
                    )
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
                    LinearProgressIndicator(
                        modifier = Modifier.fillMaxWidth(),
                        color = softProgressIndicatorColor(),
                        trackColor = softProgressTrackColor(),
                    )
                }
            }
        },
        confirmButton = {},
        dismissButton = {
            TextButton(onClick = onCancel) { Text(stringResource(R.string.action_cancel)) }
        },
    )
}

/**
 * A small message dialog with an optional primary and secondary action — the
 * too-large / unsupported / failed / core-unavailable states all use it so they
 * stay visually identical (the primary action is always 下载 or 重试).
 */
@Composable
internal fun PreviewMessageDialog(
    title: String,
    message: String,
    @DrawableRes icon: Int,
    onDismiss: () -> Unit,
    primary: PreviewAction? = null,
    secondary: PreviewAction? = null,
) {
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        icon = {
            Icon(
                painter = painterResource(icon),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.primary,
                modifier = Modifier.size(32.dp),
            )
        },
        title = { Text(text = title) },
        text = {
            Text(
                text = message,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        },
        confirmButton = {
            Row(
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                secondary?.let { action ->
                    TextButton(onClick = action.onClick) { Text(text = action.label) }
                }
                primary?.let { action ->
                    TextButton(onClick = action.onClick) {
                        Text(
                            text = action.label,
                            color = MaterialTheme.colorScheme.primary,
                        )
                    }
                }
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_close)) }
        },
    )
}

/** Full-screen selectable/editable monospace text viewer. */
@Composable
private fun TextPreviewDialog(
    entry: RemoteFile,
    text: String,
    onDismiss: () -> Unit,
    onDownload: () -> Unit,
    editable: Boolean,
    onSaveText: (suspend (String) -> Boolean)?,
) {
    val emptyLabel = stringResource(R.string.preview_text_empty)
    val scope = rememberCoroutineScope()
    var currentText by rememberSaveable(entry.path, text) { mutableStateOf(text) }
    var draft by rememberSaveable(entry.path, text) { mutableStateOf(text) }
    var editing by rememberSaveable(entry.path) { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    var confirmDiscard by rememberSaveable(entry.path) { mutableStateOf(false) }
    val dirty = editing && draft != currentText
    val body = currentText.ifEmpty { emptyLabel }

    fun requestClose() {
        if (saving) return
        if (dirty) {
            confirmDiscard = true
        } else {
            onDismiss()
        }
    }

    fun save() {
        if (saving || !dirty || onSaveText == null) return
        saving = true
        scope.launch {
            try {
                val ok = onSaveText(draft)
                if (ok) {
                    currentText = draft
                    editing = false
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Keep the draft; the view model already reported the failure.
            } finally {
                saving = false
            }
        }
    }

    Dialog(
        onDismissRequest = {
            if (!saving) {
                if (editing) requestClose() else onDismiss()
            }
        },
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
                        painter = painterResource(MageIcons.File),
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.size(22.dp),
                    )
                    Spacer(Modifier.width(10.dp))
                    Text(
                        text = entry.name,
                        style = MaterialTheme.typography.titleMedium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    if (editing) {
                        TextButton(onClick = { save() }, enabled = dirty && !saving) {
                            Text(
                                stringResource(
                                    if (saving) R.string.preview_text_saving else R.string.preview_text_save,
                                ),
                            )
                        }
                        TextButton(onClick = { requestClose() }, enabled = !saving) {
                            Text(stringResource(R.string.preview_text_cancel))
                        }
                    } else {
                        if (editable && onSaveText != null) {
                            IconButton(
                                onClick = {
                                    draft = currentText
                                    editing = true
                                },
                            ) {
                                Icon(
                                    painter = painterResource(MageIcons.Edit),
                                    contentDescription = stringResource(R.string.preview_text_edit),
                                )
                            }
                        }
                        IconButton(onClick = onDownload) {
                            Icon(
                                painter = painterResource(MageIcons.Save),
                                contentDescription = stringResource(R.string.preview_download),
                            )
                        }
                    }
                    IconButton(
                        onClick = { if (editing) requestClose() else onDismiss() },
                        enabled = !saving,
                    ) {
                        Icon(
                            painter = painterResource(MageIcons.Multiply),
                            contentDescription = stringResource(R.string.action_close),
                        )
                    }
                }
                RowDivider()
                if (editing) {
                    BasicTextField(
                        value = draft,
                        onValueChange = { draft = it },
                        enabled = !saving,
                        textStyle = MaterialTheme.typography.bodyMedium.copy(
                            fontFamily = FontFamily.Monospace,
                            color = MaterialTheme.colorScheme.onSurface,
                        ),
                        cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                        modifier = Modifier
                            .fillMaxSize()
                            .verticalScroll(rememberScrollState())
                            .padding(horizontal = 16.dp, vertical = 12.dp),
                        decorationBox = { inner ->
                            Box(modifier = Modifier.fillMaxWidth()) {
                                if (draft.isEmpty()) {
                                    Text(
                                        text = emptyLabel,
                                        style = MaterialTheme.typography.bodyMedium.copy(
                                            fontFamily = FontFamily.Monospace,
                                        ),
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                }
                                inner()
                            }
                        },
                    )
                } else {
                    SelectionContainer(modifier = Modifier.fillMaxSize()) {
                        Text(
                            text = body,
                            style = MaterialTheme.typography.bodyMedium.copy(
                                fontFamily = FontFamily.Monospace,
                            ),
                            color = MaterialTheme.colorScheme.onSurface,
                            modifier = Modifier
                                .fillMaxSize()
                                .verticalScroll(rememberScrollState())
                                .padding(horizontal = 16.dp, vertical = 12.dp),
                        )
                    }
                }
            }
        }
    }

    // Composed after the full-screen viewer so the discard prompt is the top
    // dialog window instead of being covered by it.
    if (confirmDiscard) {
        ConfirmDialog(
            title = stringResource(R.string.preview_text_discard_title),
            message = stringResource(R.string.preview_text_discard_message),
            confirmLabel = stringResource(R.string.preview_text_discard_confirm),
            onConfirm = {
                confirmDiscard = false
                onDismiss()
            },
            onDismiss = { confirmDiscard = false },
            destructive = true,
            dismissLabel = stringResource(R.string.preview_text_keep_editing),
        )
    }
}

/**
 * Reads a loopback stream address (which already carries its token) into bytes.
 * The call is enqueued rather than executed on a coroutine dispatcher so that
 * closing the preview mid-download cancels the HTTP call instead of leaving it
 * running until the whole picture arrives. When [onProgress] is given, each
 * chunk reports the cumulative bytes and the total size (when known) on the
 * main thread so the picture dialog can show cache progress and download speed.
 */
internal suspend fun fetchPreviewBytes(
    url: String,
    onProgress: ((done: Long, total: Long) -> Unit)? = null,
): ByteArray = suspendCancellableCoroutine { continuation ->
    val request = Request.Builder().url(url).get().build()
    val call = previewMediaClient.newCall(request)
    continuation.invokeOnCancellation { call.cancel() }
    call.enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) {
            if (continuation.isActive) continuation.resumeWithException(e)
        }

        override fun onResponse(call: Call, response: Response) {
            try {
                response.use { result ->
                    if (!result.isSuccessful) {
                        if (continuation.isActive) {
                            continuation.resumeWithException(IOException("HTTP ${result.code}"))
                        }
                        return
                    }
                    val body = result.body
                    val total = body.contentLength().takeIf { it > 0L } ?: 0L
                    val initial = if (total in 1..Int.MAX_VALUE.toLong()) total.toInt() else 16 * 1024
                    val out = ByteArrayOutputStream(initial)
                    val main = Handler(Looper.getMainLooper())
                    if (onProgress != null) {
                        main.post { if (continuation.isActive) onProgress(0L, total) }
                    }
                    result.body.byteStream().use { input ->
                        val buffer = ByteArray(16 * 1024)
                        var done = 0L
                        var lastReport = 0L
                        while (true) {
                            val n = input.read(buffer)
                            if (n < 0) break
                            out.write(buffer, 0, n)
                            done += n
                            val now = SystemClock.elapsedRealtime()
                            if (onProgress != null && (now - lastReport >= 100L || done == total)) {
                                lastReport = now
                                val d = done
                                main.post { if (continuation.isActive) onProgress(d, total) }
                            }
                        }
                    }
                    if (continuation.isActive) continuation.resume(out.toByteArray())
                }
            } catch (e: Throwable) {
                if (continuation.isActive) continuation.resumeWithException(e)
            }
        }
    })
}

/**
 * Decodes [bytes] to an [ImageBitmap], downsampling so the longest side stays
 * under [maxDimension] pixels. Returns null for formats the platform decoder
 * cannot read (SVG, some TIFF/HEIF builds), which the caller reports and offers
 * "用其他应用打开" instead.
 */
internal fun decodePreviewBitmap(bytes: ByteArray, maxDimension: Int): ImageBitmap? = runCatching {
    val limit = maxDimension.coerceAtLeast(1)
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    val longest = maxOf(bounds.outWidth, bounds.outHeight)
    if (longest <= 0) return@runCatching null
    var sample = 1
    while (longest / sample > limit) sample *= 2
    val options = BitmapFactory.Options().apply { inSampleSize = sample }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)?.asImageBitmap()
}.getOrNull()
