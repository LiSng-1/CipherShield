package com.ciphershield.app

import android.content.Context
import android.content.pm.PackageManager
import android.content.pm.Signature as PackageSignature
import android.os.Build
import android.util.Base64
import org.json.JSONException
import org.json.JSONObject
import java.security.KeyFactory
import java.security.MessageDigest
import java.security.PublicKey
import java.security.Signature
import java.security.spec.X509EncodedKeySpec
import java.util.Locale
import java.util.zip.ZipFile

/**
 * APK 完整性自校验（docs/02 §7.8，清单 v3 全量覆盖 + 发布签名证书钉扎）。
 *
 * 严格模式（仅 release 且存在发布签名配置时为 true，由 Gradle 注入
 * BuildConfig.INTEGRITY_STRICT / BuildConfig.INTEGRITY_CERT_SHA256；debug/profile 恒 false）：
 *   1) 证书钉扎：读 PackageManager 报告的**当前** APK 签名器（API 28+ apkContentsSigners，
 *      API 26–27 GET_SIGNATURES；不读 signingCertificateHistory），SHA-256(DER) 必须恰好 1 个
 *      且等于 BuildConfig 中的发布证书指纹，否则 mismatches=["__certificate__"] 并立即返回
 *      （确凿类 → Dart 按证书不符处理）；仅当读取失败/pin 缺失时写 error（不销毁），
 *      并继续做清单/哈希校验（独立的哈希不符仍按确凿项处理）。
 *   2) 读自身 APK（applicationInfo.sourceDir）→ assets/integrity.json（清单 v3，CBXI3）：
 *      - 重复 ZIP 条目名 → error="duplicate-entry"（解析歧义，不销毁）；
 *      - version=3 / alg=sha256 / sig_alg=rsassa-pkcs1v15-sha256 / coverage=all 强制匹配；
 *      - entries 字段非法 / path 重复 → error（manifest-entry-invalid / manifest-duplicate-path）；
 *      - 用随包 RSA-3072 公钥 assets/integrity.pub 做 SHA256withRSA 验签；无效/缺 sig/缺公钥
 *        → mismatches=["__signature__"]（确凿类）；
 *      - 逐条重算 ZIP 内条目哈希/大小并比对 → mismatches / missing；
 *      - 全量覆盖 fail-closed：APK 内每个非目录条目，除固定排除集（清单自身、随包公钥、
 *        遗留 assets/integrity.key、v1 JAR 签名产物 MANIFEST.MF 与 *.SF、*.RSA、*.DSA、*.EC）外，
 *        都必须出现在清单中；未列条目 → mismatches 追加 "__unlisted__:<path>"。
 *   非严格模式（debug/profile/测试/旧原生）：不做证书校验；清单异常也只进 error；
 *   Dart IntegrityReport.strict=false → integrityHits() 恒空 → 绝不销毁。
 *
 * 返回结构（与 Dart IntegrityReport.fromMap 字段一一对应）：
 *   {ok, checked, mismatches[], missing[], error, strict}。本方法不做任何销毁动作。
 *
 * 安全边界：运行时信任平台安装/更新校验与 PackageManager 返回的证书 + RSA 清单；
 * 不自验 APK Signature Scheme v2/v3，不覆盖 ZIP 结构/签名块（由门禁 apksigner 与平台负责）。
 * 证书钉扎不防 root/Frida hook、不防攻击者用自己 key 重编译重签的“另一个 App”、
 * 不防发布 keystore 泄露，也不防同一证书签名的旧版回滚。
 *
 * 签名规范字节（与 tools/gen-integrity.py canonical_bytes 逐字节一致，UTF-8）：
 *   "CBXI3\n" + 每条（按 path 的 UTF-8 字节升序）:
 *   "{path}\u0000{sha256}\u0000{size}\n"
 * 只覆盖 entries；version/alg/sig_alg/coverage 是校验前强制匹配的固定字段。
 * 签名算法等价 Java "SHA256withRSA"（RSASSA-PKCS1-v1_5 + SHA-256）。
 */
object IntegrityChecker {
    private const val MANIFEST_PATH = "assets/integrity.json"
    private const val PUBLIC_KEY_PATH = "assets/integrity.pub"
    private const val LEGACY_KEY_PATH = "assets/integrity.key"
    private const val SIG_PREFIX = "CBXI3\n"
    private const val SIG_ALG = "rsassa-pkcs1v15-sha256"
    private const val DIGEST_ALG = "sha256"
    private const val MANIFEST_VERSION = 3
    private const val COVERAGE = "all"
    private const val CHUNK = 64 * 1024

    /** 签名/公钥类失败在 mismatches 中的标记（非文件路径，Dart 侧映射为 signature-invalid）。 */
    const val SIGNATURE_MARKER = "__signature__"

    /** 严格模式下当前签名器证书与 pin 不符 / 多签名器（确凿类，Dart 映射 certificate-mismatch）。 */
    const val CERTIFICATE_MARKER = "__certificate__"

    /** 严格模式下未列入清单的非排除条目前缀：`__unlisted__:<path>`（确凿类）。 */
    const val UNLISTED_PREFIX = "__unlisted__:"

    /** v1 JAR 签名产物：由 APK 签名方案覆盖，不入清单（大小写不敏感）。 */
    private val JAR_SIG_RE = Regex("^META-INF/(MANIFEST\\.MF|[^/]+\\.(SF|RSA|DSA|EC))$", RegexOption.IGNORE_CASE)
    private val PIN_RE = Regex("^[0-9a-fA-F]{64}$")
    private val SHA256_RE = Regex("^[0-9a-fA-F]{64}$")

    private data class Entry(val path: String, val sha256: String, val size: Long)

    /**
     * 校验自身 APK。返回结构与 Dart IntegrityReport.fromMap 字段一一对应：
     * {ok, checked, mismatches[], missing[], error, strict}。本方法不做任何销毁动作（决策在 Dart 侧）。
     */
    fun verify(context: Context): Map<String, Any?> {
        val strict = BuildConfig.INTEGRITY_STRICT
        val mismatches = ArrayList<String>()
        val missing = ArrayList<String>()
        var checked = 0
        var error: String? = null

        // 0) 严格模式：发布签名证书钉扎。证书不符/多签名器是确凿类，立即返回；
        //    读取失败 / pin 缺失只写 error（不销毁），继续清单/哈希校验。
        if (strict) {
            val pin = BuildConfig.INTEGRITY_CERT_SHA256.trim().lowercase(Locale.US)
            if (!PIN_RE.matches(pin)) {
                error = "cert-pin-missing"
            } else {
                try {
                    val signers = currentSignerSha256s(context)
                    if (signers.size > 1 || !signers[0].equals(pin, ignoreCase = true)) {
                        mismatches.add(CERTIFICATE_MARKER)
                        return result(0, mismatches, missing, null, strict)
                    }
                } catch (e: Exception) {
                    error = "cert-unavailable: " + (e.message ?: e.javaClass.simpleName)
                }
            }
        }

        try {
            ZipFile(context.applicationInfo.sourceDir).use { zip ->
                // 1) 重复 ZIP 条目名：解析歧义 → 格式/平台类 error（不销毁）
                val names = ArrayList<String>()
                val seen = HashSet<String>()
                for (entry in zip.entries()) {
                    if (entry.isDirectory) continue
                    val name = entry.name
                    if (!seen.add(name)) throw IllegalStateException("duplicate-entry")
                    names.add(name)
                }

                // 2) 读清单 + 固定字段（version=3 / alg / sig_alg / coverage=all）
                val manifestEntry = zip.getEntry(MANIFEST_PATH)
                    ?: throw IllegalStateException("manifest-missing")
                val manifestText = zip.getInputStream(manifestEntry).use { it.readBytes().toString(Charsets.UTF_8) }
                val manifest = try {
                    JSONObject(manifestText)
                } catch (e: JSONException) {
                    throw IllegalStateException("manifest-invalid")
                }
                if (manifest.optInt("version", -1) != MANIFEST_VERSION) throw IllegalStateException("manifest-version")
                if (manifest.optString("alg", "") != DIGEST_ALG) throw IllegalStateException("manifest-alg")
                if (manifest.optString("sig_alg", "") != SIG_ALG) throw IllegalStateException("manifest-sig-alg")
                if (manifest.optString("coverage", "") != COVERAGE) throw IllegalStateException("manifest-coverage")

                // 3) 清单条目（path, sha256, size）合法性 + path 唯一；按 path 的 UTF-8 字节升序
                val arr = manifest.getJSONArray("entries")
                val entries = ArrayList<Entry>(arr.length())
                val seenPaths = HashSet<String>()
                for (i in 0 until arr.length()) {
                    val o = arr.getJSONObject(i)
                    val p = o.getString("path")
                    val h = o.getString("sha256")
                    val s = o.getLong("size")
                    if (p.isEmpty() || p.endsWith("/") || !SHA256_RE.matches(h) || s < 0) {
                        throw IllegalStateException("manifest-entry-invalid")
                    }
                    if (!seenPaths.add(p)) throw IllegalStateException("manifest-duplicate-path")
                    entries.add(Entry(p, h, s))
                }
                entries.sortWith(PATH_ORDER)

                // 4) 先用随包 RSA 公钥验签清单（防「改清单不重签」）
                if (!verifySignature(zip, manifest, entries)) {
                    // 签名无效/缺失、公钥缺失/损坏 → 确凿类，走 mismatches 的专用标记
                    mismatches.add(SIGNATURE_MARKER)
                    return@use
                }

                // 5) 逐条重算 ZIP 内条目哈希并比对
                for (e in entries) {
                    val zi = zip.getEntry(e.path)
                    if (zi == null) {
                        missing.add(e.path)
                        continue
                    }
                    val d = MessageDigest.getInstance("SHA-256")
                    zip.getInputStream(zi).use { ins ->
                        val buf = ByteArray(CHUNK)
                        while (true) {
                            val n = ins.read(buf)
                            if (n < 0) break
                            d.update(buf, 0, n)
                        }
                    }
                    checked++
                    val got = toHex(d.digest())
                    if (!got.equals(e.sha256, ignoreCase = true) || zi.size != e.size) {
                        mismatches.add(e.path)
                    }
                }

                // 6) 全量覆盖 fail-closed：APK 内非目录条目，除固定排除集外都必须已列入清单
                val listed = entries.mapTo(HashSet()) { it.path }
                val unlisted = names.filter { it !in listed && !isExcluded(it) }.sorted()
                for (name in unlisted) mismatches.add(UNLISTED_PREFIX + name)
            }
        } catch (e: Exception) {
            val message = e.message ?: e.javaClass.simpleName
            // 保留先前证书读取失败等 error（若同时存在独立哈希不符，仍按确凿项由 Dart 处理）
            error = if (error == null) message else error + "; " + message
        }
        return result(checked, mismatches, missing, error, strict)
    }

    /** 固定排除集：清单自身、随包公钥、遗留 HMAC 密钥、v1 JAR 签名产物（与 gen-integrity.py 一致）。 */
    private fun isExcluded(name: String): Boolean =
        name == MANIFEST_PATH || name == PUBLIC_KEY_PATH || name == LEGACY_KEY_PATH || JAR_SIG_RE.matches(name)

    /**
     * 当前 APK 的签名证书 SHA-256 列表（小写 hex）。
     * API 28+ 只取 signingInfo.apkContentsSigners（当前签名器），不取 signingCertificateHistory，
     * 避免轮换前的旧证书被接受；API 26–27 用 GET_SIGNATURES。空列表抛 IllegalStateException("no-signers")。
     */
    private fun currentSignerSha256s(context: Context): List<String> {
        val pm = context.packageManager
        val signatures: Array<PackageSignature>
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val info = pm.getPackageInfo(context.packageName, PackageManager.GET_SIGNING_CERTIFICATES)
            val signers = info.signingInfo?.apkContentsSigners
            if (signers == null || signers.isEmpty()) throw IllegalStateException("no-signers")
            signatures = signers
        } else {
            @Suppress("DEPRECATION")
            val info = pm.getPackageInfo(context.packageName, PackageManager.GET_SIGNATURES)
            @Suppress("DEPRECATION")
            val sigs = info.signatures
            if (sigs == null || sigs.isEmpty()) throw IllegalStateException("no-signers")
            signatures = sigs
        }
        return signatures.map { sha256Hex(it.toByteArray()) }
    }

    private fun sha256Hex(bytes: ByteArray): String = toHex(MessageDigest.getInstance("SHA-256").digest(bytes))

    private fun result(
        checked: Int,
        mismatches: List<String>,
        missing: List<String>,
        error: String?,
        strict: Boolean
    ): Map<String, Any?> {
        val ok = error == null && mismatches.isEmpty() && missing.isEmpty()
        return mapOf(
            "ok" to ok,
            "checked" to checked,
            "mismatches" to mismatches,
            "missing" to missing,
            "error" to error,
            "strict" to strict
        )
    }

    /**
     * 验证 manifest.sig：Base64(RSA PKCS#1 v1.5, SHA-256) over 规范 entries 字节（CBXI3 前缀）。
     * 任一环节失败（sig/公钥缺失、PEM/DER 解析失败、签名不符）返回 false。
     */
    private fun verifySignature(zip: ZipFile, manifest: JSONObject, entries: List<Entry>): Boolean {
        return try {
            val sigB64 = manifest.optString("sig", "")
            if (sigB64.isEmpty()) return false
            val pubEntry = zip.getEntry(PUBLIC_KEY_PATH) ?: return false
            val pubText = zip.getInputStream(pubEntry).use { it.readBytes().toString(Charsets.UTF_8) }
            val verifier = Signature.getInstance("SHA256withRSA")
            verifier.initVerify(parsePublicKey(pubText))
            verifier.update(SIG_PREFIX.toByteArray(Charsets.UTF_8))
            for (e in entries) {
                val line = e.path + "\u0000" + e.sha256 + "\u0000" + e.size + "\n"
                verifier.update(line.toByteArray(Charsets.UTF_8))
            }
            verifier.verify(Base64.decode(sigB64, Base64.DEFAULT))
        } catch (e: Exception) {
            false
        }
    }

    /** 解析 SPKI 公钥：支持 PEM（-----BEGIN PUBLIC KEY-----）或裸 Base64 DER。 */
    private fun parsePublicKey(pemOrBase64Der: String): PublicKey {
        val b64 = pemOrBase64Der
            .replace("-----BEGIN PUBLIC KEY-----", "")
            .replace("-----END PUBLIC KEY-----", "")
            .filterNot { it.isWhitespace() }
        val der = Base64.decode(b64, Base64.DEFAULT)
        return KeyFactory.getInstance("RSA").generatePublic(X509EncodedKeySpec(der))
    }

    private val PATH_ORDER = Comparator<Entry> { a, b -> compareUtf8(a.path, b.path) }

    /** UTF-8 字节的无符号字典序（等价 Python: sorted(key=lambda p: p.encode("utf-8"))）。 */
    private fun compareUtf8(a: String, b: String): Int {
        val x = a.toByteArray(Charsets.UTF_8)
        val y = b.toByteArray(Charsets.UTF_8)
        val n = minOf(x.size, y.size)
        for (i in 0 until n) {
            val d = (x[i].toInt() and 0xFF) - (y[i].toInt() and 0xFF)
            if (d != 0) return d
        }
        return x.size - y.size
    }

    private fun toHex(bytes: ByteArray): String {
        val sb = StringBuilder(bytes.size * 2)
        for (b in bytes) {
            val v = b.toInt() and 0xFF
            sb.append(HEX[v ushr 4])
            sb.append(HEX[v and 0x0F])
        }
        return sb.toString()
    }

    private val HEX = "0123456789abcdef".toCharArray()
}
