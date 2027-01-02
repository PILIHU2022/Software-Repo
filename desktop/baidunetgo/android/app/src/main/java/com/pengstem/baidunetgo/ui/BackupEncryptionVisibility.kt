package com.pengstem.baidunetgo.ui

import com.pengstem.baidunetgo.data.EncryptMode

/**
 * The encryption sub-rows of the backup screens.
 *
 * They are only shown once the matching encryption switch (加密备份 / 加密相册)
 * is on; the switch itself is always visible and is not part of this list. The
 * passphrase and recipients rows are further narrowed down by the chosen
 * [EncryptMode], so the password prompt only appears after the user picked a
 * mode that uses it.
 */
enum class BackupEncryptRow { Scope, Mode, Passphrase, Recipients, Sign, Signer }

/**
 * Rows the 文件夹备份 screen renders for the current encryption settings.
 * An empty list means only the 加密备份 switch shows. [sign] is the 签名 switch:
 * an already configured signer does not keep its row visible while signing is
 * off.
 */
internal fun backupEncryptRows(
    folderEncrypt: Boolean,
    mode: EncryptMode,
    sign: Boolean,
): List<BackupEncryptRow> {
    if (!folderEncrypt) return emptyList()
    return buildList {
        add(BackupEncryptRow.Scope)
        add(BackupEncryptRow.Mode)
        if (mode != EncryptMode.Keys) add(BackupEncryptRow.Passphrase)
        if (mode != EncryptMode.Passphrase) add(BackupEncryptRow.Recipients)
        add(BackupEncryptRow.Sign)
        if (sign) add(BackupEncryptRow.Signer)
    }
}

/**
 * Rows the 相册备份 screen renders for its encryption settings. The album screen
 * has no mode or sign rows of its own; it shares [EncryptMode] with the folder
 * screen, so the passphrase row only appears while the mode needs a password.
 */
internal fun galleryEncryptRows(
    albumEncrypt: Boolean,
    mode: EncryptMode,
    anyAlbumEncrypted: Boolean = albumEncrypt,
): List<BackupEncryptRow> {
    if (!albumEncrypt && !anyAlbumEncrypted) return emptyList()
    return buildList {
        add(BackupEncryptRow.Scope)
        if (mode != EncryptMode.Keys) add(BackupEncryptRow.Passphrase)
    }
}
