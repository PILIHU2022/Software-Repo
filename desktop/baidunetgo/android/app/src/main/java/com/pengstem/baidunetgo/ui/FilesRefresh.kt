package com.pengstem.baidunetgo.ui

/**
 * What the 文件 refresh button is showing, derived only from the real
 * [FilesUi] state:
 *
 *  - [Refreshing] while a user-requested refresh is in flight
 *    (`FilesUi.refreshing`, also what pull-to-refresh shows);
 *  - [Loading] while a folder is being read for the first time
 *    (`FilesUi.loading`), when a second read would be a duplicate;
 *  - [Idle] otherwise, when tapping refresh may start a request.
 */
internal enum class FilesRefreshState { Idle, Refreshing, Loading }

/**
 * The refresh control's state machine. Kept separate from the ViewModel so the
 * "one refresh at a time" rule can be checked without a network: the button is
 * enabled only in [FilesRefreshState.Idle], and [canStart] is the same guard
 * [AppViewModel.refreshFiles] applies before launching a request.
 */
internal object FilesRefresh {
    fun state(files: FilesUi): FilesRefreshState = when {
        files.refreshing -> FilesRefreshState.Refreshing
        files.loading -> FilesRefreshState.Loading
        else -> FilesRefreshState.Idle
    }

    /**
     * True when a refresh may start. A tap while a refresh is already running,
     * or while the folder is still loading, must not start another request.
     */
    fun canStart(files: FilesUi): Boolean = state(files) == FilesRefreshState.Idle
}
