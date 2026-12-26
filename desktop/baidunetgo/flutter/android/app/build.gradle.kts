plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.pengstem.baidunetgo"
    compileSdk = 36
    ndkVersion = "28.0.13004108"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.pengstem.baidunetgo"
        minSdk = 26
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // 正式发布由 Software-Repo 的构建脚本用 patchwork 密钥签名；
            // 这里用 debug 签名，保证 `flutter build apk --release` 能直接装。
            signingConfig = signingConfigs.getByName("debug")
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }

    // Go 核心以 libbngcore.so 的形式打进 jniLibs，由
    // tools/build-bngcore-android.sh 生成，不需要 NDK 参与编译。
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

dependencies {
    implementation("androidx.core:core-ktx:1.13.1")
    // Android 后台文件夹备份：WorkManager 周期任务 + 手动备份前台服务。
    // WorkManager 2.11.2 与旧 Kotlin 客户端使用的版本一致，缓存中已有。
    implementation("androidx.work:work-runtime-ktx:2.11.2")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    // 内置视频播放器用 ExoPlayer。不引入 video_player 插件：它依赖 media3 1.9.2
    // 与 DASH/RTSP/SmoothStreaming 三个我们用不到的扩展，而且离线缓存里没有
    // 它的源码包。这里直接用缓存中的 media3 1.11.1（只放 HLS 与普通 MP4）。
    implementation("androidx.media3:media3-exoplayer:1.11.1")
    implementation("androidx.media3:media3-exoplayer-hls:1.11.1")
    implementation("androidx.media3:media3-ui:1.11.1")
}

flutter {
    source = "../.."
}
