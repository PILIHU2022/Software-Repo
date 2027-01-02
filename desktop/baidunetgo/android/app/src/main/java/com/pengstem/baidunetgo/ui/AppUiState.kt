package com.pengstem.baidunetgo.ui

import androidx.compose.ui.graphics.ImageBitmap
import com.pengstem.baidunetgo.data.AppSettings
import com.pengstem.baidunetgo.data.BackupStatus
import com.pengstem.baidunetgo.data.DedupGroup
import com.pengstem.baidunetgo.data.DedupKey
import com.pengstem.baidunetgo.data.FolderEntry
import com.pengstem.baidunetgo.data.LastResult
import com.pengstem.baidunetgo.data.MediaAlbum
import com.pengstem.baidunetgo.data.PendingConflicts
import com.pengstem.baidunetgo.data.RemoteFile
import com.pengstem.baidunetgo.data.RunSnapshot
import com.pengstem.baidunetgo.data.TransferRecord
import com.pengstem.baidunetgo.data.UpdateInfo
import com.pengstem.baidunetgo.goapi.BackupKey
import com.pengstem.baidunetgo.goapi.TuneStatus
import com.pengstem.baidunetgo.ui.dedup.DedupModel

/** Sign-in state machine of the whole app. */
sealed interface SessionState {
    data object Loading : SessionState
    data object SignedOut : SessionState
    data class SignedIn(val account: AccountUi?) : SessionState
}

/** Account info from the Go core's `/api/status` (user and quota). */
data class AccountUi(
    val name: String = "",
    val vipType: Int = 0,
    val avatarUrl: String = "",
    val used: Long = 0,
    val total: Long = 0,
) {
    val isMember: Boolean get() = vipType > 0

    /** The badge beside the name, "SVIP"/"VIP", or "" for a normal account. */
    val vipLabel: String
        get() = when (vipType) {
            1 -> "VIP"
            2 -> "SVIP"
            else -> ""
        }
}

/** One configured SAF folder plus its last run status. */
data class FolderUi(
    val entry: FolderEntry,
    val status: BackupStatus?,
)

/** One MediaStore album plus selection and last-sync status. */
data class AlbumUi(
    val album: MediaAlbum,
    val selected: Boolean,
    val status: BackupStatus?,
)

/** One recipient key, as shown in the 收件人 dialog (armored text stays on disk). */
data class RecipientUi(
    /** Short primary key id (last 8 upper-case hex digits), as Go reports it. */
    val keyId: String,
    val userId: String?,
    /** Full upper-case hex fingerprint; the UI shows its last 8 characters. */
    val fingerprint: String,
)

/** The signer private key configured for signed backups. */
data class SignerUi(
    val userId: String?,
    val fingerprint: String,
)

/** QR / cookie sign-in UI state. */
data class SignInUi(
    val qr: ImageBitmap? = null,
    val phase: QrPhase = QrPhase.Idle,
    val loading: Boolean = false,
    val error: String? = null,
)

enum class QrPhase { Idle, Waiting, Scanned, Confirmed, Expired, Error }

/**
 * The read-only netdisk browser's state: the folder being shown, the parent
 * paths a back press unwinds, and the folder's entries as last read.
 */
data class FilesUi(
    /** The netdisk path being shown, "/" for the root. */
    val path: String = "/",
    /** Parents of [path], deepest last; the system back unwinds them. */
    val stack: List<String> = emptyList(),
    val entries: List<RemoteFile> = emptyList(),
    val loading: Boolean = false,
    val refreshing: Boolean = false,
    val loaded: Boolean = false,
    val error: String? = null,
    /** The search box's text; non-blank switches the page into search mode. */
    val query: String = "",
    /** false = search the folder shown, true = search the whole netdisk. */
    val scopeAll: Boolean = false,
    val searching: Boolean = false,
    val results: List<RemoteFile> = emptyList(),
    val searchError: String? = null,
    /** Listing order: 0 = 名称, 1 = 大小, 2 = 修改时间. */
    val sortBy: Int = 0,
    /** true = 升序, false = 降序. */
    val sortAsc: Boolean = true,
    /** An upload picked in the FAB is running, and the file name it will take. */
    val uploading: Boolean = false,
    val uploadName: String = "",
    /** Steps the Go core's undo stack holds; 0 disables the 撤销 button. */
    val undoDepth: Int = 0,
    /** The label of the next undoable step (重命名 / 移动 / 复制 / 删除 …), "" when empty. */
    val undoLabel: String = "",
)

/** Which write operation a [PendingFileConflict] belongs to. */
enum class FileTransferKind { Move, Copy, Upload }

/**
 * A move/copy/upload whose destination already has same-name entries: the
 * 覆盖 / 保留两者 / 跳过 dialog is up and [AppViewModel.answerFileConflict]
 * will run the operation with the chosen Go conflict policy. Cleared by
 * answering or cancelling the dialog.
 *
 * For [FileTransferKind.Upload], [paths] are the staged local paths and
 * [uploadRoot] is the temporary staging directory to clean up (null for a SAF
 * folder snapshot, which is persistent and must not be deleted).
 */
data class PendingFileConflict(
    val kind: FileTransferKind,
    val paths: List<String>,
    val targetDir: String,
    val conflicts: List<String>,
    val uploadRoot: String? = null,
    val uploadLabel: String = "",
    val uploadCount: Int = 0,
    val uploadIsFolder: Boolean = false,
    val uploadIsEmptyFile: Boolean = false,
)

/**
 * The `conflict` values the Go core's `/api/move` and `/api/copy` accept
 * (`internal/service/files.go`: rename / replace / skip). 覆盖 maps to replace,
 * which moves the existing copy to the recycle bin first; 保留两者 keeps both
 * by renaming the incoming entry; 跳过 leaves the existing copy alone.
 */
object FileConflictPolicy {
    const val RENAME = "rename"
    const val REPLACE = "replace"
    const val SKIP = "skip"
}

/**
 * The duplicate finder's state. [groups] is what the last scan found; the two
 * views order it without holding rows of their own, so switching views and
 * folding headings keeps [chosen] as it was.
 */
data class DedupUi(
    val root: String = "/",
    val scanning: Boolean = false,
    val loaded: Boolean = false,
    val groups: List<DedupGroup> = emptyList(),
    /** 0 = 按重复组, 1 = 按文件夹. */
    val view: Int = 0,
    /** Folders folded away in the folder view, by netdisk path. */
    val foldersFolded: Set<String> = emptySet(),
    /** Groups folded away in the group view, by their key. */
    val groupsFolded: Set<DedupKey> = emptySet(),
    /** Files chosen to move to the recycle bin, by path. */
    val chosen: Set<String> = emptySet(),
    val skipped: Int = 0,
    val failed: Int = 0,
    val truncated: Boolean = false,
    /** 当前结果来自本地缓存，右上角静默提示，手动刷新才会重新扫描网盘。 */
    val cached: Boolean = false,
    /** 网盘在扫描后有变动，或缓存较旧。 */
    val stale: Boolean = false,
    val scannedDirs: Int = 0,
    val scannedFiles: Int = 0,
    val currentDir: String = "",
    val error: String? = null,
    val busy: Boolean = false,
    val confirmDelete: Boolean = false,
    val actError: String? = null,
) {
    /** The folders of the folder view, as the pure model builds them. */
    val dirs: List<DedupModel.Folder> get() = DedupModel.folders(groups, root)

    private val totals: DedupModel.Totals get() = DedupModel.totals(groups, chosen)

    val selCount: Int get() = totals.selCount

    val selBytes: Long get() = totals.selBytes

    val totalReclaim: Long get() = totals.totalReclaim
}

/**
 * State of the in-app update check, driven by [com.pengstem.baidunetgo.data.UpdateChecker].
 * `UpToDate`/`Error` are terminal for one check: the shell reports them as a
 * snackbar and moves back to [Idle].
 */
sealed interface UpdateUiState {
    data object Idle : UpdateUiState
    data object Checking : UpdateUiState

    /** A newer release was found; [fromAutoCheck] marks the silent launch check. */
    data class Available(val info: UpdateInfo, val fromAutoCheck: Boolean) : UpdateUiState

    /** The feed has nothing newer; [latestVersionName] is what it advertises. */
    data class UpToDate(val latestVersionName: String?) : UpdateUiState

    /** The feed was unreachable or unparseable (silent for automatic checks). */
    data object Error : UpdateUiState
}

/** 当前网络与省电状态（Android 侧检测，对齐 Flutter 的 NetworkState）。 */
data class NetworkUi(
    val connected: Boolean = false,
    val wifi: Boolean = false,
    val metered: Boolean = false,
    val powerSave: Boolean = false,
) {
    /** 正在走移动流量（连着且按流量计费）。 */
    val onCellular: Boolean get() = connected && metered
}

/**
 * Whether an automatic launch backup may start for [settings] on [network].
 * [unmetered] comes from the active network's capabilities (the same check
 * [com.pengstem.baidunetgo.service.BackupWorker] uses); [NetworkUi.powerSave]
 * mirrors Go's `autoBackupBlocked` power-save gate. Manual 立即备份 never calls
 * this.
 */
fun openBackupAllowed(
    settings: AppSettings,
    network: NetworkUi,
    unmetered: Boolean,
): Boolean {
    if (settings.wifiOnly && !unmetered) return false
    if (settings.noBackupOnPowerSave && network.powerSave) return false
    return true
}

/**
 * The single immutable state of the app, exposed as `StateFlow<AppUiState>`.
 * Every field is a data class, so Compose can skip unchanged subtrees.
 */
data class AppUiState(
    val booting: Boolean = true,
    val session: SessionState = SessionState.Loading,
    val settings: AppSettings = AppSettings(),
    val account: AccountUi? = null,
    val accountLoading: Boolean = false,
    val folders: List<FolderUi> = emptyList(),
    val foldersRefreshing: Boolean = false,
    val albums: List<AlbumUi> = emptyList(),
    val albumsLoading: Boolean = false,
    val albumPermission: Boolean = false,
    val passphraseSet: Boolean = false,
    /** Recipient public keys configured for key-based encryption. */
    val recipients: List<RecipientUi> = emptyList(),
    /** The signer private key, when one is set. */
    val signer: SignerUi? = null,
    /** 导入的全部 GPG 签名密钥（含信任、可签名与当前选择状态）。 */
    val gpgKeys: List<BackupKey> = emptyList(),
    /** GPG 密钥子页面正在向 Go 核心刷新密钥列表。 */
    val gpgKeysLoading: Boolean = false,
    /** Go `backupStatus.autoBlocked`：自动备份被跳过的原因（mobile / power-save），空串=不跳过。 */
    val backupAutoBlocked: String = "",
    /** 当前网络与省电状态；bootstrap、onResume 和 10 秒轮询会刷新。 */
    val network: NetworkUi = NetworkUi(),
    val folderRun: RunSnapshot? = null,
    val albumRun: RunSnapshot? = null,
    val lastFolderResult: LastResult? = null,
    val lastAlbumResult: LastResult? = null,
    val history: List<TransferRecord> = emptyList(),
    val signIn: SignInUi = SignInUi(),
    val update: UpdateUiState = UpdateUiState.Idle,
    /** 自动优化传输 card: current plan, probe state and last measurement. */
    val tune: TuneStatus? = null,
    val files: FilesUi = FilesUi(),
    /**
     * A move/copy waiting for the user's conflict policy; non-null puts the
     * 覆盖/保留两者/跳过 dialog on screen (drawn above every destination).
     */
    val pendingFileConflict: PendingFileConflict? = null,
    /**
     * One-shot share link from 分享文件: non-null puts the copyable link
     * dialog on screen; the shell clears it through [AppViewModel.dismissShareLink].
     */
    val shareLink: String? = null,
    val dedup: DedupUi = DedupUi(),
    /** Which segment of the 备份 hub is showing: 0 = 文件夹备份, 1 = 相册备份. */
    val backupTab: Int = 0,
    /**
     * A backup run found same-name files with different content and waits for
     * the user's 覆盖/跳过 choice; non-null puts the 备份冲突 dialog on screen.
     */
    val pendingConflicts: PendingConflicts? = null,
    /**
     * Non-fatal Go-core startup failure: the in-process core could not start,
     * so the app stays signed out with Kotlin default settings. null while the
     * core runs (or in tests/previews); the shell only logs it.
     */
    val coreError: String? = null,
) {
    val running: Boolean get() = folderRun != null || albumRun != null

    val selectedAlbumCount: Int get() = albums.count { it.selected }

    val hasSession: Boolean get() = session is SessionState.SignedIn

    /** 正在走移动流量（当前网络状态）。 */
    val onCellular: Boolean get() = network.onCellular
}

/** Preview/sample data so screens can be previewed without a ViewModel. */
object AppUiSamples {

    val folder = FolderEntry(uri = "content://tree/sample", name = "相机")
    val album = MediaAlbum(
        bucketId = 1L,
        displayName = "相机",
        imageCount = 128,
        videoCount = 3,
        sizeBytes = 1_500_000_000L,
        coverUri = null,
        lastModified = 0L,
    )

    val signedIn = AppUiState(
        booting = false,
        session = SessionState.SignedIn(AccountUi("测试账号", vipType = 1, used = 12_000_000_000, total = 2_000_000_000_000)),
        settings = AppSettings(
            folders = listOf(folder),
            encryptMode = com.pengstem.baidunetgo.data.EncryptMode.Both,
            sign = true,
        ),
        folders = listOf(FolderUi(folder, BackupStatus(lastBackupAt = 0))),
        albums = listOf(AlbumUi(album, selected = false, status = null)),
        albumPermission = true,
        passphraseSet = true,
        recipients = listOf(
            RecipientUi(
                keyId = "4B8D3F2A1C9E7061",
                userId = "张三 <zhangsan@example.com>",
                fingerprint = "4B8D3F2A1C9E7061AB12CD34EF56789012345678",
            ),
        ),
        signer = SignerUi(
            userId = "手机备份 <phone@example.com>",
            fingerprint = "9A7C5E3D1F0B2468ACE13579BDF0246813579BDF",
        ),
        history = listOf(
            TransferRecord(
                id = "1",
                kind = "folder",
                label = "文件夹备份",
                finishedAt = 0,
                uploaded = 12,
                skipped = 3,
                failed = 0,
                bytes = 30_000_000,
            ),
        ),
    )

    val signedOut = AppUiState(booting = false, session = SessionState.SignedOut)
}
