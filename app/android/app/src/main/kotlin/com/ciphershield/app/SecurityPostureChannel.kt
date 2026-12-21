package com.ciphershield.app

import android.app.Activity
import android.app.KeyguardManager
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * 设备安全姿态（cbx/security_posture）：只读查询，不申请权限、不修改任何系统设置。
 *
 * 返回字段（供 Dart SecurityScore 评分与详情页展示）：
 * - sdkInt / manufacturer / model / securityPatch：设备与系统版本；
 * - deviceSecure：KeyguardManager.isDeviceSecure（是否设置了安全锁屏）；
 * - storageEncrypted / encryptionStatus：DevicePolicyManager.getStorageEncryptionStatus()
 *   是否为已加密状态（ACTIVE / ACTIVE_DEFAULT_KEY / ACTIVE_PER_USER）；
 * - adbEnabled：开发者选项里的 USB 调试开关；
 * - developerOptionsEnabled：开发者选项总开关；
 * - rootSuspected：su 二进制常见路径 + Build.TAGS/test-keys 的 best-effort 检测
 *   （不是 root 的证明，仅作评分提示，不阻断使用）。
 *
 * 注意：这些字段是了解设备安全状态的最低成本读数；评分是启发式，不等价于安全认证。
 */
class SecurityPostureChannel(private val activity: Activity, engine: FlutterEngine) {
    private val channel = MethodChannel(
        engine.dartExecutor.binaryMessenger,
        CHANNEL,
    )

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "device" -> result.success(devicePosture())
                else -> result.notImplemented()
            }
        }
    }

    private fun devicePosture(): Map<String, Any?> {
        val km = activity.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        val dpm = activity.getSystemService(Context.DEVICE_POLICY_SERVICE) as? DevicePolicyManager
        val encStatus = try {
            dpm?.storageEncryptionStatus ?: -1
        } catch (_: Throwable) {
            -1
        }
        val encrypted = encStatus == DevicePolicyManager.ENCRYPTION_STATUS_ACTIVE ||
            encStatus == DevicePolicyManager.ENCRYPTION_STATUS_ACTIVE_DEFAULT_KEY ||
            encStatus == DevicePolicyManager.ENCRYPTION_STATUS_ACTIVE_PER_USER
        val adb = try {
            Settings.Global.getInt(activity.contentResolver, Settings.Global.ADB_ENABLED, 0) == 1
        } catch (_: Throwable) {
            false
        }
        val dev = try {
            Settings.Global.getInt(
                activity.contentResolver,
                Settings.Global.DEVELOPMENT_SETTINGS_ENABLED,
                0,
            ) == 1
        } catch (_: Throwable) {
            false
        }
        return mapOf(
            "sdkInt" to Build.VERSION.SDK_INT,
            "manufacturer" to Build.MANUFACTURER,
            "model" to Build.MODEL,
            "securityPatch" to Build.VERSION.SECURITY_PATCH,
            "deviceSecure" to (km?.isDeviceSecure ?: false),
            "storageEncrypted" to encrypted,
            "encryptionStatus" to encStatus,
            "adbEnabled" to adb,
            "developerOptionsEnabled" to dev,
            "rootSuspected" to rootSuspected(),
        )
    }

    private fun rootSuspected(): Boolean {
        try {
            val tags = Build.TAGS ?: ""
            if (tags.contains("test-keys")) return true
            val paths = arrayOf(
                "/system/bin/su",
                "/system/xbin/su",
                "/system/sbin/su",
                "/sbin/su",
                "/su/bin/su",
                "/vendor/bin/su",
                "/data/local/su",
                "/data/local/bin/su",
                "/data/local/xbin/su",
                "/system/bin/magisk",
                "/sbin/.magisk",
                "/data/adb/magisk",
                "/data/adb/ksu",
                "/data/adb/ap",
                "/system/app/Superuser.apk",
                "/system/app/SuperSU.apk",
                "/system/bin/daemonsu",
            )
            for (p in paths) {
                if (File(p).exists()) return true
            }
        } catch (_: Throwable) {
        }
        return false
    }

    fun dispose() {
        try {
            channel.setMethodCallHandler(null)
        } catch (_: Throwable) {
        }
    }

    companion object {
        const val CHANNEL = "cbx/security_posture"
    }
}
