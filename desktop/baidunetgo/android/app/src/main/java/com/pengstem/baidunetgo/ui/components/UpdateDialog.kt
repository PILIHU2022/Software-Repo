@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.components

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.LinearWavyProgressIndicator
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.ApkInstaller
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.UpdateInfo
import com.pengstem.baidunetgo.ui.theme.softProgressIndicatorColor
import com.pengstem.baidunetgo.ui.theme.softProgressTrackColor
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI
import kotlin.math.roundToInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * 有新版本 dialog: the feed's release notes (scrollable, ellipsized), the
 * running version, and the update actions:
 *
 * - 忽略此版本: persisted, never auto-pops for that release again;
 * - 打开 F-Droid: only when the feed advertises an F-Droid URL;
 * - 去下载: browser download of the APK, falling back to the F-Droid page when
 *   the feed has no APK link;
 * - 下载并安装 (only when the feed carries an APK link): downloads the APK
 *   into cacheDir/updates in a coroutine, then hands it to [ApkInstaller]
 *   (PackageInstaller session → system confirmation; ACTION_VIEW + FileProvider
 *   fallback). Nothing is downloaded or installed until the user taps it.
 *
 * If no Activity can be found in the current context, or the download fails,
 * 下载并安装 degrades to opening the browser like 去下载 — no crash.
 */
@Composable
fun UpdateDialog(
    info: UpdateInfo,
    currentVersionName: String,
    onIgnore: () -> Unit,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    val resources = LocalResources.current
    // 去下载 prefers the direct APK link; a feed without one still offers the
    // F-Droid page.
    val downloadUrl = info.apkUrl.ifBlank { info.fdroidUrl }

    val activity = remember(context) { context.findActivity() }
    val installer = remember(activity) { activity?.let { ApkInstaller(it) } }
    DisposableEffect(installer) {
        onDispose { installer?.dispose() }
    }

    val scope = rememberCoroutineScope()
    var downloading by remember { mutableStateOf(false) }
    // 0..1 while the server reports Content-Length, null otherwise.
    var downloadProgress by remember { mutableStateOf<Float?>(0f) }
    var statusMessage by remember { mutableStateOf<String?>(null) }
    var statusIsError by remember { mutableStateOf(false) }

    val startDownloadAndInstall: () -> Unit = {
        when {
            // No Activity to host PackageInstaller / FileProvider: browser.
            installer == null -> openUrl(context, downloadUrl)

            downloading -> Unit

            !installer.canRequestInstalls() -> {
                statusIsError = true
                statusMessage = resources.getString(R.string.update_need_permission)
                Toast.makeText(context, R.string.update_need_permission, Toast.LENGTH_LONG).show()
                if (!installer.openPermissionSettings()) {
                    statusMessage = resources.getString(R.string.update_permission_settings_unavailable)
                }
            }

            else -> scope.launch {
                downloading = true
                downloadProgress = 0f
                statusMessage = null
                statusIsError = false
                try {
                    val file = downloadUpdateApk(context, info.apkUrl) { fraction ->
                        withContext(Dispatchers.Main.immediate) { downloadProgress = fraction }
                    }
                    if (!installer.canRequestInstalls()) {
                        // Permission revoked while downloading: guide to settings;
                        // the user can tap 下载并安装 again when they come back.
                        statusIsError = true
                        statusMessage = resources.getString(R.string.update_need_permission)
                        Toast.makeText(context, R.string.update_need_permission, Toast.LENGTH_LONG).show()
                        if (!installer.openPermissionSettings()) {
                            statusMessage = resources.getString(R.string.update_permission_settings_unavailable)
                        }
                        return@launch
                    }
                    downloadProgress = null
                    downloading = false
                    if (!installer.install(file.absolutePath)) {
                        // Invalid APK / installer failure: keep the browser fallback.
                        runCatching { file.delete() }
                        statusIsError = true
                        statusMessage = resources.getString(R.string.update_install_failed_browser)
                        openUrl(context, downloadUrl)
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    // Download failed: tell the user and open the browser fallback.
                    statusIsError = true
                    statusMessage = resources.getString(R.string.update_download_failed)
                    Toast.makeText(context, R.string.update_download_failed, Toast.LENGTH_LONG).show()
                    openUrl(context, downloadUrl)
                } finally {
                    downloading = false
                    downloadProgress = null
                }
            }
        }
    }

    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.update_available_title, info.versionName)) },
        text = {
            Column(
                modifier = Modifier
                    .heightIn(max = 320.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (info.notes.isNotBlank()) {
                    Text(
                        text = info.notes,
                        style = MaterialTheme.typography.bodyMedium,
                        maxLines = 8,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Text(
                    text = stringResource(R.string.update_current_version, currentVersionName),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                if (downloading) {
                    val fraction = downloadProgress
                    if (fraction != null) {
                        LinearWavyProgressIndicator(
                            progress = { fraction },
                            modifier = Modifier.fillMaxWidth(),
                            color = softProgressIndicatorColor(),
                            trackColor = softProgressTrackColor(),
                        )
                        Text(
                            text = stringResource(
                                R.string.update_downloading,
                                (fraction * 100f).roundToInt(),
                            ),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.primary,
                        )
                    } else {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            LoadingIndicator(modifier = Modifier.size(16.dp))
                            Text(
                                text = stringResource(R.string.update_downloading_unknown),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
                statusMessage?.let { message ->
                    Text(
                        text = message,
                        style = MaterialTheme.typography.bodySmall,
                        color = if (statusIsError) {
                            MaterialTheme.colorScheme.error
                        } else {
                            MaterialTheme.colorScheme.onSurfaceVariant
                        },
                    )
                }
            }
        },
        confirmButton = {
            Column(
                modifier = Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.End,
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (info.fdroidUrl.isNotBlank() || downloadUrl.isNotBlank()) {
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        if (info.fdroidUrl.isNotBlank()) {
                            TextButton(
                                enabled = !downloading,
                                onClick = { openUrl(context, info.fdroidUrl) },
                            ) {
                                Text(stringResource(R.string.update_open_fdroid))
                            }
                        }
                        if (downloadUrl.isNotBlank()) {
                            FilledTonalButton(
                                enabled = !downloading,
                                onClick = { openUrl(context, downloadUrl) },
                            ) {
                                Text(stringResource(R.string.update_download))
                            }
                        }
                    }
                }
                Row(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    TextButton(
                        enabled = !downloading,
                        onClick = {
                            onIgnore()
                            onDismiss()
                        },
                    ) {
                        Text(stringResource(R.string.update_ignore))
                    }
                    if (info.apkUrl.isNotBlank()) {
                        Button(
                            enabled = !downloading,
                            onClick = startDownloadAndInstall,
                        ) {
                            Text(stringResource(R.string.update_download_and_install))
                        }
                    }
                }
            }
        },
        dismissButton = null,
    )
}

/**
 * Finds the Activity hosting a (possibly theme-wrapped) context. Returns null
 * for application contexts, in which case the dialog falls back to the browser:
 * PackageInstaller/FileProvider and the permission settings page need an
 * Activity (or at least a UI context) to start.
 */
private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}

/**
 * Downloads the update APK into `cacheDir/updates/<safe name>.apk` and returns
 * the file. The download is a single plain HTTPS GET with a generous read
 * timeout (30 min) because release APKs can be tens of MB on slow connections;
 * `Content-Length` drives [onProgress] when the server sends it.
 *
 * Only the cache is touched, and a `.part` file is used until the download is
 * complete so a killed download never leaves a half-written APK in place.
 */
private suspend fun downloadUpdateApk(
    context: Context,
    url: String,
    onProgress: suspend (Float?) -> Unit,
): File = withContext(Dispatchers.IO) {
    val dir = File(context.cacheDir, UPDATE_CACHE_DIR)
    if (!dir.isDirectory && !dir.mkdirs()) {
        throw IOException("无法创建更新缓存目录")
    }
    val target = File(dir, safeApkName(url))
    val partial = File(dir, "${target.name}.part")
    runCatching { partial.delete() }
    // Drop stale leftovers so the cache does not grow forever.
    val cutoff = System.currentTimeMillis() - UPDATE_CACHE_MAX_AGE_MS
    dir.listFiles()?.forEach { file ->
        if (file.isFile && file.name != target.name && file.lastModified() < cutoff) {
            runCatching { file.delete() }
        }
    }

    val connection = (URI(url).toURL().openConnection() as HttpURLConnection).apply {
        connectTimeout = UPDATE_CONNECT_TIMEOUT_MS
        readTimeout = UPDATE_READ_TIMEOUT_MS
        requestMethod = "GET"
        instanceFollowRedirects = true
        setRequestProperty(
            "Accept",
            "application/vnd.android.package-archive, application/octet-stream, */*",
        )
    }
    try {
        val code = connection.responseCode
        if (code !in 200..299) throw IOException("下载失败：HTTP $code")
        val total = connection.contentLengthLong.takeIf { it > 0L }
        connection.inputStream.use { input ->
            partial.outputStream().buffered(UPDATE_COPY_BUFFER_BYTES).use { output ->
                val chunk = ByteArray(UPDATE_COPY_BUFFER_BYTES)
                var copied = 0L
                var lastPercent = -1
                while (true) {
                    currentCoroutineContext().ensureActive()
                    val read = input.read(chunk)
                    if (read < 0) break
                    output.write(chunk, 0, read)
                    copied += read
                    if (total != null) {
                        val percent = ((copied * 100L) / total).toInt().coerceIn(0, 100)
                        if (percent != lastPercent) {
                            lastPercent = percent
                            onProgress(percent / 100f)
                        }
                    } else if (copied == read.toLong()) {
                        onProgress(null)
                    }
                }
            }
        }
        if (partial.length() <= 0L) throw IOException("下载到的更新包为空")
        if (target.exists() && !target.delete()) throw IOException("无法覆盖旧的更新包")
        if (!partial.renameTo(target)) {
            partial.copyTo(target, overwrite = true)
            runCatching { partial.delete() }
        }
        onProgress(1f)
        target
    } catch (e: CancellationException) {
        runCatching { partial.delete() }
        throw e
    } catch (e: Exception) {
        runCatching { partial.delete() }
        throw e
    } finally {
        connection.disconnect()
    }
}

/**
 * Builds the APK file name from the download URL's last path segment. Anything
 * outside `[A-Za-z0-9._-]` becomes `_`, and the result always ends in `.apk`.
 */
private fun safeApkName(url: String): String {
    val raw = runCatching { URI(url).path }.getOrNull()
        ?.substringAfterLast('/')
        ?.takeIf { it.isNotBlank() }
        ?: DEFAULT_UPDATE_APK
    val base = raw
        .replace(Regex("[^A-Za-z0-9._-]"), "_")
        .take(MAX_UPDATE_NAME_CHARS)
        .trim('.', '_')
        .ifBlank { DEFAULT_UPDATE_APK }
    return if (base.endsWith(".apk", ignoreCase = true)) base else "$base.apk"
}

/**
 * Opens an https URL in whatever app handles it. `startActivity` is tried
 * inside a catch: resolving the handler through the package manager first
 * would need `<queries>` declarations and silently fails on API 30+, while a
 * missing handler surfaces here as [ActivityNotFoundException] — shown as a
 * toast, never a crash.
 */
private fun openUrl(context: Context, url: String) {
    if (url.isBlank()) return
    try {
        context.startActivity(
            Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    } catch (e: ActivityNotFoundException) {
        Toast.makeText(context, R.string.update_no_browser, Toast.LENGTH_SHORT).show()
    } catch (e: Exception) {
        // SecurityException et al. — still no crash, same user-visible result.
        Toast.makeText(context, R.string.update_no_browser, Toast.LENGTH_SHORT).show()
    }
}

/** `cacheDir/updates`: UpdateDialog downloads here, ApkInstaller installs from here. */
private const val UPDATE_CACHE_DIR = "updates"

private const val UPDATE_CONNECT_TIMEOUT_MS = 15_000
private const val UPDATE_READ_TIMEOUT_MS = 30 * 60 * 1000
private const val UPDATE_CACHE_MAX_AGE_MS = 24 * 60 * 60 * 1000L
private const val UPDATE_COPY_BUFFER_BYTES = 64 * 1024
private const val MAX_UPDATE_NAME_CHARS = 80
private const val DEFAULT_UPDATE_APK = "baidunetgo-update.apk"
