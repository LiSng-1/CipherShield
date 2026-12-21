package com.ciphershield.app

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.LinkedHashSet
import java.util.concurrent.Executors

/**
 * 系统集成桥（MethodChannel "cbx/system"），Dart 侧见 lib/bridge/system_bridge.dart。
 *
 * 负责两类系统入口事件，先挂在内存里，等 Dart 调 `takePending` 一次性取走（随后清空）：
 * - 系统分享：ACTION_SEND（单个 EXTRA_STREAM Uri）/ ACTION_SEND_MULTIPLE（Uri 列表）；
 * - 快捷设置磁贴「立即锁定」：Intent 布尔 extra [EXTRA_LOCK_REQUESTED]=true。
 *
 * `takePending` 返回：
 *   {
 *     "lockRequested": Boolean,
 *     "sharedUris": List<Map<String, Any?>>,
 *   }
 * 每项为 {uri, name, mime, size}：uri 为 content:// 字符串；name/size 尽力查询
 * OpenableColumns（失败回退 uri.lastPathSegment / 0）；mime 取 contentResolver.getType（失败 ""）。
 * 不读取文件内容、不申请任何权限（读 Uri 用系统随 Intent 下发的临时读权限）。
 *
 * MainActivity 接线（首次 intent 必须在 configureFlutterEngine 里转发，此时 intent 即
 * activity.intent；onNewIntent 时转发新 intent，并 setIntent）：
 *
 *   // 属性
 *   private var systemChannel: SystemChannel? = null
 *
 *   // configureFlutterEngine(...) 末尾：
 *   systemChannel?.dispose()
 *   systemChannel = SystemChannel(this, flutterEngine.dartExecutor.binaryMessenger)
 *   systemChannel?.handleIntent(intent)
 *
 *   // onNewIntent：
 *   override fun onNewIntent(intent: Intent) {
 *       super.onNewIntent(intent)
 *       setIntent(intent)
 *       systemChannel?.handleIntent(intent)
 *   }
 *
 *   // onDestroy：
 *   systemChannel?.dispose()
 *   systemChannel = null
 *
 * handleIntent 建议在主线程调用（Activity 回调本身就在主线程）；元数据查询会同步执行。
 * 若 Dart 订阅了 SystemBridge.pendingEvents，入队后会经同一通道回调 "pendingChanged"
 * （仅提醒，不带数据、不消费）；未订阅/通道缺失时静默忽略。
 */
class SystemChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, CHANNEL)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val stateLock = Any()
    private val metaExecutor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "cbx-share-meta").apply { isDaemon = true }
    }
    private var pendingLockRequested = false
    private val pendingSharedUris = ArrayList<Map<String, Any?>>()
    private var lastHandledIntent: Intent? = null

    @Volatile
    private var disposed = false

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "takePending" -> result.success(takePending())
                else -> result.notImplemented()
            }
        }
    }

    /**
     * 解析并挂起一个 Activity intent（首次传 activity.intent，之后传 onNewIntent 的新 intent）。
     * 非 SEND/SEND_MULTIPLE 且不带 [EXTRA_LOCK_REQUESTED] 的 intent 直接忽略。
     * 同一个 Intent 对象只消费一次（幂等，防止 configure 重入时重复入队）；新事件由系统以新
     * Intent 对象投递。任何异常都被吞掉，不会向 Activity 生命周期抛异常。
     */
    fun handleIntent(intent: Intent?) {
        if (intent == null) return
        synchronized(stateLock) {
            if (disposed || intent === lastHandledIntent) return
            lastHandledIntent = intent
        }

        var lockRequested = false
        try {
            lockRequested = intent.getBooleanExtra(EXTRA_LOCK_REQUESTED, false)
        } catch (_: Exception) {
            // 异常/恶意 Intent（extra 类型不对、BadParcelableException 等）：保留默认 false。
        }
        val sharedUris = collectSharedUris(intent)
        if (!lockRequested && sharedUris.isEmpty()) return

        if (lockRequested) {
            synchronized(stateLock) {
                if (disposed) return
                pendingLockRequested = true
            }
            notifyPendingChanged()
        }
        if (sharedUris.isNotEmpty()) {
            // Metadata queries are provider IPC and can be slow for cloud/multiple shares.
            // Resolve off the UI thread, then publish the complete batch and notify Dart.
            try {
                metaExecutor.execute {
                    val items = sharedUris.map { describe(it) }
                    var accepted = false
                    synchronized(stateLock) {
                        if (!disposed) {
                            pendingSharedUris.addAll(items)
                            accepted = true
                        }
                    }
                    if (accepted) notifyPendingChanged()
                }
            } catch (_: Throwable) {
                // Channel disposed during engine teardown; ignore late intent.
            }
        }
    }

    /**
     * Dart 来取：返回此刻快照，并清空 lockRequested / sharedUris（取走即消费，避免重复锁屏
     * 或重复导入）。必须在主线程（MethodChannel handler 本身即在主线程）调用。
     */
    fun takePending(): Map<String, Any?> = synchronized(stateLock) {
        val snapshot: Map<String, Any?> = mapOf(
            "lockRequested" to pendingLockRequested,
            "sharedUris" to pendingSharedUris.toList(),
        )
        pendingLockRequested = false
        pendingSharedUris.clear()
        snapshot
    }

    /** 移除通道 handler 并丢弃尚未取走的事件；幂等。configure 重入前 / onDestroy 调用。 */
    fun dispose() {
        synchronized(stateLock) {
            if (disposed) return
            disposed = true
            pendingLockRequested = false
            pendingSharedUris.clear()
            lastHandledIntent = null
        }
        metaExecutor.shutdownNow()
        try {
            channel.setMethodCallHandler(null)
        } catch (_: Throwable) {
            // 引擎已销毁等：忽略。
        }
    }

    // ------------------------- Intent 解析 -------------------------

    /**
     * 兼容各种分享方：标准 EXTRA_STREAM（单个/列表）、ClipData、data URI 都可能单独出现。
     * 去重后统一在后台解析显示名/MIME/大小，避免主线程被 ContentProvider IPC 卡住。
     */
    private fun collectSharedUris(intent: Intent): List<Uri> {
        val out = LinkedHashSet<Uri>()
        val action = intent.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) {
            return emptyList()
        }
        if (action == Intent.ACTION_SEND_MULTIPLE) {
            try {
                out.addAll(readMultipleStreams(intent))
            } catch (_: Throwable) {
            }
        }
        try {
            readSingleStream(intent)?.let { out.add(it) }
        } catch (_: Throwable) {
        }
        if (out.isEmpty()) {
            // 部分分享方只把列表塞进 ACTION_SEND / 或类型不严格匹配 EXTRA_STREAM。
            try {
                out.addAll(readMultipleStreams(intent))
            } catch (_: Throwable) {
            }
        }
        if (out.isEmpty()) {
            // 不同厂商 / am 调试会把 EXTRA_STREAM 传成 Uri、Uri[]、ArrayList 甚至字符串。
            // 类型安全 overload 取不到时再按原始 Bundle 值做温和兜底，避免放过分享。
            try {
                when (val raw = intent.extras?.get(Intent.EXTRA_STREAM)) {
                    is Uri -> out.add(raw)
                    is String -> if (raw.startsWith("content://") || raw.startsWith("file://")) {
                        out.add(Uri.parse(raw))
                    }
                    is Array<*> -> for (item in raw) {
                        if (item is Uri) out.add(item)
                    }
                    is Iterable<*> -> for (item in raw) {
                        if (item is Uri) out.add(item)
                    }
                }
            } catch (_: Throwable) {
            }
        }
        try {
            val clip = intent.clipData
            if (clip != null) {
                for (i in 0 until clip.itemCount) {
                    clip.getItemAt(i).uri?.let { out.add(it) }
                }
            }
        } catch (_: Throwable) {
        }
        try {
            val dataUri = intent.data
            if (dataUri != null && dataUri.scheme == "content") out.add(dataUri)
        } catch (_: Throwable) {
        }
        return out.toList()
    }

    /** ACTION_SEND 的单个 EXTRA_STREAM Uri；API 33+ 用带 Class 的类型安全重载。 */
    @Suppress("DEPRECATION")
    private fun readSingleStream(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
        }

    /** ACTION_SEND_MULTIPLE 的 EXTRA_STREAM Uri 列表；API 33+ 用带 Class 的类型安全重载。 */
    @Suppress("DEPRECATION")
    private fun readMultipleStreams(intent: Intent): List<Uri> {
        val list: ArrayList<Uri>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
        }
        return list?.filterNotNull() ?: emptyList()
    }

    /**
     * 构造共享项 {uri, name, mime, size}。只查 ContentResolver 元数据，不打开流、不读内容；
     * 没有临时读权限（SecurityException）或任何查询异常都回退 uri.lastPathSegment / "" / 0。
     */
    private fun describe(uri: Uri): Map<String, Any?> {
        var name: String? = null
        var size: Long? = null
        try {
            val projection = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
            activity.contentResolver.query(uri, projection, null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameColumn = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (nameColumn >= 0 && !cursor.isNull(nameColumn)) {
                        name = cursor.getString(nameColumn)
                    }
                    val sizeColumn = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (sizeColumn >= 0 && !cursor.isNull(sizeColumn)) {
                        size = cursor.getLong(sizeColumn)
                    }
                }
            }
        } catch (_: Exception) {
            // SecurityException（未授予临时读权限）/ 远程 provider 失败：保留兜底值。
        }
        val mime = try {
            activity.contentResolver.getType(uri)
        } catch (_: Exception) {
            null
        }
        val fallbackName = uri.lastPathSegment?.takeIf { it.isNotBlank() } ?: uri.toString()
        return mapOf(
            "uri" to uri.toString(),
            "name" to (name?.takeIf { it.isNotBlank() } ?: fallbackName),
            "mime" to (mime ?: ""),
            "size" to (size?.takeIf { it >= 0L } ?: 0L),
        )
    }

    // ------------------------- Dart 通知（可选） -------------------------

    /** 入队后提醒 Dart 拉取；Dart 未订阅 pendingEvents 时不会注册 handler，这里静默忽略。 */
    private fun notifyPendingChanged() {
        val notify = Runnable {
            if (disposed) return@Runnable
            try {
                channel.invokeMethod("pendingChanged", null)
            } catch (_: Throwable) {
                // Dart 未挂 handler / 引擎已销毁：忽略；启动/resumed 时主动 takePending 仍可取到。
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) notify.run() else mainHandler.post(notify)
    }

    companion object {
        private const val CHANNEL = "cbx/system"

        /** 快捷设置磁贴 -> MainActivity 的自定义布尔 extra；缺省/类型错误按 false。 */
        const val EXTRA_LOCK_REQUESTED = "cbx_lock_requested"
    }
}
