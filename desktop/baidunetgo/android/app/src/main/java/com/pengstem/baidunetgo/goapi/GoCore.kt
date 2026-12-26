package com.pengstem.baidunetgo.goapi

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.HttpUrl.Companion.toHttpUrl

/**
 * 进程内 Go 核心（libbngcore.so）的入口。
 *
 * 和 Flutter 的 CoreLauncher 一样：nativeStart 对应 C ABI 的 BngStart，
 * 由 Go 侧在同一进程里启动服务并返回 `{"port","token","version"}` 或
 * `{"error"}`；之后用 [BngApi] 访问 `http://127.0.0.1:<port>`。
 *
 * 这个对象本身不自动启动任何东西：由 [com.pengstem.baidunetgo.BaiduNetGoApplication]
 * 在启动时（经 data.GoCoreBootstrap）调用 [start]；测试也显式调用它。
 */
object GoCore {
    private const val LIBRARY = "bngcore"
    private const val DEFAULT_VERSION = "android"

    // 名称与 Go cmd/bngcorelib/jni.go 的 Java_com_pengstem_baidunetgo_goapi_GoCore_native*
    // 一一对应。保持 private 不影响 JNI 解析；Kotlin 对象的方法按实例方法查找。
    private external fun nativeStart(config: String): String
    private external fun nativeStop()

    private val client = GoCoreClient(
        startNative = { config -> nativeStart(config) },
        stopNative = { nativeStop() },
        loadLibrary = { System.loadLibrary(LIBRARY) },
        defaultVersion = DEFAULT_VERSION,
    )

    /**
     * 取得一个 Go 核心引用并返回它的地址与令牌。
     *
     * 线程安全：并发调用时只有第一次真正调用 nativeStart，其余调用等待后
     * 拿到同一个 [GoCoreEndpoint] 并增加引用；已经启动时也直接返回现有地址。
     * 每次调用都必须与一次 [stop] 配对；只有最后一个引用释放时才会调用
     * nativeStop。启动失败会抛 [GoCoreException]，不保留半启动状态，之后可以
     * 重试。
     *
     * 由 Application 在启动时调用；`background = true` 表示 Android 的
     * WorkManager 负责自动备份，Go 自己的定时器不启动（手动与后台运行仍可用）。
     */
    fun start(
        dataDir: String,
        cacheDir: String,
        fake: Boolean = false,
        version: String = DEFAULT_VERSION,
        background: Boolean = false,
    ): GoCoreEndpoint = client.start(dataDir, cacheDir, fake, version, background)

    /**
     * 释放一个 Go 核心引用。还有别的持有者时核心继续运行；最后一个引用
     * 释放时才调用 nativeStop 并关闭监听。未启动或引用已全部释放时是空操作，
     * 关闭中的错误会被吞掉。
     */
    fun stop() = client.stop()

    /** 当前已启动的核心；未启动时为 null。 */
    val endpoint: GoCoreEndpoint? get() = client.endpoint

    val isStarted: Boolean get() = client.isStarted
}

/** Go 核心的地址与令牌。 */
data class GoCoreEndpoint(
    val port: Int,
    val token: String,
    val version: String = "",
) {
    val baseUrl: String get() = "http://127.0.0.1:$port"

    /** 媒体地址（缩略图、预览、视频流）带令牌查询参数，和 Flutter 一致。 */
    fun mediaUrl(path: String, query: Map<String, String> = emptyMap()): String {
        val builder = ("$baseUrl$path").toHttpUrl().newBuilder()
        builder.addQueryParameter("token", token)
        query.forEach { (key, value) -> builder.addQueryParameter(key, value) }
        return builder.build().toString()
    }
}

/** Go 核心启动失败或返回了无法解析的结果。 */
class GoCoreException(message: String, cause: Throwable? = null) : Exception(message, cause)

/**
 * 启动 / 停止逻辑，从 JNI 调用中拆出来，便于 JVM 测试用假的原生回调验证
 * “只启动一次”和错误处理，不需要加载真实的 .so。
 */
internal class GoCoreClient(
    private val startNative: (String) -> String,
    private val stopNative: () -> Unit,
    private val loadLibrary: () -> Unit,
    private val defaultVersion: String,
) {
    private val lock = Any()
    private var libraryLoaded = false
    private var started: GoCoreEndpoint? = null
    private var refs = 0

    val endpoint: GoCoreEndpoint? get() = synchronized(lock) { started }
    val isStarted: Boolean get() = synchronized(lock) { started != null }

    fun start(
        dataDir: String,
        cacheDir: String,
        fake: Boolean,
        version: String,
        background: Boolean = false,
    ): GoCoreEndpoint = synchronized(lock) {
        started?.let {
            refs += 1
            return it
        }
        ensureLibrary()
        val requestedVersion = version.ifEmpty { defaultVersion }
        val config = startConfigJson(dataDir, cacheDir, fake, requestedVersion, background)
        val raw = try {
            startNative(config)
        } catch (e: GoCoreException) {
            throw e
        } catch (e: Throwable) {
            throw GoCoreException("Go 核心启动失败：${e.message ?: e.javaClass.simpleName}", e)
        }
        val info = parseStartResult(raw, requestedVersion)
        started = info
        refs = 1
        info
    }

    fun stop() {
        synchronized(lock) {
            if (started == null) return
            if (refs > 1) {
                refs -= 1
                return
            }
            refs = 0
            try {
                stopNative()
            } catch (_: Throwable) {
                // 应用退出 / 页面销毁时尽量不要因为关闭失败而崩溃；状态照样清空，
                // 下次 start 会重新调用 nativeStart。
            } finally {
                started = null
            }
        }
    }

    private fun ensureLibrary() {
        if (libraryLoaded) return
        try {
            loadLibrary()
        } catch (e: Throwable) {
            throw GoCoreException("无法加载 Go 核心库 libbngcore.so：${e.message ?: e.javaClass.simpleName}", e)
        }
        libraryLoaded = true
    }
}

/** 构造 BngStart 接受的配置 JSON。字段名与 Go coreConfig 一致。 */
internal fun startConfigJson(
    dataDir: String,
    cacheDir: String,
    fake: Boolean,
    version: String,
    background: Boolean = false,
): String = buildJsonObject {
    put("dataDir", dataDir)
    put("cacheDir", cacheDir)
    put("fake", fake)
    put("version", version)
    put("background", background)
}.toString()

/**
 * 解析 nativeStart 返回的 JSON，和 Flutter 的 CoreLauncher.start 同样的校验：
 * 有 error 就失败；port 或 token 缺失也算失败。
 */
internal fun parseStartResult(raw: String, fallbackVersion: String = ""): GoCoreEndpoint {
    val json = try {
        BngJson.parseToJsonElement(raw) as? JsonObject
    } catch (e: Exception) {
        throw GoCoreException("Go 核心返回了无法解析的 JSON：$raw", e)
    } ?: throw GoCoreException("Go 核心返回了非对象 JSON：$raw")

    val error = json.jsonString("error")
    if (error.isNotEmpty()) {
        throw GoCoreException("后端启动失败：$error")
    }
    val port = json.jsonInt("port")
    val token = json.jsonString("token")
    if (port <= 0 || token.isEmpty()) {
        throw GoCoreException("后端没有返回地址（$raw）")
    }
    val version = json.jsonString("version").ifEmpty { fallbackVersion }
    return GoCoreEndpoint(port = port, token = token, version = version)
}
