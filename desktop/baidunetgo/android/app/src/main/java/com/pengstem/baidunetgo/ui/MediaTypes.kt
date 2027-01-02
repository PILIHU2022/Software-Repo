package com.pengstem.baidunetgo.ui

import android.webkit.MimeTypeMap
import com.pengstem.baidunetgo.data.VideoQuality

/**
 * Which netdisk file names the 文件 browser can open, and how.
 *
 * The browser's open action asks the Go core's `/api/preview` what a file is
 * and previews pictures, audio, PDFs and text in-app (see FilePreviewDialogs).
 * Videos play through Media3 and are recognised here from the extension; a
 * picture can still be handed to a system viewer through the cache copy that
 * [imageMimeType] labels. Anything the core reports as `other` keeps the
 * details dialog.
 */
private val videoExtensions = setOf(
    "mp4", "mkv", "mov", "avi", "flv", "ts", "m4v", "webm", "wmv",
)

private val imageExtensions = setOf(
    "jpg", "jpeg", "png", "gif", "webp", "bmp", "avif", "heic", "heif",
    "jpe", "jfif", "pjp", "tif", "tiff", "svg",
)

private val audioExtensions = setOf(
    "mp3", "wav", "flac", "ogg", "m4a", "aac", "opus",
)

private val textExtensions = setOf(
    "txt", "md", "markdown", "json", "xml", "yml", "yaml", "toml", "ini",
    "conf", "csv", "log", "go", "py", "js", "ts", "c", "h", "cc", "cpp",
    "rs", "java", "kt", "sh", "css", "html", "htm", "svg",
)

/** The lower-case extension of [name], or "" when it has none. */
internal fun extensionOf(name: String): String =
    name.substringAfterLast('.', "").lowercase()

fun isVideoName(name: String): Boolean = extensionOf(name) in videoExtensions

fun isImageName(name: String): Boolean = extensionOf(name) in imageExtensions

fun isAudioName(name: String): Boolean = extensionOf(name) in audioExtensions

/**
 * Mirrors Go's `/api/preview` classification (image → pdf → video → audio →
 * text → other): only these extensions are offered an in-app preview. Size
 * limits are separate and do not change this format check.
 */
fun isPreviewableName(name: String): Boolean {
    val extension = extensionOf(name)
    return extension in imageExtensions ||
        extension == "pdf" ||
        extension in videoExtensions ||
        extension in audioExtensions ||
        extension in textExtensions
}

/**
 * The MIME type a viewer should be offered for [name]. Android's own table
 * knows the common picture extensions; anything it does not gets the generic
 * image wildcard, which still lets an image viewer accept it.
 */
fun imageMimeType(name: String): String {
    val extension = extensionOf(name)
    if (extension.isEmpty()) return "image/*"
    return MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension) ?: "image/*"
}

/**
 * The quality a video starts on: 720P when the netdisk offers it, else the
 * best one on offer. The list from the API is best-first, so `first` is the
 * highest quality the account and the source allow.
 */
fun defaultVideoQuality(qualities: List<VideoQuality>): VideoQuality? =
    qualities.firstOrNull { it.height == 720 } ?: qualities.firstOrNull()

/**
 * The lowest quality to start on when 流量下播放最低画质 is on: the stream with
 * the smallest known height (360P when the account offers it), else the last
 * entry of the best-first list, else null for an empty list. Mirrors Flutter's
 * `lowestQualityIndex` (the transcodes come last, lowest last).
 */
fun lowestVideoQuality(qualities: List<VideoQuality>): VideoQuality? =
    qualities.filter { it.height > 0 }.minByOrNull { it.height } ?: qualities.lastOrNull()

/**
 * The resolution a Go video quality names: 1080/720/480/360 for the
 * transcodes ("高清 720P", "M3U8_AUTO_720"), 0 for 原画 or anything without a
 * known height. Mirrors Flutter's `qualityHeight`: the type is consulted too,
 * because the netdisk names the stream there.
 */
fun videoQualityHeight(type: String, label: String): Int {
    val match = VIDEO_HEIGHT.find("$type $label") ?: return 0
    return match.groupValues[1].toInt()
}

private val VIDEO_HEIGHT = Regex("(1080|720|480|360)")

/** Whether [url] is one of the loopback HLS playlists the Go core returns. */
fun isHlsStreamUrl(url: String): Boolean = urlPath(url).endsWith(".m3u8")

/** Whether [url] is a progressive MP4 the player can be handed as video/mp4. */
fun isMp4StreamUrl(url: String): Boolean {
    val path = urlPath(url)
    return path.endsWith(".mp4") || path.endsWith(".m4v")
}

private fun urlPath(url: String): String =
    url.substringBefore('#').substringBefore('?').lowercase()

/**
 * Error text that is safe to show: a low-level HTTP failure sometimes carries
 * the signed stream address or the netdisk host in its message. A view must
 * never reveal those, so they are replaced with 网盘 before display.
 */
fun redactNetdiskAddresses(message: String?): String =
    (message?.takeIf { it.isNotBlank() } ?: "未知错误")
        .replace(Regex("""https?://\S+"""), "网盘")
        .replace(
            Regex("""(?:[a-z0-9-]+\.)*pan\.baidu\.com\S*""", RegexOption.IGNORE_CASE),
            "网盘",
        )
