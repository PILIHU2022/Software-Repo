package com.pengstem.baidunetgo

import android.content.Context
import androidx.media3.common.AudioAttributes
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * 应用级音频播放器：一个不挂任何视图的 ExoPlayer，生命周期跟着进程（引擎），
 * 不跟着播放页。
 *
 * 视频的 ExoPlayer 在 [BngVideoView] 里，视图销毁播放就停；音频要求「退出播放
 * 页后仍然播放」，所以播放器放在这里，由固定通道
 * `com.pengstem.baidunetgo/audio` 控制（Dart 侧是 AudioPlaybackController）。
 * 关闭按钮（stop）停止并清掉媒体；Activity 销毁（引擎 detach）时释放。
 *
 * 它不做通知栏与前台服务，所以应用不在前台时系统仍可能把进程停掉——那是
 * 前台服务的活，见 docs/FLUTTER.md。
 */
object BngAudioPlayer {
    const val CHANNEL = "com.pengstem.baidunetgo/audio"

    private var channel: MethodChannel? = null
    private var player: ExoPlayer? = null
    private var appContext: Context? = null
    private var ended = false

    /** 注册固定通道。引擎重建时换一个新的 messenger，播放器本身保留。 */
    fun register(activityContext: Context, messenger: BinaryMessenger) {
        appContext = activityContext.applicationContext
        channel?.setMethodCallHandler(null)
        val ch = MethodChannel(messenger, CHANNEL)
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "setUrl" -> setUrl(call.arguments as? Map<*, *>, result)
                "play" -> {
                    player?.play()
                    ended = false
                    result.success(null)
                }
                "pause" -> {
                    player?.pause()
                    result.success(null)
                }
                "seekTo" -> {
                    val ms = (call.arguments as? Number)?.toLong() ?: 0L
                    player?.seekTo(ms.coerceAtLeast(0L))
                    ended = false
                    result.success(null)
                }
                "state" -> result.success(stateMap())
                "stop" -> {
                    // 停掉并清空媒体：界面收起后不留一个还在缓冲的播放器。
                    player?.stop()
                    player?.clearMediaItems()
                    ended = false
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        channel = ch
    }

    /** 引擎 / Activity 销毁时释放播放器。 */
    fun release() {
        channel?.setMethodCallHandler(null)
        channel = null
        player?.release()
        player = null
        appContext = null
        ended = false
    }

    private fun ensurePlayer(): ExoPlayer? {
        player?.let { return it }
        val ctx = appContext ?: return null
        val created = ExoPlayer.Builder(ctx)
            .setAudioAttributes(AudioAttributes.DEFAULT, true)
            .build()
        created.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                if (playbackState == Player.STATE_ENDED) ended = true
            }
        })
        player = created
        return created
    }

    /**
     * 换源：URL、起播位置、播放/暂停与 MIME 一起送过来，`setMediaItem(item,
     * position)` 一次完成。MIME 来自核心的 /api/preview（audio/wav 等），
     * ExoPlayer 据此挑解封装器；MIME 为空时它按 URL 后缀与内容自己判断。
     */
    private fun setUrl(args: Map<*, *>?, result: MethodChannel.Result) {
        val url = (args?.get("url") as? String).orEmpty()
        if (url.isEmpty()) {
            result.error("bad_args", "setUrl 需要 url", null)
            return
        }
        val exo = ensurePlayer()
        if (exo == null) {
            result.error("no_context", "播放器还没准备好", null)
            return
        }
        val start = ((args?.get("position") as? Number)?.toLong() ?: 0L)
            .coerceAtLeast(0L)
        val playing = (args?.get("playing") as? Boolean) ?: true
        val mime = (args?.get("mime") as? String)?.takeIf { it.isNotBlank() }
        try {
            val builder = MediaItem.Builder().setUri(url)
            if (!mime.isNullOrEmpty()) builder.setMimeType(mime)
            exo.setMediaItem(builder.build(), start)
            exo.playWhenReady = playing
            ended = false
            exo.prepare()
            result.success(null)
        } catch (e: Exception) {
            result.error("set_url_failed", e.message ?: e.toString(), null)
        }
    }

    /** 与 BngVideoView 的 state 同一套键名，Dart 侧按同一份快照解析。 */
    private fun stateMap(): Map<String, Any> {
        val exo = player
        if (exo == null) {
            return mapOf(
                "position" to 0L,
                "duration" to 0L,
                "buffered" to 0L,
                "playing" to false,
                "buffering" to false,
                "ended" to false,
                "error" to "",
                "errorCode" to "",
            )
        }
        return mapOf(
            "position" to exo.currentPosition.coerceAtLeast(0L),
            "duration" to exo.duration.coerceAtLeast(0L),
            "buffered" to exo.bufferedPosition.coerceAtLeast(0L),
            "playing" to exo.isPlaying,
            "buffering" to (exo.playbackState == Player.STATE_BUFFERING),
            "ended" to ended,
            "error" to (exo.playerError?.message ?: ""),
            "errorCode" to (exo.playerError?.errorCodeName ?: ""),
        )
    }
}
