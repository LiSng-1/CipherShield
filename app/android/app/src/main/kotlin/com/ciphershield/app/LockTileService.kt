package com.ciphershield.app

import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/**
 * 快捷设置磁贴「立即锁定」：点击后唤起 MainActivity，并带上
 * [SystemChannel.EXTRA_LOCK_REQUESTED]=true；Dart 侧 takePending 取到 lockRequested 后走
 * 既有 _lockNow() 流程（本服务不直接操作密钥/锁状态）。
 *
 * 不申请任何权限：Manifest 里 service 上的 BIND_QUICK_SETTINGS_TILE 只允许系统绑定。
 * Manifest 声明 action android.service.quicksettings.action.QS_TILE。
 */
class LockTileService : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        try {
            val tile = qsTile ?: return
            tile.label = "立即锁定"
            tile.state = Tile.STATE_INACTIVE
            tile.updateTile()
        } catch (_: Throwable) {
            // 个别 ROM 的 Tile 不可写：保持默认，不影响点击。
        }
    }

    override fun onClick() {
        super.onClick()
        val lockIntent = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            putExtra(SystemChannel.EXTRA_LOCK_REQUESTED, true)
        }
        var launched = false
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                // Android 14+（targetSdk 34+）：Intent 版 startActivityAndCollapse 会抛异常，
                // 必须改用 PendingIntent 版（官方示例即 FLAG_IMMUTABLE）。
                val pendingIntent = PendingIntent.getActivity(
                    this,
                    REQUEST_CODE_LOCK,
                    lockIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                startActivityAndCollapse(pendingIntent)
            } else {
                startActivityAndCollapseLegacy(lockIntent)
            }
            launched = true
        } catch (_: Throwable) {
            launched = false
        }
        if (!launched) {
            // 最后兜底：直接 startActivity（后台启动限制下可能失败；失败也吞掉，绝不崩溃）。
            try {
                startActivity(lockIntent)
            } catch (_: Throwable) {
                // 无可用入口：放弃本次点击，不影响应用其它功能。
            }
        }
    }

    /** Android 13 及以下：旧 Intent 版 startActivityAndCollapse（API 34 已废弃/抛异常）。 */
    @Suppress("DEPRECATION")
    private fun startActivityAndCollapseLegacy(intent: Intent) {
        startActivityAndCollapse(intent)
    }

    companion object {
        /** PendingIntent requestCode，仅本服务内使用（固定值以便复用同一 PendingIntent）。 */
        private const val REQUEST_CODE_LOCK = 0x4C4B
    }
}
