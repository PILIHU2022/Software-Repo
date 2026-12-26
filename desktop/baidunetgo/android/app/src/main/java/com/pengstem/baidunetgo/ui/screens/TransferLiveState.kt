package com.pengstem.baidunetgo.ui.screens

import com.pengstem.baidunetgo.goapi.BackupStatus
import com.pengstem.baidunetgo.goapi.BngApi
import com.pengstem.baidunetgo.goapi.TransferState
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope

/** How often the 传输 page refreshes its live queue and backup status. */
internal const val TRANSFER_POLL_INTERVAL_MS: Long = 1_000L

/**
 * The last good answers of `GET /api/transfers` and `GET /api/backup`.
 *
 * A failed request keeps the previous value and only records its error, so a
 * short hiccup in the in-process core never blanks the page. [loaded] turns
 * true after the first successful answer from either endpoint.
 */
internal data class TransferLiveSnapshot(
    val transfers: TransferState = TransferState(),
    val backup: BackupStatus = BackupStatus(),
    val loaded: Boolean = false,
    val transfersError: String? = null,
    val backupError: String? = null,
)

/**
 * Fetches both endpoints concurrently and merges the answers into [current].
 *
 * Cancellation (leaving the page) is rethrown; only request failures are kept
 * as errors, so the poll loop can simply stop when its scope is cancelled.
 */
internal suspend fun fetchTransferLive(
    api: BngApi,
    current: TransferLiveSnapshot,
): TransferLiveSnapshot = coroutineScope {
    val transfers = async { fetchResult { api.transfers() } }
    val backup = async { fetchResult { api.backupStatus() } }
    val transfersResult = transfers.await()
    val backupResult = backup.await()
    TransferLiveSnapshot(
        transfers = transfersResult.getOrNull() ?: current.transfers,
        backup = backupResult.getOrNull() ?: current.backup,
        loaded = current.loaded || transfersResult.isSuccess || backupResult.isSuccess,
        transfersError = transfersResult.exceptionOrNull()?.let(::transferErrorMessage),
        backupError = backupResult.exceptionOrNull()?.let(::transferErrorMessage),
    )
}

private suspend fun <T> fetchResult(block: suspend () -> T): Result<T> =
    try {
        Result.success(block())
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        Result.failure(e)
    }

/** A short user-facing message for a failed core request. */
internal fun transferErrorMessage(error: Throwable): String =
    error.message?.takeIf { it.isNotBlank() } ?: error.javaClass.simpleName
