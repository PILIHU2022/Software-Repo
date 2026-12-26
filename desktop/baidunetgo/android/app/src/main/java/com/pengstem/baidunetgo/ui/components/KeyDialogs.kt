@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.components

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.RecipientUi
import com.pengstem.baidunetgo.ui.SignerUi
import com.pengstem.baidunetgo.ui.icons.MageIcons

/*
 * Dialogs for the OpenPGP key feature: recipient (public key) management and the
 * signer (private key) import / generation. Both report errors inline next to
 * the offending field; success messages go through the ViewModel's snackbar.
 */

/**
 * Algorithm profiles offered when generating a key pair; the ids are what the
 * Go core's `POST /api/backup/keys/generate` expects in `algorithm`.
 */
private val SignerAlgorithms = listOf("pqc", "rsa3072", "ed25519")
private const val DEFAULT_SIGNER_ALGORITHM = "pqc"

/** Copies [text] and confirms with a toast (never the secret itself). */
private fun copyToClipboard(context: Context, label: String, text: String, toast: String) {
    val manager = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
    if (manager != null) {
        manager.setPrimaryClip(ClipData.newPlainText(label, text))
        Toast.makeText(context, toast, Toast.LENGTH_SHORT).show()
    }
}

/**
 * 收件人 management: the current public keys (userId + short fingerprint, the
 * full fingerprint copyable) with remove buttons, plus an paste field that
 * parses armored text through the ViewModel.
 */
@Composable
fun RecipientsDialog(
    recipients: List<RecipientUi>,
    onRemove: (RecipientUi) -> Unit,
    onAdd: (armoredText: String, onResult: (added: Int, error: String?) -> Unit) -> Unit,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    // Resource lookups happen in composition (lint: configuration-aware);
    // callbacks only use the captured strings.
    val copiedToast = stringResource(R.string.recipients_fingerprint_copied)
    var adding by rememberSaveable { mutableStateOf(false) }
    var text by rememberSaveable { mutableStateOf("") }
    var error by rememberSaveable { mutableStateOf<String?>(null) }
    var busy by rememberSaveable { mutableStateOf(false) }
    val readError = stringResource(R.string.keys_file_read_error)

    // A key file (.asc) picked with the system document picker lands in the
    // paste field, so the one validation path handles both ways in.
    val pickKeyFile = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri != null) {
            val content = readKeyFile(context, uri)
            if (content == null) {
                error = readError
            } else {
                text = content
                adding = true
            }
        }
    }

    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.recipients_title)) },
        text = {
            Column(
                modifier = Modifier
                    .heightIn(max = 420.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (!adding) {
                    if (recipients.isEmpty()) {
                        Text(
                            text = stringResource(R.string.recipients_empty_hint),
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    recipients.forEach { recipient ->
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = recipient.userId ?: recipient.keyId,
                                    style = MaterialTheme.typography.bodyMedium,
                                    maxLines = 2,
                                )
                                Text(
                                    text = AppFormat.shortFingerprint(recipient.fingerprint),
                                    style = MaterialTheme.typography.bodySmall,
                                    fontFamily = FontFamily.Monospace,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                            IconButton(onClick = {
                                copyToClipboard(
                                    context,
                                    "fingerprint",
                                    recipient.fingerprint,
                                    copiedToast,
                                )
                            }) {
                                Icon(
                                    painter = painterResource(MageIcons.Copy),
                                    contentDescription = stringResource(R.string.recipients_copy_fingerprint),
                                    modifier = Modifier.size(18.dp),
                                )
                            }
                            IconButton(onClick = { onRemove(recipient) }) {
                                Icon(
                                    painter = painterResource(MageIcons.Trash),
                                    contentDescription = stringResource(R.string.action_remove),
                                )
                            }
                        }
                    }
                } else {
                    Text(
                        text = stringResource(R.string.recipients_paste_hint),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    OutlinedTextField(
                        value = text,
                        onValueChange = {
                            text = it
                            error = null
                        },
                        enabled = !busy,
                        minLines = 4,
                        maxLines = 8,
                        label = { Text(stringResource(R.string.recipients_paste_label)) },
                        isError = error != null,
                        supportingText = error?.let { message -> { Text(message) } },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    if (busy) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            LoadingIndicator(modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(10.dp))
                            Text(
                                text = stringResource(R.string.recipients_parsing),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
            }
        },
        confirmButton = {
            if (!adding) {
                Row {
                    TextButton(onClick = { pickKeyFile.launch("*/*") }) {
                        Icon(
                            painter = painterResource(MageIcons.FolderOpen),
                            contentDescription = null,
                            modifier = Modifier.size(16.dp),
                        )
                        Spacer(Modifier.width(4.dp))
                        Text(stringResource(R.string.keys_pick_file))
                    }
                    TextButton(onClick = {
                        adding = true
                        error = null
                    }) {
                        Text(stringResource(R.string.recipients_add))
                    }
                }
            } else {
                TextButton(
                    enabled = text.isNotBlank() && !busy,
                    onClick = {
                        busy = true
                        onAdd(text) { added, message ->
                            busy = false
                            if (message != null) {
                                error = message
                            } else if (added > 0) {
                                text = ""
                                adding = false
                            }
                        }
                    },
                ) {
                    Text(stringResource(R.string.action_save))
                }
            }
        },
        dismissButton = {
            TextButton(onClick = {
                if (adding) {
                    adding = false
                    error = null
                } else {
                    onDismiss()
                }
            }) {
                Text(stringResource(R.string.action_cancel))
            }
        },
    )
}

/**
 * 签名密钥 management: the current signer (if any, removable), and two ways to
 * set one — paste an armored private key (passphrase verified at import) or
 * generate a fresh pair on a background dispatcher (PQC by default; RSA-3072 /
 * Ed25519 for gpg compatibility). Generation shows its public armor with a copy
 * button, ready to be imported elsewhere.
 */
@Composable
fun SignerDialog(
    signer: SignerUi?,
    onImport: (
        armoredText: String,
        passphrase: CharArray,
        onResult: (error: String?) -> Unit,
    ) -> Unit,
    onGenerate: (
        name: String,
        email: String,
        passphrase: CharArray,
        algorithm: String,
        onResult: (publicArmored: String?, error: String?) -> Unit,
    ) -> Unit,
    onRemove: () -> Unit,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    // Resource lookups happen in composition (lint: configuration-aware);
    // callbacks only use the captured strings.
    val publicCopiedToast = stringResource(R.string.signer_copied)
    val publicSavedToast = stringResource(R.string.signer_saved)
    val publicSaveFailed = stringResource(R.string.signer_save_failed)
    val keyReadError = stringResource(R.string.keys_file_read_error)
    var tab by rememberSaveable { mutableStateOf(0) }

    // Import tab state
    var armored by rememberSaveable { mutableStateOf("") }
    var importPassphrase by rememberSaveable { mutableStateOf("") }
    var importVisible by rememberSaveable { mutableStateOf(false) }
    var importError by rememberSaveable { mutableStateOf<String?>(null) }
    var importing by rememberSaveable { mutableStateOf(false) }

    // Generate tab state
    var name by rememberSaveable { mutableStateOf("") }
    var email by rememberSaveable { mutableStateOf("") }
    var generatePassphrase by rememberSaveable { mutableStateOf("") }
    var confirmPassphrase by rememberSaveable { mutableStateOf("") }
    var generateVisible by rememberSaveable { mutableStateOf(false) }
    var generateError by rememberSaveable { mutableStateOf<String?>(null) }
    var generating by rememberSaveable { mutableStateOf(false) }
    var algorithm by rememberSaveable { mutableStateOf(DEFAULT_SIGNER_ALGORITHM) }

    // Result view: the fresh public key, ready to copy
    var publicResult by rememberSaveable { mutableStateOf<String?>(null) }

    // The private key file lands in the paste field; the public key of a fresh
    // pair can be saved straight to a .asc to hand to another machine.
    val pickPrivateKey = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri != null) {
            val content = readKeyFile(context, uri)
            if (content == null) {
                importError = keyReadError
            } else {
                tab = 0
                armored = content
            }
        }
    }
    val savePublicKey = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/plain")) { uri ->
        if (uri != null && publicResult != null) {
            Toast.makeText(
                context,
                if (writeKeyFile(context, uri, publicResult ?: "")) publicSavedToast else publicSaveFailed,
                Toast.LENGTH_SHORT,
            ).show()
        }
    }

    val transformation = if (importVisible || generateVisible) {
        VisualTransformation.None
    } else {
        PasswordVisualTransformation()
    }
    val passphraseTooShort = generatePassphrase.isNotEmpty() && generatePassphrase.length < MIN_PASSPHRASE
    val passphraseMismatch = confirmPassphrase.isNotEmpty() && generatePassphrase != confirmPassphrase
    val generateValid = name.isNotBlank() &&
        email.isNotBlank() &&
        generatePassphrase.length >= MIN_PASSPHRASE &&
        generatePassphrase == confirmPassphrase
    // A restored value outside the known profiles falls back to the default
    // (pqc) instead of sending an unknown id to the Go core.
    val algorithmIndex = SignerAlgorithms.indexOf(algorithm).takeIf { it >= 0 } ?: 0
    val selectedAlgorithm = SignerAlgorithms[algorithmIndex]

    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = {
            Text(
                stringResource(
                    if (publicResult != null) R.string.signer_done_title else R.string.signer_title,
                ),
            )
        },
        text = {
            Column(
                modifier = Modifier
                    .heightIn(max = 460.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                when {
                    publicResult != null -> {
                        Text(
                            text = stringResource(R.string.signer_public_result),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        OutlinedTextField(
                            value = publicResult ?: "",
                            onValueChange = {},
                            readOnly = true,
                            minLines = 4,
                            maxLines = 8,
                            label = { Text(stringResource(R.string.signer_public_label)) },
                            modifier = Modifier.fillMaxWidth(),
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            FilledTonalButton(onClick = {
                                copyToClipboard(
                                    context,
                                    "public key",
                                    publicResult ?: "",
                                    publicCopiedToast,
                                )
                            }) {
                                Icon(
                                    painter = painterResource(MageIcons.Copy),
                                    contentDescription = null,
                                    modifier = Modifier.size(18.dp),
                                )
                                Spacer(Modifier.width(6.dp))
                                Text(stringResource(R.string.signer_copy))
                            }
                            OutlinedButton(onClick = { savePublicKey.launch("baidunetgo-public.asc") }) {
                                Icon(
                                    painter = painterResource(MageIcons.Save),
                                    contentDescription = null,
                                    modifier = Modifier.size(18.dp),
                                )
                                Spacer(Modifier.width(6.dp))
                                Text(stringResource(R.string.signer_export))
                            }
                        }
                    }

                    else -> {
                        if (signer != null) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = signer.userId
                                            ?: AppFormat.shortFingerprint(signer.fingerprint),
                                        style = MaterialTheme.typography.bodyMedium,
                                        maxLines = 2,
                                    )
                                    Text(
                                        text = AppFormat.shortFingerprint(signer.fingerprint),
                                        style = MaterialTheme.typography.bodySmall,
                                        fontFamily = FontFamily.Monospace,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                }
                                TextButton(
                                    enabled = !importing && !generating,
                                    onClick = {
                                        onRemove()
                                        onDismiss()
                                    },
                                ) {
                                    Text(
                                        text = stringResource(R.string.signer_remove),
                                        color = MaterialTheme.colorScheme.error,
                                    )
                                }
                            }
                            HorizontalDivider()
                        }
                        ExpressiveSegmentedRow(
                            options = listOf(
                                stringResource(R.string.signer_import),
                                stringResource(R.string.signer_generate),
                            ),
                            selectedIndex = tab,
                            onSelect = { index ->
                                tab = index
                                importError = null
                                generateError = null
                            },
                            enabled = !importing && !generating,
                        )
                        if (tab == 0) {
                            OutlinedButton(onClick = { pickPrivateKey.launch("*/*") }) {
                                Icon(
                                    painter = painterResource(MageIcons.FolderOpen),
                                    contentDescription = null,
                                    modifier = Modifier.size(16.dp),
                                )
                                Spacer(Modifier.width(6.dp))
                                Text(stringResource(R.string.keys_pick_file))
                            }
                            OutlinedTextField(
                                value = armored,
                                onValueChange = {
                                    armored = it
                                    importError = null
                                },
                                enabled = !importing,
                                minLines = 3,
                                maxLines = 6,
                                label = { Text(stringResource(R.string.signer_paste_label)) },
                                placeholder = { Text(stringResource(R.string.signer_paste_hint)) },
                                isError = importError != null,
                                supportingText = importError?.let { message -> { Text(message) } },
                                modifier = Modifier.fillMaxWidth(),
                            )
                            OutlinedTextField(
                                value = importPassphrase,
                                onValueChange = {
                                    importPassphrase = it
                                    importError = null
                                },
                                enabled = !importing,
                                singleLine = true,
                                label = { Text(stringResource(R.string.signer_passphrase_label)) },
                                visualTransformation = transformation,
                                trailingIcon = {
                                    IconButton(onClick = { importVisible = !importVisible }) {
                                        Icon(
                                            painter = painterResource(if (importVisible) {
                                                MageIcons.EyeOff
                                            } else {
                                                MageIcons.Eye
                                            }),
                                            contentDescription = stringResource(
                                                if (importVisible) R.string.passphrase_hide else R.string.passphrase_show,
                                            ),
                                        )
                                    }
                                },
                                modifier = Modifier.fillMaxWidth(),
                            )
                            if (importing) {
                                BusyRow()
                            }
                        } else {
                            OutlinedTextField(
                                value = name,
                                onValueChange = { name = it },
                                enabled = !generating,
                                singleLine = true,
                                label = { Text(stringResource(R.string.signer_name)) },
                                modifier = Modifier.fillMaxWidth(),
                            )
                            OutlinedTextField(
                                value = email,
                                onValueChange = { email = it },
                                enabled = !generating,
                                singleLine = true,
                                label = { Text(stringResource(R.string.signer_email)) },
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email),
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
                                onSelect = { index ->
                                    algorithm = SignerAlgorithms[index]
                                    generateError = null
                                },
                                enabled = !generating,
                            )
                            Text(
                                text = stringResource(
                                    if (selectedAlgorithm == "pqc") {
                                        R.string.signer_algorithm_pqc_desc
                                    } else {
                                        R.string.signer_algorithm_classic_desc
                                    },
                                ),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                            OutlinedTextField(
                                value = generatePassphrase,
                                onValueChange = { generatePassphrase = it },
                                enabled = !generating,
                                singleLine = true,
                                label = { Text(stringResource(R.string.signer_passphrase_label)) },
                                visualTransformation = transformation,
                                isError = passphraseTooShort,
                                supportingText = if (passphraseTooShort) {
                                    { Text(stringResource(R.string.passphrase_too_short)) }
                                } else {
                                    null
                                },
                                modifier = Modifier.fillMaxWidth(),
                            )
                            OutlinedTextField(
                                value = confirmPassphrase,
                                onValueChange = { confirmPassphrase = it },
                                enabled = !generating,
                                singleLine = true,
                                label = { Text(stringResource(R.string.passphrase_confirm)) },
                                visualTransformation = transformation,
                                isError = passphraseMismatch,
                                supportingText = if (passphraseMismatch) {
                                    { Text(stringResource(R.string.passphrase_mismatch)) }
                                } else {
                                    null
                                },
                                modifier = Modifier.fillMaxWidth(),
                            )
                            generateError?.let { message ->
                                Text(
                                    text = message,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.error,
                                )
                            }
                            if (generating) {
                                BusyRow(label = stringResource(R.string.signer_generating))
                            }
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

                tab == 0 -> TextButton(
                    enabled = armored.isNotBlank() && importPassphrase.isNotEmpty() && !importing,
                    onClick = {
                        importing = true
                        onImport(armored, importPassphrase.toCharArray()) { message ->
                            importing = false
                            if (message == null) {
                                importPassphrase = ""
                                onDismiss()
                            } else {
                                importError = message
                            }
                        }
                    },
                ) {
                    Text(
                        stringResource(
                            if (importing) R.string.signer_importing else R.string.signer_import,
                        ),
                    )
                }

                else -> TextButton(
                    enabled = generateValid && !generating,
                    onClick = {
                        generating = true
                        onGenerate(
                            name.trim(),
                            email.trim(),
                            generatePassphrase.toCharArray(),
                            selectedAlgorithm,
                        ) { public, message ->
                            generating = false
                            if (message == null && public != null) {
                                generatePassphrase = ""
                                confirmPassphrase = ""
                                publicResult = public
                            } else {
                                generateError = message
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
                enabled = !importing && !generating,
                onClick = onDismiss,
            ) {
                Text(stringResource(R.string.action_cancel))
            }
        },
    )
}

@Composable
private fun BusyRow(label: String = stringResource(R.string.recipients_parsing)) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        LoadingIndicator(modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(10.dp))
        Text(
            text = label,
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}


// The largest key file the pickers read: a key ring is a few kilobytes; a cap
// keeps a chosen huge file from being pulled into memory whole.
private const val MAX_KEY_FILE_BYTES = 4 shl 20

/** Reads a key file the document picker returned, UTF-8, or null when it is empty or unreadable. */
private fun readKeyFile(context: Context, uri: Uri): String? {
    return runCatching {
        context.contentResolver.openInputStream(uri)?.use { input ->
            val out = java.io.ByteArrayOutputStream()
            val buf = ByteArray(64 * 1024)
            var total = 0
            while (true) {
                val n = input.read(buf)
                if (n <= 0) break
                total += n
                if (total > MAX_KEY_FILE_BYTES) return@use null
                out.write(buf, 0, n)
            }
            String(out.toByteArray(), Charsets.UTF_8).trim().ifEmpty { null }
        }
    }.getOrNull()
}

/** Writes armored key text to the document the picker created; true when it landed. */
private fun writeKeyFile(context: Context, uri: Uri, text: String): Boolean {
    return runCatching {
        context.contentResolver.openOutputStream(uri)?.use { output ->
            output.write(text.toByteArray(Charsets.UTF_8))
            true
        } ?: false
    }.getOrDefault(false)
}
