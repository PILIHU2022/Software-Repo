@file:OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.screens

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.goapi.BackupKey
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.AppUiState
import com.pengstem.baidunetgo.ui.AppViewModel
import com.pengstem.baidunetgo.ui.SignerUi
import com.pengstem.baidunetgo.ui.components.ConfirmDialog
import com.pengstem.baidunetgo.ui.components.ExpressiveDialog
import com.pengstem.baidunetgo.ui.components.ExpressiveSegmentedRow
import com.pengstem.baidunetgo.ui.components.MIN_PASSPHRASE
import com.pengstem.baidunetgo.ui.components.SegmentedActionRow
import com.pengstem.baidunetgo.ui.components.SegmentedGroup
import com.pengstem.baidunetgo.ui.components.TonalCard
import com.pengstem.baidunetgo.ui.icons.MageIcons

private val GpgAlgorithms = listOf("pqc", "rsa3072", "ed25519")
private const val DEFAULT_GPG_ALGORITHM = "pqc"

/**
 * Settings subpage for imported signing keys: the active signer, import /
 * generation, trust and local display-name management. The page is capped at
 * 960 dp and centred so it stays readable on tablets and desktop-width windows.
 */
@Composable
fun GpgKeysSettingsPage(
    state: AppUiState,
    vm: AppViewModel,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
) {
    BackHandler(onBack = onBack)
    var showImport by rememberSaveable { mutableStateOf(false) }
    var showGenerate by rememberSaveable { mutableStateOf(false) }
    var labelTargetFingerprint by rememberSaveable { mutableStateOf<String?>(null) }
    var untrustTargetFingerprint by rememberSaveable { mutableStateOf<String?>(null) }
    var deleteTargetFingerprint by rememberSaveable { mutableStateOf<String?>(null) }

    val keys = state.gpgKeys
    val signerFingerprint = state.signer?.fingerprint?.takeIf { it.isNotBlank() }
    val selected = keys.firstOrNull { it.selected }
        ?: signerFingerprint?.let { fingerprint ->
            keys.firstOrNull { it.fingerprint == fingerprint }
        }

    Box(
        modifier = modifier.fillMaxSize(),
        contentAlignment = Alignment.TopCenter,
    ) {
        Column(
            modifier = Modifier
                .widthIn(max = 960.dp)
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = onBack) {
                    Icon(
                        painter = painterResource(MageIcons.ArrowLeft),
                        contentDescription = stringResource(R.string.action_back),
                    )
                }
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = stringResource(R.string.gpg_keys_title),
                        style = MaterialTheme.typography.headlineSmall,
                    )
                    Text(
                        text = stringResource(R.string.gpg_keys_desc),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                if (state.gpgKeysLoading) {
                    LoadingIndicator(modifier = Modifier.size(24.dp))
                }
                IconButton(
                    onClick = vm::refreshGpgKeys,
                    enabled = !state.gpgKeysLoading,
                ) {
                    Icon(
                        painter = painterResource(MageIcons.Refresh),
                        contentDescription = stringResource(R.string.gpg_keys_refresh),
                    )
                }
            }

            CurrentSignerCard(
                selected = selected,
                signer = state.signer,
            )

            SegmentedGroup(title = stringResource(R.string.gpg_keys_actions)) {
                item(key = "import") {
                    SegmentedActionRow(
                        title = stringResource(R.string.gpg_keys_import),
                        description = stringResource(R.string.gpg_keys_import_desc),
                        leading = MageIcons.Key,
                        trailing = {
                            Icon(
                                painter = painterResource(MageIcons.ChevronRight),
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        },
                        onClick = { showImport = true },
                    )
                }
                item(key = "generate") {
                    SegmentedActionRow(
                        title = stringResource(R.string.gpg_keys_generate),
                        description = stringResource(R.string.gpg_keys_generate_desc),
                        leading = MageIcons.Plus,
                        trailing = {
                            Icon(
                                painter = painterResource(MageIcons.ChevronRight),
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        },
                        onClick = { showGenerate = true },
                    )
                }
            }

            Text(
                text = stringResource(R.string.gpg_keys_list_count, keys.size),
                style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.padding(start = 4.dp),
            )

            if (keys.isEmpty()) {
                TonalCard(modifier = Modifier.fillMaxWidth()) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(20.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Icon(
                            painter = painterResource(MageIcons.Key),
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.primary,
                            modifier = Modifier.size(32.dp),
                        )
                        Text(
                            text = stringResource(R.string.gpg_keys_empty),
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        OutlinedButton(onClick = { showImport = true }) {
                            Icon(
                                painter = painterResource(MageIcons.Key),
                                contentDescription = null,
                                modifier = Modifier.size(18.dp),
                            )
                            Spacer(Modifier.width(6.dp))
                            Text(stringResource(R.string.gpg_keys_import))
                        }
                    }
                }
            } else {
                keys.forEach { key ->
                    GpgKeyCard(
                        key = key,
                        isCurrent = key.selected ||
                            (signerFingerprint != null && key.fingerprint == signerFingerprint),
                        onSelect = { vm.selectGpgKey(key.fingerprint) },
                        onEditLabel = { labelTargetFingerprint = key.fingerprint },
                        onSetUntrusted = { untrustTargetFingerprint = key.fingerprint },
                        onRestoreTrust = { vm.setGpgKeyTrusted(key.fingerprint, true) },
                        onDelete = { deleteTargetFingerprint = key.fingerprint },
                    )
                }
            }
        }
    }

    if (showImport) {
        GpgImportDialog(
            onImport = { armored, passphrase, label, onResult ->
                vm.importGpgKey(armored, passphrase, label, onResult)
            },
            onDismiss = { showImport = false },
        )
    }

    if (showGenerate) {
        GpgGenerateDialog(
            onGenerate = { name, email, passphrase, algorithm, label, onResult ->
                vm.generateGpgKey(name, email, passphrase, algorithm, label, onResult)
            },
            onDismiss = { showGenerate = false },
        )
    }

    labelTargetFingerprint?.let { fingerprint ->
        keys.firstOrNull { it.fingerprint == fingerprint }?.let { key ->
            GpgLabelDialog(
                key = key,
                onSave = { label ->
                    vm.setGpgKeyLabel(key.fingerprint, label)
                    labelTargetFingerprint = null
                },
                onDismiss = { labelTargetFingerprint = null },
            )
        }
    }

    untrustTargetFingerprint?.let { fingerprint ->
        keys.firstOrNull { it.fingerprint == fingerprint }?.let { key ->
            ConfirmDialog(
                title = stringResource(R.string.gpg_keys_untrust_title),
                message = stringResource(R.string.gpg_keys_untrust_message, key.displayTitle),
                confirmLabel = stringResource(R.string.gpg_keys_untrust_confirm),
                destructive = true,
                onConfirm = { vm.setGpgKeyTrusted(key.fingerprint, false) },
                onDismiss = { untrustTargetFingerprint = null },
            )
        }
    }

    deleteTargetFingerprint?.let { fingerprint ->
        keys.firstOrNull { it.fingerprint == fingerprint }?.let { key ->
            ConfirmDialog(
                title = stringResource(R.string.gpg_keys_delete_title),
                message = stringResource(R.string.gpg_keys_delete_message, key.displayTitle),
                confirmLabel = stringResource(R.string.gpg_keys_delete_confirm),
                destructive = true,
                onConfirm = { vm.removeGpgKey(key.fingerprint) },
                onDismiss = { deleteTargetFingerprint = null },
            )
        }
    }
}

@Composable
private fun CurrentSignerCard(
    selected: BackupKey?,
    signer: SignerUi?,
) {
    val title = selected?.displayTitle ?: signer?.userId ?: signer?.let {
        AppFormat.shortFingerprint(it.fingerprint)
    }
    val fingerprint = selected?.fingerprint ?: signer?.fingerprint
    TonalCard(
        modifier = Modifier.fillMaxWidth(),
        containerColor = MaterialTheme.colorScheme.primaryContainer,
        contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(
                painter = painterResource(MageIcons.Key),
                contentDescription = null,
                modifier = Modifier.size(28.dp),
            )
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                Text(
                    text = stringResource(R.string.gpg_keys_current_title),
                    style = MaterialTheme.typography.labelLarge,
                )
                if (title.isNullOrBlank()) {
                    Text(
                        text = stringResource(R.string.gpg_keys_no_signer),
                        style = MaterialTheme.typography.bodyMedium,
                    )
                } else {
                    Text(
                        text = title,
                        style = MaterialTheme.typography.titleMedium,
                    )
                    fingerprint?.takeIf { it.isNotBlank() }?.let {
                        Text(
                            text = AppFormat.shortFingerprint(it),
                            style = MaterialTheme.typography.bodySmall,
                            fontFamily = FontFamily.Monospace,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun GpgKeyCard(
    key: BackupKey,
    isCurrent: Boolean,
    onSelect: () -> Unit,
    onEditLabel: () -> Unit,
    onSetUntrusted: () -> Unit,
    onRestoreTrust: () -> Unit,
    onDelete: () -> Unit,
) {
    val context = LocalContext.current
    val copiedToast = stringResource(R.string.gpg_keys_fingerprint_copied)
    val userId = key.userIdDisplay
    val customLabel = key.label.trim()
    TonalCard(modifier = Modifier.fillMaxWidth()) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Icon(
                    painter = painterResource(MageIcons.Key),
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.size(24.dp),
                )
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    Text(
                        text = key.displayTitle,
                        style = MaterialTheme.typography.titleMedium,
                    )
                    if (userId.isNotBlank() && (customLabel.isEmpty() || userId != customLabel)) {
                        Text(
                            text = if (customLabel.isEmpty()) {
                                userId
                            } else {
                                stringResource(R.string.gpg_keys_key_user, userId)
                            },
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }

            FlowRow(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                if (isCurrent) {
                    GpgStatusPill(
                        text = stringResource(R.string.gpg_keys_status_current),
                        containerColor = MaterialTheme.colorScheme.primary,
                        contentColor = MaterialTheme.colorScheme.onPrimary,
                    )
                }
                if (!key.trusted) {
                    GpgStatusPill(
                        text = stringResource(R.string.gpg_keys_status_untrusted),
                        containerColor = MaterialTheme.colorScheme.errorContainer,
                        contentColor = MaterialTheme.colorScheme.onErrorContainer,
                    )
                }
                if (!key.canSign) {
                    GpgStatusPill(
                        text = stringResource(R.string.gpg_keys_status_cannot_sign),
                        containerColor = MaterialTheme.colorScheme.surfaceContainerHighest,
                        contentColor = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }

            Text(
                text = stringResource(R.string.gpg_keys_fingerprint),
                style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = formatGpgFingerprint(key.fingerprint.ifBlank { key.id }),
                    style = MaterialTheme.typography.bodySmall,
                    fontFamily = FontFamily.Monospace,
                    modifier = Modifier.weight(1f),
                )
                val fullFingerprint = key.fingerprint.ifBlank { key.id }
                if (fullFingerprint.isNotBlank()) {
                    IconButton(
                        onClick = {
                            copyGpgText(
                                context = context,
                                label = "fingerprint",
                                text = fullFingerprint,
                                toast = copiedToast,
                            )
                        },
                    ) {
                        Icon(
                            painter = painterResource(MageIcons.Copy),
                            contentDescription = stringResource(R.string.gpg_keys_copy_fingerprint),
                            modifier = Modifier.size(18.dp),
                        )
                    }
                }
            }

            FlowRow(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                TextButton(
                    onClick = onSelect,
                    enabled = key.trusted && key.canSign && !isCurrent,
                ) {
                    Text(stringResource(R.string.gpg_keys_select))
                }
                TextButton(onClick = onEditLabel) {
                    Text(
                        stringResource(
                            if (customLabel.isEmpty()) {
                                R.string.gpg_keys_set_name
                            } else {
                                R.string.gpg_keys_rename
                            },
                        ),
                    )
                }
                TextButton(onClick = if (key.trusted) onSetUntrusted else onRestoreTrust) {
                    Text(
                        stringResource(
                            if (key.trusted) {
                                R.string.gpg_keys_untrust
                            } else {
                                R.string.gpg_keys_restore_trust
                            },
                        ),
                    )
                }
                TextButton(onClick = onDelete) {
                    Text(
                        text = stringResource(R.string.gpg_keys_delete),
                        color = MaterialTheme.colorScheme.error,
                    )
                }
            }
        }
    }
}

@Composable
private fun GpgStatusPill(
    text: String,
    containerColor: Color,
    contentColor: Color,
) {
    Surface(
        shape = CircleShape,
        color = containerColor,
        contentColor = contentColor,
    ) {
        Text(
            text = text,
            style = MaterialTheme.typography.labelMedium,
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
        )
    }
}

@Composable
private fun GpgLabelDialog(
    key: BackupKey,
    onSave: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    var value by rememberSaveable(key.fingerprint) { mutableStateOf(key.label) }
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.gpg_keys_label_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = stringResource(R.string.gpg_keys_label_desc),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                OutlinedTextField(
                    value = value,
                    onValueChange = { value = it },
                    singleLine = true,
                    label = { Text(stringResource(R.string.gpg_keys_label)) },
                    supportingText = {
                        Text(stringResource(R.string.gpg_keys_label_hint))
                    },
                    modifier = Modifier.fillMaxWidth(),
                )
                if (key.label.isNotBlank()) {
                    TextButton(onClick = { onSave("") }) {
                        Text(stringResource(R.string.gpg_keys_label_clear))
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = { onSave(value.trim()) }) {
                Text(stringResource(R.string.action_save))
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text(stringResource(R.string.action_cancel))
            }
        },
    )
}

@Composable
private fun GpgImportDialog(
    onImport: (
        armoredText: String,
        passphrase: String,
        label: String,
        onResult: (error: String?) -> Unit,
    ) -> Unit,
    onDismiss: () -> Unit,
) {
    var armored by rememberSaveable { mutableStateOf("") }
    var passphrase by rememberSaveable { mutableStateOf("") }
    var label by rememberSaveable { mutableStateOf("") }
    var visible by rememberSaveable { mutableStateOf(false) }
    var busy by rememberSaveable { mutableStateOf(false) }
    var error by rememberSaveable { mutableStateOf<String?>(null) }
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(
            dismissOnBackPress = !busy,
            dismissOnClickOutside = !busy,
        ),
        title = { Text(stringResource(R.string.gpg_keys_import_title)) },
        text = {
            Column(
                modifier = Modifier
                    .heightIn(max = 460.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(
                    text = stringResource(R.string.gpg_keys_import_dialog_desc),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                OutlinedTextField(
                    value = armored,
                    onValueChange = {
                        armored = it
                        error = null
                    },
                    enabled = !busy,
                    minLines = 4,
                    maxLines = 8,
                    label = { Text(stringResource(R.string.signer_paste_label)) },
                    placeholder = { Text(stringResource(R.string.signer_paste_hint)) },
                    isError = error != null,
                    supportingText = error?.let { message -> { Text(message) } },
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = passphrase,
                    onValueChange = {
                        passphrase = it
                        error = null
                    },
                    enabled = !busy,
                    singleLine = true,
                    label = { Text(stringResource(R.string.signer_passphrase_label)) },
                    visualTransformation = if (visible) {
                        VisualTransformation.None
                    } else {
                        PasswordVisualTransformation()
                    },
                    trailingIcon = {
                        IconButton(onClick = { visible = !visible }) {
                            Icon(
                                painter = painterResource(
                                    if (visible) MageIcons.EyeOff else MageIcons.Eye,
                                ),
                                contentDescription = stringResource(
                                    if (visible) R.string.passphrase_hide else R.string.passphrase_show,
                                ),
                            )
                        }
                    },
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = label,
                    onValueChange = { label = it },
                    enabled = !busy,
                    singleLine = true,
                    label = { Text(stringResource(R.string.gpg_keys_label)) },
                    supportingText = {
                        Text(stringResource(R.string.gpg_keys_label_hint))
                    },
                    modifier = Modifier.fillMaxWidth(),
                )
                if (busy) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        LoadingIndicator(modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(10.dp))
                        Text(
                            text = stringResource(R.string.signer_importing),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }
        },
        confirmButton = {
            TextButton(
                enabled = armored.isNotBlank() && !busy,
                onClick = {
                    busy = true
                    error = null
                    onImport(armored, passphrase, label) { message ->
                        busy = false
                        if (message == null) {
                            passphrase = ""
                            onDismiss()
                        } else {
                            error = message
                        }
                    }
                },
            ) {
                Text(
                    stringResource(
                        if (busy) R.string.signer_importing else R.string.signer_import,
                    ),
                )
            }
        },
        dismissButton = {
            TextButton(
                enabled = !busy,
                onClick = onDismiss,
            ) {
                Text(stringResource(R.string.action_cancel))
            }
        },
    )
}

@Composable
private fun GpgGenerateDialog(
    onGenerate: (
        name: String,
        email: String,
        passphrase: String,
        algorithm: String,
        label: String,
        onResult: (publicArmored: String?, error: String?) -> Unit,
    ) -> Unit,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    val copiedToast = stringResource(R.string.signer_copied)
    var name by rememberSaveable { mutableStateOf("") }
    var email by rememberSaveable { mutableStateOf("") }
    var passphrase by rememberSaveable { mutableStateOf("") }
    var confirmation by rememberSaveable { mutableStateOf("") }
    var label by rememberSaveable { mutableStateOf("") }
    var visible by rememberSaveable { mutableStateOf(false) }
    var algorithm by rememberSaveable { mutableStateOf(DEFAULT_GPG_ALGORITHM) }
    var generating by rememberSaveable { mutableStateOf(false) }
    var error by rememberSaveable { mutableStateOf<String?>(null) }
    var publicResult by rememberSaveable { mutableStateOf<String?>(null) }

    val transformation = if (visible) {
        VisualTransformation.None
    } else {
        PasswordVisualTransformation()
    }
    val tooShort = passphrase.isNotEmpty() && passphrase.length < MIN_PASSPHRASE
    val mismatch = confirmation.isNotEmpty() && passphrase != confirmation
    val valid = name.isNotBlank() &&
        email.isNotBlank() &&
        (passphrase.isEmpty() || passphrase.length >= MIN_PASSPHRASE) &&
        passphrase == confirmation
    val algorithmIndex = GpgAlgorithms.indexOf(algorithm).takeIf { it >= 0 } ?: 0

    ExpressiveDialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(
            dismissOnBackPress = !generating,
            dismissOnClickOutside = !generating,
        ),
        title = {
            Text(
                stringResource(
                    if (publicResult != null) {
                        R.string.signer_done_title
                    } else {
                        R.string.gpg_keys_generate_title
                    },
                ),
            )
        },
        text = {
            Column(
                modifier = Modifier
                    .heightIn(max = 480.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (publicResult != null) {
                    Text(
                        text = stringResource(R.string.signer_public_result),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    OutlinedTextField(
                        value = publicResult.orEmpty(),
                        onValueChange = {},
                        readOnly = true,
                        minLines = 4,
                        maxLines = 8,
                        label = { Text(stringResource(R.string.signer_public_label)) },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    OutlinedButton(
                        onClick = {
                            copyGpgText(
                                context = context,
                                label = "public key",
                                text = publicResult.orEmpty(),
                                toast = copiedToast,
                            )
                        },
                    ) {
                        Icon(
                            painter = painterResource(MageIcons.Copy),
                            contentDescription = null,
                            modifier = Modifier.size(18.dp),
                        )
                        Spacer(Modifier.width(6.dp))
                        Text(stringResource(R.string.signer_copy))
                    }
                } else {
                    Text(
                        text = stringResource(R.string.gpg_keys_generate_dialog_desc),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    OutlinedTextField(
                        value = name,
                        onValueChange = {
                            name = it
                            error = null
                        },
                        enabled = !generating,
                        singleLine = true,
                        label = { Text(stringResource(R.string.signer_name)) },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    OutlinedTextField(
                        value = email,
                        onValueChange = {
                            email = it
                            error = null
                        },
                        enabled = !generating,
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email),
                        label = { Text(stringResource(R.string.signer_email)) },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    OutlinedTextField(
                        value = label,
                        onValueChange = { label = it },
                        enabled = !generating,
                        singleLine = true,
                        label = { Text(stringResource(R.string.gpg_keys_label)) },
                        supportingText = {
                            Text(stringResource(R.string.gpg_keys_label_hint))
                        },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Text(
                        text = stringResource(R.string.signer_algorithm),
                        style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    ExpressiveSegmentedRow(
                        options = listOf(
                            stringResource(R.string.signer_algorithm_pqc),
                            stringResource(R.string.signer_algorithm_rsa3072),
                            stringResource(R.string.signer_algorithm_ed25519),
                        ),
                        selectedIndex = algorithmIndex,
                        onSelect = {
                            algorithm = GpgAlgorithms[it]
                            error = null
                        },
                        enabled = !generating,
                    )
                    OutlinedTextField(
                        value = passphrase,
                        onValueChange = {
                            passphrase = it
                            error = null
                        },
                        enabled = !generating,
                        singleLine = true,
                        label = { Text(stringResource(R.string.signer_passphrase_label)) },
                        visualTransformation = transformation,
                        isError = tooShort,
                        supportingText = if (tooShort) {
                            { Text(stringResource(R.string.passphrase_too_short)) }
                        } else {
                            null
                        },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    OutlinedTextField(
                        value = confirmation,
                        onValueChange = {
                            confirmation = it
                            error = null
                        },
                        enabled = !generating,
                        singleLine = true,
                        label = { Text(stringResource(R.string.passphrase_confirm)) },
                        visualTransformation = transformation,
                        isError = mismatch,
                        supportingText = if (mismatch) {
                            { Text(stringResource(R.string.passphrase_mismatch)) }
                        } else {
                            null
                        },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    error?.let { message ->
                        Text(
                            text = message,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.error,
                        )
                    }
                    if (generating) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            LoadingIndicator(modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(10.dp))
                            Text(
                                text = stringResource(R.string.signer_generating),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
            }
        },
        confirmButton = {
            when {
                publicResult != null -> TextButton(onClick = onDismiss) {
                    Text(stringResource(R.string.action_close))
                }

                else -> TextButton(
                    enabled = valid && !generating,
                    onClick = {
                        generating = true
                        error = null
                        onGenerate(
                            name.trim(),
                            email.trim(),
                            passphrase,
                            GpgAlgorithms[algorithmIndex],
                            label.trim(),
                        ) { publicArmored, message ->
                            generating = false
                            if (message == null && publicArmored != null) {
                                passphrase = ""
                                confirmation = ""
                                publicResult = publicArmored
                            } else {
                                error = message
                            }
                        }
                    },
                ) {
                    Text(stringResource(R.string.signer_generate))
                }
            }
        },
        dismissButton = {
            TextButton(
                enabled = !generating,
                onClick = onDismiss,
            ) {
                Text(stringResource(R.string.action_cancel))
            }
        },
    )
}

/** Groups a full fingerprint in four-hex chunks so it can be read out loud. */
internal fun formatGpgFingerprint(fingerprint: String): String =
    fingerprint.chunked(4).joinToString(" ")

private fun copyGpgText(context: Context, label: String, text: String, toast: String) {
    val manager = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
    if (manager == null) return
    manager.setPrimaryClip(ClipData.newPlainText(label, text))
    Toast.makeText(context, toast, Toast.LENGTH_SHORT).show()
}
