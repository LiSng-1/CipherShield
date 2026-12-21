import java.io.FileInputStream
import java.io.ByteArrayOutputStream
import java.security.KeyStore
import java.security.MessageDigest
import java.security.cert.X509Certificate
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 发布签名：仓库不入库 keystore。存在 android/key.properties 时用发布密钥，
// 否则沿用 Flutter 模板的 debug 签名（仅本地调试可用，check-release-apk.sh 会给出提示）。
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

// 完整性严格模式 / 证书钉扎（docs/02 §7.8，Step 1）：
// release 且存在发布签名配置（key.properties）时，从发布 keystore 读取 keyAlias 对应 X.509 证书，
// 对 DER 编码算 SHA-256（与 apksigner --print-certs 的 certificate SHA-256 digest 同一定义），
// 注入 BuildConfig.INTEGRITY_CERT_SHA256；同时 INTEGRITY_STRICT=true。
// debug/profile 不覆盖 → 继承 defaultConfig 的 false/""（安全默认：非严格不产生销毁命中）。
// 错误只输出 keystore 路径与异常类型，不输出口令或异常消息。
fun sha256ReleaseCert(storeFile: File, storePassword: String, keyAlias: String): String {
    require(storeFile.isFile) { "release keystore not found: ${storeFile.absolutePath}" }
    var last: Exception? = null
    for (type in listOf("PKCS12", "JKS")) { // 当前 keystore 为 PKCS12；保留 JKS 回退
        try {
            val ks = KeyStore.getInstance(type)
            FileInputStream(storeFile).use { ks.load(it, storePassword.toCharArray()) }
            val cert = ks.getCertificate(keyAlias) as? X509Certificate
                ?: error("keyAlias not found: $keyAlias")
            return MessageDigest.getInstance("SHA-256").digest(cert.encoded)
                .joinToString("") { "%02x".format(it) }
        } catch (e: Exception) {
            last = e
        }
    }
    throw GradleException(
        "无法从发布 keystore 读取证书指纹: ${storeFile.absolutePath} (${last?.javaClass?.simpleName})"
    )
}

// 仅当 key.properties 存在时计算（与 signingConfigs.create("release") 的 file(...) 解析基准一致）；
// 无发布签名配置时 release 回退 debug 签名，pin 为空且 strict=false（门禁会拒绝此类包发布）。
val releaseCertSha256: String = if (keystorePropertiesFile.exists()) {
    sha256ReleaseCert(
        file(keystoreProperties["storeFile"] as String),
        keystoreProperties["storePassword"] as String,
        keystoreProperties["keyAlias"] as String
    )
} else {
    ""
}

android {
    namespace = "com.ciphershield.app"
    compileSdk = flutter.compileSdkVersion
    // 已安装的最新侧载 NDK；jni_flutter/url_launcher/video_player 要求 >= 28.2。
    ndkVersion = "29.0.14206865"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // 注入 INTEGRITY_STRICT / INTEGRITY_CERT_SHA256 需要生成 BuildConfig（app 模块原未开启）。
    buildFeatures {
        buildConfig = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.ciphershield.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // 完整性严格模式默认关闭（debug/profile 继承）；release 构建类型见下方覆盖。
        buildConfigField("boolean", "INTEGRITY_STRICT", "false")
        buildConfigField("String", "INTEGRITY_CERT_SHA256", "\"\"")
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            // release + 存在发布签名配置 → 严格模式（证书钉扎 + 清单/未列项按确凿类）。
            // release 无 key.properties（回退 debug 签名）→ 非严格；门禁因证书不是期望发布证书而拒绝发布。
            buildConfigField("boolean", "INTEGRITY_STRICT", if (keystorePropertiesFile.exists()) "true" else "false")
            buildConfigField("String", "INTEGRITY_CERT_SHA256", "\"$releaseCertSha256\"")
        }
    }

    packaging {
        jniLibs {
            // APK 完整性清单（assets/integrity.json）按字节哈希校验 .so，
            // 禁止 AGP 剥离 native 符号改变字节导致运行时假阳性（docs/02 §7.8）。
            // 只保留自有内核 libcbx_core.so 的符号；libflutter/libapp/libpdfium 交给 AGP 正常
            // strip（否则 libflutter.so 会从 ~10MB 膨胀到 160MB×3），其最终字节由
            // gen-integrity.py generate --from-apk 二遍清单覆盖。
            keepDebugSymbols += "**/libcbx_core.so"
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// ---- 发布防呆：严格 release 的 APK 必须与随包完整性清单一致 ----
// 裸 `flutter build apk --release` 不会刷新 assets/integrity.json；陈旧清单会让已安装的
// 严格 release 在下次冷启动把官方更新误判为篡改并触发自毁（销毁保险库）。
// assembleRelease 结束后自动 verify，不一致则构建失败。只有封闭发布脚本在中间轮次
// 通过 ORG_GRADLE_PROJECT_CBX_ALLOW_STALE_INTEGRITY=1 放行；该脚本随后自己执行
// generate --from-apk 并重新 verify/gate，最终交付仍以校验通过为准。
val verifyReleaseIntegrity = tasks.register<Exec>("verifyReleaseIntegrity") {
    group = "verification"
    description = "Verify embedded integrity manifest matches the release APK"
    workingDir = rootProject.projectDir.parentFile.parentFile
    val apk = layout.buildDirectory.file("outputs/apk/release/app-release.apk")
    val allowStale =
        providers.gradleProperty("CBX_ALLOW_STALE_INTEGRITY").orNull == "1"
    onlyIf { keystorePropertiesFile.exists() && apk.get().asFile.isFile }
    doFirst {
        val python = if (System.getProperty("os.name").startsWith("Windows")) "python" else "python3"
        commandLine(python, "tools/gen-integrity.py", "verify", apk.get().asFile.absolutePath)
        if (allowStale) {
            // 中间轮次由封闭脚本负责判定漂移；这里不因陈旧清单中断打包循环。
            isIgnoreExitValue = true
            val sink = ByteArrayOutputStream()
            standardOutput = sink
            errorOutput = sink
        }
    }
    doLast {
        logger.lifecycle(
            if (allowStale) {
                "[integrity] 中间轮次跳过门禁；由 tools/build-release-apk.sh 重新生成清单并校验最终包"
            } else {
                "[integrity] release APK 与随包完整性清单一致"
            }
        )
    }
}
tasks.matching { it.name == "assembleRelease" }.configureEach {
    finalizedBy(verifyReleaseIntegrity)
}
