package com.ciphershield.app

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * 环境检测通道（cbx/env_check）：设置页「环境检测」的手动深度检测。
 *
 * 只读、无副作用、不触发任何安全处置：结果仅用于向用户展示（检测项逐条
 * 命中/未命中 + 明细），由用户自行判断设备可信度。检测项覆盖常规 root 工具：
 * su/Magisk/KernelSU/APatch/KingRoot 等文件与目录特征、常见 root 管理器
 * 已安装包名（Manifest `<queries>` 声明后 PackageManager 精确查询）、
 * 系统签名/属性（test-keys、ro.debuggable、ro.secure、build type）、
 * 挂载伪装特征（/proc/mounts）、SELinux 状态，以及 `which su` / `su -c id`
 * 主动探测（后者是 root 的黄金证据，已 root 设备可能弹出 root 管理器授权框）。
 *
 * 检测结果 best-effort：隐藏 root（Magisk DenyList/Zygisk 等）可绕过文件与
 * 包名检测；「未命中」不等于「未 root」，UI 必须如实标注不保证 100% 准确。
 */
class EnvironmentCheckChannel(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "cbx/env_check")

    init {
        channel.setMethodCallHandler(this)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "checkEnvironment" -> Thread {
                val report = runCatching { checkEnvironment() }
                    .getOrElse { e ->
                        mapOf(
                            "available" to false,
                            "error" to (e.message ?: e.javaClass.simpleName),
                            "items" to emptyList<Map<String, Any?>>(),
                        )
                    }
                android.os.Handler(android.os.Looper.getMainLooper()).post {
                    result.success(report)
                }
            }.start()
            else -> result.notImplemented()
        }
    }

    /** 一次完整检测：逐项收集，任何单项异常只记为未命中/不可用，不中断。 */
    private fun checkEnvironment(): Map<String, Any?> {
        val items = mutableListOf<Map<String, Any?>>()
        fun add(group: String, id: String, label: String, hit: Boolean, detail: String = "") {
            items.add(
                mapOf("group" to group, "id" to id, "label" to label, "hit" to hit, "detail" to detail),
            )
        }

        // ── A. su / root 可执行文件与目录特征 ─────────────────────────────
        for (path in SU_PATHS) {
            val hit = safeExists(path)
            if (hit) add("root", "path:${path}", "root 可执行文件", true, path)
        }
        for (path in ROOT_TOOL_PATHS) {
            val hit = safeExists(path)
            if (hit) add("root", "tool:${path}", "root 工具文件/目录", true, path)
        }

        // ── B. root 管理器 / root 相关应用（PackageManager 精确包名查询） ──
        for ((pkg, label) in ROOT_PACKAGES) {
            if (isPackageInstalled(pkg)) {
                add("manager", "pkg:$pkg", "已安装：$label", true, pkg)
            }
        }

        // ── C. 系统签名 / 构建属性 ─────────────────────────────────────
        val tags = Build.TAGS.orEmpty()
        add("system", "test-keys", "Build.TAGS 含 test-keys", tags.contains("test-keys"), tags)
        val buildType = Build.TYPE.orEmpty()
        add(
            "system", "build-type", "Build.TYPE 为 eng/userdebug",
            buildType == "eng" || buildType == "userdebug", buildType,
        )
        for (prop in SUSPICIOUS_PROPS) {
            val value = getSystemProperty(prop.first)
            // 部分属性（如 ro.debuggable）对 untrusted_app 按 SELinux property 域拒绝
            // 读取（返回空）；如实标注“无法读取”，与“值不命中”区分。
            add(
                "system",
                "prop:${prop.first}",
                prop.second,
                value == prop.third,
                value ?: "（系统限制，无法读取）",
            )
        }

        // ── D. 挂载 / SELinux 伪装特征 ────────────────────────────────
        val mountsHit = runCatching {
            File("/proc/mounts").useLines { lines ->
                lines.any { line ->
                    val l = line.lowercase()
                    l.contains("magisk") || l.contains("/sbin/.core") ||
                        l.contains("ksu") || l.contains("apatch")
                }
            }
        }.getOrDefault(false)
        add("system", "mounts", "挂载表含 Magisk/KernelSU/APatch 特征", mountsHit)
        val selinuxPermissive = runCatching {
            val enforce = File("/sys/fs/selinux/enforce").readText().trim()
            enforce == "0"
        }.getOrDefault(false)
        add("system", "selinux", "SELinux 处于 Permissive", selinuxPermissive)

        // ── E. 主动探测（黄金证据） ───────────────────────────────────
        // which su：PATH 中可解析出 su（不触发授权框）。
        val whichHit = runCatching {
            val p = Runtime.getRuntime().exec(arrayOf("sh", "-c", "command -v su"))
            val out = p.inputStream.bufferedReader().readText().trim()
            val ok = p.waitFor() == 0 && out.isNotEmpty()
            if (ok) out else ""
        }.getOrDefault("")
        add("probe", "which-su", "which su 可解析（PATH 中存在 su）", whichHit.isNotEmpty(), whichHit)
        // su -c id：执行 su 是 root 的黄金证据（已 root 设备可能弹出管理器授权框）。
        val suExecDetail = runCatching {
            val p = Runtime.getRuntime().exec(arrayOf("su", "-c", "id"))
            val finished = p.waitFor(2, java.util.concurrent.TimeUnit.SECONDS)
            val out = if (finished) {
                p.inputStream.bufferedReader().readText().trim()
            } else {
                p.destroyForcibly()
                "(超时/等待授权中)"
            }
            val code = if (finished) p.exitValue() else -1
            "exit=$code $out"
        }.getOrElse { e -> "无法执行：${e.javaClass.simpleName}" }
        val suExecHit = suExecDetail.contains("uid=0")
        add("probe", "su-exec", "su -c id 主动探测（可能弹出 root 授权框）", suExecHit, suExecDetail)

        val rootSuspected = items.any { it["hit"] == true }
        return mapOf(
            "available" to true,
            "rootSuspected" to rootSuspected,
            "items" to items,
        )
    }

    private fun safeExists(path: String): Boolean = try {
        File(path).exists()
    } catch (_: Throwable) {
        false
    }

    private fun isPackageInstalled(pkg: String): Boolean = try {
        context.packageManager.getPackageInfo(pkg, 0)
        true
    } catch (_: PackageManager.NameNotFoundException) {
        false
    } catch (_: Throwable) {
        false
    }

    private fun getSystemProperty(key: String): String? {
        // 优先 getprop 命令（与 shell 同源、无 hidden API 依赖；SystemProperties 反射
        // 在部分系统对个别 key 返回空，实测 ro.debuggable 读不到而 ro.adb.secure 可以）。
        try {
            val p = Runtime.getRuntime().exec(arrayOf("getprop", key))
            val out = p.inputStream.bufferedReader().readText().trim()
            if (p.waitFor(1, java.util.concurrent.TimeUnit.SECONDS) &&
                p.exitValue() == 0 && out.isNotEmpty()
            ) {
                return out
            }
        } catch (_: Throwable) {
        }
        return try {
            val clazz = Class.forName("android.os.SystemProperties")
            val get = clazz.getMethod("get", String::class.java)
            (get.invoke(null, key) as? String)?.takeIf { it.isNotEmpty() }
        } catch (_: Throwable) {
            null
        }
    }

    companion object {
        /** su 常见路径（与 SecurityChannel.ROOT_PATHS 对齐并保持同步）。 */
        private val SU_PATHS = listOf(
            "/system/bin/su",
            "/system/xbin/su",
            "/system/sbin/su",
            "/sbin/su",
            "/su/bin/su",
            "/vendor/bin/su",
            "/data/local/su",
            "/data/local/bin/su",
            "/data/local/xbin/su",
            "/system/bin/.ext/.su",
            "/system/usr/we-need-root/su-backup",
            "/system/xbin/mu",
        )

        /** root 工具文件/目录特征（Magisk / KernelSU / APatch / SuperSU / busybox 等）。 */
        private val ROOT_TOOL_PATHS = listOf(
            "/system/bin/magisk",
            "/system/xbin/magisk",
            "/sbin/.magisk",
            "/data/adb/magisk",
            "/data/adb/magisk.db",
            "/data/adb/ksu",
            "/data/adb/ap",
            "/system/bin/daemonsu",
            "/system/xbin/daemonsu",
            "/system/etc/init.d/99SuperSUDaemon",
            "/system/app/Superuser.apk",
            "/system/app/SuperSU.apk",
            "/system/xbin/busybox",
            "/system/bin/busybox",
            "/data/adb/modules",
            "/data/adb/lspd",
            "/sbin/.core",
        )

        /** 常规 root 管理器 / root 相关工具的包名（Manifest <queries> 已声明）。 */
        private val ROOT_PACKAGES = listOf(
            "com.topjohnwu.magisk" to "Magisk",
            "io.github.vvb2060.magisk" to "Magisk (Delta/Alpha)",
            "io.github.huskydg.magisk" to "Magisk (Delta)",
            "me.weishu.kernelsu" to "KernelSU",
            "com.rifsxd.ksunext" to "KernelSU Next",
            "me.bmax.apatch" to "APatch",
            "com.noshufou.android.su" to "SuperSU",
            "eu.chainfire.supersu" to "SuperSU (Chainfire)",
            "com.koushikdutta.superuser" to "Superuser (ClockworkMod)",
            "com.thirdparty.superuser" to "Superuser",
            "com.kingroot.kinguser" to "KingRoot",
            "com.kingo.root" to "KingoRoot",
            "com.qihoo.permmgr" to "360 Root",
            "com.baidu.onekeyroot" to "百度一键 Root",
            "com.mgyun.shua.su" to "Root 大师",
            "com.zhiqupk.root.global" to "iRoot",
            "com.oushilin.root" to "iRoot (旧版)",
            "com.geohot.towelroot" to "Towelroot",
            "com.rootcloak" to "RootCloak",
            "com.rootcloakplus" to "RootCloak Plus",
            "com.tsng.hidemyapplist" to "Hide My Applist",
            "org.lsposed.manager" to "LSPosed Manager",
            "de.robv.android.xposed.installer" to "Xposed Installer",
            "org.meowcat.edxposed.manager" to "EdXposed Manager",
            "com.topjohnwu.magisk.manager" to "Magisk Manager (旧)",
            "com.noshufou.android.su.elite" to "SuperSU Elite",
            "com.dianxinos.optimizer.duplay" to "百度 Root 工具",
            "com.mgyun.shua.su.master" to "Root 大师 (旧)",
            "com.koushikdutta.rommanager" to "ROM Manager (root 管理)",
        )

        /** 可疑系统属性：key → 说明 → 命中值。 */
        private val SUSPICIOUS_PROPS = listOf(
            Triple("ro.debuggable", "ro.debuggable = 1（可调试构建）", "1"),
            Triple("ro.secure", "ro.secure = 0（adb 默认 root）", "0"),
            Triple("ro.adb.secure", "ro.adb.secure = 0（adb 无授权确认）", "0"),
        )
    }
}
