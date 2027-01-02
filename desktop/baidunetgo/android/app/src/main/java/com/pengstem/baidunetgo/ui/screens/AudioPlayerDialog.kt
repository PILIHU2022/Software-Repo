@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.screens

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.upstream.BandwidthMeter
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.RemoteFile
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.MediaSpeedTracker
import com.pengstem.baidunetgo.ui.MediaSpeeds
import com.pengstem.baidunetgo.ui.components.ExpressiveDialog
import com.pengstem.baidunetgo.ui.icons.MageIcons
import java.util.Locale
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive

/** How often the dialog samples the player's position / duration while visible. */
private const val AUDIO_PROGRESS_TICK_MS = 250L

/**
 * In-app audio playback over the Go stream server, mirroring Flutter's audio
 * mode in `video_player_page.dart`: one Media3 ExoPlayer, the stream address
 * from `/api/preview` (which carries its own token) and the MIME that came with
 * it so ExoPlayer picks the right extractor. Title, play/pause, a seek bar with
 * position / duration, loading and error/retry states are all here.
 *
 * The player belongs to the dialog (contrary to Flutter's app-level audio
 * controller): leaving the dialog releases the player, so nothing keeps
 * playing in the background. Playback pauses when the app goes to the
 * background, like the video dialog; a retry reuses the same player with the
 * same address.
 */
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
internal fun AudioPlayerDialog(
    entry: RemoteFile,
    url: String,
    mime: String,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    // LocalResources is configuration-aware, which LocalContext.getString is not.
    val resources = LocalResources.current
    val lifecycleOwner = LocalLifecycleOwner.current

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

    val exoPlayer = remember(url, mime) {
        val dataSource = OkHttpDataSource.Factory(previewMediaClient)
        ExoPlayer.Builder(context)
            .setAudioAttributes(AudioAttributes.DEFAULT, true)
            .setBandwidthMeter(bandwidthMeter)
            .setMediaSourceFactory(DefaultMediaSourceFactory(dataSource))
            .build()
            .apply { setWakeMode(C.WAKE_MODE_NETWORK) }
    }

    var prepared by remember(url) { mutableStateOf(false) }
    var buffering by remember(url) { mutableStateOf(true) }
    var playing by remember(url) { mutableStateOf(false) }
    var failure by remember(url) { mutableStateOf<String?>(null) }
    var duration by remember(url) { mutableLongStateOf(0L) }
    var position by remember(url) { mutableLongStateOf(0L) }
    var scrubbing by remember(url) { mutableStateOf(false) }
    var scrub by remember(url) { mutableFloatStateOf(0f) }
    var attempt by remember(url) { mutableIntStateOf(0) }

    // Buffer / speed snapshot: cache speed (buffer growth) and download speed
    // (real bandwidth sample), both dropped when stale.
    val speedTracker = remember { MediaSpeedTracker() }
    var speeds by remember { mutableStateOf(MediaSpeeds()) }
    LaunchedEffect(exoPlayer, url, mime, attempt) {
        speedTracker.reset()
        speeds = MediaSpeeds()
        bandwidthBits = 0L
        bandwidthSampledAt = 0L
        while (isActive) {
            val d = exoPlayer.duration.takeIf { it != C.TIME_UNSET && it > 0L } ?: 0L
            speeds = speedTracker.update(
                bandwidthBitsPerSecond = bandwidthBits,
                bufferedMs = exoPlayer.bufferedPosition.coerceAtLeast(0L),
                positionMs = exoPlayer.currentPosition.coerceAtLeast(0L),
                durationMs = d,
                fileSizeBytes = entry.size,
                nowMs = SystemClock.elapsedRealtime(),
                sampleAtMs = bandwidthSampledAt,
            )
            delay(AUDIO_PROGRESS_TICK_MS)
        }
    }

    // One listener for the player's whole life; releasing on dispose stops the
    // stream and drops the loopback connection.
    DisposableEffect(exoPlayer) {
        val listener = object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                playing = isPlaying
            }

            override fun onPlaybackStateChanged(playbackState: Int) {
                buffering = playbackState == Player.STATE_BUFFERING
                // `prepared` only turns on once the stream is ready; a later
                // rebuffer keeps the seek bar on screen and shows 正在缓冲 instead.
                if (playbackState == Player.STATE_READY || playbackState == Player.STATE_ENDED) {
                    prepared = true
                }
            }

            override fun onPlayerError(error: PlaybackException) {
                buffering = false
                playing = false
                // errorCodeName is stable and never carries the stream address.
                failure = resources.getString(R.string.preview_audio_failed, error.errorCodeName)
            }
        }
        exoPlayer.addListener(listener)
        onDispose {
            exoPlayer.removeListener(listener)
            exoPlayer.release()
        }
    }

    // Leaving the app must not keep the audio playing in the background.
    DisposableEffect(lifecycleOwner, exoPlayer) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) exoPlayer.pause()
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    // Opening the dialog (or pressing 重试) prepares the stream and starts it.
    LaunchedEffect(exoPlayer, url, mime, attempt) {
        failure = null
        prepared = false
        buffering = true
        playing = false
        duration = 0L
        position = 0L
        scrubbing = false
        scrub = 0f
        exoPlayer.setMediaItem(
            MediaItem.Builder()
                .setUri(url)
                .apply { if (mime.isNotBlank()) setMimeType(mime) }
                .build(),
        )
        exoPlayer.prepare()
        exoPlayer.playWhenReady = true
    }

    // Position / duration ticker; it dies with the dialog, so nothing polls the
    // player after it closes. Reads the current `duration` / `scrubbing` state
    // each tick instead of being restarted by them.
    LaunchedEffect(exoPlayer) {
        while (true) {
            val playerDuration = exoPlayer.duration
            if (playerDuration != C.TIME_UNSET && playerDuration > 0L) duration = playerDuration
            if (!scrubbing) {
                val currentPosition = exoPlayer.currentPosition.coerceAtLeast(0L)
                position = currentPosition
                if (duration > 0L) {
                    scrub = (currentPosition.toFloat() / duration).coerceIn(0f, 1f)
                }
            }
            delay(AUDIO_PROGRESS_TICK_MS)
        }
    }

    val errorMessage = failure
    val displayedPosition = if (scrubbing && duration > 0L) {
        (scrub * duration).toLong()
    } else {
        position
    }
    val sliderValue = if (duration > 0L) {
        (displayedPosition.toFloat() / duration).coerceIn(0f, 1f)
    } else {
        0f
    }
    val meta = buildList {
        val extension = entry.name.substringAfterLast('.', "").uppercase(Locale.ROOT)
        if (extension.isNotEmpty()) add(extension)
        add(AppFormat.bytes(entry.size))
    }.joinToString(" · ")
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
    val speedLine = listOfNotNull(cacheSpeedText, downloadSpeedText).joinToString(" · ")
    val bufferHead = if (speeds.bufferedPercent > 0) {
        stringResource(R.string.preview_buffering_percent, speeds.bufferedPercent)
    } else {
        stringResource(R.string.preview_buffering)
    }
    val bufferLine = listOf(bufferHead, speedLine).filter { it.isNotEmpty() }.joinToString(" · ")

    ExpressiveDialog(
        onDismissRequest = onDismiss,
        icon = {
            Surface(shape = CircleShape, color = MaterialTheme.colorScheme.primaryContainer) {
                Box(
                    modifier = Modifier.size(56.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        painter = painterResource(MageIcons.Music),
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onPrimaryContainer,
                        modifier = Modifier.size(28.dp),
                    )
                }
            }
        },
        title = {
            Text(
                text = entry.name,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        },
        text = {
            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(
                    text = meta,
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                if (errorMessage != null) {
                    Text(
                        text = errorMessage,
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.error,
                    )
                } else {
                    if (prepared) {
                        Slider(
                            value = sliderValue,
                            onValueChange = { value ->
                                scrubbing = true
                                scrub = value
                            },
                            onValueChangeFinished = {
                                if (duration > 0L) {
                                    exoPlayer.seekTo((scrub * duration).toLong())
                                }
                                scrubbing = false
                            },
                            enabled = duration > 0L,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = formatClock(displayedPosition),
                                style = MaterialTheme.typography.labelMedium,
                            )
                            Text(
                                text = if (duration > 0L) formatClock(duration) else "--:--",
                                style = MaterialTheme.typography.labelMedium,
                            )
                        }
                        if (speedLine.isNotEmpty()) {
                            Text(
                                text = speedLine,
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                    if (!prepared || buffering) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            LoadingIndicator(modifier = Modifier.size(18.dp))
                            Text(
                                text = if (prepared) {
                                    bufferLine
                                } else {
                                    stringResource(R.string.preview_audio_preparing)
                                },
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
            }
        },
        confirmButton = {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (errorMessage != null) {
                    FilledTonalButton(onClick = { attempt++ }) {
                        Text(stringResource(R.string.preview_retry))
                    }
                } else {
                    FilledTonalButton(
                        onClick = {
                            if (exoPlayer.isPlaying) {
                                exoPlayer.pause()
                            } else {
                                if (exoPlayer.playbackState == Player.STATE_ENDED) {
                                    exoPlayer.seekTo(0L)
                                }
                                exoPlayer.play()
                            }
                        },
                    ) {
                        PlayPauseGlyph(
                            playing = playing,
                            tint = MaterialTheme.colorScheme.onSecondaryContainer,
                            modifier = Modifier.size(18.dp),
                        )
                        Spacer(Modifier.width(6.dp))
                        Text(
                            text = stringResource(
                                if (playing) {
                                    R.string.preview_audio_pause
                                } else {
                                    R.string.preview_audio_play
                                },
                            ),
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

/** Mage Icons Play when paused, two rounded bars when playing. */
@Composable
private fun PlayPauseGlyph(
    playing: Boolean,
    tint: Color,
    modifier: Modifier = Modifier,
) {
    if (playing) {
        Canvas(modifier = modifier) {
            val barWidth = size.width * 0.28f
            val gap = size.width * 0.16f
            val left = (size.width - (barWidth * 2f + gap)) / 2f
            val corner = CornerRadius(barWidth / 2f, barWidth / 2f)
            val height = size.height * 0.76f
            val top = size.height * 0.12f
            drawRoundRect(
                color = tint,
                topLeft = Offset(left, top),
                size = Size(barWidth, height),
                cornerRadius = corner,
            )
            drawRoundRect(
                color = tint,
                topLeft = Offset(left + barWidth + gap, top),
                size = Size(barWidth, height),
                cornerRadius = corner,
            )
        }
    } else {
        Icon(
            painter = painterResource(MageIcons.Play),
            contentDescription = null,
            tint = tint,
            modifier = modifier,
        )
    }
}

/** "m:ss" below an hour, "h:mm:ss" from an hour up. */
private fun formatClock(millis: Long): String {
    val totalSeconds = millis.coerceAtLeast(0L) / 1000L
    val hours = totalSeconds / 3600L
    val minutes = (totalSeconds % 3600L) / 60L
    val seconds = totalSeconds % 60L
    return if (hours > 0L) {
        String.format(Locale.ROOT, "%d:%02d:%02d", hours, minutes, seconds)
    } else {
        String.format(Locale.ROOT, "%d:%02d", minutes, seconds)
    }
}
