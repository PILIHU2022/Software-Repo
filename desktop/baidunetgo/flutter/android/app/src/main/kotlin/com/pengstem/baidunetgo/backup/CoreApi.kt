package com.pengstem.baidunetgo.backup

import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.PowerManager
import com.pengstem.baidunetgo.goapi.GoCore
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/**
 * 后台宿主（WorkManager / 前台服务）访问 Go 核心的最小 HTTP 客户端。
 *
 * Go 核心是唯一的备份引擎：Kotlin 只负责启动它、把网络/省电状态推给它、
 * 触发自动备份并轮询 /api/backup。这里不解析备份业务逻辑，只做 JNI 启动与
 * 本机 HTTP 调用，保证 Flutter UI 与后台看到的是同一份状态。
 */
internal object CoreApi {

    /** 核心的本机地址与令牌。 */
    data class Endpoint(val port: Int, val token: String)

    /** 推送 /api/network 的设备状态。 */
    data class NetworkState(val metered: Boolean, val powerSave: Boolean)

    /**
     * 以 background=true 启动核心。核心已经在运行时 Go 侧返回同一个
     * port/token，并把引用计数加一；调用方必须在结束时配对 [stopCore]。
     */
    fun startCore(context: Context): Endpoint? {
        val config = JSONObject().apply {
            put("dataDir", context.filesDir.absolutePath)
            put("cacheDir", context.cacheDir.absolutePath)
            put("background", true)
            put("fake", false)
            put("version", versionName(context))
        }
        val text = try {
            GoCore.nativeStart(config.toString())
        } catch (_: Throwable) {
            // libbngcore 还没打进包或 JNI 加载失败：后台任务这次做不了。
            return null
        }
        val j = try {
            JSONObject(text)
        } catch (_: Exception) {
            return null
        }
        if (j.optString("error").isNotEmpty()) return null
        val port = j.optInt("port", 0)
        val token = j.optString("token")
        if (port <= 0 || token.isEmpty()) return null
        return Endpoint(port, token)
    }

    /** 与 [startCore] 配对，递减 Go 核心的引用计数。 */
    fun stopCore() {
        try {
            GoCore.nativeStop()
        } catch (_: Throwable) {
        }
    }

    /** 读当前活动网络是否计费，以及系统是否处于省电模式。 */
    fun networkState(context: Context): NetworkState {
        var metered = false
        var powerSave = false
        try {
            val cm = context.getSystemService(ConnectivityManager::class.java)
            val caps = cm?.activeNetwork?.let { cm.getNetworkCapabilities(it) }
            if (caps != null) {
                metered = !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
            }
        } catch (_: Throwable) {
            // 查询失败按不计流量处理，交给 Go 侧按最宽松情况判断。
        }
        try {
            val pm = context.getSystemService(PowerManager::class.java)
            powerSave = pm?.isPowerSaveMode ?: false
        } catch (_: Throwable) {
        }
        return NetworkState(metered, powerSave)
    }

    /** 当前活动网络是否是计费网络（用于 wifi_only 的二次校验）。 */
    fun isMetered(context: Context): Boolean = networkState(context).metered

    fun setNetwork(endpoint: Endpoint, state: NetworkState) {
        post(
            endpoint,
            "/api/network",
            JSONObject().apply {
                put("metered", state.metered)
                put("powerSave", state.powerSave)
            },
        )
    }

    fun runBackup(endpoint: Endpoint, background: Boolean = true): JSONObject {
        return post(
            endpoint,
            "/api/backup/run",
            JSONObject().apply { put("background", background) },
        )
    }

    fun backupStatus(endpoint: Endpoint): JSONObject {
        return get(endpoint, "/api/backup")
    }

    fun cancelBackup(endpoint: Endpoint): JSONObject {
        return post(endpoint, "/api/backup/cancel", JSONObject())
    }

    private fun get(endpoint: Endpoint, path: String): JSONObject =
        request("GET", endpoint, path, null)

    private fun post(endpoint: Endpoint, path: String, body: JSONObject): JSONObject =
        request("POST", endpoint, path, body)

    private fun request(
        method: String,
        endpoint: Endpoint,
        path: String,
        body: JSONObject?,
    ): JSONObject {
        val url = URL("http://127.0.0.1:${endpoint.port}$path")
        val conn = url.openConnection() as HttpURLConnection
        try {
            conn.requestMethod = method
            conn.connectTimeout = CONNECT_TIMEOUT_MS
            conn.readTimeout = READ_TIMEOUT_MS
            conn.useCaches = false
            conn.setRequestProperty("X-BNG-Token", endpoint.token)
            if (body != null) {
                val data = body.toString().toByteArray(Charsets.UTF_8)
                conn.doOutput = true
                conn.setRequestProperty("Content-Type", "application/json; charset=utf-8")
                conn.setFixedLengthStreamingMode(data.size)
                conn.outputStream.use { it.write(data) }
            }
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val text = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() } ?: ""
            if (code !in 200..299) {
                val message = try {
                    JSONObject(text).optString("error")
                } catch (_: Exception) {
                    ""
                }
                throw IOException(message.ifEmpty { "HTTP $code" })
            }
            if (text.isEmpty()) return JSONObject()
            return JSONObject(text)
        } finally {
            conn.disconnect()
        }
    }

    private fun versionName(context: Context): String = try {
        val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.packageManager.getPackageInfo(
                context.packageName,
                PackageManager.PackageInfoFlags.of(0),
            )
        } else {
            @Suppress("DEPRECATION")
            context.packageManager.getPackageInfo(context.packageName, 0)
        }
        info.versionName.orEmpty()
    } catch (_: Throwable) {
        ""
    }

    private const val CONNECT_TIMEOUT_MS = 5_000
    private const val READ_TIMEOUT_MS = 30_000
}
