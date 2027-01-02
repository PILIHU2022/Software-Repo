package com.pengstem.baidunetgo.data

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.add
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray

/** Theme choice; the system default follows the OS dark mode setting. */
enum class ThemeMode { System, Light, Dark }

/**
 * What an encrypted backup is encrypted to: the shared passphrase only,
 * one or more recipient public keys only, or both at once (the same
 * session key is wrapped for every recipient and in a SKESK).
 */
enum class EncryptMode { Passphrase, Keys, Both }

/**
 * A persisted SAF tree the user authorised for folder backup.
 *
 * [dir] is the absolute netdisk parent directory this tree is uploaded into
 * (`/备份/照片`), the tree's own name being created inside it; `null` means the
 * tree follows the global [AppSettings.dest], so a later change of 备份到 still
 * carries it along.
 *
 * [deleteRemoved] 开启后，本地删除的文件在备份时会同步从云端删除；具体删除
 * 由 Go 核心先比对本地备份状态数据库（backup-state.json）与云端列表后执行，
 * 只删除本应用上传且云端未发生变化的文件。
 */
data class FolderEntry(
    val uri: String,
    val name: String,
    val dir: String? = null,
    /** 开启后本地删除的文件同步从云端删除，由 Go 核心比对本地备份状态数据库执行。 */
    val deleteRemoved: Boolean = false,
)

/**
 * Immutable app settings. They are persisted in the Go core's `settings.json`
 * through [SettingsMapper]/[GoSettingsStore] (the old Keystore-encrypted
 * `settings.json.enc` is no longer read or written).
 *
 * Note: `intervalMinutes == 0` means "manual only" — auto switches then only
 * control the visibility of the feature, not a periodic job.
 */
data class AppSettings(
    val dest: String = DEFAULT_DEST,
    /**
     * 相册备份's own parent directory, or `null` to keep the legacy layout
     * `<dest>/相册`. Each album is created as a `<album name>` folder inside it,
     * so a chosen directory replaces 相册 rather than nesting a second one.
     */
    val albumDest: String? = null,
    /**
     * Per-album destination overrides, keyed by MediaStore bucket id. A missing
     * bucket follows [albumDest] / `<dest>/相册`, as before.
     */
    val albumDestOverrides: Map<Long, String> = emptyMap(),
    val autoFolder: Boolean = false,
    val autoAlbum: Boolean = true,
    val intervalMinutes: Int = 0,
    /**
     * 备份并发数: how many files one Go backup run compares and uploads at the
     * same time (`backup.parallel` in settings.json; 1..16, default 2).
     * Independent of [concurrency], which caps manual transfer tasks.
     */
    val backupParallel: Int = DEFAULT_BACKUP_PARALLEL,
    /**
     * 备份线程数: connections one backup file upload opens — the `parallel`
     * argument of `baidu.Client.Upload` (`backup.threads` in settings.json;
     * 1..16, default 4). Independent of [threads] (download connections) and
     * [upload] (manual upload connections).
     */
    val backupThreads: Int = DEFAULT_BACKUP_THREADS,
    val folderEncrypt: Boolean = false,
    val albumEncrypt: Boolean = false,
    /**
     * Per-album encryption overrides, keyed by MediaStore bucket id. An
     * explicit value wins over the global [albumEncrypt] / scope; a missing
     * bucket keeps the existing global + scope behaviour.
     */
    val albumEncryptOverrides: Map<Long, Boolean> = emptyMap(),
    val folders: List<FolderEntry> = emptyList(),
    val wifiOnly: Boolean = true,
    val concurrency: Int = 2,

    // ---- 传输 / 下载位置 (Go: threads, parallel_download, upload, download_dir,
    // download_tree_uri, download_tree_name, down_limit, up_limit) ----

    /**
     * Where downloads are written. Blank means the app-private
     * `filesDir/downloads`; the Go core cannot write a SAF `content://` tree, so
     * on Android a chosen system folder is [downloadTreeUri] and the staging
     * directory stays the app-private one.
     */
    val downloadDir: String = "",
    /** The SAF folder a finished download is copied into; blank disables the copy. */
    val downloadTreeUri: String = "",
    /** What the 下载位置 row shows for [downloadTreeUri]. */
    val downloadTreeName: String = "",
    /** Connections per download; 0 follows the Go default (4). */
    val threads: Int = 0,
    /** Concurrent download tasks; 0 follows the shared `parallel` / Go default (2). */
    val parallelDown: Int = 0,
    /** Connections per upload; 0 follows the Go default (4). */
    val upload: Int = 0,
    /** Download speed limit in MiB/s (Go multiplies it by 1<<20); 0 = unlimited. */
    val downLimit: Int = 0,
    /** Upload speed limit in MiB/s; 0 = unlimited. */
    val upLimit: Int = 0,
    /**
     * 自动优化传输: when true the downloaded/uploaded connection counts follow
     * the last measurement; `null` = no explicit choice (Go keeps its legacy
     * manual behaviour unless a MyGo measurement makes the profile automatic).
     */
    val autoTune: Boolean? = null,

    // ---- 网络 / 省电 / 外观 / 更新 ----

    /** On mobile data, open videos from the lowest quality; missing = on. */
    val lowestOnCellular: Boolean = true,
    /** Skip automatic backups while the system is in power saving mode; missing = on. */
    val noBackupOnPowerSave: Boolean = true,
    /** Accent colour `#RRGGBB`; blank keeps the default / dynamic color scheme. */
    val accentColor: String = "",
    /** Update feed override; blank uses the build's built-in feed. */
    val updateUrl: String = "",

    val theme: ThemeMode = ThemeMode.System,
    /** Albums the user chose to back up. Empty by default: album backup starts with nothing selected. */
    val selectedAlbums: Set<Long> = emptySet(),
    val notificationAsked: Boolean = false,
    /** Which key material encrypts `.gpg` files (see [EncryptMode]). */
    val encryptMode: EncryptMode = EncryptMode.Passphrase,
    /** Whether each encrypted file is also signed with the stored private key. */
    val sign: Boolean = false,
    /** Whether the app checks the update feed once per launch after sign-in. */
    val autoCheckUpdates: Boolean = true,
    /**
     * The release the user pressed 忽略此版本 for; the update dialog never
     * auto-pops for this or an older versionCode again (a manual check still
     * offers it). 0 = nothing ignored.
     */
    val ignoredVersionCode: Int = 0,
    /** Which launcher icon (activity-alias) the user picked; see [LauncherIcons]. */
    val launcherIcon: LauncherIcon = LauncherIcon.Classic,
    /**
     * Which configured SAF trees the backup encrypts, by tree URI. `null` is
     * the default, and the meaning of settings written before per-item scopes
     * existed: every configured tree is encrypted, including one added later.
     * An empty set means nothing is encrypted; any other set means exactly the
     * trees it lists. Only consulted while [folderEncrypt] is on, so switching
     * encryption off and on again keeps the user's per-tree choice.
     */
    val encryptedFolders: Set<String>? = null,
    /**
     * Which of the albums chosen in [selectedAlbums] the backup encrypts, by
     * MediaStore bucket id. `null` (the default, and the legacy meaning) is
     * every selected album, including one selected later; an empty set is none.
     * Only consulted while [albumEncrypt] is on, as for [encryptedFolders].
     */
    val encryptedAlbums: Set<Long>? = null,
) {
    companion object {
        const val DEFAULT_DEST = "/备份"
        const val DEFAULT_BACKUP_PARALLEL = 2
        const val MAX_BACKUP_PARALLEL = 16
        const val DEFAULT_BACKUP_THREADS = 4
        const val MAX_BACKUP_THREADS = 16
    }
}

/**
 * Normalises a stored 备份并发数: a missing/0/negative value follows the Go
 * default (2), anything above the 16-file cap is clamped to it. The Go core
 * applies the same `*OrDefault` + `MaxParallel` rules, so both sides agree on
 * what a hand-edited settings.json means.
 */
internal fun normalizeBackupParallel(value: Int): Int =
    if (value <= 0) {
        AppSettings.DEFAULT_BACKUP_PARALLEL
    } else {
        value.coerceAtMost(AppSettings.MAX_BACKUP_PARALLEL)
    }

/**
 * Normalises a stored 备份线程数: 0/negative follows the Go default (4) and
 * values above 16 are capped, mirroring [normalizeBackupParallel].
 */
internal fun normalizeBackupThreads(value: Int): Int =
    if (value <= 0) {
        AppSettings.DEFAULT_BACKUP_THREADS
    } else {
        value.coerceAtMost(AppSettings.MAX_BACKUP_THREADS)
    }

/**
 * Whether the SAF tree at [uri] is encrypted by this configuration: encryption
 * must be switched on, and [uri] must be in scope (an
 * [AppSettings.encryptedFolders] of `null` means every tree).
 */
fun AppSettings.encryptsFolder(uri: String): Boolean =
    folderEncrypt && (encryptedFolders?.contains(uri) ?: true)

/**
 * Whether the album with [bucketId] is encrypted by this configuration:
 * encryption must be switched on, and the album must be in scope (an
 * [AppSettings.encryptedAlbums] of `null` means every selected album). An album
 * that is not selected is never backed up, so its scope bit does not matter.
 */
fun AppSettings.encryptsAlbum(bucketId: Long): Boolean =
    albumEncryptOverrides[bucketId]
        ?: (albumEncrypt && (encryptedAlbums?.contains(bucketId) ?: true))

/**
 * Whether at least one configured tree would actually be encrypted, i.e.
 * whether a folder run needs the passphrase, recipient keys or signer at all.
 * False when [AppSettings.folderEncrypt] is off, when the scope is empty, and
 * when there is no configured tree to encrypt.
 */
fun AppSettings.anyFolderEncrypted(): Boolean =
    folderEncrypt && folders.any { encryptedFolders?.contains(it.uri) ?: true }

/**
 * Whether at least one selected album would actually be encrypted; the album
 * half of [anyFolderEncrypted], and what an album run's key requirements hinge
 * on.
 */
fun AppSettings.anyAlbumEncrypted(): Boolean =
    selectedAlbums.any { encryptsAlbum(it) }

/**
 * The netdisk parent directory the tree behind [entry] is uploaded into: the
 * entry's own [FolderEntry.dir] when the user picked one, else the global
 * [AppSettings.dest]. An entry with no directory of its own therefore keeps
 * following 备份到, so changing the global destination carries it along.
 */
fun AppSettings.folderDestination(entry: FolderEntry): String = entry.dir ?: dest

/**
 * The netdisk parent directory the album backup uploads into: the configured
 * [AppSettings.albumDest] when set, else `<dest>/相册` — the layout every
 * install written before this setting had. Each album then makes its own
 * `<album name>` folder below it, so a chosen directory replaces 相册 rather
 * than nesting a second one, and nothing has to move for existing users.
 */
fun AppSettings.albumDestination(): String = albumDest ?: joinDest(dest, "相册")

/**
 * The netdisk parent directory for [bucketId]: its own override when set,
 * else [albumDestination]. The default `<dest>/相册` layout is deliberately
 * unchanged for installs that never set a per-album target.
 */
fun AppSettings.albumDestination(bucketId: Long): String =
    albumDestOverrides[bucketId]?.trim()?.takeIf { it.isNotBlank() } ?: albumDestination()

/**
 * `parent/child` with exactly one slash between the parts and a leading slash,
 * so `/` and `/备份` yield `/相册` and `/备份/相册`.
 *
 * `AppFormat.normaliseDest` in the UI layer would clean a whole path, but this
 * runs on settings load, before any editor has: a hand-edited document may
 * carry a trailing slash or none at all, and the backup engine joins the result
 * with the album's name itself.
 */
private fun joinDest(parent: String, child: String): String {
    val segments = (parent.split('/') + child.split('/')).filter { it.isNotBlank() }
    return "/" + segments.joinToString("/")
}

/** `#RRGGBB`, the shape the Flutter client writes for `accent_color`. */
private val ACCENT_COLOR_PATTERN = Regex("^#[0-9A-Fa-f]{6}$")

/**
 * Normalises an accent colour setting: `#RRGGBB` upper-cased, `""` for
 * "follow the default / dynamic scheme", and `null` when [value] is not a
 * colour at all (callers ignore those instead of clearing a valid choice).
 * Kept pure so the settings mapper, the ViewModel and the theme all agree.
 */
fun normalizeAccentColor(value: String): String? {
    val clean = value.trim()
    if (clean.isEmpty()) return ""
    return if (ACCENT_COLOR_PATTERN.matches(clean)) clean.uppercase() else null
}

/**
 * Whether [value] can be saved as the update feed override: blank means "use
 * the build's built-in feed", anything else must be an absolute `http://` or
 * `https://` URL with a host. Mirrors the Flutter field, which is free text on
 * desktop but only useful as a feed URL.
 */
fun isValidUpdateFeedUrl(value: String): Boolean {
    val clean = value.trim()
    if (clean.isEmpty()) return true
    return runCatching {
        val uri = java.net.URI(clean)
        uri.isAbsolute &&
            !uri.host.isNullOrBlank() &&
            (uri.scheme.equals("http", ignoreCase = true) ||
                uri.scheme.equals("https", ignoreCase = true))
    }.getOrDefault(false)
}

/**
 * Encodes and decodes the legacy `settings.json.enc` shape without a codegen
 * plugin.
 *
 * It is kept only so old encrypted documents stay decodable in tests / a
 * compatibility self-check; the app's settings authority is the Go core's
 * `settings.json` (see [SettingsMapper]). Session, passphrase and PGP keys are
 * no longer Kotlin documents at all: the Go core owns `session.enc` and the
 * backup key material.
 */
internal object SecureJson {

    private val json = Json { ignoreUnknownKeys = true }

    // ---- settings --------------------------------------------------------

    fun encodeSettings(settings: AppSettings): String = buildJsonObject {
        put("version", 1)
        put("dest", settings.dest)
        // Written only when the album page was given its own directory: an
        // absent key is the legacy `<dest>/相册` layout, and leaving it out keeps
        // documents written here comparable with older builds.
        settings.albumDest?.let { put("albumDest", it) }
        put("autoFolder", settings.autoFolder)
        put("autoAlbum", settings.autoAlbum)
        put("intervalMinutes", settings.intervalMinutes)
        put("backupParallel", normalizeBackupParallel(settings.backupParallel))
        put("backupThreads", normalizeBackupThreads(settings.backupThreads))
        put("folderEncrypt", settings.folderEncrypt)
        put("albumEncrypt", settings.albumEncrypt)
        // The per-item scopes are written only when the user narrowed them: an
        // absent key decodes to null, the "everything in scope" default, which
        // is also what settings from before this feature mean.
        settings.encryptedFolders?.let { scope ->
            putJsonArray("encryptedFolders") { scope.sorted().forEach { add(it) } }
        }
        settings.encryptedAlbums?.let { scope ->
            putJsonArray("encryptedAlbums") { scope.sorted().forEach { add(it) } }
        }
        put("wifiOnly", settings.wifiOnly)
        put("concurrency", settings.concurrency)
        put("theme", settings.theme.name)
        put("notificationAsked", settings.notificationAsked)
        put("encryptMode", settings.encryptMode.name)
        put("sign", settings.sign)
        put("autoCheckUpdates", settings.autoCheckUpdates)
        put("ignoredVersionCode", settings.ignoredVersionCode)
        put("launcherIcon", settings.launcherIcon.name)
        putJsonArray("folders") {
            settings.folders.forEach { folder ->
                addJsonObject {
                    put("uri", folder.uri)
                    put("name", folder.name)
                    // Only a tree with its own parent directory carries one; an
                    // absent key means it follows 备份到, as older documents do.
                    folder.dir?.let { put("dir", it) }
                    // 同步删除云端文件 is written only when on, like Go's omitempty.
                    if (folder.deleteRemoved) put("deleteRemoved", true)
                }
            }
        }
        putJsonArray("selectedAlbums") {
            settings.selectedAlbums.sorted().forEach { add(it) }
        }
    }.toString()

    fun decodeSettings(text: String?): AppSettings {
        if (text.isNullOrBlank()) return AppSettings()
        return runCatching {
            val obj = json.parseToJsonElement(text).jsonObject
            val folders = obj["folders"]?.jsonArray?.mapNotNull { element ->
                val item = element.jsonObject
                val uri = item["uri"]?.jsonPrimitive?.contentOrNullSafe() ?: return@mapNotNull null
                FolderEntry(
                    uri = uri,
                    name = item["name"]?.jsonPrimitive?.contentOrNullSafe() ?: "文件夹",
                    dir = item["dir"]?.jsonPrimitive?.contentOrNullSafe()?.takeIf { it.isNotBlank() },
                    deleteRemoved = item["deleteRemoved"]?.jsonPrimitive?.contentOrNullSafe()
                        ?.toBooleanStrictOrNull() ?: false,
                )
            }.orEmpty()
            // The legacy opt-out album key is ignored by ignoreUnknownKeys.
            val selected = obj["selectedAlbums"]?.jsonArray
                ?.mapNotNull { it.jsonPrimitive.contentOrNullSafe()?.toLongOrNull() }
                ?.toSet().orEmpty()
            // Absent = the legacy "everything in scope" meaning; a present array
            // (even an empty one) is the user's explicit choice.
            val encryptedFolders = obj["encryptedFolders"]?.jsonArray
                ?.mapNotNull { it.jsonPrimitive.contentOrNullSafe() }
                ?.toSet()
            val encryptedAlbums = obj["encryptedAlbums"]?.jsonArray
                ?.mapNotNull { it.jsonPrimitive.contentOrNullSafe()?.toLongOrNull() }
                ?.toSet()
            AppSettings(
                dest = obj["dest"]?.jsonPrimitive?.contentOrNullSafe() ?: AppSettings.DEFAULT_DEST,
                albumDest = obj["albumDest"]?.jsonPrimitive?.contentOrNullSafe()
                    ?.takeIf { it.isNotBlank() },
                autoFolder = obj["autoFolder"]?.jsonPrimitive?.contentOrNullSafe()?.toBooleanStrictOrNull() ?: false,
                autoAlbum = obj["autoAlbum"]?.jsonPrimitive?.contentOrNullSafe()?.toBooleanStrictOrNull() ?: true,
                intervalMinutes = obj["intervalMinutes"]?.jsonPrimitive?.contentOrNullSafe()?.toIntOrNull() ?: 0,
                backupParallel = normalizeBackupParallel(
                    obj["backupParallel"]?.jsonPrimitive?.contentOrNullSafe()?.toIntOrNull() ?: 0,
                ),
                backupThreads = normalizeBackupThreads(
                    obj["backupThreads"]?.jsonPrimitive?.contentOrNullSafe()?.toIntOrNull() ?: 0,
                ),
                folderEncrypt = obj["folderEncrypt"]?.jsonPrimitive?.contentOrNullSafe()?.toBooleanStrictOrNull() ?: false,
                albumEncrypt = obj["albumEncrypt"]?.jsonPrimitive?.contentOrNullSafe()?.toBooleanStrictOrNull() ?: false,
                folders = folders,
                wifiOnly = obj["wifiOnly"]?.jsonPrimitive?.contentOrNullSafe()?.toBooleanStrictOrNull() ?: true,
                concurrency = (obj["concurrency"]?.jsonPrimitive?.contentOrNullSafe()?.toIntOrNull() ?: 2).coerceIn(1, 4),
                theme = obj["theme"]?.jsonPrimitive?.contentOrNullSafe()
                    ?.let { name -> ThemeMode.entries.firstOrNull { it.name == name } } ?: ThemeMode.System,
                selectedAlbums = selected,
                notificationAsked = obj["notificationAsked"]?.jsonPrimitive?.contentOrNullSafe()?.toBooleanStrictOrNull() ?: false,
                encryptMode = obj["encryptMode"]?.jsonPrimitive?.contentOrNullSafe()
                    ?.let { name -> EncryptMode.entries.firstOrNull { it.name == name } } ?: EncryptMode.Passphrase,
                sign = obj["sign"]?.jsonPrimitive?.contentOrNullSafe()?.toBooleanStrictOrNull() ?: false,
                autoCheckUpdates = obj["autoCheckUpdates"]?.jsonPrimitive?.contentOrNullSafe()
                    ?.toBooleanStrictOrNull() ?: true,
                ignoredVersionCode = obj["ignoredVersionCode"]?.jsonPrimitive?.contentOrNullSafe()
                    ?.toIntOrNull() ?: 0,
                launcherIcon = obj["launcherIcon"]?.jsonPrimitive?.contentOrNullSafe()
                    ?.let { name -> LauncherIcon.entries.firstOrNull { it.name == name } }
                    ?: LauncherIcon.Classic,
                encryptedFolders = encryptedFolders,
                encryptedAlbums = encryptedAlbums,
            )
        }.getOrElse { AppSettings() }
    }

}

/**
 * `contentOrNull` in kotlinx-serialization is an experimental extension; using
 * [kotlinx.serialization.json.JsonPrimitive] directly keeps this file warning
 * free across compiler versions.
 */
private fun kotlinx.serialization.json.JsonPrimitive.contentOrNullSafe(): String? = content
