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
 * 篡改/自毁状态的 Keystore HMAC 完整性辅助（Step 3，docs/plans/03）。
 *
 * 与 [VaultMetaIntegrity] 完全独立：独立别名 `ciphershield.tamper.state.v1`、独立 domain
 * （canonical 由 Dart 侧构造，含 `ciphershield/tamper-state/v1`），不参与解锁/主密码校验，
 * 也不是主密钥硬件绑定（Step 4）。
 *
 * - HMAC-SHA256 / 256 bit / PURPOSE_SIGN / DIGEST_SHA256，不要求用户认证，
 *   不设认证有效期、不设 setInvalidatedByBiometricEnrollment。
 * - API 28+ 首次生成优先 StrongBox（生成与首次 HMAC 同一 try）；失败清理别名后回退
 *   TEE / 普通 AndroidKeyStore；API 26–27 直接 TEE。
 * - **稳定密钥、不轮换**：已有别名时直接使用；HMAC/Keystore 任何异常向上抛（Dart 视为
 *   unavailable），绝不删旧键重建——否则一次瞬时失败会让原本可信的状态全部失效。
 *   仅别名不存在（惰性）时才生成密钥；hasKey/verify 永不生成密钥。
 * - verify() 只用当前别名核对（常量时间比较），不匹配返回 false，Keystore 故障抛异常
 *   （Dart 映射 null → unavailable，不误报篡改、不触发销毁）。
 * - 所有 Keystore 操作在本类单线程 daemon executor 上执行，结果回主线程；dispose() 后
 *   排队任务不再回调。只用于启动自检/状态保存/重置等低频路径，不进媒体热路径。
 */
class TamperStateIntegrity {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "cbx-tamper-state").apply { isDaemon = true }
    }

    @Volatile
    private var disposed = false

    /** 查询当前别名是否存在；不生成密钥。 */
    fun hasKey(result: MethodChannel.Result) = submit(result) {
        keyStore().containsAlias(KEY_ALIAS)
    }

    /**
     * 对 canonical UTF-8 做 HMAC-SHA256，返回 `ks-hmac-sha256:v1:<base64>`。
     * 已有别名直接使用（稳定密钥）；仅别名不存在时惰性生成（StrongBox 优先、TEE 回退）。
     */
    fun sign(canonical: String, result: MethodChannel.Result) = submit(result) {
        TAG_PREFIX + Base64.encodeToString(signWithStableKey(canonical), Base64.NO_WRAP)
    }

    /** 仅用当前别名验证（不生成/不轮换/不删键）；tag 格式错误返回 false，Keystore 故障抛异常。 */
    fun verify(canonical: String, tag: String, result: MethodChannel.Result) = submit(result) {
        if (!tag.startsWith(TAG_PREFIX)) return@submit false
        val expected = try {
            Base64.decode(tag.substring(TAG_PREFIX.length), Base64.NO_WRAP)
        } catch (_: IllegalArgumentException) {
            return@submit false
        }
        if (expected.size != 32) return@submit false
        val key = loadKeyOrThrow() ?: return@submit false
        val actual = hmac(key, canonical)
        MessageDigest.isEqual(actual, expected)
    }

    private fun keyStore(): KeyStore =
        KeyStore.getInstance(KEYSTORE).apply { load(null) }

    /**
     * 已有别名直接返回密钥；`getKey` 返回 null 才表示“确实没有别名”。
     * KeyStore/getKey 抛异常、或返回的不是 SecretKey，必须向上抛（→ unavailable），
     * 不能把异常当成“无别名”去重新生成（否则瞬时故障会换钥）。
     */
    private fun loadKeyOrThrow(): SecretKey? {
        val key = keyStore().getKey(KEY_ALIAS, null) ?: return null
        return key as? SecretKey
            ?: throw IllegalStateException("tamper state key type mismatch")
    }

    /**
     * 稳定密钥签名：
     * 1) 已有别名：直接使用；任何异常向上抛（不删键、不重建）。
     * 2) 别名不存在：API 28+ 先 StrongBox（生成 + 首次 HMAC 同一 try），失败清理别名后
     *    回退 TEE；API 26–27 直接 TEE。生成失败但别名残留时 best-effort 清理。
     */
    private fun signWithStableKey(canonical: String): ByteArray {
        val existing = loadKeyOrThrow()
        if (existing != null) return hmac(existing, canonical)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                deleteAliasIfPresent()
                generateKey(strongBox = true)
                return hmac(requireKey(), canonical)
            } catch (_: Exception) {
                try {
                    deleteAliasIfPresent()
                } catch (_: Exception) {
                }
            }
        }
        deleteAliasIfPresent()
        generateKey(strongBox = false)
        return hmac(requireKey(), canonical)
    }

    private fun requireKey(): SecretKey =
        loadKeyOrThrow() ?: throw IllegalStateException("tamper state key missing after generation")

    private fun deleteAliasIfPresent() {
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
            result.error("disposed", "tamper state integrity helper disposed", null)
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
                            result.error(
                                "keystore_unavailable",
                                "tamper state integrity unavailable",
                                null,
                            )
                        },
                    )
                }
            }
        } catch (_: Exception) {
            result.error("keystore_unavailable", "tamper state integrity unavailable", null)
        }
    }

    /** 幂等释放；正在排队的任务在回调前检查 disposed，不再触碰 Flutter 结果。 */
    fun dispose() {
        disposed = true
        executor.shutdownNow()
    }

    companion object {
        const val KEYSTORE = "AndroidKeyStore"
        const val KEY_ALIAS = "ciphershield.tamper.state.v1"
        const val TAG_PREFIX = "ks-hmac-sha256:v1:"
    }
}
