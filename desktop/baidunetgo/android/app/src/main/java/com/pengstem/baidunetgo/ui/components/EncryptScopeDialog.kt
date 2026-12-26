package com.pengstem.baidunetgo.ui.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Checkbox
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/**
 * One choosable encryption-scope entry: a SAF folder or a MediaStore album.
 * [id] is the stable key the ViewModel toggles (a tree URI or a bucket id as
 * text), [subtitle] an optional second line (an album's 项数 · 大小).
 */
data class EncryptScopeItem(
    val id: String,
    val label: String,
    val subtitle: String? = null,
)

/**
 * 加密范围 selector: a 全选 / 全不选 segmented control over a scrollable list of
 * checkboxes, one row per folder or album. The caller owns the selection (the
 * ViewModel persists it), so a toggle is reported immediately and there is no
 * separate save step — 完成 only closes the dialog.
 *
 * Styled like [RecipientsDialog]: [ExpressiveDialog], content capped at 420 dp
 * with its own scroll, so a long folder list stays inside the dialog.
 */
@Composable
fun EncryptScopeDialog(
    title: String,
    description: String?,
    items: List<EncryptScopeItem>,
    selectedIds: Set<String>,
    emptyText: String,
    allLabel: String,
    noneLabel: String,
    doneLabel: String,
    onToggle: (String) -> Unit,
    onSelectAll: () -> Unit,
    onSelectNone: () -> Unit,
    onDismiss: () -> Unit,
) {
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            Column(
                modifier = Modifier
                    .heightIn(max = 420.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (description != null) {
                    Text(
                        text = description,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                if (items.isEmpty()) {
                    Text(
                        text = emptyText,
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                } else {
                    val allSelected = items.all { it.id in selectedIds }
                    val noneSelected = items.none { it.id in selectedIds }
                    ExpressiveSegmentedRow(
                        options = listOf(allLabel, noneLabel),
                        selectedIndex = when {
                            allSelected -> 0
                            noneSelected -> 1
                            else -> -1
                        },
                        onSelect = { index ->
                            if (index == 0) onSelectAll() else onSelectNone()
                        },
                        modifier = Modifier.fillMaxWidth(),
                        // A dialog's container is also surfaceContainerHigh, so
                        // the segmented pill needs one step more contrast than
                        // the default to read as a control at all.
                        containerColor = MaterialTheme.colorScheme.surfaceContainerHighest,
                    )
                    items.forEach { item ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(MaterialTheme.shapes.medium)
                                .clickable { onToggle(item.id) }
                                .padding(vertical = 4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Checkbox(
                                checked = item.id in selectedIds,
                                onCheckedChange = { onToggle(item.id) },
                            )
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = item.label,
                                    style = MaterialTheme.typography.bodyMedium,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                if (item.subtitle != null) {
                                    Text(
                                        text = item.subtitle,
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) {
                Text(doneLabel)
            }
        },
    )
}
