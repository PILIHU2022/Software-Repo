package com.pengstem.baidunetgo.goapi

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.time.Duration
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.Call
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/**
 * 与 Go 核心本机 HTTP/JSON + SSE 接口通信的客户端，对应 Flutter 的
 * `flutter/lib/core/api.dart`。
 *
 * 端口与令牌由 [GoCore.start] 给出：[GoCoreEndpoint] 注入后每个请求带
 * `X-BNG-Token`，[mediaUrl] 生成可直接给图片 / 播放器使用的带 token 地址。
 * 非 2xx 响应抛 [BngApiException]（带 HTTP 状态码与后端的 error 文本），连不上
 * 本机端口时也抛同一种异常（statusCode 为 0）。
 *
 * 已覆盖 Go 核心 webapi 的全部现有端点；通用 [get] / [post] / [patch] 仍可
 * 用于后续新增路由或特殊请求。
 */
class BngApi(
    val endpoint: GoCoreEndpoint,
    baseClient: OkHttpClient = defaultClient(),
) {
    private val client: OkHttpClient = baseClient

    /**
     * SSE 专用客户端：读超时关掉，否则 20 秒一次的 keep-alive 之间会被默认
     * 读超时切断。其余连接池 / 调度器与 [baseClient] 共享。
     */
    private val streamClient: OkHttpClient = baseClient.newBuilder()
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .callTimeout(0, TimeUnit.MILLISECONDS)
        .build()

    /** 把 /api 路径拼成完整地址，可附带查询参数。 */
    fun url(path: String, query: Map<String, String> = emptyMap()): HttpUrl {
        val builder = ("${endpoint.baseUrl}$path").toHttpUrl().newBuilder()
        query.forEach { (key, value) -> builder.addQueryParameter(key, value) }
        return builder.build()
    }

    /** 媒体地址（缩略图、预览、视频流）带令牌查询参数。 */
    fun mediaUrl(path: String, query: Map<String, String> = emptyMap()): String =
        endpoint.mediaUrl(path, query)

    // --- 通用请求 -----------------------------------------------------------

    suspend fun get(
        path: String,
        query: Map<String, String> = emptyMap(),
        timeout: Duration = GET_TIMEOUT,
    ): JsonElement? = execute("GET", path, query, body = null, timeout = timeout)

    suspend fun post(
        path: String,
        body: JsonElement? = null,
        query: Map<String, String> = emptyMap(),
        timeout: Duration = MUTATION_TIMEOUT,
    ): JsonElement? = execute("POST", path, query, body = body ?: JsonObject(emptyMap()), timeout = timeout)

    suspend fun patch(
        path: String,
        body: JsonElement? = null,
        query: Map<String, String> = emptyMap(),
        timeout: Duration = MUTATION_TIMEOUT,
    ): JsonElement? = execute("PATCH", path, query, body = body ?: JsonObject(emptyMap()), timeout = timeout)

    /**
     * GET 原始字节（PDF 页图片等）。非 2xx 仍抛 [BngApiException]：错误体按
     * JSON 的 `error` 字段或纯文本解析，与 [get] 一致。
     */
    suspend fun getBytes(
        path: String,
        query: Map<String, String> = emptyMap(),
        timeout: Duration = GET_TIMEOUT,
    ): ByteArray = withContext(Dispatchers.IO) {
        val request = Request.Builder()
            .url(url(path, query))
            .header("X-BNG-Token", endpoint.token)
            .get()
            .build()
        val call = client.newCall(request)
        call.timeout().timeout(timeout.inWholeMilliseconds, TimeUnit.MILLISECONDS)
        try {
            call.execute().use { response ->
                if (!response.isSuccessful) throw errorFrom(response.code, response.body.string())
                response.body.bytes()
            }
        } catch (e: BngApiException) {
            throw e
        } catch (e: IOException) {
            throw BngApiException(
                "无法连接本机核心：${e.message ?: e.javaClass.simpleName}",
                statusCode = 0,
                cause = e,
            )
        }
    }

    private suspend fun execute(
        verb: String,
        path: String,
        query: Map<String, String>,
        body: JsonElement?,
        timeout: Duration,
    ): JsonElement? = withContext(Dispatchers.IO) {
        val request = Request.Builder()
            .url(url(path, query))
            .header("X-BNG-Token", endpoint.token)
            .apply {
                when (verb) {
                    "GET" -> get()
                    else -> method(verb, (body ?: JsonObject(emptyMap())).toString().toRequestBody(JSON_MEDIA_TYPE))
                }
            }
            .build()
        val call = client.newCall(request)
        call.timeout().timeout(timeout.inWholeMilliseconds, TimeUnit.MILLISECONDS)
        try {
            call.execute().use { response ->
                val text = response.body.string()
                if (!response.isSuccessful) throw errorFrom(response.code, text)
                decode(text, response.code)
            }
        } catch (e: BngApiException) {
            throw e
        } catch (e: IOException) {
            throw BngApiException(
                "无法连接本机核心：${e.message ?: e.javaClass.simpleName}",
                statusCode = 0,
                cause = e,
            )
        }
    }

    private fun decode(text: String, statusCode: Int): JsonElement? {
        if (text.isBlank()) return null
        return try {
            BngJson.parseToJsonElement(text)
        } catch (e: SerializationException) {
            throw BngApiException("响应不是有效的 JSON：${e.message}", statusCode, e)
        } catch (e: IllegalArgumentException) {
            throw BngApiException("响应不是有效的 JSON：${e.message}", statusCode, e)
        }
    }

    private fun errorFrom(statusCode: Int, text: String): BngApiException {
        val parsed = try {
            BngJson.parseToJsonElement(text) as? JsonObject
        } catch (_: Exception) {
            null
        }
        val message = parsed?.jsonString("error").orEmpty()
            .ifBlank { text.trim() }
            .ifBlank { "请求失败（HTTP $statusCode）" }
        return BngApiException(message, statusCode)
    }

    // --- 强类型基础接口 -----------------------------------------------------

    /** `GET /api/ping`，不需要令牌。 */
    suspend fun ping(): PingInfo = PingInfo.fromJson(asJsonObject(get("/api/ping")))

    suspend fun status(): CoreStatus = CoreStatus.fromJson(asJsonObject(get("/api/status")))

    /** `GET /api/user`：Go 的 handler 与 `/api/status` 返回同一个 Status 对象。 */
    suspend fun user(): CoreStatus = CoreStatus.fromJson(asJsonObject(get("/api/user")))

    /** 当前登录账号；未登录或后端没带 user 时为 null。 */
    suspend fun userInfo(): UserInfo? = user().user

    /**
     * `GET /api/login/qr`：取二维码。Go 返回的是 JSON，`image` 是 PNG 的
     * Base64 文本（不是图片流），`created` 是生成时间；用
     * [QrLogin.imageBytes] 转成图片字节。
     */
    suspend fun startQrLogin(): QrLogin = QrLogin.fromJson(asJsonObject(get("/api/login/qr")))

    /**
     * `POST /api/login/qr/poll`：轮询一次二维码状态。
     *
     * `confirmed` 时 Go 已经在响应前完成登录，[QrPollResult.status] 是最新
     * 核心状态；`confirmed` / `expired` 后停止轮询，其余继续
     * （见 [QrLoginState.keepsPolling]）。
     */
    suspend fun pollQrLogin(): QrPollResult =
        QrPollResult.fromJson(asJsonObject(post("/api/login/qr/poll")))

    suspend fun signInCookie(cookie: String): CoreStatus = CoreStatus.fromJson(
        asJsonObject(post("/api/login/cookie", buildJsonObject { put("cookie", cookie) })),
    )

    suspend fun signInFake(): CoreStatus =
        CoreStatus.fromJson(asJsonObject(post("/api/login/fake")))

    suspend fun signOut(): CoreStatus =
        CoreStatus.fromJson(asJsonObject(post("/api/logout")))

    suspend fun settings(): AppSettings =
        AppSettings.fromJson(asJsonObject(get("/api/settings")))

    suspend fun saveSettings(next: AppSettings): AppSettings =
        AppSettings.fromJson(asJsonObject(patch("/api/settings", next.raw)))

    /** 把设备当前的网络 / 省电状态上报给核心，供自动备份判断是否跳过。 */
    suspend fun setNetworkState(metered: Boolean, powerSave: Boolean): NetworkState =
        NetworkState.fromJson(
            asJsonObject(
                post(
                    "/api/network",
                    buildJsonObject {
                        put("metered", metered)
                        put("powerSave", powerSave)
                    },
                ),
            ),
        )

    /** `GET /api/network`：核心记住的上报状态。 */
    suspend fun networkState(): NetworkState =
        NetworkState.fromJson(asJsonObject(get("/api/network")))

    suspend fun list(
        dir: String = "/",
        by: String = "name",
        desc: Boolean = false,
    ): List<BngFile> {
        val json = asJsonObject(
            get(
                "/api/list",
                query = mapOf("dir" to dir, "by" to by, "desc" to if (desc) "1" else "0"),
            ),
        )
        return json.jsonObjectList("files").map(BngFile::fromJson)
    }

    suspend fun search(dir: String, q: String): SearchOutcome =
        SearchOutcome.fromJson(
            asJsonObject(get("/api/search", query = mapOf("dir" to dir, "q" to q))),
        )

    // --- 索引 / 预览 / PDF / 本机目录 / 视频 ---------------------------------

    /** `GET /api/index`：搜索缓存（目录索引）的状态。 */
    suspend fun indexStatus(): IndexStatus =
        IndexStatus.fromJson(asJsonObject(get("/api/index")))

    /** `POST /api/index`：强制重建目录索引（后台抓取，立即返回当前状态）。 */
    suspend fun refreshIndex(): IndexStatus =
        IndexStatus.fromJson(asJsonObject(post("/api/index")))

    /** `GET /api/detail`：按完整网盘路径取一个条目。 */
    suspend fun detail(path: String): BngFile =
        BngFile.fromJson(asJsonObject(get("/api/detail", query = mapOf("path" to path))))

    /** `GET /api/preview`：图片 / 视频 / 音频给流地址，文本直接给内容。 */
    suspend fun preview(path: String): PreviewInfo =
        PreviewInfo.fromJson(asJsonObject(get("/api/preview", query = mapOf("path" to path))))

    /** `GET /api/preview/progress`：轮询最近一次预览的下载 / 解析进度，不会触发下载。 */
    suspend fun previewProgress(path: String): PreviewProgress =
        PreviewProgress.fromJson(
            asJsonObject(get("/api/preview/progress", query = mapOf("path" to path))),
            path = path,
        )

    /** `GET /api/localfs`：本机目录列表；[files] 为 true 时连文件一起列出。 */
    suspend fun localfs(path: String = "", files: Boolean = false): LocalListing =
        LocalListing.fromJson(
            asJsonObject(
                get(
                    "/api/localfs",
                    query = buildMap<String, String> {
                        put("path", path)
                        if (files) put("files", "1")
                    },
                ),
            ),
        )

    /** `GET /api/pdf/info`：Go 会先下载整份 PDF 再交给 PDFium，最多等 2 分钟。 */
    suspend fun pdfInfo(path: String): PdfDoc =
        PdfDoc.fromJson(
            asJsonObject(
                get(
                    "/api/pdf/info",
                    query = mapOf("path" to path),
                    timeout = PDF_TIMEOUT,
                ),
            ),
        )

    /** `GET /api/pdf/page` 的图片地址（带 token），可交给图片加载器直接读。 */
    fun pdfPageUrl(path: String, index: Int = 0, width: Int = 1200): String =
        mediaUrl(
            "/api/pdf/page",
            mapOf(
                "path" to path,
                "index" to index.toString(),
                "width" to width.toString(),
            ),
        )

    /** `GET /api/pdf/page` 的原始 PNG 字节，供不按 URL 取图的调用方使用。 */
    suspend fun pdfPage(path: String, index: Int = 0, width: Int = 1200): ByteArray =
        getBytes(
            "/api/pdf/page",
            query = mapOf(
                "path" to path,
                "index" to index.toString(),
                "width" to width.toString(),
            ),
            timeout = PDF_TIMEOUT,
        )

    /** `POST /api/video/session`：注册视频流并返回可选画质。 */
    suspend fun videoSession(path: String): List<VideoQuality> =
        asJsonObject(post("/api/video/session", buildJsonObject { put("path", path) }))
            .jsonObjectList("qualities")
            .map(VideoQuality::fromJson)

    // --- 文件写操作 / 撤销 / 冲突 ---------------------------------------------

    suspend fun mkdir(dir: String, name: String): OkResult =
        OkResult.fromJson(
            asJsonObject(
                post(
                    "/api/mkdir",
                    buildJsonObject {
                        put("dir", dir)
                        put("name", name)
                    },
                ),
            ),
        )

    suspend fun rename(path: String, name: String): OkResult =
        OkResult.fromJson(
            asJsonObject(
                post(
                    "/api/rename",
                    buildJsonObject {
                        put("path", path)
                        put("name", name)
                    },
                ),
            ),
        )

    suspend fun move(
        paths: List<String>,
        dir: String,
        conflict: String = "rename",
    ): OkResult = pathsOperation("/api/move", paths, dir, conflict)

    suspend fun copy(
        paths: List<String>,
        dir: String,
        conflict: String = "rename",
    ): OkResult = pathsOperation("/api/copy", paths, dir, conflict)

    private suspend fun pathsOperation(
        path: String,
        paths: List<String>,
        dir: String,
        conflict: String,
    ): OkResult = OkResult.fromJson(
        asJsonObject(
            post(
                path,
                buildJsonObject {
                    put("paths", stringArray(paths))
                    put("dir", dir)
                    put("conflict", conflict)
                },
            ),
        ),
    )

    suspend fun delete(paths: List<String>): OkResult =
        OkResult.fromJson(
            asJsonObject(
                post("/api/delete", buildJsonObject { put("paths", stringArray(paths)) }),
            ),
        )

    /** `GET /api/undo`：当前可撤销的步数与下一项名称。 */
    suspend fun undoStatus(): UndoStatus =
        UndoStatus.fromJson(asJsonObject(get("/api/undo")))

    /** `POST /api/undo`：撤销最近一步，返回被撤销的操作与新的栈状态。 */
    suspend fun undo(): UndoResult =
        UndoResult.fromJson(asJsonObject(post("/api/undo")))

    /** `POST /api/conflicts`：目标目录里已经存在的同名项。 */
    suspend fun conflicts(dir: String, names: List<String>): List<String> =
        asJsonObject(
            post(
                "/api/conflicts",
                buildJsonObject {
                    put("dir", dir)
                    put("names", stringArray(names))
                },
            ),
        ).jsonStringList("conflicts")

    // --- 回收站 ---------------------------------------------------------------

    /** `GET /api/recycle`：回收站条目（Go 把文件字段平铺，再带 leftDays 与 id）。 */
    suspend fun recycle(): List<RecycledItem> =
        asJsonObject(get("/api/recycle"))
            .jsonObjectList("items")
            .map(RecycledItem::fromJson)

    suspend fun restoreRecycle(ids: List<Long>): OkResult =
        OkResult.fromJson(
            asJsonObject(
                post("/api/recycle/restore", buildJsonObject { put("ids", longArray(ids)) }),
            ),
        )

    suspend fun purgeRecycle(ids: List<Long>): OkResult =
        OkResult.fromJson(
            asJsonObject(
                post("/api/recycle/purge", buildJsonObject { put("ids", longArray(ids)) }),
            ),
        )

    suspend fun emptyRecycle(): OkResult =
        OkResult.fromJson(asJsonObject(post("/api/recycle/empty")))

    // --- 分享 -----------------------------------------------------------------

    /** `GET /api/shares`：账号的分享链接。 */
    suspend fun shares(): List<ShareItem> =
        asJsonObject(get("/api/shares"))
            .jsonObjectList("items")
            .map(ShareItem::fromJson)

    /** `POST /api/shares`：创建分享，返回链接。[days] 与 Flutter 一样默认 7 天。 */
    suspend fun createShare(
        paths: List<String>,
        pwd: String = "",
        days: Int = 7,
    ): String = asJsonObject(
        post(
            "/api/shares",
            buildJsonObject {
                put("paths", stringArray(paths))
                put("pwd", pwd)
                put("days", days)
            },
        ),
    ).jsonString("link")

    suspend fun cancelShares(ids: List<Long>): OkResult =
        OkResult.fromJson(
            asJsonObject(
                post("/api/shares/cancel", buildJsonObject { put("ids", longArray(ids)) }),
            ),
        )

    /** `POST /api/share/open`：打开别人的分享，返回文件和访问 token。 */
    suspend fun openShare(link: String, pwd: String = ""): OpenedShare =
        OpenedShare.fromJson(
            asJsonObject(
                post(
                    "/api/share/open",
                    buildJsonObject {
                        put("link", link)
                        put("pwd", pwd)
                    },
                ),
            ),
        )

    /** `GET /api/share/list`：列出已打开分享的某个目录。 */
    suspend fun shareList(token: String, dir: String = "/"): List<BngFile> =
        asJsonObject(
            get("/api/share/list", query = mapOf("token" to token, "dir" to dir)),
        ).jsonObjectList("files").map(BngFile::fromJson)

    /** `POST /api/share/save`：把分享里的条目转存到 [dir]，返回转存的条目数。 */
    suspend fun saveShare(token: String, fsIds: List<Long>, dir: String): Int =
        asJsonObject(
            post(
                "/api/share/save",
                buildJsonObject {
                    put("token", token)
                    put("fsIds", longArray(fsIds))
                    put("dir", dir)
                },
            ),
        ).jsonInt("saved")

    // --- 离线下载 -------------------------------------------------------------

    /** `GET /api/offline`：离线下载任务。 */
    suspend fun offlines(): List<OfflineTask> =
        asJsonObject(get("/api/offline"))
            .jsonObjectList("items")
            .map(OfflineTask::fromJson)

    suspend fun addOffline(source: String, dir: String): OkResult =
        OkResult.fromJson(
            asJsonObject(
                post(
                    "/api/offline",
                    buildJsonObject {
                        put("source", source)
                        put("dir", dir)
                    },
                ),
            ),
        )

    suspend fun cancelOffline(id: Long): OkResult =
        OkResult.fromJson(
            asJsonObject(post("/api/offline/cancel", buildJsonObject { put("id", id) })),
        )

    suspend fun deleteOffline(id: Long): OkResult =
        OkResult.fromJson(
            asJsonObject(post("/api/offline/delete", buildJsonObject { put("id", id) })),
        )

    // --- 上传 / 下载（传输队列） ----------------------------------------------

    /** `POST /api/upload`：把本机路径加入上传队列，返回最新传输状态。 */
    suspend fun upload(
        locals: List<String>,
        dir: String,
        conflict: String = "rename",
    ): TransferState = TransferState.fromJson(
        asJsonObject(
            post(
                "/api/upload",
                buildJsonObject {
                    put("locals", stringArray(locals))
                    put("dir", dir)
                    put("conflict", conflict)
                },
            ),
        ),
    )

    /** `POST /api/download`：把网盘路径加入下载队列，返回最新传输状态。 */
    suspend fun download(paths: List<String>, dir: String): TransferState =
        TransferState.fromJson(
            asJsonObject(
                post(
                    "/api/download",
                    buildJsonObject {
                        put("paths", stringArray(paths))
                        put("dir", dir)
                    },
                ),
            ),
        )

    suspend fun transfers(): TransferState =
        TransferState.fromJson(asJsonObject(get("/api/transfers")))

    suspend fun transferAction(action: String, ids: List<Long>): TransferState =
        TransferState.fromJson(
            asJsonObject(
                post(
                    "/api/transfers/action",
                    buildJsonObject {
                        put("action", action)
                        put("ids", JsonArray(ids.map { kotlinx.serialization.json.JsonPrimitive(it) }))
                    },
                ),
            ),
        )

    suspend fun clearTransfers(): TransferState =
        TransferState.fromJson(asJsonObject(post("/api/transfers/clear")))

    suspend fun pauseAllTransfers(): TransferState =
        TransferState.fromJson(asJsonObject(post("/api/transfers/pause-all")))

    suspend fun resumeAllTransfers(): TransferState =
        TransferState.fromJson(asJsonObject(post("/api/transfers/resume-all")))

    suspend fun backupStatus(): BackupStatus =
        BackupStatus.fromJson(asJsonObject(get("/api/backup")))

    /**
     * `POST /api/backup/run`：开始一次备份。
     *
     * [background] 为 true 时是给平台调度器（如 Android WorkManager）的自动
     * 备份：Go 先按网络 / 省电状态门控，被跳过不是错误而是状态里带
     * autoBlocked；遇到冲突直接跳过、不询问界面。
     */
    suspend fun runBackup(
        folders: List<JsonObject>? = null,
        background: Boolean = false,
    ): BackupStatus =
        BackupStatus.fromJson(
            asJsonObject(
                post(
                    "/api/backup/run",
                    buildJsonObject {
                        if (folders != null) put("folders", JsonArray(folders))
                        put("background", background)
                    },
                ),
            ),
        )

    /** [runBackup] 的类型化版本：文件夹用 [BackupFolder] 描述。 */
    suspend fun runBackupFolders(
        folders: List<BackupFolder>? = null,
        background: Boolean = false,
    ): BackupStatus = runBackup(folders?.map(BackupFolder::toJson), background)

    suspend fun cancelBackup(): BackupStatus =
        BackupStatus.fromJson(asJsonObject(post("/api/backup/cancel")))

    suspend fun pauseBackup(): BackupStatus =
        BackupStatus.fromJson(asJsonObject(post("/api/backup/pause")))

    suspend fun resumeBackup(): BackupStatus =
        BackupStatus.fromJson(asJsonObject(post("/api/backup/resume")))

    /** `POST /api/backup/file/pause`：只暂停一个文件（整个备份继续跑）。 */
    suspend fun pauseBackupFile(remote: String): BackupStatus =
        BackupStatus.fromJson(
            asJsonObject(
                post("/api/backup/file/pause", buildJsonObject { put("remote", remote) }),
            ),
        )

    /** `POST /api/backup/file/resume`：让被单独暂停的文件接着传。 */
    suspend fun resumeBackupFile(remote: String): BackupStatus =
        BackupStatus.fromJson(
            asJsonObject(
                post("/api/backup/file/resume", buildJsonObject { put("remote", remote) }),
            ),
        )

    /** `POST /api/backup/file/cancel`：把某个文件移出本轮备份（不算失败）。 */
    suspend fun cancelBackupFile(remote: String): BackupStatus =
        BackupStatus.fromJson(
            asJsonObject(
                post("/api/backup/file/cancel", buildJsonObject { put("remote", remote) }),
            ),
        )

    /** `POST /api/backup/passphrase`：设置加密备份口令。 */
    suspend fun setBackupPassphrase(passphrase: String): BackupStatus =
        BackupStatus.fromJson(
            asJsonObject(
                post("/api/backup/passphrase", buildJsonObject { put("passphrase", passphrase) }),
            ),
        )

    /**
     * `POST /api/backup/keys/import`：导入密钥。
     * [kind] 为 "recipient"（收件人公钥）或 "signer"（签名私钥）；
     * 导入私钥时 [passphrase] 用于解开私钥；[label] 是可选的本机显示名称。
     */
    suspend fun importBackupKey(
        kind: String,
        data: String,
        passphrase: String = "",
        label: String? = null,
    ): BackupStatus = BackupStatus.fromJson(
        asJsonObject(
            post(
                "/api/backup/keys/import",
                buildJsonObject {
                    put("kind", kind)
                    put("data", data)
                    put("passphrase", passphrase)
                    label?.takeIf { it.isNotBlank() }?.let { put("label", it) }
                },
            ),
        ),
    )

    /**
     * `POST /api/backup/keys/remove`：移除一把密钥。[kind] 同上；[id] 对收件人
     * 是短密钥 ID，对签名密钥是完整指纹。
     */
    suspend fun removeBackupKey(kind: String, id: String): BackupStatus =
        BackupStatus.fromJson(
            asJsonObject(
                post(
                    "/api/backup/keys/remove",
                    buildJsonObject {
                        put("kind", kind)
                        put("id", id)
                    },
                ),
            ),
        )

    /** `POST /api/backup/keys/select`：把 [id]（完整指纹）设为当前签名密钥。 */
    suspend fun selectBackupKey(id: String): BackupStatus =
        BackupStatus.fromJson(
            asJsonObject(
                post(
                    "/api/backup/keys/select",
                    buildJsonObject { put("id", id) },
                ),
            ),
        )

    /**
     * `POST /api/backup/keys/label`：设置用户给密钥起的显示名称；空串清除。
     * [id] 是完整指纹，不是列表里的短密钥 ID。
     */
    suspend fun labelBackupKey(id: String, label: String): BackupStatus =
        BackupStatus.fromJson(
            asJsonObject(
                post(
                    "/api/backup/keys/label",
                    buildJsonObject {
                        put("id", id)
                        put("label", label)
                    },
                ),
            ),
        )

    /**
     * `POST /api/backup/keys/trust`：设置是否信任密钥。设为不信任时 Go 核心
     * 会同时取消它的签名选择。
     */
    suspend fun trustBackupKey(id: String, trusted: Boolean): BackupStatus =
        BackupStatus.fromJson(
            asJsonObject(
                post(
                    "/api/backup/keys/trust",
                    buildJsonObject {
                        put("id", id)
                        put("trusted", trusted)
                    },
                ),
            ),
        )

    /**
     * `POST /api/backup/keys/generate`：生成一把新密钥。
     *
     * [algorithm] 是算法档，缺省 `pqc`（RFC 9580 v6，ML-KEM/ML-DSA）；另有
     * `rsa3072` 与 `ed25519` 两个兼容 gpg 的 v4 档。省略时 Go 侧同样按 `pqc`
     * 处理，这里显式发送以便界面上的选择生效。
     * Go 同时返回新的公钥文本与最新备份状态，所以这里返回 [BackupKeyPair]。
     */
    suspend fun generateBackupKey(
        name: String,
        email: String,
        passphrase: String,
        algorithm: String = "pqc",
    ): BackupKeyPair = BackupKeyPair.fromJson(
        asJsonObject(
            post(
                "/api/backup/keys/generate",
                buildJsonObject {
                    put("name", name)
                    put("email", email)
                    put("passphrase", passphrase)
                    put("algorithm", algorithm)
                },
            ),
        ),
    )

    /**
     * `POST /api/backup/conflicts`：回答备份 run 的冲突选择。
     *
     * [decisions] 与 Go 的 `ResolveBackupConflicts` 一致：0 表示覆盖，非 0 表示
     * 跳过，顺序与冲突列表相同。注意 Go 的 `/api/backup/conflicts` 只支持
     * POST；冲突本身通过 SSE `backup-conflicts` 事件送到界面
     * （[BngEvent.backupConflicts]），没有 GET 查询接口。
     */
    suspend fun resolveBackupConflicts(runId: Long, decisions: List<Int>): OkResult =
        OkResult.fromJson(
            asJsonObject(
                post(
                    "/api/backup/conflicts",
                    buildJsonObject {
                        put("runId", runId)
                        put("decisions", intArray(decisions))
                    },
                ),
            ),
        )

    // --- 查重 -----------------------------------------------------------------

    /** `GET /api/dedup`：查重页状态（含上次扫描结果）。 */
    suspend fun dedupStatus(): DedupStatus =
        DedupStatus.fromJson(asJsonObject(get("/api/dedup")))

    /** `POST /api/dedup/scan`：在 [root] 下扫描重复文件（后台进行，立即返回当前状态）。 */
    suspend fun scanDuplicates(root: String): DedupStatus =
        DedupStatus.fromJson(
            asJsonObject(
                post("/api/dedup/scan", buildJsonObject { put("root", root) }),
            ),
        )

    /** `POST /api/dedup/delete`：删除选中的重复副本，返回删除数与最新状态。 */
    suspend fun deleteDuplicates(paths: List<String>): DedupDeleteResult =
        DedupDeleteResult.fromJson(
            asJsonObject(
                post("/api/dedup/delete", buildJsonObject { put("paths", stringArray(paths)) }),
            ),
        )

    /** `POST /api/dedup/cancel`：取消正在进行的查重扫描。 */
    suspend fun cancelDedup(): DedupStatus =
        DedupStatus.fromJson(asJsonObject(post("/api/dedup/cancel")))

    // --- 自动优化传输 / 测速 --------------------------------------------------

    /** `GET /api/tune`：自动优化传输开关、当前生效参数与最近一次测速状态。 */
    suspend fun tuneStatus(): TuneStatus =
        TuneStatus.fromJson(asJsonObject(get("/api/tune")))

    /** `POST /api/tune/start`：开始测速（已在测速时原样返回当前状态）。 */
    suspend fun startTune(): TuneStatus =
        TuneStatus.fromJson(asJsonObject(post("/api/tune/start")))

    /** `POST /api/tune/cancel`：取消正在进行的测速，丢弃未完成的结果。 */
    suspend fun cancelTune(): TuneStatus =
        TuneStatus.fromJson(asJsonObject(post("/api/tune/cancel")))

    // --- 更新 -----------------------------------------------------------------

    /** `GET /api/updates/check`：按更新 feed 检查是否有新版本。 */
    suspend fun checkUpdates(): UpdateInfo =
        UpdateInfo.fromJson(asJsonObject(get("/api/updates/check")))

    /**
     * `POST /api/updates/download`：下载更新包并返回本机文件路径。
     * 下载可能要几分钟到几十分钟；Go 的下载进度走 SSE `update` 事件
     * （[BngEvent.updateProgress]），这里把超时放宽到 30 分钟。
     */
    suspend fun downloadUpdate(): String =
        asJsonObject(
            post("/api/updates/download", timeout = UPDATE_DOWNLOAD_TIMEOUT),
        ).jsonString("file")

    /** `POST /api/updates/install`：安装已下载的更新包，返回安装包路径。 */
    suspend fun installUpdate(): String =
        asJsonObject(post("/api/updates/install")).jsonString("file")

    // --- SSE ----------------------------------------------------------------

    /**
     * 订阅 `GET /api/events`，逐条产出 [BngEvent]。
     *
     * 解析规则与 Flutter 一致：`event:` / `data:` 累积到下一个空行才派发，
     * 多行 data 用换行拼接，注释行（`: keep-alive`）忽略，未知事件类型默认
     * `message`，data 不是 JSON 对象时给空对象。
     *
     * [reconnect] 为 true 时：连接被关闭或网络错误后隔 [retryDelayMillis]
     * 重连（Flutter 的 1 秒重连）；非 200 响应直接抛 [BngApiException]，不
     * 静默重试（403 通常是令牌不对）。取消收集会同时取消底层 HTTP 请求。
     */
    fun events(
        reconnect: Boolean = true,
        retryDelayMillis: Long = DEFAULT_RETRY_DELAY_MILLIS,
    ): Flow<BngEvent> = flow {
        while (true) {
            currentCoroutineContext().ensureActive()
            val request = Request.Builder()
                .url(url("/api/events"))
                .header("X-BNG-Token", endpoint.token)
                .header("Accept", "text/event-stream")
                .build()
            val call = streamClient.newCall(request)
            val cancelHandle = currentCoroutineContext()[Job]?.invokeOnCompletion { call.cancel() }
            try {
                call.execute().use { response ->
                    if (!response.isSuccessful) {
                        throw errorFrom(response.code, response.body.string())
                    }
                    val body = response.body
                    val parser = SseParser()
                    val source = body.source()
                    while (true) {
                        val line = source.readUtf8Line() ?: break
                        parser.onLine(line)?.let { emit(it) }
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: BngApiException) {
                throw e
            } catch (e: IOException) {
                currentCoroutineContext().ensureActive()
                if (!reconnect) {
                    throw BngApiException(
                        "事件流已断开：${e.message ?: e.javaClass.simpleName}",
                        statusCode = 0,
                        cause = e,
                    )
                }
            } finally {
                cancelHandle?.dispose()
            }
            if (!reconnect) break
            delay(retryDelayMillis)
        }
    }.flowOn(Dispatchers.IO)

    companion object {
        private val JSON_MEDIA_TYPE = "application/json; charset=utf-8".toMediaType()
        private val GET_TIMEOUT = 60.seconds
        private val MUTATION_TIMEOUT = 120.seconds
        private val PDF_TIMEOUT = 120.seconds
        private val UPDATE_DOWNLOAD_TIMEOUT = 30.minutes
        const val DEFAULT_RETRY_DELAY_MILLIS: Long = 1_000

        /**
         * 默认 OkHttp 客户端：连接超时 15 秒；普通请求读超时 60 秒。
         * SSE 会用 [streamClient] 关闭读超时。
         */
        fun defaultClient(): OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(60, TimeUnit.SECONDS)
            .writeTimeout(60, TimeUnit.SECONDS)
            .build()
    }
}

/** 把字符串列表编码成 Go 接受的 JSON 数组。 */
private fun stringArray(values: List<String>): JsonArray =
    JsonArray(values.map { JsonPrimitive(it) })

/** 把 int64 列表（id / fsId）编码成 JSON 数组。 */
private fun longArray(values: List<Long>): JsonArray =
    JsonArray(values.map { JsonPrimitive(it) })

/** 把 int 列表（备份冲突的 decisions）编码成 JSON 数组。 */
private fun intArray(values: List<Int>): JsonArray =
    JsonArray(values.map { JsonPrimitive(it) })

/**
 * 增量解析 SSE 文本的一行。与 Flutter 的 events() 相同的容错：坏 JSON 当作
 * 空对象，未带 event 字段的事件类型是 "message"。
 */
internal class SseParser {
    private var eventType = ""
    private val data = StringBuilder()
    private var hasData = false

    /** 送入一行（不含行尾换行）；遇到空行且有 data 时返回事件，否则返回 null。 */
    fun onLine(line: String): BngEvent? {
        if (line.isEmpty()) {
            val type = eventType.ifEmpty { "message" }
            eventType = ""
            if (!hasData) return null
            val payload = data.toString()
            data.setLength(0)
            hasData = false
            val parsed = try {
                BngJson.parseToJsonElement(payload)
            } catch (_: Exception) {
                null
            }
            return BngEvent(type, parsed as? JsonObject ?: JsonObject(emptyMap()))
        }
        when {
            line.startsWith(":") -> Unit // keep-alive / 注释
            line.startsWith("event:") -> eventType = line.substring(6).trim()
            line.startsWith("data:") -> {
                if (hasData) data.append('\n')
                data.append(line.substring(5).trimStart())
                hasData = true
            }
            // id: / retry: 与重连无关（核心每次都从当前状态重新发首帧），忽略。
        }
        return null
    }
}
