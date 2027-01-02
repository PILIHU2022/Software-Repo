package com.pengstem.baidunetgo.data

import com.pengstem.baidunetgo.goapi.AppSettings as GoAppSettings
import com.pengstem.baidunetgo.goapi.BngApi
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * The two calls [GoSettingsStore] needs from the core: read the whole settings
 * document and PATCH one back. An interface so JVM tests can stand in for the
 * HTTP client and simulate a failing core.
 */
internal interface GoSettingsTransport {
    suspend fun read(): JsonObject

    suspend fun write(settings: JsonObject): JsonObject
}

/** The production transport: `GET /api/settings` + `PATCH /api/settings`. */
internal class BngApiSettingsTransport(private val api: BngApi) : GoSettingsTransport {
    override suspend fun read(): JsonObject = api.settings().raw

    override suspend fun write(settings: JsonObject): JsonObject =
        api.saveSettings(GoAppSettings(settings)).raw
}

/**
 * Settings repository backed by the Go core's `settings.json`.
 *
 * The Go core is the settings authority: [load] reads the document it serves
 * and maps it with [SettingsMapper], [save] reads the current document, maps
 * the Kotlin [AppSettings] on top of it and PATCHes the whole thing back so
 * Flutter keys and unknown keys survive. The old Keystore-encrypted
 * `settings.json.enc` is neither read nor written any more.
 *
 * Neither call throws for a failing core: [load] falls back to the Kotlin
 * defaults (so the UI still starts) and [save] returns `false` (the in-memory
 * UI state stays as the user left it). [CancellationException] is always
 * rethrown so structured concurrency works.
 */
/**
 * Result of a single settings read for [GoSettingsStore.load] and
 * [GoSettingsStore.hasExplicitLauncherIcon]: unlike [AppSettings] defaults,
 * [readSucceeded] distinguishes "the core gave us this document" from "the
 * read failed", and [launcherIconValid] distinguishes an explicit Classic
 * choice from a missing or unrecognised `launcher_icon` value.
 */
data class SettingsReadResult(
    val settings: AppSettings,
    val readSucceeded: Boolean,
    val hasLauncherIconKey: Boolean,
    val launcherIconValue: String?,
    val launcherIconValid: Boolean,
) {
    /** The explicitly configured launcher icon, or null when absent, invalid or unread. */
    val explicitLauncherIcon: LauncherIcon?
        get() = if (hasLauncherIconKey && launcherIconValid) settings.launcherIcon else null
}

class GoSettingsStore internal constructor(
    private val transport: GoSettingsTransport?,
) {
    constructor(api: BngApi?) : this(api?.let { BngApiSettingsTransport(it) })

    /** Whether the Go core was available when this store was built. */
    val available: Boolean get() = transport != null

    /** Reads the settings; a missing core or a failed read gives Kotlin defaults. */
    suspend fun load(): AppSettings = readSnapshot().settings

    /**
     * Reads the Go settings document once and reports both the decoded
     * settings and how `launcher_icon` was stored. `readSucceeded` is false
     * when the core is unavailable or the read failed (settings then hold
     * Kotlin defaults that must not overwrite PackageManager state).
     */
    suspend fun readSnapshot(): SettingsReadResult {
        val core = transport ?: return failedReadSnapshot()
        return try {
            val raw = core.read()
            val settings = SettingsMapper.decode(raw)
            val hasKey = raw.containsKey("launcher_icon")
            val element = raw["launcher_icon"]
            val value = if (element is JsonPrimitive && element !is JsonNull) element.content else null
            val explicit = SettingsMapper.launcherIconOrNull(value)
            SettingsReadResult(
                settings = settings,
                readSucceeded = true,
                hasLauncherIconKey = hasKey,
                launcherIconValue = value,
                launcherIconValid = hasKey && explicit != null,
            )
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            failedReadSnapshot()
        }
    }

    private fun failedReadSnapshot() = SettingsReadResult(
        settings = AppSettings(),
        readSucceeded = false,
        hasLauncherIconKey = false,
        launcherIconValue = null,
        launcherIconValid = false,
    )

    /**
     * Whether the Go settings document already contains `launcher_icon`.
     * `null` when the core is unavailable or the read fails. The first launch
     * after an update from the old Kotlin client uses this to keep the
     * launcher alias that is still enabled instead of forcing the Classic
     * default, which would disable the alias the activity was started through
     * and close the app.
     */
    suspend fun hasExplicitLauncherIcon(): Boolean? {
        val snapshot = readSnapshot()
        return if (snapshot.readSucceeded) snapshot.hasLauncherIconKey else null
    }

    /**
     * Saves [settings] through the Go core. Returns `false` when the core is
     * unavailable or the read/write failed; nothing is written to a fallback
     * file, because any second authority would drift from `settings.json`.
     */
    suspend fun save(settings: AppSettings): Boolean {
        val core = transport ?: return false
        return try {
            // GET first: the Kotlin client may not know every key (Flutter's
            // per-album maps, a newer build's keys), and the PATCH is built on
            // the current document so they are not lost.
            val current = core.read()
            core.write(SettingsMapper.encode(settings, current))
            true
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            false
        }
    }
}
