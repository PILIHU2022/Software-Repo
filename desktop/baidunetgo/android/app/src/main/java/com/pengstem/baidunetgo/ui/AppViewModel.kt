package com.pengstem.baidunetgo.ui

import android.annotation.SuppressLint
import android.app.Application
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Environment
import android.os.PowerManager
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.annotation.StringRes
import androidx.core.content.FileProvider
import androidx.documentfile.provider.DocumentFile
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import com.pengstem.baidunetgo.BaiduNetGoApplication
import com.pengstem.baidunetgo.BuildConfig
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.AppContainer
import com.pengstem.baidunetgo.data.AppSettings
import com.pengstem.baidunetgo.data.BackupBus
import com.pengstem.baidunetgo.data.BackupScheduler
import com.pengstem.baidunetgo.data.BackupStatus
import com.pengstem.baidunetgo.data.ConflictAction
import com.pengstem.baidunetgo.data.DedupKey
import com.pengstem.baidunetgo.data.EncryptMode
import com.pengstem.baidunetgo.data.FolderEntry
import com.pengstem.baidunetgo.data.GoCoreStatus
import com.pengstem.baidunetgo.data.LastResult
import com.pengstem.baidunetgo.data.LauncherIcon
import com.pengstem.baidunetgo.data.LauncherIcons
import com.pengstem.baidunetgo.data.MediaPermissions
import com.pengstem.baidunetgo.data.RemoteFile
import com.pengstem.baidunetgo.data.RunFinished
import com.pengstem.baidunetgo.data.RunKind
import com.pengstem.baidunetgo.data.SafStaging
import com.pengstem.baidunetgo.data.ThemeMode
import com.pengstem.baidunetgo.data.TransferRecord
import com.pengstem.baidunetgo.data.UpdateChecker
import com.pengstem.baidunetgo.data.UpdateLogic
import com.pengstem.baidunetgo.data.VideoQuality
import com.pengstem.baidunetgo.data.albumDestination
import com.pengstem.baidunetgo.data.anyAlbumEncrypted
import com.pengstem.baidunetgo.data.anyFolderEncrypted
import com.pengstem.baidunetgo.data.isValidUpdateFeedUrl
import com.pengstem.baidunetgo.data.normalizeAccentColor
import com.pengstem.baidunetgo.data.toDedupGroups
import com.pengstem.baidunetgo.data.toRemoteFile
import com.pengstem.baidunetgo.goapi.BackupKey
import com.pengstem.baidunetgo.goapi.BackupStatus as GoBackupStatus
import com.pengstem.baidunetgo.goapi.BngApi
import com.pengstem.baidunetgo.goapi.BngApiException
import com.pengstem.baidunetgo.goapi.BngEventTypes
import com.pengstem.baidunetgo.goapi.CoreStatus
import com.pengstem.baidunetgo.goapi.QrLoginState
import com.pengstem.baidunetgo.goapi.TransferState
import com.pengstem.baidunetgo.goapi.TransferTask
import com.pengstem.baidunetgo.goapi.TuneStatus
import com.pengstem.baidunetgo.goapi.UndoStatus
import com.pengstem.baidunetgo.service.BackupService
import com.pengstem.baidunetgo.ui.components.netdiskAncestorStack
import com.pengstem.baidunetgo.ui.dedup.DedupModel
import java.io.File
import java.io.IOException
import okhttp3.OkHttpClient
import okhttp3.Request
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The app's only ViewModel: owns [AppUiState], all persistence and every
 * long-running operation. IO always runs on [Dispatchers.IO]; QR decoding (CPU)
 * runs on [Dispatchers.Default].
 *
 * Backups started from the UI are executed by [BackupService] (so they survive
 * leaving the app); this ViewModel only starts/cancels them and observes
 * [BackupBus].
 */
class AppViewModel(application: Application) : AndroidViewModel(application) {

    private val container: AppContainer = (application as BaiduNetGoApplication).container

    // Application context only (never an Activity): it outlives this ViewModel.
    @SuppressLint("StaticFieldLeak")
    private val context = application.applicationContext

    private val _ui = MutableStateFlow(AppUiState())
    val uiState: StateFlow<AppUiState> = _ui.asStateFlow()

    /** Non-fatal Go-core startup failure; surfaced in [AppUiState.coreError]. */
    private val coreError: String? = (container.goCore as? GoCoreStatus.Failed)?.message

    /** One-shot snackbar messages; never secrets, never stack traces. */
    private val _messages = MutableSharedFlow<String>(extraBufferCapacity = 8)
    val messages: SharedFlow<String> = _messages.asSharedFlow()

    private val settingsWrites = Channel<AppSettings>(Channel.CONFLATED)
    private var qrJob: Job? = null
    private var accountJob: Job? = null
    private var filesJob: Job? = null
    private var searchJob: Job? = null
    private var dedupJob: Job? = null
    /** Follows a probe with snapshot polls as a fallback to the SSE tune events. */
    private var tuneFollowJob: Job? = null

    /** In-memory listing cache so revisiting a folder shows it at once (per session). */
    private val filesCache = mutableMapOf<String, List<RemoteFile>>()
    private var folderStatuses: Map<String, BackupStatus> = emptyMap()
    private var albumStatuses: Map<Long, BackupStatus> = emptyMap()

    /**
     * Plain HTTP client for the Go core's loopback stream server. The preview
     * and video addresses it hands out carry their own random token, so no
     * netdisk cookie, header or API token is needed here.
     */
    private val mediaClient: OkHttpClient by lazy { BngApi.defaultClient() }

    // Update checking: one fetcher, the per-process throttle timestamp and a
    // flag so the launch check happens at most once per process.
    private val updateChecker = UpdateChecker()
    private var lastUpdateCheckAt = 0L
    private var autoUpdateCheckScheduled = false

    // Launch backup and conflict dialog plumbing. [uiVisible] mirrors the
    // activity's resumed state: conflicts are only asked while it is on screen,
    // and the automatic launch run never starts in the background.
    private var uiVisible = false
    private var openBackupScheduled = false
    private var openAlbumPending = false

    /**
     * Download task ids already handled for the SAF copy target: copied, or
     * skipped because no system folder was selected when they finished (the
     * Flutter client behaves the same, so picking a folder later never copies
     * older downloads). Only touched on the main dispatcher: the SSE collector
     * and bootstrap both run there.
     */
    private val handledDownloads = mutableSetOf<Long>()

    init {
        viewModelScope.launch(Dispatchers.IO) {
            for (settings in settingsWrites) {
                // The Go settings.json is the authority now; a missing core
                // makes save a no-op (the UI keeps the in-memory state).
                runCatching { container.goSettings.save(settings) }
                runCatching { BackupScheduler.apply(context, settings) }
                // The Go core writes downloads to this directory; make sure a
                // newly chosen one exists before the next download needs it.
                ensureDownloadDir(settings.downloadDir)
            }
        }
        bootstrap()
        observeBus()
    }

    // ---------------------------------------------------------------- boot

    private fun bootstrap() {
        viewModelScope.launch {
            // Settings come from the Go core's settings.json (mapped to the
            // Kotlin model); a failed launch/read falls back to defaults.
            var settings = withContext(Dispatchers.IO) { container.goSettings.load() }
            // A profile that predates the Go settings document has no
            // launcher_icon key. Keep the alias the manifest still has
            // enabled (the old Kotlin client's choice) instead of forcing
            // Classic, which would disable the alias this activity was
            // launched through and close the app.
            // null = the core or the read was unavailable (the settings above are
            // Kotlin defaults); false/true = the document was read successfully.
            val explicitLauncherIcon = withContext(Dispatchers.IO) {
                container.goSettings.hasExplicitLauncherIcon()
            }
            if (explicitLauncherIcon == false) {
                val currentIcon = withContext(Dispatchers.IO) {
                    runCatching { LauncherIcons.current(context) }.getOrNull()
                }
                if (currentIcon != null && currentIcon != settings.launcherIcon) {
                    settings = settings.copy(launcherIcon = currentIcon)
                    withContext(Dispatchers.IO) {
                        runCatching { container.goSettings.save(settings) }
                    }
                }
            }
            // 下载位置: on Android the Go core can only write an ordinary
            // directory, so the first launch without a chosen location uses the
            // app-private filesDir/downloads (the Flutter client makes the same
            // choice). A profile that already named a directory keeps it.
            if (settings.downloadDir.isBlank()) {
                val staging = privateDownloadDir()
                withContext(Dispatchers.IO) { runCatching { File(staging).mkdirs() } }
                settings = settings.copy(downloadDir = staging)
                // Only write it back when the document was read successfully:
                // a failed load gives Kotlin defaults, and saving those would
                // replace the real profile. Without the write the in-memory
                // default still works, and the next settings change saves it.
                if (explicitLauncherIcon != null) {
                    withContext(Dispatchers.IO) {
                        runCatching { container.goSettings.save(settings) }
                    }
                }
            } else {
                withContext(Dispatchers.IO) { ensureDownloadDir(settings.downloadDir) }
            }
            val statuses = withContext(Dispatchers.IO) {
                Triple(
                    container.statusStore.loadFolders(),
                    container.statusStore.loadAlbums(),
                    container.statusStore.lastFolderResult() to container.statusStore.lastAlbumResult(),
                )
            }
            val history = withContext(Dispatchers.IO) { container.transferStore.load() }
            val api = container.bngApi
            // 网络与省电：启动时先读一次并推给核心，这样下一步的 backupStatus
            // 就带着正确的 autoBlocked；bootstrap 末尾还会启动 10 秒轮询。
            refreshNetworkNow()
            // The Go core is the session authority: it boots the saved
            // session.enc in the background and reports phase, account and
            // quota here. No Kotlin session document is read.
            val coreStatus = if (api != null) {
                withContext(Dispatchers.IO) { runCatching { api.status() }.getOrNull() }
            } else {
                null
            }
            val backup = if (api != null) {
                withContext(Dispatchers.IO) { runCatching { api.backupStatus() }.getOrNull() }
            } else {
                null
            }
            // The Go core keeps the undo stack (rename/mkdir/move/copy/delete);
            // read its depth/label now so the 撤销 button starts in the right state.
            val undo = if (api != null) {
                withContext(Dispatchers.IO) { runCatching { api.undoStatus() }.getOrNull() }
            } else {
                null
            }
            // 自动优化传输: the plan in force and the last measurement / probe.
            val tune = if (api != null) {
                withContext(Dispatchers.IO) { runCatching { api.tuneStatus() }.getOrNull() }
            } else {
                null
            }
            // Seed the SAF download-copy bookkeeping with the downloads that
            // were already finished when the app started, so selecting a folder
            // later never copies yesterday's downloads (the Flutter client
            // seeds its handled set the same way).
            val transfers = if (api != null) {
                withContext(Dispatchers.IO) { runCatching { api.transfers() }.getOrNull() }
            } else {
                null
            }
            transfers?.tasks?.forEach { task ->
                if (task.kind == "download" && task.isDone) handledDownloads.add(task.id)
            }
            val albumPermission = MediaPermissions.granted(context)
            folderStatuses = statuses.first
            albumStatuses = statuses.second
            val account = coreStatus?.let { status -> accountFrom(status) }
            val signedIn = coreStatus?.isReady == true
            _ui.update {
                it.copy(
                    booting = false,
                    coreError = coreError,
                    session = if (signedIn) SessionState.SignedIn(account) else SessionState.SignedOut,
                    account = account,
                    settings = settings,
                    tune = tune,
                    passphraseSet = backup?.passSet ?: false,
                    recipients = backup?.recipients?.map { key -> recipientUi(key) } ?: emptyList(),
                    signer = backup?.signer?.let { key -> signerUi(key) },
                    backupAutoBlocked = backup?.autoBlocked ?: "",
                    folders = deriveFolders(settings, folderStatuses),
                    files = it.files.copy(
                        undoDepth = undo?.depth?.coerceAtLeast(0) ?: 0,
                        undoLabel = undo?.label ?: "",
                    ),
                    albumPermission = albumPermission,
                    lastFolderResult = statuses.third.first,
                    lastAlbumResult = statuses.third.second,
                    history = history,
                )
            }
            // Make sure periodic jobs exist after an app update / first launch.
            withContext(Dispatchers.IO) { runCatching { BackupScheduler.apply(context, settings) } }
            // Re-assert the persisted launcher icon: a reinstall / settings
            // reset can leave the manifest default (classic) enabled even
            // though the user picked another one.
            runCatching { withContext(Dispatchers.IO) { LauncherIcons.apply(context, settings.launcherIcon) } }
            if (signedIn) {
                if (account == null) refreshAccount()
                scheduleAutoUpdateCheck()
                scheduleOpenBackup()
            }
            if (api != null && tune != null && tune.running) followTune(api, tune)
            if (albumPermission) refreshAlbums()
            startNetworkPolling()
            // The core's boot (reading session.enc, fetching the account) runs
            // after startup, so the final login state arrives as a status event.
            observeCoreEvents(api)
        }
    }

    private fun observeBus() {
        viewModelScope.launch {
            combine(BackupBus.folder, BackupBus.album) { folder, album -> folder to album }
                .collect { (folder, album) ->
                    _ui.update { it.copy(folderRun = folder, albumRun = album) }
                }
        }
        viewModelScope.launch {
            BackupBus.events.collect { event ->
                onRunFinished(event)
                onRunFinishedForOpenBackup(event)
            }
        }
        // The 备份冲突 dialog: the service publishes a batch and suspends until
        // the user answers. Anything that ends the wait (answer, 取消, timeout,
        // the activity pausing) publishes null again and takes the dialog away.
        viewModelScope.launch {
            container.conflicts.pending.collect { pending ->
                _ui.update { it.copy(pendingConflicts = pending) }
            }
        }
    }

    // ------------------------------------------------------- Go core bridge

    /** The Go API, or the error the UI shows when the core is not running. */
    private fun requireApi(): BngApi =
        container.bngApi ?: throw IllegalStateException(coreError ?: "Go 核心未运行")

    /** Whether a failure means the Go core's netdisk session has expired. */
    private fun Throwable.isSessionExpired(): Boolean =
        (this is BngApiException && statusCode == 401) ||
            message?.contains("登录已失效") == true

    /**
     * The Go core dropped the session (an operation answered 401): sign the UI
     * out and clear the listing cache. The core's backup keys, passphrase and
     * settings are deliberately left alone, exactly as on `/api/logout`.
     */
    private suspend fun onSessionExpired() {
        accountJob?.cancel()
        tuneFollowJob?.cancel()
        tuneFollowJob = null
        withContext(Dispatchers.IO) { runCatching { container.bngApi?.signOut() } }
        filesCache.clear()
        _ui.update {
            it.copy(
                session = SessionState.SignedOut,
                account = null,
                accountLoading = false,
                files = it.files.copy(
                    loading = false,
                    refreshing = false,
                    searching = false,
                    uploading = false,
                    uploadName = "",
                    undoDepth = 0,
                    undoLabel = "",
                ),
                pendingFileConflict = null,
                shareLink = null,
                tune = null,
                dedup = it.dedup.copy(scanning = false, busy = false, currentDir = ""),
            )
        }
        _messages.tryEmit(str(R.string.error_session_expired))
    }

    /** The account the Go core reports for `/api/status`, or null while signed out. */
    private fun accountFrom(status: CoreStatus): AccountUi? {
        val user = status.user ?: return null
        return AccountUi(
            name = user.name,
            vipType = user.vip,
            // Baidu hands out the profile photo on an http:// host, which Android 9+
            // blocks; its image host serves https too.
            avatarUrl = user.avatarUrl.replaceFirst("http://", "https://"),
            used = status.quota?.used ?: 0L,
            total = status.quota?.total ?: 0L,
        )
    }

    private fun recipientUi(key: BackupKey): RecipientUi =
        RecipientUi(
            keyId = key.id,
            userId = backupUserId(key.name, key.email),
            fingerprint = key.fingerprint,
        )

    private fun signerUi(key: BackupKey): SignerUi =
        SignerUi(userId = backupUserId(key.name, key.email), fingerprint = key.fingerprint)

    /** "Name <email>", the form the 收件人 dialog shows, or null with neither. */
    private fun backupUserId(name: String, email: String): String? = when {
        name.isBlank() && email.isBlank() -> null
        email.isBlank() -> name
        name.isBlank() -> email
        else -> "$name <$email>"
    }

    /** Applies the key state of one Go `/api/backup` response to the UI. */
    private fun applyBackupStatus(status: GoBackupStatus) {
        _ui.update {
            it.copy(
                passphraseSet = status.passSet,
                recipients = status.recipients.map { key -> recipientUi(key) },
                signer = status.signer?.let { key -> signerUi(key) },
                backupAutoBlocked = status.autoBlocked,
            )
        }
    }

    /** Applies one Go core status (a status event or a login response) to the UI. */
    private fun applyCoreStatus(status: CoreStatus) {
        val account = accountFrom(status)
        val wasSignedIn = _ui.value.session is SessionState.SignedIn
        val signedIn = status.isReady
        _ui.update {
            it.copy(
                session = if (signedIn) SessionState.SignedIn(account) else SessionState.SignedOut,
                account = account,
                accountLoading = false,
                // A signed-out profile has no probe state: the 自动优化传输 card
                // shows the login hint instead of an account's old measurement.
                tune = if (signedIn) it.tune else null,
            )
        }
        if (!signedIn) {
            tuneFollowJob?.cancel()
            tuneFollowJob = null
        }
        if (signedIn && !wasSignedIn) {
            if (account == null) refreshAccount()
            scheduleAutoUpdateCheck()
            scheduleOpenBackup()
            // A session that finishes booting after start-up gets its undo stack here.
            viewModelScope.launch {
                refreshUndoStatus()
                refreshTune()
            }
        }
    }

    /**
     * Listens to the core's SSE status and backup events.
     *
     * The Go core boots the saved session in the background, so a launch that
     * raced the boot learns the final login state here; a backup event keeps
     * the passphrase/recipient/signer state aligned with the core.
     */
    private fun observeCoreEvents(api: BngApi?) {
        if (api == null) return
        viewModelScope.launch {
            try {
                api.events().collect { event ->
                    when (event.type) {
                        BngEventTypes.STATUS -> applyCoreStatus(event.status())
                        BngEventTypes.BACKUP -> applyBackupStatus(event.backupStatus())
                        // Every pushUndo/undo publishes the new depth and label.
                        BngEventTypes.UNDO -> applyUndoStatus(event.undoStatus())
                        // A finished download is copied into the chosen SAF
                        // folder (when one is set); the event carries the whole
                        // queue, like the Flutter client's `transfers` handler.
                        BngEventTypes.TRANSFERS -> handleFinishedDownloads(event.transferState())
                        // The probe publishes its stage, outcome and the plan in force.
                        BngEventTypes.TUNE -> applyTuneStatus(event.tuneStatus())
                        // Go's one-off toast (e.g. 「已继续 N 个未完成的传输」).
                        BngEventTypes.NOTICE -> {
                            val notice = event.notice()
                            if (notice.text.isNotBlank()) _messages.tryEmit(notice.text)
                        }
                        else -> Unit
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // The event stream gave up (the core is gone); the app keeps
                // working from the last known state.
            }
        }
    }

    private suspend fun onRunFinished(event: RunFinished) {
        val snapshot = withContext(Dispatchers.IO) {
            RunStoreSnapshot(
                folders = container.statusStore.loadFolders(),
                albums = container.statusStore.loadAlbums(),
                lastFolder = container.statusStore.lastFolderResult(),
                lastAlbum = container.statusStore.lastAlbumResult(),
                history = container.transferStore.load(),
            )
        }
        folderStatuses = snapshot.folders
        albumStatuses = snapshot.albums
        _ui.update { state ->
            state.copy(
                folders = deriveFolders(state.settings, snapshot.folders),
                albums = state.albums.map { it.copy(status = snapshot.albums[it.album.bucketId]) },
                lastFolderResult = snapshot.lastFolder,
                lastAlbumResult = snapshot.lastAlbum,
                history = snapshot.history,
            )
        }

        val record = event.record
        val message = when {
            event.paused -> str(R.string.notify_paused)
            event.cancelled -> str(R.string.backup_cancelled)
            record == null -> str(R.string.backup_failed, event.error ?: str(R.string.status_unknown))
            record.failed > 0 || record.errors.isNotEmpty() ->
                str(R.string.backup_failed, record.errors.firstOrNull() ?: str(R.string.transfer_failed))
            event.kind == RunKind.Album ->
                str(R.string.album_done, record.uploaded, record.skipped, record.failed)
            else -> str(R.string.backup_done, record.uploaded, record.skipped, record.failed)
        }
        _messages.tryEmit(message)
    }

    private data class RunStoreSnapshot(
        val folders: Map<String, BackupStatus>,
        val albums: Map<Long, BackupStatus>,
        val lastFolder: LastResult?,
        val lastAlbum: LastResult?,
        val history: List<TransferRecord>,
    )

    // ------------------------------------- launch backup + 备份冲突 dialog

    /**
     * The activity resumed / paused. Besides gating the conflict bridge (a run
     * that cannot show the dialog must skip those files silently), this is when
     * an automatic launch run may be scheduled: never while the app is in the
     * background.
     */
    fun setUiVisible(visible: Boolean) {
        uiVisible = visible
        container.conflicts.setVisible(visible)
        if (visible) {
            scheduleOpenBackup()
            refreshNetwork()
        }
    }

    /** 开始上传 on the 备份冲突 dialog: hand the per-file choice to the engine. */
    fun answerConflicts(actions: List<ConflictAction>) {
        val pending = _ui.value.pendingConflicts ?: return
        container.conflicts.answer(pending.id, actions)
    }

    /** 取消（停止本次备份） on the 备份冲突 dialog: stop the whole run. */
    fun cancelConflicts() {
        val pending = _ui.value.pendingConflicts ?: return
        // Cancelling the batch lets the waiting engine coroutine end; cancelling
        // the service stops the run itself (BackupBus then reports it).
        container.conflicts.cancel(pending.id)
        BackupService.cancel(context)
    }

    /**
     * Back up on app open, at most once per process: when 自动备份 is configured
     * (`intervalMinutes > 0` plus a folder set and/or the album permission, and
     * the encryption settings needed for that half are complete), start one run
     * about [OPEN_BACKUP_DELAY_MS] after the app becomes ready and visible —
     * folders first, then the albums once that run reports it finished. A run
     * already in progress, or a backgrounded app, skips the attempt; the
     * periodic WorkManager jobs are untouched.
     */
    private fun scheduleOpenBackup() {
        if (openBackupScheduled || !uiVisible) return
        val state = _ui.value
        if (state.booting || !state.hasSession) return
        if (!openBackupConfigured(state.settings, state)) return
        openBackupScheduled = true
        viewModelScope.launch {
            delay(OPEN_BACKUP_DELAY_MS)
            if (!startOpenBackup()) {
                // The app went to the background before the delay elapsed, so
                // nothing ran: let a later resume try (the process still starts
                // at most one run because [openAlbumPending] tracks the halves).
                openBackupScheduled = false
            }
        }
    }

    /**
     * Fires the launch run. Returns false only when nothing could be started
     * because the app is not visible any more; every other outcome (started,
     * skipped for a busy gate / WiFi / settings) counts as the one attempt.
     */
    private fun startOpenBackup(): Boolean {
        if (!uiVisible) return false
        val state = _ui.value
        if (state.booting || !state.hasSession) return true
        val settings = state.settings
        if (!openBackupConfigured(settings, state)) return true
        if (settings.wifiOnly && !isUnmetered()) return true
        if (BackupService.isRunActive() ||
            BackupBus.isRunning(RunKind.Folder) ||
            BackupBus.isRunning(RunKind.Album) ||
            container.runner.isBusy()
        ) {
            return true
        }
        if (settings.autoFolder && settings.folders.isNotEmpty() &&
            encryptionConfigured(settings.anyFolderEncrypted(), settings, state)
        ) {
            val started = startAutomaticRun(RunKind.Folder)
            // The album half follows when that folder run reports finished.
            openAlbumPending = started && albumRunWanted(settings, state)
        } else if (albumRunWanted(settings, state)) {
            startAutomaticRun(RunKind.Album)
        }
        return true
    }

    /**
     * The folder half of the launch run finished: run the albums next, once the
     * service has finished tearing the folder run down (a start while it still
     * runs would be ignored) and only when the app is still on screen.
     */
    private fun onRunFinishedForOpenBackup(event: RunFinished) {
        if (!openAlbumPending) return
        if (event.kind != RunKind.Folder) return
        openAlbumPending = false
        // A paused folder run does not open the album half: the user stopped
        // the backup on purpose, and 继续 resumes the same run later.
        if (event.paused) return
        if (event.cancelled) return
        viewModelScope.launch {
            var waited = 0L
            while (BackupService.isRunActive() && waited < OPEN_BACKUP_IDLE_WAIT_MS) {
                delay(OPEN_BACKUP_IDLE_POLL_MS)
                waited += OPEN_BACKUP_IDLE_POLL_MS
            }
            if (BackupService.isRunActive()) return@launch
            if (!uiVisible) return@launch
            val state = _ui.value
            if (state.booting || !state.hasSession) return@launch
            val settings = state.settings
            if (settings.intervalMinutes <= 0) return@launch
            if (!albumRunWanted(settings, state)) return@launch
            if (settings.wifiOnly && !isUnmetered()) return@launch
            if (BackupBus.isRunning(RunKind.Album) || container.runner.isBusy()) return@launch
            startAutomaticRun(RunKind.Album)
        }
    }

    /**
     * Starts a run that the user did not press for. A foreground-service start
     * can be refused when the app slipped into the background between the
     * visibility check and this call (Android 12+); an automatic run must never
     * crash the app for that, so the refusal just means "nothing ran".
     */
    private fun startAutomaticRun(kind: RunKind): Boolean =
        runCatching { BackupService.start(context, kind) }.isSuccess

    /** Whether anything at all would be backed up on open (before WiFi checks). */
    private fun openBackupConfigured(settings: AppSettings, state: AppUiState): Boolean {
        // 仅手动 (intervalMinutes == 0) never runs anything on open; the user
        // pressed 立即备份 for that.
        if (settings.intervalMinutes <= 0) return false
        if (!settings.dest.startsWith("/")) return false
        val folder = settings.autoFolder && settings.folders.isNotEmpty() &&
            encryptionConfigured(settings.anyFolderEncrypted(), settings, state)
        return folder || albumRunWanted(settings, state)
    }

    /** The album half of the launch run: auto backup on, permission, keys ready. */
    private fun albumRunWanted(settings: AppSettings, state: AppUiState): Boolean =
        settings.autoAlbum &&
            state.selectedAlbumCount > 0 &&
            MediaPermissions.granted(context) &&
            encryptionConfigured(settings.anyAlbumEncrypted(), settings, state)

    /**
     * [encryptionReady] without the snackbar, for automatic (silent) starts.
     *
     * [encrypt] says whether anything in the run is actually in the encryption
     * scope (`settings.anyFolderEncrypted()` / `anyAlbumEncrypted()`), not
     * merely whether the feature is switched on: a run that encrypts nothing is
     * a plain run and needs no passphrase, recipients or signer.
     */
    private fun encryptionConfigured(
        encrypt: Boolean,
        settings: AppSettings,
        state: AppUiState,
    ): Boolean {
        if (!encrypt) return true
        val mode = settings.encryptMode
        if (mode != EncryptMode.Keys && !state.passphraseSet) return false
        if (mode != EncryptMode.Passphrase && state.recipients.isEmpty()) return false
        if (settings.sign && state.signer == null) return false
        return true
    }

    /** Whether the active network is unmetered (WiFi / Ethernet), as the worker checks. */
    private fun isUnmetered(): Boolean {
        val manager = context.getSystemService(ConnectivityManager::class.java) ?: return false
        val network = manager.activeNetwork ?: return false
        val capabilities = manager.getNetworkCapabilities(network) ?: return false
        return capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    }

    /**
     * 读一次当前网络与省电状态（对齐 Flutter PlatformBridge.networkState）：
     * connected = 拿到活动网络的能力；wifi = Wi-Fi 或以太网；metered = 没有
     * NOT_METERED；powerSave = PowerManager.isPowerSaveMode。任何一步失败都
     * 给中性值（不计流量、没有省电），不抛。
     */
    private fun readNetworkState(): NetworkUi {
        var connected = false
        var wifi = false
        var metered = false
        var powerSave = false
        try {
            val manager = context.getSystemService(ConnectivityManager::class.java)
            val network = manager?.activeNetwork
            val caps = if (manager != null && network != null) {
                manager.getNetworkCapabilities(network)
            } else {
                null
            }
            if (caps != null) {
                connected = true
                wifi = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
                metered = !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
            }
        } catch (_: Throwable) {
            // 没有权限或系统拒绝查询：当作不计流量。
        }
        try {
            val manager = context.getSystemService(PowerManager::class.java)
            powerSave = manager?.isPowerSaveMode ?: false
        } catch (_: Throwable) {
            // 省电模式读不到时当作没开。
        }
        return NetworkUi(connected = connected, wifi = wifi, metered = metered, powerSave = powerSave)
    }

    /** 重新读一次网络与省电状态，更新界面并推给 Go 核心（失败时静默）。 */
    suspend fun refreshNetworkNow() {
        val next = readNetworkState()
        if (_ui.value.network != next) _ui.update { it.copy(network = next) }
        runCatching {
            container.bngApi?.setNetworkState(
                metered = next.connected && next.metered,
                powerSave = next.powerSave,
            )
        }
    }

    /** 在 viewModelScope 里刷新网络状态（onResume 等同步入口用）。 */
    fun refreshNetwork() {
        viewModelScope.launch { refreshNetworkNow() }
    }

    /** 每 [NETWORK_POLL_INTERVAL_MS] 刷新一次网络与省电状态。 */
    private fun startNetworkPolling() {
        viewModelScope.launch {
            while (isActive) {
                delay(NETWORK_POLL_INTERVAL_MS)
                refreshNetworkNow()
            }
        }
    }

    // ------------------------------------------------------------- sign-in

    /** Starts (or refreshes) QR sign-in and polls it every two seconds. */
    fun startQrLogin() {
        if (qrJob?.isActive == true) return
        qrJob = viewModelScope.launch {
            _ui.update { it.copy(signIn = SignInUi(loading = true)) }
            try {
                val qr = withContext(Dispatchers.IO) { requireApi().startQrLogin() }
                val bitmap = withContext(Dispatchers.Default) {
                    qr.imageBytes()?.let { png -> decodeBitmap(png) }
                }
                if (bitmap == null) {
                    _ui.update {
                        it.copy(signIn = SignInUi(phase = QrPhase.Error, error = str(R.string.signin_qr_error, "PNG")))
                    }
                    return@launch
                }
                _ui.update { it.copy(signIn = SignInUi(qr = bitmap, phase = QrPhase.Waiting)) }
                while (isActive) {
                    delay(POLL_INTERVAL_MS)
                    val result = try {
                        withContext(Dispatchers.IO) { requireApi().pollQrLogin() }
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        _ui.update {
                            it.copy(signIn = it.signIn.copy(loading = false, error = e.displayMessage()))
                        }
                        return@launch
                    }
                    when (result.state) {
                        QrLoginState.Waiting -> _ui.update { it.copy(signIn = it.signIn.copy(phase = QrPhase.Waiting)) }
                        QrLoginState.Scanned -> _ui.update { it.copy(signIn = it.signIn.copy(phase = QrPhase.Scanned)) }
                        QrLoginState.Confirmed -> {
                            _ui.update { it.copy(signIn = it.signIn.copy(phase = QrPhase.Confirmed)) }
                            // The Go core finishes the sign-in before answering the
                            // poll; the response carries the fresh status.
                            val status = result.status
                                ?: withContext(Dispatchers.IO) { requireApi().status() }
                            applyCoreStatus(status)
                            return@launch
                        }
                        QrLoginState.Expired -> {
                            _ui.update { it.copy(signIn = it.signIn.copy(phase = QrPhase.Expired)) }
                            return@launch
                        }
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _ui.update {
                    it.copy(signIn = it.signIn.copy(loading = false, phase = QrPhase.Error, error = e.displayMessage()))
                }
            }
        }
    }

    /** Called when the sign-in screen leaves composition. */
    fun stopQrLogin() {
        qrJob?.cancel()
        qrJob = null
    }

    /** Cookie fallback: BDUSS + STOKEN, verified by the Go core's `/api/login/cookie`. */
    fun loginWithCookies(bduss: String, stoken: String) {
        qrJob?.cancel()
        qrJob = null
        if (bduss.isBlank() || stoken.isBlank()) {
            _ui.update { it.copy(signIn = it.signIn.copy(error = str(R.string.signin_cookie_missing))) }
            return
        }
        viewModelScope.launch {
            _ui.update { it.copy(signIn = it.signIn.copy(loading = true, error = null)) }
            val cookie = "BDUSS=${bduss.trim()}; STOKEN=${stoken.trim()}"
            try {
                val status = withContext(Dispatchers.IO) { requireApi().signInCookie(cookie) }
                applyCoreStatus(status)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // A failed cookie sign-in leaves no session; make sure the core
                // is back on the login screen, as the old client's cleanup was.
                withContext(Dispatchers.IO) { runCatching { container.bngApi?.signOut() } }
                _ui.update {
                    it.copy(
                        session = SessionState.SignedOut,
                        account = null,
                        signIn = it.signIn.copy(loading = false, error = e.displayMessage()),
                    )
                }
            }
        }
    }

    /**
     * Cookie login with the whole header collected by the in-app WebView.
     *
     * Unlike [loginWithCookies] (BDUSS + STOKEN from the dialog), the WebView
     * may return the full `Cookie` header, sometimes with BDUSS only. A BDUSS
     * is required; the whole string goes to the Go core's `/api/login/cookie`
     * unchanged (it trims a `Cookie:` prefix itself), and the session is
     * updated exactly as a dialog sign-in.
     */
    fun loginWithCookie(cookie: String) {
        qrJob?.cancel()
        qrJob = null
        val raw = cookie.trim()
        if (!raw.contains("BDUSS=")) {
            _ui.update {
                it.copy(signIn = it.signIn.copy(error = str(R.string.error_generic, "Cookie 中没有 BDUSS")))
            }
            return
        }
        viewModelScope.launch {
            _ui.update { it.copy(signIn = it.signIn.copy(loading = true, error = null)) }
            try {
                val status = withContext(Dispatchers.IO) { requireApi().signInCookie(raw) }
                applyCoreStatus(status)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // A failed sign-in leaves no session; make sure the core is
                // back on the login screen, as the dialog path does.
                withContext(Dispatchers.IO) { runCatching { container.bngApi?.signOut() } }
                _ui.update {
                    it.copy(
                        session = SessionState.SignedOut,
                        account = null,
                        signIn = it.signIn.copy(loading = false, error = e.displayMessage()),
                    )
                }
            }
        }
    }

    /**
     * Sign out from 设置. The Go core clears `session.enc` and drops the netdisk
     * client, but keeps the backup passphrase, keys and settings (the Flutter
     * client behaves the same); the UI only resets its session and display
     * caches.
     */
    fun signOut() {
        qrJob?.cancel()
        accountJob?.cancel()
        filesJob?.cancel()
        searchJob?.cancel()
        dedupJob?.cancel()
        tuneFollowJob?.cancel()
        tuneFollowJob = null
        _ui.value.pendingConflicts?.let { container.conflicts.cancel(it.id) }
        BackupService.cancel(context)
        BackupScheduler.cancelAll(context)
        val previous = _ui.value
        viewModelScope.launch {
            withContext(Dispatchers.IO) {
                runCatching { container.bngApi?.signOut() }
                runCatching { container.statusStore.clear() }
                runCatching { container.transferStore.clear() }
            }
            folderStatuses = emptyMap()
            albumStatuses = emptyMap()
            filesCache.clear()
            _ui.value = AppUiState(
                booting = false,
                session = SessionState.SignedOut,
                settings = previous.settings,
                albumPermission = MediaPermissions.granted(context),
                passphraseSet = previous.passphraseSet,
                recipients = previous.recipients,
                signer = previous.signer,
                coreError = coreError,
            )
            _messages.tryEmit(str(R.string.settings_signed_out))
        }
    }

    // ------------------------------------------------------------- account

    /** Re-reads the account and quota from the Go core's `/api/status`. */
    fun refreshAccount() {
        accountJob?.cancel()
        accountJob = viewModelScope.launch {
            _ui.update { it.copy(accountLoading = true) }
            try {
                val status = withContext(Dispatchers.IO) { requireApi().status() }
                val account = accountFrom(status)
                if (status.isReady) {
                    _ui.update {
                        it.copy(
                            account = account,
                            accountLoading = false,
                            session = SessionState.SignedIn(account),
                        )
                    }
                } else {
                    _ui.update {
                        it.copy(account = null, accountLoading = false, session = SessionState.SignedOut)
                    }
                    _messages.tryEmit(str(R.string.error_session_expired))
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // Offline at launch is not a sign-out: keep the session, tell the user.
                _ui.update { it.copy(accountLoading = false) }
                _messages.tryEmit(str(R.string.error_generic, e.displayMessage()))
            }
        }
    }

    // -------------------------------------------------------------- albums

    fun refreshAlbums() {
        if (!MediaPermissions.granted(context)) {
            _ui.update { it.copy(albumPermission = false, albumsLoading = false) }
            return
        }
        viewModelScope.launch {
            _ui.update { it.copy(albumsLoading = true, albumPermission = true) }
            val albums = withContext(Dispatchers.IO) {
                runCatching { container.mediaScanner.scanBlocking() }.getOrDefault(emptyList())
            }
            _ui.update { state ->
                state.copy(
                    albumsLoading = false,
                    albumPermission = MediaPermissions.granted(context),
                    albums = albums.map { album ->
                        AlbumUi(
                            album = album,
                            selected = album.bucketId in state.settings.selectedAlbums,
                            status = albumStatuses[album.bucketId],
                        )
                    },
                )
            }
        }
    }

    /** Result of the runtime media permission request. */
    fun onMediaPermissionResult(granted: Boolean) {
        _ui.update { it.copy(albumPermission = granted) }
        if (granted) refreshAlbums()
    }

    /**
     * Selects or deselects one album for backup. When the encryption scope is
     * an explicit set it follows the selection: an album that becomes selected
     * is encrypted, one that is deselected leaves the scope. A null scope
     * already means "every selected album", so it stays null.
     */
    fun toggleAlbum(bucketId: Long) {
        updateSettings { settings ->
            val selected = settings.selectedAlbums.toMutableSet()
            val adding = bucketId !in selected
            if (adding) selected.add(bucketId) else selected.remove(bucketId)
            settings.copy(
                selectedAlbums = selected,
                encryptedAlbums = settings.encryptedAlbums?.let { scope ->
                    if (adding) scope + bucketId else scope - bucketId
                },
            )
        }
        val settings = _ui.value.settings
        _ui.update { state ->
            state.copy(albums = state.albums.map { it.copy(selected = it.album.bucketId in settings.selectedAlbums) })
        }
    }

    /** Selects every album; an explicit encryption scope grows to cover them all. */
    fun selectAllAlbums() {
        val all = _ui.value.albums.map { it.album.bucketId }.toSet()
        updateSettings { settings ->
            settings.copy(
                selectedAlbums = all,
                encryptedAlbums = settings.encryptedAlbums?.plus(all),
            )
        }
        _ui.update { state -> state.copy(albums = state.albums.map { it.copy(selected = true) }) }
    }

    /** Deselects every album; the encryption scope is left as it is. */
    fun selectNoAlbums() {
        updateSettings { it.copy(selectedAlbums = emptySet()) }
        _ui.update { state -> state.copy(albums = state.albums.map { it.copy(selected = false) }) }
    }

    // ------------------------------------------------------------- folders

    fun addFolder(uri: Uri) {
        viewModelScope.launch {
            val rawName = withContext(Dispatchers.IO) {
                runCatching { DocumentFile.fromTreeUri(context, uri)?.name }.getOrNull()
            } ?: str(R.string.backup_folders)
            val name = uniqueFolderName(rawName)
            val entry = FolderEntry(uri = uri.toString(), name = name)
            if (_ui.value.settings.folders.any { it.uri == entry.uri }) {
                _messages.tryEmit(str(R.string.backup_folder_duplicate))
                return@launch
            }
            updateSettings { settings ->
                settings.copy(
                    folders = settings.folders + entry,
                    // Under a narrowed scope a new tree starts out encrypted.
                    encryptedFolders = settings.encryptedFolders?.plus(entry.uri),
                )
            }
            _ui.update { state ->
                state.copy(folders = state.folders + FolderUi(entry, null))
            }
            _messages.tryEmit(str(R.string.backup_folder_added))
        }
    }

    fun removeFolder(entry: FolderEntry) {
        updateSettings { settings ->
            settings.copy(
                folders = settings.folders.filterNot { it.uri == entry.uri },
                // The tree is gone, so it cannot be in the encryption scope either.
                encryptedFolders = settings.encryptedFolders?.minus(entry.uri),
            )
        }
        _ui.update { state -> state.copy(folders = state.folders.filterNot { it.entry.uri == entry.uri }) }
        folderStatuses = folderStatuses - entry.uri
    }

    /**
     * Gives one configured tree its own netdisk parent directory, or puts it
     * back to following 备份到 when [dir] is `null`. A directory equal to the
     * current global [AppSettings.dest] is stored as `null` on purpose: the same
     * layout must not silently stop moving when the user changes 备份到 later.
     * The folder's card re-renders from the updated state at once.
     */
    fun setFolderDir(entry: FolderEntry, dir: String?) {
        // Both sides are already normalised (the dialog saves through
        // AppFormat.normaliseDest, setDest does the same), so a plain comparison
        // is enough to notice "this is just 备份到".
        val destination = dir?.takeUnless { it == _ui.value.settings.dest }
        updateSettings { settings ->
            settings.copy(
                folders = settings.folders.map { folder ->
                    if (folder.uri == entry.uri) folder.copy(dir = destination) else folder
                },
            )
        }
        _ui.update { state ->
            state.copy(
                folders = state.folders.map { folder ->
                    if (folder.entry.uri == entry.uri) {
                        folder.copy(entry = folder.entry.copy(dir = destination))
                    } else {
                        folder
                    }
                },
            )
        }
    }

    /**
     * Sets 相册备份's own parent directory; `null` restores the default
     * `<dest>/相册`, which is the layout every existing install has. Choosing
     * exactly that default is stored as `null` too, so it keeps following 备份到
     * rather than freezing today's global destination into the album page.
     */
    fun setAlbumDest(dir: String?) {
        val settings = _ui.value.settings
        // The default is what an unset `albumDest` would resolve to right now;
        // comparing against it (not against the current choice) means re-picking
        // a directory the user already chose never turns into "follow 备份到".
        val default = settings.copy(albumDest = null).albumDestination()
        val destination = dir?.takeUnless { it == default }
        updateSettings { it.copy(albumDest = destination) }
    }

    fun refreshFolderStatuses() {
        viewModelScope.launch {
            _ui.update { it.copy(foldersRefreshing = true) }
            val statuses = withContext(Dispatchers.IO) { container.statusStore.loadFolders() }
            folderStatuses = statuses
            _ui.update { state ->
                state.copy(
                    foldersRefreshing = false,
                    folders = deriveFolders(state.settings, statuses),
                )
            }
        }
    }

    // ------------------------------------------------------------ settings

    /** Switches the 备份 hub between 文件夹备份 (0) and 相册备份 (1). */
    fun setBackupTab(index: Int) {
        val tab = if (index == 1) 1 else 0
        _ui.update { state -> state.copy(backupTab = tab) }
    }

    fun setDest(dest: String) = updateSettings { it.copy(dest = dest) }

    fun setFolderAuto(enabled: Boolean) = updateSettings { it.copy(autoFolder = enabled) }

    fun setAlbumAuto(enabled: Boolean) = updateSettings { it.copy(autoAlbum = enabled) }

    fun setInterval(minutes: Int) = updateSettings { it.copy(intervalMinutes = minutes) }

    fun setFolderEncrypt(enabled: Boolean) = updateSettings { it.copy(folderEncrypt = enabled) }

    fun setAlbumEncrypt(enabled: Boolean) = updateSettings { it.copy(albumEncrypt = enabled) }

    fun setWifiOnly(enabled: Boolean) = updateSettings { it.copy(wifiOnly = enabled) }

    fun setConcurrency(value: Int) = updateSettings { it.copy(concurrency = value.coerceIn(1, 4)) }

    /** 下载连接数; 0 means the Go default (4). */
    fun setThreads(value: Int) = updateSettings { it.copy(threads = value.coerceIn(0, MAX_THREADS)) }

    /** 同时下载数; 0 follows Go's shared `parallel` / default (2). */
    fun setParallelDown(value: Int) =
        updateSettings { it.copy(parallelDown = value.coerceIn(0, MAX_PARALLEL_DOWN)) }

    /** 上传连接数; 0 means the Go default (4). */
    fun setUploadConns(value: Int) =
        updateSettings { it.copy(upload = value.coerceIn(0, MAX_THREADS)) }

    /** 下载限速 in MiB/s; 0 means unlimited. */
    fun setDownLimit(value: Int) =
        updateSettings { it.copy(downLimit = value.coerceIn(0, MAX_LIMIT_MBPS)) }

    /** 上传限速 in MiB/s; 0 means unlimited. */
    fun setUpLimit(value: Int) =
        updateSettings { it.copy(upLimit = value.coerceIn(0, MAX_LIMIT_MBPS)) }

    // ------------------------------------------------- 自动优化传输 / 测速

    /**
     * 自动优化传输: persists auto_tune. Turning it on applies a current
     * measurement at once; without one it starts a probe, because Go's
     * one-shot automatic attempt may already have run in an earlier session.
     */
    fun setAutoTune(enabled: Boolean) {
        updateSettings { it.copy(autoTune = enabled) }
        if (!enabled || _ui.value.session !is SessionState.SignedIn) return
        if (_ui.value.tune?.measured == true) {
            viewModelScope.launch { refreshTune() }
            return
        }
        startTune()
    }

    /** 重新测速: starts a manual probe; a no-op while one is running. */
    fun retestTune() = startTune()

    private fun startTune() {
        val api = container.bngApi ?: return
        if (_ui.value.session !is SessionState.SignedIn) return
        if (_ui.value.tune?.running == true) return
        viewModelScope.launch {
            try {
                val status = withContext(Dispatchers.IO) { api.startTune() }
                followTune(api, status)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e.isSessionExpired()) onSessionExpired()
                else _messages.tryEmit(str(R.string.error_generic, e.displayMessage()))
            }
        }
    }

    /** Applies one snapshot of /api/tune (bootstrap, SSE event or poll). */
    private fun applyTuneStatus(status: TuneStatus) {
        _ui.update { it.copy(tune = status) }
    }

    private suspend fun refreshTune() {
        val api = container.bngApi ?: return
        val status = withContext(Dispatchers.IO) {
            runCatching { api.tuneStatus() }.getOrNull()
        } ?: return
        followTune(api, status)
    }

    /**
     * Applies [initial], then keeps polling while the probe runs so the card
     * still reaches its final state if the SSE stream happens to be between
     * reconnects. SSE events arrive more often and update the card sooner.
     */
    private fun followTune(api: BngApi, initial: TuneStatus) {
        applyTuneStatus(initial)
        if (!initial.running) return
        if (tuneFollowJob?.isActive == true) return
        tuneFollowJob = viewModelScope.launch {
            try {
                while (true) {
                    delay(TUNE_POLL_MS)
                    val status = withContext(Dispatchers.IO) {
                        runCatching { api.tuneStatus() }.getOrNull()
                    } ?: break
                    applyTuneStatus(status)
                    if (!status.running) break
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // The SSE stream and the next open still refresh the card.
            }
        }
    }

    /** 流量下播放最低画质. */
    fun setLowestOnCellular(enabled: Boolean) =
        updateSettings { it.copy(lowestOnCellular = enabled) }

    /** 省电模式下不自动备份 (Go's autoBackupBlocked reads this key). */
    fun setNoBackupOnPowerSave(enabled: Boolean) =
        updateSettings { it.copy(noBackupOnPowerSave = enabled) }

    /**
     * 强调色: a `#RRGGBB` preset, or "" to follow the default / dynamic scheme.
     * Text that is not a colour is ignored instead of clearing a valid choice.
     */
    fun setAccentColor(value: String) {
        val normalized = normalizeAccentColor(value) ?: return
        updateSettings { it.copy(accentColor = normalized) }
    }

    /**
     * 更新地址: blank uses the build's built-in feed. A value that is not an
     * absolute http(s) URL is ignored (the dialog validates before saving), so
     * a bad address can never become the feed.
     */
    fun setUpdateUrl(value: String) {
        val clean = value.trim()
        if (!isValidUpdateFeedUrl(clean)) return
        updateSettings { it.copy(updateUrl = clean) }
    }

    // ------------------------------------------- Android download location

    /** The app-private downloads directory: the Go core can always write it. */
    private fun privateDownloadDir(): String = File(context.filesDir, DOWNLOAD_DIR).absolutePath

    /** The app-external downloads directory, else the app-private one. */
    private fun externalDownloadDir(): String =
        context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)?.absolutePath
            ?: privateDownloadDir()

    /** Creates the directory the Go core writes downloads into (best effort). */
    private fun ensureDownloadDir(configured: String) {
        runCatching { File(configured.ifBlank { privateDownloadDir() }).mkdirs() }
    }

    /**
     * 下载位置 → 应用私有目录. Downloads land in `filesDir/downloads`; a SAF copy
     * target is cleared, and files already downloaded are not moved.
     */
    fun setDownloadPrivate() {
        val dir = privateDownloadDir()
        updateSettings {
            it.copy(downloadDir = dir, downloadTreeUri = "", downloadTreeName = "")
        }
    }

    /**
     * 下载位置 → 应用外部目录 (`Android/data/<pkg>/files/Download`): visible in
     * file managers, removed on uninstall. Falls back to the private directory
     * when external storage is unavailable; clears the SAF copy target.
     */
    fun setDownloadExternal() {
        val dir = externalDownloadDir()
        updateSettings {
            it.copy(downloadDir = dir, downloadTreeUri = "", downloadTreeName = "")
        }
    }

    /**
     * 下载位置 → 选择系统文件夹. Persists the SAF tree grant and remembers its
     * display name; Go keeps writing into the app-private staging folder, and
     * [copyDownloadToTree] copies each finished download into this tree and
     * removes the staging copy — the Go core cannot write a `content://` tree,
     * so this is the same design as the Flutter client.
     */
    fun setDownloadTree(tree: Uri) {
        viewModelScope.launch {
            val name = withContext(Dispatchers.IO) {
                runCatching {
                    context.contentResolver.takePersistableUriPermission(
                        tree,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                    )
                }
                runCatching { DocumentFile.fromTreeUri(context, tree)?.name }
                    .getOrNull()
                    ?.takeIf { it.isNotBlank() }
            } ?: str(R.string.settings_download_tree_default_name)
            val staging = privateDownloadDir()
            withContext(Dispatchers.IO) { runCatching { File(staging).mkdirs() } }
            updateSettings {
                it.copy(
                    downloadDir = staging,
                    downloadTreeUri = tree.toString(),
                    downloadTreeName = name,
                )
            }
            _messages.tryEmit(str(R.string.settings_download_tree_set))
        }
    }

    fun setTheme(mode: ThemeMode) = updateSettings { it.copy(theme = mode) }

    /**
     * Switches the launcher icon: enables the target alias first (so the
     * launcher never runs out of icons), then disables the previous one,
     * persists the choice and toasts the hint about home-screen shortcuts.
     * Component flips run on IO; the state update follows them.
     */
    fun setLauncherIcon(icon: LauncherIcon) {
        viewModelScope.launch {
            val applied = withContext(Dispatchers.IO) {
                runCatching { LauncherIcons.apply(context, icon) }
            }
            val result = applied.getOrElse {
                _messages.tryEmit(str(R.string.error_generic, it.displayMessage()))
                return@launch
            }
            if (result != icon) return@launch
            updateSettings { it.copy(launcherIcon = result) }
            _messages.tryEmit(str(R.string.launcher_icon_changed))
        }
    }

    fun setEncryptMode(mode: EncryptMode) = updateSettings { it.copy(encryptMode = mode) }

    fun setSign(enabled: Boolean) = updateSettings { it.copy(sign = enabled) }

    // ---------------------------------------------------- encryption scope

    /**
     * Turns encryption of one configured SAF tree on or off. The default scope
     * is null, meaning every tree; the first toggle materialises the current
     * set of trees and then flips one entry, so turning one tree off leaves the
     * others encrypted (and turning them all off yields an explicit empty set).
     */
    fun toggleFolderEncryption(uri: String) {
        updateSettings { settings ->
            val current = settings.encryptedFolders ?: settings.folders.map { it.uri }.toSet()
            val updated = if (uri in current) current - uri else current + uri
            settings.copy(encryptedFolders = updated)
        }
    }

    /** Encrypts every configured tree, including ones added later: null = all. */
    fun selectAllFolderEncryption() = updateSettings { it.copy(encryptedFolders = null) }

    /** Encrypts no configured tree: an explicit empty scope. */
    fun selectNoFolderEncryption() = updateSettings { it.copy(encryptedFolders = emptySet()) }

    /**
     * Turns encryption of one selected album on or off, materialising the
     * default "every selected album" scope on the first toggle, as
     * [toggleFolderEncryption] does for trees.
     */
    fun toggleAlbumEncryption(bucketId: Long) {
        updateSettings { settings ->
            val current = settings.encryptedAlbums ?: settings.selectedAlbums
            val updated = if (bucketId in current) current - bucketId else current + bucketId
            settings.copy(encryptedAlbums = updated)
        }
    }

    /** Encrypts every selected album, including ones selected later: null = all. */
    fun selectAllAlbumEncryption() = updateSettings { it.copy(encryptedAlbums = null) }

    /** Encrypts no selected album: an explicit empty scope. */
    fun selectNoAlbumEncryption() = updateSettings { it.copy(encryptedAlbums = emptySet()) }

    fun markNotificationAsked() = updateSettings { it.copy(notificationAsked = true) }

    fun setPassphrase(passphrase: CharArray) {
        viewModelScope.launch {
            val copy = passphrase.copyOf()
            try {
                val status = withContext(Dispatchers.IO) {
                    requireApi().setBackupPassphrase(String(copy))
                }
                applyBackupStatus(status)
                _messages.tryEmit(str(R.string.passphrase_saved))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _messages.tryEmit(str(R.string.error_generic, e.displayMessage()))
            } finally {
                copy.fill('\u0000')
                passphrase.fill('\u0000')
            }
        }
    }

    private fun updateSettings(transform: (AppSettings) -> AppSettings) {
        val updated = transform(_ui.value.settings)
        _ui.update { it.copy(settings = updated) }
        settingsWrites.trySend(updated)
    }

    // ------------------------------------------------------------- updates

    /**
     * One silent check per launch, about 30 s after sign-in, when
     * 自动检查更新 is on. Scheduled at most once per process.
     */
    private fun scheduleAutoUpdateCheck() {
        if (autoUpdateCheckScheduled) return
        autoUpdateCheckScheduled = true
        viewModelScope.launch {
            delay(AUTO_UPDATE_CHECK_DELAY_MS)
            if (_ui.value.settings.autoCheckUpdates) checkForUpdates(manual = false)
        }
    }

    /**
     * Asks the update feed for the newest release ([UpdateUiState] carries the
     * outcome). Automatic checks are throttled to one per hour per process and
     * report nothing unless an update is available; a manual check (检查更新
     * row) always goes out and always reports its result.
     */
    fun checkForUpdates(manual: Boolean) {
        if (_ui.value.update is UpdateUiState.Checking) return
        val now = System.currentTimeMillis()
        if (!manual && now - lastUpdateCheckAt < UPDATE_CHECK_THROTTLE_MS) return
        lastUpdateCheckAt = now
        viewModelScope.launch {
            _ui.update { it.copy(update = UpdateUiState.Checking) }
            val outcome = try {
                val feedUrl = updateFeedUrl()
                val info = withContext(Dispatchers.IO) {
                    updateChecker.check(feedUrl)
                }
                val raw = when {
                    info == null -> UpdateUiState.Error
                    !UpdateLogic.isNewer(info, BuildConfig.VERSION_CODE) ->
                        UpdateUiState.UpToDate(info.versionName.ifBlank { null })
                    // A version the user ignored never auto-pops again, but a
                    // manual check still offers it.
                    manual || UpdateLogic.mayAutoShow(info, _ui.value.settings.ignoredVersionCode) ->
                        UpdateUiState.Available(info, fromAutoCheck = !manual)
                    else -> UpdateUiState.Idle
                }
                // Automatic checks stay silent unless a dialog is warranted.
                when {
                    raw is UpdateUiState.Available -> raw
                    raw is UpdateUiState.UpToDate && manual -> raw
                    raw is UpdateUiState.Error && manual -> raw
                    else -> UpdateUiState.Idle
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // Automatic failures are silent; manual ones tell the user.
                if (manual) UpdateUiState.Error else UpdateUiState.Idle
            }
            _ui.update { it.copy(update = outcome) }
        }
    }

    /** Called after the shell showed the 已是最新 / failure snackbar. */
    fun dismissUpdateResult() {
        _ui.update { it.copy(update = UpdateUiState.Idle) }
    }

    /** 忽略此版本: never auto-pop for this release again (manual still offers it). */
    fun ignoreUpdate() {
        val info = (_ui.value.update as? UpdateUiState.Available)?.info
        if (info != null) updateSettings { it.copy(ignoredVersionCode = info.versionCode) }
        _ui.update { it.copy(update = UpdateUiState.Idle) }
    }

    fun setAutoCheckUpdates(enabled: Boolean) =
        updateSettings { it.copy(autoCheckUpdates = enabled) }

    /**
     * The feed a manual or automatic check asks: the 更新地址 override when it
     * is an absolute http(s) URL, else the build's built-in
     * [BuildConfig.UPDATE_FEED_URL]. The Flutter and Go clients read the same
     * `update_url` key, so an address set here is shared with them.
     */
    private fun updateFeedUrl(): String {
        val configured = _ui.value.settings.updateUrl.trim()
        return if (configured.isNotEmpty() && isValidUpdateFeedUrl(configured)) {
            configured
        } else {
            BuildConfig.UPDATE_FEED_URL
        }
    }

    // ------------------------------------------------------------- pgp keys

    /**
     * Imports every public key found in [armoredText] through the Go core
     * (`/api/backup/keys/import`, kind "recipient"), which parses and dedupes
     * them. [onResult] receives how many keys were added and an inline error
     * message (null on success, so the dialog can show it next to the field).
     */
    fun addRecipients(armoredText: String, onResult: (added: Int, error: String?) -> Unit) {
        viewModelScope.launch {
            try {
                val before = withContext(Dispatchers.IO) {
                    requireApi().backupStatus().recipients.map { key -> key.id }.toSet()
                }
                val status = withContext(Dispatchers.IO) {
                    requireApi().importBackupKey("recipient", armoredText)
                }
                applyBackupStatus(status)
                val added = status.recipients.count { key -> key.id !in before }
                if (added == 0) {
                    onResult(0, str(R.string.recipients_duplicate))
                } else {
                    onResult(added, null)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                onResult(0, recipientError(e))
            }
        }
    }

    /** Removes one recipient key through the Go core. */
    fun removeRecipient(keyId: String) {
        viewModelScope.launch {
            try {
                val status = withContext(Dispatchers.IO) {
                    requireApi().removeBackupKey("recipient", keyId)
                }
                applyBackupStatus(status)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _messages.tryEmit(str(R.string.error_generic, e.displayMessage()))
            }
        }
    }

    /**
     * Imports a private key for signing. The Go core unlocks it with
     * [passphrase] at import, so a wrong one surfaces here as an inline error.
     */
    fun importSigner(
        armoredText: String,
        passphrase: CharArray,
        onResult: (error: String?) -> Unit,
    ) {
        viewModelScope.launch {
            val copy = passphrase.copyOf()
            try {
                val status = withContext(Dispatchers.IO) {
                    requireApi().importBackupKey("signer", armoredText, String(copy))
                }
                applyBackupStatus(status)
                _messages.tryEmit(str(R.string.signer_imported))
                onResult(null)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                onResult(signerImportError(e))
            } finally {
                copy.fill('\u0000')
                passphrase.fill('\u0000')
            }
        }
    }

    /**
     * Generates a new key pair in the Go core (a few seconds), which stores the
     * private half as the signer and reports the public armor back so the dialog
     * can offer a copy button. [algorithm] selects the profile: `pqc` by default
     * (v6 ML-KEM/ML-DSA), or `rsa3072` / `ed25519` for gpg compatibility.
     */
    fun generateSigner(
        name: String,
        email: String,
        passphrase: CharArray,
        algorithm: String = "pqc",
        onResult: (publicArmored: String?, error: String?) -> Unit,
    ) {
        viewModelScope.launch {
            val copy = passphrase.copyOf()
            try {
                val pair = withContext(Dispatchers.IO) {
                    requireApi().generateBackupKey(name, email, String(copy), algorithm)
                }
                applyBackupStatus(pair.status)
                if (pair.public.isBlank()) {
                    onResult(null, str(R.string.error_generic, "Go 核心没有返回公钥"))
                    return@launch
                }
                _messages.tryEmit(str(R.string.signer_generated))
                onResult(pair.public, null)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                onResult(
                    null,
                    e.message?.takeIf { it.isNotBlank() }
                        ?: str(R.string.error_generic, e.javaClass.simpleName),
                )
            } finally {
                copy.fill('\u0000')
                passphrase.fill('\u0000')
            }
        }
    }

    /** Removes the signer key through the Go core. */
    fun removeSigner() {
        viewModelScope.launch {
            try {
                // The Go core ignores the id for kind "signer".
                val status = withContext(Dispatchers.IO) {
                    requireApi().removeBackupKey("signer", "")
                }
                applyBackupStatus(status)
                _messages.tryEmit(str(R.string.signer_removed))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _messages.tryEmit(str(R.string.error_generic, e.displayMessage()))
            }
        }
    }

    /**
     * Turns the Go core's key-import failure into the 收件人 dialog's inline
     * text: a private key pasted into the recipient box gets its own hint,
     * unparseable key text the generic line, and anything else the core's own
     * message (already Chinese, e.g. the core is unreachable).
     */
    private fun recipientError(error: Throwable): String {
        val message = error.message.orEmpty()
        return when {
            message.contains("私钥") -> str(R.string.recipients_no_public)
            message.contains("OpenPGP") || message.contains("无法识别") || message.contains("没有找到") ->
                str(R.string.recipients_invalid)
            message.isNotBlank() -> message
            else -> str(R.string.recipients_invalid)
        }
    }

    /** The signer dialog's inline text for a failed private-key import. */
    private fun signerImportError(error: Throwable): String {
        val message = error.message.orEmpty()
        val unreadable = message.contains("私钥") || message.contains("口令") ||
            message.contains("passphrase") || message.contains("private key")
        return when {
            message.isBlank() || unreadable -> str(R.string.signer_invalid)
            else -> message
        }
    }

    // ----------------------------------------------------------------- runs

    fun startFolderBackup() {
        viewModelScope.launch {
            // 先刷新网络/省电并推给核心，备份页的 autoBlocked 说明才是最新的。
            refreshNetworkNow()
            val state = _ui.value
            val settings = state.settings
            if (!state.hasSession) {
                _messages.tryEmit(str(R.string.backup_need_login))
                return@launch
            }
            if (settings.folders.isEmpty()) {
                _messages.tryEmit(str(R.string.backup_need_folders))
                return@launch
            }
            if (!settings.dest.startsWith("/")) {
                _messages.tryEmit(str(R.string.backup_dest_invalid))
                return@launch
            }
            if (!encryptionReady(settings.anyFolderEncrypted(), state)) return@launch
            if (BackupBus.isRunning(RunKind.Folder)) return@launch
            BackupService.start(context, RunKind.Folder)
            _messages.tryEmit(str(R.string.backup_started))
        }
    }

    fun startAlbumBackup() {
        viewModelScope.launch {
            refreshNetworkNow()
            val state = _ui.value
            val settings = state.settings
            if (!state.hasSession) {
                _messages.tryEmit(str(R.string.backup_need_login))
                return@launch
            }
            if (!state.albumPermission) {
                _messages.tryEmit(str(R.string.album_need_permission))
                return@launch
            }
            if (state.selectedAlbumCount == 0) {
                _messages.tryEmit(str(R.string.album_need_selection))
                return@launch
            }
            if (!encryptionReady(settings.anyAlbumEncrypted(), state)) return@launch
            if (BackupBus.isRunning(RunKind.Album)) return@launch
            BackupService.start(context, RunKind.Album)
            _messages.tryEmit(str(R.string.album_run_started))
        }
    }

    /**
     * Whether the settings a run that encrypts something needs are complete:
     * [encrypt] says whether anything in the run is actually in the encryption
     * scope, so a run that encrypts nothing needs no passphrase, recipient keys
     * or signer. Otherwise the passphrase is required in `passphrase`/`both`
     * modes, at least one recipient key in `keys`/`both` modes, and a signer key
     * when signing is on. Emits the matching toast and returns false otherwise.
     */
    private fun encryptionReady(encrypt: Boolean, state: AppUiState): Boolean {
        if (!encrypt) return true
        val mode = state.settings.encryptMode
        if (mode != EncryptMode.Keys && !state.passphraseSet) {
            _messages.tryEmit(str(R.string.backup_need_passphrase))
            return false
        }
        if (mode != EncryptMode.Passphrase && state.recipients.isEmpty()) {
            _messages.tryEmit(str(R.string.backup_need_recipients))
            return false
        }
        if (state.settings.sign && state.signer == null) {
            _messages.tryEmit(str(R.string.backup_need_signer))
            return false
        }
        return true
    }

    fun cancelRun(kind: RunKind) {
        BackupService.cancel(context)
        _messages.tryEmit(str(R.string.transfer_cancelled_toast))
    }

    fun clearHistory() {
        viewModelScope.launch {
            withContext(Dispatchers.IO) { container.transferStore.clear() }
            _ui.update { it.copy(history = emptyList()) }
            _messages.tryEmit(str(R.string.transfer_cleared))
        }
    }

    // ------------------------------------------------------- files browser

    /** Loads "/" the first time the 文件 tab is shown; keeps the results otherwise. */
    fun filesEnter() {
        val files = _ui.value.files
        if (files.loaded || files.loading) return
        showFiles(files.path.ifBlank { "/" }, files.stack)
    }

    /** Opens a folder, remembering the one shown for [filesUp]. */
    fun openFilesDir(path: String) {
        val files = _ui.value.files
        showFiles(path, files.stack + files.path)
    }

    /**
     * Jumps straight to an ancestor folder from the path breadcrumb. Unlike
     * [openFilesDir] the current folder is not pushed: the back stack is rebuilt
     * from [path], so 上一级 afterwards returns to that ancestor's own parent.
     */
    fun filesJumpTo(path: String) {
        val target = normaliseDir(path)
        if (target == normaliseDir(_ui.value.files.path)) return
        showFiles(target, netdiskAncestorStack(target))
    }

    /** Goes to the parent folder, or to "/" at the top of the stack. */
    fun filesUp() {
        val files = _ui.value.files
        val parent = files.stack.lastOrNull() ?: "/"
        val stack = if (files.stack.isEmpty()) emptyList() else files.stack.dropLast(1)
        showFiles(parent, stack)
    }

    /** The system back handler's callback: same as [filesUp]. */
    fun filesBack() = filesUp()

    /** Re-reads the folder shown, keeping the back stack; always goes to the network. */
    fun refreshFiles() {
        val files = _ui.value.files
        loadFiles(files.path.ifBlank { "/" }, files.stack, refreshing = true)
    }

    /** Shows a folder from the in-memory cache at once, or loads it over the network. */
    private fun showFiles(path: String, stack: List<String>) {
        val cached = filesCache[path]
        if (cached != null) {
            filesJob?.cancel()
            _ui.update {
                it.copy(
                    files = it.files.copy(
                        path = path,
                        stack = stack,
                        entries = sortFiles(cached, it.files.sortBy, it.files.sortAsc),
                        loading = false,
                        refreshing = false,
                        loaded = true,
                        error = null,
                    ),
                )
            }
            return
        }
        loadFiles(path, stack)
    }

    private fun loadFiles(path: String, stack: List<String>, refreshing: Boolean = false) {
        filesJob?.cancel()
        filesJob = viewModelScope.launch {
            _ui.update {
                it.copy(
                    files = it.files.copy(
                        path = path,
                        stack = stack,
                        loading = !refreshing,
                        refreshing = refreshing,
                        error = null,
                    ),
                )
            }
            try {
                val entries = withContext(Dispatchers.IO) {
                    requireApi().list(path).map { entry -> entry.toRemoteFile() }
                }
                // The cache keeps the raw listing; the display order is applied
                // on the way out so changing the sort costs no network call.
                filesCache[path] = entries
                _ui.update {
                    it.copy(
                        files = it.files.copy(
                            entries = sortFiles(entries, it.files.sortBy, it.files.sortAsc),
                            loading = false,
                            refreshing = false,
                            loaded = true,
                            error = null,
                        ),
                    )
                }
                // Keep 撤销 in step with the Go stack on start-up and refreshes;
                // the SSE `undo` event covers pushes from other screens.
                refreshUndoStatus()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e.isSessionExpired()) {
                    onSessionExpired()
                    return@launch
                }
                _ui.update {
                    it.copy(
                        files = it.files.copy(
                            loading = false,
                            refreshing = false,
                            error = e.displayMessage(),
                        ),
                    )
                }
                _messages.tryEmit(str(R.string.error_generic, e.displayMessage()))
            }
        }
    }

    /** Re-sorts the listing (and any search results) by name/size/modified, folders always first. */
    fun setFileSort(by: Int, asc: Boolean) {
        val sortBy = when (by) { 1 -> 1; 2 -> 2; else -> 0 }
        _ui.update { state ->
            state.copy(
                files = state.files.copy(
                    sortBy = sortBy,
                    sortAsc = asc,
                    entries = sortFiles(state.files.entries, sortBy, asc),
                    results = sortFiles(state.files.results, sortBy, asc),
                ),
            )
        }
    }

    // ------------------------------------------------------- search

    /** The search box changed: current-folder search is local, 全盘 search is debounced. */
    fun setFilesQuery(query: String) {
        _ui.update { state ->
            state.copy(
                files = state.files.copy(
                    query = query,
                    searchError = null,
                    results = if (query.isBlank()) emptyList() else state.files.results,
                ),
            )
        }
        scheduleSearch()
    }

    /** Switches the search scope between the current folder and the whole netdisk. */
    fun setFilesScope(scopeAll: Boolean) {
        _ui.update { state ->
            state.copy(
                files = state.files.copy(
                    scopeAll = scopeAll,
                    searchError = null,
                    results = if (scopeAll) state.files.results else emptyList(),
                ),
            )
        }
        scheduleSearch()
    }

    /** Re-runs the whole-netdisk search (the retry button). */
    fun retryFilesSearch() = scheduleSearch()

    /** Debounces the 全盘 search ~350 ms; dropping a blank query or the folder scope. */
    private fun scheduleSearch() {
        searchJob?.cancel()
        val files = _ui.value.files
        if (files.query.isBlank() || !files.scopeAll) {
            _ui.update { it.copy(files = it.files.copy(searching = false)) }
            return
        }
        val keyword = files.query
        searchJob = viewModelScope.launch {
            delay(SEARCH_DEBOUNCE_MS)
            _ui.update { it.copy(files = it.files.copy(searching = true, searchError = null)) }
            try {
                val found = withContext(Dispatchers.IO) {
                    requireApi().search(dir = "/", q = keyword).files.map { entry -> entry.toRemoteFile() }
                }
                _ui.update { state ->
                    if (state.files.query != keyword || !state.files.scopeAll) {
                        state
                    } else {
                        state.copy(
                            files = state.files.copy(
                                searching = false,
                                results = sortFiles(found, state.files.sortBy, state.files.sortAsc),
                                searchError = null,
                            ),
                        )
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e.isSessionExpired()) {
                    onSessionExpired()
                    return@launch
                }
                _ui.update { state ->
                    if (state.files.query != keyword) {
                        state
                    } else {
                        state.copy(files = state.files.copy(searching = false, searchError = e.displayMessage()))
                    }
                }
            }
        }
    }

    // ------------------------------------------------------- media open / play

    /**
     * Downloads a picture's original bytes into the app cache and hands them to
     * a system viewer through FileProvider. The user's file is never modified;
     * only the temporary copy in `cache/netdisk-media` is ours, and older ones
     * are pruned here so a long-lived install does not keep every viewed image.
     *
     * The chooser is the system's "用其他应用打开" menu. When no viewer exists
     * for the type, the snackbar says so instead of failing silently.
     */
    fun openImageExternally(entry: RemoteFile, path: String) {
        viewModelScope.launch {
            _messages.tryEmit(str(R.string.files_image_downloading))
            val target = try {
                withContext(Dispatchers.IO) {
                    // Ask the Go core where the local stream is, then download
                    // it from the loopback stream server.
                    val preview = requireApi().preview(path)
                    val url = preview.url
                    if (url.isBlank()) throw IOException("网盘没有给出图片预览地址")
                    val dir = File(context.cacheDir, MEDIA_CACHE_DIR).apply { mkdirs() }
                    pruneMediaCache(dir)
                    val file = mediaCacheFile(dir, entry.name)
                    downloadStream(url, file)
                    file
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e.isSessionExpired()) {
                    onSessionExpired()
                    return@launch
                }
                _messages.tryEmit(
                    str(R.string.files_image_download_failed, redactNetdiskAddresses(e.displayMessage())),
                )
                return@launch
            }
            try {
                val uri = FileProvider.getUriForFile(
                    context,
                    "${context.packageName}.files",
                    target,
                )
                val view = Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, imageMimeType(entry.name))
                    .addFlags(
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or
                            Intent.FLAG_ACTIVITY_NEW_TASK,
                    )
                val viewers = context.packageManager.queryIntentActivities(
                    view,
                    PackageManager.MATCH_DEFAULT_ONLY,
                )
                if (viewers.isEmpty()) {
                    _messages.tryEmit(str(R.string.files_image_no_viewer))
                    return@launch
                }
                val chooser = Intent.createChooser(
                    view,
                    str(R.string.files_image_open_with),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(chooser)
            } catch (e: ActivityNotFoundException) {
                _messages.tryEmit(str(R.string.files_image_no_viewer))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _messages.tryEmit(
                    str(R.string.files_image_download_failed, redactNetdiskAddresses(e.displayMessage())),
                )
            }
        }
    }

    /**
     * The streams the Go core offers for [path], best first: 原画 then the
     * 1080/720/480/360 transcodes. The height is parsed from the Go label/type
     * so [defaultVideoQuality] keeps preferring 720P.
     */
    suspend fun videoQualities(path: String): List<VideoQuality> =
        requireApi().videoSession(path).map { quality ->
            VideoQuality(
                type = quality.type,
                label = quality.label,
                height = videoQualityHeight(quality.type, quality.label),
                url = quality.url,
            )
        }

    /**
     * Whether a video should start on the lowest stream: the phone is on a
     * metered (cellular) network and the 流量下播放最低画质 setting is on.
     * Mirrors Flutter's `preferLowestVideo` (onCellular && lowestOnCellular);
     * an unknown or missing network counts as not cellular, so the player keeps
     * its 720P default instead of guessing.
     */
    fun preferLowestVideo(): Boolean {
        if (!_ui.value.settings.lowestOnCellular) return false
        // 用最近一次读过（打开播放器前 / onResume / 轮询）的网络状态，
        // 与 Flutter 的 onCellular && lowestOnCellular 一致。
        return _ui.value.network.onCellular
    }

    /**
     * Resolves one quality to the loopback address ExoPlayer should load. The
     * Go core registers a fresh stream each time it is asked, so a quality
     * switch calls the video session again.
     */
    suspend fun prepareVideoStream(path: String, type: String): String {
        val quality = requireApi().videoSession(path).firstOrNull { it.type == type }
        return quality?.url?.takeIf { it.isNotBlank() }
            ?: throw IOException(str(R.string.files_player_no_quality))
    }

    /** Plain HTTP client for the Go loopback stream server (no netdisk cookies). */
    fun mediaHttpClient(): OkHttpClient = mediaClient

    /** The Go stream server needs no extra headers: each address carries its own token. */
    fun mediaRequestHeaders(): Map<String, String> = emptyMap()

    /** The cache file for a viewed picture, keeping its original extension. */
    private fun mediaCacheFile(dir: File, name: String): File {
        val leaf = name.substringAfterLast('/').substringAfterLast('\\').trim()
        val dot = leaf.lastIndexOf('.')
        val base = if (dot > 0) leaf.substring(0, dot) else leaf
        val extension = if (dot > 0) leaf.substring(dot + 1) else ""
        val cleanBase = base.replace(invalidMediaNameChars, "_").take(120).ifBlank { "image" }
        val cleanExtension = extension.replace(invalidMediaNameChars, "_").take(16)
        return File(dir, if (cleanExtension.isEmpty()) cleanBase else "$cleanBase.$cleanExtension")
    }

    /** Removes cache copies older than [MEDIA_CACHE_MAX_AGE_MS] before a new download. */
    private fun pruneMediaCache(dir: File) {
        val cutoff = System.currentTimeMillis() - MEDIA_CACHE_MAX_AGE_MS
        dir.listFiles()?.forEach { file ->
            if (file.isFile && file.lastModified() < cutoff) {
                runCatching { file.delete() }
            }
        }
    }

    /**
     * Streams one loopback media address into [target]. The address the Go
     * stream server hands out already carries its own random token, so no
     * netdisk cookie or API token goes with the request.
     */
    private suspend fun downloadStream(url: String, target: File) {
        val request = Request.Builder().url(url).get().build()
        mediaClient.newCall(request).execute().use { response ->
            if (!response.isSuccessful) throw IOException("下载失败：HTTP ${response.code}")
            response.body.byteStream().use { input ->
                target.outputStream().buffered().use { output -> input.copyTo(output) }
            }
        }
    }

    // ------------------------------------------------- new folder / file / upload

    /** Creates a folder named [name] under the folder shown, then reloads it. */
    fun createFolder(name: String) {
        val files = _ui.value.files
        val dir = files.path.ifBlank { "/" }
        viewModelScope.launch {
            try {
                withContext(Dispatchers.IO) { requireApi().mkdir(dir, name) }
                filesCache.remove(dir)
                loadFiles(dir, files.stack)
                _messages.tryEmit(str(R.string.files_created_folder, name))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e.isSessionExpired()) {
                    onSessionExpired()
                    return@launch
                }
                _messages.tryEmit(str(R.string.files_new_failed, e.displayMessage()))
            }
        }
    }

    /**
     * Creates an empty file named [name] under the folder shown, then reloads
     * it. The Go core has no "make empty file" route, so an empty staged file
     * is handed to `/api/upload` and the transfer is awaited.
     */
    fun createEmptyFile(name: String) {
        val files = _ui.value.files
        val dir = files.path.ifBlank { "/" }
        if (name.isBlank() || name.contains('/') || name.contains('\\')) {
            _messages.tryEmit(str(R.string.files_name_invalid))
            return
        }
        viewModelScope.launch {
            val (stagingRoot, local) = uploadStagingFile("empty", name)
            var handedOff = false
            try {
                withContext(Dispatchers.IO) {
                    if (!stagingRoot.mkdirs() && !stagingRoot.isDirectory) {
                        throw IOException("无法创建上传临时目录")
                    }
                    if (!local.createNewFile() && !local.exists()) {
                        throw IOException("无法创建上传临时文件")
                    }
                    val api = requireApi()
                    api.upload(locals = listOf(local.absolutePath), dir = dir, conflict = "rename")
                    // From here the Go core owns the file; only a terminal task
                    // makes it safe to delete the staging folder.
                    handedOff = true
                    when (val outcome = awaitUpload(api, local.absolutePath)) {
                        UploadOutcome.Done -> handedOff = false
                        is UploadOutcome.Failed -> {
                            handedOff = false
                            throw IOException(outcome.message)
                        }
                        UploadOutcome.Timeout -> throw IOException("上传超时")
                    }
                }
                filesCache.remove(dir)
                loadFiles(dir, files.stack)
                _messages.tryEmit(str(R.string.files_created_file, name))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e.isSessionExpired()) {
                    onSessionExpired()
                    return@launch
                }
                _messages.tryEmit(str(R.string.files_new_failed, e.displayMessage()))
            } finally {
                if (!handedOff) stagingRoot.deleteRecursively()
            }
        }
    }

    /**
     * Uploads the document the FAB's picker returned into the folder shown.
     *
     * The Go core's `/api/upload` takes local paths, not streams, so the picked
     * document is copied to `filesDir/uploads/<timestamp>/<name>` first. That
     * staging copy is deleted once the Go transfer reports done/failed; while
     * the transfer is still pending (or this coroutine was cancelled) it is
     * left for the core to read.
     */
    fun uploadPickedFile(uri: Uri) {
        val files = _ui.value.files
        val dir = files.path.ifBlank { "/" }
        val resolver = context.contentResolver
        viewModelScope.launch {
            var name = "upload.bin"
            var stagingRoot: File? = null
            var handedOff = false
            try {
                resolver.query(
                    uri,
                    arrayOf(OpenableColumns.DISPLAY_NAME),
                    null,
                    null,
                    null,
                )?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (nameIdx >= 0) {
                            cursor.getString(nameIdx)?.takeIf { it.isNotBlank() }?.let { name = it }
                        }
                    }
                }
                _ui.update { it.copy(files = it.files.copy(uploading = true, uploadName = name)) }
                val (root, local) = uploadStagingFile("file", name)
                stagingRoot = root
                withContext(Dispatchers.IO) {
                    if (!root.mkdirs() && !root.isDirectory) throw IOException("无法创建上传临时目录")
                    val input = resolver.openInputStream(uri) ?: throw IOException("无法读取所选文件")
                    input.use { stream ->
                        local.outputStream().buffered().use { output -> stream.copyTo(output) }
                    }
                    val api = requireApi()
                    api.upload(locals = listOf(local.absolutePath), dir = dir, conflict = "rename")
                    handedOff = true
                    when (val outcome = awaitUpload(api, local.absolutePath)) {
                        UploadOutcome.Done -> handedOff = false
                        is UploadOutcome.Failed -> {
                            handedOff = false
                            throw IOException(outcome.message)
                        }
                        UploadOutcome.Timeout -> throw IOException("上传超时")
                    }
                }
                filesCache.remove(dir)
                _ui.update { it.copy(files = it.files.copy(uploading = false, uploadName = "")) }
                _messages.tryEmit(str(R.string.files_upload_done, name))
                loadFiles(dir, _ui.value.files.stack)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _ui.update { it.copy(files = it.files.copy(uploading = false, uploadName = "")) }
                if (e.isSessionExpired()) {
                    onSessionExpired()
                    return@launch
                }
                _messages.tryEmit(str(R.string.files_upload_failed, e.displayMessage()))
            } finally {
                if (!handedOff) stagingRoot?.deleteRecursively()
            }
        }
    }

    /** One staged upload file under `filesDir/uploads/<timestamp>/<safe name>`. */
    private fun uploadStagingFile(prefix: String, name: String): Pair<File, File> {
        val root = File(File(context.filesDir, UPLOAD_STAGING_DIR), "$prefix-${System.currentTimeMillis()}")
        return root to File(root, safeStagingName(name))
    }

    /**
     * 上传文件夹: stages the SAF tree the user picked into `filesDir/saf` (the
     * Go core can only read ordinary paths) and queues every file under the
     * chosen 网盘 directory, keeping the folder's own name. Mirrors Flutter's
     * `_uploadFolder` (`pickFolders` → `uploadPaths`), which is the Android
     * 上传文件夹 entry. The queue is awaited like [uploadPickedFile] so the
     * listing is refreshed on success and a failure is shown rather than only
     * left in 传输.
     */
    fun uploadPickedFolder(tree: Uri) {
        val files = _ui.value.files
        val dir = files.path.ifBlank { "/" }
        viewModelScope.launch {
            var label = "folder"
            var count = 0
            try {
                _ui.update { it.copy(files = it.files.copy(uploading = true, uploadName = "")) }
                val staged = withContext(Dispatchers.IO) {
                    SafStaging.pickAndStage(context, tree)
                        ?: throw IOException(context.getString(R.string.files_upload_folder_empty))
                }
                val root = File(staged)
                count = withContext(Dispatchers.IO) {
                    root.walkTopDown().count { it.isFile }
                }
                label = root.name.ifBlank { "folder" }
                if (count == 0) throw IOException(context.getString(R.string.files_upload_folder_empty))
                _ui.update { it.copy(files = it.files.copy(uploading = true, uploadName = label)) }
                withContext(Dispatchers.IO) {
                    val api = requireApi()
                    api.upload(locals = listOf(staged), dir = dir, conflict = "rename")
                    when (val outcome = awaitFolderUpload(api, staged)) {
                        UploadOutcome.Done -> Unit
                        is UploadOutcome.Failed -> throw IOException(outcome.message)
                        UploadOutcome.Timeout -> throw IOException("上传超时")
                    }
                }
                filesCache.remove(dir)
                _ui.update { it.copy(files = it.files.copy(uploading = false, uploadName = "")) }
                _messages.tryEmit(str(R.string.files_upload_folder_done, label, count))
                loadFiles(dir, _ui.value.files.stack)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _ui.update { it.copy(files = it.files.copy(uploading = false, uploadName = "")) }
                if (e.isSessionExpired()) {
                    onSessionExpired()
                    return@launch
                }
                _messages.tryEmit(str(R.string.files_upload_failed, e.displayMessage()))
            }
        }
    }

    /** A file name safe inside the staging directory, keeping the extension. */
    private fun safeStagingName(name: String): String {
        val leaf = name.substringAfterLast('/').substringAfterLast('\\').trim()
        val clean = leaf.replace(invalidMediaNameChars, "_").take(120)
        return clean.ifBlank { "upload.bin" }
    }

    /** What became of one awaited Go transfer task. */
    private sealed interface UploadOutcome {
        data object Done : UploadOutcome
        data class Failed(val message: String) : UploadOutcome
        data object Timeout : UploadOutcome
    }

    /**
     * Waits for the Go transfer task of [localPath] to end. A task can finish,
     * fail, or be removed (取消 on the 传输 page); a task that never appears or
     * stays paused is given up after [UPLOAD_WAIT_TIMEOUT_MS].
     */
    private suspend fun awaitUpload(api: BngApi, localPath: String): UploadOutcome {
        val deadline = System.currentTimeMillis() + UPLOAD_WAIT_TIMEOUT_MS
        var seen = false
        while (true) {
            val state = api.transfers()
            val task = state.tasks.lastOrNull { it.kind == "upload" && it.local == localPath }
            if (task != null) {
                seen = true
                when {
                    task.isDone -> return UploadOutcome.Done
                    task.isFailed -> return UploadOutcome.Failed(task.error.ifBlank { "上传失败" })
                }
            } else if (seen) {
                // The task was removed from the queue before it finished.
                return UploadOutcome.Failed(str(R.string.transfer_cancelled_toast))
            }
            if (System.currentTimeMillis() >= deadline) return UploadOutcome.Timeout
            delay(UPLOAD_POLL_MS)
        }
    }

    /**
     * Waits for the batch Go queued for one staged folder. The Go core walks
     * the folder and queues each file under [root] as its own task; a large
     * folder may be flushed in several batches, so "all known tasks done" is
     * only accepted after they stay done for [UPLOAD_SETTLE_MS] without a new
     * task appearing. A task the user cancelled disappears from the queue, the
     * same as in [awaitUpload].
     */
    private suspend fun awaitFolderUpload(api: BngApi, root: String): UploadOutcome {
        val prefix = root.trimEnd('/') + "/"
        val deadline = System.currentTimeMillis() + UPLOAD_WAIT_TIMEOUT_MS
        var seen = false
        var doneSince = 0L
        while (true) {
            val state = api.transfers()
            val tasks = state.tasks.filter {
                it.kind == "upload" && (it.local == root || it.local.startsWith(prefix))
            }
            if (tasks.isNotEmpty()) {
                seen = true
                val failed = tasks.firstOrNull { it.isFailed }
                if (failed != null) return UploadOutcome.Failed(failed.error.ifBlank { "上传失败" })
                if (tasks.all { it.isDone }) {
                    val now = System.currentTimeMillis()
                    if (doneSince == 0L) {
                        doneSince = now
                    } else if (now - doneSince >= UPLOAD_SETTLE_MS) {
                        return UploadOutcome.Done
                    }
                } else {
                    doneSince = 0L
                }
            } else if (seen) {
                // The tasks were removed from the queue before they finished.
                return UploadOutcome.Failed(str(R.string.transfer_cancelled_toast))
            }
            if (System.currentTimeMillis() >= deadline) return UploadOutcome.Timeout
            delay(UPLOAD_POLL_MS)
        }
    }

    /** Folders first, then the chosen field (case-insensitive names), in the chosen direction. */
    private fun sortFiles(entries: List<RemoteFile>, by: Int, asc: Boolean): List<RemoteFile> {
        val field = when (by) {
            1 -> compareBy<RemoteFile> { it.size }
            2 -> compareBy { it.modified }
            else -> compareBy { it.name.lowercase() }
        }
        val ordered = if (asc) field else field.reversed()
        return entries.sortedWith(compareByDescending<RemoteFile> { it.isDir }.then(ordered))
    }

    // -------------------------------------------------- file write operations

    /**
     * Lists the folders of [dir] for the target-folder picker. It talks to the
     * Go core directly and never touches the browser's listing, cache or
     * in-flight request, so opening and cancelling the picker leaves 文件 as it
     * was. Errors are thrown for the picker to show; a dropped session still
     * signs the app out here.
     */
    suspend fun listFolders(dir: String): List<RemoteFile> {
        val path = normaliseDir(dir)
        return try {
            withContext(Dispatchers.IO) {
                requireApi().list(path).filter { entry -> entry.isDir }.map { entry -> entry.toRemoteFile() }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (e.isSessionExpired()) onSessionExpired()
            throw e
        }
    }

    /** Renames one entry in place, then re-reads the folder it lives in. */
    fun renameEntry(path: String, newName: String) {
        val name = newName.trim()
        if (name.isEmpty() || name.contains("/")) {
            _messages.tryEmit(str(R.string.files_name_invalid))
            return
        }
        if (path.isBlank()) return
        viewModelScope.launch {
            try {
                withContext(Dispatchers.IO) { requireApi().rename(path, name) }
                _messages.tryEmit(str(R.string.files_rename_done, name))
                afterFilesMutation()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e.isSessionExpired()) {
                    onSessionExpired()
                    return@launch
                }
                _messages.tryEmit(str(R.string.files_rename_failed, e.displayMessage()))
            }
        }
    }

    /** Moves [paths] to the recycle bin; the caller drops the selection after this. */
    fun deleteEntries(paths: List<String>) {
        val clean = cleanPaths(paths)
        if (clean.isEmpty()) return
        viewModelScope.launch {
            try {
                withContext(Dispatchers.IO) { requireApi().delete(clean) }
                _messages.tryEmit(str(R.string.files_delete_done, clean.size))
                afterFilesMutation()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e.isSessionExpired()) {
                    onSessionExpired()
                    return@launch
                }
                _messages.tryEmit(str(R.string.files_delete_failed, e.displayMessage()))
            }
        }
    }

    /**
     * Moves [paths] into [dir]. With [conflict] null (the normal UI path) the
     * Go core's `/api/conflicts` is asked first; when the destination already
     * has same-name entries, [AppUiState.pendingFileConflict] is set so the UI
     * asks 覆盖/保留两者/跳过 and [answerFileConflict] runs the operation with
     * the chosen policy. Passing [conflict] directly runs it at once.
     */
    fun moveEntries(paths: List<String>, dir: String, conflict: String? = null) {
        requestTransfer(FileTransferKind.Move, paths, dir, conflict)
    }

    /** Same as [moveEntries], copying instead of moving. */
    fun copyEntries(paths: List<String>, dir: String, conflict: String? = null) {
        requestTransfer(FileTransferKind.Copy, paths, dir, conflict)
    }

    /** 覆盖 / 保留两者 / 跳过 on the pending move/copy conflict dialog. */
    fun answerFileConflict(policy: String) {
        val pending = _ui.value.pendingFileConflict ?: return
        _ui.update { it.copy(pendingFileConflict = null) }
        transferEntries(
            kind = pending.kind,
            paths = pending.paths,
            dir = pending.targetDir,
            policy = normaliseConflictPolicy(policy),
        )
    }

    /** 取消 on the pending move/copy conflict dialog: nothing is moved or copied. */
    fun cancelFileConflict() {
        _ui.update { it.copy(pendingFileConflict = null) }
    }

    /**
     * Reverses the Go core's last recorded step (rename/mkdir/move/copy/delete),
     * reports its label and re-reads the folder on screen. The depth/label come
     * from the response and from `/api/undo` on later loads; the SSE `undo`
     * event keeps them current when other actions push a step.
     */
    fun undoLast() {
        val files = _ui.value.files
        if (files.undoDepth <= 0) {
            _messages.tryEmit(str(R.string.files_undo_none))
            return
        }
        val previousLabel = files.undoLabel
        viewModelScope.launch {
            try {
                val result = withContext(Dispatchers.IO) { requireApi().undo() }
                _ui.update { state ->
                    state.copy(
                        files = state.files.copy(
                            undoDepth = result.depth.coerceAtLeast(0),
                            undoLabel = result.label,
                        ),
                    )
                }
                val label = result.undone.ifBlank { previousLabel }
                _messages.tryEmit(
                    if (label.isBlank()) {
                        str(R.string.files_undo_done_plain)
                    } else {
                        str(R.string.files_undo_done, label)
                    },
                )
                afterFilesMutation()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e.isSessionExpired()) {
                    onSessionExpired()
                    return@launch
                }
                // The stack may have changed under us; re-read it so the button
                // reflects what is really left to undo.
                refreshUndoStatus()
                _messages.tryEmit(str(R.string.files_undo_failed, e.displayMessage()))
            }
        }
    }

    /**
     * Queues [paths] for download into the configured 下载位置 (falling back to
     * the app-private `filesDir/downloads`, created first; the Go core writes
     * the files there). When a SAF folder is selected, Go still writes the
     * staging directory and [handleFinishedDownloads] copies each finished file
     * into that tree.
     */
    fun downloadEntries(paths: List<String>) {
        val clean = cleanPaths(paths)
        if (clean.isEmpty()) return
        val configured = _ui.value.settings.downloadDir
        viewModelScope.launch {
            try {
                withContext(Dispatchers.IO) {
                    val dir = File(configured.ifBlank { privateDownloadDir() })
                    if (!dir.mkdirs() && !dir.isDirectory) {
                        throw IOException("无法创建下载目录")
                    }
                    requireApi().download(clean, dir.absolutePath)
                }
                _messages.tryEmit(str(R.string.files_download_queued, clean.size))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e.isSessionExpired()) {
                    onSessionExpired()
                    return@launch
                }
                _messages.tryEmit(str(R.string.files_download_failed, e.displayMessage()))
            }
        }
    }

    /**
     * Copies each download that just finished into the selected SAF folder.
     *
     * Mirrors the Flutter client's `_handleFinishedDownloads`: the task id is
     * recorded before the folder is consulted, so a download finishing while no
     * folder is selected is never copied retroactively when one is picked later.
     * Called from the SSE `transfers` events on the main dispatcher, with the
     * already-seeded [handledDownloads] set keeping replayed state idempotent.
     */
    private fun handleFinishedDownloads(state: TransferState) {
        val treeUri = _ui.value.settings.downloadTreeUri
        for (task in state.tasks) {
            if (task.kind != "download" || !task.isDone || task.local.isBlank()) continue
            if (!handledDownloads.add(task.id)) continue
            if (treeUri.isBlank()) continue
            viewModelScope.launch { copyDownloadToTree(task, treeUri) }
        }
    }

    /**
     * Copies one finished download into the SAF tree and then deletes the
     * staging copy, mirroring Flutter's `_copyDownloadToTree`. A failed copy
     * keeps the staging file and tells the user which download it was.
     */
    private suspend fun copyDownloadToTree(task: TransferTask, treeUri: String) {
        val copied = withContext(Dispatchers.IO) {
            val source = File(task.local)
            source.isFile && copyFileToTree(source, treeUri)
        }
        if (!copied) {
            val label = task.name.ifBlank { task.local.substringAfterLast('/') }
            _messages.tryEmit(
                str(
                    R.string.settings_download_copy_failed,
                    label.ifBlank { str(R.string.status_unknown) },
                ),
            )
            return
        }
        // Copied: remove the app-side original so the file is not stored twice.
        withContext(Dispatchers.IO) {
            runCatching { File(task.local).takeIf { it.isFile }?.delete() }
        }
        val treeName = _ui.value.settings.downloadTreeName.trim()
        _messages.tryEmit(
            if (treeName.isEmpty()) {
                str(R.string.settings_download_saved_default)
            } else {
                str(R.string.settings_download_saved, treeName)
            },
        )
    }

    /**
     * Writes [src] into the root of the SAF [treeUri] as a document, using the
     * extension's MIME type. Mirrors the Flutter MainActivity's
     * `copyFileToTree`: a failed write removes the half-written document and
     * leaves the source in place.
     */
    private fun copyFileToTree(src: File, treeUri: String): Boolean {
        val tree = Uri.parse(treeUri)
        val name = src.name.ifBlank { "download" }
        val extension = name.substringAfterLast('.', "").lowercase()
        val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
            ?: "application/octet-stream"
        return try {
            val parent = DocumentsContract.buildDocumentUriUsingTree(
                tree,
                DocumentsContract.getTreeDocumentId(tree),
            )
            val document = DocumentsContract.createDocument(
                context.contentResolver,
                parent,
                mime,
                name,
            ) ?: return false
            try {
                val output = context.contentResolver.openOutputStream(document)
                    ?: throw IOException("无法写入所选文件夹")
                output.use { out ->
                    src.inputStream().use { input ->
                        input.copyTo(out, DOWNLOAD_COPY_BUFFER)
                    }
                }
                true
            } catch (_: Exception) {
                runCatching { DocumentsContract.deleteDocument(context.contentResolver, document) }
                false
            }
        } catch (_: Exception) {
            false
        }
    }

    /**
     * Creates one Baidu share for [paths] and publishes the returned link as
     * the one-shot [AppUiState.shareLink], which the shell shows in a copyable
     * dialog. The 更多 page reads `/api/shares` itself, so the new share shows
     * up there on its next refresh without any cross-page state.
     */
    fun createShare(paths: List<String>, pwd: String = "", days: Int = 7) {
        val clean = cleanPaths(paths)
        if (clean.isEmpty()) return
        viewModelScope.launch {
            try {
                val link = withContext(Dispatchers.IO) { requireApi().createShare(clean, pwd, days) }
                if (link.isBlank()) {
                    _messages.tryEmit(
                        str(R.string.files_share_link_failed, str(R.string.files_share_link_invalid)),
                    )
                    return@launch
                }
                _ui.update { it.copy(shareLink = link) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e.isSessionExpired()) {
                    onSessionExpired()
                    return@launch
                }
                _messages.tryEmit(str(R.string.files_share_link_failed, e.displayMessage()))
            }
        }
    }

    /** Drops the one-shot [AppUiState.shareLink] once its dialog was closed. */
    fun dismissShareLink() {
        _ui.update { it.copy(shareLink = null) }
    }

    /** Runs the move/copy after 覆盖 / 保留两者 / 跳过 was chosen. */
    private fun transferEntries(
        kind: FileTransferKind,
        paths: List<String>,
        dir: String,
        policy: String,
    ) {
        viewModelScope.launch {
            try {
                withContext(Dispatchers.IO) {
                    val api = requireApi()
                    when (kind) {
                        FileTransferKind.Move -> api.move(paths, dir, policy)
                        FileTransferKind.Copy -> api.copy(paths, dir, policy)
                    }
                }
                _messages.tryEmit(
                    str(
                        if (kind == FileTransferKind.Move) {
                            R.string.files_move_done
                        } else {
                            R.string.files_copy_done
                        },
                    ),
                )
                afterFilesMutation()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e.isSessionExpired()) {
                    onSessionExpired()
                    return@launch
                }
                _messages.tryEmit(
                    str(
                        if (kind == FileTransferKind.Move) {
                            R.string.files_move_failed
                        } else {
                            R.string.files_copy_failed
                        },
                        e.displayMessage(),
                    ),
                )
            }
        }
    }

    /** Checks the destination for same-name entries, or runs a caller-chosen policy. */
    private fun requestTransfer(
        kind: FileTransferKind,
        paths: List<String>,
        dir: String,
        conflict: String?,
    ) {
        val clean = cleanPaths(paths)
        if (clean.isEmpty()) return
        val target = normaliseDir(dir)
        if (conflict != null) {
            transferEntries(kind, clean, target, normaliseConflictPolicy(conflict))
            return
        }
        viewModelScope.launch {
            var collisions: List<String> = emptyList()
            try {
                val names = clean
                    .map { path -> path.trimEnd('/').substringAfterLast('/') }
                    .filter { it.isNotBlank() }
                if (names.isNotEmpty()) {
                    collisions = withContext(Dispatchers.IO) { requireApi().conflicts(target, names) }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e.isSessionExpired()) {
                    onSessionExpired()
                    return@launch
                }
                // The probe is advisory: if it cannot answer, let the Go core's
                // default (rename, keep both) apply rather than dropping the action.
                collisions = emptyList()
            }
            if (collisions.isNotEmpty()) {
                _ui.update { state ->
                    state.copy(
                        pendingFileConflict = PendingFileConflict(
                            kind = kind,
                            paths = clean,
                            targetDir = target,
                            conflicts = collisions,
                        ),
                    )
                }
                return@launch
            }
            transferEntries(kind, clean, target, FileConflictPolicy.RENAME)
        }
    }

    /**
     * Re-reads the 文件 browser after a write. A rename/move/delete can change
     * the children of folders that are still cached, so the whole per-session
     * cache is dropped rather than guessing every touched folder; the folder on
     * screen reloads in place (keeping its rows visible) and a whole-netdisk
     * search, if one is active, runs again.
     */
    private suspend fun afterFilesMutation() {
        filesCache.clear()
        val files = _ui.value.files
        loadFiles(files.path.ifBlank { "/" }, files.stack, refreshing = true)
        if (files.query.isNotBlank() && files.scopeAll) scheduleSearch()
    }

    /** Best-effort `/api/undo` refresh used at start-up, after loads and on SSE. */
    private suspend fun refreshUndoStatus() {
        val api = container.bngApi ?: return
        val status = try {
            withContext(Dispatchers.IO) { api.undoStatus() }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            return
        }
        applyUndoStatus(status)
    }

    /** Applies the Go undo stack's depth/label to the 文件 state. */
    private fun applyUndoStatus(status: UndoStatus) {
        _ui.update { state ->
            state.copy(
                files = state.files.copy(
                    undoDepth = status.depth.coerceAtLeast(0),
                    undoLabel = status.label,
                ),
            )
        }
    }

    /** Drops blank/duplicate paths before a write. */
    private fun cleanPaths(paths: List<String>): List<String> =
        paths.filter { it.isNotBlank() }.distinct()

    /** Maps dialog choices to the three values Go's move/copy understand; unknown means rename. */
    private fun normaliseConflictPolicy(policy: String): String = when (policy) {
        FileConflictPolicy.REPLACE, FileConflictPolicy.SKIP -> policy
        else -> FileConflictPolicy.RENAME
    }

    /** Netdisk path normal form used by the write helpers (root for blank). */
    private fun normaliseDir(path: String): String {
        val trimmed = path.trim().ifEmpty { "/" }
        val withSlash = if (trimmed.startsWith("/")) trimmed else "/$trimmed"
        val collapsed = withSlash.replace(Regex("/+"), "/")
        return if (collapsed.length > 1 && collapsed.endsWith("/")) collapsed.dropLast(1) else collapsed
    }

    // ------------------------------------------------------------- dedup

    /**
     * Scans [root] and everything under it for copies that hold the same
     * content, then groups them. Progress is throttled to about every 180 ms.
     */
    fun startDedupScan(root: String = "/") {
        val scanRoot = if (root.isBlank()) "/" else root
        dedupJob?.cancel()
        dedupJob = viewModelScope.launch {
            _ui.update {
                it.copy(
                    dedup = it.dedup.copy(
                        root = scanRoot,
                        scanning = true,
                        loaded = false,
                        groups = emptyList(),
                        chosen = emptySet(),
                        skipped = 0,
                        failed = 0,
                        truncated = false,
                        scannedDirs = 0,
                        scannedFiles = 0,
                        currentDir = scanRoot,
                        error = null,
                        busy = false,
                        confirmDelete = false,
                        actError = null,
                        foldersFolded = emptySet(),
                        groupsFolded = emptySet(),
                    ),
                )
            }
            try {
                val api = requireApi()
                // The Go core runs the scan; the page polls its status until
                // running=false, throttling the progress updates it draws.
                var status = withContext(Dispatchers.IO) { api.scanDuplicates(scanRoot) }
                var lastEmit = 0L
                while (status.running) {
                    val now = System.currentTimeMillis()
                    if (now - lastEmit >= DEDUP_PROGRESS_MS) {
                        lastEmit = now
                        _ui.update { state ->
                            state.copy(
                                dedup = state.dedup.copy(
                                    scannedDirs = status.progress.dirs,
                                    scannedFiles = status.progress.files,
                                    currentDir = status.progress.dir.ifBlank { state.dedup.currentDir },
                                ),
                            )
                        }
                    }
                    delay(DEDUP_POLL_MS)
                    status = withContext(Dispatchers.IO) { api.dedupStatus() }
                }
                val groups = status.groups.toDedupGroups()
                val chosen = DedupModel.defaultSelection(groups)
                _ui.update {
                    it.copy(
                        dedup = it.dedup.copy(
                            scanning = false,
                            loaded = true,
                            groups = groups,
                            chosen = chosen,
                            skipped = status.skipped,
                            failed = status.failed,
                            truncated = status.truncated,
                            scannedDirs = status.dirs,
                            scannedFiles = status.files,
                            currentDir = "",
                        ),
                    )
                }
            } catch (e: CancellationException) {
                _ui.update { it.copy(dedup = it.dedup.copy(scanning = false, currentDir = "")) }
                throw e
            } catch (e: Exception) {
                if (e.isSessionExpired()) {
                    onSessionExpired()
                    return@launch
                }
                _ui.update {
                    it.copy(
                        dedup = it.dedup.copy(
                            scanning = false,
                            currentDir = "",
                            error = e.displayMessage(),
                        ),
                    )
                }
            }
        }
    }

    fun cancelDedupScan() {
        dedupJob?.cancel()
        dedupJob = viewModelScope.launch {
            // The Go scan keeps running on its own until it is told to stop.
            runCatching { withContext(Dispatchers.IO) { requireApi().cancelDedup() } }
            _ui.update { it.copy(dedup = it.dedup.copy(scanning = false, currentDir = "")) }
        }
    }

    /** Reorders the lines only: the groups, the chosen paths and the folds stay. */
    fun setDedupView(index: Int) {
        _ui.update { state -> state.copy(dedup = state.dedup.copy(view = if (index == 1) 1 else 0)) }
    }

    fun toggleFolderFold(path: String) {
        _ui.update { state ->
            val folded = state.dedup.foldersFolded
            val next = if (path in folded) folded - path else folded + path
            state.copy(dedup = state.dedup.copy(foldersFolded = next))
        }
    }

    fun toggleGroupFold(key: DedupKey) {
        _ui.update { state ->
            val folded = state.dedup.groupsFolded
            val next = if (key in folded) folded - key else folded + key
            state.copy(dedup = state.dedup.copy(groupsFolded = next))
        }
    }

    fun toggleDedupFile(path: String) {
        _ui.update { state ->
            val chosen = state.dedup.chosen
            val next = if (path in chosen) chosen - path else chosen + path
            state.copy(dedup = state.dedup.copy(chosen = next))
        }
    }

    fun dedupSelectAll() {
        _ui.update { state ->
            state.copy(dedup = state.dedup.copy(chosen = DedupModel.defaultSelection(state.dedup.groups)))
        }
    }

    fun dedupClearSelection() {
        _ui.update { state -> state.copy(dedup = state.dedup.copy(chosen = emptySet())) }
    }

    /** Chooses every copy of group [gi] but its kept one. */
    fun dedupKeepOne(gi: Int) {
        _ui.update { state ->
            val groups = state.dedup.groups
            if (gi !in groups.indices) return@update state
            val chosen = state.dedup.chosen.toMutableSet()
            groups[gi].files.forEach { chosen.remove(it.path) }
            groups[gi].files.forEachIndexed { i, file -> if (i > 0) chosen.add(file.path) }
            state.copy(dedup = state.dedup.copy(chosen = chosen))
        }
    }

    fun requestDedupDelete() {
        val dedup = _ui.value.dedup
        if (dedup.busy || dedup.chosen.isEmpty()) return
        _ui.update { state -> state.copy(dedup = state.dedup.copy(confirmDelete = true)) }
    }

    fun cancelDedupDelete() {
        _ui.update { state -> state.copy(dedup = state.dedup.copy(confirmDelete = false)) }
    }

    /**
     * Moves the chosen copies to the recycle bin, after re-reading every
     * affected folder and keeping only the files that are still the ones
     * scanned (same md5, size and fsId) and whose group keeps a copy.
     */
    fun confirmDedupDelete() {
        val dedup = _ui.value.dedup
        if (dedup.busy || dedup.scanning) return
        if (dedup.chosen.isEmpty()) return
        val full = dedup.groups.firstOrNull { g ->
            g.files.isNotEmpty() && g.files.all { it.path in dedup.chosen }
        }
        if (full != null) {
            _ui.update { state -> state.copy(dedup = state.dedup.copy(confirmDelete = false)) }
            _messages.tryEmit(str(R.string.dedup_keep_one_required))
            return
        }
        val chosenSnapshot = dedup.chosen
        _ui.update { state ->
            state.copy(dedup = state.dedup.copy(confirmDelete = false, busy = true, actError = null))
        }
        dedupJob = viewModelScope.launch {
            try {
                // The Go core re-checks every chosen copy against the netdisk
                // and deletes only the ones still unchanged; its status carries
                // the groups that remain.
                val result = withContext(Dispatchers.IO) {
                    requireApi().deleteDuplicates(chosenSnapshot.toList())
                }
                val groups = result.status.groups.toDedupGroups()
                _ui.update { state ->
                    state.copy(
                        dedup = state.dedup.copy(
                            busy = false,
                            groups = groups,
                            scannedFiles = (state.dedup.scannedFiles - result.deleted).coerceAtLeast(0),
                            chosen = DedupModel.defaultSelection(groups),
                        ),
                    )
                }
                val changed = (chosenSnapshot.size - result.deleted).coerceAtLeast(0)
                val message = if (changed > 0) {
                    str(R.string.dedup_deleted_changed, result.deleted, changed)
                } else {
                    str(R.string.dedup_deleted, result.deleted)
                }
                _messages.tryEmit(message)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e.isSessionExpired()) {
                    onSessionExpired()
                    return@launch
                }
                _ui.update {
                    it.copy(dedup = it.dedup.copy(busy = false, actError = e.displayMessage()))
                }
                _messages.tryEmit(str(R.string.error_generic, e.displayMessage()))
            }
        }
    }

    // -------------------------------------------------------------- helpers

    /** Two trees with the same display name would collide on the netdisk. */
    private fun uniqueFolderName(base: String): String {
        val used = _ui.value.settings.folders.map { it.name }.toSet()
        if (base !in used) return base
        var index = 2
        while ("$base ($index)" in used) index++
        return "$base ($index)"
    }

    private fun deriveFolders(settings: AppSettings, statuses: Map<String, BackupStatus>): List<FolderUi> =
        settings.folders.map { entry -> FolderUi(entry, statuses[entry.uri]) }

    private fun decodeBitmap(png: ByteArray): ImageBitmap? = runCatching {
        BitmapFactory.decodeByteArray(png, 0, png.size)?.asImageBitmap()
    }.getOrNull()

    private fun Throwable.displayMessage(): String =
        message?.takeIf { it.isNotBlank() } ?: javaClass.simpleName

    private fun str(@StringRes id: Int, vararg args: Any): String = context.getString(id, *args)

    /** Whether a run of this kind that encrypts something still needs the shared passphrase. */
    fun requiresPassphrase(kind: RunKind): Boolean {
        val settings = _ui.value.settings
        val encrypt = when (kind) {
            RunKind.Folder -> settings.anyFolderEncrypted()
            RunKind.Album -> settings.anyAlbumEncrypted()
        }
        return encrypt && settings.encryptMode != EncryptMode.Keys
    }

    companion object {
        /** Cache folder for pictures handed to a system viewer. */
        private const val MEDIA_CACHE_DIR = "netdisk-media"

        /** Cached pictures older than this are removed before each download. */
        private const val MEDIA_CACHE_MAX_AGE_MS = 7L * 24 * 60 * 60 * 1000

        /** Characters a cache or staging file name may not carry (path separators and friends). */
        private val invalidMediaNameChars = Regex("[\\\\/:*?\"<>|\\p{Cntrl}]")

        private const val POLL_INTERVAL_MS = 2_000L

        /** Launch check delay after sign-in (~30 s). */
        private const val AUTO_UPDATE_CHECK_DELAY_MS = 30_000L

        /** Automatic checks run at most once per hour per process. */
        private const val UPDATE_CHECK_THROTTLE_MS = 60L * 60_000L

        /** How often a dedup scan's progress reaches the UI (~180 ms). */
        private const val DEDUP_PROGRESS_MS = 180L

        /** Poll interval while the Go core runs a dedup scan. */
        private const val DEDUP_POLL_MS = 400L

        /** Fallback poll interval while the Go core runs a 测速 probe. */
        private const val TUNE_POLL_MS = 800L

        /** Where picked files are staged for the Go core's path-based upload. */
        private const val UPLOAD_STAGING_DIR = "uploads"

        /** Default download directory under filesDir when the setting left `download_dir` blank. */
        private const val DOWNLOAD_DIR = "downloads"

        /** Upper bounds the settings page accepts (0 still means "default"/"unlimited"). */
        private const val MAX_THREADS = 16
        private const val MAX_PARALLEL_DOWN = 8
        private const val MAX_LIMIT_MBPS = 102_400

        /** Copy buffer for staging → SAF folder downloads (same as the Flutter client). */
        private const val DOWNLOAD_COPY_BUFFER = 256 * 1024

        /** How often an upload's Go transfer task is polled. */
        private const val UPLOAD_POLL_MS = 400L

        /** Settle time before believing a folder upload queued all its files. */
        private const val UPLOAD_SETTLE_MS = 2_000L

        /** Give up waiting for an upload task after this long (it may be paused). */
        private const val UPLOAD_WAIT_TIMEOUT_MS = 30L * 60_000L

        /** Debounce before the whole-netdisk 文件 search goes out. */
        private const val SEARCH_DEBOUNCE_MS = 350L

        /** Delay from the app becoming ready to the automatic launch backup (~2 s). */
        private const val OPEN_BACKUP_DELAY_MS = 2_000L

        /** Poll interval while waiting for the folder half of the launch run to stop. */
        private const val OPEN_BACKUP_IDLE_POLL_MS = 250L

        /** Give up on the album half if the service stays busy this long. */
        private const val OPEN_BACKUP_IDLE_WAIT_MS = 10_000L

        /** 网络与省电状态的轮询间隔。 */
        private const val NETWORK_POLL_INTERVAL_MS = 10_000L
    }
}
