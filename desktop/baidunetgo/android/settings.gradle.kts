// Gradle settings for the BaiduNetGo Android side.
// The desktop app in the repository root is a Go application; this directory is
// the standalone Android project (Gradle needs its own settings file scope).

// The shared toolchain Gradle home on this machine ships an init script that
// forces `--offline` for another project. The Android scaffold needs repository
// access for plugins/dependencies that are not cached yet, so opt back in here.
// It is a no-op on machines without that init script.
gradle.startParameter.isOffline = false

pluginManagement {
    repositories {
        google {
            content {
                includeGroupByRegex("com\\.android.*")
                includeGroupByRegex("com\\.google.*")
                includeGroupByRegex("androidx.*")
            }
        }
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "BaiduNetGo"

include(":app")
