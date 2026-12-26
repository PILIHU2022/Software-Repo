package com.pengstem.baidunetgo

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.widget.FrameLayout
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.upstream.BandwidthMeter
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter
import androidx.media3.ui.PlayerView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/**
 * 内置视频播放器的原生一半：一个 ExoPlayer + PlayerView。Flutter 只画控制层
 * （进度条、播放/暂停、画质、时间），通过 MethodChannel 控制它。
 *
 * 用 ExoPlayer 而不是 video_player 插件：插件依赖 pub 上的包，而这里只需要
 * 一个「能换 URL（切画质）、能 seek、能报进度」的播放器，直接写 120 行更小、
 * 也避免多拉三个用不到的 media3 扩展。
 */
class BngVideoView(
    context: Context,
    viewId: Int,
    messenger: BinaryMessenger,
    args: Map<*, *>?,
) : PlatformView {
    // 码率估算来自 ExoPlayer 读流时统计的字节数。注意 DefaultBandwidthMeter
    // 一开始给出的是按网络类型猜的种子值，而且不会自己衰减，所以不能直接
    // 把 bitrateEstimate 交给界面：只记录真实样本，超过 2 秒没有新样本就报 0。
    private val bandwidthMeter = DefaultBandwidthMeter.Builder(context).build()
    private val player: ExoPlayer = ExoPlayer.Builder(context)
        .setBandwidthMeter(bandwidthMeter)
        .build()
    private val view: PlayerView = PlayerView(context).apply {
        useController = false // 控件由 Flutter 画
        this.player = this@BngVideoView.player
        layoutParams = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.MATCH_PARENT,
        )
    }
    private val channel = MethodChannel(messenger, "com.pengstem.baidunetgo/video/$viewId")
    private val main = Handler(Looper.getMainLooper())
    private var lastPosition = 0L
    private var lastDuration = 0L
    private var playWhenReady = true
    private var ended = false
    private var lastBandwidth = 0L
    private var lastBandwidthAt = 0L
    private val bandwidthListener = object : BandwidthMeter.EventListener {
        override fun onBandwidthSample(elapsedMs: Int, bytes: Long, bitrate: Long) {
            // elapsedMs <= 0 不是一次真实测量（例如种子估算），不算样本。
            if (elapsedMs <= 0) return
            lastBandwidth = bitrate.coerceAtLeast(0L)
            lastBandwidthAt = SystemClock.elapsedRealtime()
        }
    }

    init {
        // 先挂监听再起播，避免漏掉最初的带宽样本。
        bandwidthMeter.addEventListener(main, bandwidthListener)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "play" -> {
                    player.play()
                    playWhenReady = true
                    ended = false
                    result.success(null)
                }
                "pause" -> {
                    player.pause()
                    playWhenReady = false
                    result.success(null)
                }
                "seekTo" -> {
                    val ms = (call.arguments as Number).toLong()
                    player.seekTo(ms)
                    ended = false
                    result.success(null)
                }
                "setUrl" -> {
                    val args = call.arguments as? Map<*, *>
                    val url = (args?.get("url") as? String).orEmpty()
                    if (url.isEmpty()) {
                        result.error("bad_args", "setUrl 需要 url", null)
                        return@setMethodCallHandler
                    }
                    val start = ((args?.get("position") as? Number)?.toLong() ?: 0L)
                        .coerceAtLeast(0L)
                    val playing = (args?.get("playing") as? Boolean) ?: playWhenReady
                    val mime = (args?.get("mime") as? String)?.takeIf { it.isNotBlank() }
                    try {
                        setUrl(url, start, playing, mime)
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("set_url_failed", e.message ?: e.toString(), null)
                    }
                }
                "state" -> result.success(stateMap())
                else -> result.notImplemented()
            }
        }
        val start = args?.get("url") as? String
        val startMime = (args?.get("mime") as? String)?.takeIf { it.isNotBlank() }
        if (!start.isNullOrEmpty()) {
            setUrl(start, 0L, true, startMime)
        }
        player.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                if (playbackState == Player.STATE_ENDED) ended = true
            }
        })
        player.playWhenReady = playWhenReady
    }

    /**
     * 换源：Dart 把 URL、起播位置、播放/暂停和 MIME 一起送过来，这里用
     * `setMediaItem(item, startPosition)` 一次完成。不先 stop()（stop 会把
     * PlayerView 的 surface 丢掉，画面变黑），也不再 prepare 完再 seek。
     * HLS 由 Dart 明确标成 m3u8，DefaultMediaSourceFactory 据此建 HLS source，
     * 不再依赖它从回环 URL 的后缀里猜。
     */
    private fun setUrl(url: String, startPosition: Long, playing: Boolean, mime: String?) {
        val builder = MediaItem.Builder().setUri(url)
        if (!mime.isNullOrEmpty()) builder.setMimeType(mime)
        val item = builder.build()
        player.setMediaItem(item, startPosition.coerceAtLeast(0L))
        playWhenReady = playing
        player.playWhenReady = playing
        ended = false
        player.prepare()
    }

    private fun stateMap(): Map<String, Any> = mapOf(
        "position" to player.currentPosition.coerceAtLeast(0L),
        "duration" to player.duration.coerceAtLeast(0L),
        "playing" to player.isPlaying,
        "buffering" to (player.playbackState == Player.STATE_BUFFERING),
        // 缓冲到的绝对位置（ms），0 表示还没缓冲到任何内容。
        "buffered" to player.bufferedPosition.coerceAtLeast(0L),
        // bit/s；只报最近 2 秒内真实样本算出的值，否则为 0（不显示陈旧速度）。
        "bandwidth" to currentBandwidth(),
        "ended" to ended,
        "error" to (player.playerError?.message ?: ""),
        "errorCode" to (player.playerError?.errorCodeName ?: ""),
    )

    override fun getView(): android.view.View = view

    override fun dispose() {
        channel.setMethodCallHandler(null)
        bandwidthMeter.removeEventListener(bandwidthListener)
        player.release()
    }

    /** 最近 2 秒内有过真实带宽样本才返回，否则 0。 */
    private fun currentBandwidth(): Long {
        val sampledAt = lastBandwidthAt
        if (sampledAt == 0L) return 0L
        if (SystemClock.elapsedRealtime() - sampledAt > BANDWIDTH_STALE_MS) return 0L
        return lastBandwidth
    }

    private companion object {
        const val BANDWIDTH_STALE_MS = 2_000L
    }
}

/** 注册 `bng/video` 平台视图。 */
class BngVideoViewFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        BngVideoView(context, viewId, messenger, args as? Map<*, *>)
}
