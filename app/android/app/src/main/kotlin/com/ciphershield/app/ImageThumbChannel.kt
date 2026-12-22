package com.ciphershield.app

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * 批量导入的图片缩略图原生解码（cbx/image_thumb）。
 *
 * 入参 {bytes, maxPx}；返回 {width, height, jpeg}：
 * - width/height 是应用 EXIF 方向后的完整原图尺寸（用于查看器宽高比/信息）；
 * - jpeg 是长边不超过 maxPx 的缩略图（质量 80，与旧纯 Dart 实现同规格）。
 * 使用 inSampleSize 先采样再缩放，避免批量 12MP 照片时逐张整幅解码占满 CPU。
 * 明文只在内存中处理，不写临时文件；任何失败都回 error，由 Dart 回退旧路径。
 */
object ImageThumbChannel {
    private const val CHANNEL = "cbx/image_thumb"
    private val decoder = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    fun register(engine: FlutterEngine) {
        val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler { call, result ->
            val bytes = call.argument<ByteArray>("bytes")
            when (call.method) {
                // 批量缩略图：长边 <= maxPx 的 JPEG（质量 80）。
                "makeThumbnail" -> {
                    val maxPx = call.argument<Number>("maxPx")?.toInt() ?: 512
                    if (bytes == null || bytes.isEmpty() || maxPx <= 0) {
                        result.error("arg", "bytes/maxPx required", null)
                        return@setMethodCallHandler
                    }
                    // 解码/缩放/JPEG 编码放到单线程后台队列，避免每张图阻塞 Flutter UI 线程。
                    // Dart 侧逐张 await，天然串行，内存峰值只有一张采样后的 Bitmap。
                    decoder.execute {
                        try {
                            val value = makeThumbnail(bytes, maxPx.coerceIn(16, 4096))
                            mainHandler.post { result.success(value) }
                        } catch (e: Throwable) {
                            // OOM / 损坏图片 / 不支持的编码：Dart 侧回退纯 Dart（仍可能跳过缩略图）。
                            val name = e.javaClass.simpleName
                            mainHandler.post { result.error("decode", name, null) }
                        }
                    }
                }
                // 查看器全尺寸解码：按 maxW×maxH 包围盒不放大地等比缩放（质量 92）。
                // 用于 HEIC/HEIF 等 Dart 侧引擎无法直接解码的格式，返回可直接显示的位图。
                "decodeFull" -> {
                    val maxW = call.argument<Number>("maxW")?.toInt() ?: 0
                    val maxH = call.argument<Number>("maxH")?.toInt() ?: 0
                    if (bytes == null || bytes.isEmpty() || maxW <= 0 || maxH <= 0) {
                        result.error("arg", "bytes/maxW/maxH required", null)
                        return@setMethodCallHandler
                    }
                    decoder.execute {
                        try {
                            val value = decodeFull(bytes, maxW, maxH)
                            mainHandler.post { result.success(value) }
                        } catch (e: Throwable) {
                            val name = e.javaClass.simpleName
                            mainHandler.post { result.error("decode", name, null) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    /**
     * 查看器用的全尺寸（包围盒内）解码：BitmapFactory 原生支持 HEIF/HEIC。
     * 返回 {width, height, jpeg}：
     * - width/height 是应用 EXIF 方向后的完整原图尺寸（供查看器宽高比/信息使用）；
     * - jpeg 是不放大、等比缩进 maxW×maxH 包围盒后的位图（质量 92）。
     */
    private fun decodeFull(bytes: ByteArray, maxW: Int, maxH: Int): Map<String, Any?> {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
            throw IllegalArgumentException("not a decodable image")
        }
        val orientation = readOrientation(bytes)
        val swaps = orientation in 5..8
        val fullWidth = if (swaps) bounds.outHeight else bounds.outWidth
        val fullHeight = if (swaps) bounds.outWidth else bounds.outHeight

        // 等比缩进包围盒（不放大）：取宽高两个方向缩放比的较小值。
        val scale = minOf(
            maxW.toFloat() / fullWidth.toFloat(),
            maxH.toFloat() / fullHeight.toFloat(),
            1f,
        )
        val targetW = max(1, (fullWidth * scale).roundToInt())
        val targetH = max(1, (fullHeight * scale).roundToInt())

        // 采样到仍不小于目标长边的最小 2 的幂，之后只需一次高质量缩放。
        var sample = 1
        val longSide = max(bounds.outWidth, bounds.outHeight)
        val targetLong = max(targetW, targetH)
        while (longSide / (sample * 2) >= targetLong) sample *= 2

        val decoded = BitmapFactory.decodeByteArray(
            bytes,
            0,
            bytes.size,
            BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = Bitmap.Config.ARGB_8888
            },
        ) ?: throw IllegalStateException("decode returned null")
        var current = applyOrientation(decoded, orientation)
        if (current !== decoded) decoded.recycle()
        try {
            if (current.width != targetW || current.height != targetH) {
                val scaled = Bitmap.createScaledBitmap(current, targetW, targetH, true)
                if (scaled !== current) {
                    current.recycle()
                    current = scaled
                }
            }
            val out = ByteArrayOutputStream(64 * 1024)
            if (!current.compress(Bitmap.CompressFormat.JPEG, 92, out)) {
                throw IllegalStateException("jpeg encode failed")
            }
            return mapOf(
                "width" to fullWidth,
                "height" to fullHeight,
                "jpeg" to out.toByteArray(),
            )
        } finally {
            current.recycle()
        }
    }

    private fun makeThumbnail(bytes: ByteArray, maxPx: Int): Map<String, Any?> {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
            throw IllegalArgumentException("not a decodable image")
        }
        val orientation = readOrientation(bytes)
        val swaps = orientation in 5..8
        val fullWidth = if (swaps) bounds.outHeight else bounds.outWidth
        val fullHeight = if (swaps) bounds.outWidth else bounds.outHeight

        // 采样到长边仍 >= maxPx 的最小 2 的幂，之后只需要一次高质量缩放。
        var sample = 1
        val longSide = max(bounds.outWidth, bounds.outHeight)
        while (longSide / (sample * 2) >= maxPx) sample *= 2

        val decoded = BitmapFactory.decodeByteArray(
            bytes,
            0,
            bytes.size,
            BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = Bitmap.Config.ARGB_8888
            },
        ) ?: throw IllegalStateException("decode returned null")
        var current = applyOrientation(decoded, orientation)
        if (current !== decoded) decoded.recycle()
        try {
            val w = current.width
            val h = current.height
            val longest = max(w, h)
            if (longest > maxPx) {
                val scale = maxPx.toFloat() / longest.toFloat()
                val nw = max(1, (w * scale).roundToInt())
                val nh = max(1, (h * scale).roundToInt())
                val scaled = Bitmap.createScaledBitmap(current, nw, nh, true)
                if (scaled !== current) {
                    current.recycle()
                    current = scaled
                }
            }
            val out = ByteArrayOutputStream(64 * 1024)
            if (!current.compress(Bitmap.CompressFormat.JPEG, 80, out)) {
                throw IllegalStateException("jpeg encode failed")
            }
            return mapOf(
                "width" to fullWidth,
                "height" to fullHeight,
                "jpeg" to out.toByteArray(),
            )
        } finally {
            current.recycle()
        }
    }

    private fun readOrientation(bytes: ByteArray): Int {
        return try {
            ExifInterface(bytes.inputStream()).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
        } catch (_: Throwable) {
            ExifInterface.ORIENTATION_NORMAL
        }
    }

    /** 对应旧实现 img.bakeOrientation：2..8 的翻转/旋转全部还原为正方向。 */
    private fun applyOrientation(src: Bitmap, orientation: Int): Bitmap {
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.setScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.setRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.setRotate(270f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.setRotate(270f)
            else -> return src
        }
        val rotated = Bitmap.createBitmap(src, 0, 0, src.width, src.height, matrix, true)
        return rotated
    }
}
