package com.ciphershield.app

import android.content.ComponentName
import android.content.ContentUris
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Log
import android.view.inputmethod.InputMethodManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong

/**
 * SAF（Storage Access Framework）桥：ACTION_OPEN_DOCUMENT_TREE 目录选择、
 * DocumentsContract 递归列举、按文档 Uri 读取字节（整读或分块流式）。
 * 不需要任何存储权限（零权限导入路径）。
 */
class MainActivity : FlutterActivity() {
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var securityChannel: SecurityChannel? = null
    private var systemChannel: SystemChannel? = null
    private var permissionChannel: PermissionChannel? = null
    private var securityPostureChannel: SecurityPostureChannel? = null
    private var environmentCheckChannel: EnvironmentCheckChannel? = null
    private var mediaChannel: MediaChannel? = null
    private var biometricChannel: BiometricChannel? = null
    private var vaultHardwareChannel: VaultKeyProtectionChannel? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingCreateResult: MethodChannel.Result? = null
    private var pendingDeleteResult: MethodChannel.Result? = null
    // 系统删除确认状态机（MediaStore.createDeleteRequest 批量确认）：
    // batch = 本批原始 URI，approved = 用户确认后已删除的原始 URI。
    private var pendingDeleteApproved: MutableList<String> = mutableListOf()
    private var pendingDeleteBatch: List<String> = emptyList()
    private var pendingDeleteTargets: Map<String, Uri> = emptyMap()
    private var pendingDeleteTotal = 0
    private var pendingDeleteLaunched = false
    private var pendingDeleteUserApproved = false
    // 流式读取句柄（openRead -> readChunk* -> closeRead），仅 ioExecutor 线程访问
    private val readStreams = ConcurrentHashMap<Long, InputStream>()
    private val nextReadId = AtomicLong(1)
    // 流式导出写入句柄（openWrite -> writeChunk* -> closeWrite），仅 ioExecutor 线程访问
    private val writeStreams = ConcurrentHashMap<Long, OutputStream>()
    private val nextWriteId = AtomicLong(1)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cbx/saf").setMethodCallHandler { call, result ->
            when (call.method) {
                "pickDirectory" -> {
                    if (pendingPickResult != null) {
                        result.error("busy", "picker already open", null)
                        return@setMethodCallHandler
                    }
                    pendingPickResult = result
                    try {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                            .addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                            )
                        startActivityForResult(intent, REQ_PICK_DIR)
                    } catch (e: Exception) {
                        pendingPickResult = null
                        result.error("unavailable", e.message, null)
                    }
                }
                // 多选文件（B1 基线补齐）：ACTION_OPEN_DOCUMENT，零权限。
                // mimeTypes 为空 = 全类型；multiple 默认 true。
                "pickFiles" -> {
                    if (pendingPickResult != null) {
                        result.error("busy", "picker already open", null)
                        return@setMethodCallHandler
                    }
                    pendingPickResult = result
                    try {
                        val mimeTypes = call.argument<List<String>>("mimeTypes")
                        val multiple = call.argument<Boolean>("multiple") ?: true
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
                            .addCategory(Intent.CATEGORY_OPENABLE)
                            .setType("*/*")
                            // 同时请求写授权：导入完成后用户选择「删除原文件」时可真正删除。
                            .addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                            )
                        if (!mimeTypes.isNullOrEmpty()) {
                            intent.putExtra(Intent.EXTRA_MIME_TYPES, mimeTypes.toTypedArray())
                        }
                        if (multiple) intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                        startActivityForResult(intent, REQ_PICK_FILES)
                    } catch (e: Exception) {
                        pendingPickResult = null
                        result.error("unavailable", e.message, null)
                    }
                }
                // 系统照片选择器（Photo Picker）：API 33+ 原生 ACTION_PICK_IMAGES，
                // 不设 type = 图片+视频通选（AOSP MediaProvider 默认行为，组合 "image/* video/*" 不受支持）；
                // 多选上限用系统 getPickImagesMaxLimit()。API < 33 降级为 OPEN_DOCUMENT 多选。
                // 两条路径均零权限；URI 读授权仅在本次会话有效（选择后立即导入，不 takePersistable）。
                "pickMedia" -> {
                    if (pendingPickResult != null) {
                        result.error("busy", "picker already open", null)
                        return@setMethodCallHandler
                    }
                    pendingPickResult = result
                    try {
                        val intent: Intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            Intent(MediaStore.ACTION_PICK_IMAGES)
                                .putExtra(
                                    MediaStore.EXTRA_PICK_IMAGES_MAX,
                                    MediaStore.getPickImagesMaxLimit()
                                )
                        } else {
                            Intent(Intent.ACTION_OPEN_DOCUMENT)
                                .addCategory(Intent.CATEGORY_OPENABLE)
                                .setType("*/*")
                                .putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "video/*"))
                                .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                        }
                        // Photo Picker 只授予读权限；旧系统的 OPEN_DOCUMENT 降级路径可请求写授权。
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                            intent.addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                            )
                        } else {
                            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        startActivityForResult(intent, REQ_PICK_MEDIA)
                    } catch (e: Exception) {
                        pendingPickResult = null
                        result.error("unavailable", e.message, null)
                    }
                }
                "listTree" -> {
                    val uri = call.argument<String>("uri")
                    if (uri == null) result.error("arg", "uri required", null)
                    else runAsync(result) { listTree(Uri.parse(uri)) }
                }
                "readFile" -> {
                    val uri = call.argument<String>("uri")
                    if (uri == null) result.error("arg", "uri required", null)
                    else runAsync(result) { readFile(Uri.parse(uri)) }
                }
                "openRead" -> {
                    val uri = call.argument<String>("uri")
                    if (uri == null) result.error("arg", "uri required", null)
                    else runAsync(result) { openRead(Uri.parse(uri)) }
                }
                "readChunk" -> {
                    // Dart 小整数解码为 Integer、大整数为 Long，统一按 Number 读取
                    val handle = call.argument<Number>("handle")?.toLong()
                    val maxBytes = call.argument<Number>("maxBytes")?.toInt()
                    if (handle == null || maxBytes == null) result.error("arg", "handle/maxBytes required", null)
                    else runAsync(result) { readChunk(handle, maxBytes) }
                }
                "closeRead" -> {
                    val handle = call.argument<Number>("handle")?.toLong()
                    if (handle == null) result.error("arg", "handle required", null)
                    // closeRead 返回 Unit；必须以 null 回传，原样回传 Unit 会让
                    // StandardMessageCodec 抛 IllegalArgumentException 崩主线程。
                    else runAsync(result) { closeRead(handle); null }
                }
                "deleteUri" -> {
                    val uri = call.argument<String>("uri")
                    if (uri == null) result.error("arg", "uri required", null)
                    else runAsync(result) { deleteUri(Uri.parse(uri)) }
                }
                // Android 11+：Photo Picker / 只读媒体 URI 通过系统删除确认批量删除。
                // 旧的 deleteUri 只适用于已拥有写授权的 DocumentProvider；媒体 URI 直接删会被拒。
                // MediaProvider / DownloadProvider 文档 URI（document/video:123、msf:45 等）
                // 先转回 MediaStore URI 再请求确认，否则请求不会发起、系统确认框根本不会弹出。
                "deleteMediaWithConsent" -> handleDeleteConsent(call, result)
                // 加密导出：ACTION_CREATE_DOCUMENT 让用户选保存位置 → openWrite/writeChunk/closeWrite 流式写明文。
                "createDocument" -> {
                    if (pendingCreateResult != null) {
                        result.error("busy", "create document picker already open", null)
                        return@setMethodCallHandler
                    }
                    val name = call.argument<String>("fileName")
                    val mime = call.argument<String>("mime") ?: "application/octet-stream"
                    if (name.isNullOrBlank()) {
                        result.error("arg", "fileName required", null)
                        return@setMethodCallHandler
                    }
                    pendingCreateResult = result
                    try {
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
                            .addCategory(Intent.CATEGORY_OPENABLE)
                            .setType(mime)
                            .putExtra(Intent.EXTRA_TITLE, name)
                            .addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                            )
                        startActivityForResult(intent, REQ_CREATE_DOC)
                    } catch (e: Exception) {
                        pendingCreateResult = null
                        result.error("unavailable", e.message, null)
                    }
                }
                "openWrite" -> {
                    val uri = call.argument<String>("uri")
                    if (uri == null) result.error("arg", "uri required", null)
                    else runAsync(result) { openWrite(Uri.parse(uri)) }
                }
                "writeChunk" -> {
                    val handle = call.argument<Number>("handle")?.toLong()
                    val bytes = call.argument<ByteArray>("bytes")
                    if (handle == null || bytes == null) {
                        result.error("arg", "handle/bytes required", null)
                    } else {
                        runAsync(result) {
                            writeChunk(handle, bytes)
                            null
                        }
                    }
                }
                "closeWrite" -> {
                    val handle = call.argument<Number>("handle")?.toLong()
                    if (handle == null) result.error("arg", "handle required", null)
                    else runAsync(result) {
                        closeWrite(handle)
                        null
                    }
                }
                else -> result.notImplemented()
            }
        }

        // APK 完整性自校验（PoC，docs/02 §7.8）：独立通道，不动上面 SAF 行为。
        // verify 在 IO 线程重算哈希；结果交 Dart 侧 TamperStrike 做确凿类决策。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cbx/integrity").setMethodCallHandler { call, result ->
            when (call.method) {
                "verify" -> runAsync(result) { IntegrityChecker.verify(applicationContext) }
                else -> result.notImplemented()
            }
        }

        // F5/F6 亮度/音量桥（窗口级亮度 + STREAM_MUSIC 音量，零权限零依赖）
        DisplayChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)

        // 输入法检测/切换桥（密码输入须用手机自带输入法，见 lib/security/ime_guard.dart）
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cbx/ime").setMethodCallHandler { call, result ->
            when (call.method) {
                "currentIme" -> runAsync(result) { currentIme() }
                "switchToSystemIme" -> runAsync(result) { switchToSystemIme() }
                "showImePicker" -> runAsync(result) { showImePicker() }
                "openImeSettings" -> runAsync(result) { openImeSettings() }
                else -> result.notImplemented()
            }
        }

        // 安全桥（cbx/security）：FLAG_SECURE、伪装壳 alias、接近感应、被动环境检测。
        // configureFlutterEngine 可能重入（activity/engine 重建）：先释放旧实例，避免传感器/通道泄漏。
        securityChannel?.dispose()
        securityChannel = SecurityChannel(this, flutterEngine.dartExecutor.binaryMessenger)

        // 系统集成桥（cbx/system）：快捷设置磁贴锁定请求 + SEND/SEND_MULTIPLE 分享接收。
        systemChannel?.dispose()
        systemChannel = SystemChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        systemChannel?.handleIntent(intent)
        // 主动权限中心：仅查询状态；系统授权弹窗只在用户点击权限列表按钮后由 Dart 触发。
        permissionChannel?.dispose()
        permissionChannel = PermissionChannel(this, flutterEngine.dartExecutor.binaryMessenger)

        // 设备安全姿态（cbx/security_posture）：只读评分数据（锁屏/加密/调试/root 迹象）。
        securityPostureChannel?.dispose()
        securityPostureChannel = SecurityPostureChannel(this, flutterEngine)
        // 环境检测桥（设置页「环境检测」手动深度检测：root 工具/管理器/属性/主动探测）。
        environmentCheckChannel?.dispose()
        environmentCheckChannel = EnvironmentCheckChannel(
            this,
            flutterEngine.dartExecutor.binaryMessenger,
        )

        // 视频真帧缩略图桥（cbx/video_thumb）：导入后经 loopback 抽帧。
        VideoThumbChannel.register(flutterEngine)
        // 批量图片导入缩略图：系统按采样率解码 + EXIF 方向校正。
        ImageThumbChannel.register(flutterEngine)

        // 画中画桥（cbx/pip）：桌面离开自动小窗 / 手动小窗；MainActivity 生命周期回调转发。
        PipChannel.dispose()
        PipChannel.register(this, flutterEngine)

        // 通知栏媒体控制（cbx/media）：MediaSession + MediaStyle 通知。
        mediaChannel?.dispose()
        mediaChannel = MediaChannel(this, flutterEngine)

        // 响度增强（cbx/audio）：ExoPlayer audioSessionId + LoudnessEnhancer。
        AudioChannel.dispose()
        AudioChannel.register(this, flutterEngine)

        // 生物识别会话内二次确认（cbx/biometric）：导出/永久删除前 BiometricPrompt。
        biometricChannel?.dispose()
        biometricChannel = BiometricChannel(this, flutterEngine)

        // 主密钥硬件绑定（cbx/vault-hw）：Keystore AES-256-GCM 包裹硬件秘密 H（vault v2）。
        // 独立于完整性（meta-tag）与篡改状态通道；重入时先释放旧实例。
        vaultHardwareChannel?.dispose()
        vaultHardwareChannel = VaultKeyProtectionChannel(
            applicationContext,
            flutterEngine.dartExecutor.binaryMessenger,
        )
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        // autoPipEnabled：用户按 Home 离开且视频播放中时由 Dart 已 setAutoPip(true) → 自动进入 PIP。
        PipChannel.onUserLeaveHint()
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: android.content.res.Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        PipChannel.onPictureInPictureModeChanged(isInPictureInPictureMode)
    }

    private fun <T> runAsync(result: MethodChannel.Result, block: () -> T) {
        ioExecutor.execute {
            try {
                val v: Any? = block()
                // 兜底：Kotlin 的 Unit 无法被 StandardMessageCodec 编码（会崩主线程），回传 null。
                val safe: Any? = if (v is Unit) null else v
                mainHandler.post { result.success(safe) }
            } catch (e: Exception) {
                mainHandler.post { result.error("io", e.message, null) }
            }
        }
    }

    // ---------------- 输入法检测/切换（密码输入安全，AOSP isSystemIme 同款判定） ----------------

    /** 当前输入法信息；isSystem=null 表示无法判定（Dart 侧放行）。 */
    private fun currentIme(): Map<String, Any?> {
        val imm = getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager
        val id = Settings.Secure.getString(contentResolver, Settings.Secure.DEFAULT_INPUT_METHOD)
        val component = id?.let { ComponentName.unflattenFromString(it) }
        val info = component?.let { c -> imm.inputMethodList.firstOrNull { it.component == c } }
        val isSystem = info?.serviceInfo?.applicationInfo?.let { it.flags and ApplicationInfo.FLAG_SYSTEM != 0 }
        return mapOf(
            "id" to (id ?: ""),
            "label" to info?.loadLabel(packageManager)?.toString(),
            "isSystem" to isSystem,
        )
    }

    /** 尽力自动切换到系统自带输入法；多数机型 setInputMethod 需 IME token 会失败（不抛）。 */
    @Suppress("DEPRECATION")
    private fun switchToSystemIme(): Boolean {
        return try {
            val imm = getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager
            val systemIme = imm.enabledInputMethodList.firstOrNull {
                it.serviceInfo.applicationInfo.flags and ApplicationInfo.FLAG_SYSTEM != 0
            } ?: imm.inputMethodList.firstOrNull {
                it.serviceInfo.applicationInfo.flags and ApplicationInfo.FLAG_SYSTEM != 0
            } ?: return false
            imm.setInputMethod(null, systemIme.id)
            true
        } catch (_: Throwable) {
            false
        }
    }

    /** 弹出系统输入法选择器（公开 API）。 */
    private fun showImePicker(): Boolean {
        return try {
            val imm = getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager
            imm.showInputMethodPicker()
            true
        } catch (_: Throwable) {
            false
        }
    }

    /** 跳系统「输入法」设置页。 */
    private fun openImeSettings(): Boolean {
        return try {
            startActivity(Intent(Settings.ACTION_INPUT_METHOD_SETTINGS))
            true
        } catch (_: Throwable) {
            false
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_PICK_DIR) {
            val r = pendingPickResult
            pendingPickResult = null
            val uri = data?.data
            if (resultCode == RESULT_OK && uri != null) {
                try {
                    contentResolver.takePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                    )
                } catch (_: Exception) {
                    try {
                        contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    } catch (_: Exception) {
                    }
                }
                r?.success(uri.toString())
            } else {
                r?.success(null)
            }
        } else if (requestCode == REQ_PICK_FILES || requestCode == REQ_PICK_MEDIA) {
            // 多选文件 / 照片选择器：取消或异常一律空列表（Dart 侧按"未选择"处理）。
            val r = pendingPickResult
            pendingPickResult = null
            r?.success(if (resultCode == RESULT_OK && data != null) collectPickedDocuments(data) else emptyList())
        } else if (requestCode == REQ_DELETE_MEDIA) {
            // MediaStore 批量删除确认：一次确认整批；对系统声称已删除的目标再验证一次，
            // 只把真实消失的 URI 记为已删除，避免个别 provider 返回 OK 却保留原图时误报成功。
            // 验证优先用「原始 URI」（调用方持有其会话读授权）：转换后的 MediaStore URI
            // 可能无读权限，openFileDescriptor 抛 SecurityException 会被保守判为“仍存在”，
            // 导致用户已在系统框确认删除却仍显示“未能删除”。
            if (resultCode == RESULT_OK) {
                pendingDeleteUserApproved = true
                for (original in pendingDeleteBatch) {
                    val target = pendingDeleteTargets[original] ?: continue
                    val checkUri = runCatching { Uri.parse(original) }.getOrNull() ?: target
                    if (!mediaUriStillExists(checkUri)) pendingDeleteApproved.add(original)
                }
            }
            pendingDeleteBatch = emptyList()
            pendingDeleteTargets = emptyMap()
            finishDeleteConsent()
        } else if (requestCode == REQ_CREATE_DOC) {
            val r = pendingCreateResult
            pendingCreateResult = null
            val uri = if (resultCode == RESULT_OK) data?.data else null
            r?.success(uri?.toString())
        }
    }

    /**
     * 解析选择器结果（单选 data.data 或多选 clipData）为 {path,uri,size,mime} 列表。
     * 名称/大小经 OpenableColumns 查询，mime 经 contentResolver.getType；查询失败逐项兜底不抛。
     * 授权为临时读授权：选择后由 Dart 侧立即流式读取，不申请 persistable。
     */
    private fun collectPickedDocuments(data: Intent): List<Map<String, Any>> {
        val uris = ArrayList<Uri>()
        val clip = data.clipData
        if (clip != null) {
            for (i in 0 until clip.itemCount) {
                clip.getItemAt(i).uri?.let { uris.add(it) }
            }
        } else {
            data.data?.let { uris.add(it) }
        }
        val out = ArrayList<Map<String, Any>>()
        for (u in uris) {
            var name = ""
            var size = 0L
            try {
                contentResolver.query(u, null, null, null, null)?.use { c ->
                    val nameIdx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val sizeIdx = c.getColumnIndex(OpenableColumns.SIZE)
                    if (c.moveToFirst()) {
                        if (nameIdx >= 0 && !c.isNull(nameIdx)) name = c.getString(nameIdx) ?: ""
                        if (sizeIdx >= 0 && !c.isNull(sizeIdx)) size = c.getLong(sizeIdx)
                    }
                }
            } catch (_: Exception) {
            }
            if (name.isEmpty()) name = u.lastPathSegment ?: ""
            val mime = try {
                contentResolver.getType(u) ?: ""
            } catch (_: Exception) {
                ""
            }
            out.add(mapOf("path" to name, "uri" to u.toString(), "size" to size, "mime" to mime))
        }
        return out
    }

    override fun onDestroy() {
        // 反注册接近传感器并清除通道处理器，避免 Activity/引擎销毁后仍回调。
        securityChannel?.dispose()
        securityChannel = null
        systemChannel?.dispose()
        systemChannel = null
        permissionChannel?.dispose()
        permissionChannel = null
        securityPostureChannel?.dispose()
        securityPostureChannel = null
        environmentCheckChannel?.dispose()
        environmentCheckChannel = null
        mediaChannel?.dispose()
        mediaChannel = null
        biometricChannel?.dispose()
        biometricChannel = null
        vaultHardwareChannel?.dispose()
        vaultHardwareChannel = null
        AudioChannel.dispose()
        PipChannel.dispose()
        for (k in writeStreams.keys.toList()) {
            try {
                writeStreams.remove(k)?.close()
            } catch (_: Exception) {
            }
        }
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        systemChannel?.handleIntent(intent)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        permissionChannel?.onRequestPermissionsResult(requestCode, grantResults)
    }

    private fun listTree(treeUri: Uri): List<Map<String, Any>> {
        val out = ArrayList<Map<String, Any>>()
        val rootId = DocumentsContract.getTreeDocumentId(treeUri)
        walk(treeUri, rootId, "", out, 0)
        return out
    }

    private fun walk(treeUri: Uri, parentId: String, prefix: String, out: MutableList<Map<String, Any>>, depth: Int) {
        if (depth > 32) return
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentId)
        val cols = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE
        )
        contentResolver.query(children, cols, null, null, null)?.use { c ->
            while (c.moveToNext()) {
                val id = c.getString(0) ?: continue
                val name = c.getString(1) ?: continue
                val mime = c.getString(2) ?: ""
                val size = if (c.isNull(3)) 0L else c.getLong(3)
                val path = if (prefix.isEmpty()) name else "$prefix/$name"
                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                    walk(treeUri, id, path, out, depth + 1)
                } else {
                    val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, id)
                    out.add(mapOf("path" to path, "uri" to docUri.toString(), "size" to size, "mime" to mime))
                }
            }
        }
    }

    private fun readFile(uri: Uri): ByteArray {
        contentResolver.openInputStream(uri)?.use { return it.readBytes() }
            ?: throw IllegalStateException("cannot open $uri")
    }

    // ------------------------- 流式读取（大文件，内存 O(块)） -------------------------

    /** 打开文档输入流，返回流句柄；配合 readChunk/closeRead 使用。 */
    private fun openRead(uri: Uri): Long {
        val stream = contentResolver.openInputStream(uri)
            ?: throw IllegalStateException("cannot open $uri")
        val id = nextReadId.getAndIncrement()
        readStreams[id] = stream
        return id
    }

    /**
     * 读取最多 maxBytes 字节（尽力填满）；返回空数组表示 EOF。
     * 句柄无效抛 "io" 异常（Dart 侧转为错误）。
     */
    private fun readChunk(handle: Long, maxBytes: Int): ByteArray {
        val stream = readStreams[handle]
            ?: throw IllegalStateException("bad read handle $handle")
        val buf = ByteArray(maxBytes.coerceIn(1, MAX_CHUNK_BYTES))
        var filled = 0
        while (filled < buf.size) {
            val n = stream.read(buf, filled, buf.size - filled)
            if (n < 0) break
            filled += n
        }
        return if (filled == buf.size) buf else buf.copyOf(filled)
    }

    /** 关闭并释放读取句柄（幂等）。 */
    private fun closeRead(handle: Long) {
        readStreams.remove(handle)?.close()
    }

    /** 导入移动语义（B8）：仅由 Dart 在文件已成功写入索引后调用，删除 SAF 源文档。 */
    private fun deleteUri(uri: Uri): Boolean {
        return try {
            DocumentsContract.deleteDocument(contentResolver, uri)
        } catch (_: Exception) {
            try {
                contentResolver.delete(uri, null, null) > 0
            } catch (_: Exception) {
                false
            }
        }
    }

    /** 删除确认返回后验证目标是否仍可打开；SecurityException 视为仍存在，避免误报已删除。 */
    private fun mediaUriStillExists(uri: Uri): Boolean {
        return try {
            val fd = contentResolver.openFileDescriptor(uri, "r")
            if (fd == null) false else {
                fd.close()
                true
            }
        } catch (_: java.io.FileNotFoundException) {
            false
        } catch (_: SecurityException) {
            true
        } catch (_: Exception) {
            false
        }
    }

    /** Photo Picker 代理 URI（`content://media/picker/...`）：不是「具体 ID 引用」。 */
    private fun isPickerUri(uri: Uri): Boolean =
        uri.authority == MediaStore.AUTHORITY && uri.pathSegments.firstOrNull() == "picker"

    /** MediaStore 具体 ID URI（`content://media/<volume>/<coll>/[media/]<id>`，末段为数字 ID）。 */
    private fun isConcreteMediaStoreUri(uri: Uri): Boolean {
        if (uri.authority != MediaStore.AUTHORITY) return false
        if (uri.pathSegments.firstOrNull() == "picker") return false
        return uri.lastPathSegment?.toLongOrNull() != null
    }

    /**
     * Photo Picker URI → 真实 MediaStore URI（查询代理 URI 的 `_ID`/`MIME_TYPE` 拼出
     * 具体 ID 引用）。`MediaStore.getMediaUri` 不支持 picker URI（官方仅支持
     * ExternalStorageProvider / MediaDocumentsProvider），而 `createDeleteRequest` 只接受
     * 具体 ID 引用（picker 代理 URI 会抛 “All requested items must be referenced by
     * specific ID”）。云照片等无法映射的返回 null，由界面提示手动删除。
     */
    private fun mediaStoreUriForPicker(uri: Uri): Uri? {
        return try {
            // projection 传 null 取全列：PhotoPickerProvider 对显式投影的兼容性因版本/ROM
            // 而异（部分实现返回空 cursor），列名再按大小写不敏感匹配。注意 picker 不暴露
            // `_id` 列（实测 Android 14 只给 _display_name/mime_type/_data/_size 等），
            // ID 用 URI 末段 media-id（AOSP 约定本地条目即 MediaStore _ID）。
            val cursor = contentResolver.query(uri, null, null, null, null)
            if (cursor == null) {
                Log.w(TAG, "Photo Picker query 返回 null: $uri")
                return pickerIdFallback(uri, mime = null)
            }
            cursor.use { c ->
                fun col(name: String): Int {
                    for (i in 0 until c.columnCount) {
                        if (c.getColumnName(i).equals(name, ignoreCase = true)) return i
                    }
                    return -1
                }
                val idIdx = col("_id")
                if (!c.moveToFirst()) {
                    Log.w(
                        TAG,
                        "Photo Picker query 空 cursor: cols=${c.columnNames.joinToString()}",
                    )
                    return pickerIdFallback(uri, mime = null)
                }
                val id = if (idIdx >= 0 && !c.isNull(idIdx)) {
                    c.getLong(idIdx)
                } else {
                    uri.lastPathSegment?.toLongOrNull()
                }
                if (id == null) {
                    Log.w(TAG, "Photo Picker 无法取媒体 ID: cols=${c.columnNames.joinToString()}")
                    return null
                }
                val mimeIdx = col("mime_type")
                var mime =
                    if (mimeIdx >= 0 && !c.isNull(mimeIdx)) c.getString(mimeIdx) ?: "" else ""
                if (mime.isEmpty()) {
                    // mime 缺失按文件名/真实路径扩展名兜底推断（分区选择必需）。
                    val nameIdx = col("_display_name")
                    val dataIdx = col("_data")
                    val name = when {
                        nameIdx >= 0 && !c.isNull(nameIdx) -> c.getString(nameIdx) ?: ""
                        dataIdx >= 0 && !c.isNull(dataIdx) -> c.getString(dataIdx) ?: ""
                        else -> uri.lastPathSegment ?: ""
                    }
                    mime = mimeForFileName(name)
                }
                val collection = when {
                    mime.startsWith("image/") -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                    mime.startsWith("video/") -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                    mime.startsWith("audio/") -> MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
                    // createDeleteRequest 只收 images/video/audio 分区（files 分区会被拒：
                    // “All requested items must be Media items”），非媒体类型无法弹系统确认。
                    else -> {
                        Log.w(TAG, "Photo Picker 条目非媒体类型，无法走系统删除确认: mime=$mime")
                        return null
                    }
                }
                val out = ContentUris.withAppendedId(collection, id)
                Log.w(TAG, "Photo Picker 转换: $uri -> $out (mime=$mime)")
                out
            }
        } catch (e: Exception) {
            Log.w(TAG, "Photo Picker URI 转 MediaStore 失败: $uri", e)
            pickerIdFallback(uri, mime = null)
        }
    }

    /** 扩展名 → MIME（仅用于选择 MediaStore 分区；未知返回空）。 */
    private fun mimeForFileName(name: String): String {
        val dot = name.lastIndexOf('.')
        if (dot < 0 || dot == name.length - 1) return ""
        return when (name.substring(dot + 1).lowercase()) {
            "jpg", "jpeg" -> "image/jpeg"
            "png" -> "image/png"
            "webp" -> "image/webp"
            "gif" -> "image/gif"
            "bmp" -> "image/bmp"
            "heic", "heif" -> "image/heic"
            "mp4", "m4v" -> "video/mp4"
            "mov" -> "video/quicktime"
            "mkv" -> "video/x-matroska"
            "webm" -> "video/webm"
            "3gp" -> "video/3gpp"
            "avi" -> "video/x-msvideo"
            "mp3" -> "audio/mpeg"
            "m4a" -> "audio/mp4"
            "ogg" -> "audio/ogg"
            "wav" -> "audio/x-wav"
            "flac" -> "audio/flac"
            else -> ""
        }
    }

    /**
     * picker 查询不可用时的末段 media-id 兜底（AOSP 约定本地条目 picker media-id 即
     * MediaStore `_ID`；系统删除确认框会显示条目，用户可核对后再确认）。
     * 无 mime 又无扩展名可推断时返回 null（交界面提示手动删除）。
     */
    private fun pickerIdFallback(uri: Uri, mime: String?): Uri? {
        val id = uri.lastPathSegment?.toLongOrNull() ?: return null
        val resolved = if (mime.isNullOrEmpty()) mimeForFileName(uri.lastPathSegment ?: "") else mime
        val collection = when {
            resolved.startsWith("image/") -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            resolved.startsWith("video/") -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            resolved.startsWith("audio/") -> MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            else -> {
                Log.w(TAG, "Photo Picker 兜底缺少 MIME，无法选择媒体分区: $uri")
                return null
            }
        }
        val out = ContentUris.withAppendedId(collection, id)
        Log.w(TAG, "Photo Picker 末段 ID 兜底: $uri -> $out")
        return out
    }

    /**
     * 把文档选择器返回的文档 URI 转回 MediaStore 主分区 URI，
     * 供 `MediaStore.createDeleteRequest` 弹系统删除确认：
     * - MediaProvider 文档（`document/{image|video|audio|file}:<id>`）→ 对应分区；
     * - DownloadProvider 文档（Android 10+ 的 `document/msf:<id>`，id 即 MediaStore
     *   files 表 `_ID`）→ files 分区；
     * - Photo Picker 的 `content://media/picker/...` → 先试 `MediaStore.getMediaUri`，
     *   失败按查询 `_ID` 兜底映射（getMediaUri 官方不支持 picker URI）；
     * - 其他「具体 ID 引用」的 `content://media/...` 原样返回（picker 代理 URI 不透传）。
     * 无法映射的（tree URI、`raw:` 旧式下载文档等）返回 null，调用方回落直接删除。
     */
    private fun mediaStoreUriFor(uri: Uri): Uri? {
        // Photo Picker 代理 URI：getMediaUri 不支持，也不能直接交给 createDeleteRequest
        // （会抛 “All requested items must be referenced by specific ID”，系统确认框不弹）。
        // 先试通用转换（未来系统可能支持），失败再按 _ID 查询兜底。
        if (isPickerUri(uri)) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val converted = try {
                    MediaStore.getMediaUri(this, uri)
                } catch (e: Exception) {
                    Log.w(TAG, "getMediaUri 对 Photo Picker URI 不可用: $uri", e)
                    null
                }
                if (converted != null) return converted
            }
            return mediaStoreUriForPicker(uri)
        }
        // MediaProvider / DownloadProvider 等文档 URI：getMediaUri 映射为规范的
        // content://media/external/...（“系统确认框不弹 / 确认后原图仍在”的关键转换）。
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val converted = try {
                MediaStore.getMediaUri(this, uri)
            } catch (e: Exception) {
                Log.w(TAG, "getMediaUri 转换失败: $uri", e)
                null
            }
            if (converted != null) return converted
        }
        // 只放行「具体 ID 引用」的 MediaStore URI；picker 代理 URI 等其余 media URI
        // 一律不原样透传（传给 createDeleteRequest 会抛异常导致确认框不弹）。
        if (isConcreteMediaStoreUri(uri)) return uri
        val docId = when (uri.authority) {
            "com.android.providers.media.documents" -> try {
                DocumentsContract.getDocumentId(uri)
            } catch (_: Exception) {
                return null
            }
            "com.android.providers.downloads.documents" -> {
                val id = try {
                    DocumentsContract.getDocumentId(uri)
                } catch (_: Exception) {
                    return null
                }
                // msf:<media-store-file-id>：DownloadProvider 文档指向 MediaStore files 表。
                if (id.startsWith("msf:")) "file:${id.substring(4)}" else return null
            }
            else -> return null
        }
        val sep = docId.indexOf(':')
        if (sep <= 0 || sep == docId.length - 1) return null
        val id = docId.substring(sep + 1).toLongOrNull() ?: return null
        val collection = when (docId.substring(0, sep)) {
            "image" -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            "video" -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            "audio" -> MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            // files 表（下载 / 非媒体文件）：系统删除确认同样支持。
            "file" -> MediaStore.Files.getContentUri("external")
            else -> return null
        }
        return ContentUris.withAppendedId(collection, id)
    }

    /**
     * 系统删除确认（[MediaStore.createDeleteRequest]）：只接受能映射回 MediaStore 的
     * 媒体系 URI（见 [mediaStoreUriFor]）。返回
     * `{approved: [原始 URI], status: "approved"|"cancelled"|"unavailable"}`：
     * - `approved`：用户在系统确认框确认后已删除的 URI；
     * - `cancelled`：确认框已发起但用户未确认（取消/拒绝），原文件保留；
     * - `unavailable`：请求根本未能发起（系统版本 / URI 不可转换 / 启动失败），
     *   调用方可以再尝试来源自身的直接删除。
     * PendingIntent 由系统 MediaProvider 创建（Android 12+ 所需的 FLAG_IMMUTABLE /
     * FLAG_MUTABLE 已由其设置），App 侧只负责启动确认框。
     */
    private fun handleDeleteConsent(call: MethodCall, result: MethodChannel.Result) {
        val raw = call.argument<List<String>>("uris")
        if (raw == null) {
            result.error("arg", "uris required", null)
            return
        }
        if (pendingDeleteResult != null) {
            result.error("busy", "delete confirmation already open", null)
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            // MediaStore.createDeleteRequest 需要 API 30；旧系统回落调用方直接删除。
            result.success(mapOf("approved" to emptyList<String>(), "status" to "unavailable"))
            return
        }
        // 原始 URI -> 确认请求 URI（文档 URI 会转回 MediaStore URI）。
        val targets = LinkedHashMap<String, Uri>()
        for (s in raw) {
            val uri = runCatching { Uri.parse(s) }.getOrNull() ?: continue
            mediaStoreUriFor(uri)?.let { targets[s] = it }
        }
        if (targets.isEmpty()) {
            result.success(mapOf("approved" to emptyList<String>(), "status" to "unavailable"))
            return
        }
        pendingDeleteResult = result
        pendingDeleteApproved = mutableListOf()
        pendingDeleteBatch = targets.keys.toList()
        pendingDeleteTargets = targets.toMap()
        pendingDeleteTotal = targets.size
        pendingDeleteLaunched = false
        pendingDeleteUserApproved = false
        try {
            val request = MediaStore.createDeleteRequest(contentResolver, targets.values.toList())
            pendingDeleteLaunched = true
            startIntentSenderForResult(
                request.intentSender,
                REQ_DELETE_MEDIA,
                null,
                0,
                0,
                0,
            )
        } catch (e: Exception) {
            // 系统删除确认未能发起的唯一线索：此前被静默吞掉，导致线上无法定位。
            Log.w(TAG, "createDeleteRequest/startIntentSenderForResult 失败: ${targets.values}", e)
            pendingDeleteBatch = emptyList()
            pendingDeleteTargets = emptyMap()
            pendingDeleteLaunched = false
            finishDeleteConsent()
        }
    }

    /** 结束一次系统删除确认流程，按三态回传（见 [handleDeleteConsent] 文档）。 */
    private fun finishDeleteConsent() {
        val r = pendingDeleteResult
        val approved = pendingDeleteApproved.toList()
        pendingDeleteResult = null
        pendingDeleteApproved = mutableListOf()
        pendingDeleteBatch = emptyList()
        val status = when {
            pendingDeleteUserApproved -> "approved"
            pendingDeleteLaunched -> "cancelled"
            else -> "unavailable"
        }
        pendingDeleteTotal = 0
        pendingDeleteLaunched = false
        pendingDeleteUserApproved = false
        r?.success(mapOf("approved" to approved, "status" to status))
    }

    /** 打开导出目标 Uri 的输出流，返回写入句柄（配合 writeChunk / closeWrite）。 */
    private fun openWrite(uri: Uri): Long {
        val out = contentResolver.openOutputStream(uri, "w")
            ?: throw IllegalStateException("cannot open output $uri")
        val id = nextWriteId.getAndIncrement()
        writeStreams[id] = out
        return id
    }

    /** 写入一块明文（Dart 侧流式解密，O(块) 内存直接落用户选择的位置）。 */
    private fun writeChunk(handle: Long, bytes: ByteArray) {
        val out = writeStreams[handle] ?: throw IllegalStateException("bad write handle $handle")
        out.write(bytes)
    }

    /** 关闭并移除写入句柄；写入失败由 Dart 侧调用 deleteUri 清理半成品。 */
    private fun closeWrite(handle: Long) {
        val out = writeStreams.remove(handle) ?: return
        try {
            out.flush()
        } finally {
            out.close()
        }
    }

    companion object {
        private const val TAG = "CbxSaf"
        private const val REQ_PICK_DIR = 41291
        private const val REQ_PICK_FILES = 41292
        private const val REQ_PICK_MEDIA = 41293
        private const val REQ_CREATE_DOC = 41294
        private const val REQ_DELETE_MEDIA = 41295
        private const val MAX_CHUNK_BYTES = 8 * 1024 * 1024
    }
}
