package app.studyflow.mobile

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal class SyncStorage(context: Context) {
    private val prefs = context.getSharedPreferences("studyflow_sync_secrets", Context.MODE_PRIVATE)
    private val validKey = Regex("^studyflow\\.sync\\.v1\\.[a-z0-9.]{1,82}$")

    fun bind(messenger: BinaryMessenger): MethodChannel =
        MethodChannel(messenger, "app.studyflow.mobile/sync-storage").apply {
            setMethodCallHandler { call, reply ->
                val key = call.argument<String>("key")
                if (key == null || !validKey.matches(key)) {
                    reply.error("sync-storage", "Invalid secure storage key.", null)
                    return@setMethodCallHandler
                }
                try {
                    when (call.method) {
                        "read" -> reply.success(read(key))
                        "write" -> {
                            write(key, requireNotNull(call.argument<String>("value")))
                            reply.success(null)
                        }
                        "delete" -> {
                            check(prefs.edit().remove(key).commit())
                            reply.success(null)
                        }
                        else -> reply.notImplemented()
                    }
                } catch (_: Exception) {
                    reply.error("sync-storage", "Android Keystore operation failed.", null)
                }
            }
        }

    private fun key(create: Boolean): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = store.getKey(alias, null) as? SecretKey
        if (existing != null) return existing
        check(create)
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            ).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .setRandomizedEncryptionRequired(true)
                .build(),
        )
        return generator.generateKey()
    }

    private fun read(name: String): String? {
        val saved = prefs.getString(name, null) ?: return null
        val bytes = Base64.decode(saved, Base64.NO_WRAP)
        check(bytes.size >= 29 && bytes[0] == 1.toByte())
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(false), GCMParameterSpec(128, bytes.copyOfRange(1, 13)))
        cipher.updateAAD(name.toByteArray(Charsets.UTF_8))
        return cipher.doFinal(bytes, 13, bytes.size - 13).toString(Charsets.UTF_8)
    }

    private fun write(name: String, value: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key(true))
        cipher.updateAAD(name.toByteArray(Charsets.UTF_8))
        check(cipher.iv.size == 12)
        val encrypted = byteArrayOf(1) + cipher.iv + cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        check(prefs.edit().putString(name, Base64.encodeToString(encrypted, Base64.NO_WRAP)).commit())
    }

    private companion object {
        const val alias = "StudyFlowSyncStorageV1"
    }
}
