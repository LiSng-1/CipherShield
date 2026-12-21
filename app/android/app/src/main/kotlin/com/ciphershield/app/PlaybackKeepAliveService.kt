package com.ciphershield.app

import android.app.Notification
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * 视频后台/小窗播放前台服务（mediaPlayback）。
 *
 * 为什么需要它：
 * - 仅靠 MediaStyle 通知 + `backgroundPlay` 的 Dart 生命周期逻辑，进程仍可能在
 *   Android 后台限制/内存回收时被暂停或杀死；
 * - 使用 `startForeground(..., FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)` 把密盾的
 *   媒体通知提升为前台服务通知，使后台播放 / PiP 不被系统轻易回收。
 *
 * 与其他组件的关系：
 * - MediaChannel 负责 MediaSession + 媒体控制通知内容（ID=7101），本服务复用同一
 *   通知 ID 与同一份最新通知调用 startForeground，不会多出一条常驻通知；
 * - 通知权限被拒绝时 FGS 仍可启动（通知在通知栏不展示，但系统任务管理器可见）；
 * - 只从 App 前台播放时由 MediaChannel.update(playing=true) 启动；暂停时服务继续
 *   保活到离开播放器（MediaChannel.stop），避免暂停/恢复反复启停；
 * - 不申请音频焦点（见 video_playback_options.dart）：混播与保活相互独立。
 */
class PlaybackKeepAliveService : Service() {
    companion object {
        private const val NOTIF_ID = 7101

        @Volatile
        private var latestNotification: Notification? = null

        @Volatile
        private var startRequested = false

        @Volatile
        private var running = false

        /** 播放态更新时调用：记录最新通知，首次启动前台服务；重复调用不重启。 */
        fun ensure(context: Context, notification: Notification) {
            latestNotification = notification
            if (running || startRequested) return
            startRequested = true
            try {
                val app = context.applicationContext
                val intent = Intent(app, PlaybackKeepAliveService::class.java)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    app.startForegroundService(intent)
                } else {
                    app.startService(intent)
                }
            } catch (_: Throwable) {
                // Android 12+ 后台启动限制/进程状态异常：忽略，播放本身不受影响。
                startRequested = false
            }
        }

        /** 离开播放器/销毁时停止前台服务；由 MediaChannel.stop() 调用。 */
        fun stop(context: Context) {
            // 置空可避免「刚起播又立即释放」时延迟到达的 onStartCommand 用旧通知重启 FGS。
            latestNotification = null
            startRequested = false
            try {
                val app = context.applicationContext
                app.stopService(Intent(app, PlaybackKeepAliveService::class.java))
            } catch (_: Throwable) {
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val n = latestNotification
        if (n == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIF_ID,
                    n,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
                )
            } else {
                startForeground(NOTIF_ID, n)
            }
            running = true
            startRequested = true
            START_NOT_STICKY
        } catch (_: Throwable) {
            // 权限/系统限制导致升级失败时回退为非前台，不能影响正常播放。
            running = false
            startRequested = false
            stopSelf()
            START_NOT_STICKY
        }
    }

    override fun onDestroy() {
        running = false
        startRequested = false
        try {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } catch (_: Throwable) {
        }
        super.onDestroy()
    }
}
