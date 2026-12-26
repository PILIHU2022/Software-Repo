package com.pengstem.baidunetgo.ui.navigation

import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.ui.icons.MageIcons

/**
 * The destinations of the shell. The floating bottom bar shows only the
 * top-level ones ([inBottomBar]); the secondary features are reached through
 * 工具箱, whose page lists them as cards. They keep a destination of their own
 * — so they still get their top app bar title, their actions and their page
 * state — while the bar keeps 工具箱 lit for them ([bottomBarItem]).
 *
 * Navigation is plain Compose state (a `when` over this enum), so the app does
 * not need navigation-compose. Entries are ordered the way the bar lays the
 * top-level ones out, with the secondary features right after 工具箱 so opening
 * one of them plays the forward transition.
 */
enum class BaiduNetGoDestination(
    @StringRes val labelRes: Int,
    @DrawableRes val icon: Int,
    /** The toolbox card's one-line summary; only the secondary features have one. */
    @StringRes val descriptionRes: Int? = null,
) {
    /** Files: the netdisk browser; the destination the app opens on. */
    Files(R.string.nav_files, MageIcons.FolderOpen),

    /** Transfers: running and recent uploads/downloads. */
    Transfer(R.string.nav_transfer, MageIcons.Exchange),

    /**
     * Toolbox: the secondary features in one place, drawn as cards (or a list,
     * toggled from the top bar) and searchable, so the bar needs a single item
     * for them instead of one per feature.
     */
    Toolbox(R.string.nav_toolbox, MageIcons.LayoutGrid),

    /** Backup: folder and album backups, switched by the segment in the backup hub; opened from 工具箱. */
    Backup(R.string.nav_backup, MageIcons.BoxUpload, R.string.toolbox_backup_description),

    /** Dedup: find files that hold the same content and move spare copies away; opened from 工具箱. */
    Dedup(R.string.nav_dedup, MageIcons.Copy, R.string.toolbox_dedup_description),

    /** Shares: manage the share links created from the file browser; opened from 工具箱. */
    Shares(R.string.toolbox_shares_title, MageIcons.Share, R.string.toolbox_shares_description),

    /** Recycle: the recycle bin, with restore and empty; opened from 工具箱. */
    Recycle(R.string.toolbox_recycle_title, MageIcons.Trash, R.string.toolbox_recycle_description),

    /** Offline: cloud download tasks; opened from 工具箱. */
    Offline(R.string.toolbox_offline_title, MageIcons.Box, R.string.toolbox_offline_description),

    /** ShareOpen: open someone else's share link and save it; opened from 工具箱. */
    ShareOpen(R.string.toolbox_share_open_title, MageIcons.Link, R.string.toolbox_share_open_description),

    /** Settings: account, backup options, theme, about. */
    Settings(R.string.nav_settings, MageIcons.Settings),
    ;

    /**
     * The bottom-bar item this destination belongs to. Every secondary feature
     * is opened from 工具箱, so the bar highlights 工具箱 while one of them
     * shows; every other destination is its own item.
     */
    val bottomBarItem: BaiduNetGoDestination
        get() = when (this) {
            Backup, Dedup, Shares, Recycle, Offline, ShareOpen -> Toolbox
            else -> this
        }

    /** Whether this destination is a top-level item on the bottom bar. */
    val inBottomBar: Boolean
        get() = bottomBarItem == this

    /** Whether this destination is opened from 工具箱 and returns there on Back. */
    val opensFromToolbox: Boolean
        get() = !inBottomBar
}
