package com.pengstem.baidunetgo.ui

import android.app.Application
import android.content.Context
import android.graphics.Bitmap
import androidx.compose.material3.SnackbarHostState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.material3.Text
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.down
import androidx.compose.ui.test.moveTo
import androidx.compose.ui.test.performScrollToIndex
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.up
import androidx.compose.ui.test.swipeUp
import androidx.test.core.app.ApplicationProvider
import com.pengstem.baidunetgo.BuildConfig
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.AppSettings
import com.pengstem.baidunetgo.data.BackupConflict
import com.pengstem.baidunetgo.data.BackupStatus
import com.pengstem.baidunetgo.data.DedupFile
import com.pengstem.baidunetgo.data.DedupGroup
import com.pengstem.baidunetgo.data.DedupKey
import com.pengstem.baidunetgo.data.FolderEntry
import com.pengstem.baidunetgo.data.LastResult
import com.pengstem.baidunetgo.data.LauncherIcon
import com.pengstem.baidunetgo.data.MediaAlbum
import com.pengstem.baidunetgo.data.PendingConflicts
import com.pengstem.baidunetgo.data.RemoteFile
import com.pengstem.baidunetgo.data.RunKind
import com.pengstem.baidunetgo.data.RunSnapshot
import com.pengstem.baidunetgo.data.TransferRecord
import com.pengstem.baidunetgo.data.UpdateInfo
import com.pengstem.baidunetgo.ui.navigation.BaiduNetGoDestination
import com.pengstem.baidunetgo.ui.components.ConflictDialog
import com.pengstem.baidunetgo.ui.components.bottomBarDestinations
import com.pengstem.baidunetgo.ui.components.DestDialog
import com.pengstem.baidunetgo.ui.components.EncryptScopeDialog
import com.pengstem.baidunetgo.ui.components.EncryptScopeItem
import com.pengstem.baidunetgo.ui.components.ExpressiveButtonGroup
import com.pengstem.baidunetgo.ui.components.ExpressiveSegmentedRow
import com.pengstem.baidunetgo.ui.components.RecipientsDialog
import com.pengstem.baidunetgo.ui.components.LauncherIconDialog
import com.pengstem.baidunetgo.ui.components.UpdateDialog
import com.pengstem.baidunetgo.ui.dedup.DedupModel
import com.pengstem.baidunetgo.ui.screens.FileDetailsDialog
import com.pengstem.baidunetgo.ui.screens.FilesScreen
import com.pengstem.baidunetgo.ui.screens.FilesSelectionSheet
import com.pengstem.baidunetgo.ui.screens.SignInScreen
import com.pengstem.baidunetgo.ui.theme.BaiduNetGoTheme
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.TimeUnit
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Renders the real Compose screens on the JVM with Robolectric's native
 * graphics and writes them as PNGs, so the Material 3 design can be reviewed
 * without a device (no emulator is available on this machine).
 *
 * Everything captured here is the app's own composable tree: the shell
 * ([BaiduNetGoApp], i.e. large top app bar + bottom [androidx.compose.material3.ShortNavigationBar]
 * + the screens) is rendered exactly as `MainActivity` shows it, with a
 * realistic [AppUiState]; 登录 is [SignInScreen] as the signed-out route shows
 * it. Only the state is fabricated — no production code is bypassed.
 *
 * Layout is 411 x 891 dp at xhdpi (a Pixel-class phone), so each PNG is
 * 822 x 1782 px. Screenshots land in `android/screenshots/`.
 *
 * The brand color scheme is used ([BaiduNetGoTheme] with `dynamicColor = false`)
 * so the design can be judged on its own palette; on Android 12+ the real app
 * may use the wallpaper-derived scheme instead.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [33], qualifiers = "w411dp-h891dp-xhdpi")
class ScreenshotTest {

    @get:Rule
    val compose = createComposeRule()

    private val context: Context = ApplicationProvider.getApplicationContext()

    /** Real ViewModel: the screens need it for their callbacks (never invoked here). */
    private val viewModel: AppViewModel by lazy {
        AppViewModel(ApplicationProvider.getApplicationContext<Application>())
    }

    // Each screenshot gets its own composition and exactly one navigation
    // click. Reusing one activity for several captures leaves the Material 3
    // navigation bar's selection pill half faded on the items visited before
    // (Robolectric freezes that transition), which would misrepresent the UI.

    @Test
    fun signInLight() = signIn("signin-light", dark = false)

    @Test
    fun signInDark() = signIn("signin-dark", dark = true)

    /** 登录 while the QR is still being fetched: the official LoadingIndicator. */
    @Test
    fun signInLoadingLight() = signIn(
        "signin-loading-light",
        dark = false,
        state = SignInUi(phase = QrPhase.Waiting, loading = true),
    )

    @Test
    fun backupLight() = shell("backup-light", dark = false, BaiduNetGoDestination.Backup)

    @Test
    fun backupDark() = shell("backup-dark", dark = true, BaiduNetGoDestination.Backup)

    /** The lower half of the 加密 group: 收件人, the signing switch and 签名密钥. */
    @Test
    fun backupSigningLight() = shell(
        "backup-signing-light",
        dark = false,
        destination = BaiduNetGoDestination.Backup,
        smallSwipes = 2,
    )

    @Test
    fun backupRunningLight() = shell(
        "backup-running-light",
        dark = false,
        destination = BaiduNetGoDestination.Backup,
        swipes = 2,
    )

    @Test
    fun backupAlbumsLight() = shell(
        "backup-albums-light",
        dark = false,
        destination = BaiduNetGoDestination.Backup,
        state = sampleState().copy(backupTab = 1),
    )

    @Test
    fun backupAlbumsDark() = shell(
        "backup-albums-dark",
        dark = true,
        destination = BaiduNetGoDestination.Backup,
        state = sampleState().copy(backupTab = 1),
    )

    @Test
    fun backupAlbumsListLight() = shell(
        "backup-albums-list-light",
        dark = false,
        destination = BaiduNetGoDestination.Backup,
        state = sampleState().copy(backupTab = 1),
        swipes = 2,
    )

    /**
     * 选择相册 sheet (list view): the three in-scope albums carry the small
     * 加密 lock beside their names, so where the 加密范围 lands is discoverable
     * from the picker that chooses the albums.
     */
    @Test
    fun backupAlbumsPickerLight() {
        compose.setContent {
            BaiduNetGoTheme(darkTheme = false, dynamicColor = false) {
                BaiduNetGoApp(
                    state = sampleState().copy(backupTab = 1),
                    vm = viewModel,
                    snackbarHostState = SnackbarHostState(),
                )
            }
        }
        compose.waitForIdle()
        openTool(BaiduNetGoDestination.Backup)
        // The 相册设置 group has grown (自动备份相册, 备份到, 仅 WiFi, 加密…), so
        // the 选择相册 button can sit below the fold on this 822 x 1782 screen:
        // scroll it into view rather than assuming it is there.
        val choose = compose.onNode(
            hasText(context.getString(R.string.album_choose)).and(hasClickAction()),
        )
        compose.onAllNodes(hasScrollAction())[0].performTouchInput { swipeUp() }
        compose.waitForIdle()
        choose.performClick()
        compose.mainClock.advanceTimeBy(1_000)
        compose.waitForIdle()
        capture("backup-albums-picker-light")
    }

    @Test
    fun transferLight() = shell("transfer-light", dark = false, BaiduNetGoDestination.Transfer)

    @Test
    fun transferDark() = shell("transfer-dark", dark = true, BaiduNetGoDestination.Transfer)

    @Test
    fun filesLight() = shell("files-light", dark = false, BaiduNetGoDestination.Files)

    @Test
    fun filesDark() = shell("files-dark", dark = true, BaiduNetGoDestination.Files)

    /** 文件 while its first listing is loading: the official LoadingIndicator. */
    @Test
    fun filesLoadingLight() = shell(
        "files-loading-light",
        dark = false,
        destination = BaiduNetGoDestination.Files,
        state = sampleState().let { state ->
            state.copy(files = state.files.copy(loaded = true, loading = true))
        },
    )

    /** The floating bottom bar shows only the top-level destinations. */
    @Test
    fun bottomNavigationShowsTopLevelDestinations() {
        compose.setContent {
            BaiduNetGoTheme(darkTheme = false, dynamicColor = false) {
                BaiduNetGoApp(
                    state = sampleState(),
                    vm = viewModel,
                    snackbarHostState = SnackbarHostState(),
                )
            }
        }
        compose.waitForIdle()
        bottomBarDestinations.forEach { destination ->
            val label = context.getString(destination.labelRes)
            val nodes = compose.onAllNodes(hasText(label).and(hasClickAction()))
                .fetchSemanticsNodes()
            check(nodes.isNotEmpty()) { "missing bottom navigation item for ${destination.name}" }
        }
        // Backup and Dedup now live in 工具箱 instead of the bar.
        listOf(BaiduNetGoDestination.Backup, BaiduNetGoDestination.Dedup).forEach { destination ->
            val label = context.getString(destination.labelRes)
            val nodes = compose.onAllNodes(hasText(label).and(hasClickAction()))
                .fetchSemanticsNodes()
            check(nodes.isEmpty()) { "${destination.name} must not be a bottom-bar item" }
        }
        capture("navigation-top-level-destinations-light")
    }

    /**
     * The 文件 main action is the official FloatingActionButtonMenu: the toggle
     * FAB opens all four items and choosing 排序方式 still opens the sort dialog.
     */
    @Test
    fun filesFabMenuOpensSortDialog() {
        compose.setContent {
            BaiduNetGoTheme(darkTheme = false, dynamicColor = false) {
                BaiduNetGoApp(
                    state = sampleState(),
                    vm = viewModel,
                    snackbarHostState = SnackbarHostState(),
                )
            }
        }
        compose.waitForIdle()
        compose.onNode(hasContentDescription(context.getString(R.string.files_fab_more)))
            .performClick()
        compose.waitForIdle()
        listOf(
            R.string.files_fab_sort,
            R.string.files_fab_new_folder,
            R.string.files_fab_new_file,
            R.string.files_fab_upload,
        ).forEach { label ->
            compose.onNodeWithText(context.getString(label)).assertIsDisplayed()
        }
        compose.onNodeWithText(context.getString(R.string.files_fab_sort)).performClick()
        compose.waitForIdle()
        compose.onNodeWithText(context.getString(R.string.files_sort_direction))
            .assertIsDisplayed()
        capture("files-sort-dialog-light")
    }

    /**
     * The reusable segmented controls render from material3's official
     * ToggleButton / ButtonGroup and report their selection back.
     */
    @Test
    fun expressiveSegmentedControlsToggle() {
        val folderOption = context.getString(R.string.dedup_view_folders)
        val allScope = context.getString(R.string.files_search_scope_all)
        compose.setContent {
            BaiduNetGoTheme(darkTheme = false, dynamicColor = false) {
                var toggleIndex by remember { mutableStateOf(0) }
                var groupIndex by remember { mutableStateOf(0) }
                Column(
                    modifier = Modifier.fillMaxSize().padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    ExpressiveSegmentedRow(
                        options = listOf(
                            context.getString(R.string.dedup_view_groups),
                            folderOption,
                        ),
                        selectedIndex = toggleIndex,
                        onSelect = { toggleIndex = it },
                    )
                    ExpressiveButtonGroup(
                        options = listOf(
                            context.getString(R.string.files_search_scope_current),
                            allScope,
                        ),
                        selectedIndex = groupIndex,
                        onSelect = { groupIndex = it },
                    )
                    Text("toggle=$toggleIndex group=$groupIndex")
                }
            }
        }
        compose.waitForIdle()
        compose.onNodeWithText(folderOption).performClick()
        compose.onNodeWithText(allScope).performClick()
        compose.waitForIdle()
        compose.onNodeWithText("toggle=1 group=1").assertIsDisplayed()
        capture("expressive-segmented-controls-light")
    }

    @Test
    fun dedupLight() = shell("dedup-light", dark = false, BaiduNetGoDestination.Dedup)

    @Test
    fun dedupDark() = shell("dedup-dark", dark = true, BaiduNetGoDestination.Dedup)

    /** The redesigned file details dialog: name on its own line, the MD5 wrapping. */
    @Test
    fun fileDetailsLight() = dialog("file-details-light", dark = false) {
        FileDetailsDialog(
            path = "/我的文档/2026 年度发票汇总与报销明细.pdf",
            entry = RemoteFile(
                name = "2026 年度发票汇总与报销明细.pdf",
                isDir = false,
                size = 233_000L,
                fsId = 9005L,
                md5 = "e5f6a7b8c9d0e1f2a3b4c5d6e7f80912",
                modified = 0L,
            ),
            onDismiss = {},
        )
    }

    /** 文件 in search mode: the scope control, the result count and full-path rows. */
    @Test
    fun filesSearchLight() = shell(
        "files-search-light",
        dark = false,
        destination = BaiduNetGoDestination.Files,
        state = sampleState().let { s ->
            s.copy(
                files = s.files.copy(
                    query = "读我",
                    scopeAll = true,
                    searching = false,
                    results = listOf(
                        RemoteFile(
                            name = "读我.txt",
                            isDir = false,
                            size = 1_024L,
                            fsId = 7001L,
                            md5 = "aa11bb22cc33dd44ee55ff6600112233",
                            modified = 0L,
                            path = "/文档/读我.txt",
                        ),
                        RemoteFile(
                            name = "读我（副本）.txt",
                            isDir = false,
                            size = 1_024L,
                            fsId = 7002L,
                            md5 = "aa11bb22cc33dd44ee55ff6600112233",
                            modified = 0L,
                            path = "/代码/备份/读我（副本）.txt",
                        ),
                    ),
                ),
            )
        },
    )

    /** The 文件 FAB expanded into 排序方式 / 新建文件夹 / 新建文件 / 上传. */
    @Test
    fun filesFabLight() = shell(
        "files-fab-light",
        dark = false,
        destination = BaiduNetGoDestination.Files,
        expandFab = true,
    )

    /**
     * 文件 in multi-select: the selection bar over rows drawn with the
     * secondaryContainer highlight and a check. The set is injected through the
     * screen's `selection` parameter here; [filesDragSelectLight] drives the same
     * state through a real long-press-and-drag gesture instead.
     */
    @Test
    fun filesSelectionLight() = filesSelectionRender("files-selection-light", dark = false)

    /**
     * A real long-press-then-drag gesture: press the first folder row, hold past
     * the long-press timeout so the selection starts, then move the finger down
     * across three more rows and lift. The rows the drag passed must all end up
     * selected, which is what "拖拽选择" means; the screenshot doubles as the
     * proof and as the regression image for that behaviour.
     */
    @Test
    fun filesDragSelectLight() {
        // The whole app shell: the selection state lives in it now, because its
        // count row is drawn in the top app bar (so starting a drag never shifts
        // the listing). Press the first folder row, hold past the long-press
        // timeout, drag down across three more rows, and lift: every row the drag
        // passed must end up selected.
        compose.setContent {
            BaiduNetGoTheme(darkTheme = false, dynamicColor = false) {
                BaiduNetGoApp(
                    state = sampleState(),
                    vm = viewModel,
                    snackbarHostState = SnackbarHostState(),
                )
            }
        }
        compose.waitForIdle()
        // Rows in the sample listing, in root pixels (411 x 891 dp at xhdpi):
        // 报告 ~536, 图片 ~688, 项目计划.docx ~881, 旅行视频.mp4 ~1033. The
        // selection row replaces the bar's contents instead of inserting a new
        // bar, so these positions hold for the whole drag.
        compose.onRoot().performTouchInput {
            down(Offset(411f, 536f))
            advanceEventTime(700)
            moveTo(Offset(411f, 688f))
            advanceEventTime(40)
            moveTo(Offset(411f, 881f))
            advanceEventTime(40)
            moveTo(Offset(411f, 1033f))
            advanceEventTime(40)
            up()
        }
        compose.waitForIdle()
        capture("files-drag-select-light")
    }

    /**
     * A plain swipe must still scroll the list while rows are selected — the
     * selection lives in the top bar and the page's gesture detector must not
     * swallow a drag that is not a long-press select. This caught a real bug: the
     * scaffold's app-bar nested-scroll connection swallowed every drag on 文件,
     * whose bar never collapses, so the page would not scroll at all.
     */
    @Test
    fun filesScrollWhileSelectedLight() {
        val many = (1..24).map { i ->
            RemoteFile(
                name = "归档目录 ${i.toString().padStart(2, '0')}",
                isDir = true,
                size = 0L,
                fsId = 8000L + i,
                md5 = "",
                modified = 0L,
            )
        }
        compose.setContent {
            BaiduNetGoTheme(darkTheme = false, dynamicColor = false) {
                BaiduNetGoApp(
                    state = sampleState().let { it.copy(files = it.files.copy(entries = many)) },
                    vm = viewModel,
                    snackbarHostState = SnackbarHostState(),
                )
            }
        }
        compose.waitForIdle()
        // Select the first row (long press, no drag).
        compose.onRoot().performTouchInput {
            down(Offset(411f, 536f))
            advanceEventTime(700)
            up()
        }
        compose.waitForIdle()
        // A plain swipe now has to scroll the list with the choice kept.
        compose.onRoot().performTouchInput {
            down(Offset(411f, 1400f))
            advanceEventTime(40)
            moveTo(Offset(411f, 1100f))
            advanceEventTime(40)
            moveTo(Offset(411f, 800f))
            advanceEventTime(40)
            up()
        }
        compose.mainClock.advanceTimeBy(600)
        compose.waitForIdle()
        capture("files-scroll-while-selected-light")
    }

    /**
     * Auto-scroll at the edge of a drag-selection: a long list, a long press, then
     * the finger held at the bottom edge. Each 16 ms tick must move the list and
     * take the row it now covers, so the shot shows rows past the ones the finger
     * physically crossed (the first row is gone from the top, i.e. it scrolled).
     */
    @Test
    fun filesDragAutoScrollLight() {
        val many = (1..24).map { i ->
            RemoteFile(
                name = "归档目录 ${i.toString().padStart(2, '0')}",
                isDir = true,
                size = 0L,
                fsId = 8000L + i,
                md5 = "",
                modified = 0L,
            )
        }
        compose.setContent {
            BaiduNetGoTheme(darkTheme = false, dynamicColor = false) {
                BaiduNetGoApp(
                    state = sampleState().let { it.copy(files = it.files.copy(entries = many)) },
                    vm = viewModel,
                    snackbarHostState = SnackbarHostState(),
                )
            }
        }
        compose.waitForIdle()
        compose.mainClock.autoAdvance = false
        compose.onRoot().performTouchInput {
            down(Offset(411f, 536f))
            advanceEventTime(700)
            // Past the bottom edge of the viewport (~1750 px) and held there.
            moveTo(Offset(411f, 1780f))
        }
        // Give the ticker time to keep scrolling well past the rows the finger
        // physically crossed.
        compose.mainClock.advanceTimeBy(1_200)
        compose.onRoot().performTouchInput { up() }
        compose.mainClock.autoAdvance = true
        compose.waitForIdle()
        capture("files-drag-autoscroll-light")
    }

    /** The read-only action sheet a single-file selection opens. */
    @Test
    fun filesSelectionSheetLight() = dialog("files-selection-sheet-light", dark = false) {
        FilesSelectionSheet(
            selected = listOf(
                RemoteFile(
                    name = "项目计划.docx",
                    isDir = false,
                    size = 512_000L,
                    fsId = 9003L,
                    md5 = "c1d2e3f4a5b60718293a4b5c6d7e8f90",
                    modified = 0L,
                ),
            ),
            onCopyPath = {},
            onDetails = {},
            onOpen = {},
            onOpenFolder = {},
            onDismiss = {},
        )
    }

    /** 收件人 management dialog with two fake keys (userId + short fingerprint). */
    @Test
    fun recipientsDialogLight() = dialog("recipients-dialog-light", dark = false) {
        RecipientsDialog(
            recipients = listOf(
                RecipientUi(
                    keyId = "4B8D3F2A1C9E7061",
                    userId = "张三 <zhangsan@example.com>",
                    fingerprint = "4B8D3F2A1C9E7061AB12CD34EF56789012345678",
                ),
                RecipientUi(
                    keyId = "0123456789ABCDEF",
                    userId = "李四 <lisi@example.com>",
                    fingerprint = "0123456789ABCDEF0123456789ABCDEF01234567",
                ),
            ),
            onRemove = {},
            onAdd = { _, _ -> },
            onDismiss = {},
        )
    }

    /**
     * 加密范围 picker: three albums with their 项数 · 大小 subtitles, two in
     * scope. A partial selection leaves the 全选 / 全不选 pill with neither
     * side chosen, while the checkbox rows show exactly what will be encrypted.
     */
    @Test
    fun encryptScopeDialogLight() = dialog("encrypt-scope-dialog-light", dark = false) {
        EncryptScopeDialog(
            title = context.getString(R.string.encrypt_scope_title_album),
            description = context.getString(R.string.encrypt_scope_desc),
            items = listOf(
                EncryptScopeItem(
                    id = "1",
                    label = "相机",
                    subtitle = context.getString(R.string.album_items, 131, "1.4 GB"),
                ),
                EncryptScopeItem(
                    id = "2",
                    label = "微信",
                    subtitle = context.getString(R.string.album_items, 539, "4.5 GB"),
                ),
                EncryptScopeItem(
                    id = "3",
                    label = "截图",
                    subtitle = context.getString(R.string.album_items, 64, "210 MB"),
                ),
            ),
            selectedIds = setOf("1", "2"),
            emptyText = context.getString(R.string.encrypt_scope_empty_album),
            allLabel = context.getString(R.string.encrypt_scope_select_all),
            noneLabel = context.getString(R.string.encrypt_scope_select_none),
            doneLabel = context.getString(R.string.encrypt_scope_done),
            onToggle = {},
            onSelectAll = {},
            onSelectNone = {},
            onDismiss = {},
        )
    }

    // The 签名密钥 dialog itself is not captured: a dialog holding a text
    // field never goes idle under Robolectric (IME loop), while the signing
    // switch and 签名密钥 row are covered by `backupSigningLight`.

    /** 启动图标 picker: the five launcher choices with the classic one checked. */
    @Test
    fun launcherIconDialogLight() = dialog("launcher-icon-dialog-light", dark = false) {
        LauncherIconDialog(
            current = LauncherIcon.Classic,
            onSelect = {},
            onDismiss = {},
        )
    }

    /** 有新版本 dialog with a fake newer release (the update-check available state). */
    @Test
    fun updateDialogLight() = dialog("update-dialog-light", dark = false) {
        UpdateDialog(
            info = UpdateInfo(
                versionCode = BuildConfig.VERSION_CODE + 1,
                versionName = "0.9.0",
                notes = "修复相册备份在部分机型上中断的问题。\n" +
                    "备份列表新增按时间筛选。\n" +
                    "修复深色主题下对话框按钮颜色。",
                apkUrl = "https://example.com/baidunetgo-0.9.0.apk",
                fdroidUrl = "https://f-droid.org/packages/com.pengstem.baidunetgo",
            ),
            currentVersionName = BuildConfig.VERSION_NAME,
            onIgnore = {},
            onDismiss = {},
        )
    }

    /**
     * 备份冲突: two same-name files whose cloud copies differ, each row on the
     * safe default 跳过. The nested photo shows the path line and an encrypted
     * one explains the .gpg ciphertext; the top-level file shows only its name,
     * like the desktop modal (the path would just repeat it).
     */
    @Test
    fun conflictDialogLight() = dialog("conflict-dialog-light", dark = false) {
        ConflictDialog(
            pending = PendingConflicts(
                id = 1L,
                kind = RunKind.Folder,
                conflicts = listOf(
                    conflict("2024/06/杭州.jpg"),
                    conflict("说明.txt", encrypted = true),
                ),
            ),
            onAnswer = {},
            onCancel = {},
        )
    }

    /**
     * One folder's own 目录 dialog: the chosen directory is its parent and
     * 跟随「备份到」 is offered because this tree has one of its own.
     */
    @Test
    fun folderDestDialogLight() = dialog("folder-dest-dialog-light", dark = false) {
        DestDialog(
            initial = "/备份/我的手机备份/文档归档",
            listFolders = { emptyList() },
            title = context.getString(R.string.backup_folder_dest_title, "文档"),
            hint = context.getString(R.string.backup_folder_dest_hint, "文档"),
            onSave = {},
            followLabel = context.getString(R.string.backup_folder_dest_follow),
            onFollow = {},
            onDismiss = {},
        )
    }

    /**
     * 相册备份's 备份到 dialog: the same editor, saying that each album makes a
     * folder of its own name inside the chosen directory.
     */
    @Test
    fun albumDestDialogLight() = dialog("album-dest-dialog-light", dark = false) {
        DestDialog(
            initial = "/备份/我的手机备份/照片",
            listFolders = { emptyList() },
            title = context.getString(R.string.backup_album_dest),
            hint = context.getString(R.string.backup_album_dest_hint),
            onSave = {},
            followLabel = context.getString(R.string.backup_album_dest_follow),
            onFollow = {},
            onDismiss = {},
        )
    }

    @Test
    fun settingsLight() = shell("settings-light", dark = false, BaiduNetGoDestination.Settings)

    @Test
    fun settingsDark() = shell("settings-dark", dark = true, BaiduNetGoDestination.Settings)

    @Test
    fun settingsAboutLight() = shell(
        "settings-about-light",
        dark = false,
        destination = BaiduNetGoDestination.Settings,
        swipes = 3,
    )

    // ---------------------------------------------------------------- helpers

    /** The app shell exactly as `MainActivity` shows it, on one destination. */
    private fun shell(
        name: String,
        dark: Boolean,
        destination: BaiduNetGoDestination,
        swipes: Int = 0,
        smallSwipes: Int = 0,
        state: AppUiState = sampleState(),
        expandFab: Boolean = false,
    ) {
        compose.setContent {
            BaiduNetGoTheme(darkTheme = dark, dynamicColor = false) {
                BaiduNetGoApp(
                    state = state,
                    vm = viewModel,
                    snackbarHostState = SnackbarHostState(),
                )
            }
        }
        compose.waitForIdle()
        // The app opens on 文件. Primary destinations remain bottom-bar items;
        // secondary destinations are opened through 工具箱's feature card.
        when (destination) {
            BaiduNetGoDestination.Files -> Unit
            else -> if (destination.opensFromToolbox) {
                openTool(destination)
            } else {
                compose.onNode(
                    hasText(context.getString(destination.labelRes)).and(hasClickAction()),
                ).performClick()
                compose.waitForIdle()
            }
        }
        if (expandFab) {
            compose.onNode(hasContentDescription(context.getString(R.string.files_fab_more)))
                .performClick()
            compose.waitForIdle()
        }
        // Swipes past the fold of the LazyColumn / LazyVerticalGrid /
        // verticalScroll so the lower part of a screen can be captured too.
        if (swipes > 0 || smallSwipes > 0) {
            val scrollable = compose.onAllNodes(hasScrollAction())[0]
            repeat(swipes) {
                scrollable.performTouchInput { swipeUp() }
                compose.waitForIdle()
            }
            // Short, slow drags for groups a full swipe (with its fling)
            // would jump clean past.
            repeat(smallSwipes) {
                scrollable.performTouchInput {
                    swipeUp(startY = centerY + 260f, endY = centerY - 240f, durationMillis = 1_500)
                }
                compose.waitForIdle()
            }
        }
        capture(name)
    }

    /** Opens a secondary destination from the toolbox's default card layout. */
    private fun openTool(destination: BaiduNetGoDestination) {
        compose.onNode(
            hasText(context.getString(BaiduNetGoDestination.Toolbox.labelRes))
                .and(hasClickAction()),
        ).performClick()
        compose.waitForIdle()
        compose.onNode(
            hasText(context.getString(destination.labelRes)).and(hasClickAction()),
        ).performClick()
        compose.waitForIdle()
    }

    /**
     * [FilesScreen] on its own, seeded with a multi-selection, for the
     * selection-state screenshot. It is the real screen (not a mock); only the
     * selection is injected, since a long-press drag cannot run headlessly.
     */
    private fun filesSelectionRender(name: String, dark: Boolean) {
        compose.setContent {
            BaiduNetGoTheme(darkTheme = dark, dynamicColor = false) {
                FilesScreen(
                    state = sampleState(),
                    vm = viewModel,
                    selection = setOf(9001L, 9003L, 9004L),
                    selectionSheetOpen = false,
                )
            }
        }
        compose.waitForIdle()
        capture(name)
    }

    /** The signed-out route: just [SignInScreen], as `MainActivity` shows it. */
    private fun signIn(
        name: String,
        dark: Boolean,
        state: SignInUi = SignInUi(phase = QrPhase.Waiting),
    ) {
        compose.setContent {
            BaiduNetGoTheme(darkTheme = dark, dynamicColor = false) {
                SignInScreen(
                    state = state,
                    onScreenVisible = {},
                    onScreenHidden = {},
                    onRefreshQr = {},
                    onCookieLogin = { _, _ -> },
                )
            }
        }
        compose.waitForIdle()
        capture(name)
    }

    /** A modal dialog (recipients / signer key management), centered on the theme. */
    private fun dialog(name: String, dark: Boolean, content: @Composable () -> Unit) {
        // The dialog's text field takes focus and its cursor blinks forever,
        // so idle-based waits never return: pause the clock, run the first
        // frames by hand and capture straight away.
        compose.mainClock.autoAdvance = false
        compose.setContent {
            BaiduNetGoTheme(darkTheme = dark, dynamicColor = false) {
                content()
            }
        }
        compose.mainClock.advanceTimeBy(1_000)
        val bitmap = compose.onRoot().captureToImage().asAndroidBitmap()
        val dir = File(requireNotNull(System.getProperty("screenshot.dir")) { "screenshot.dir not set" })
        dir.mkdirs()
        val file = File(dir, "$name.png")
        FileOutputStream(file).use { out ->
            check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)) { "PNG encode failed for $name" }
        }
        println("screenshot $name ${bitmap.width}x${bitmap.height} -> ${file.absolutePath}")
        compose.mainClock.autoAdvance = true
    }

    private fun capture(name: String) {
        // Let Material's ripple/indicator transitions settle; Robolectric does
        // not drive Compose's animation clock by itself.
        compose.mainClock.advanceTimeBy(2_000)
        compose.waitForIdle()
        val bitmap = compose.onRoot().captureToImage().asAndroidBitmap()
        val dir = File(requireNotNull(System.getProperty("screenshot.dir")) { "screenshot.dir not set" })
        dir.mkdirs()
        val file = File(dir, "$name.png")
        FileOutputStream(file).use { out ->
            check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)) { "PNG encode failed for $name" }
        }
        println("screenshot $name ${bitmap.width}x${bitmap.height} -> ${file.absolutePath}")
    }

    /** One 备份冲突 row: a local file the cloud holds with different content. */
    private fun conflict(path: String, encrypted: Boolean = false) = BackupConflict(
        label = "相机",
        relativePath = path,
        remote = "/备份/相机/$path" + if (encrypted) ".gpg" else "",
        localSize = 3_412_000L,
        localModified = 1_718_000_000_000L,
        localCreated = 1_700_000_000_000L,
        localMd5 = "3f1a9c7e5b2d8460aa13cd57ef902b18",
        remoteSize = 3_700_500L,
        remoteModified = 1_710_000_000_000L,
        remoteCreated = 1_690_000_000_000L,
        remoteMd5 = "9b8c7d6e5f4a3210fedcba9876543210",
        encrypted = encrypted,
    )

    // ---------------------------------------------------------------- sample state

    /**
     * One realistic signed-in state: a VIP account with quota, two SAF folders,
     * six MediaStore albums, both kinds of run in progress, last results and
     * three finished transfers. Timestamps are relative to now so the relative
     * labels ("2 小时前") look like a used app.
     */
    private fun sampleState(): AppUiState {
        val now = System.currentTimeMillis()
        fun ago(hours: Long): Long = now - TimeUnit.HOURS.toMillis(hours)

        val camera = FolderEntry(uri = "content://tree/primary%3ADCIM", name = "相机")
        // 文档 has its own netdisk parent directory, so the frame shows both the
        // following 备份到 card and one with a directory of its own.
        val documents = FolderEntry(
            uri = "content://tree/primary%3ADocuments",
            name = "文档",
            dir = "/备份/我的手机备份/文档归档",
        )
        val screenshots = FolderEntry(uri = "content://tree/primary%3APictures%2FScreenshots", name = "截图")

        val albums = listOf(
            MediaAlbum(
                bucketId = 1L,
                displayName = "相机",
                imageCount = 128,
                videoCount = 3,
                sizeBytes = 1_500_000_000L,
                coverUri = null,
                lastModified = ago(1),
            ),
            MediaAlbum(
                bucketId = 2L,
                displayName = "微信",
                imageCount = 512,
                videoCount = 27,
                sizeBytes = 4_800_000_000L,
                coverUri = null,
                lastModified = ago(3),
            ),
            MediaAlbum(
                bucketId = 3L,
                displayName = "截图",
                imageCount = 64,
                videoCount = 0,
                sizeBytes = 220_000_000L,
                coverUri = null,
                lastModified = ago(9),
            ),
            MediaAlbum(
                bucketId = 4L,
                displayName = "下载",
                imageCount = 21,
                videoCount = 12,
                sizeBytes = 870_000_000L,
                coverUri = null,
                lastModified = ago(30),
            ),
            MediaAlbum(
                bucketId = 5L,
                displayName = "屏幕录制",
                imageCount = 0,
                videoCount = 8,
                sizeBytes = 2_100_000_000L,
                coverUri = null,
                lastModified = ago(48),
            ),
            MediaAlbum(
                bucketId = 6L,
                displayName = "表情包",
                imageCount = 87,
                videoCount = 0,
                sizeBytes = 45_000_000L,
                coverUri = null,
                lastModified = ago(120),
            ),
        )

        val account = AccountUi(
            name = "测试账号",
            vipType = 2,
            used = 12_000_000_000L,
            total = 2_000_000_000_000L,
        )

        val nowSec = now / 1000L
        fun secsAgo(hours: Long): Long = nowSec - hours * 3_600L

        fun dup(path: String, size: Long, md5: String, fsId: Long, hoursAgo: Long) = DedupFile(
            path = path,
            name = path.substringAfterLast('/'),
            size = size,
            fsId = fsId,
            md5 = md5,
            modified = secsAgo(hoursAgo),
        )

        // Three duplicate groups over several folders, for the 查重 screenshots.
        val dedupGroups = listOf(
            DedupGroup(
                key = DedupKey(12_000_000L, "3f2a9c1e7b4d6058a1c2e3f4b5d6a7c8"),
                files = listOf(
                    dup("/备份/手机/IMG_20260101_120000.jpg", 12_000_000L, "3f2a9c1e7b4d6058a1c2e3f4b5d6a7c8", 101, 240),
                    dup("/照片/相机/IMG_20260101_120000.jpg", 12_000_000L, "3f2a9c1e7b4d6058a1c2e3f4b5d6a7c8", 102, 120),
                    dup("/下载/IMG_20260101_120000.jpg", 12_000_000L, "3f2a9c1e7b4d6058a1c2e3f4b5d6a7c8", 103, 48),
                ),
            ),
            DedupGroup(
                key = DedupKey(4_500_000L, "aa11bb22cc33dd44ee55ff6600112233"),
                files = listOf(
                    dup("/文档/合同.pdf", 4_500_000L, "aa11bb22cc33dd44ee55ff6600112233", 104, 300),
                    dup("/备份/文档/合同.pdf", 4_500_000L, "aa11bb22cc33dd44ee55ff6600112233", 105, 200),
                ),
            ),
            DedupGroup(
                key = DedupKey(8_200_000L, "99887766554433221100ffeeddccbbaa"),
                files = listOf(
                    dup("/音乐/歌单/一路向北.mp3", 8_200_000L, "99887766554433221100ffeeddccbbaa", 106, 400),
                    dup("/备份/音乐/一路向北.mp3", 8_200_000L, "99887766554433221100ffeeddccbbaa", 107, 150),
                    dup("/下载/一路向北.mp3", 8_200_000L, "99887766554433221100ffeeddccbbaa", 108, 30),
                ),
            ),
        )

        return AppUiState(
            booting = false,
            session = SessionState.SignedIn(account),
            settings = AppSettings(
                // Long enough that 备份到 cannot stay inline: the whole value has
                // to move to its own line below the label (the shared row's rule).
                dest = "/备份/我的手机备份/2026 年照片与文档归档",
                autoFolder = true,
                autoAlbum = true,
                intervalMinutes = 60,
                folderEncrypt = true,
                albumEncrypt = true,
                // A subset, so 加密范围 reads 已选 2 / 3 个 and 3 / 5 个 instead of
                // the null-scope 全部（N 个）.
                encryptedFolders = setOf(camera.uri, documents.uri),
                encryptedAlbums = setOf(1L, 2L, 3L),
                // Same five albums the AlbumUi list below marks selected: the
                // saved selection is what anyAlbumEncrypted() consults.
                selectedAlbums = setOf(1L, 2L, 3L, 4L, 5L),
                folders = listOf(camera, documents, screenshots),
                wifiOnly = true,
                concurrency = 2,
                encryptMode = com.pengstem.baidunetgo.data.EncryptMode.Both,
                sign = true,
            ),
            recipients = listOf(
                RecipientUi(
                    keyId = "4B8D3F2A1C9E7061",
                    userId = "张三 <zhangsan@example.com>",
                    fingerprint = "4B8D3F2A1C9E7061AB12CD34EF56789012345678",
                ),
                RecipientUi(
                    keyId = "0123456789ABCDEF",
                    userId = null,
                    fingerprint = "0123456789ABCDEF0123456789ABCDEF01234567",
                ),
            ),
            signer = SignerUi(
                userId = "手机备份 <phone@example.com>",
                fingerprint = "9A7C5E3D1F0B2468ACE13579BDF0246813579BDF",
            ),
            account = account,
            folders = listOf(
                FolderUi(
                    entry = camera,
                    status = BackupStatus(
                        lastBackupAt = ago(2),
                        uploaded = 128,
                        skipped = 6,
                        failed = 0,
                        bytes = 1_234_567_890L,
                        files = 134,
                    ),
                ),
                FolderUi(
                    entry = documents,
                    status = BackupStatus(
                        lastBackupAt = ago(26),
                        uploaded = 42,
                        skipped = 1,
                        failed = 2,
                        bytes = 456_000_000L,
                        files = 43,
                        errors = listOf("文档/发票/2026-10.pdf: 上传超时，已跳过"),
                    ),
                ),
                FolderUi(entry = screenshots, status = null),
            ),
            albums = albums.mapIndexed { index, album ->
                AlbumUi(
                    album = album,
                    selected = index != 5,
                    status = BackupStatus(
                        lastBackupAt = if (index < 4) ago(2L + index * 5) else 0L,
                        uploaded = album.imageCount + album.videoCount,
                        skipped = 0,
                        failed = 0,
                        bytes = album.sizeBytes,
                        files = album.imageCount + album.videoCount,
                    ).takeIf { index < 4 },
                )
            },
            albumPermission = true,
            passphraseSet = true,
            folderRun = RunSnapshot(
                kind = RunKind.Folder,
                label = "相机",
                file = "IMG_20261115_103244.jpg",
                percent = 0.62f,
                done = 78,
                total = 134,
                uploaded = 64,
                skipped = 14,
                failed = 0,
                bytesPerSecond = 2_300_000L,
                stepIndex = 1,
                stepCount = 3,
            ),
            albumRun = RunSnapshot(
                kind = RunKind.Album,
                label = "相机",
                file = "VID_20261115_102207.mp4",
                percent = 0.31f,
                done = 40,
                total = 131,
                uploaded = 39,
                skipped = 1,
                failed = 0,
                bytesPerSecond = 1_100_000L,
                stepIndex = 1,
                stepCount = 1,
            ),
            lastFolderResult = LastResult(
                finishedAt = ago(2),
                kind = "folder",
                uploaded = 128,
                skipped = 6,
                failed = 0,
                bytes = 1_234_567_890L,
            ),
            lastAlbumResult = LastResult(
                finishedAt = ago(5),
                kind = "album",
                uploaded = 87,
                skipped = 2,
                failed = 1,
                bytes = 987_654_321L,
                errors = listOf("相册「微信」中的 1 个视频超过单文件上限，已跳过"),
            ),
            history = listOf(
                TransferRecord(
                    id = "1",
                    kind = "folder",
                    label = "相机",
                    finishedAt = ago(2),
                    uploaded = 128,
                    skipped = 6,
                    failed = 0,
                    bytes = 1_234_567_890L,
                ),
                TransferRecord(
                    id = "2",
                    kind = "album",
                    label = "微信",
                    finishedAt = ago(5),
                    uploaded = 87,
                    skipped = 2,
                    failed = 1,
                    bytes = 987_654_321L,
                    errors = listOf("相册「微信」中的 1 个视频超过单文件上限，已跳过"),
                ),
                TransferRecord(
                    id = "3",
                    kind = "folder",
                    label = "文档",
                    finishedAt = ago(26),
                    uploaded = 42,
                    skipped = 1,
                    failed = 2,
                    bytes = 456_000_000L,
                    cancelled = true,
                ),
            ),
            signIn = SignInUi(phase = QrPhase.Waiting),
            files = FilesUi(
                path = "/我的文档",
                stack = listOf("/"),
                loaded = true,
                entries = listOf(
                    RemoteFile(name = "报告", isDir = true, size = 0L, fsId = 9001L, md5 = "", modified = nowSec),
                    RemoteFile(name = "图片", isDir = true, size = 0L, fsId = 9002L, md5 = "", modified = nowSec),
                    RemoteFile(
                        name = "项目计划.docx",
                        isDir = false,
                        size = 512_000L,
                        fsId = 9003L,
                        md5 = "c1d2e3f4a5b60718293a4b5c6d7e8f90",
                        modified = secsAgo(4),
                    ),
                    RemoteFile(
                        name = "旅行视频.mp4",
                        isDir = false,
                        size = 88_000_000L,
                        fsId = 9004L,
                        md5 = "d4e5f6a7b8c90d1e2f3a4b5c6d7e8f90",
                        modified = secsAgo(30),
                        thumbUrl = "https://example.com/thumbs/vid_102207.jpg",
                    ),
                    RemoteFile(
                        name = "发票.pdf",
                        isDir = false,
                        size = 233_000L,
                        fsId = 9005L,
                        md5 = "e5f6a7b8c9d0e1f2a3b4c5d6e7f80912",
                        modified = secsAgo(72),
                    ),
                    RemoteFile(
                        name = "歌曲.mp3",
                        isDir = false,
                        size = 6_400_000L,
                        fsId = 9006L,
                        md5 = "f6a7b8c9d0e1f2a3b4c5d6e7f8091a2b",
                        modified = secsAgo(200),
                    ),
                ),
            ),
            dedup = DedupUi(
                root = "/",
                loaded = true,
                view = 0,
                scannedDirs = 42,
                scannedFiles = 318,
                groups = dedupGroups,
                chosen = DedupModel.defaultSelection(dedupGroups),
            ),
        )
    }
}
