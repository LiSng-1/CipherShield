package com.ciphershield.app

import android.os.Build
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import java.security.MessageDigest
import java.util.concurrent.Executors
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey

/**
 * vault.meta 的 Keystore HMAC 完整性辅助（不是解锁因子）。
 *
 * - 密钥别名只在 AndroidKeyStore；HMAC-SHA256 / 256 bit / PURPOSE_SIGN，不要求用户认证。
 * - API 28+ 优先 StrongBox，生成失败则清理并回退 TEE/普通 AndroidKeyStore。
 * - sign() 每次先删旧别名再生成新密钥：旧 meta + 旧 tag 的整对回滚在新密钥下会失配。
 * - verify() 绝不创建密钥，不匹配返回 false；Keystore 异常返回 PlatformException，
 *   Dart 将其视为 unavailable（不误报篡改、不阻断密码解锁）。
 * - 所有 Keystore/KeyGenerator/Mac 调用都在本类单线程 executor 上执行，结果回主线程。
 *   此路径只供解锁/创建/改密等低频元数据操作调用，绝不进入文件/缩略图/播放热路径。
 */
class VaultMetaIntegrity {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "cbx-meta-integrity").apply { isDaemon = true }
    }

    @Volatile
    private var disposed = false

    /** 查询当前别名是否存在；不生成密钥。 */
    fun hasKey(result: MethodChannel.Result) = submit(result) {
        keyStore().containsAlias(KEY_ALIAS)
    }

    /** 轮换密钥并给 canonical UTF-8 做 HMAC-SHA256，返回带版本前缀的字符串。 */
    fun sign(canonical: String, result: MethodChannel.Result) = submit(result) {
        val mac = rotateAndSign(canonical)
        TAG_PREFIX + Base64.encodeToString(mac, Base64.NO_WRAP)
    }

    /** 仅用当前别名验证（不创建/轮换）；tag 格式错误返回 false，Keystore 故障抛异常。 */
    fun verify(canonical: String, tag: String, result: MethodChannel.Result) = submit(result) {
        if (!tag.startsWith(TAG_PREFIX)) return@submit false
        val expected = try {
            Base64.decode(tag.substring(TAG_PREFIX.length), Base64.NO_WRAP)
        } catch (_: IllegalArgumentException) {
            return@submit false
        }
        if (expected.size != 32) return@submit false
        val key = loadKey() ?: return@submit false
        val actual = hmac(key, canonical)
        MessageDigest.isEqual(actual, expected)
    }

    private fun keyStore(): KeyStore =
        KeyStore.getInstance(KEYSTORE).apply { load(null) }

    private fun loadKey(): SecretKey? {
        val key = keyStore().getKey(KEY_ALIAS, null)
        return key as? SecretKey
    }

    /**
     * 每次签名都换钥：让此前任何合法 tag（旧快照）不再对应当前 Keystore 密钥。
     * StrongBox 不仅可能生成失败，也可能生成成功但 Mac 运算失败，因此生成与首次
     * HMAC 一起位于回退 try 中；失败后清掉别名，回退普通 AndroidKeyStore 重新生成。
     */
    private fun rotateAndSign(canonical: String): ByteArray {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                deleteAlias()
                generateKey(strongBox = true)
                return hmac(requireKey(), canonical)
            } catch (_: Exception) {
                deleteAlias()
            }
        }
        deleteAlias()
        generateKey(strongBox = false)
        return hmac(requireKey(), canonical)
    }

    private fun requireKey(): SecretKey =
        loadKey() ?: throw IllegalStateException("meta tag key missing after generation")

    private fun deleteAlias() {
        val ks = keyStore()
        if (ks.containsAlias(KEY_ALIAS)) {
            ks.deleteEntry(KEY_ALIAS)
        }
    }

    @Suppress("NewApi")
    private fun generateKey(strongBox: Boolean) {
        val generator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_HMAC_SHA256,
            KEYSTORE,
        )
        val builder = KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_SIGN)
            .setKeySize(256)
            .setDigests(KeyProperties.DIGEST_SHA256)
            .setUserAuthenticationRequired(false)
        if (strongBox) {
            // 调用方已按 API 28+ 判断。
            builder.setIsStrongBoxBacked(true)
        }
        generator.init(builder.build())
        generator.generateKey()
    }

    private fun hmac(key: SecretKey, canonical: String): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(key)
        return mac.doFinal(canonical.toByteArray(Charsets.UTF_8))
    }

    private fun <T> submit(result: MethodChannel.Result, block: () -> T) {
        if (disposed) {
            result.error("disposed", "meta integrity helper disposed", null)
            return
        }
        try {
            executor.execute {
                val outcome = runCatching { block() }
                mainHandler.post {
                    if (disposed) return@post
                    outcome.fold(
                        onSuccess = { result.success(it) },
                        onFailure = {
                            // 不向 Dart/日志吐异常细节；上层只把 null 当 unavailable。
                            result.error("keystore_unavailable", "meta integrity unavailable", null)
                        },
                    )
                }
            }
        } catch (_: Exception) {
            result.error("keystore_unavailable", "meta integrity unavailable", null)
        }
    }

    /** 幂等释放；正在排队的任务在回调前检查 disposed，不再触碰 Flutter 结果。 */
    fun dispose() {
        disposed = true
        executor.shutdownNow()
    }

    companion object {
        const val KEYSTORE = "AndroidKeyStore"
        const val KEY_ALIAS = "ciphershield.vault.meta-tag.v1"
        const val TAG_PREFIX = "ks-hmac-sha256:v1:"
    }
}
