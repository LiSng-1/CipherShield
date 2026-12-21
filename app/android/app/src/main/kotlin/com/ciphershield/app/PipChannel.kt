package com.ciphershield.app

import android.app.Activity
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Rational
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * F10/F13 画中画（PIP）桥（MethodChannel "cbx/pip"）：
 * - isSupported：设备是否支持 PIP（Android 8.0+ 且声明 FEATURE_PICTURE_IN_PICTURE）；
 * - enterPip：主动进入小窗（按视频宽高比，钳制 0.5..2.39）；
 * - setAutoPip：开启后用户按 Home 离开时（onUserLeaveHint）自动进入小窗（autoPipEnabled）；
 * - setActions：为小窗设置 RemoteAction（快退 / 播放·暂停 / 快进；设备上限足够时再加 上一集 / 下一集）。
 *   按钮的图标、文案与 play/pause 动作由 Dart 依「真实播放状态 + seekStepSeconds」生成后下发，
 *   原生只做白名单校验、设备上限裁剪与渲染，因此暂停时显示播放图标、播放时显示暂停图标；
 * - pipChanged 回调：进入/退出小窗时通知 Dart 隐藏控制条、避免后台暂停与隐私遮罩；
 * - pipAction 回调：用户在系统小窗操作按钮 → {action: "play"|"pause"|"rewind"|"forward"|"prev"|"next"}
 *   → Dart 执行并回写真实状态（图标随下一轮 setActions 刷新）。
 *
 * API / 设备限制（均已按 SDK_INT 保护）：
 * - setActions：API 26+。系统实际最多展示 `Activity.getMaxNumPictureInPictureActions()` 个
 *   （官方保证至少 3 个，常见为 3 或 5 个；超出上限的列表会被系统直接截断）。
 *   因此设备上限小于 5 时只下发「快退 / 播放暂停 / 快进」核心三键，绝不让截断丢掉必需按钮。
 * - setCloseAction：API 33+（Android 13）才支持；自定义关闭动作必须在触发后尽快 finish() 当前 Activity。
 *   低于 33 不调用该方法，由系统小窗自带的关闭按钮负责关闭（不承诺自定义关闭图标）。
 * - 展开 / 返回全屏：由系统的小窗手势与系统展开按钮提供，应用无法通过 RemoteAction 追加；
 *   这里不伪造「展开」按钮，只依赖系统能力并在 onPictureInPictureModeChanged 中同步 Dart 状态。
 *
 * MainActivity 接线：onUserLeaveHint() → PipChannel.onUserLeaveHint()；
 * onPictureInPictureModeChanged() → PipChannel.onPictureInPictureModeChanged()。
 */
object PipChannel {
    private const val CHANNEL = "cbx/pip"
    private const val ACTION_REWIND = "com.ciphershield.app.PIP_REWIND"
    private const val ACTION_FORWARD = "com.ciphershield.app.PIP_FORWARD"
    private const val ACTION_PLAY = "com.ciphershield.app.PIP_PLAY"
    private const val ACTION_PAUSE = "com.ciphershield.app.PIP_PAUSE"
    private const val ACTION_PREV = "com.ciphershield.app.PIP_PREV"
    private const val ACTION_NEXT = "com.ciphershield.app.PIP_NEXT"
    private const val ACTION_CLOSE = "com.ciphershield.app.PIP_CLOSE"

    /** setActions 的硬上限；设备实际上限通过 getMaxNumPictureInPictureActions() 读取。 */
    private const val MAX_REMOTE_ACTIONS = 5
    private const val REQ_REWIND = 101
    private const val REQ_FORWARD = 102
    private const val REQ_PLAY = 103
    private const val REQ_PAUSE = 104
    private const val REQ_PREV = 105
    private const val REQ_NEXT = 106
    private const val REQ_CLOSE = 107

    private val mainHandler = Handler(Looper.getMainLooper())

    private var channel: MethodChannel? = null
    private var activity: Activity? = null
    private var autoPip = false
    private var aspectW = 16
    private var aspectH = 9
    private var actionsEnabled = false
    private var stepMs = 10_000L
    private var playing = false
    private var actionSpecs: List<PipActionSpec> = emptyList()
    private var receiverRegistered = false

    /** Dart 下发的单个 PiP 按钮描述；只接受白名单内的动作与图标键。 */
    private data class PipActionSpec(
        val action: String,
        val label: String,
        val icon: String,
    ) {
        /** 播放/暂停/快退/快进是任何设备都必须保证展示的核心按钮。 */
        val isCore: Boolean
            get() = action == "rewind" || action == "forward" || action == "play" || action == "pause"
    }

    /** 当前是否处于 PIP 小窗（供 Dart 读取，避免回调竞态）。 */
    @Volatile
    var inPip: Boolean = false
        private set

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                ACTION_REWIND -> sendAction("rewind")
                ACTION_FORWARD -> sendAction("forward")
                ACTION_PLAY -> sendAction("play")
                ACTION_PAUSE -> sendAction("pause")
                ACTION_PREV -> sendAction("prev")
                ACTION_NEXT -> sendAction("next")
                ACTION_CLOSE -> closeFromPip()
            }
        }
    }

    /**
     * RemoteAction → Dart。广播在主线程派发；仍 post 到主队列并在执行时重新读取 channel，
     * 这样在 dispose 之后才被处理的点击会因 channel == null 被安全丢弃，不会向已释放的引擎发消息。
     */
    private fun sendAction(action: String) {
        mainHandler.post {
            try {
                channel?.invokeMethod("pipAction", mapOf("action" to action))
            } catch (_: Throwable) {
                // FlutterEngine 正在销毁时丢弃本次小窗按键，避免崩溃。
            }
        }
    }

    /** API 33+ setCloseAction：自定义关闭动作必须在主线程尽快 finish() 当前 Activity。 */
    private fun closeFromPip() {
        val a = activity ?: return
        if (Looper.myLooper() == Looper.getMainLooper()) {
            finishQuietly(a)
        } else {
            mainHandler.post { finishQuietly(a) }
        }
    }

    private fun finishQuietly(a: Activity) {
        try {
            a.finish()
        } catch (_: Throwable) {
        }
    }

    fun register(activity: Activity, engine: FlutterEngine) {
        this.activity = activity
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "isSupported" -> result.success(isSupported(activity))
                "isInPip" -> result.success(inPip)
                "setAutoPip" -> {
                    autoPip = call.argument<Boolean>("enabled") ?: false
                    aspectW = (call.argument<Number>("width")?.toInt() ?: 16).coerceAtLeast(1)
                    aspectH = (call.argument<Number>("height")?.toInt() ?: 9).coerceAtLeast(1)
                    result.success(null)
                }
                "setActions" -> {
                    actionsEnabled = call.argument<Boolean>("enabled") ?: false
                    stepMs = (call.argument<Number>("stepMs")?.toLong() ?: 10_000L)
                        .coerceIn(1_000L, 300_000L)
                    playing = call.argument<Boolean>("playing") ?: playing
                    val specs = parseActionSpecs(call.argument<Any?>("actions"))
                    actionSpecs = if (specs.isEmpty()) fallbackSpecs() else specs
                    // 无论当前是否在小窗都刷新参数：Activity#setPictureInPictureParams 的文档明确
                    // 允许在非 PiP 时调用（供下次进入使用），这样 Home 自动进入时直接是最新按钮；
                    // 已在小窗时则即时替换图标/动作（例如暂停后中间键切为播放图标）。
                    val a = this.activity
                    if (a != null && isSupported(a)) updateParams(a)
                    result.success(null)
                }
                "enterPip" -> {
                    val w = call.argument<Number>("width")?.toInt() ?: aspectW
                    val h = call.argument<Number>("height")?.toInt() ?: aspectH
                    aspectW = w.coerceAtLeast(1)
                    aspectH = h.coerceAtLeast(1)
                    result.success(enter(activity, aspectW, aspectH))
                }
                else -> result.notImplemented()
            }
        }
        registerActionReceiver(activity)
    }

    private fun registerActionReceiver(a: Activity) {
        if (receiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(ACTION_REWIND)
            addAction(ACTION_FORWARD)
            addAction(ACTION_PLAY)
            addAction(ACTION_PAUSE)
            addAction(ACTION_PREV)
            addAction(ACTION_NEXT)
            addAction(ACTION_CLOSE)
        }
        try {
            if (Build.VERSION.SDK_INT >= 33) {
                // 只接收本应用（含本应用创建的 PendingIntent）发出的广播，防止外部应用伪造播放控制动作。
                a.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("UnspecifiedRegisterReceiverFlag")
                a.registerReceiver(receiver, filter)
            }
            receiverRegistered = true
        } catch (_: Throwable) {
            receiverRegistered = false
        }
    }

    /** 用户按 Home 离开：autoPip 开启时自动进小窗。 */
    fun onUserLeaveHint() {
        if (!autoPip || inPip) return
        val a = activity ?: return
        enter(a, aspectW, aspectH)
    }

    /** 由 MainActivity.onPictureInPictureModeChanged 转发。 */
    fun onPictureInPictureModeChanged(isIn: Boolean) {
        if (inPip == isIn) return
        inPip = isIn
        channel?.invokeMethod("pipChanged", mapOf("inPip" to isIn))
    }

    fun dispose() {
        channel?.setMethodCallHandler(null)
        channel = null
        // 丢弃尚未执行的按钮回调：避免 dispose / 重建后向新引擎误投递旧点击。
        mainHandler.removeCallbacksAndMessages(null)
        val a = activity
        if (receiverRegistered && a != null) {
            try {
                a.unregisterReceiver(receiver)
            } catch (_: Throwable) {
            }
        }
        receiverRegistered = false
        activity = null
        autoPip = false
        actionsEnabled = false
        actionSpecs = emptyList()
        playing = false
        inPip = false
    }

    private fun isSupported(a: Activity): Boolean =
        Build.VERSION.SDK_INT >= 26 &&
            a.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    /** 解析 Dart 下发的按钮列表：动作/图标键只认白名单，且图标必须与动作语义一致。 */
    private fun parseActionSpecs(raw: Any?): List<PipActionSpec> {
        val list = raw as? List<*> ?: return emptyList()
        val out = ArrayList<PipActionSpec>()
        for (item in list) {
            val map = item as? Map<*, *> ?: continue
            val action = map["action"] as? String ?: continue
            val icon = map["icon"] as? String ?: continue
            val label = (map["label"] as? String)?.trim()?.takeIf { it.isNotEmpty() } ?: continue
            val expectedIcon = expectedIconFor(action) ?: continue
            if (icon != expectedIcon) continue
            out.add(PipActionSpec(action, label.take(48), icon))
            if (out.size >= MAX_REMOTE_ACTIONS) break
        }
        return out
    }

    private fun expectedIconFor(action: String): String? = when (action) {
        "rewind" -> "rewind"
        "forward" -> "forward"
        "play" -> "play"
        "pause" -> "pause"
        "prev" -> "prev"
        "next" -> "next"
        else -> null
    }

    /** 兼容旧调用方 / 异常载荷：未携带可用 actions 时按 playing + stepMs 生成核心三键。 */
    private fun fallbackSpecs(): List<PipActionSpec> {
        val seconds = (stepMs / 1000L).coerceAtLeast(1L)
        return listOf(
            PipActionSpec("rewind", "快退 $seconds 秒", "rewind"),
            if (playing) {
                PipActionSpec("pause", "暂停", "pause")
            } else {
                PipActionSpec("play", "播放", "play")
            },
            PipActionSpec("forward", "快进 $seconds 秒", "forward"),
        )
    }

    private fun buildParams(a: Activity): PictureInPictureParams {
        val ratio = (aspectW.toDouble() / aspectH.coerceAtLeast(1)).coerceIn(0.5, 2.39)
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(Rational((ratio * 1000).toInt(), 1000))
        if (actionsEnabled) {
            try {
                val actions = buildActions(a)
                if (actions.isNotEmpty()) {
                    builder.setActions(actions)
                    if (Build.VERSION.SDK_INT >= 33) {
                        // setCloseAction 为 API 33 新增；低于 33 由系统自带关闭按钮负责关闭。
                        builder.setCloseAction(buildCloseAction(a))
                    }
                }
            } catch (_: Throwable) {
                // RemoteAction 构造失败时退回系统默认小窗控件，不影响进入 PIP。
            }
        }
        return builder.build()
    }

    /**
     * 按设备真实上限裁剪按钮：getMaxNumPictureInPictureActions() 保证 >= 3，常见为 3 或 5，
     * 并可能随外接屏等全局配置变化。若设备上限放不下全部（最多 5 个）按钮，只保留核心三键，
     * 避免系统直接截断列表导致快进或播放/暂停丢失。
     */
    private fun visibleSpecs(a: Activity): List<PipActionSpec> {
        val specs = (if (actionSpecs.isEmpty()) fallbackSpecs() else actionSpecs)
            .take(MAX_REMOTE_ACTIONS)
        val limit = try {
            a.getMaxNumPictureInPictureActions()
        } catch (_: Throwable) {
            3
        }.coerceAtLeast(3)
        return if (specs.size <= limit) specs else specs.filter { it.isCore }
    }

    /** 快退/快进小窗按钮图标：双箭头 + 秒数（如「⏪ 10s」），随 seekStepSeconds 动态生成。 */
    private fun seekIconBitmap(forward: Boolean, seconds: Int): Bitmap {
        val size = 144
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            style = Paint.Style.FILL
        }
        // 上半：双箭头（两个三角），指向快退（左）或快进（右）。
        val arrowW = size * 0.16f
        val arrowH = size * 0.30f
        val cy = size * 0.32f
        val dir = if (forward) 1f else -1f
        for (k in 0..1) {
            val cx = size / 2f + dir * ((k - 0.5f) * arrowW * 1.15f)
            val path = Path().apply {
                moveTo(cx + dir * arrowW / 2, cy)
                lineTo(cx - dir * arrowW / 2, cy - arrowH / 2)
                lineTo(cx - dir * arrowW / 2, cy + arrowH / 2)
                close()
            }
            canvas.drawPath(path, paint)
        }
        // 下半：秒数标注（随「快进/快退步长」设置，如 10s/15s/30s）。
        val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = size * 0.30f
            textAlign = Paint.Align.CENTER
            typeface = Typeface.DEFAULT_BOLD
        }
        canvas.drawText("${seconds}s", size / 2f, size * 0.80f, textPaint)
        return bmp
    }

    private fun buildActions(a: Activity): List<RemoteAction> {
        val visible = visibleSpecs(a)
        val seconds = (stepMs / 1000L).coerceAtLeast(1L).toInt()
        return visible.mapNotNull { spec ->
            val action = actionFor(spec.action) ?: return@mapNotNull null
            val icon: Icon = when (spec.icon) {
                "rewind" -> Icon.createWithBitmap(
                    seekIconBitmap(forward = false, seconds = seconds),
                )
                "forward" -> Icon.createWithBitmap(
                    seekIconBitmap(forward = true, seconds = seconds),
                )
                else -> {
                    val iconRes = iconFor(spec.icon) ?: return@mapNotNull null
                    Icon.createWithResource(a, iconRes)
                }
            }
            RemoteAction(
                icon,
                spec.label,
                spec.label,
                actionPendingIntent(a, action, requestCodeFor(spec.action)),
            )
        }.take(MAX_REMOTE_ACTIONS)
    }

    private fun buildCloseAction(a: Activity): RemoteAction = RemoteAction(
        Icon.createWithResource(a, android.R.drawable.ic_menu_close_clear_cancel),
        "关闭小窗",
        "关闭小窗",
        actionPendingIntent(a, ACTION_CLOSE, REQ_CLOSE),
    )

    private fun actionFor(name: String): String? = when (name) {
        "rewind" -> ACTION_REWIND
        "forward" -> ACTION_FORWARD
        "play" -> ACTION_PLAY
        "pause" -> ACTION_PAUSE
        "prev" -> ACTION_PREV
        "next" -> ACTION_NEXT
        else -> null
    }

    private fun iconFor(name: String): Int? = when (name) {
        "rewind" -> android.R.drawable.ic_media_rew
        "forward" -> android.R.drawable.ic_media_ff
        "play" -> android.R.drawable.ic_media_play
        "pause" -> android.R.drawable.ic_media_pause
        "prev" -> android.R.drawable.ic_media_previous
        "next" -> android.R.drawable.ic_media_next
        else -> null
    }

    private fun requestCodeFor(name: String): Int = when (name) {
        "rewind" -> REQ_REWIND
        "forward" -> REQ_FORWARD
        "play" -> REQ_PLAY
        "pause" -> REQ_PAUSE
        "prev" -> REQ_PREV
        "next" -> REQ_NEXT
        else -> REQ_REWIND
    }

    private fun actionPendingIntent(a: Activity, action: String, requestCode: Int): PendingIntent {
        val intent = Intent(action).setPackage(a.packageName)
        return PendingIntent.getBroadcast(
            a,
            requestCode,
            intent,
            // 已显式指定 action + 包名，系统无需回填任何字段：使用 IMMUTABLE（API 31+ 必须声明可变性）。
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun updateParams(a: Activity) {
        if (Build.VERSION.SDK_INT < 26) return
        try {
            a.setPictureInPictureParams(buildParams(a))
        } catch (_: Throwable) {
        }
    }

    private fun enter(a: Activity, w: Int, h: Int): Boolean {
        if (!isSupported(a)) return false
        return try {
            a.enterPictureInPictureMode(buildParams(a))
        } catch (_: Throwable) {
            false
        }
    }
}
