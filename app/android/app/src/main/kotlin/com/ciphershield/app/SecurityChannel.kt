package com.ciphershield.app

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.Debug
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * 安全桥（MethodChannel "cbx/security"）。Dart 侧见 lib/bridge/security_bridge.dart。
 *
 * 方法：
 * - setSecure({"enabled": Boolean}) -> Boolean：主线程给窗口加/清 FLAG_SECURE（兼容直接传 Boolean）。
 * - isSecure() -> Boolean：窗口当前是否带 FLAG_SECURE。
 * - getDisguise() -> String：当前生效的 alias id，默认 "default"（不从内存猜，重启后按
 *   PackageManager 的组件启用状态恢复）。
 * - setDisguise({"id": String}) -> Boolean：先启用目标 activity-alias，再禁用其它全部 alias，
 *   保证切换期间桌面始终至少有一个入口；兼容直接传 String。未知 id 返回 error("unknown_disguise")。
 * - startProximity() -> Boolean：注册 TYPE_PROXIMITY 监听；无传感器/注册失败返回 false，不抛。
 * - stopProximity() -> Boolean：反注册；幂等（未监听也返回 true）。
 * - environment() -> Map<String, Any?>：只读被动检测
 *   {root, frida, xposed, emulator, debugger}；不清理、不杀进程、不申请任何权限。
 * - setSensitiveWindow({"enabled": Boolean}) -> Boolean：敏感页面窗口保护
 *   （API31+ setHideOverlayWindows；所有支持版本对 decorView 设 filterTouchesWhenObscured）。
 * - hasMetaTagKey() -> Boolean；signMetaTag({"canonical": String}) -> String?；
 *   verifyMetaTag({"canonical": String, "tag": String}) -> Boolean?：
 *   vault.meta 的 Keystore HMAC（见 VaultMetaIntegrity.kt，仅防篡改/回滚，不参与解锁）。
 * - hasTamperStateKey() -> Boolean；signTamperState({"canonical": String}) -> String?；
 *   verifyTamperState({"canonical": String, "tag": String}) -> Boolean?：
 *   篡改/自毁状态文件的 Keystore HMAC（见 TamperStateIntegrity.kt；独立别名
 *   `ciphershield.tamper.state.v1`、稳定密钥不轮换、与 vault.meta 别名无关、不参与解锁）。
 *
 * 接近事件：`event.values[0] < sensor.maximumRange` 视为 near=true，否则 false；
 * 主线程通过同一通道 channel.invokeMethod("proximity", near) 回传 Dart。
 *
 * 生命周期：MainActivity 在 configureFlutterEngine 中 new，并在 configure 重入与 onDestroy
 * 时调用 dispose()：反注册接近传感器并清除 MethodChannel handler，避免泄漏。
 */
class SecurityChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : SensorEventListener {
    private val channel = MethodChannel(messenger, CHANNEL)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val metaIntegrity = VaultMetaIntegrity()
    private val tamperStateIntegrity = TamperStateIntegrity()
    private val prefs = activity.getSharedPreferences("cbx_security", Context.MODE_PRIVATE)

    private val sensorManager: SensorManager? = try {
        activity.getSystemService(Activity.SENSOR_SERVICE) as? SensorManager
    } catch (_: Throwable) {
        null
    }
    private val proximitySensor: Sensor? = try {
        sensorManager?.getDefaultSensor(Sensor.TYPE_PROXIMITY)
    } catch (_: Throwable) {
        null
    }

    private var proximityListening = false
    private var disposed = false

    init {
        channel.setMethodCallHandler { call, result -> onMethodCall(call, result) }
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setSecure" -> {
                val enabled = call.argument<Boolean>("enabled") ?: (call.arguments as? Boolean)
                if (enabled == null) {
                    result.error("arg", "enabled (boolean) required", null)
                } else {
                    result.success(setSecure(enabled))
                }
            }
            "isSecure" -> result.success(isSecure())
            "getDisguise" -> result.success(getDisguise())
            "setDisguise" -> {
                val id = call.argument<String>("id") ?: (call.arguments as? String)
                if (id == null) {
                    result.error("arg", "id (string) required", null)
                    return
                }
                if (!isValidDisguiseId(id)) {
                    result.error("unknown_disguise", "unknown disguise id: $id", null)
                    return
                }
                try {
                    switchDisguise(id)
                    result.success(true)
                } catch (e: Exception) {
                    result.error("switch_failed", e.message ?: e.javaClass.simpleName, null)
                }
            }
            "startProximity" -> result.success(startProximity())
            "stopProximity" -> result.success(stopProximity())
            "environment" -> result.success(environment())
            "setSensitiveWindow" -> {
                val enabled = call.argument<Boolean>("enabled") ?: (call.arguments as? Boolean)
                if (enabled == null) {
                    result.error("arg", "enabled (boolean) required", null)
                } else {
                    result.success(setSensitiveWindow(enabled))
                }
            }
            "hasMetaTagKey" -> metaIntegrity.hasKey(result)
            "signMetaTag" -> {
                val canonical = call.argument<String>("canonical")
                if (canonical == null) {
                    result.error("arg", "canonical (string) required", null)
                } else {
                    metaIntegrity.sign(canonical, result)
                }
            }
            "verifyMetaTag" -> {
                val canonical = call.argument<String>("canonical")
                val tag = call.argument<String>("tag")
                if (canonical == null || tag == null) {
                    result.error("arg", "canonical and tag (strings) required", null)
                } else {
                    metaIntegrity.verify(canonical, tag, result)
                }
            }
            "hasTamperStateKey" -> tamperStateIntegrity.hasKey(result)
            "signTamperState" -> {
                val canonical = call.argument<String>("canonical")
                if (canonical == null) {
                    result.error("arg", "canonical (string) required", null)
                } else {
                    tamperStateIntegrity.sign(canonical, result)
                }
            }
            "verifyTamperState" -> {
                val canonical = call.argument<String>("canonical")
                val tag = call.argument<String>("tag")
                if (canonical == null || tag == null) {
                    result.error("arg", "canonical and tag (strings) required", null)
                } else {
                    tamperStateIntegrity.verify(canonical, tag, result)
                }
            }
            else -> result.notImplemented()
        }
    }

    // ------------------------- FLAG_SECURE -------------------------

    /** 主线程给窗口加/清 WindowManager.LayoutParams.FLAG_SECURE；调用线程为主线程时立即生效。 */
    private fun setSecure(enabled: Boolean): Boolean {
        return try {
            activity.runOnUiThread {
                if (enabled) {
                    activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                } else {
                    activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                }
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun isSecure(): Boolean {
        return try {
            (activity.window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE) != 0
        } catch (_: Throwable) {
            false
        }
    }

    // ------------------------- 解锁阶段窗口遮挡防护 -------------------------

    /**
     * 仅在锁屏/创建/恢复等敏感阶段启用：
     * - API 31+：Window.setHideOverlayWindows(true)，拒绝不可信悬浮窗覆盖；
     * - API 26+：decorView.filterTouchesWhenObscured，系统丢弃带遮挡标记的触摸。
     * 只操作窗口标志，不申请权限；进入普通业务界面后由 Dart 关闭。
     */
    private fun setSensitiveWindow(enabled: Boolean): Boolean {
        return try {
            var ok = true
            val apply = Runnable {
                ok = try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        activity.window.setHideOverlayWindows(enabled)
                    }
                    activity.window.decorView.filterTouchesWhenObscured = enabled
                    true
                } catch (_: Throwable) {
                    false
                }
            }
            if (Looper.myLooper() == Looper.getMainLooper()) {
                apply.run()
            } else {
                mainHandler.post(apply)
            }
            ok
        } catch (_: Throwable) {
            false
        }
    }

    // ------------------------- 伪装壳 alias 切换 -------------------------

    private fun isValidDisguiseId(id: String): Boolean =
        id == DEFAULT_ID ||
            DISGUISE_SHELLS.any { it.id == id && it.id != DEFAULT_ID } ||
            DisguiseApps.indexForId(id) != null

    private fun isAliasEnabled(alias: String): Boolean {
        val pm = activity.packageManager
        val state = try {
            pm.getComponentEnabledSetting(componentName(alias))
        } catch (_: Throwable) {
            PackageManager.COMPONENT_ENABLED_STATE_DEFAULT
        }
        return when (state) {
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED -> true
            PackageManager.COMPONENT_ENABLED_STATE_DEFAULT -> alias == "DisguiseDefault"
            else -> false
        }
    }

    /** 只列出当前启用且带 LAUNCHER 的自身别名：正常只有一个，避免 306 次 IPC 扫描。 */
    private fun detectEnabledDisguise(): String? {
        return try {
            val intent = Intent(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
                .setPackage(activity.packageName)
            val resolved = activity.packageManager.queryIntentActivities(intent, 0)
            for (ri in resolved) {
                val full = ri.activityInfo?.name ?: continue
                if (!full.startsWith("$ALIAS_PACKAGE.Disguise")) continue
                val simple = full.removePrefix("$ALIAS_PACKAGE.")
                if (simple == "DisguiseDefault") return DEFAULT_ID
                DISGUISE_SHELLS.firstOrNull { it.alias == simple }?.let { return it.id }
                DisguiseApps.indexForAlias(simple)?.let { return DisguiseApps.idForIndex(it) }
            }
            null
        } catch (_: Throwable) {
            null
        }
    }

    /**
     * 当前生效的 alias id：优先用 SharedPreferences 记住的上次选择（并校验 alias 仍启用），
     * 否则从系统已启用的 LAUNCHER 入口反查（升级自旧版/清数据后的兜底）。
     * 兼容 10 个内置 + 306 个导出应用别名；扫描不到回退 "default"。
     */
    private fun getDisguise(): String {
        val saved = prefs.getString(KEY_DISGUISE, null)
        if (saved != null && isValidDisguiseId(saved)) {
            try {
                if (isAliasEnabled(aliasFor(saved))) return saved
            } catch (_: Throwable) {
            }
        }
        val detected = detectEnabledDisguise()
        if (detected != null) {
            prefs.edit().putString(KEY_DISGUISE, detected).apply()
            return detected
        }
        return DEFAULT_ID
    }

    /**
     * 切换桌面入口：① 先 ENABLE 目标 alias（此刻新旧入口同时可用，绝不出现"无入口"窗口）；
     * ② 再逐个 DISABLE 其它全部 alias（含默认入口与旧伪装壳）。全程 DONT_KILL_APP，当前进程
     * 不被杀，Activity 栈保持。禁止把顺序反过来（先禁用旧的会导致桌面入口短暂消失/切换失败后无入口）。
     */
    private fun switchDisguise(id: String) {
        val pm = activity.packageManager
        val targetAlias = aliasFor(id)
        val previousId = getDisguise()
        pm.setComponentEnabledSetting(
            componentName(targetAlias),
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
            PackageManager.DONT_KILL_APP,
        )
        // 查询当前 LAUNCHER 入口后只禁用非目标别名：正常 1–2 次 IPC，
        // 不再每次切换都对 316 个 alias 全量下发禁用（避免切换卡顿）。
        var disabledAnother = false
        try {
            val intent = Intent(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
                .setPackage(activity.packageName)
            for (ri in pm.queryIntentActivities(intent, 0)) {
                val full = ri.activityInfo?.name ?: continue
                if (!full.startsWith("$ALIAS_PACKAGE.Disguise")) continue
                val simple = full.removePrefix("$ALIAS_PACKAGE.")
                if (simple == targetAlias) continue
                try {
                    pm.setComponentEnabledSetting(
                        componentName(simple),
                        PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                        PackageManager.DONT_KILL_APP,
                    )
                    disabledAnother = true
                } catch (_: Throwable) {
                }
            }
        } catch (_: Throwable) {
        }
        // 某些 ROM 在启用目标后查询只返回目标：兜底禁用切换前的入口，避免双图标。
        if (!disabledAnother && previousId != id) {
            try {
                pm.setComponentEnabledSetting(
                    componentName(aliasFor(previousId)),
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    PackageManager.DONT_KILL_APP,
                )
            } catch (_: Throwable) {
            }
        }
        prefs.edit().putString(KEY_DISGUISE, id).apply()
    }

    private fun aliasFor(id: String): String {
        if (id == DEFAULT_ID) return "DisguiseDefault"
        DISGUISE_SHELLS.firstOrNull { it.id == id }?.let { return it.alias }
        DisguiseApps.indexForId(id)?.let { return DisguiseApps.aliasForIndex(it) }
        throw IllegalArgumentException("unknown disguise id: $id")
    }

    /** alias 类名是 namespace（com.ciphershield.app）下的全限定名；包名取运行期 packageName。 */
    private fun componentName(alias: String): ComponentName =
        ComponentName(activity.packageName, "$ALIAS_PACKAGE.$alias")

    // ------------------------- 接近感应 ProximityGuard -------------------------

    /** 注册接近传感器监听；无传感器 / 已销毁 / 注册失败返回 false，不抛异常。幂等。 */
    private fun startProximity(): Boolean {
        if (disposed) return false
        if (proximityListening) return true
        val manager = sensorManager ?: return false
        val sensor = proximitySensor ?: return false
        return try {
            val ok = manager.registerListener(this, sensor, SensorManager.SENSOR_DELAY_NORMAL, mainHandler)
            proximityListening = ok
            if (!ok) {
                try {
                    manager.unregisterListener(this)
                } catch (_: Throwable) {
                }
            }
            ok
        } catch (_: Throwable) {
            proximityListening = false
            try {
                manager.unregisterListener(this)
            } catch (_: Throwable) {
            }
            false
        }
    }

    /** 反注册接近传感器监听；幂等（未监听时也返回 true），失败返回 false 不抛。 */
    private fun stopProximity(): Boolean {
        if (!proximityListening) return true
        proximityListening = false
        return try {
            sensorManager?.unregisterListener(this)
            true
        } catch (_: Throwable) {
            false
        }
    }

    override fun onSensorChanged(event: SensorEvent) {
        if (disposed || !proximityListening) return
        if (event.sensor.type != Sensor.TYPE_PROXIMITY) return
        if (event.values.size == 0) return
        val near = event.values[0] < event.sensor.maximumRange
        if (Looper.myLooper() == Looper.getMainLooper()) {
            emitProximity(near)
        } else {
            mainHandler.post { emitProximity(near) }
        }
    }

    override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) = Unit

    /** 主线程回传 "proximity"（bool）；stop 之后排队的事件会被丢弃。 */
    private fun emitProximity(near: Boolean) {
        if (disposed || !proximityListening) return
        try {
            channel.invokeMethod("proximity", near)
        } catch (_: Throwable) {
            // 引擎/通道已销毁：静默忽略，避免传感器回调线程崩溃。
        }
    }

    /** 反注册传感器并移除通道 handler；幂等。configure 重入与 Activity onDestroy 时调用。 */
    fun dispose() {
        if (disposed) return
        disposed = true
        stopProximity()
        metaIntegrity.dispose()
        tamperStateIntegrity.dispose()
        try {
            channel.setMethodCallHandler(null)
        } catch (_: Throwable) {
        }
    }

    // ------------------------- 只读被动环境检测 -------------------------

    /** 固定五项；各项独立兜底，任何异常只把该项判为 false。不修改/清理系统，不结束进程。 */
    private fun environment(): Map<String, Any?> = mapOf(
        "root" to safeCheck { detectRoot() },
        "frida" to safeCheck { detectFrida() },
        "xposed" to safeCheck { detectXposed() },
        "emulator" to safeCheck { detectEmulator() },
        "debugger" to safeCheck { Debug.isDebuggerConnected() },
    )

    private fun safeCheck(block: () -> Boolean): Boolean =
        try {
            block()
        } catch (_: Throwable) {
            false
        }

    /** root：常见 su / Magisk / KernelSU / APatch 文件存在，或系统 Build.TAGS 为 test-keys。只读 stat。 */
    private fun detectRoot(): Boolean {
        for (path in ROOT_PATHS) {
            try {
                if (File(path).exists()) return true
            } catch (_: Throwable) {
            }
        }
        return Build.TAGS.orEmpty().contains("test-keys")
    }

    /** Frida：/proc/self/maps 已映射库名含 frida/gadget，或默认 frida-server 文件存在。只读。 */
    private fun detectFrida(): Boolean {
        try {
            val mapped = File("/proc/self/maps").useLines { lines ->
                lines.any { line ->
                    val lower = line.lowercase()
                    lower.contains("frida") || lower.contains("gadget")
                }
            }
            if (mapped) return true
        } catch (_: Throwable) {
        }
        for (path in FRIDA_PATHS) {
            try {
                if (File(path).exists()) return true
            } catch (_: Throwable) {
            }
        }
        try {
            val dir = File("/data/local/tmp")
            if (dir.isDirectory &&
                dir.listFiles()?.any { it.name.contains("frida", ignoreCase = true) } == true
            ) {
                return true
            }
        } catch (_: Throwable) {
        }
        return false
    }

    /** Xposed/LSPosed：常见框架类可加载，或当前调用栈含框架帧。只读，不主动加载/初始化恶意代码。 */
    private fun detectXposed(): Boolean {
        val loader = SecurityChannel::class.java.classLoader
        for (name in XPOSED_CLASSES) {
            try {
                Class.forName(name, false, loader)
                return true
            } catch (_: Throwable) {
            }
        }
        return try {
            Throwable().stackTrace.any { frame ->
                val cls = frame.className.lowercase()
                XPOSED_STACK_MARKERS.any { marker -> cls.contains(marker) }
            }
        } catch (_: Throwable) {
            false
        }
    }

    /** 模拟器：Build 指纹 / 型号 / 硬件等常见特征（sdk_gphone、goldfish、ranchu、Emulator 等）。只读。 */
    private fun detectEmulator(): Boolean {
        val fingerprint = Build.FINGERPRINT.orEmpty().lowercase()
        val model = Build.MODEL.orEmpty().lowercase()
        val manufacturer = Build.MANUFACTURER.orEmpty().lowercase()
        val brand = Build.BRAND.orEmpty().lowercase()
        val device = Build.DEVICE.orEmpty().lowercase()
        val product = Build.PRODUCT.orEmpty().lowercase()
        val hardware = Build.HARDWARE.orEmpty().lowercase()

        if (fingerprint.startsWith("generic") || fingerprint.startsWith("unknown") ||
            fingerprint.contains("emulator") || fingerprint.contains("vbox86") ||
            fingerprint.contains("sdk_gphone")
        ) {
            return true
        }
        if (brand.startsWith("generic") && device.startsWith("generic")) return true
        if (product.startsWith("sdk") || manufacturer.contains("genymotion")) return true
        val fields = listOf(model, manufacturer, brand, device, product, hardware)
        return fields.any { field -> EMULATOR_MARKERS.any { marker -> field.contains(marker) } }
    }

    private data class DisguiseAlias(val id: String, val alias: String)

    companion object {
        private const val CHANNEL = "cbx/security"
        private const val DEFAULT_ID = "default"
        private const val KEY_DISGUISE = "disguise_id"

        /** 与 AndroidManifest.xml 的 activity-alias 类名（namespace 下）一一对应。 */
        private const val ALIAS_PACKAGE = "com.ciphershield.app"

        /**
         * id 与 Dart 侧 kDisguiseShells / Manifest alias 保持一致；默认 alias 放最前
         * （getDisguise 用它判断组件状态为 DEFAULT 时的 Manifest 初始启用值）。
         */
        private val DISGUISE_SHELLS = listOf(
            DisguiseAlias(DEFAULT_ID, "DisguiseDefault"),
            DisguiseAlias("browser", "DisguiseBrowser"),
            DisguiseAlias("calendar", "DisguiseCalendar"),
            DisguiseAlias("camera", "DisguiseCamera"),
            DisguiseAlias("clock", "DisguiseClock"),
            DisguiseAlias("files", "DisguiseFiles"),
            DisguiseAlias("mail", "DisguiseMail"),
            DisguiseAlias("music", "DisguiseMusic"),
            DisguiseAlias("weather", "DisguiseWeather"),
            DisguiseAlias("calc", "DisguiseCalc"),
            DisguiseAlias("notes", "DisguiseNotes"),
        )

        private val ROOT_PATHS = listOf(
            "/system/bin/su",
            "/system/xbin/su",
            "/system/sbin/su",
            "/sbin/su",
            "/su/bin/su",
            "/vendor/bin/su",
            "/data/local/su",
            "/data/local/bin/su",
            "/data/local/xbin/su",
            "/system/bin/magisk",
            "/sbin/.magisk",
            "/data/adb/magisk",
            "/data/adb/ksu",
            "/data/adb/ap",
            "/system/app/Superuser.apk",
            "/system/app/SuperSU.apk",
        )

        private val FRIDA_PATHS = listOf(
            "/data/local/tmp/frida-server",
            "/data/local/tmp/re.frida.server",
            "/data/local/tmp/frida-agent.so",
        )

        private val XPOSED_CLASSES = listOf(
            "de.robv.android.xposed.XposedBridge",
            "de.robv.android.xposed.XposedHelpers",
            "de.robv.android.xposed.XC_MethodHook",
            "de.robv.android.xposed.callbacks.XC_LoadPackage",
            "com.saurik.substrate.MS",
        )

        private val XPOSED_STACK_MARKERS = listOf(
            "xposed",
            "lsposed",
            "edxposed",
            "sandhook",
            "substrate",
        )

        private val EMULATOR_MARKERS = listOf(
            "emulator",
            "android sdk built for",
            "google_sdk",
            "sdk_gphone",
            "goldfish",
            "ranchu",
            "qemu",
            "vbox86",
            "genymotion",
            "bluestacks",
            "microvirt",
            "ttvm",
            "nox",
            "ldplayer",
            "mumu",
            "droid4x",
        )
    }
}
