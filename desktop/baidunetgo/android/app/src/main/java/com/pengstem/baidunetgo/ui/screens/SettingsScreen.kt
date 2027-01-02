@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.screens

import android.app.Activity
import android.content.Intent
import android.os.Environment
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.DrawableRes
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearWavyProgressIndicator
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.toShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import coil3.compose.AsyncImage
import com.pengstem.baidunetgo.BuildConfig
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.AppSettings
import com.pengstem.baidunetgo.data.ThemeMode
import com.pengstem.baidunetgo.data.isValidUpdateFeedUrl
import com.pengstem.baidunetgo.data.normalizeAccentColor
import com.pengstem.baidunetgo.ui.AppUiState
import com.pengstem.baidunetgo.ui.AppViewModel
import com.pengstem.baidunetgo.ui.NetworkUi
import com.pengstem.baidunetgo.ui.UpdateUiState
import com.pengstem.baidunetgo.ui.components.ConfirmDialog
import com.pengstem.baidunetgo.ui.components.ExpressiveDialog
import com.pengstem.baidunetgo.ui.components.ExpressiveSwitch
import com.pengstem.baidunetgo.ui.components.LabeledValue
import com.pengstem.baidunetgo.ui.components.LauncherIconDialog
import com.pengstem.baidunetgo.ui.components.SegmentedActionRow
import com.pengstem.baidunetgo.ui.components.SegmentedChoiceRow
import com.pengstem.baidunetgo.ui.components.SegmentedGroup
import com.pengstem.baidunetgo.ui.components.SegmentedSwitchRow
import com.pengstem.baidunetgo.ui.components.TonalCard
import com.pengstem.baidunetgo.ui.icons.MageIcons
import com.pengstem.baidunetgo.ui.redactNetdiskAddresses
import com.pengstem.baidunetgo.ui.theme.AccentPresets
import com.pengstem.baidunetgo.ui.theme.ExpressiveMotion
import com.pengstem.baidunetgo.ui.theme.accentHex
import com.pengstem.baidunetgo.ui.theme.accentOnColor
import com.pengstem.baidunetgo.ui.theme.softProgressIndicatorColor
import com.pengstem.baidunetgo.ui.theme.softProgressTrackColor
import java.io.File
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Which numeric row dialog is open; `""` means none. Safe for rememberSaveable. */
private const val NUMBER_NONE = ""
private const val NUMBER_THREADS = "threads"
private const val NUMBER_PARALLEL_DOWN = "parallel-down"
private const val NUMBER_UPLOAD = "upload"
private const val NUMBER_DOWN_LIMIT = "down-limit"
private const val NUMBER_UP_LIMIT = "up-limit"

/** The app-private download directory the Go core can always write (matches AppViewModel). */
private const val PRIVATE_DOWNLOAD_DIR = "downloads"

/** Bounds shared with AppViewModel's setters and the numeric dialog. */
private const val MAX_THREADS = 16
private const val MAX_PARALLEL_DOWN = 8
private const val MAX_LIMIT_MBPS = 102_400

/** A pasted number longer than this is refused before it can overflow an Int. */
private const val MAX_NUMBER_DIGITS = 12

/**
 * 设置: account card; transfer and download options (connections, concurrency,
 * location, speed limits); network / power switches; appearance (theme, accent
 * colour, launcher icon, notifications); update feed and checks; 关于 with the
 * community-patch declaration.
 *
 * Grouped like the Flutter settings page: each option is its own `surfaceBright`
 * tonal row in a KernelSU-style segmented group, with the group label in the
 * primary color above. Backup auto/interval/encrypt options live on the 备份
 * page next to the encryption scope they apply to.
 *
 * The encryption passphrase is no longer set here: it belongs to the 备份 page's
 * 加密 group, next to the 加密范围 choice it applies to.
 */
@Composable
fun SettingsScreen(
    state: AppUiState,
    vm: AppViewModel,
    modifier: Modifier = Modifier,
) {
    val settings = state.settings
    val context = LocalContext.current
    var showSignOutDialog by rememberSaveable { mutableStateOf(false) }
    var showLauncherIconDialog by rememberSaveable { mutableStateOf(false) }
    var showAccentDialog by rememberSaveable { mutableStateOf(false) }
    var showUpdateUrlDialog by rememberSaveable { mutableStateOf(false) }
    var showDownloadLocation by rememberSaveable { mutableStateOf(false) }
    var numberSetting by rememberSaveable { mutableStateOf(NUMBER_NONE) }
    var gpgKeysOpen by rememberSaveable { mutableStateOf(false) }
    val themeOptions = ThemeMode.entries.map { stringResource(themeLabel(it)) }

    if (gpgKeysOpen) {
        GpgKeysSettingsPage(
            state = state,
            vm = vm,
            onBack = { gpgKeysOpen = false },
            modifier = modifier,
        )
        return
    }

    // The same two directories AppViewModel's setters pick, shown as subtitles
    // in the 下载位置 sheet so the user can tell the choices apart.
    val privateDownloadDir = remember(context) {
        File(context.filesDir, PRIVATE_DOWNLOAD_DIR).absolutePath
    }
    val externalDownloadDir = remember(context) {
        (context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
            ?: File(context.filesDir, PRIVATE_DOWNLOAD_DIR)).absolutePath
    }

    // The system folder picker needs READ + WRITE + PERSISTABLE flags; the
    // ActivityResultContracts.OpenDocumentTree contract does not add them, so
    // launch the intent explicitly (the Flutter Android picker does the same)
    // and let setDownloadTree persist the grant and the display name.
    val downloadTreePicker = rememberLauncherForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) { result ->
        val tree = result.data?.data
        if (result.resultCode == Activity.RESULT_OK && tree != null) {
            vm.setDownloadTree(tree)
        }
    }
    val pickDownloadTree: () -> Unit = {
        runCatching {
            downloadTreePicker.launch(
                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                    addFlags(
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or
                            Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                            Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
                    )
                },
            )
        }
    }

    Column(
        modifier = modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                text = stringResource(R.string.settings_account),
                style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.padding(start = 4.dp),
            )
            TonalCard(
                modifier = Modifier.fillMaxWidth(),
                containerColor = MaterialTheme.colorScheme.primaryContainer,
                contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
            ) {
                AccountContent(
                    state = state,
                    onRefresh = vm::refreshAccount,
                    onSignOut = { showSignOutDialog = true },
                )
            }
        }

        AutoTuneCard(state = state, vm = vm)

        SegmentedGroup(title = stringResource(R.string.settings_group_gpg)) {
            item(key = "gpg-keys") {
                val keyCount = when {
                    state.gpgKeys.isNotEmpty() -> state.gpgKeys.size
                    state.signer != null -> 1
                    else -> 0
                }
                val signerFingerprint = state.signer?.fingerprint?.takeIf { it.isNotBlank() }
                val selectedKey = state.gpgKeys.firstOrNull { it.selected }
                    ?: signerFingerprint?.let { fingerprint ->
                        state.gpgKeys.firstOrNull { it.fingerprint == fingerprint }
                    }
                val currentName = selectedKey?.displayTitle
                    ?: state.signer?.userId
                    ?: state.signer?.fingerprint?.takeLast(8)
                val description = when {
                    keyCount == 0 -> stringResource(R.string.settings_gpg_desc_empty)
                    currentName.isNullOrBlank() ->
                        stringResource(R.string.settings_gpg_desc_no_signer, keyCount)
                    else -> stringResource(R.string.settings_gpg_desc, keyCount, currentName)
                }
                SegmentedActionRow(
                    title = stringResource(R.string.settings_gpg),
                    description = description,
                    leading = MageIcons.Key,
                    trailing = {
                        Icon(
                            painter = painterResource(MageIcons.ChevronRight),
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    },
                    onClick = {
                        gpgKeysOpen = true
                        vm.refreshGpgKeys()
                    },
                )
            }
        }

        SegmentedGroup(title = stringResource(R.string.settings_group_transfer)) {
            item(key = "threads") {
                SegmentedActionRow(
                    title = stringResource(R.string.settings_threads),
                    description = stringResource(R.string.settings_threads_desc),
                    leading = MageIcons.Exchange,
                    value = if (settings.threads > 0) {
                        settings.threads.toString()
                    } else {
                        stringResource(R.string.settings_default)
                    },
                    onClick = { numberSetting = NUMBER_THREADS },
                )
            }
            item(key = "parallel-down") {
                SegmentedActionRow(
                    title = stringResource(R.string.settings_parallel_down),
                    description = stringResource(R.string.settings_parallel_down_desc),
                    leading = MageIcons.Exchange,
                    value = if (settings.parallelDown > 0) {
                        settings.parallelDown.toString()
                    } else {
                        stringResource(R.string.settings_default)
                    },
                    onClick = { numberSetting = NUMBER_PARALLEL_DOWN },
                )
            }
            item(key = "concurrency") {
                SegmentedChoiceRow(
                    title = stringResource(R.string.settings_upload_concurrency),
                    description = stringResource(R.string.settings_upload_concurrency_desc),
                    leading = MageIcons.Key,
                    options = listOf("1", "2", "3", "4"),
                    selectedIndex = settings.concurrency - 1,
                    onSelect = { vm.setConcurrency(it + 1) },
                )
            }
            item(key = "upload") {
                SegmentedActionRow(
                    title = stringResource(R.string.settings_upload_conns),
                    description = stringResource(R.string.settings_upload_conns_desc),
                    leading = MageIcons.Upload,
                    value = if (settings.upload > 0) {
                        settings.upload.toString()
                    } else {
                        stringResource(R.string.settings_default)
                    },
                    onClick = { numberSetting = NUMBER_UPLOAD },
                )
            }
            item(key = "download-location") {
                SegmentedActionRow(
                    title = stringResource(R.string.settings_download_location),
                    description = downloadLocationDescription(settings, privateDownloadDir, externalDownloadDir),
                    leading = MageIcons.Folder,
                    value = downloadLocationValue(settings, privateDownloadDir, externalDownloadDir),
                    onClick = { showDownloadLocation = true },
                )
            }
            item(key = "down-limit") {
                SegmentedActionRow(
                    title = stringResource(R.string.settings_down_limit),
                    description = stringResource(R.string.settings_down_limit_desc),
                    leading = MageIcons.Clock,
                    value = rateValue(settings.downLimit),
                    onClick = { numberSetting = NUMBER_DOWN_LIMIT },
                )
            }
            item(key = "up-limit") {
                SegmentedActionRow(
                    title = stringResource(R.string.settings_up_limit),
                    description = stringResource(R.string.settings_up_limit_desc),
                    leading = MageIcons.Clock,
                    value = rateValue(settings.upLimit),
                    onClick = { numberSetting = NUMBER_UP_LIMIT },
                )
            }
        }

        SegmentedGroup(title = stringResource(R.string.settings_group_network)) {
            item(key = "current-network") {
                SegmentedActionRow(
                    title = stringResource(R.string.settings_current_network),
                    description = networkText(state.network),
                    leading = MageIcons.Wifi,
                )
            }
            item(key = "lowest-cellular") {
                SegmentedSwitchRow(
                    title = stringResource(R.string.settings_lowest_cellular),
                    description = stringResource(R.string.settings_lowest_cellular_desc),
                    leading = MageIcons.Video,
                    checked = settings.lowestOnCellular,
                    onCheckedChange = vm::setLowestOnCellular,
                )
            }
            item(key = "wifi") {
                SegmentedSwitchRow(
                    title = stringResource(R.string.settings_wifi_only),
                    description = stringResource(R.string.settings_wifi_only_desc),
                    leading = MageIcons.Wifi,
                    checked = settings.wifiOnly,
                    onCheckedChange = vm::setWifiOnly,
                )
            }
            item(key = "power-save") {
                SegmentedSwitchRow(
                    title = stringResource(R.string.settings_no_backup_power_save),
                    description = stringResource(R.string.settings_no_backup_power_save_desc),
                    leading = MageIcons.Clock,
                    checked = settings.noBackupOnPowerSave,
                    onCheckedChange = vm::setNoBackupOnPowerSave,
                )
            }
        }

        SegmentedGroup(title = stringResource(R.string.settings_group_appearance)) {
            item(key = "theme") {
                SegmentedChoiceRow(
                    title = stringResource(R.string.settings_theme),
                    leading = MageIcons.Edit,
                    options = themeOptions,
                    selectedIndex = ThemeMode.entries.indexOf(settings.theme).coerceAtLeast(0),
                    onSelect = { vm.setTheme(ThemeMode.entries[it]) },
                )
            }
            item(key = "accent") {
                val accent = normalizeAccentColor(settings.accentColor).orEmpty()
                SegmentedActionRow(
                    title = stringResource(R.string.settings_accent_color),
                    description = if (accent.isEmpty()) {
                        stringResource(R.string.settings_accent_color_desc_default)
                    } else {
                        stringResource(R.string.settings_accent_color_desc_custom, accent)
                    },
                    leading = MageIcons.Edit,
                    value = if (accent.isEmpty()) {
                        stringResource(R.string.settings_accent_default_value)
                    } else {
                        accent
                    },
                    onClick = { showAccentDialog = true },
                )
            }
            item(key = "launcher-icon") {
                SegmentedActionRow(
                    title = stringResource(R.string.settings_launcher_icon),
                    description = stringResource(R.string.settings_launcher_icon_desc),
                    leading = MageIcons.Image,
                    value = stringResource(settings.launcherIcon.labelRes),
                    onClick = { showLauncherIconDialog = true },
                )
            }
            item(key = "notifications") {
                SegmentedActionRow(
                    title = stringResource(R.string.settings_notifications),
                    description = stringResource(R.string.settings_notifications_desc),
                    leading = MageIcons.NotificationBell,
                    onClick = {
                        runCatching {
                            context.startActivity(
                                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                    .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                            )
                        }
                    },
                )
            }
        }

        SegmentedGroup(title = stringResource(R.string.settings_group_update)) {
            item(key = "current-version") {
                ListItem(
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    leadingContent = {
                        Icon(
                            painter = painterResource(MageIcons.InformationCircle),
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    },
                    headlineContent = { Text(stringResource(R.string.settings_current_version)) },
                    supportingContent = {
                        Text(stringResource(R.string.settings_current_version_desc))
                    },
                    trailingContent = { VersionTag() },
                )
            }
            item(key = "update-url") {
                val updateUrl = settings.updateUrl.trim()
                SegmentedActionRow(
                    title = stringResource(R.string.settings_update_url),
                    description = if (updateUrl.isBlank()) {
                        stringResource(R.string.settings_update_url_default)
                    } else {
                        updateUrl
                    },
                    leading = MageIcons.Link,
                    onClick = { showUpdateUrlDialog = true },
                )
            }
            item(key = "check-update") {
                // Manual update check; the outcome arrives as a dialog
                // (newer release) or a snackbar (已是最新 / failure).
                SegmentedActionRow(
                    title = stringResource(R.string.settings_check_update),
                    description = stringResource(R.string.settings_check_update_desc),
                    leading = MageIcons.Refresh,
                    onClick = { vm.checkForUpdates(manual = true) },
                    trailing = {
                        if (state.update is UpdateUiState.Checking) {
                            LoadingIndicator(
                                modifier = Modifier.size(22.dp),
                            )
                        }
                    },
                )
            }
            item(key = "auto-check-update") {
                SegmentedSwitchRow(
                    title = stringResource(R.string.settings_auto_check_update),
                    description = stringResource(R.string.settings_auto_check_update_desc),
                    leading = MageIcons.NotificationBell,
                    checked = settings.autoCheckUpdates,
                    onCheckedChange = vm::setAutoCheckUpdates,
                )
            }
        }

        SegmentedGroup(title = stringResource(R.string.settings_group_about)) {
            item(key = "about") {
                ListItem(
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    leadingContent = {
                        Icon(
                            painter = painterResource(MageIcons.InformationCircle),
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    },
                    headlineContent = { Text(stringResource(R.string.settings_about)) },
                    supportingContent = {
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(stringResource(R.string.settings_about_desc))
                            VersionTag(horizontalAlignment = Alignment.Start)
                        }
                    },
                )
            }
            item(key = "build-base") {
                ListItem(
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    leadingContent = {
                        Icon(
                            painter = painterResource(MageIcons.InformationCircle),
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    },
                    headlineContent = { Text(stringResource(R.string.settings_build_base)) },
                    supportingContent = {
                        Text(
                            stringResource(R.string.settings_build_base_desc, BuildConfig.VERSION_NAME),
                        )
                    },
                )
            }
            item(key = "patch-note") {
                Text(
                    text = stringResource(R.string.settings_patch_note),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 14.dp),
                )
            }
            item(key = "gpg-note") {
                Text(
                    text = stringResource(R.string.settings_gpg_note),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 14.dp),
                )
            }
            item(key = "github") {
                val url = stringResource(R.string.settings_github_url)
                ListItem(
                    modifier = Modifier.clickable {
                        runCatching {
                            context.startActivity(
                                Intent(Intent.ACTION_VIEW, url.toUri())
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                            )
                        }
                    },
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    leadingContent = {
                        Icon(
                            painter = painterResource(MageIcons.Link),
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    },
                    headlineContent = { Text(stringResource(R.string.settings_github)) },
                    supportingContent = {
                        Text(text = url, color = MaterialTheme.colorScheme.primary)
                    },
                )
            }
            item(key = "security-note") {
                Text(
                    text = stringResource(R.string.settings_security_note),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 14.dp),
                )
            }
        }
    }

    if (showDownloadLocation) {
        DownloadLocationSheet(
            settings = settings,
            privateDir = privateDownloadDir,
            externalDir = externalDownloadDir,
            onPrivate = {
                vm.setDownloadPrivate()
                showDownloadLocation = false
            },
            onExternal = {
                vm.setDownloadExternal()
                showDownloadLocation = false
            },
            onPickTree = {
                showDownloadLocation = false
                pickDownloadTree()
            },
            onClearTree = {
                vm.setDownloadPrivate()
                showDownloadLocation = false
            },
            onDismiss = { showDownloadLocation = false },
        )
    }

    if (numberSetting != NUMBER_NONE) {
        NumberSettingDialog(
            key = numberSetting,
            current = when (numberSetting) {
                NUMBER_THREADS -> settings.threads
                NUMBER_PARALLEL_DOWN -> settings.parallelDown
                NUMBER_UPLOAD -> settings.upload
                NUMBER_DOWN_LIMIT -> settings.downLimit
                else -> settings.upLimit
            },
            onConfirm = { value ->
                when (numberSetting) {
                    NUMBER_THREADS -> vm.setThreads(value)
                    NUMBER_PARALLEL_DOWN -> vm.setParallelDown(value)
                    NUMBER_UPLOAD -> vm.setUploadConns(value)
                    NUMBER_DOWN_LIMIT -> vm.setDownLimit(value)
                    else -> vm.setUpLimit(value)
                }
                numberSetting = NUMBER_NONE
            },
            onDismiss = { numberSetting = NUMBER_NONE },
        )
    }

    if (showAccentDialog) {
        AccentDialog(
            current = settings.accentColor,
            onSelect = { value ->
                vm.setAccentColor(value)
                showAccentDialog = false
            },
            onDismiss = { showAccentDialog = false },
        )
    }

    if (showUpdateUrlDialog) {
        UpdateUrlDialog(
            current = settings.updateUrl,
            onSave = { value ->
                vm.setUpdateUrl(value)
                showUpdateUrlDialog = false
            },
            onDismiss = { showUpdateUrlDialog = false },
        )
    }

    if (showLauncherIconDialog) {
        LauncherIconDialog(
            current = settings.launcherIcon,
            onSelect = vm::setLauncherIcon,
            onDismiss = { showLauncherIconDialog = false },
        )
    }
    if (showSignOutDialog) {
        ConfirmDialog(
            title = stringResource(R.string.settings_sign_out_title),
            message = stringResource(R.string.settings_sign_out_message),
            confirmLabel = stringResource(R.string.settings_sign_out),
            destructive = true,
            onConfirm = vm::signOut,
            onDismiss = { showSignOutDialog = false },
        )
    }
}

/** The 下载位置 row's short value: the selected directory's name or the SAF folder. */
@Composable
private fun downloadLocationValue(
    settings: AppSettings,
    privateDir: String,
    externalDir: String,
): String {
    if (settings.downloadTreeUri.isNotBlank()) {
        return if (settings.downloadTreeName.isBlank()) {
            stringResource(R.string.settings_download_tree_default_name)
        } else {
            settings.downloadTreeName
        }
    }
    val dir = settings.downloadDir.trim()
    return when {
        dir.isEmpty() || dir == privateDir -> stringResource(R.string.settings_download_location_private)
        dir == externalDir -> stringResource(R.string.settings_download_location_external)
        else -> dir
    }
}

/** The 下载位置 row's second line: the actual path, or what happens after a download. */
@Composable
private fun downloadLocationDescription(
    settings: AppSettings,
    privateDir: String,
    externalDir: String,
): String {
    if (settings.downloadTreeUri.isNotBlank()) {
        return stringResource(R.string.settings_download_location_tree_suffix)
    }
    val dir = settings.downloadDir.trim()
    return when {
        dir.isEmpty() -> stringResource(R.string.settings_download_location_default)
        dir == privateDir -> "${stringResource(R.string.settings_download_location_private)} · $dir"
        dir == externalDir -> "${stringResource(R.string.settings_download_location_external)} · $dir"
        else -> dir
    }
}

/** A speed-limit value: `N MB/s`, or 不限速 for 0. */
@Composable
private fun rateValue(value: Int): String =
    if (value > 0) {
        stringResource(R.string.settings_rate_value, value)
    } else {
        stringResource(R.string.settings_rate_unlimited)
    }

/**
 * The numeric editor for 下载连接数 / 同时下载数 / 上传连接数 / 限速. A text field
 * with digits only; blank or 0 resolves to "default" (or "unlimited" for the
 * two limits), any other value must be within `0..max`. The same bounds are
 * enforced again by AppViewModel's setters, so a stale caller cannot save an
 * out-of-range number.
 */
@Composable
private fun NumberSettingDialog(
    key: String,
    current: Int,
    onConfirm: (Int) -> Unit,
    onDismiss: () -> Unit,
) {
    val title: String
    val description: String
    val max: Int
    val limit: Boolean
    when (key) {
        NUMBER_THREADS -> {
            title = stringResource(R.string.settings_threads)
            description = stringResource(R.string.settings_threads_desc)
            max = MAX_THREADS
            limit = false
        }
        NUMBER_PARALLEL_DOWN -> {
            title = stringResource(R.string.settings_parallel_down)
            description = stringResource(R.string.settings_parallel_down_desc)
            max = MAX_PARALLEL_DOWN
            limit = false
        }
        NUMBER_UPLOAD -> {
            title = stringResource(R.string.settings_upload_conns)
            description = stringResource(R.string.settings_upload_conns_desc)
            max = MAX_THREADS
            limit = false
        }
        NUMBER_DOWN_LIMIT -> {
            title = stringResource(R.string.settings_down_limit)
            description = stringResource(R.string.settings_down_limit_desc)
            max = MAX_LIMIT_MBPS
            limit = true
        }
        else -> {
            title = stringResource(R.string.settings_up_limit)
            description = stringResource(R.string.settings_up_limit_desc)
            max = MAX_LIMIT_MBPS
            limit = true
        }
    }
    // Empty string starts blank for "default"/"unlimited"; an existing value is
    // shown so the user can keep or change it.
    var text by rememberSaveable(key, current) {
        mutableStateOf(if (current > 0) current.toString() else "")
    }
    val trimmed = text.trim()
    val parsed = trimmed.toIntOrNull()
    val valid = trimmed.isEmpty() || (parsed != null && parsed in 0..max)
    val hint = stringResource(
        if (limit) R.string.settings_number_hint_limit else R.string.settings_number_hint_default,
        max,
    )
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = text,
                    onValueChange = { next ->
                        // Digits only; blank stays valid. The length cap keeps a
                        // pasted number from overflowing Int before validation.
                        if (next.length <= MAX_NUMBER_DIGITS && next.all { it.isDigit() }) {
                            text = next
                        }
                    },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                    label = { Text(stringResource(R.string.settings_number_label)) },
                    isError = !valid,
                    supportingText = {
                        Text(
                            if (valid) {
                                hint
                            } else {
                                stringResource(R.string.settings_number_invalid, max)
                            },
                        )
                    },
                    modifier = Modifier.fillMaxWidth(),
                )
                Text(
                    text = description,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        },
        confirmButton = {
            TextButton(
                enabled = valid,
                onClick = { onConfirm(if (trimmed.isEmpty()) 0 else parsed ?: 0) },
            ) {
                Text(stringResource(R.string.action_save))
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) }
        },
    )
}

/** 强调色 picker: the five presets as colour swatches, plus 跟随默认 to clear it. */
@Composable
private fun AccentDialog(
    current: String,
    onSelect: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val normalized = normalizeAccentColor(current).orEmpty()
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.settings_accent_color_dialog_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(
                    text = stringResource(R.string.settings_accent_color_dialog_desc),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    AccentPresets.forEachIndexed { index, color ->
                        val hex = accentHex(color)
                        val selected = normalized.equals(hex, ignoreCase = true)
                        Column(
                            modifier = Modifier
                                .clip(RoundedCornerShape(16.dp))
                                .clickable { onSelect(hex) }
                                .padding(horizontal = 4.dp, vertical = 6.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(44.dp)
                                    .clip(CircleShape)
                                    .background(
                                        if (selected) {
                                            MaterialTheme.colorScheme.primaryContainer
                                        } else {
                                            MaterialTheme.colorScheme.surfaceContainerHigh
                                        },
                                    )
                                    .border(
                                        width = if (selected) 2.dp else 1.dp,
                                        color = if (selected) {
                                            MaterialTheme.colorScheme.primary
                                        } else {
                                            MaterialTheme.colorScheme.outlineVariant
                                        },
                                        shape = CircleShape,
                                    ),
                                contentAlignment = Alignment.Center,
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(32.dp)
                                        .clip(CircleShape)
                                        .background(color),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    if (selected) {
                                        Icon(
                                            painter = painterResource(MageIcons.Check),
                                            contentDescription = null,
                                            tint = accentOnColor(color),
                                            modifier = Modifier.size(18.dp),
                                        )
                                    }
                                }
                            }
                            Text(
                                text = stringResource(accentLabel(index)),
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
                TextButton(
                    onClick = { onSelect("") },
                    enabled = normalized.isNotEmpty(),
                ) {
                    Text(stringResource(R.string.settings_accent_color_follow_default))
                }
            }
        },
        // The swatches above are the choices; 取消 only backs out.
        confirmButton = {},
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) }
        },
    )
}

private fun accentLabel(index: Int): Int = when (index) {
    0 -> R.string.settings_accent_blue
    1 -> R.string.settings_accent_purple
    2 -> R.string.settings_accent_teal
    3 -> R.string.settings_accent_orange
    else -> R.string.settings_accent_pink
}

/**
 * 更新地址 editor: blank (internal feed) or an absolute http(s) URL. The
 * text is validated first so a malformed address never becomes the feed; the
 * ViewModel builds the actual check URL with the same rule.
 */
@Composable
private fun UpdateUrlDialog(
    current: String,
    onSave: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    var value by rememberSaveable { mutableStateOf(current) }
    val trimmed = value.trim()
    val valid = isValidUpdateFeedUrl(trimmed)
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.settings_update_url)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = value,
                    onValueChange = { value = it },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                    label = { Text(stringResource(R.string.settings_update_url)) },
                    placeholder = { Text(stringResource(R.string.settings_update_url_placeholder)) },
                    isError = !valid,
                    supportingText = {
                        Text(
                            if (valid) {
                                stringResource(R.string.settings_update_url_hint)
                            } else {
                                stringResource(R.string.settings_update_url_invalid)
                            },
                        )
                    },
                    modifier = Modifier.fillMaxWidth(),
                )
                Text(
                    text = stringResource(R.string.settings_update_url_dialog_desc),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        },
        confirmButton = {
            TextButton(
                enabled = valid,
                onClick = { onSave(trimmed) },
            ) {
                Text(stringResource(R.string.action_save))
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) }
        },
    )
}

/**
 * 下载位置 sheet on Android: app-private directory, app-external directory, or
 * a system folder (SAF tree). Go always writes an ordinary directory; when a
 * system folder is chosen the app-private one stays the staging directory and
 * finished downloads are copied into the tree, mirroring the Flutter client.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun DownloadLocationSheet(
    settings: AppSettings,
    privateDir: String,
    externalDir: String,
    onPrivate: () -> Unit,
    onExternal: () -> Unit,
    onPickTree: () -> Unit,
    onClearTree: () -> Unit,
    onDismiss: () -> Unit,
) {
    val treeSelected = settings.downloadTreeUri.isNotBlank()
    val currentDir = settings.downloadDir.trim()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        dragHandle = { BottomSheetDefaults.DragHandle() },
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = stringResource(R.string.settings_download_location_pick_title),
                style = MaterialTheme.typography.titleLarge,
                modifier = Modifier.padding(start = 4.dp, bottom = 8.dp),
            )
            DownloadLocationOption(
                icon = MageIcons.Lock,
                title = stringResource(R.string.settings_download_location_private),
                subtitle = privateDir,
                selected = !treeSelected && (currentDir.isEmpty() || currentDir == privateDir),
                onClick = onPrivate,
            )
            DownloadLocationOption(
                icon = MageIcons.Folder,
                title = stringResource(R.string.settings_download_location_external),
                subtitle = "$externalDir\n${stringResource(R.string.settings_download_location_external_desc)}",
                selected = !treeSelected && currentDir == externalDir,
                onClick = onExternal,
            )
            DownloadLocationOption(
                icon = MageIcons.FolderOpen,
                title = stringResource(R.string.settings_download_location_tree),
                subtitle = if (treeSelected) {
                    val treeName = settings.downloadTreeName
                    val shownName = if (treeName.isBlank()) {
                        stringResource(R.string.settings_download_tree_default_name)
                    } else {
                        treeName
                    }
                    stringResource(R.string.settings_download_location_tree_current, shownName)
                } else {
                    stringResource(R.string.settings_download_location_tree_desc)
                },
                selected = treeSelected,
                onClick = onPickTree,
            )
            if (treeSelected) {
                DownloadLocationOption(
                    icon = MageIcons.Multiply,
                    title = stringResource(R.string.settings_download_location_tree_stop),
                    subtitle = stringResource(R.string.settings_download_location_tree_stop_desc),
                    selected = false,
                    onClick = onClearTree,
                )
            }
        }
    }
}

/** One tappable row of the 下载位置 sheet, with a check mark on the current choice. */
@Composable
private fun DownloadLocationOption(
    @DrawableRes icon: Int,
    title: String,
    subtitle: String?,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val trailing: (@Composable () -> Unit)? = if (selected) {
        {
            Icon(
                painter = painterResource(MageIcons.CheckCircle),
                contentDescription = stringResource(R.string.settings_download_location_selected),
                tint = MaterialTheme.colorScheme.primary,
            )
        }
    } else {
        null
    }
    ListItem(
        modifier = Modifier.clickable(onClick = onClick),
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
        leadingContent = {
            Icon(
                painter = painterResource(icon),
                contentDescription = null,
                tint = if (selected) {
                    MaterialTheme.colorScheme.primary
                } else {
                    MaterialTheme.colorScheme.onSurfaceVariant
                },
            )
        },
        headlineContent = { Text(title) },
        supportingContent = subtitle?.let { text ->
            {
                Text(
                    text = text,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        },
        trailingContent = trailing,
    )
}

/**
 * 自动优化传输 card: the switch, the fastest measured host and when it was
 * measured, the transfer plan in force, a running/error line and 重新测速.
 *
 * The manual connection rows below stay authoritative while the switch is off;
 * a measurement still supplies the download host order, block size and
 * read-ahead, exactly as Go's transfer plan applies them.
 */
@Composable
private fun AutoTuneCard(state: AppUiState, vm: AppViewModel) {
    val tune = state.tune
    val signedIn = state.hasSession
    val autoOn = state.settings.autoTune ?: tune?.auto ?: false
    val running = tune?.running == true
    val stage = tune?.stage?.takeIf { it.isNotBlank() }
    val error = tuneErrorForDisplay(tune?.error)
    val onSurfaceVariant = MaterialTheme.colorScheme.onSurfaceVariant

    val summary = when {
        running -> stringResource(
            R.string.settings_tune_running,
            stage ?: stringResource(R.string.settings_tune_stage_prepare),
        )
        !signedIn -> stringResource(R.string.settings_tune_login_hint)
        error != null -> stringResource(R.string.settings_tune_failed, error)
        tune != null && tune.measured -> {
            val speed = com.pengstem.baidunetgo.ui.AppFormat.speed(tune.speed.toLong())
            val at = tuneTime(tune.record?.result?.at.orEmpty())
            val host = tune.bestHost
            if (host.isBlank()) {
                stringResource(R.string.settings_tune_result_nohost, speed, at)
            } else {
                stringResource(R.string.settings_tune_result, host, speed, at)
            }
        }
        else -> stringResource(R.string.settings_tune_not_measured)
    }

    val config = tune?.config
    val configText = if (config != null && config.threads > 0) {
        stringResource(
            R.string.settings_tune_config,
            config.threads,
            config.parallel,
            config.upload,
            com.pengstem.baidunetgo.ui.AppFormat.bytes(config.block),
            config.ahead,
        )
    } else {
        null
    }
    val configMode = when {
        tune == null -> null
        autoOn -> stringResource(R.string.settings_tune_config_auto)
        else -> stringResource(R.string.settings_tune_config_manual)
    }

    TonalCard(modifier = Modifier.fillMaxWidth()) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = stringResource(R.string.settings_auto_tune),
                        style = MaterialTheme.typography.titleMedium,
                    )
                    Text(
                        text = stringResource(R.string.settings_auto_tune_desc),
                        style = MaterialTheme.typography.bodySmall,
                        color = onSurfaceVariant,
                    )
                }
                Spacer(Modifier.width(12.dp))
                ExpressiveSwitch(checked = autoOn, onCheckedChange = vm::setAutoTune)
            }
            if (running) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    LoadingIndicator(modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(text = summary, style = MaterialTheme.typography.bodyMedium)
                }
            } else {
                Text(
                    text = summary,
                    style = MaterialTheme.typography.bodyMedium,
                    color = if (error != null && signedIn) {
                        MaterialTheme.colorScheme.error
                    } else {
                        MaterialTheme.colorScheme.onSurface
                    },
                )
            }
            if (configText != null) {
                Text(text = configText, style = MaterialTheme.typography.bodySmall, color = onSurfaceVariant)
            }
            if (configMode != null) {
                Text(text = configMode, style = MaterialTheme.typography.bodySmall, color = onSurfaceVariant)
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Spacer(Modifier.weight(1f))
                OutlinedButton(
                    onClick = vm::retestTune,
                    enabled = signedIn && !running,
                ) {
                    if (running) {
                        LoadingIndicator(modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(8.dp))
                    }
                    Text(
                        stringResource(
                            when {
                                running -> R.string.settings_tune_running_button
                                tune?.measured == true -> R.string.settings_tune_retest
                                else -> R.string.settings_tune_start
                            },
                        ),
                    )
                }
            }
        }
    }
}

private val tuneTimeFormat: DateTimeFormatter =
    DateTimeFormatter.ofPattern("MM-dd HH:mm", Locale.ROOT)

/** Formats Go's RFC 3339 measurement time as local "MM-dd HH:mm", or "—". */
private fun tuneTime(at: String): String {
    if (at.isBlank()) return "—"
    return runCatching {
        OffsetDateTime.parse(at).atZoneSameInstant(ZoneId.systemDefault()).format(tuneTimeFormat)
    }.getOrDefault(at)
}

/**
 * The 自动优化 card's error line: Go's probe error can carry the signed
 * download address it failed on, so it is redacted before display like the
 * player and preview errors are. Blank (or absent) errors show no line.
 */
internal fun tuneErrorForDisplay(error: String?): String? =
    error?.takeIf { it.isNotBlank() }?.let { redactNetdiskAddresses(it) }

/**
 * 「当前网络」这一行的文案，对齐 Flutter 的 `_networkText`：无网络 / Wi-Fi /
 * 移动流量 / 其他网络，连着时再写清省电模式开没开。
 */
internal fun networkText(network: NetworkUi): String {
    if (!network.connected) return "无网络"
    val base = when {
        network.wifi -> "Wi-Fi"
        network.metered -> "移动流量"
        else -> "其他网络"
    }
    return "$base · 省电模式${if (network.powerSave) "开启" else "关闭"}"
}

@Composable
private fun AccountContent(
    state: AppUiState,
    onRefresh: () -> Unit,
    onSignOut: () -> Unit,
) {
    val account = state.account
    val name = account?.name?.takeIf { it.isNotBlank() } ?: stringResource(R.string.status_unknown)
    Column(
        modifier = Modifier.padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            val avatarUrl = account?.avatarUrl.orEmpty()
            // Material 3 Expressive shape tokens: the profile photo is cropped
            // to a cookie and the placeholder shares the same silhouette.
            val avatarShape = MaterialShapes.Cookie4Sided.toShape()
            if (avatarUrl.isNotBlank()) {
                // The netdisk's profile photo, round, cropped to the square.
                AsyncImage(
                    model = avatarUrl,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier
                        .size(52.dp)
                        .clip(avatarShape),
                )
            } else {
                // No photo (yet): a translucent circle with an outline person,
                // so the placeholder reads on the tinted card.
                Surface(
                    shape = avatarShape,
                    color = MaterialTheme.colorScheme.onPrimaryContainer.copy(alpha = 0.16f),
                    modifier = Modifier.size(52.dp),
                ) {
                    Icon(
                        painter = painterResource(MageIcons.UserCircle),
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onPrimaryContainer,
                        modifier = Modifier.padding(8.dp),
                    )
                }
            }
            Spacer(Modifier.width(14.dp))
            Column(modifier = Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        text = name,
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.SemiBold,
                        color = MaterialTheme.colorScheme.onPrimaryContainer,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    if (!account?.vipLabel.isNullOrEmpty()) {
                        Spacer(Modifier.width(8.dp))
                        VipBadge(account.vipType, account.vipLabel)
                    }
                }
                Text(
                    text = stringResource(
                        if (account?.isMember == true) R.string.settings_member_vip
                        else R.string.settings_member_normal,
                    ),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onPrimaryContainer,
                )
            }
            if (state.accountLoading) {
                LoadingIndicator(modifier = Modifier.size(22.dp))
            } else {
                IconButton(onClick = onRefresh) {
                    Icon(
                        painter = painterResource(MageIcons.Refresh),
                        contentDescription = stringResource(R.string.settings_refresh_account),
                        tint = MaterialTheme.colorScheme.onPrimaryContainer,
                    )
                }
            }
        }
        if (account != null && account.total > 0) {
            val quotaProgress by animateFloatAsState(
                targetValue = (account.used.toFloat() / account.total).coerceIn(0f, 1f),
                animationSpec = ExpressiveMotion.defaultEffects(),
                label = "quotaProgress",
            )
            LinearWavyProgressIndicator(
                progress = { quotaProgress },
                modifier = Modifier.fillMaxWidth(),
                color = softProgressIndicatorColor(),
                trackColor = softProgressTrackColor(),
            )
            LabeledValue(
                label = stringResource(R.string.settings_quota),
                value = stringResource(
                    R.string.settings_quota_used,
                    com.pengstem.baidunetgo.ui.AppFormat.bytes(account.used),
                    com.pengstem.baidunetgo.ui.AppFormat.bytes(account.total),
                ),
                valueColor = MaterialTheme.colorScheme.onPrimaryContainer,
            )
        }
        OutlinedButton(
            onClick = onSignOut,
            colors = ButtonDefaults.outlinedButtonColors(
                contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
            ),
        ) {
            Icon(
                painter = painterResource(MageIcons.Logout),
                contentDescription = null,
                modifier = Modifier.size(18.dp),
            )
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.settings_sign_out))
        }
    }
}

/**
 * The membership badge beside the account name: a gold pill for SVIP, a tonal
 * one for VIP, nothing for a normal account.
 */
@Composable
private fun VipBadge(vipType: Int, label: String) {
    val gold = Color(0xFFF5C542)
    Surface(
        shape = RoundedCornerShape(999.dp),
        color = if (vipType == 2) gold else MaterialTheme.colorScheme.primaryContainer,
        contentColor = if (vipType == 2) Color(0xFF4A3200) else MaterialTheme.colorScheme.onPrimaryContainer,
        modifier = Modifier.padding(vertical = 1.dp),
    ) {
        Text(
            text = label,
            style = MaterialTheme.typography.labelSmall,
            fontWeight = FontWeight.SemiBold,
            modifier = Modifier.padding(horizontal = 7.dp, vertical = 2.dp),
        )
    }
}

/**
 * The version readout for the About group: the name and the build number on
 * separate lines, so a long dot-separated version is not broken mid-number by
 * the narrow trailing slot. The About row shows it below its description
 * ([horizontalAlignment] = Start); other rows keep it in the trailing slot.
 */
@Composable
private fun VersionTag(horizontalAlignment: Alignment.Horizontal = Alignment.End) {
    Column(horizontalAlignment = horizontalAlignment) {
        Text(
            text = stringResource(R.string.settings_version, BuildConfig.VERSION_NAME),
            style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1,
            softWrap = false,
        )
        Text(
            text = stringResource(R.string.settings_build_number, BuildConfig.VERSION_CODE),
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1,
            softWrap = false,
        )
    }
}

private fun themeLabel(mode: ThemeMode): Int = when (mode) {
    ThemeMode.System -> R.string.settings_theme_system
    ThemeMode.Light -> R.string.settings_theme_light
    ThemeMode.Dark -> R.string.settings_theme_dark
}
