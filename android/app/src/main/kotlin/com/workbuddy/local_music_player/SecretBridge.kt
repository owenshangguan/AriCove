package com.workbuddy.local_music_player

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * 密钥桥（aricove/secret）：网络存储密码的本机保险箱。
 *
 * 为什么不用 flutter_secure_storage：那个插件会把 libsecret 硬依赖带进 Linux 构建，
 * 而这里只需要一个键值存取，AndroidKeyStore 已经够用，也不增加 pubspec 依赖。
 *
 * 存储结构：AndroidKeyStore 里一把 AES-256 密钥（别名 aricove_secret_v1，不出安全存储），
 * 密文（iv + ciphertext，AES/GCM/NoPadding）Base64 后放 SharedPreferences。
 * 删掉 App 数据或卸载 App：密钥随之失效，旧的密文自然解不开，不会残留可读密码。
 */
object SecretBridge {
    private const val CHANNEL = "aricove/secret"
    private const val KEY_ALIAS = "aricove_secret_v1"
    private const val PREFS = "aricove_secret_store"
    private const val STORE = "AndroidKeyStore"
    private const val GCM_TAG_BITS = 128

    fun register(context: Context, engine: FlutterEngine) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "put" -> {
                            val key = call.argument<String>("key")
                            val value = call.argument<String>("value")
                            if (key == null || value == null) {
                                result.error("bad_args", "key/value is null", null)
                                return@setMethodCallHandler
                            }
                            prefs.edit().putString(key, encrypt(value)).apply()
                            result.success(true)
                        }

                        "get" -> {
                            val key = call.argument<String>("key")
                            val stored = if (key == null) null else prefs.getString(key, null)
                            result.success(if (stored == null) null else decrypt(stored))
                        }

                        "delete" -> {
                            val key = call.argument<String>("key")
                            if (key != null) prefs.edit().remove(key).apply()
                            result.success(true)
                        }

                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    // 不要把密码写进异常文本。
                    result.error("secret_error", e.javaClass.simpleName, null)
                }
            }
    }

    private fun secretKey(): SecretKey {
        val ks = KeyStore.getInstance(STORE).apply { load(null) }
        val existing = ks.getEntry(KEY_ALIAS, null)
        if (existing is KeyStore.SecretKeyEntry) return existing.secretKey
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE)
        generator.init(
            KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return generator.generateKey()
    }

    private fun encrypt(plain: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        val iv = cipher.iv
        val body = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(iv + body, Base64.NO_WRAP)
    }

    private fun decrypt(stored: String): String? {
        return try {
            val bytes = Base64.decode(stored, Base64.NO_WRAP)
            if (bytes.size <= 12) return null
            val iv = bytes.copyOfRange(0, 12)
            val body = bytes.copyOfRange(12, bytes.size)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(
                Cipher.DECRYPT_MODE,
                secretKey(),
                GCMParameterSpec(GCM_TAG_BITS, iv)
            )
            String(cipher.doFinal(body), Charsets.UTF_8)
        } catch (e: Exception) {
            // 密钥被系统清掉/密文损坏：当作没存过，让用户重输密码。
            null
        }
    }
}
