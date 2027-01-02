package com.pengstem.baidunetgo.data

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * Maps the Kotlin [AppSettings] to and from the Go core's `settings.json`.
 *
 * The Go core is the settings authority now: the file it writes is shared
 * with the Flutter frontend (which ignores keys it does not know), so this
 * mapper
 *
 *  - reads the Flutter keys that existed before the Kotlin client
 *    (`backup.dest`, `backup.auto`, `backup.interval`, `backup.encrypt`,
 *    `backup.encrypt_mode`, `backup.sign`, `backup.folders`, `wifi_only`,
 *    `parallel`/`parallel_upload`, `threads`, `parallel_download`, `upload`,
 *    `download_dir`, `download_tree_uri`, `download_tree_name`, `down_limit`,
 *    `up_limit`, `lowest_on_cellular`, `no_backup_on_power_save`,
 *    `accent_color`, `update_url`, `theme`, …),
 *  - reads the Kotlin/Android keys this client adds (`launcher_icon`,
 *    `notification_asked`,
 *    `ignored_version_code`, `auto_check_updates`,
 *    `backup.auto_album`, `backup.selected_albums`,
 *    `backup.parallel`, `backup.threads`,
 *    `backup.album_dest_default`, `backup.album_encrypt_default`,
 *    `backup.saf_folders`, `backup.encrypted_folders`,
 *    `backup.encrypted_albums`), and
 *  - writes both back through [encode], starting from the document read from
 *    Go so Flutter keys and unknown keys this build does not know survive a
 *    save.
 *
 * Flat JSON keys (the shape the Go structs use):
 *
 * | AppSettings            | settings.json                         |
 * |------------------------|---------------------------------------|
 * | dest                   | backup.dest                           |
 * | albumDest              | backup.album_dest_default             |
 * | albumDestOverrides     | backup.album_dest (bucket id → path)  |
 * | autoFolder             | backup.auto (the Flutter switch too)  |
 * | autoAlbum              | backup.auto_album (default true)      |
 * | intervalMinutes        | backup.interval                       |
 * | backupParallel         | backup.parallel (1..16, default 2; 0/negative follows the default) |
 * | backupThreads          | backup.threads (1..16, default 4; 0/negative follows the default) |
 * | folderEncrypt          | backup.encrypt                        |
 * | albumEncrypt           | backup.album_encrypt_default, falling back to backup.encrypt (the Flutter meaning) |
 * | albumEncryptOverrides  | backup.album_encrypt (bucket id → bool) |
 * | folders                | backup.saf_folders (preferred), else backup.folders (Flutter local paths) |
 * | wifiOnly               | wifi_only (default true)              |
 * | concurrency            | parallel_upload, else parallel (1..4) |
 * | downloadDir            | download_dir (blank = app-private `filesDir/downloads`) |
 * | downloadTreeUri        | download_tree_uri                     |
 * | downloadTreeName       | download_tree_name                    |
 * | threads                | threads (0 = Go default 4)            |
 * | parallelDown           | parallel_download (0 = follow parallel / default 2) |
 * | upload                 | upload (0 = Go default 4)             |
 * | autoTune               | auto_tune (null = no explicit choice; explicit true/false wins over MyGo's manual_transfer) |
 * | downLimit              | down_limit (MiB/s, 0 = unlimited)     |
 * | upLimit                | up_limit (MiB/s, 0 = unlimited)       |
 * | lowestOnCellular       | lowest_on_cellular (default true)     |
 * | noBackupOnPowerSave    | no_backup_on_power_save (default true) |
 * | accentColor            | accent_color (`#RRGGBB`, blank = default) |
 * | updateUrl              | update_url (blank = built-in feed)    |
 * | theme                  | theme, lower-case system/light/dark   |
 * | selectedAlbums         | backup.selected_albums                |
 * | notificationAsked      | notification_asked                    |
 * | encryptMode            | backup.encrypt_mode                   |
 * | sign                   | backup.sign                           |
 * | autoCheckUpdates       | auto_check_updates (default true)     |
 * | ignoredVersionCode     | ignored_version_code                  |
 * | launcherIcon           | launcher_icon (lower-case enum name)  |
 * | encryptedFolders       | backup.encrypted_folders (null=all, []=none) |
 * | encryptedAlbums        | backup.encrypted_albums (null=all, []=none)  |
 *
 * `backup.folders` entries written by Flutter are local paths; they are
 * carried over as [FolderEntry]s whose `uri` is that path. Kotlin's own SAF
 * trees live in `backup.saf_folders`, which wins when the key is a JSON array
 * (an explicit empty array means "no trees"; a missing key falls back to the
 * Flutter list). [FolderEntry.dir] is `dest` in both shapes; Flutter's
 * `remote` sub-name has no Kotlin equivalent and is left in `backup.folders`.
 */
object SettingsMapper {

    private const val DEFAULT_CONCURRENCY = 2
    private const val UNKNOWN_FOLDER_NAME = "文件夹"

    /** Decodes a settings document; missing or malformed values take the Kotlin defaults. */
    fun decode(raw: JsonObject): AppSettings {
        val backup = raw["backup"] as? JsonObject ?: JsonObject(emptyMap())
        val folders = decodeFolders(backup)
        val folderEncryption = decodeFolderEncryption(backup, folders)
        val globalEncrypt = backup.bool("encrypt") ?: false
        return AppSettings(
            dest = backup.string("dest")?.trim()?.takeIf { it.isNotBlank() } ?: AppSettings.DEFAULT_DEST,
            albumDest = backup.string("album_dest_default")?.trim()?.takeIf { it.isNotBlank() },
            albumDestOverrides = backup.longStringMap("album_dest"),
            autoFolder = backup.bool("auto") ?: false,
            autoAlbum = backup.bool("auto_album") ?: true,
            intervalMinutes = backup.int("interval") ?: 0,
            // 备份并发数 / 备份线程数: Go's *OrDefault fallback treats 0 and
            // negative values as "use the default" and caps at MaxParallel (16),
            // so the mapper does the same instead of pinning 1/2/4/... on a
            // profile written by another client.
            backupParallel = normalizeBackupParallel(backup.int("parallel") ?: 0),
            backupThreads = normalizeBackupThreads(backup.int("threads") ?: 0),
            folderEncrypt = folderEncryption.folderEncrypt,
            // Flutter has no separate album switch: it encrypts an album
            // whenever 加密备份 (backup.encrypt) is on unless that album has a
            // per-album override. Falling back to the global switch keeps a
            // Flutter profile encrypting the same albums after the move.
            albumEncrypt = backup.bool("album_encrypt_default") ?: globalEncrypt,
            albumEncryptOverrides = backup.longBoolMap("album_encrypt"),
            folders = folders.entries,
            wifiOnly = raw.bool("wifi_only") ?: true,
            concurrency = (
                raw.int("parallel_upload")?.takeIf { it > 0 }
                    ?: raw.int("parallel")?.takeIf { it > 0 }
                    ?: DEFAULT_CONCURRENCY
                ).coerceIn(1, 4),
            // Transfer / download settings. Non-positive numbers are "unset"
            // (Go's *OrDefault fallbacks then apply), so they decode as 0 and
            // the UI shows 默认 / 不限速; no old profile is pinned to today's
            // fallback value.
            downloadDir = raw.string("download_dir")?.takeIf { it.isNotBlank() } ?: "",
            downloadTreeUri = raw.string("download_tree_uri")?.trim().orEmpty(),
            downloadTreeName = raw.string("download_tree_name")?.trim().orEmpty(),
            threads = raw.int("threads")?.takeIf { it > 0 } ?: 0,
            // parallel_download has its own Go fallback (shared parallel, then
            // the default 2); 0 keeps following it.
            parallelDown = raw.int("parallel_download")?.takeIf { it > 0 } ?: 0,
            upload = raw.int("upload")?.takeIf { it > 0 } ?: 0,
            autoTune = raw.bool("auto_tune"),
            downLimit = raw.int("down_limit")?.coerceAtLeast(0) ?: 0,
            upLimit = raw.int("up_limit")?.coerceAtLeast(0) ?: 0,
            // These three switches read as on when the key is missing, exactly
            // like Go's WifiOnlyOrDefault / LowestOnCellularOrDefault /
            // NoBackupOnPowerSaveOrDefault and the Flutter AppSettings getters.
            lowestOnCellular = raw.bool("lowest_on_cellular") ?: true,
            noBackupOnPowerSave = raw.bool("no_backup_on_power_save") ?: true,
            accentColor = raw.string("accent_color")?.trim()?.takeIf { it.isNotBlank() } ?: "",
            updateUrl = raw.string("update_url")?.trim().orEmpty(),
            theme = themeFrom(raw.string("theme")),
            selectedAlbums = backup.longSet("selected_albums") ?: emptySet(),
            notificationAsked = raw.bool("notification_asked") ?: false,
            encryptMode = encryptModeFrom(backup.string("encrypt_mode")),
            sign = backup.bool("sign") ?: false,
            autoCheckUpdates = raw.bool("auto_check_updates") ?: true,
            ignoredVersionCode = raw.int("ignored_version_code") ?: 0,
            launcherIcon = launcherIconFrom(raw.string("launcher_icon")),
            encryptedFolders = folderEncryption.encryptedFolders,
            encryptedAlbums = backup.longSet("encrypted_albums"),
        )
    }

    /**
     * Encodes [settings] on top of [base] (the document read from Go): every
     * key this mapper owns is written, keys it does not own (Flutter fields,
     * unknown keys) are copied from [base] unchanged.
     *
     * Keys that can be "unset" are written as JSON `null` rather than
     * removed. Go's PATCH merges the `backup` object key by key, so a removed
     * key would leave the old value in place; `null` clears it, and the Go
     * struct omits it again on the next save.
     */
    fun encode(settings: AppSettings, base: JsonObject = JsonObject(emptyMap())): JsonObject {
        val top = base.toMutableMap()
        top["theme"] = JsonPrimitive(settings.theme.name.lowercase())
        top["launcher_icon"] = JsonPrimitive(settings.launcherIcon.name.lowercase())
        top["notification_asked"] = JsonPrimitive(settings.notificationAsked)
        top["ignored_version_code"] = JsonPrimitive(settings.ignoredVersionCode)
        top["auto_check_updates"] = JsonPrimitive(settings.autoCheckUpdates)
        top["wifi_only"] = JsonPrimitive(settings.wifiOnly)
        top["parallel_upload"] = JsonPrimitive(settings.concurrency.coerceIn(1, 4))

        // Transfer / download settings. Values meaning "unset" are written as
        // JSON null: Go PATCH merges top-level keys, so a removed key would keep
        // the old value, while null clears the field to its zero value and its
        // *OrDefault fallback applies again. A 0 is never written for a field
        // that means "follow the default", so an old profile is not pinned.
        top["download_dir"] = settings.downloadDir
            .takeIf { it.isNotBlank() }?.let { JsonPrimitive(it) } ?: JsonNull
        top["download_tree_uri"] = settings.downloadTreeUri.trim()
            .takeIf { it.isNotEmpty() }?.let { JsonPrimitive(it) } ?: JsonNull
        top["download_tree_name"] = settings.downloadTreeName.trim()
            .takeIf { it.isNotEmpty() }?.let { JsonPrimitive(it) } ?: JsonNull
        top["threads"] = positiveOrNull(settings.threads)
        top["parallel_download"] = positiveOrNull(settings.parallelDown)
        top["upload"] = positiveOrNull(settings.upload)
        // A tri-state choice: true/false is written explicitly so it wins over
        // MyGo's manual_transfer; null (never chosen in this client) leaves the
        // document alone instead of clearing a choice written by another UI.
        settings.autoTune?.let { top["auto_tune"] = JsonPrimitive(it) }
        top["down_limit"] = positiveOrNull(settings.downLimit)
        top["up_limit"] = positiveOrNull(settings.upLimit)
        // Written explicitly even when true: a missing key already reads as on,
        // but a user turning the switch off must be persisted as false.
        top["lowest_on_cellular"] = JsonPrimitive(settings.lowestOnCellular)
        top["no_backup_on_power_save"] = JsonPrimitive(settings.noBackupOnPowerSave)
        // Blank clears a previous custom value so Go/Flutter fall back to the
        // default accent / built-in feed on the next load.
        top["accent_color"] = settings.accentColor.trim()
            .takeIf { it.isNotEmpty() }?.let { JsonPrimitive(it) } ?: JsonNull
        top["update_url"] = settings.updateUrl.trim()
            .takeIf { it.isNotEmpty() }?.let { JsonPrimitive(it) } ?: JsonNull

        val backup = ((base["backup"] as? JsonObject) ?: JsonObject(emptyMap())).toMutableMap()
        backup["dest"] = JsonPrimitive(settings.dest)
        backup["auto"] = JsonPrimitive(settings.autoFolder)
        backup["auto_album"] = JsonPrimitive(settings.autoAlbum)
        backup["interval"] = JsonPrimitive(settings.intervalMinutes)
        // Always written as concrete 1..16 numbers: Go's PATCH merges backup
        // key by key, and switching back to the default (2 / 4) must overwrite
        // the previous value instead of leaving it to an absent key.
        backup["parallel"] = JsonPrimitive(normalizeBackupParallel(settings.backupParallel))
        backup["threads"] = JsonPrimitive(normalizeBackupThreads(settings.backupThreads))
        backup["encrypt"] = JsonPrimitive(settings.folderEncrypt)
        backup["album_encrypt_default"] = JsonPrimitive(settings.albumEncrypt)
        backup["encrypt_mode"] = JsonPrimitive(settings.encryptMode.name.lowercase())
        backup["sign"] = JsonPrimitive(settings.sign)
        backup["album_dest_default"] = settings.albumDest?.takeIf { it.isNotBlank() }
            ?.let { JsonPrimitive(it) } ?: JsonNull
        backup["album_dest"] = settings.albumDestOverrides
            .filterValues { it.isNotBlank() }
            .takeIf { it.isNotEmpty() }
            ?.let { overrides ->
                buildJsonObject {
                    overrides.toSortedMap().forEach { (bucketId, dest) ->
                        put(bucketId.toString(), JsonPrimitive(dest.trim()))
                    }
                }
            } ?: JsonNull
        backup["album_encrypt"] = settings.albumEncryptOverrides
            .takeIf { it.isNotEmpty() }
            ?.let { overrides ->
                buildJsonObject {
                    overrides.toSortedMap().forEach { (bucketId, encrypt) ->
                        put(bucketId.toString(), JsonPrimitive(encrypt))
                    }
                }
            } ?: JsonNull
        backup["selected_albums"] = if (settings.selectedAlbums.isEmpty()) {
            JsonNull
        } else {
            JsonArray(settings.selectedAlbums.sorted().map { JsonPrimitive(it) })
        }
        backup["encrypted_folders"] = settings.encryptedFolders?.let { scope ->
            JsonArray(scope.sorted().map { JsonPrimitive(it) })
        } ?: JsonNull
        backup["encrypted_albums"] = settings.encryptedAlbums?.let { scope ->
            JsonArray(scope.sorted().map { JsonPrimitive(it) })
        } ?: JsonNull
        // Always a JSON array so an empty Kotlin list is distinguishable from
        // a Flutter profile that never had saf_folders (null/absent there).
        // Per-tree encrypt is written only when the scope is narrowed; absent
        // means "follow folderEncrypt", which is what Go reads as the global
        // backup.encrypt switch.
        backup["saf_folders"] = buildJsonArray {
            settings.folders.forEach { folder ->
                add(buildJsonObject {
                    put("uri", folder.uri)
                    put("name", folder.name)
                    folder.dir?.takeIf { it.isNotBlank() }?.let { put("dest", it) }
                    // 同步删除云端文件: only written when on, matching Go's
                    // `delete_removed,omitempty` so old documents stay byte-clean.
                    if (folder.deleteRemoved) put("delete_removed", true)
                    settings.encryptedFolders?.let { scope ->
                        put("encrypt", settings.folderEncrypt && folder.uri in scope)
                    }
                })
            }
        }
        top["backup"] = JsonObject(backup)
        return JsonObject(top)
    }

    // ---- folders ---------------------------------------------------------

    private data class DecodedFolders(
        val entries: List<FolderEntry>,
        /** Per-folder encrypt overrides, keyed by entry uri; absent = follow global. */
        val encryptOverrides: Map<String, Boolean>,
    )

    private fun decodeFolders(backup: JsonObject): DecodedFolders {
        // saf_folders wins when it is an array (an explicit empty array means
        // the Kotlin client has no trees). A missing key or JSON null is a
        // profile written before the Kotlin client, so the Flutter local-path
        // entries are used instead.
        val saf = backup["saf_folders"] as? JsonArray ?: return decodeFlutterFolders(backup)
        val entries = mutableListOf<FolderEntry>()
        val overrides = mutableMapOf<String, Boolean>()
        saf.forEach { element ->
            val item = element as? JsonObject ?: return@forEach
            val uri = item.string("uri")?.takeIf { it.isNotBlank() } ?: return@forEach
            val name = item.string("name")?.takeIf { it.isNotBlank() } ?: folderName(uri)
            val dir = item.string("dest")?.takeIf { it.isNotBlank() }
            entries += FolderEntry(
                uri = uri,
                name = name,
                dir = dir,
                deleteRemoved = item.bool("delete_removed") == true,
            )
            item.bool("encrypt")?.let { overrides[uri] = it }
        }
        return DecodedFolders(entries, overrides)
    }

    private fun decodeFlutterFolders(backup: JsonObject): DecodedFolders {
        val array = backup["folders"] as? JsonArray ?: return DecodedFolders(emptyList(), emptyMap())
        val entries = mutableListOf<FolderEntry>()
        val overrides = mutableMapOf<String, Boolean>()
        array.forEach { element ->
            val item = element as? JsonObject ?: return@forEach
            // Flutter writes a staged local path here (the Go core cannot read
            // content:// trees); the path is both the stable id and what
            // BackupRunner's local folder source reads.
            val local = item.string("local")?.trim()?.takeIf { it.isNotBlank() } ?: return@forEach
            val dir = item.string("dest")?.trim()?.takeIf { it.isNotBlank() }
            entries += FolderEntry(uri = local, name = folderName(local), dir = dir)
            item.bool("encrypt")?.let { overrides[local] = it }
        }
        return DecodedFolders(entries, overrides)
    }

    private data class FolderEncryption(
        val folderEncrypt: Boolean,
        val encryptedFolders: Set<String>?,
    )

    private fun decodeFolderEncryption(backup: JsonObject, folders: DecodedFolders): FolderEncryption {
        val global = backup.bool("encrypt") ?: false
        // An explicit scope array (including an empty one) is the Kotlin
        // client's own choice and wins over per-item flags.
        backup.stringSet("encrypted_folders")?.let { scope ->
            return FolderEncryption(folderEncrypt = global, encryptedFolders = scope)
        }
        if (folders.encryptOverrides.isEmpty()) {
            return FolderEncryption(folderEncrypt = global, encryptedFolders = null)
        }
        // Flutter allows a per-folder encrypt override while 加密备份 is off.
        // Kotlin's model is "global switch plus a scope", so the effective
        // choice is preserved by turning the global switch on and narrowing
        // the scope to exactly the trees that would be encrypted.
        val effective = folders.entries.associate { entry ->
            entry.uri to (folders.encryptOverrides[entry.uri] ?: global)
        }
        return FolderEncryption(
            folderEncrypt = global || effective.values.any { it },
            encryptedFolders = effective.filterValues { it }.keys,
        )
    }

    private fun folderName(path: String): String {
        val trimmed = path.trimEnd('/')
        val cut = trimmed.lastIndexOf('/')
        val name = if (cut >= 0) trimmed.substring(cut + 1) else trimmed
        return name.ifBlank { UNKNOWN_FOLDER_NAME }
    }

    // ---- enums -----------------------------------------------------------

    private fun themeFrom(value: String?): ThemeMode {
        val key = value?.trim()?.lowercase() ?: return ThemeMode.System
        return ThemeMode.entries.firstOrNull { it.name.lowercase() == key } ?: ThemeMode.System
    }

    private fun encryptModeFrom(value: String?): EncryptMode {
        val key = value?.trim()?.lowercase() ?: return EncryptMode.Passphrase
        return EncryptMode.entries.firstOrNull { it.name.lowercase() == key } ?: EncryptMode.Passphrase
    }

    private fun launcherIconFrom(value: String?): LauncherIcon =
        launcherIconOrNull(value) ?: LauncherIcon.Classic

    /**
     * Parses a stored `launcher_icon` value, or returns null when the value is
     * missing or unrecognised (so callers can tell an explicit Classic apart
     * from garbage). Case-insensitive, ignores underscores, and accepts the
     * common alias spellings such as `intl` and `new_year`.
     */
    fun launcherIconOrNull(value: String?): LauncherIcon? {
        val key = value?.trim()?.lowercase()?.replace("_", "") ?: return null
        return when (key) {
            "intl" -> LauncherIcon.International
            else -> LauncherIcon.entries.firstOrNull {
                it.name.lowercase().replace("_", "") == key
            }
        }
    }

    /** A positive number as JSON, else null so the Go *OrDefault fallback applies. */
    private fun positiveOrNull(value: Int): kotlinx.serialization.json.JsonElement =
        if (value > 0) JsonPrimitive(value) else JsonNull

    // ---- JSON reading helpers --------------------------------------------

    /** A primitive's text, null for a missing key or JSON null. */
    private fun JsonObject.string(key: String): String? {
        val value = this[key] as? JsonPrimitive ?: return null
        if (value is JsonNull) return null
        return value.content
    }

    private fun JsonObject.bool(key: String): Boolean? = when (string(key)?.trim()?.lowercase()) {
        "true", "1" -> true
        "false", "0" -> false
        else -> null
    }

    private fun JsonObject.int(key: String): Int? = string(key)?.trim()?.toIntOrNull()

    private fun JsonObject.longSet(key: String): Set<Long>? {
        val array = this[key] as? JsonArray ?: return null
        return array.mapNotNull { element ->
            val primitive = element as? JsonPrimitive ?: return@mapNotNull null
            if (primitive is JsonNull) return@mapNotNull null
            primitive.content.trim().toLongOrNull()
        }.toSet()
    }

    private fun JsonObject.stringSet(key: String): Set<String>? {
        val array = this[key] as? JsonArray ?: return null
        return array.mapNotNull { element ->
            val primitive = element as? JsonPrimitive ?: return@mapNotNull null
            if (primitive is JsonNull) return@mapNotNull null
            primitive.content
        }.toSet()
    }

    private fun JsonObject.longStringMap(key: String): Map<Long, String> {
        val obj = this[key] as? JsonObject ?: return emptyMap()
        val out = mutableMapOf<Long, String>()
        obj.forEach { (rawKey, element) ->
            val bucketId = rawKey.trim().toLongOrNull() ?: return@forEach
            val value = (element as? JsonPrimitive)
                ?.takeUnless { it is JsonNull }
                ?.content
                ?.trim()
                ?.takeIf { it.isNotBlank() }
                ?: return@forEach
            out[bucketId] = value
        }
        return out
    }

    private fun JsonObject.longBoolMap(key: String): Map<Long, Boolean> {
        val obj = this[key] as? JsonObject ?: return emptyMap()
        val out = mutableMapOf<Long, Boolean>()
        obj.forEach { (rawKey, element) ->
            val bucketId = rawKey.trim().toLongOrNull() ?: return@forEach
            val value = (element as? JsonPrimitive)
                ?.takeUnless { it is JsonNull }
                ?.content
                ?.trim()
                ?.lowercase()
            val parsed = when (value) {
                "true", "1" -> true
                "false", "0" -> false
                else -> return@forEach
            }
            out[bucketId] = parsed
        }
        return out
    }
}
