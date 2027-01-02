@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.screens

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.upstream.BandwidthMeter
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter
import androidx.media3.ui.PlayerView
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.RemoteFile
import com.pengstem.baidunetgo.data.VideoQuality
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.AppViewModel
import com.pengstem.baidunetgo.ui.MediaSpeedTracker
import com.pengstem.baidunetgo.ui.MediaSpeeds
import com.pengstem.baidunetgo.ui.defaultVideoQuality
import com.pengstem.baidunetgo.ui.icons.MageIcons
import com.pengstem.baidunetgo.ui.isHlsStreamUrl
import com.pengstem.baidunetgo.ui.isMp4StreamUrl
import com.pengstem.baidunetgo.ui.lowestVideoQuality
import com.pengstem.baidunetgo.ui.redactNetdiskAddresses
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The stream to try after [current] failed, or null when no lower stream is
 * left. The Go session lists 原画 first and the HLS transcodes best-first
 * (1080/720/480/360), so lower streams follow [current] in [qualities]. Only a
 * transcoded failure auto-downgrades: a failed 原画 goes straight to the failure
 * card. Once every lower transcode is exhausted or already in [failed], 原画 is
 * the last resort.
 */
internal fun nextFallbackQuality(
    qualities: List<VideoQuality>,
    current: VideoQuality?,
    failed: Set<String>,
): VideoQuality? {
    if (current == null || !current.type.startsWith("M3U8")) return null
    val index = qualities.indexOfFirst { it.type == current.type }
    if (index < 0) return null
    // The list is best-first (1080/720/480/360), so lower streams follow the
    // current one; 原画 sits first and is only a last resort below.
    qualities.drop(index + 1)
        .firstOrNull { it.type != current.type && it.type !in failed }
        ?.let { return it }
    return qualities.firstOrNull { !it.type.startsWith("M3U8") && it.type !in failed }
}

/**
 * Full-screen in-app video player: a media3 ExoPlayer over the streams the Go
 * core's video session offers (原画 plus the 1080/720/480/360 transcodes). The
 * top bar keeps the file name, the current quality and a close button;
 * PlayerView supplies the transport controls, and a small overlay owns the
 * "preparing / buffering" state.
 *
 * Switching quality resolves the new stream off the main thread and reloads the
 * player at the same position with the same play/pause state, so the dialog
 * stays open and the viewer does not lose their place.
 *
 * A failed stream that can still be downgraded switches automatically to the
 * next lower quality and tells the user with a toast; only when the chain is
 * exhausted does the failure card appear.
 *
 * The player uses a plain OkHttp client for the Go core's loopback stream
 * server: the stream addresses carry their own random token and need no
 * netdisk cookies. Neither the signed stream address nor its token is ever
 * shown or logged.
 */
/** How often the player samples its buffer position and speed while open. */
private const val SPEED_TICK_MS = 250L

@androidx.annotation.OptIn(UnstableApi::class)
@Composable
fun VideoPlayerDialog(
    entry: RemoteFile,
    path: String,
    vm: AppViewModel,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    // LocalResources is configuration-aware, which LocalContext.getString is not.
    val resources = LocalResources.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val scope = rememberCoroutineScope()

    // Real bandwidth samples feed the download speed. DefaultBandwidthMeter's
    // initial network-type seed has elapsedMs <= 0 and is ignored.
    val bandwidthMeter = remember { DefaultBandwidthMeter.Builder(context).build() }
    var bandwidthBits by remember { mutableLongStateOf(0L) }
    var bandwidthSampledAt by remember { mutableLongStateOf(0L) }
    DisposableEffect(bandwidthMeter) {
        val listener = object : BandwidthMeter.EventListener {
            override fun onBandwidthSample(elapsedMs: Int, bytes: Long, bitrate: Long) {
                if (elapsedMs <= 0) return
                bandwidthBits = bitrate.coerceAtLeast(0L)
                bandwidthSampledAt = SystemClock.elapsedRealtime()
            }
        }
        bandwidthMeter.addEventListener(Handler(Looper.getMainLooper()), listener)
        onDispose { bandwidthMeter.removeEventListener(listener) }
    }

    val exoPlayer = remember {
        val dataSource = OkHttpDataSource.Factory(vm.mediaHttpClient())
            .setDefaultRequestProperties(vm.mediaRequestHeaders())
        ExoPlayer.Builder(context)
            .setBandwidthMeter(bandwidthMeter)
            // The Go session returns both HLS transcodes and the original
            // progressive stream; the default factory picks the source from
            // the MIME type / address instead of assuming HLS only.
            .setMediaSourceFactory(DefaultMediaSourceFactory(dataSource))
            .build()
            .apply { setWakeMode(C.WAKE_MODE_NETWORK) }
    }

    var qualities by remember(path) { mutableStateOf<List<VideoQuality>>(emptyList()) }
    var selected by remember(path) { mutableStateOf<VideoQuality?>(null) }
    var preparing by remember(path) { mutableStateOf(true) }
    var switching by remember(path) { mutableStateOf(false) }
    var buffering by remember(exoPlayer) { mutableStateOf(false) }
    var failure by remember(path) { mutableStateOf<String?>(null) }
    var attempt by remember(path) { mutableIntStateOf(0) }
    var qualityMenu by remember { mutableStateOf(false) }
    // Automatic downgrade bookkeeping: autoFallback marks a stream reached by
    // an automatic switch (only its own failure goes into autoFailed), and
    // autoFailed remembers the automatic targets that failed so the fallback
    // never retries one in a loop.
    var autoFallback by remember(path) { mutableStateOf(false) }
    var autoFailed by remember(path) { mutableStateOf<Set<String>>(emptySet()) }

    val busy = preparing || switching
    val spinner = busy || buffering

    // Buffer / speed snapshot for the top bar and the buffering overlay. The
    // tracker reports cache speed (buffer growth) and download speed (real
    // bandwidth sample) separately, and drops both when stale.
    val speedTracker = remember { MediaSpeedTracker() }
    var speeds by remember { mutableStateOf(MediaSpeeds()) }
    LaunchedEffect(exoPlayer, path, selected?.type, attempt) {
        speedTracker.reset()
        speeds = MediaSpeeds()
        bandwidthBits = 0L
        bandwidthSampledAt = 0L
        while (isActive) {
            val duration = exoPlayer.duration.takeIf { it != C.TIME_UNSET && it > 0L } ?: 0L
            speeds = speedTracker.update(
                bandwidthBitsPerSecond = bandwidthBits,
                bufferedMs = exoPlayer.bufferedPosition.coerceAtLeast(0L),
                positionMs = exoPlayer.currentPosition.coerceAtLeast(0L),
                durationMs = duration,
                fileSizeBytes = entry.size,
                nowMs = SystemClock.elapsedRealtime(),
                sampleAtMs = bandwidthSampledAt,
            )
            delay(SPEED_TICK_MS)
        }
    }

    val cacheSpeedText = if (speeds.cacheBytesPerSecond > 0L) {
        stringResource(R.string.preview_cache_speed, AppFormat.speed(speeds.cacheBytesPerSecond))
    } else {
        null
    }
    val downloadSpeedText = if (speeds.downloadBytesPerSecond > 0L) {
        stringResource(R.string.preview_download_speed, AppFormat.speed(speeds.downloadBytesPerSecond))
    } else {
        null
    }
    val speedParts = listOfNotNull(cacheSpeedText, downloadSpeedText)
    val speedSummary = speedParts.joinToString(" · ")
    val bufferLabel = if (selected == null) {
        stringResource(R.string.files_player_preparing)
    } else {
        val head = if (speeds.bufferedPercent > 0) {
            stringResource(R.string.preview_buffering_percent, speeds.bufferedPercent)
        } else {
            stringResource(R.string.preview_buffering)
        }
        listOf(head, speedSummary).filter { it.isNotEmpty() }.joinToString(" · ")
    }

    /** Resolves [quality] and reloads the player there, keeping the position and play state. */
    suspend fun switchTo(quality: VideoQuality, startPlayback: Boolean) {
        val position = if (startPlayback) 0L else exoPlayer.currentPosition.coerceAtLeast(0L)
        val wasPlaying = if (startPlayback) true else exoPlayer.playWhenReady
        // prepareVideoStream does network work (filemetas + adToken preflight).
        val url = withContext(Dispatchers.IO) { vm.prepareVideoStream(path, quality.type) }
        val stream = MediaItem.Builder().setUri(url).apply {
            when {
                isHlsStreamUrl(url) -> setMimeType(MimeTypes.APPLICATION_M3U8)
                isMp4StreamUrl(url) -> setMimeType(MimeTypes.VIDEO_MP4)
            }
        }.build()
        exoPlayer.setMediaItem(stream)
        exoPlayer.prepare()
        exoPlayer.seekTo(position)
        exoPlayer.playWhenReady = wasPlaying
        selected = quality
        // A failure from the outgoing stream must not outlive a successful switch.
        failure = null
    }

    /**
     * Auto-downgrades after [current] failed: switches to the next lower stream
     * at the same position and tells the user which stream failed and which one
     * is being tried (labels only, never a stream address). Only a stream
     * reached by an earlier automatic switch is remembered in [autoFailed], so a
     * manually picked quality stays retryable. Returns false when no stream is
     * left, so the caller shows the failure card instead.
     */
    fun startAutoFallback(current: VideoQuality): Boolean {
        if (preparing || switching) return false
        // A quality is recorded once its own automatic attempt failed; this also
        // covers the final hop to 原画.
        if (autoFallback) autoFailed = autoFailed + current.type
        val target = nextFallbackQuality(qualities, current, autoFailed) ?: return false
        failure = null
        autoFallback = true
        switching = true
        scope.launch {
            try {
                switchTo(target, startPlayback = false)
                Toast.makeText(
                    context.applicationContext,
                    resources.getString(
                        R.string.files_player_quality_fallback,
                        current.label,
                        target.label,
                    ),
                    Toast.LENGTH_SHORT,
                ).show()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // The fallback stream could not even be opened: count it as
                // failed and fall back to the failure card for this attempt.
                autoFailed = autoFailed + target.type
                autoFallback = false
                failure = resources.getString(
                    R.string.files_player_failed,
                    redactNetdiskAddresses(e.message ?: e.javaClass.simpleName),
                )
            } finally {
                switching = false
            }
        }
        return true
    }

    // One listener for the player's whole life: the overlay's spinner follows
    // buffering, and a playback error auto-downgrades the quality when possible,
    // otherwise becomes a Chinese card with 重试/关闭.
    DisposableEffect(exoPlayer) {
        val listener = object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                buffering = playbackState == Player.STATE_BUFFERING
            }

            override fun onPlayerError(error: PlaybackException) {
                buffering = false
                // A switch is already replacing the failed stream: errors the
                // old stream delivers meanwhile must not start another downgrade.
                if (preparing || switching) return
                val current = selected
                if (current != null && startAutoFallback(current)) return
                // errorCodeName is stable and never carries the stream address.
                failure = resources.getString(R.string.files_player_failed, error.errorCodeName)
            }
        }
        exoPlayer.addListener(listener)
        onDispose {
            exoPlayer.removeListener(listener)
            exoPlayer.release()
        }
    }

    // Leaving the app must not keep a stream playing in the background.
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) exoPlayer.pause()
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    // Opening the dialog: ask which qualities exist and pick the starting one:
    // the lowest stream on cellular when 流量下播放最低画质 is on, otherwise
    // 720P (or the best the account/source offers).
    LaunchedEffect(path, attempt) {
        preparing = true
        switching = false
        failure = null
        autoFallback = false
        autoFailed = emptySet()
        try {
            // 打开视频前重新读一次网络与省电状态（流量下播放最低画质要用）。
            vm.refreshNetworkNow()
            val available = withContext(Dispatchers.IO) { vm.videoQualities(path) }
            qualities = available
            val initial = if (vm.preferLowestVideo()) {
                lowestVideoQuality(available)
            } else {
                defaultVideoQuality(available)
            }
            if (initial == null) {
                failure = resources.getString(R.string.files_player_no_quality)
            } else {
                switchTo(initial, startPlayback = true)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = resources.getString(
                R.string.files_player_failed,
                redactNetdiskAddresses(e.message ?: e.javaClass.simpleName),
            )
        } finally {
            preparing = false
        }
    }

    fun choose(quality: VideoQuality) {
        // A switch resolves a new stream; taps landing meanwhile are ignored.
        if (preparing || switching) return
        switching = true
        failure = null
        autoFallback = false
        autoFailed = emptySet()
        scope.launch {
            try {
                switchTo(quality, startPlayback = false)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                failure = resources.getString(
                    R.string.files_player_failed,
                    redactNetdiskAddresses(e.message ?: e.javaClass.simpleName),
                )
            } finally {
                switching = false
            }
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
                AndroidView(
                    factory = { ctx ->
                        PlayerView(ctx).apply {
                            this.player = exoPlayer
                            useController = true
                            setShowBuffering(PlayerView.SHOW_BUFFERING_NEVER)
                            setBackgroundColor(android.graphics.Color.BLACK)
                        }
                    },
                    update = { view -> view.player = exoPlayer },
                    modifier = Modifier.fillMaxSize(),
                )

                Row(
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .fillMaxWidth()
                        .statusBarsPadding()
                        .background(Color.Black.copy(alpha = 0.55f))
                        .padding(start = 16.dp, end = 4.dp, top = 4.dp, bottom = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = entry.name,
                            style = MaterialTheme.typography.titleMedium,
                            color = Color.White,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (speedSummary.isNotEmpty()) {
                            Text(
                                text = speedSummary,
                                style = MaterialTheme.typography.labelSmall,
                                color = Color.White.copy(alpha = 0.78f),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                    Box {
                        TextButton(
                            onClick = { qualityMenu = true },
                            enabled = qualities.isNotEmpty() && !busy,
                        ) {
                            Text(
                                text = selected?.label
                                    ?: stringResource(R.string.files_player_quality),
                                color = Color.White,
                            )
                            Icon(
                                painter = painterResource(MageIcons.CaretDown),
                                contentDescription = stringResource(R.string.files_player_quality),
                                tint = Color.White,
                            )
                        }
                        DropdownMenu(
                            expanded = qualityMenu,
                            onDismissRequest = { qualityMenu = false },
                        ) {
                            qualities.forEach { quality ->
                                DropdownMenuItem(
                                    text = {
                                        Text(
                                            text = if (quality == selected) {
                                                "${quality.label} ✓"
                                            } else {
                                                quality.label
                                            },
                                        )
                                    },
                                    enabled = !busy && quality != selected,
                                    onClick = {
                                        qualityMenu = false
                                        choose(quality)
                                    },
                                )
                            }
                        }
                    }
                    IconButton(onClick = onDismiss) {
                        Icon(
                            painter = painterResource(MageIcons.Multiply),
                            contentDescription = stringResource(R.string.action_close),
                            tint = Color.White,
                        )
                    }
                }

                if (spinner && failure == null) {
                    Column(
                        modifier = Modifier.align(Alignment.Center),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        LoadingIndicator(
                            modifier = Modifier.size(48.dp),
                            color = Color.White,
                        )
                        Text(
                            text = bufferLabel,
                            style = MaterialTheme.typography.bodyMedium,
                            color = Color.White.copy(alpha = 0.85f),
                            textAlign = TextAlign.Center,
                        )
                    }
                }

                failure?.let { message ->
                    Column(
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
                            text = message,
                            style = MaterialTheme.typography.bodyLarge,
                            color = Color.White,
                            textAlign = TextAlign.Center,
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Button(
                                onClick = { attempt++ },
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = MaterialTheme.colorScheme.primary,
                                ),
                            ) {
                                Text(stringResource(R.string.files_player_retry))
                            }
                            TextButton(onClick = onDismiss) {
                                Text(
                                    text = stringResource(R.string.action_close),
                                    color = Color.White,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}
