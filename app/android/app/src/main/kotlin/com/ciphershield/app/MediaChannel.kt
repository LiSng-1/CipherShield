package com.ciphershield.app

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * 通知栏媒体控制桥（MethodChannel "cbx/media"）：framework MediaSession + MediaStyle 通知，零新依赖。
 *
 * Dart → 原生：
 *   update {title, subtitle, playing, positionMs, durationMs, hasNext, hasPrev}
 *   stop
 * 原生 → Dart（"mediaAction"）：
 *   {action: play|pause|toggle|next|prev|seek, positionMs}
 * 控件来源：通知栏按钮（运行时 BroadcastReceiver）、耳机/蓝牙按键与系统媒体控件（MediaSession.Callback）。
 *
 * 隐私：通知标题使用通用文案（不含文件名），lockscreenVisibility=PRIVATE + 继续受 FLAG_SECURE 约束。
 * Android 13+ 首次播放时申请 POST_NOTIFICATIONS（media style 通知在通知栏媒体区展示）。
 */
class MediaChannel(private val activity: Activity, engine: FlutterEngine) {
    companion object {
        const val CHANNEL = "cbx/media"
        private const val NOTIF_ID = 7101
        private const val CHANNEL_ID = "cbx_media"
        private const val ACTION_PLAY = "com.ciphershield.app.MEDIA_PLAY"
        private const val ACTION_PAUSE = "com.ciphershield.app.MEDIA_PAUSE"
        private const val ACTION_TOGGLE = "com.ciphershield.app.MEDIA_TOGGLE"
        private const val ACTION_NEXT = "com.ciphershield.app.MEDIA_NEXT"
        private const val ACTION_PREV = "com.ciphershield.app.MEDIA_PREV"
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
    private val session = MediaSession(activity, "CipherShieldMedia")
    private val nm = activity.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private var receiverRegistered = false

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                ACTION_PLAY -> sendAction("play")
                ACTION_PAUSE -> sendAction("pause")
                ACTION_TOGGLE -> sendAction("toggle")
                ACTION_NEXT -> sendAction("next")
                ACTION_PREV -> sendAction("prev")
            }
        }
    }

    init {
        ensureChannel()
        session.setCallback(object : MediaSession.Callback() {
            override fun onPlay() = sendAction("play")
            override fun onPause() = sendAction("pause")
            override fun onSkipToNext() = sendAction("next")
            override fun onSkipToPrevious() = sendAction("prev")
            override fun onRewind() = sendAction("rewind")
            override fun onFastForward() = sendAction("forward")
            override fun onSeekTo(pos: Long) = sendAction("seek", pos)
            override fun onStop() = sendAction("pause")
        })
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    try {
                        result.success(update(
                            title = call.argument<String>("title") ?: "密盾 · 加密视频",
                            playing = call.argument<Boolean>("playing") ?: false,
                            positionMs = call.argument<Number>("positionMs")?.toLong() ?: 0L,
                            durationMs = call.argument<Number>("durationMs")?.toLong() ?: 0L,
                            hasNext = call.argument<Boolean>("hasNext") ?: false,
                            hasPrev = call.argument<Boolean>("hasPrev") ?: false,
                        ))
                    } catch (e: Throwable) {
                        result.error("err", e.message, null)
                    }
                }
                "stop" -> {
                    stop()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        registerReceiver()
    }

    private fun sendAction(action: String, positionMs: Long? = null) {
        mainHandler.post {
            channel.invokeMethod(
                "mediaAction",
                mapOf("action" to action, "positionMs" to positionMs),
            )
        }
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            val ch = NotificationChannel(CHANNEL_ID, "媒体播放", NotificationManager.IMPORTANCE_LOW)
            ch.setShowBadge(false)
            ch.lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            nm.createNotificationChannel(ch)
        }
    }

    private fun registerReceiver() {
        if (receiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(ACTION_PLAY); addAction(ACTION_PAUSE); addAction(ACTION_TOGGLE)
            addAction(ACTION_NEXT); addAction(ACTION_PREV)
        }
        try {
            if (Build.VERSION.SDK_INT >= 33) {
                activity.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("UnspecifiedRegisterReceiverFlag")
                activity.registerReceiver(receiver, filter)
            }
            receiverRegistered = true
        } catch (_: Throwable) {
        }
    }

    private fun update(
        title: String,
        playing: Boolean,
        positionMs: Long,
        durationMs: Long,
        hasNext: Boolean,
        hasPrev: Boolean,
    ): Boolean {
        val safeDuration = durationMs.coerceAtLeast(0L)
        val safePos = positionMs.coerceIn(0L, if (safeDuration > 0) safeDuration else Long.MAX_VALUE)
        val actions = PlaybackState.ACTION_PLAY or
            PlaybackState.ACTION_PAUSE or
            PlaybackState.ACTION_PLAY_PAUSE or
            PlaybackState.ACTION_SEEK_TO or
            PlaybackState.ACTION_REWIND or
            PlaybackState.ACTION_FAST_FORWARD or
            PlaybackState.ACTION_STOP or
            (if (hasNext) PlaybackState.ACTION_SKIP_TO_NEXT else 0L) or
            (if (hasPrev) PlaybackState.ACTION_SKIP_TO_PREVIOUS else 0L)
        val state = PlaybackState.Builder()
            .setActions(actions)
            .setState(
                if (playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                safePos,
                if (playing) 1f else 0f,
            )
            .build()
        val metadata = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, "本地加密播放")
            .putLong(MediaMetadata.METADATA_KEY_DURATION, safeDuration)
            .build()
        session.setPlaybackState(state)
        session.setMetadata(metadata)
        session.isActive = true

        val contentPi = PendingIntent.getActivity(
            activity,
            0,
            Intent(activity, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = Notification.Builder(activity, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_tile_lock)
            .setContentTitle(title)
            .setContentText(if (playing) "正在播放" else "已暂停")
            .setContentIntent(contentPi)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setOngoing(playing)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)

        val notifActions = ArrayList<Notification.Action>()
        if (hasPrev) {
            notifActions.add(
                Notification.Action.Builder(
                    android.R.drawable.ic_media_previous,
                    "上一集",
                    broadcastPi(ACTION_PREV, 11),
                ).build(),
            )
        }
        notifActions.add(
            Notification.Action.Builder(
                if (playing) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
                if (playing) "暂停" else "播放",
                broadcastPi(ACTION_TOGGLE, 12),
            ).build(),
        )
        if (hasNext) {
            notifActions.add(
                Notification.Action.Builder(
                    android.R.drawable.ic_media_next,
                    "下一集",
                    broadcastPi(ACTION_NEXT, 13),
                ).build(),
            )
        }
        for (a in notifActions) builder.addAction(a)
        builder.setStyle(
            Notification.MediaStyle()
                .setMediaSession(session.sessionToken)
                .setShowActionsInCompactView(0),
        )
        val notification = builder.build()
        return try {
            nm.notify(NOTIF_ID, notification)
            // 播放中把同一通知提升为 mediaPlayback 前台服务，防止后台/PiP 被系统回收。
            // 暂停时保持前台服务直到退出播放器（MediaChannel.stop），避免通知反复闪断。
            if (playing) PlaybackKeepAliveService.ensure(activity.applicationContext, notification)
            true
        } catch (_: Throwable) {
            // 无通知权限时系统静默丢弃属于正常；返回 false 让 Dart 知晓（不抛）。
            if (playing) PlaybackKeepAliveService.ensure(activity.applicationContext, notification)
            false
        }
    }

    private fun broadcastPi(action: String, requestCode: Int): PendingIntent {
        val intent = Intent(action).setPackage(activity.packageName)
        return PendingIntent.getBroadcast(
            activity,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun stop() {
        // 先撤下前台服务，再清媒体通知；顺序反了可能残留前台通知/服务状态。
        PlaybackKeepAliveService.stop(activity.applicationContext)
        try {
            session.isActive = false
        } catch (_: Throwable) {
        }
        try {
            nm.cancel(NOTIF_ID)
        } catch (_: Throwable) {
        }
    }

    fun dispose() {
        stop()
        channel.setMethodCallHandler(null)
        try {
            session.release()
        } catch (_: Throwable) {
        }
        if (receiverRegistered) {
            try {
                activity.unregisterReceiver(receiver)
            } catch (_: Throwable) {
            }
            receiverRegistered = false
        }
    }
}
