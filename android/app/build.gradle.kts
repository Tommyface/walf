import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

// 通用（fat）APK 的 ABI 白名单。
//
// 出通用包时依赖的 AAR 会带上 x86_64 的 .so（ffmpeg_kit / media_kit /
// sqlite3），但 app 自身的 libapp.so / libflutter.so / libduanju_core.so
// 只有 ARM 两份 —— 于是通用包里留着一个半套的 lib/x86_64/，既白占体积，
// 也可能让安装器按错误 ABI 校验后判「解析软件包失败」。
//
// 由 scripts/build_android.py 通过
// `ORG_GRADLE_PROJECT_universalAbiFilters=arm64-v8a,armeabi-v7a` 注入。
// 按 ABI 分包的构建不设这个属性，行为与原来完全一致。
val universalAbiFilters = providers.gradleProperty("universalAbiFilters").orNull
    ?.split(",")?.map { it.trim() }?.filter { it.isNotEmpty() }?.takeIf { it.isNotEmpty() }

// 通用包 versionCode 抬高。
//
// Flutter 的 --split-per-abi 会给分包加 ABI 偏移（FlutterPluginConstants
// 的 ABI_VERSION：armeabi-v7a=1、arm64-v8a=2、x86_64=4），即
//   armeabi-v7a → base + 1000
//   arm64-v8a   → base + 2000
//   universal   → base        ← 比谁都低
// 用户先装分包、再装通用包时安装器看到的是版本降级，很多 ROM 直接弹
// 「解析软件包失败」。这里给通用包加偏移，让它永远比分包高。
val universalVersionCodeOffset =
    providers.gradleProperty("universalVersionCodeOffset").orNull?.toIntOrNull()

val releaseKey = rootProject.file("key.properties")
val releaseProperties = Properties()
if (releaseKey.exists()) {
    releaseKey.inputStream().use { releaseProperties.load(it) }
}

android {
    namespace = "com.weft.player"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.weft.player"
        // 1.7.15：26 → 24。
        //
        // 目标是最广的安卓手机存量。Android 7.0 / 7.1（API 24 / 25）的低端机、
        // 老机、二手备用机仍然不少，minSdk 26 会把这些设备直接挡在安装门外
        // （INSTALL_FAILED_OLDER_SDK）。
        //
        // 为什么是 24 而不是更低：依赖里 minSdkVersion 最高的是
        // ffmpeg_kit_flutter_new_min_gpl（24）、video_player_android（24）、
        // shared_preferences_android（24），再往下会触发 manifest merger 失败。
        // 24 已能覆盖 7.x；5.x / 6.x（API 21-23）需要换掉 GPL 版 FFmpeg 才能再降。
        //
        // 注意：降 minSdk 只改这一行不够，原生库的编译目标（NDK 的
        // androidNN-clang）必须同步下调，见第 10 件的 build_native.py 改动。
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode + (universalVersionCodeOffset ?: 0)
        versionName = flutter.versionName
        manifestPlaceholders["appLabel"] = "澜影"
        // 通用包只保留 ARM 两套 ABI，见文件上方 universalAbiFilters 的说明。
        universalAbiFilters?.let { filters ->
            ndk {
                abiFilters.clear()
                abiFilters.addAll(filters)
            }
        }
    }

    signingConfigs {
        if (releaseKey.exists()) {
            create("release") {
                val rawStore = requireNotNull(releaseProperties.getProperty("storeFile"))
                storeFile = if (file(rawStore).exists()) file(rawStore) else rootProject.file(rawStore)
                storePassword = requireNotNull(releaseProperties.getProperty("storePassword"))
                keyAlias = requireNotNull(releaseProperties.getProperty("keyAlias"))
                keyPassword = requireNotNull(releaseProperties.getProperty("keyPassword"))
            }
        }
        // minSdk = 24 时 AGP 默认只出 v2 签名；只读 META-INF 证书的老安装器
        // （部分魔百和、老盒子）会判「解析软件包失败」。必须显式开 v1。
        all {
            enableV1Signing = true
            enableV2Signing = true
        }
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
        }
        release {
            signingConfig = signingConfigs.getByName(if (releaseKey.exists()) "release" else "debug")
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter { source = "../.." }

tasks.withType<JavaCompile>().configureEach {
    if (name.contains("Release")) {
        doFirst {
            val registrant = file("src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java")
            if (registrant.exists()) {
                val generated = registrant.readText()
                val integrationPlugin = Regex(
                    """(?s)    try \{\s*flutterEngine\.getPlugins\(\)\.add\(new dev\.flutter\.plugins\.integration_test\.IntegrationTestPlugin\(\)\);\s*\} catch \(Exception e\) \{[^}]*\}\s*"""
                )
                val release = generated.replace(integrationPlugin, "")
                if (release != generated) registrant.writeText(release)
            }
        }
    }
}
