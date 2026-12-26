plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
}

// The Compose compiler treats types it cannot prove stable as unstable unless
// they are listed here: a listing row is then skippable, and changing the
// selection no longer recomposes the whole file list. Every entry is an
// immutable value type (see the file).
composeCompiler {
    stabilityConfigurationFiles.add(
        layout.projectDirectory.file("compose_compiler_config.conf"),
    )
}

// Version and update feed are injected by scripts/build-baidunetgo-kotlin.sh
// with -PbngVersionCode / -PbngVersionName / -PbngUpdateFeedUrl. The values
// below are only the local debug defaults: release APKs are built, versioned
// and signed by that script, which always passes the computed version (see
// its header for the VERSION/REVISION/BUILD_SEQ formula and the published
// version floors). A malformed property is a hard error, never a silent
// fallback to the debug defaults.
val bngVersionCode: Int = providers.gradleProperty("bngVersionCode").orNull
    ?.trim()
    ?.takeIf { it.isNotEmpty() }
    ?.let { value ->
        requireNotNull(value.toIntOrNull()?.takeIf { it > 0 }) {
            "bngVersionCode must be a positive integer, got '$value'"
        }
    }
    ?: 804
val bngVersionName: String = providers.gradleProperty("bngVersionName").orNull
    ?.trim()
    ?.takeIf { it.isNotEmpty() }
    ?: "0.8.4"
val bngUpdateFeedUrl: String = providers.gradleProperty("bngUpdateFeedUrl").orNull
    ?.trim()
    ?.takeIf { it.isNotEmpty() }
    ?: "https://software.sparkzh.top/baidunetgo/update.json"

android {
    namespace = "com.pengstem.baidunetgo"
    compileSdk = 37

    defaultConfig {
        applicationId = "com.pengstem.baidunetgo"
        minSdk = 26
        targetSdk = 37
        versionCode = bngVersionCode
        versionName = bngVersionName

        // The update feed the in-app update checker asks once per launch
        // (~30 s after sign-in) and from the 检查更新 settings row. Overridden
        // by -PbngUpdateFeedUrl when a build needs a different channel; the
        // Kotlin build script passes the same feed the Flutter Android build
        // links into libbngcore.so, so both apps check one URL.
        buildConfigField(
            "String",
            "UPDATE_FEED_URL",
            "\"${bngUpdateFeedUrl.replace("\\", "\\\\").replace("\"", "\\\"")}\"",
        )
    }

    // Development-only signing key. It lives inside the repository on purpose so
    // that every agent/machine can build a debug APK without touching ~/.android.
    // Never use this keystore for a release build.
    signingConfigs {
        create("dev") {
            storeFile = rootProject.file("keystore/dev.jks")
            storePassword = "baidunetgo-dev"
            keyAlias = "baidunetgo"
            keyPassword = "baidunetgo-dev"
        }
    }

    buildTypes {
        debug {
            signingConfig = signingConfigs.getByName("dev")
            isMinifyEnabled = false
        }
        release {
            isMinifyEnabled = false
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // The Go core is built by tools/build-bngcore-android.sh into
    // src/main/jniLibs/<abi>/libbngcore.so. Gradle only packages the already
    // built .so files; there is no NDK plugin or externalNativeBuild here.
    sourceSets {
        getByName("main") {
            jniLibs.srcDirs("src/main/jniLibs")
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    packaging {
        // Store the shared library uncompressed and page-aligned so Android 15+
        // can load the 16 KB-aligned libbngcore.so directly from the APK.
        jniLibs {
            useLegacyPackaging = false
        }
        resources {
            excludes += "/META-INF/{AL2.0,LGPL2.1}"
            // Some dependencies ship their license/notice files in the jar;
            // only one copy may end up in the APK.
            excludes += "/META-INF/LICENSE.md"
            excludes += "/META-INF/NOTICE.md"
            excludes += "/META-INF/LICENSE-notice.md"
        }
    }

    dependenciesInfo {
        // Keep dependency metadata out of the produced artifacts.
        includeInApk = false
        includeInBundle = false
    }

    testOptions {
        unitTests {
            // Robolectric needs the merged resources and manifest to inflate a
            // real Compose activity in a JVM test.
            isIncludeAndroidResources = true
            isReturnDefaultValues = true
        }
    }
}

// Robolectric needs its Android runtime jar (~100 MB) in a local directory; its
// own Maven fetcher would put it in ~/.m2, which is read-only on this machine.
// Resolve the jar through Gradle's repositories instead and copy it where
// Robolectric's LocalDependencyResolver looks (property below).
//
// The version is Robolectric's instrumented Android 13 (API 33) runtime, the
// SDK the screenshot test renders with. Bump it together with `robolectric` in
// gradle/libs.versions.toml when a newer runtime is needed.
val robolectricAndroidAll = "org.robolectric:android-all-instrumented:13-robolectric-9030017-i7"
val robolectricSdkRuntime by configurations.creating
dependencies {
    robolectricSdkRuntime(robolectricAndroidAll)
}

val fetchRobolectricSdkRuntime by tasks.registering(Copy::class) {
    from(robolectricSdkRuntime)
    into(layout.buildDirectory.dir("robolectric-sdk"))
}

// The screenshot test renders with native graphics (needs CPU Skia, no device)
// and writes its PNGs into android/screenshots/.
tasks.withType<Test>().configureEach {
    dependsOn(fetchRobolectricSdkRuntime)
    systemProperty("robolectric.dependency.dir", layout.buildDirectory.dir("robolectric-sdk").get().asFile.absolutePath)
    systemProperty("screenshot.dir", rootProject.layout.projectDirectory.dir("screenshots").asFile.absolutePath)
    maxHeapSize = "2g"
    // The Go-bridge host test loads the desktop build of libbngcore.so when a
    // caller points -Dbngcore.library.dir at it (see tools/build-bngcore-desktop.sh);
    // without the property the test is skipped, so normal unit tests stay pure JVM.
    providers.systemProperty("bngcore.library.dir").orNull?.let { dir ->
        systemProperty("bngcore.library.dir", dir)
        systemProperty("java.library.path", dir)
    }
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)

    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.ui.graphics)
    implementation(libs.androidx.compose.ui.tooling.preview)
    implementation(libs.androidx.compose.material3)

    // App state, scheduling, storage and media access for the Android half.
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.work.runtime.ktx)
    implementation(libs.androidx.documentfile)
    implementation(libs.coil.compose)
    implementation(libs.coil.network.okhttp)
    // In-app video playback: ExoPlayer over HLS, with the netdisk's session
    // cookies and media headers on every playlist/segment request.
    implementation(libs.androidx.media3.exoplayer)
    implementation(libs.androidx.media3.exoplayer.hls)
    implementation(libs.androidx.media3.ui)
    implementation(libs.androidx.media3.datasource.okhttp)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.kotlinx.serialization.json)
    // The local Go core client talks HTTP/JSON + SSE to 127.0.0.1.
    implementation(libs.okhttp)
    implementation(libs.kotlinx.coroutines.core)

    testImplementation(libs.junit)
    // Robolectric + Compose UI test render the real screens on the JVM and
    // capture them to PNG (no emulator on this machine).
    testImplementation(libs.robolectric)
    testImplementation(platform(libs.androidx.compose.bom))
    testImplementation(libs.androidx.compose.ui.test.junit4)
    testImplementation(libs.androidx.test.core)
    testImplementation(libs.androidx.test.core.ktx)
    testImplementation(libs.androidx.test.ext.junit)

    debugImplementation(libs.androidx.compose.ui.tooling)
    // Registers the empty ComponentActivity the Compose test rule launches.
    debugImplementation(libs.androidx.compose.ui.test.manifest)
}
