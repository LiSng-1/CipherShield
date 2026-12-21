package com.ciphershield.app

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.net.URI
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * C11 视频真帧缩略图桥（MethodChannel "cbx/video_thumb"）。
 *
 * 导入后 Dart 侧经 Rust loopback（http://127.0.0.1:<port>/<token>）把解密流交给本通道；
 * 本通道在后台线程用 [MediaMetadataRetriever] 解出代表帧，等比缩放到 maxWidth 宽后
 * 编码为 JPEG（默认 quality 80），返回 Map{bytes,width,height}（width/height 为抽出帧
 * 缩放前的像素尺寸）。只接受 127.0.0.1 回环 HTTP 地址（防任意网络访问）；无有效帧、
 * 不支持的编码、非法 URL、超时或任意异常一律 result.success(null)，Dart 侧静默跳过
 * 缩略图（条目照常入库，不抛异常）。
 *
 * MainActivity.configureFlutterEngine 接线（一行）：
 *   VideoThumbChannel.register(flutterEngine)
 */
object VideoThumbChannel {
    private const val CHANNEL = "cbx/video_thumb"
    private const val DEFAULT_MAX_WIDTH = 512
    private const val MAX_MAX_WIDTH = 2048
    private const val DEFAULT_QUALITY = 80
    private const val TIMEOUT_MS = 20_000L

    private val mainHandler = Handler(Looper.getMainLooper())

    // 抽帧会阻塞（HTTP 读取 + 解码），必须在后台线程执行；缓存线程池让多个请求互不阻塞。
    private val executor: ExecutorService = Executors.newCachedThreadPool { runnable ->
        Thread(runnable, "cbx-video-thumb").apply { isDaemon = true }
    }

    /** 供 MainActivity.configureFlutterEngine 调用：挂载 "cbx/video_thumb" 通道。 */
    @JvmStatic
    fun register(engine: FlutterEngine) {
        register(engine.dartExecutor.binaryMessenger)
    }

    @JvmStatic
    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "extractFrame" -> extractFrameCall(call, result)
                else -> result.notImplemented()
            }
        }
    }

    /**
     * 参数：{url: String, maxWidth: Int?, quality: Int?}
     * 成功：result.success({bytes: ByteArray(JPEG), width: Int, height: Int})
     * 非法 URL / 无有效帧 / 超时 / 任意异常：result.success(null)
     *
     * 解码在 executor 线程执行；回调与超时都经 mainHandler 回主线程，并用 AtomicBoolean
     * 保证 result 只被调用一次（超时后迟到的结果直接丢弃）。
     */
    private fun extractFrameCall(call: MethodCall, result: MethodChannel.Result) {
        val rawUrl = call.argument<String>("url")
        if (rawUrl == null || rawUrl.isEmpty() || !isLoopbackHttpUrl(rawUrl)) {
            result.success(null)
            return
        }
        val url: String = rawUrl
        val maxWidth = (call.argument<Number>("maxWidth")?.toInt() ?: DEFAULT_MAX_WIDTH)
            .coerceIn(16, MAX_MAX_WIDTH)
        val quality = (call.argument<Number>("quality")?.toInt() ?: DEFAULT_QUALITY).coerceIn(1, 100)
        val answered = AtomicBoolean(false)
        val future: Future<*> = try {
            executor.submit(Runnable {
                val payload: Map<String, Any?>? = try {
                    extractFrame(url, maxWidth, quality)
                } catch (_: Throwable) {
                    null
                }
                mainHandler.post {
                    if (answered.compareAndSet(false, true)) {
                        result.success(payload)
                    }
                }
            })
        } catch (_: Throwable) {
            // 线程池不可用（极端情况）：视为抽帧失败，由 Dart 侧跳过该条。
            if (answered.compareAndSet(false, true)) result.success(null)
            return
        }
        mainHandler.postDelayed({
            if (answered.compareAndSet(false, true)) {
                try {
                    future.cancel(true)
                } catch (_: Throwable) {
                }
                result.success(null)
            }
        }, TIMEOUT_MS)
    }

    /** 只放行形如 http://127.0.0.1:<port>/<token> 的 loopback HTTP URL（拒绝 userinfo/其它主机）。 */
    private fun isLoopbackHttpUrl(url: String): Boolean {
        return try {
            val uri = URI(url)
            uri.scheme == "http" &&
                uri.host == "127.0.0.1" &&
                uri.userInfo == null &&
                uri.port in 1..65535
        } catch (_: Throwable) {
            false
        }
    }

    /**
     * 在后台线程执行：取代表帧（-1 无时间点；不可用时回退 0 首帧）→ 等比缩到 maxWidth →
     * JPEG 压缩。Bitmap / retriever 在 finally 中全部释放；失败返回 null，不抛。
     */
    private fun extractFrame(url: String, maxWidth: Int, quality: Int): Map<String, Any?>? {
        val retriever = MediaMetadataRetriever()
        var source: Bitmap? = null
        var scaled: Bitmap? = null
        try {
            retriever.setDataSource(url, emptyMap<String, String>())
            val frame: Bitmap =
                retriever.getFrameAtTime(-1L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    ?: retriever.getFrameAtTime(0L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    ?: return null
            source = frame
            val srcW = frame.width
            val srcH = frame.height
            if (srcW <= 0 || srcH <= 0) return null
            val out: Bitmap
            if (srcW > maxWidth) {
                val dstH = max(1, (srcH.toDouble() * maxWidth.toDouble() / srcW.toDouble()).roundToInt())
                val resized = Bitmap.createScaledBitmap(frame, maxWidth, dstH, true)
                if (resized !== frame) scaled = resized
                out = resized
            } else {
                out = frame
            }
            val bos = ByteArrayOutputStream()
            if (!out.compress(Bitmap.CompressFormat.JPEG, quality, bos)) return null
            val jpeg = bos.toByteArray()
            if (jpeg.isEmpty()) return null
            return mapOf<String, Any?>("bytes" to jpeg, "width" to srcW, "height" to srcH)
        } catch (_: Throwable) {
            return null
        } finally {
            val s = scaled
            if (s != null && s !== source) {
                try {
                    s.recycle()
                } catch (_: Throwable) {
                }
            }
            val f = source
            if (f != null) {
                try {
                    f.recycle()
                } catch (_: Throwable) {
                }
            }
            try {
                retriever.release()
            } catch (_: Throwable) {
            }
        }
    }
}
