package com.ciphershield.app

import android.app.Activity
import android.media.AudioManager
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * F5/F6 亮度/音量桥（MethodChannel "cbx/display"），零权限零新增依赖：
 * - 亮度：窗口级 WindowManager.LayoutParams.screenBrightness（0..1，仅影响本应用窗口，
 *   无需权限；未显式设置时为 -1 = 跟随系统，读取时换算系统亮度近似值）；
 * - 音量：AudioManager STREAM_MUSIC 折算 0..1（无需权限，系统音量本身持久，故无记忆逻辑）。
 *
 * MainActivity 接线（configureFlutterEngine 末尾一行）：
 *   DisplayChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)
 */
object DisplayChannel {
    private const val CHANNEL = "cbx/display"

    /** 注册通道。MethodChannel 回调运行在平台主线程，可安全读写窗口属性。 */
    @JvmStatic
    fun register(activity: Activity, messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "setBrightness" -> {
                    val v = call.argument<Number>("value")?.toDouble()
                    if (v == null) result.error("arg", "value required", null)
                    else result.success(setBrightness(activity, v))
                }
                "getBrightness" -> result.success(getBrightness(activity))
                "setVolume" -> {
                    val v = call.argument<Number>("value")?.toDouble()
                    if (v == null) result.error("arg", "value required", null)
                    else result.success(setVolume(activity, v))
                }
                "getVolume" -> result.success(volumeMap(activity))
                else -> result.notImplemented()
            }
        }
    }

    /** 设置窗口亮度（0..1），返回钳制后的生效值。 */
    private fun setBrightness(activity: Activity, value: Double): Double {
        val clamped = value.coerceIn(0.0, 1.0).toFloat()
        val lp = activity.window.attributes
        lp.screenBrightness = clamped
        activity.window.attributes = lp
        return clamped.toDouble()
    }

    /** 当前亮度：窗口已显式设置则用之；否则读系统亮度（0..255 折算），失败回退 0.5。 */
    private fun getBrightness(activity: Activity): Double {
        val w = activity.window.attributes.screenBrightness
        if (w >= 0f) return w.toDouble()
        return try {
            Settings.System.getInt(activity.contentResolver, Settings.System.SCREEN_BRIGHTNESS) / 255.0
        } catch (e: Exception) {
            0.5
        }
    }

    /** 设置媒体音量（0..1 → STREAM_MUSIC 索引折算），返回生效值（0..1）。 */
    private fun setVolume(activity: Activity, value: Double): Double {
        val am = activity.getSystemService(Activity.AUDIO_SERVICE) as AudioManager
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (max <= 0) return 0.0
        val idx = Math.round(value.coerceIn(0.0, 1.0) * max).toInt().coerceIn(0, max)
        am.setStreamVolume(AudioManager.STREAM_MUSIC, idx, 0)
        return idx.toDouble() / max
    }

    /** 当前媒体音量：{"value": 0..1, "max": 级数}。 */
    private fun volumeMap(activity: Activity): Map<String, Double> {
        val am = activity.getSystemService(Activity.AUDIO_SERVICE) as AudioManager
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        val cur = am.getStreamVolume(AudioManager.STREAM_MUSIC)
        return mapOf("value" to (if (max <= 0) 0.0 else cur.toDouble() / max), "max" to max.toDouble())
    }
}
