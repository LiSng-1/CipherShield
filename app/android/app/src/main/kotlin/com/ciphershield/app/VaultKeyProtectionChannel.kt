package com.ciphershield.app

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.GeneralSecurityException
import java.security.KeyStore
import java.security.MessageDigest
import java.security.ProviderException
import java.security.SecureRandom
import java.security.UnrecoverableKeyException
import java.util.Arrays
import java.util.concurrent.Executors
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * 主密钥硬件绑定（vault v2，docs/plans/04）的 Android Keystore 包装层。
 *
 * 通道 `cbx/vault-hw`，独立别名 `ciphershield.vault.hardware-kek.v1`，与 Step 1 的
 * `ciphershield.vault.meta-tag.v1`、Step 3 的 `ciphershield.tamper.state.v1` 完全独立：
 * - AndroidKeyStore AES-256-GCM 密钥（PURPOSE_ENCRYPT | PURPOSE_DECRYPT，不要求用户认证，
 *   不设 setInvalidatedByBiometricEnrollment，不设认证有效期）；
 * - API 28+ 首次生成优先 StrongBox（生成 + 自检 + 首次封装同一 try）；失败清理本次半成品后
 *   回退 TEE/普通 AndroidKeyStore；API 26–27 直接 TEE；
 * - 已有别名绝不删除/重建/升级 StrongBox；自检/封装失败 → hardware_unavailable；
 * - `unwrapHardwareSecret` 绝不创建/轮换/删除别名；别名缺失与 GCM 失败分开报错；
 * - `recreateHardwareSecret` 是唯一显式轮换入口（首版不暴露 UI）。
 *
 * H 为 SecureRandom 生成的 32B 随机秘密，仅以 Keystore AES-GCM 密文（nonce 12B + ct 48B）
 * 存在 `hardware_slot`；H 不写日志/文件/SharedPreferences，局部 ByteArray 用后 best-effort 清零。
 * 所有 Keystore 操作在本类单线程 daemon executor 上串行，结果回主线程。
 */
class VaultKeyProtectionChannel(
    @Suppress("UNUSED_PARAMETER") context: Context,
    messenger: BinaryMessenger,
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "cbx-vault-hardware").apply { isDaemon = true }
    }

    @Volatile
    private var disposed = false

    private val channel = MethodChannel(messenger, CHANNEL)

    init {
        channel.setMethodCallHandler { call, result -> handle(call, result) }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hasHardwareKey" -> submit(result) { keyStore().containsAlias(KEY_ALIAS) }
            "createHardwareSecret" -> {
                val vaultId = call.argument<String>("vaultId")
                if (vaultId == null || !VAULT_ID_PATTERN.matches(vaultId)) {
                    result.error("invalid_argument", "invalid vaultId", null)
                    return
                }
                submit(result) { createOrReuse(vaultId) }
            }
            "unwrapHardwareSecret" -> {
                val vaultId = call.argument<String>("vaultId")
                val nonce = call.argument<ByteArray>("nonce")
                val ct = call.argument<ByteArray>("ct")
                if (
                    vaultId == null ||
                    !VAULT_ID_PATTERN.matches(vaultId) ||
                    nonce == null ||
                    nonce.size != 12 ||
                    ct == null ||
                    ct.size != 48
                ) {
                    result.error("invalid_argument", "invalid unwrap arguments", null)
                    return
                }
                submit(result) { unwrap(vaultId, nonce, ct) }
            }
            "recreateHardwareSecret" -> {
                val vaultId = call.argument<String>("vaultId")
                if (vaultId == null || !VAULT_ID_PATTERN.matches(vaultId)) {
                    result.error("invalid_argument", "invalid vaultId", null)
                    return
                }
                submit(result) { recreate(vaultId) }
            }
            else -> result.notImplemented()
        }
    }

    private fun keyStore(): KeyStore =
        KeyStore.getInstance(KEYSTORE).apply { load(null) }

    /**
     * 生成/复用别名并封装新随机 H：
     * - 别名已存在：直接使用（不删、不重建、不升级 StrongBox）；失败由上层映射 hardware_unavailable。
     * - 别名不存在：API 28+ 先 StrongBox（生成→自检→封装 H 同一 try，失败清半成品）；
     *   再回退 TEE/普通 Keystore；两者都失败 → hardware_unavailable。
     */
    private fun createOrReuse(vaultId: String): Map<String, Any?> {
        val ks = keyStore()
        if (ks.containsAlias(KEY_ALIAS)) {
            val existing = ks.getKey(KEY_ALIAS, null) as? SecretKey
                ?: throw HardwareFailure("hardware_unavailable")
            return wrapSecret(existing, vaultId, "existing")
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                // 进入本分支时别名不存在：允许清理本次 StrongBox 半成品后回退。
                deleteAliasQuietly()
                val strongBoxKey = generateKey(strongBox = true)
                if (selfTest(strongBoxKey)) {
                    return wrapSecret(strongBoxKey, vaultId, "strongbox")
                }
            } catch (_: Exception) {
                // 生成/自检/封装任一失败 → 清理半成品并回退 TEE。
            }
            try {
                deleteAliasQuietly()
            } catch (_: Exception) {
            }
        }
        // 非 StrongBox 路径（API 26–27，或 StrongBox 失败回退）。
        try {
            deleteAliasQuietly()
        } catch (_: Exception) {
        }
        val key = try {
            generateKey(strongBox = false)
        } catch (_: Exception) {
            throw HardwareFailure("hardware_unavailable")
        }
        return try {
            if (!selfTest(key)) throw HardwareFailure("hardware_unavailable")
            wrapSecret(key, vaultId, "tee_or_software")
        } catch (_: Exception) {
            try {
                deleteAliasQuietly()
            } catch (_: Exception) {
            }
            throw HardwareFailure("hardware_unavailable")
        }
    }

    /** 显式轮换：唯一允许删除已有别名的方法（恢复兜底/测试；首版不暴露 UI）。 */
    private fun recreate(vaultId: String): Map<String, Any?> {
        deleteAliasQuietly()
        return createOrReuse(vaultId)
    }

    /**
     * 用现有别名解包 H；**绝不创建/轮换/删除别名**。
     * 别名缺失 → hardware_key_missing；GCM tag 失败 → hardware_binding_invalid；
     * Keystore/密钥不可用 → hardware_unavailable。
     */
    private fun unwrap(vaultId: String, nonce: ByteArray, ct: ByteArray): Map<String, Any?> {
        val ks: KeyStore
        val present: Boolean
        try {
            ks = keyStore()
            present = ks.containsAlias(KEY_ALIAS)
        } catch (_: Exception) {
            throw HardwareFailure("hardware_unavailable")
        }
        if (!present) throw HardwareFailure("hardware_key_missing")
        val key: SecretKey = try {
            ks.getKey(KEY_ALIAS, null) as? SecretKey
                ?: throw HardwareFailure("hardware_key_missing")
        } catch (e: HardwareFailure) {
            throw e
        } catch (_: UnrecoverableKeyException) {
            throw HardwareFailure("hardware_unavailable")
        } catch (_: Exception) {
            throw HardwareFailure("hardware_unavailable")
        }
        val h: ByteArray = try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, nonce))
            cipher.updateAAD(aad(vaultId))
            cipher.doFinal(ct)
        } catch (_: AEADBadTagException) {
            throw HardwareFailure("hardware_binding_invalid")
        } catch (_: GeneralSecurityException) {
            throw HardwareFailure("hardware_unavailable")
        } catch (_: ProviderException) {
            throw HardwareFailure("hardware_unavailable")
        } catch (_: Exception) {
            throw HardwareFailure("hardware_unavailable")
        }
        if (h.size != 32) {
            Arrays.fill(h, 0)
            throw HardwareFailure("hardware_binding_invalid")
        }
        return mapOf("h" to h)
    }

    /**
     * 生成新随机 H(32B) → AES-256-GCM 封装（AAD = `cbx/vault/hardware-slot/v1:` + vaultId）
     * → 立即用同 key/AAD 回解并常量时间比较自检 → 返回 h/nonce(12B)/ct(48B)/backing。
     */
    private fun wrapSecret(key: SecretKey, vaultId: String, backing: String): Map<String, Any?> {
        val h = ByteArray(32)
        SecureRandom().nextBytes(h)
        try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, key)
            cipher.updateAAD(aad(vaultId))
            val ct = cipher.doFinal(h)
            val iv = cipher.iv
            if (iv == null || iv.size != 12 || ct.size != 48) {
                Arrays.fill(ct, 0)
                throw HardwareFailure("hardware_unavailable")
            }
            val probe = Cipher.getInstance(TRANSFORMATION)
            probe.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
            probe.updateAAD(aad(vaultId))
            val roundTrip = probe.doFinal(ct)
            try {
                if (!MessageDigest.isEqual(roundTrip, h)) {
                    throw HardwareFailure("hardware_unavailable")
                }
            } finally {
                Arrays.fill(roundTrip, 0)
            }
            // 返回副本：局部 h 在 finally 清零；副本在 result.success 之后由 submit 清零。
            return mapOf(
                "h" to h.copyOf(),
                "nonce" to iv.copyOf(),
                "ct" to ct.copyOf(),
                "backing" to backing,
            )
        } finally {
            Arrays.fill(h, 0)
        }
    }

    /** 生成后自检：随机 32B 探针 ENCRYPT+DECRYPT 往返；自检 AAD 与业务 AAD 域分离。 */
    private fun selfTest(key: SecretKey): Boolean {
        val probe = ByteArray(32)
        SecureRandom().nextBytes(probe)
        var ct: ByteArray? = null
        var out: ByteArray? = null
        return try {
            val enc = Cipher.getInstance(TRANSFORMATION)
            enc.init(Cipher.ENCRYPT_MODE, key)
            enc.updateAAD(SELF_TEST_AAD)
            ct = enc.doFinal(probe)
            val iv = enc.iv ?: return false
            if (iv.size != 12 || ct.size != 48) return false
            val dec = Cipher.getInstance(TRANSFORMATION)
            dec.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
            dec.updateAAD(SELF_TEST_AAD)
            out = dec.doFinal(ct)
            out.size == 32 && MessageDigest.isEqual(out, probe)
        } catch (_: Exception) {
            false
        } finally {
            Arrays.fill(probe, 0)
            ct?.let { Arrays.fill(it, 0) }
            out?.let { Arrays.fill(it, 0) }
        }
    }

    @Suppress("NewApi")
    private fun generateKey(strongBox: Boolean): SecretKey {
        val generator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            KEYSTORE,
        )
        val builder = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setKeySize(256)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setRandomizedEncryptionRequired(true)
            .setUserAuthenticationRequired(false)
        if (strongBox) {
            // 调用方已按 API 28+ 判断。
            builder.setIsStrongBoxBacked(true)
        }
        generator.init(builder.build())
        return generator.generateKey()
    }

    private fun deleteAliasQuietly() {
        val ks = keyStore()
        if (ks.containsAlias(KEY_ALIAS)) {
            ks.deleteEntry(KEY_ALIAS)
        }
    }

    private fun aad(vaultId: String): ByteArray =
        (AAD_PREFIX + vaultId).toByteArray(Charsets.UTF_8)

    private fun <T> submit(result: MethodChannel.Result, block: () -> T) {
        if (disposed) {
            result.error("hardware_unavailable", "vault hardware helper disposed", null)
            return
        }
        try {
            executor.execute {
                val outcome = runCatching { block() }
                mainHandler.post {
                    if (disposed) return@post
                    outcome.fold(
                        onSuccess = { value ->
                            result.success(value)
                            // result.success 已完成编码；best-effort 清零本次返回的 H/nonce/ct。
                            wipeResultBytes(value)
                        },
                        onFailure = { error ->
                            val code = (error as? HardwareFailure)?.code
                                ?: "hardware_unavailable"
                            // 不把异常细节/底层信息写到 Dart 错误消息或日志。
                            result.error(code, "vault hardware unavailable", null)
                        },
                    )
                }
            }
        } catch (_: Exception) {
            result.error("hardware_unavailable", "vault hardware unavailable", null)
        }
    }

    /** 返回值里的 ByteArray（h/nonce/ct）在编码发送后清零；非字节值忽略。 */
    private fun wipeResultBytes(value: Any?) {
        when (value) {
            is Map<*, *> -> {
                for (v in value.values) {
                    if (v is ByteArray) Arrays.fill(v, 0)
                }
            }
            is ByteArray -> Arrays.fill(value, 0)
            else -> {
            }
        }
    }

    /** 幂等释放；排队任务在回调前检查 disposed，不再触碰 Flutter 结果。 */
    fun dispose() {
        if (disposed) return
        disposed = true
        try {
            channel.setMethodCallHandler(null)
        } catch (_: Exception) {
        }
        executor.shutdownNow()
    }

    /** 内部失败分类；code 即 Dart 侧 PlatformException.code / HardwareKeyErrorKind 映射源。 */
    private class HardwareFailure(val code: String) : Exception(code)

    companion object {
        const val CHANNEL = "cbx/vault-hw"
        const val KEYSTORE = "AndroidKeyStore"
        const val KEY_ALIAS = "ciphershield.vault.hardware-kek.v1"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val AAD_PREFIX = "cbx/vault/hardware-slot/v1:"

        /** 自检探针的独立 AAD（与业务槽域分离；AAD 对 GCM 认证是必需的）。 */
        val SELF_TEST_AAD: ByteArray =
            "cbx/vault/hardware-slot/selftest".toByteArray(Charsets.UTF_8)

        val VAULT_ID_PATTERN = Regex("^[A-Za-z0-9_-]{1,64}$")
    }
}
