package com.pengstem.baidunetgo.data

/**
 * Pure decision for reconciling the persisted `launcher_icon` setting with the
 * launcher alias PackageManager currently has enabled at boot.
 *
 * - [targetForPm]: alias to apply through [LauncherIcons.apply], or null to
 *   leave PackageManager untouched.
 * - [effectiveForUi]: icon shown in settings / boot screen when PM is left
 *   untouched (when [targetForPm] is non-null, the result of apply wins).
 * - [shouldPersist]: whether the reconciled settings should be saved back.
 */
data class BootIconPlan(
    val targetForPm: LauncherIcon?,
    val effectiveForUi: LauncherIcon,
    val shouldPersist: Boolean,
)

fun planBootLauncherIcon(
    readSucceeded: Boolean,
    hasExplicitKey: Boolean,
    explicitIcon: LauncherIcon?,
    currentAliasIcon: LauncherIcon?,
): BootIconPlan {
    val fallbackUi = currentAliasIcon ?: LauncherIcon.Classic
    if (!readSucceeded) {
        // The Go settings could not be read: the defaults in settings are not
        // authoritative and must never switch PackageManager off the alias
        // the user launched (or back to Classic).
        return BootIconPlan(
            targetForPm = null,
            effectiveForUi = fallbackUi,
            shouldPersist = false,
        )
    }
    if (hasExplicitKey && explicitIcon != null) {
        return BootIconPlan(
            targetForPm = explicitIcon,
            effectiveForUi = explicitIcon,
            shouldPersist = currentAliasIcon != explicitIcon,
        )
    }
    if (!hasExplicitKey) {
        // Legacy profile without launcher_icon: keep the alias the user is
        // running under and persist it so future launches treat it as explicit.
        return BootIconPlan(
            targetForPm = null,
            effectiveForUi = fallbackUi,
            shouldPersist = currentAliasIcon != null,
        )
    }
    // Explicit key, but an unknown/corrupt value: do not overwrite PM or write.
    return BootIconPlan(
        targetForPm = null,
        effectiveForUi = fallbackUi,
        shouldPersist = false,
    )
}
