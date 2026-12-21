package com.ciphershield.app

import android.app.Activity
import android.media.AudioManager
import android.media.audiofx.LoudnessEnhancer
import android.util.LongSparseArray
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel

/**
 * F11 响度增强桥（MethodChannel "cbx/audio"）：loudnessBoostDb → LoudnessEnhancer（mB）。
 *
 * 无新依赖做法：video_player_android 使用 ExoPlayer 播放，但未暴露 audioSessionId。
 * 这里通过 FlutterEngine.plugins 取到 VideoPlayerPlugin → 私有 videoPlayers(LongSparseArray)
 * → 当前 VideoPlayer.getExoPlayer()，调用公开 API ExoPlayer.setAudioSessionId(生成值)，
 * 再把 LoudnessEnhancer 绑定到同一 session（需要 MODIFY_AUDIO_SETTINGS 普通权限，Manifest 已声明）。
 * 任一步失败（插件升级/类被混淆）都返回 applied=0 且不抛，播放不受影响。
 *
 * Dart → 原生：
 *   setLoudnessBoost {db: 0..15}  → {applied: 生效dB, reason?: String}
 *   releaseLoudness
 */
object AudioChannel {
    private const val CHANNEL = "cbx/audio"
    private var channel: MethodChannel? = null
    private var enhancer: LoudnessEnhancer? = null

    fun register(activity: Activity, engine: FlutterEngine) {
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "setLoudnessBoost" -> {
                    val db = call.argument<Number>("db")?.toDouble() ?: 0.0
                    result.success(apply(activity, engine, db))
                }
                "releaseLoudness" -> {
                    release()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun dispose() {
        release()
        channel?.setMethodCallHandler(null)
        channel = null
    }

    @Synchronized
    private fun release() {
        try {
            enhancer?.let {
                it.enabled = false
                it.release()
            }
        } catch (_: Throwable) {
        }
        enhancer = null
    }

    @Synchronized
    private fun apply(activity: Activity, engine: FlutterEngine, db: Double): Map<String, Any> {
        val clamped = db.coerceIn(0.0, 15.0)
        return try {
            release()
            if (clamped <= 0.01) return mapOf("applied" to 0.0)
            val player = findExoPlayer(engine) ?: return mapOf("applied" to 0.0, "reason" to "no-player")
            val setter = player.javaClass.methods.firstOrNull {
                it.name == "setAudioSessionId" && it.parameterTypes.size == 1
            } ?: return mapOf("applied" to 0.0, "reason" to "no-session-api")
            val am = activity.getSystemService(Activity.AUDIO_SERVICE) as AudioManager
            val sid = am.generateAudioSessionId()
            setter.invoke(player, sid)
            val le = LoudnessEnhancer(sid)
            le.setTargetGain((clamped * 100).toInt())
            le.enabled = true
            enhancer = le
            mapOf("applied" to clamped, "session" to sid)
        } catch (e: Throwable) {
            mapOf("applied" to 0.0, "reason" to (e.message ?: "error"))
        }
    }

    private fun findExoPlayer(engine: FlutterEngine): Any? {
        return try {
            @Suppress("UNCHECKED_CAST")
            val cls = Class.forName("io.flutter.plugins.videoplayer.VideoPlayerPlugin") as Class<out FlutterPlugin>
            val plugin = engine.plugins.get(cls) ?: return null
            val f = plugin.javaClass.getDeclaredField("videoPlayers")
            f.isAccessible = true
            val arr = f.get(plugin) as? LongSparseArray<*> ?: return null
            for (i in 0 until arr.size()) {
                val vp = arr.valueAt(i) ?: continue
                val getter = vp.javaClass.methods.firstOrNull {
                    it.name == "getExoPlayer" && it.parameterTypes.isEmpty()
                }
                val exo = getter?.invoke(vp)
                if (exo != null) return exo
            }
            null
        } catch (_: Throwable) {
            null
        }
    }
}
