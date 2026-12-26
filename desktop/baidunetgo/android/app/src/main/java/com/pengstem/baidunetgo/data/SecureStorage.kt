package com.pengstem.baidunetgo.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Log
import java.io.File
import java.io.FileOutputStream
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * AES/GCM cipher whose key never leaves the Android Keystore.
 *
 * The key is generated on first use with [KeyGenParameterSpec]; it is not
 * exportable and requires no user authentication, so background workers can
 * read the encrypted files after a reboot (the app process is not the key
 * owner — the Keystore is).
 */
class KeystoreCipher {

    private val secretKey: SecretKey by lazy { loadOrCreateKey() }

    private fun loadOrCreateKey(): SecretKey {
        val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        (keyStore.getEntry(KEY_ALIAS, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }

        val generator = KeyGenerator.getInstance(KEY_ALGORITHM, ANDROID_KEYSTORE)
        generator.init(
            KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(KEY_SIZE_BITS)
                .setUserAuthenticationRequired(false)
                .setRandomizedEncryptionRequired(true)
                .build(),
        )
        return generator.generateKey()
    }

    /** Returns `iv || ciphertext||tag`, so a single blob is enough on disk. */
    fun encrypt(plaintext: ByteArray): ByteArray {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, secretKey)
        val iv = cipher.iv
        val body = cipher.doFinal(plaintext)
        return iv + body
    }

    fun decrypt(sealed: ByteArray): ByteArray {
        require(sealed.size > IV_SIZE) { "encrypted blob is too short" }
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(
            Cipher.DECRYPT_MODE,
            secretKey,
            GCMParameterSpec(TAG_SIZE_BITS, sealed, 0, IV_SIZE),
        )
        return cipher.doFinal(sealed, IV_SIZE, sealed.size - IV_SIZE)
    }

    companion object {
        private const val TAG = "KeystoreCipher"
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val KEY_ALIAS = "baidunetgo.storage.v1"
        private const val KEY_ALGORITHM = KeyProperties.KEY_ALGORITHM_AES
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val KEY_SIZE_BITS = 256
        private const val IV_SIZE = 12
        private const val TAG_SIZE_BITS = 128
    }
}

/**
 * JSON documents in `filesDir`, encrypted with a [KeystoreCipher] and written
 * atomically (tmp file + rename) so a crash never leaves half a file behind.
 *
 * Reads never throw: a missing file yields `null`, a corrupt or unreadable one
 * is dropped (and logged without its content) so the app can start fresh.
 */
class EncryptedFileStore(
    context: Context,
    private val cipher: KeystoreCipher,
) {
    private val dir: File = context.filesDir

    fun read(name: String): String? {
        val file = File(dir, name)
        if (!file.isFile) return null
        return try {
            String(cipher.decrypt(file.readBytes()), Charsets.UTF_8)
        } catch (e: Exception) {
            // Never log values: this is credentials / passphrase data.
            Log.w(TAG, "dropping unreadable encrypted file $name (${e.javaClass.simpleName})")
            null
        }
    }

    fun write(name: String, text: String) {
        writeAtomically(File(dir, name), cipher.encrypt(text.toByteArray(Charsets.UTF_8)))
    }

    fun delete(vararg names: String) {
        names.forEach { name ->
            runCatching { File(dir, name).delete() }
        }
    }

    companion object {
        private const val TAG = "EncryptedFileStore"
    }
}

/** Writes [bytes] to [file] via a sibling temporary file, fsynced then renamed. */
internal fun writeAtomically(file: File, bytes: ByteArray) {
    file.parentFile?.mkdirs()
    val tmp = File(file.parentFile, file.name + ".tmp")
    FileOutputStream(tmp).use { out ->
        out.write(bytes)
        out.flush()
        out.fd.sync()
    }
    if (!tmp.renameTo(file)) {
        // Some file systems refuse to rename over an existing file.
        file.delete()
        if (!tmp.renameTo(file)) {
            tmp.delete()
            throw IllegalStateException("cannot replace ${file.name}")
        }
    }
}

/** Plain (non-secret) JSON files: backup status and transfer history. */
class JsonFile(private val file: File) {

    fun read(): String? {
        if (!file.isFile) return null
        return runCatching { file.readText(Charsets.UTF_8) }.getOrNull()
    }

    fun write(text: String) {
        runCatching { writeAtomically(file, text.toByteArray(Charsets.UTF_8)) }
            .onFailure { Log.w(TAG, "cannot write ${file.name}: ${it.javaClass.simpleName}") }
    }

    fun delete() {
        runCatching { file.delete() }
    }

    companion object {
        private const val TAG = "JsonFile"
    }
}