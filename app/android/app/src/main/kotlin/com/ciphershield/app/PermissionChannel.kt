package com.ciphershield.app

import android.Manifest
import android.app.Activity
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * 主动权限中心（cbx/permissions）：只读取与本 App 功能相关的状态，并且只在用户点击
 * 权限列表中的按钮时才请求系统权限；不在启动/播放时偷跑运行时弹窗。
 *
 * 权限范围（克制）：
 * - POST_NOTIFICATIONS（Android 13+，运行时可申请）：媒体通知栏控制；不授予不影响本机播放。
 * - READ/WRITE_EXTERNAL_STORAGE（仅 Android 10 及以下）：旧系统删除原文件/兼容旧目录；
 *   Android 11+ 不再声明也不再能用，改由系统选择器授权 + MediaStore 删除确认。
 * - 照片/视频/文件选择器、删除确认、生物识别二次确认属于“按次授权”，无需常驻权限。
 *
 * 结果通过 MethodChannel 返回；Activity 的 onRequestPermissionsResult 由 MainActivity
 * 转发给 [onRequestPermissionsResult]。
 */
class PermissionChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, CHANNEL)
    private var pendingResult: MethodChannel.Result? = null
    private var pendingKind: String? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(status())
                "requestNotifications" -> requestNotifications(result)
                "requestLegacyStorage" -> requestLegacyStorage(result)
                "openNotificationSettings" -> result.success(openNotificationSettings())
                "openAppDetails" -> result.success(openAppDetails())
                "openAppPermissionSettings" -> result.success(openAppPermissionSettings())
                else -> result.notImplemented()
            }
        }
    }

    private fun status(): Map<String, Any?> {
        val sdk = Build.VERSION.SDK_INT
        return mapOf(
            "sdkInt" to sdk,
            "notificationsRuntime" to (sdk >= Build.VERSION_CODES.TIRAMISU),
            "notificationsGranted" to notificationsGranted(),
            "legacyStorageApplicable" to (sdk <= Build.VERSION_CODES.Q),
            "legacyStorageGranted" to legacyStorageGranted(),
            "mediaVolumeControlGranted" to mediaVolumeControlGranted(),
        )
    }

    private fun mediaVolumeControlGranted(): Boolean =
        activity.checkSelfPermission(Manifest.permission.MODIFY_AUDIO_SETTINGS) ==
            PackageManager.PERMISSION_GRANTED

    private fun notificationsGranted(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        }
        val nm = activity.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        return nm?.areNotificationsEnabled() ?: true
    }

    private fun legacyStorageGranted(): Boolean {
        if (Build.VERSION.SDK_INT > Build.VERSION_CODES.Q) return true
        return activity.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun requestNotifications(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            // 旧系统没有运行时通知权限；启用状态由系统通知设置控制，交给系统设置页。
            result.success(notificationsGranted())
            return
        }
        if (notificationsGranted()) {
            result.success(true)
            return
        }
        if (!beginRequest("notifications", result)) return
        try {
            activity.requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQ_PERMISSIONS,
            )
        } catch (e: Exception) {
            finishRequest(false)
        }
    }

    private fun requestLegacyStorage(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT > Build.VERSION_CODES.Q) {
            result.success(true)
            return
        }
        if (legacyStorageGranted()) {
            result.success(true)
            return
        }
        if (!beginRequest("legacyStorage", result)) return
        try {
            activity.requestPermissions(
                arrayOf(
                    Manifest.permission.READ_EXTERNAL_STORAGE,
                    Manifest.permission.WRITE_EXTERNAL_STORAGE,
                ),
                REQ_PERMISSIONS,
            )
        } catch (e: Exception) {
            finishRequest(false)
        }
    }

    private fun beginRequest(kind: String, result: MethodChannel.Result): Boolean {
        if (pendingResult != null) {
            result.error("busy", "permission request already open", null)
            return false
        }
        pendingResult = result
        pendingKind = kind
        return true
    }

    private fun finishRequest(granted: Boolean) {
        val r = pendingResult
        pendingResult = null
        pendingKind = null
        r?.success(granted)
    }

    /** MainActivity 的 onRequestPermissionsResult 转发；返回 true 表示由本通道消费。 */
    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != REQ_PERMISSIONS || pendingResult == null) return false
        val granted = when (pendingKind) {
            "notifications" -> notificationsGranted()
            "legacyStorage" -> legacyStorageGranted()
            else -> false
        }
        finishRequest(granted)
        return true
    }

    private fun openNotificationSettings(): Boolean = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            activity.startActivity(intent)
        } else {
            openAppDetails()
        }
        true
    } catch (_: Exception) {
        try {
            openAppDetails()
        } catch (_: Exception) {
            false
        }
    }

    private fun openAppDetails(): Boolean = try {
        val intent = Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", activity.packageName, null),
        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        activity.startActivity(intent)
        true
    } catch (_: Exception) {
        false
    }

    /**
     * 打开系统/小米「应用权限管理」页（MIUI 的「其他权限」入口）。
     * 小米：miui.intent.action.APP_PERM_EDITOR + PermissionsEditorActivity + extra_pkgname；
     * 其他 ROM/旧版本/意图不可解析时回退到标准应用信息页，保证按钮始终有响应。
     */
    private fun openAppPermissionSettings(): Boolean {
        try {
            val miui = Intent("miui.intent.action.APP_PERM_EDITOR").apply {
                setClassName(
                    "com.miui.securitycenter",
                    "com.miui.permcenter.permissions.PermissionsEditorActivity",
                )
                putExtra("extra_pkgname", activity.packageName)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            activity.startActivity(miui)
            return true
        } catch (_: Exception) {
            // 非小米 / 组件不存在：回退标准应用信息页。
        }
        return openAppDetails()
    }

    fun dispose() {
        try {
            channel.setMethodCallHandler(null)
        } catch (_: Throwable) {
        }
        pendingResult?.success(false)
        pendingResult = null
        pendingKind = null
    }

    companion object {
        const val CHANNEL = "cbx/permissions"
        private const val REQ_PERMISSIONS = 41321
    }
}
