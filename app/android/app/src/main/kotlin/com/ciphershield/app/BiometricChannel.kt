package com.ciphershield.app

import android.app.Activity
import android.app.KeyguardManager
import android.content.DialogInterface
import android.content.pm.PackageManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * 生物识别会话内二次确认桥（MethodChannel "cbx/biometric"，D9/C1）：
 * 仅在高敏感操作前做一次系统 BiometricPrompt（导出 / 永久删除 / 清空回收站），
 * 不作为解锁根（密码始终是唯一解密根）。
 *
 * Dart → 原生：
 *   canAuthenticate → Boolean（API 29+ BiometricManager；28 指纹硬件+安全锁屏；<28 false）
 *   authenticate {reason} → Boolean（true=通过；false=取消/失败；设备不支持或无录入时直接 true 放行）
 * 帧回调在主线程，pending 期间再次调用返回 busy。
 */
class BiometricChannel(private val activity: Activity, engine: FlutterEngine) {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "cbx/biometric")
    private var pending: MethodChannel.Result? = null
    private var cancelSignal: CancellationSignal? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "canAuthenticate" -> result.success(canAuthenticate(activity))
                "authenticate" -> {
                    if (Build.VERSION.SDK_INT < 28 || !canAuthenticate(activity)) {
                        result.success(true)
                        return@setMethodCallHandler
                    }
                    if (pending != null) {
                        result.error("busy", "prompt already active", null)
                        return@setMethodCallHandler
                    }
                    pending = result
                    val reason = call.argument<String>("reason") ?: "请验证身份"
                    try {
                        prompt(reason)
                    } catch (e: Throwable) {
                        finish(true) // 系统弹窗异常 → 不阻断正常操作
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun dispose() {
        try {
            cancelSignal?.cancel()
        } catch (_: Throwable) {
        }
        pending = null
        cancelSignal = null
        channel.setMethodCallHandler(null)
    }

    private fun finish(ok: Boolean) {
        val r = pending
        pending = null
        cancelSignal = null
        r?.success(ok)
    }

    private fun prompt(reason: String) {
        val builder = BiometricPrompt.Builder(activity)
            .setTitle("密盾身份确认")
            .setSubtitle(reason)
            .setNegativeButton(
                "取消",
                activity.mainExecutor,
                DialogInterface.OnClickListener { _, _ -> finish(false) },
            )
        if (Build.VERSION.SDK_INT >= 30) {
            // BIOMETRIC_WEAK(0x00FF)：兼容人脸等弱生物识别；28/29 保持默认
            builder.setAllowedAuthenticators(0x00FF)
        }
        val prompt = builder.build()
        val signal = CancellationSignal()
        cancelSignal = signal
        prompt.authenticate(
            signal,
            activity.mainExecutor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult?) = finish(true)
                override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) {
                    // 设备无已录入生物特征/硬件不可用 → 视为不支持（放行，不阻断正常操作）；
                    // 用户主动取消/点负按钮 → 拒绝本次操作。
                    val unavailable = errorCode == BiometricPrompt.BIOMETRIC_ERROR_NO_BIOMETRICS ||
                        errorCode == BiometricPrompt.BIOMETRIC_ERROR_HW_UNAVAILABLE ||
                        errorCode == BiometricPrompt.BIOMETRIC_ERROR_HW_NOT_PRESENT ||
                        errorCode == BiometricPrompt.BIOMETRIC_ERROR_SECURITY_UPDATE_REQUIRED ||
                        errorCode == BiometricPrompt.BIOMETRIC_ERROR_NOT_ENABLED_FOR_APPS
                    finish(unavailable)
                }
                override fun onAuthenticationFailed() {
                    // 识别失败不结束弹窗，等待系统重试或用户取消
                }
            },
        )
    }

    companion object {
        fun canAuthenticate(activity: Activity): Boolean {
            return try {
                if (Build.VERSION.SDK_INT < 28) return false
                val km = activity.getSystemService(Activity.KEYGUARD_SERVICE) as? KeyguardManager
                val pm = activity.packageManager
                val hasHardware = pm.hasSystemFeature(PackageManager.FEATURE_FINGERPRINT) ||
                    pm.hasSystemFeature(PackageManager.FEATURE_FACE) ||
                    pm.hasSystemFeature(PackageManager.FEATURE_IRIS)
                hasHardware && (km?.isDeviceSecure == true)
            } catch (_: Throwable) {
                false
            }
        }
    }
}
