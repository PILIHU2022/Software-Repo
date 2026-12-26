// Root build script: declares plugin versions once for all modules.
// Plugin versions live in gradle/libs.versions.toml (version catalog).
plugins {
    alias(libs.plugins.android.application) apply false
    // Keeps the Kotlin Gradle plugin on the build classpath for the Android
    // and Compose plugins even though no module applies the JVM plugin now.
    alias(libs.plugins.kotlin.jvm) apply false
    alias(libs.plugins.kotlin.compose) apply false
}
