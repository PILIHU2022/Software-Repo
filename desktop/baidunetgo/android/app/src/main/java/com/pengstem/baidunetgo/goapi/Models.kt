package com.pengstem.baidunetgo.goapi

import java.util.Base64
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * 与 Go 核心（internal/webapi）交换的基础 DTO。
 *
 * 字段名与 [desktop/baidunetgo/flutter/lib/core/models.dart] 以及 Go webapi 的
 * JSON 保持一致；覆盖 Go 核心 webapi 的全部现有端点（启动/状态、二维码登录、
 * 文件与预览、写操作、回收站、分享、离线下载、传输、备份、查重、更新与 SSE
 * 事件）。新增模型沿用同样的宽松 fromJson 方式。
 */

/** Go 核心与 kotlinx.serialization 共用的宽松 JSON 解析器。 */
internal val BngJson = Json {
    ignoreUnknownKeys = true
    isLenient = true
}

// --- JSON 读取辅助（Go 的 int64 在 JSON 里是数字，也容忍字符串） -----------

internal fun JsonObject.jsonString(key: String, default: String = ""): String {
    val value = this[key] as? JsonPrimitive ?: return default
    if (value is JsonNull) return default
    return value.content
}

internal fun JsonObject.jsonLong(key: String, default: Long = 0L): Long {
    val value = this[key] as? JsonPrimitive ?: return default
    if (value is JsonNull) return default
    return value.content.toLongOrNull() ?: value.content.toDoubleOrNull()?.toLong() ?: default
}

internal fun JsonObject.jsonInt(key: String, default: Int = 0): Int =
    jsonLong(key, default.toLong()).toInt()

internal fun JsonObject.jsonDouble(key: String, default: Double = 0.0): Double {
    val value = this[key] as? JsonPrimitive ?: return default
    if (value is JsonNull) return default
    return value.content.toDoubleOrNull() ?: default
}

internal fun JsonObject.jsonBool(key: String, default: Boolean = false): Boolean {
    val value = this[key] as? JsonPrimitive ?: return default
    if (value is JsonNull) return default
    return when (value.content.lowercase()) {
        "true", "1" -> true
        "false", "0" -> false
        else -> default
    }
}

/** 缺键或 JSON null 读成 true，与 Flutter 的 `raw[key] == null || asBool(...)` 一致。 */
internal fun JsonObject.jsonBoolOrTrue(key: String): Boolean {
    val value = this[key]
    if (value == null || value is JsonNull) return true
    return jsonBool(key)
}

internal fun JsonObject.jsonObject(key: String): JsonObject? = this[key] as? JsonObject

internal fun JsonObject.jsonObjectList(key: String): List<JsonObject> =
    (this[key] as? JsonArray)?.mapNotNull { it as? JsonObject } ?: emptyList()

internal fun JsonObject.jsonStringList(key: String): List<String> =
    (this[key] as? JsonArray)?.mapNotNull { element ->
        (element as? JsonPrimitive)?.takeUnless { it is JsonNull }?.content
    } ?: emptyList()

/** 读取二维数字数组（PDF 的 `pages: [[宽, 高], ...]`）；非数字元素跳过。 */
internal fun JsonObject.jsonDoubleArrays(key: String): List<List<Double>> =
    (this[key] as? JsonArray)?.mapNotNull { row ->
        (row as? JsonArray)?.mapNotNull { cell ->
            val primitive = cell as? JsonPrimitive ?: return@mapNotNull null
            if (primitive is JsonNull) null else primitive.content.toDoubleOrNull()
        }
    } ?: emptyList()

/** 把任意 JSON 读成对象，和 Flutter 的 asMap 一样对意外的响应保持宽容。 */
internal fun asJsonObject(value: JsonElement?): JsonObject = value as? JsonObject ?: JsonObject(emptyMap())

/** 只回 `{"ok":true}` 的写操作（mkdir / delete / restore 等）的结果。 */
data class OkResult(val ok: Boolean = false) {
    companion object {
        fun fromJson(json: JsonObject): OkResult = OkResult(ok = json.jsonBool("ok"))
    }
}

// --- 启动 / 状态 -----------------------------------------------------------

/** `/api/ping` 的响应。 */
data class PingInfo(
    val ok: Boolean = false,
    val version: String = "",
) {
    companion object {
        fun fromJson(json: JsonObject): PingInfo = PingInfo(
            ok = json.jsonBool("ok"),
            version = json.jsonString("version"),
        )
    }
}

/** 核心阶段，与 Go 的 Phase 对应。 */
enum class CorePhase(val wire: String) {
    Booting("booting"),
    Login("login"),
    Ready("ready"),
    ;

    companion object {
        fun fromWire(value: String): CorePhase =
            entries.firstOrNull { it.wire == value } ?: Booting
    }
}

data class UserInfo(
    val uid: Long = 0,
    val name: String = "",
    val avatarUrl: String = "",
    val vip: Int = 0,
    val vipLabel: String = "",
    val vipUntil: String = "",
) {
    companion object {
        fun fromJson(json: JsonObject): UserInfo = UserInfo(
            uid = json.jsonLong("uid"),
            name = json.jsonString("name"),
            avatarUrl = json.jsonString("avatarUrl"),
            vip = json.jsonInt("vip"),
            vipLabel = json.jsonString("vipLabel"),
            vipUntil = json.jsonString("vipUntil"),
        )
    }
}

data class Quota(
    val used: Long = 0,
    val total: Long = 0,
) {
    /** 已用比例（0..1），空间未知时是 0。 */
    val fraction: Double get() = if (total <= 0) 0.0 else (used.toDouble() / total).coerceIn(0.0, 1.0)

    companion object {
        fun fromJson(json: JsonObject): Quota = Quota(
            used = json.jsonLong("used"),
            total = json.jsonLong("total"),
        )
    }
}

/** `/api/status` 与 SSE `status` 事件的响应。 */
data class CoreStatus(
    val phase: CorePhase = CorePhase.Booting,
    val fake: Boolean = false,
    val version: String = "",
    val error: String = "",
    val user: UserInfo? = null,
    val quota: Quota? = null,
) {
    val isReady: Boolean get() = phase == CorePhase.Ready

    companion object {
        fun fromJson(json: JsonObject): CoreStatus = CoreStatus(
            phase = CorePhase.fromWire(json.jsonString("phase")),
            fake = json.jsonBool("fake"),
            version = json.jsonString("version"),
            error = json.jsonString("error"),
            user = json.jsonObject("user")?.let(UserInfo::fromJson),
            quota = json.jsonObject("quota")?.let(Quota::fromJson),
        )
    }
}

/** `/api/network` 的响应：前端上报的网络与省电状态。 */
data class NetworkState(
    val metered: Boolean = false,
    val powerSave: Boolean = false,
) {
    companion object {
        fun fromJson(json: JsonObject): NetworkState = NetworkState(
            metered = json.jsonBool("metered"),
            powerSave = json.jsonBool("powerSave"),
        )
    }
}

// --- 二维码登录 -------------------------------------------------------------

/**
 * `GET /api/login/qr` 的响应：二维码是一张 PNG，Go 以 Base64 文本放在 `image`
 * 里（不是图片流），`created` 是生成时间（RFC3339）。
 */
data class QrLogin(
    val imageBase64: String = "",
    val created: String = "",
) {
    /** 把 [imageBase64] 解成 PNG 字节；为空或不是合法 Base64 时返回 null。 */
    fun imageBytes(): ByteArray? {
        if (imageBase64.isEmpty()) return null
        return try {
            Base64.getDecoder().decode(imageBase64)
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    companion object {
        fun fromJson(json: JsonObject): QrLogin = QrLogin(
            imageBase64 = json.jsonString("image"),
            created = json.jsonString("created"),
        )
    }
}

/**
 * 二维码登录状态，与 Go 的 QRState 一一对应：
 * waiting（等待扫码）/ scanned（已扫码待确认）/ confirmed（已确认并登录）/
 * expired（二维码过期，需要重新获取）。
 */
enum class QrLoginState(val wire: String) {
    Waiting("waiting"),
    Scanned("scanned"),
    Confirmed("confirmed"),
    Expired("expired"),
    ;

    val isConfirmed: Boolean get() = this == Confirmed
    val isExpired: Boolean get() = this == Expired

    /**
     * waiting / scanned 仍要继续轮询；confirmed / expired 是终态。
     * 未知状态按 waiting 处理（结论同 Flutter 的默认分支：继续轮询、等待扫码）。
     */
    val keepsPolling: Boolean get() = this == Waiting || this == Scanned

    companion object {
        fun fromWire(value: String): QrLoginState =
            entries.firstOrNull { it.wire == value } ?: Waiting
    }
}

/** `POST /api/login/qr/poll` 的响应：本次轮询的状态与最新核心状态。 */
data class QrPollResult(
    val state: QrLoginState = QrLoginState.Waiting,
    val status: CoreStatus? = null,
) {
    companion object {
        fun fromJson(json: JsonObject): QrPollResult = QrPollResult(
            state = QrLoginState.fromWire(json.jsonString("state")),
            status = json.jsonObject("status")?.let(CoreStatus::fromJson),
        )
    }
}

// --- 文件 -------------------------------------------------------------------

/** 网盘里的一个文件或文件夹。 */
data class BngFile(
    val name: String = "",
    val path: String = "",
    val isDir: Boolean = false,
    val size: Long = 0,
    val md5: String = "",
    val mtime: Long = 0,
    val ctime: Long = 0,
    val thumb: String = "",
    val category: Int = 0,
    val fsId: Long = 0,
) {
    /** 扩展名（小写，带点）；没有扩展名时是空串。 */
    val ext: String
        get() {
            val dot = name.lastIndexOf('.')
            return if (dot < 0) "" else name.substring(dot).lowercase()
        }

    val isImage: Boolean get() = ext in IMAGE_EXTENSIONS
    val isVideo: Boolean get() = ext in VIDEO_EXTENSIONS
    val isText: Boolean get() = ext in TEXT_EXTENSIONS

    /** 界面图标种类，和 Flutter 的 BngFile.kind 一致。 */
    val kind: String
        get() = when {
            isDir -> "folder"
            isImage -> "image"
            isVideo -> "video"
            ext == ".pdf" -> "pdf"
            ext in AUDIO_EXTENSIONS -> "audio"
            ext in ARCHIVE_EXTENSIONS -> "archive"
            ext in APP_EXTENSIONS -> "app"
            isText -> "text"
            else -> "file"
        }

    companion object {
        fun fromJson(json: JsonObject): BngFile = BngFile(
            name = json.jsonString("name"),
            path = json.jsonString("path"),
            isDir = json.jsonBool("isDir"),
            size = json.jsonLong("size"),
            md5 = json.jsonString("md5"),
            mtime = json.jsonLong("mtime"),
            ctime = json.jsonLong("ctime"),
            thumb = json.jsonString("thumb"),
            category = json.jsonInt("category"),
            fsId = json.jsonLong("fsId"),
        )

        private val IMAGE_EXTENSIONS = setOf(
            ".jpg", ".jpeg", ".png", ".gif", ".webp", ".bmp", ".avif", ".heic",
        )
        private val VIDEO_EXTENSIONS = setOf(
            ".mp4", ".mkv", ".mov", ".avi", ".flv", ".ts", ".m4v", ".webm", ".wmv",
        )
        private val TEXT_EXTENSIONS = setOf(
            ".txt", ".md", ".markdown", ".json", ".xml", ".yml", ".yaml", ".toml",
            ".ini", ".conf", ".csv", ".log", ".go", ".py", ".js", ".ts", ".c",
            ".h", ".cc", ".cpp", ".rs", ".java", ".kt", ".sh", ".css", ".html",
            ".htm", ".svg",
        )
        private val AUDIO_EXTENSIONS = setOf(".mp3", ".wav", ".flac", ".ogg", ".m4a", ".aac")
        private val ARCHIVE_EXTENSIONS = setOf(".zip", ".rar", ".7z", ".tar", ".gz", ".xz")
        private val APP_EXTENSIONS = setOf(".apk", ".exe", ".dmg", ".deb", ".rpm", ".pkg")
    }
}

/** `/api/search` 的响应：命中文件以及结果来自缓存还是实时网盘。 */
data class SearchOutcome(
    val files: List<BngFile> = emptyList(),
    val more: Boolean = false,
    val source: String = "netdisk",
    val indexed: Int = 0,
    val indexing: Boolean = false,
    val stale: Boolean = false,
    val crawledAt: String = "",
) {
    val fromCache: Boolean get() = source == "cache"

    companion object {
        fun fromJson(json: JsonObject): SearchOutcome = SearchOutcome(
            files = json.jsonObjectList("files").map(BngFile::fromJson),
            more = json.jsonBool("more"),
            source = json.jsonString("source", "netdisk"),
            indexed = json.jsonInt("indexed"),
            indexing = json.jsonBool("indexing"),
            stale = json.jsonBool("stale"),
            crawledAt = json.jsonString("crawledAt"),
        )
    }
}

// --- 索引 / 预览 / PDF / 本机目录 / 视频 -----------------------------------

/** 目录索引（搜索缓存）的状态，来自 `GET/POST /api/index` 与 SSE `index` 事件。 */
data class IndexStatus(
    val running: Boolean = false,
    val complete: Boolean = false,
    val stale: Boolean = false,
    val dirs: Int = 0,
    val files: Int = 0,
    /** RFC3339 的抓取时间，未知为空串。 */
    val crawledAt: String = "",
    val truncated: Boolean = false,
    val error: String = "",
) {
    companion object {
        fun fromJson(json: JsonObject): IndexStatus = IndexStatus(
            running = json.jsonBool("running"),
            complete = json.jsonBool("complete"),
            stale = json.jsonBool("stale"),
            dirs = json.jsonInt("dirs"),
            files = json.jsonInt("files"),
            crawledAt = json.jsonString("crawledAt"),
            truncated = json.jsonBool("truncated"),
            error = json.jsonString("error"),
        )
    }
}

/** `GET /api/preview` 的响应：图片/视频/音频给流地址，文本直接给内容。 */
data class PreviewInfo(
    /** image / text / video / audio / pdf / other。 */
    val kind: String = "other",
    val url: String = "",
    val text: String = "",
    val tooLarge: Boolean = false,
    val size: Long = 0,
    val name: String = "",
    val mime: String = "",
) {
    val isText: Boolean get() = kind == "text"
    val isImage: Boolean get() = kind == "image"
    val isVideo: Boolean get() = kind == "video"
    val isAudio: Boolean get() = kind == "audio"
    val isPdf: Boolean get() = kind == "pdf"

    companion object {
        fun fromJson(json: JsonObject): PreviewInfo = PreviewInfo(
            kind = json.jsonString("kind", "other"),
            url = json.jsonString("url"),
            text = json.jsonString("text"),
            tooLarge = json.jsonBool("tooLarge"),
            size = json.jsonLong("size"),
            name = json.jsonString("name"),
            mime = json.jsonString("mime"),
        )
    }
}

/**
 * 一次预览（文本 / PDF）的进度，来自 `GET /api/preview/progress?path=...`。
 *
 * 轮询接口：核心在内存里记录最近一次预览的下载与解析进度，不会因为轮询而
 * 重新开始下载；未知或已过期的路径返回 phase 为空的全零值。
 */
data class PreviewProgress(
    /** 被预览的网盘路径（Go 响应里没有这个字段，由请求方填入）。 */
    val path: String = "",
    /** fetching（从网盘取文件）/ parsing（PDF 解析）/ ready / error / 空。 */
    val phase: String = "",
    val done: Long = 0,
    val total: Long = 0,
    /** 字节/秒。 */
    val speed: Double = 0.0,
    /** 0..100。 */
    val percent: Double = 0.0,
    /** 已用时（秒）。 */
    val elapsed: Double = 0.0,
    val error: String = "",
) {
    val isFetching: Boolean get() = phase == "fetching"
    val isParsing: Boolean get() = phase == "parsing"
    val isReady: Boolean get() = phase == "ready"
    val isFailed: Boolean get() = phase == "error"
    val active: Boolean get() = isFetching || isParsing

    /** 0..1 的比例（percent 已经是 0..100）。 */
    val fraction: Double get() = if (percent <= 0) 0.0 else (percent / 100).coerceIn(0.0, 1.0)

    companion object {
        fun fromJson(json: JsonObject, path: String = ""): PreviewProgress = PreviewProgress(
            path = path,
            phase = json.jsonString("phase"),
            done = json.jsonLong("done"),
            total = json.jsonLong("total"),
            speed = json.jsonDouble("speed"),
            percent = json.jsonDouble("percent"),
            elapsed = json.jsonDouble("elapsed"),
            error = json.jsonString("error"),
        )
    }
}

/** PDF 一页的尺寸（单位：point），对应 Go 的 `[width, height]`。 */
data class PdfPageSize(
    val width: Double = 0.0,
    val height: Double = 0.0,
) {
    /** 宽 / 高；尺寸未知时是 0。 */
    val aspect: Double get() = if (height <= 0) 0.0 else width / height
}

/** `GET /api/pdf/info` 的响应。 */
data class PdfDoc(
    val count: Int = 0,
    val pages: List<PdfPageSize> = emptyList(),
) {
    companion object {
        fun fromJson(json: JsonObject): PdfDoc = PdfDoc(
            count = json.jsonInt("count"),
            pages = json.jsonDoubleArrays("pages").map { size ->
                PdfPageSize(
                    width = size.getOrElse(0) { 0.0 },
                    height = size.getOrElse(1) { 0.0 },
                )
            },
        )
    }
}

/** 本机的一个目录或文件（本机目录选择器用）。 */
data class LocalDir(
    val name: String = "",
    val path: String = "",
) {
    companion object {
        fun fromJson(json: JsonObject): LocalDir = LocalDir(
            name = json.jsonString("name"),
            path = json.jsonString("path"),
        )
    }
}

/** `GET /api/localfs` 的响应。 */
data class LocalListing(
    val path: String = "",
    val parent: String = "",
    val dirs: List<LocalDir> = emptyList(),
    val files: List<LocalDir> = emptyList(),
    val places: List<LocalDir> = emptyList(),
) {
    companion object {
        fun fromJson(json: JsonObject): LocalListing = LocalListing(
            path = json.jsonString("path"),
            parent = json.jsonString("parent"),
            dirs = json.jsonObjectList("dirs").map(LocalDir::fromJson),
            files = json.jsonObjectList("files").map(LocalDir::fromJson),
            places = json.jsonObjectList("places").map(LocalDir::fromJson),
        )
    }
}

/** 一个可播放的画质，来自 `POST /api/video/session`。 */
data class VideoQuality(
    val type: String = "",
    val label: String = "",
    val url: String = "",
) {
    companion object {
        fun fromJson(json: JsonObject): VideoQuality = VideoQuality(
            type = json.jsonString("type"),
            label = json.jsonString("label"),
            url = json.jsonString("url"),
        )
    }
}

// --- 写操作 / 回收站 / 分享 / 离线下载 -------------------------------------

/** `GET /api/undo`：撤销栈状态。 */
data class UndoStatus(
    val depth: Int = 0,
    val label: String = "",
) {
    val canUndo: Boolean get() = depth > 0

    companion object {
        fun fromJson(json: JsonObject): UndoStatus = UndoStatus(
            depth = json.jsonInt("depth"),
            label = json.jsonString("label"),
        )
    }
}

/** `POST /api/undo`：被撤销的操作与撤销后的栈状态。 */
data class UndoResult(
    val undone: String = "",
    val depth: Int = 0,
    val label: String = "",
) {
    companion object {
        fun fromJson(json: JsonObject): UndoResult = UndoResult(
            undone = json.jsonString("undone"),
            depth = json.jsonInt("depth"),
            label = json.jsonString("label"),
        )
    }
}

/** 回收站里的一项：Go 把文件字段平铺在同一个对象里，再带 leftDays 与 id。 */
data class RecycledItem(
    val file: BngFile = BngFile(),
    val leftDays: Int = 0,
    val id: Long = 0,
) {
    companion object {
        fun fromJson(json: JsonObject): RecycledItem = RecycledItem(
            file = BngFile.fromJson(json),
            leftDays = json.jsonInt("leftDays"),
            id = json.jsonLong("id"),
        )
    }
}

/** 一个分享链接，来自 `GET /api/shares`。 */
data class ShareItem(
    val id: Long = 0,
    val link: String = "",
    val path: String = "",
    val status: Int = 0,
    val expires: Long = 0,
    val views: Int = 0,
    val created: Long = 0,
    val expired: Boolean = false,
) {
    companion object {
        fun fromJson(json: JsonObject): ShareItem = ShareItem(
            id = json.jsonLong("id"),
            link = json.jsonString("link"),
            path = json.jsonString("path"),
            status = json.jsonInt("status"),
            expires = json.jsonLong("expires"),
            views = json.jsonInt("views"),
            created = json.jsonLong("created"),
            expired = json.jsonBool("expired"),
        )
    }
}

/** `POST /api/share/open` 打开的别人的分享。 */
data class OpenedShare(
    val token: String = "",
    val link: String = "",
    val owner: String = "",
    val avatar: String = "",
    val created: Long = 0,
    val expires: Long = 0,
    val mine: Boolean = false,
    val files: List<BngFile> = emptyList(),
) {
    companion object {
        fun fromJson(json: JsonObject): OpenedShare = OpenedShare(
            token = json.jsonString("token"),
            link = json.jsonString("link"),
            owner = json.jsonString("owner"),
            avatar = json.jsonString("avatar"),
            created = json.jsonLong("created"),
            expires = json.jsonLong("expires"),
            mine = json.jsonBool("mine"),
            files = json.jsonObjectList("files").map(BngFile::fromJson),
        )
    }
}

/** 离线下载任务，来自 `GET /api/offline`。 */
data class OfflineTask(
    val id: Long = 0,
    val name: String = "",
    val source: String = "",
    val savePath: String = "",
    val size: Long = 0,
    val done: Long = 0,
    val status: Int = 0,
    val statusText: String = "",
    val created: Long = 0,
) {
    val progress: Double get() = if (size <= 0) 0.0 else (done.toDouble() / size).coerceIn(0.0, 1.0)

    companion object {
        fun fromJson(json: JsonObject): OfflineTask = OfflineTask(
            id = json.jsonLong("id"),
            name = json.jsonString("name"),
            source = json.jsonString("source"),
            savePath = json.jsonString("savePath"),
            size = json.jsonLong("size"),
            done = json.jsonLong("done"),
            status = json.jsonInt("status"),
            statusText = json.jsonString("statusText"),
            created = json.jsonLong("created"),
        )
    }
}

// --- 设置 -------------------------------------------------------------------

/**
 * 设置：保留 Go 核心读写的原始 JSON，界面按需读写其中的键。
 *
 * 和 Flutter 的 AppSettings 一样，保存时把 [raw] 整体 PATCH 回去，未知键
 * 不会丢失；新页面用 [withValue] 修改单个键即可。
 */
data class AppSettings(val raw: JsonObject = JsonObject(emptyMap())) {
    fun string(key: String, default: String = ""): String = raw.jsonString(key, default)
    fun int(key: String, default: Int = 0): Int = raw.jsonInt(key, default)
    fun bool(key: String, default: Boolean = false): Boolean = raw.jsonBool(key, default)

    fun withValue(key: String, value: JsonElement?): AppSettings {
        val next = raw.toMutableMap()
        if (value == null || value is JsonNull) next.remove(key) else next[key] = value
        return AppSettings(JsonObject(next))
    }

    val downloadDir: String get() = string("download_dir")
    val downloadTreeUri: String get() = string("download_tree_uri")
    val downloadTreeName: String get() = string("download_tree_name")
    val threads: Int get() = int("threads")
    val parallel: Int get() = int("parallel")

    /** 两个方向各自的同时任务数：缺键时回落到 [parallel]，再回落到后端的 2。 */
    val parallelDown: Int
        get() = int("parallel_download").takeIf { it > 0 }
            ?: parallel.takeIf { it > 0 }
            ?: 2

    val parallelUp: Int
        get() = int("parallel_upload").takeIf { it > 0 }
            ?: parallel.takeIf { it > 0 }
            ?: 2

    val upload: Int get() = int("upload")
    val previewMb: Int get() = int("preview_mb")
    val downLimit: Int get() = int("down_limit")
    val upLimit: Int get() = int("up_limit")
    val accentColor: String get() = string("accent_color")

    /** 缺键（旧设置文件）读成开启，与 Flutter 一致。 */
    val autoUpdate: Boolean get() = raw.jsonBoolOrTrue("auto_update")
    val updateUrl: String get() = string("update_url")
    val lowestOnCellular: Boolean get() = raw.jsonBoolOrTrue("lowest_on_cellular")
    val wifiOnly: Boolean get() = raw.jsonBoolOrTrue("wifi_only")
    val noBackupOnPowerSave: Boolean get() = raw.jsonBoolOrTrue("no_backup_on_power_save")

    /** `backup` 子对象；缺键时是空对象。 */
    val backup: JsonObject get() = raw.jsonObject("backup") ?: JsonObject(emptyMap())
    val backupAuto: Boolean get() = backup.jsonBool("auto")
    val backupInterval: Int get() = backup.jsonInt("interval")
    val backupEncrypt: Boolean get() = backup.jsonBool("encrypt")
    val backupDest: String get() = backup.jsonString("dest")

    companion object {
        fun fromJson(json: JsonObject): AppSettings = AppSettings(json)
    }
}

// --- 传输 -------------------------------------------------------------------

data class TransferTask(
    val id: Long = 0,
    val kind: String = "download",
    val state: String = "queued",
    val name: String = "",
    val remote: String = "",
    val local: String = "",
    val size: Long = 0,
    val done: Long = 0,
    val speed: Double = 0.0,
    val error: String = "",
    val retries: Int = 0,
    /** 加入队列的时间（RFC3339），未知为空串。 */
    val created: String = "",
    /** 结束（成功 / 失败 / 取消）的时间（RFC3339），未结束为空串。 */
    val finished: String = "",
) {
    val isDone: Boolean get() = state == "done"
    val isActive: Boolean get() = state == "running"
    val isQueued: Boolean get() = state == "queued"
    val isPaused: Boolean get() = state == "paused"
    val isFailed: Boolean get() = state == "failed"
    val isPending: Boolean get() = isActive || isQueued || isPaused
    val progress: Double get() = if (size <= 0) 0.0 else (done.toDouble() / size).coerceIn(0.0, 1.0)

    companion object {
        fun fromJson(json: JsonObject): TransferTask = TransferTask(
            id = json.jsonLong("id"),
            kind = json.jsonString("kind", "download"),
            state = json.jsonString("state", "queued"),
            name = json.jsonString("name"),
            remote = json.jsonString("remote"),
            local = json.jsonString("local"),
            size = json.jsonLong("size"),
            done = json.jsonLong("done"),
            speed = json.jsonDouble("speed"),
            // Go 的字段名是 err，Flutter 和这里都叫 error。
            error = json.jsonString("err"),
            retries = json.jsonInt("retries"),
            created = json.jsonString("created"),
            finished = json.jsonString("finished"),
        )
    }
}

data class TransferState(
    val tasks: List<TransferTask> = emptyList(),
    val down: Int = 0,
    val up: Int = 0,
    val queued: Int = 0,
    val speed: Double = 0.0,
    val downSpeed: Double = 0.0,
    val upSpeed: Double = 0.0,
    val threads: Int = 0,
    val uploadConns: Int = 0,
    val parallelDown: Int = 0,
    val parallelUp: Int = 0,
) {
    val active: Int get() = down + up
    val anyActive: Boolean get() = active > 0 || queued > 0

    companion object {
        fun fromJson(json: JsonObject): TransferState = TransferState(
            tasks = json.jsonObjectList("tasks").map(TransferTask::fromJson),
            down = json.jsonInt("down"),
            up = json.jsonInt("up"),
            queued = json.jsonInt("queued"),
            speed = json.jsonDouble("speed"),
            downSpeed = json.jsonDouble("down_speed"),
            upSpeed = json.jsonDouble("up_speed"),
            threads = json.jsonInt("threads"),
            uploadConns = json.jsonInt("upload_conns"),
            parallelDown = json.jsonInt("parallel_down"),
            parallelUp = json.jsonInt("parallel_up"),
        )
    }
}

// --- 查重 -------------------------------------------------------------------

/** 查重扫描进度，来自 Go 的 DedupProgress。 */
data class DedupProgress(
    val dir: String = "",
    val dirs: Int = 0,
    val files: Int = 0,
) {
    companion object {
        fun fromJson(json: JsonObject): DedupProgress = DedupProgress(
            dir = json.jsonString("dir"),
            dirs = json.jsonInt("dirs"),
            files = json.jsonInt("files"),
        )
    }
}

/** 查重的一组重复文件。 */
data class DedupGroup(
    val size: Long = 0,
    val md5: String = "",
    /** 删掉组内多余副本能释放的字节数。 */
    val reclaim: Long = 0,
    val files: List<BngFile> = emptyList(),
) {
    val key: String get() = "$size:$md5"

    companion object {
        fun fromJson(json: JsonObject): DedupGroup = DedupGroup(
            size = json.jsonLong("size"),
            md5 = json.jsonString("md5"),
            reclaim = json.jsonLong("reclaim"),
            files = json.jsonObjectList("files").map(BngFile::fromJson),
        )
    }
}

/** `GET /api/dedup` 与 SSE `dedup` 事件的响应。 */
data class DedupStatus(
    val running: Boolean = false,
    val progress: DedupProgress = DedupProgress(),
    val root: String = "/",
    val scannedAt: String = "",
    val dirs: Int = 0,
    val files: Int = 0,
    val skipped: Int = 0,
    val failed: Int = 0,
    val truncated: Boolean = false,
    val stale: Boolean = false,
    /** 当前结果来自本地缓存（本次启动后没有重新扫描）。 */
    val cached: Boolean = false,
    val groups: List<DedupGroup> = emptyList(),
    val reclaim: Long = 0,
) {
    companion object {
        fun fromJson(json: JsonObject): DedupStatus = DedupStatus(
            running = json.jsonBool("running"),
            progress = json.jsonObject("progress")?.let(DedupProgress::fromJson) ?: DedupProgress(),
            root = json.jsonString("root", "/"),
            scannedAt = json.jsonString("scannedAt"),
            dirs = json.jsonInt("dirs"),
            files = json.jsonInt("files"),
            skipped = json.jsonInt("skipped"),
            failed = json.jsonInt("failed"),
            truncated = json.jsonBool("truncated"),
            stale = json.jsonBool("stale"),
            cached = json.jsonBool("cached"),
            groups = json.jsonObjectList("groups").map(DedupGroup::fromJson),
            reclaim = json.jsonLong("reclaim"),
        )
    }
}

/** `POST /api/dedup/delete`：删除的文件数与删除后的查重状态。 */
data class DedupDeleteResult(
    val deleted: Int = 0,
    val status: DedupStatus = DedupStatus(),
) {
    companion object {
        fun fromJson(json: JsonObject): DedupDeleteResult = DedupDeleteResult(
            deleted = json.jsonInt("deleted"),
            status = json.jsonObject("status")?.let(DedupStatus::fromJson) ?: DedupStatus(),
        )
    }
}

// --- 更新 -------------------------------------------------------------------

/** `GET /api/updates/check` 的响应。 */
data class UpdateInfo(
    val current: String = "",
    val latest: String = "",
    val notes: String = "",
    val newer: Boolean = false,
    val canInstall: Boolean = false,
    /** 本次检查使用的更新 feed（设置里的 update_url 或构建时内置的默认值）。 */
    val feed: String = "",
    val url: String = "",
) {
    companion object {
        fun fromJson(json: JsonObject): UpdateInfo = UpdateInfo(
            current = json.jsonString("current"),
            latest = json.jsonString("latest"),
            notes = json.jsonString("notes"),
            newer = json.jsonBool("newer"),
            canInstall = json.jsonBool("canInstall"),
            feed = json.jsonString("feed"),
            url = json.jsonString("url"),
        )
    }
}

// --- 备份 -------------------------------------------------------------------

data class BackupProgress(
    val folder: String = "",
    val file: String = "",
    val remote: String = "",
    val done: Long = 0,
    val total: Long = 0,
    val files: Int = 0,
    val uploaded: Int = 0,
    val skipped: Int = 0,
    val failed: Int = 0,
    val encrypted: Boolean = false,
    val phase: String = "",
    val note: String = "",
) {
    val fileProgress: Double get() = if (total <= 0) 0.0 else (done.toDouble() / total).coerceIn(0.0, 1.0)

    companion object {
        fun fromJson(json: JsonObject): BackupProgress = BackupProgress(
            folder = json.jsonString("folder"),
            file = json.jsonString("file"),
            remote = json.jsonString("remote"),
            done = json.jsonLong("done"),
            total = json.jsonLong("total"),
            files = json.jsonInt("files"),
            uploaded = json.jsonInt("uploaded"),
            skipped = json.jsonInt("skipped"),
            failed = json.jsonInt("failed"),
            encrypted = json.jsonBool("encrypted"),
            phase = json.jsonString("phase"),
            note = json.jsonString("note"),
        )
    }
}

/** 备份里正在上传（或已暂停/取消）的一个文件，对应 Go 的 BackupFile。 */
data class BackupFileProgress(
    val folder: String = "",
    val file: String = "",
    val remote: String = "",
    val done: Long = 0,
    val total: Long = 0,
    val speed: Double = 0.0,
    val encrypted: Boolean = false,
    val state: String = "",
    val note: String = "",
) {
    val progress: Double get() = if (total <= 0) 0.0 else (done.toDouble() / total).coerceIn(0.0, 1.0)

    /** 只给文件名：file 是相对路径，为空时用 remote 兜底。 */
    val name: String
        get() {
            val path = file.ifEmpty { remote }
            if (path.isEmpty()) return ""
            val cut = path.lastIndexOfAny(charArrayOf('/', '\\'))
            return if (cut < 0) path else path.substring(cut + 1)
        }

    companion object {
        fun fromJson(json: JsonObject): BackupFileProgress = BackupFileProgress(
            folder = json.jsonString("folder"),
            file = json.jsonString("file"),
            remote = json.jsonString("remote"),
            done = json.jsonLong("done"),
            total = json.jsonLong("total"),
            speed = json.jsonDouble("speed"),
            encrypted = json.jsonBool("encrypted"),
            state = json.jsonString("state"),
            note = json.jsonString("note"),
        )
    }
}

data class BackupKey(
    val id: String = "",
    val name: String = "",
    val email: String = "",
    /** 完整的大写十六进制指纹（Go 为 Android 新增；Flutter 忽略此字段）。 */
    val fingerprint: String = "",
    /** 用户在本机给这把密钥起的名称；空串表示继续显示密钥自带的 User ID。 */
    val label: String = "",
    /** false 表示用户明确不信任这把密钥。 */
    val trusted: Boolean = true,
    /** false 表示这把密钥不能用于签名（例如缺少私钥）。 */
    val canSign: Boolean = true,
    /** 是否为当前选中的签名密钥。 */
    val selected: Boolean = false,
) {
    /** 指纹后 8 位，与 Android 界面显示的一致；没有指纹时是空串。 */
    val shortFingerprint: String get() = fingerprint.takeLast(8)

    /**
     * 界面标题：优先用户设置名称，其次密钥自带的 name / email，最后短密钥 ID。
     */
    val displayTitle: String
        get() = label.trim()
            .ifEmpty { name.trim() }
            .ifEmpty { email.trim() }
            .ifEmpty { shortFingerprint }
            .ifEmpty { id }

    /**
     * 界面展示的 "Name <email>"。Go 核心返回的 name 可能已经是完整 User ID
     * （如 "Alice <alice@example.com>"），这时不再重复拼接 email。
     */
    val userIdDisplay: String
        get() {
            val userName = name.trim()
            val userEmail = email.trim()
            return when {
                userName.isBlank() -> userEmail
                userEmail.isBlank() -> userName
                userName.contains('<') && userName.endsWith('>') -> userName
                else -> "$userName <$userEmail>"
            }
        }

    companion object {
        fun fromJson(json: JsonObject): BackupKey = BackupKey(
            id = json.jsonString("id"),
            name = json.jsonString("name"),
            email = json.jsonString("email"),
            fingerprint = json.jsonString("fingerprint"),
            label = json.jsonString("label"),
            trusted = json.jsonBoolOrTrue("trusted"),
            canSign = json.jsonBoolOrTrue("canSign"),
            selected = json.jsonBool("selected"),
        )
    }
}

/**
 * 备份的一个文件夹，对应 Go 的 backup.Folder。
 *
 * [remote] 为空表示用 [local] 的目录名；[dest] 为空表示跟随设置里的全局目标；
 * [encrypt] 为 null 表示跟随全局加密开关（false 才是明确不加密）。
 * [deleteRemoved] 为 true 时，Go 核心会先比对本地备份状态数据库与云端列表，
 * 再删除本地已不存在的云端文件。
 */
data class BackupFolder(
    val local: String = "",
    val remote: String = "",
    val dest: String = "",
    val encrypt: Boolean? = null,
    val deleteRemoved: Boolean = false,
) {
    fun toJson(): JsonObject = buildJsonObject {
        put("local", local)
        if (remote.isNotEmpty()) put("remote", remote)
        if (dest.isNotEmpty()) put("dest", dest)
        encrypt?.let { put("encrypt", it) }
        // 只在开启时写，和 Go 的 `delete_removed,omitempty` 一致。
        if (deleteRemoved) put("delete_removed", true)
    }

    companion object {
        fun fromJson(json: JsonObject): BackupFolder = BackupFolder(
            local = json.jsonString("local"),
            remote = json.jsonString("remote"),
            dest = json.jsonString("dest"),
            encrypt = if (json["encrypt"] == null || json["encrypt"] is JsonNull) {
                null
            } else {
                json.jsonBool("encrypt")
            },
            deleteRemoved = json.jsonBool("delete_removed"),
        )
    }
}

/** `POST /api/backup/keys/generate`：新生成的公钥文本与最新备份状态。 */
data class BackupKeyPair(
    val public: String = "",
    val status: BackupStatus = BackupStatus(),
) {
    companion object {
        fun fromJson(json: JsonObject): BackupKeyPair = BackupKeyPair(
            public = json.jsonString("public"),
            status = json.jsonObject("status")?.let(BackupStatus::fromJson) ?: BackupStatus(),
        )
    }
}

/**
 * 备份冲突：本地文件与网盘上同名但内容/时间不同的副本。界面通过 SSE
 * `backup-conflicts` 事件收到它，再用 `POST /api/backup/conflicts` 回答。
 */
data class BackupConflict(
    val folder: String = "",
    val local: String = "",
    val rel: String = "",
    val remote: String = "",
    val localSize: Long = 0,
    val remoteSize: Long = 0,
    val localMod: String = "",
    val remoteMod: String = "",
    /** 本机文件创建时间（RFC 3339），平台不提供时为空串。 */
    val localCreated: String = "",
    /** 云端副本创建时间（RFC 3339），网盘不提供时为空串。 */
    val remoteCreated: String = "",
    val localMd5: String = "",
    val remoteMd5: String = "",
    val encrypted: Boolean = false,
) {
    /** 两边 MD5 一致（内容完全一样）；加密备份时云端是密文，不提示相同。 */
    val sameMd5: Boolean
        get() = !encrypted &&
            localMd5.isNotEmpty() &&
            remoteMd5.isNotEmpty() &&
            localMd5.equals(remoteMd5, ignoreCase = true)

    companion object {
        fun fromJson(json: JsonObject): BackupConflict = BackupConflict(
            folder = json.jsonString("folder"),
            local = json.jsonString("local"),
            rel = json.jsonString("rel"),
            remote = json.jsonString("remote"),
            localSize = json.jsonLong("localSize"),
            remoteSize = json.jsonLong("remoteSize"),
            localMod = json.jsonString("localMod"),
            remoteMod = json.jsonString("remoteMod"),
            localCreated = json.jsonString("localCreated"),
            remoteCreated = json.jsonString("remoteCreated"),
            localMd5 = json.jsonString("localMd5"),
            remoteMd5 = json.jsonString("remoteMd5"),
            encrypted = json.jsonBool("encrypted"),
        )
    }
}

/** `/api/backup` 与 SSE `backup` 事件的响应。 */
data class BackupStatus(
    val running: Boolean = false,
    val paused: Boolean = false,
    val phase: String = "",
    val note: String = "",
    val phaseSeconds: Int = 0,
    /** Bytes per second summed over the files currently uploading; 0 when idle. */
    val uploadSpeed: Double = 0.0,
    val progress: BackupProgress = BackupProgress(),
    val files: List<BackupFileProgress> = emptyList(),
    val plan: Int = 0,
    val remaining: Int = 0,
    /**
     * 当前所有正在上传的备份文件聚合上传速度（字节/秒），由 Go 核心按滑动
     * 窗口统计；0 表示还没有可用的速度（扫描/比对阶段或旧核心）。
     */
    val speed: Double = 0.0,
    val lastRun: String = "",
    val uploaded: Int = 0,
    val skipped: Int = 0,
    val failed: Int = 0,
    /** 上一轮从云端删除的文件数（仅开启了 delete_removed 的文件夹）。 */
    val deleted: Int = 0,
    /** Local bytes uploaded by the last run (the plaintext size). */
    val bytes: Long = 0,
    val lastError: String = "",
    val errors: List<String> = emptyList(),
    val conflicts: Int = 0,
    /**
     * 正在挂起等待用户选择的冲突（Go `pendingConflicts`）；未在等待冲突时为空。
     * 界面重新打开 / 从后台回来时用它恢复冲突弹窗，而不必依赖只收到一次的
     * `backup-conflicts` SSE 事件。
     */
    val pendingConflicts: List<BackupConflict> = emptyList(),
    /** 上述挂起冲突所属的运行 ID（Go `conflictRunId`）；没有挂起冲突时为 0。 */
    val conflictRunId: Long = 0L,
    val nextRun: String = "",
    val autoBlocked: String = "",
    val entries: Int = 0,
    val passSet: Boolean = false,
    val recipients: List<BackupKey> = emptyList(),
    val signer: BackupKey? = null,
    /** 已导入的全部签名密钥；空列表时仍可由 [signer] 兼容旧核心。 */
    val signers: List<BackupKey> = emptyList(),
) {
    companion object {
        fun fromJson(json: JsonObject): BackupStatus {
            val signer = json.jsonObject("signer")?.let(BackupKey::fromJson)
            val signersJson = json["signers"]
            return BackupStatus(
                running = json.jsonBool("running"),
                paused = json.jsonBool("paused"),
                // phase / note 在后端 BackupStatus 顶层，不在 progress 里。
                phase = json.jsonString("phase"),
                note = json.jsonString("note"),
                phaseSeconds = json.jsonInt("phaseSeconds"),
                uploadSpeed = json.jsonDouble("uploadSpeed"),
                progress = json.jsonObject("progress")?.let(BackupProgress::fromJson) ?: BackupProgress(),
                files = json.jsonObjectList("files").map(BackupFileProgress::fromJson),
                plan = json.jsonInt("plan"),
                remaining = json.jsonInt("remaining"),
                speed = json.jsonDouble("speed"),
                lastRun = json.jsonString("lastRun"),
                uploaded = json.jsonInt("uploaded"),
                skipped = json.jsonInt("skipped"),
                failed = json.jsonInt("failed"),
                deleted = json.jsonInt("deleted"),
                bytes = json.jsonLong("bytes"),
                lastError = json.jsonString("lastError"),
                errors = json.jsonStringList("errors"),
                conflicts = json.jsonInt("conflicts"),
                pendingConflicts = json.jsonObjectList("pendingConflicts").map(BackupConflict::fromJson),
                conflictRunId = json.jsonLong("conflictRunId"),
                nextRun = json.jsonString("nextRun"),
                autoBlocked = json.jsonString("autoBlocked"),
                entries = json.jsonInt("entries"),
                passSet = json.jsonBool("passSet"),
                recipients = json.jsonObjectList("recipients").map(BackupKey::fromJson),
                signer = signer,
                signers = if (signersJson is JsonArray) {
                    json.jsonObjectList("signers").map(BackupKey::fromJson)
                } else {
                    listOfNotNull(signer)
                },
            )
        }
    }
}

// --- SSE 事件负载 -----------------------------------------------------------

/** SSE `notice` 事件：界面 toast；level 是 info / done / warning / error。 */
data class Notice(
    val level: String = "",
    val text: String = "",
) {
    val isError: Boolean get() = level == "error"
    val isWarning: Boolean get() = level == "warning"
    val isDone: Boolean get() = level == "done"

    companion object {
        fun fromJson(json: JsonObject): Notice = Notice(
            level = json.jsonString("level"),
            text = json.jsonString("text"),
        )
    }
}

/** SSE `update` 事件：更新包下载进度（0..1），完成时带 file。 */
data class UpdateProgress(
    val progress: Double = 0.0,
    val file: String = "",
) {
    val done: Boolean get() = file.isNotEmpty() || progress >= 1.0

    companion object {
        fun fromJson(json: JsonObject): UpdateProgress = UpdateProgress(
            progress = json.jsonDouble("progress"),
            file = json.jsonString("file"),
        )
    }
}

/** SSE `backup-conflicts` 事件：等待界面回答的冲突列表。 */
data class BackupConflictsEvent(
    val runId: Long = 0,
    val conflicts: List<BackupConflict> = emptyList(),
) {
    companion object {
        fun fromJson(json: JsonObject): BackupConflictsEvent = BackupConflictsEvent(
            runId = json.jsonLong("runId"),
            conflicts = json.jsonObjectList("conflicts").map(BackupConflict::fromJson),
        )
    }
}

/**
 * One probe measurement's result, as `settings.tune.result` stores it.
 *
 * Only the fields the 自动优化传输 card shows are decoded; the probe's raw
 * samples stay in settings.json for the desktop app.
 */
data class TuneResultSummary(
    val version: Int = 0,
    val file: String = "",
    val size: Long = 0,
    /** RFC 3339 time the measurement ran (Go's `time.Time`). */
    val at: String = "",
) {
    companion object {
        fun fromJson(json: JsonObject): TuneResultSummary = TuneResultSummary(
            version = json.jsonInt("version"),
            file = json.jsonString("file"),
            size = json.jsonLong("size"),
            at = json.jsonString("at"),
        )
    }
}

/** `settings.tune`: the account membership a measurement was made for, and the result. */
data class TuneRecord(
    val vip: Int = 0,
    val result: TuneResultSummary? = null,
) {
    companion object {
        fun fromJson(json: JsonObject): TuneRecord = TuneRecord(
            vip = json.jsonInt("vip"),
            result = json.jsonObject("result")?.let(TuneResultSummary::fromJson),
        )
    }
}

/** The transfer plan in force, as Go's `/api/tune` reports it. */
data class TuneConfig(
    val threads: Int = 0,
    val parallel: Int = 0,
    val upload: Int = 0,
    val block: Long = 0,
    val ahead: Int = 0,
    /** Download hosts, fastest first. */
    val hosts: List<String> = emptyList(),
) {
    companion object {
        fun fromJson(json: JsonObject): TuneConfig = TuneConfig(
            threads = json.jsonInt("threads"),
            parallel = json.jsonInt("parallel"),
            upload = json.jsonInt("upload"),
            block = json.jsonLong("block"),
            ahead = json.jsonInt("ahead"),
            hosts = json.jsonStringList("hosts"),
        )
    }
}

/**
 * `GET /api/tune` and SSE `tune`: the 自动优化传输 card's whole state.
 *
 * `auto`/`measured`/`config` describe the plan in force (which can be the
 * legacy manual numbers before the first measurement); `running`, `stage` and
 * `error` describe the probe under way or its last outcome; `bestHost`,
 * `speed` and `record` summarise the last measurement.
 */
data class TuneStatus(
    val running: Boolean = false,
    val stage: String = "",
    val error: String = "",
    val auto: Boolean = false,
    val measured: Boolean = false,
    val vip: Int = 0,
    val config: TuneConfig = TuneConfig(),
    val bestHost: String = "",
    /** Measured download speed together in bytes a second; 0 when unmeasured. */
    val speed: Double = 0.0,
    val record: TuneRecord? = null,
    val startedAt: String = "",
    val finishedAt: String = "",
) {
    companion object {
        fun fromJson(json: JsonObject): TuneStatus = TuneStatus(
            running = json.jsonBool("running"),
            stage = json.jsonString("stage"),
            error = json.jsonString("error"),
            auto = json.jsonBool("auto"),
            measured = json.jsonBool("measured"),
            vip = json.jsonInt("vip"),
            config = json.jsonObject("config")?.let(TuneConfig::fromJson) ?: TuneConfig(),
            bestHost = json.jsonString("best_host"),
            speed = json.jsonDouble("speed"),
            record = json.jsonObject("record")?.let(TuneRecord::fromJson),
            startedAt = json.jsonString("started_at"),
            finishedAt = json.jsonString("finished_at"),
        )
    }
}

/**
 * Go 核心会发出的全部 SSE 事件名（`internal/service` 的 publish 调用）：
 * status、index、settings、backup、backup-conflicts、transfers、undo、dedup、
 * update、notice、tune。数据都是 JSON 对象（Go 的 writeSSE 直接编码 struct /
 * map），不是嵌套的 JSON 字符串。
 */
object BngEventTypes {
    const val STATUS = "status"
    const val INDEX = "index"
    const val SETTINGS = "settings"
    const val BACKUP = "backup"
    const val BACKUP_CONFLICTS = "backup-conflicts"
    const val TRANSFERS = "transfers"
    const val UNDO = "undo"
    const val DEDUP = "dedup"
    const val UPDATE = "update"
    const val NOTICE = "notice"
    const val TUNE = "tune"

    /** SSE 规范里没有 event 字段时的默认类型。 */
    const val MESSAGE = "message"

    val all: Set<String> = setOf(
        STATUS, INDEX, SETTINGS, BACKUP, BACKUP_CONFLICTS,
        TRANSFERS, UNDO, DEDUP, UPDATE, NOTICE, TUNE,
    )

    fun isKnown(type: String): Boolean = type in all
}

/** SSE 事件。type 是 Go 的 event: 字段，缺省是 "message"；data 解析成对象。 */
data class BngEvent(
    val type: String,
    val data: JsonObject = JsonObject(emptyMap()),
) {
    /** `status` 事件：完整核心状态（首帧必发）。 */
    fun status(): CoreStatus = CoreStatus.fromJson(data)

    /** `index` 事件：目录索引状态（首帧必发）。 */
    fun indexStatus(): IndexStatus = IndexStatus.fromJson(data)

    /** `settings` 事件：更新后的设置原文（snake_case 键）。 */
    fun settings(): AppSettings = AppSettings.fromJson(data)

    /** `backup` 事件：备份页状态。 */
    fun backupStatus(): BackupStatus = BackupStatus.fromJson(data)

    /** `backup-conflicts` 事件：等待界面回答的冲突。 */
    fun backupConflicts(): BackupConflictsEvent = BackupConflictsEvent.fromJson(data)

    /** `transfers` 事件：传输队列。 */
    fun transferState(): TransferState = TransferState.fromJson(data)

    /** `undo` 事件：撤销栈状态（只有 depth 与 label，没有 undone）。 */
    fun undoStatus(): UndoStatus = UndoStatus.fromJson(data)

    /** `dedup` 事件：查重页状态。 */
    fun dedupStatus(): DedupStatus = DedupStatus.fromJson(data)

    /** `update` 事件：更新包下载进度。 */
    fun updateProgress(): UpdateProgress = UpdateProgress.fromJson(data)

    /** `notice` 事件：要弹出的提示。 */
    fun notice(): Notice = Notice.fromJson(data)

    /** `tune` 事件：自动优化传输的状态与当前生效参数。 */
    fun tuneStatus(): TuneStatus = TuneStatus.fromJson(data)
}

/** 本机 API 返回的错误（非 2xx）或连接错误（statusCode 为 0）。 */
class BngApiException(
    message: String,
    val statusCode: Int = 0,
    cause: Throwable? = null,
) : Exception(message, cause)
