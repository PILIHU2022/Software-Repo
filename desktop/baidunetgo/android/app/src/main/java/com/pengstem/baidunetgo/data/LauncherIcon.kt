package com.pengstem.baidunetgo.data

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import com.pengstem.baidunetgo.R

/**
 * The launcher-icon choices of the 启动图标 setting. Every choice is its own
 * `<activity-alias>` in the manifest targeting [com.pengstem.baidunetgo.MainActivity]
 * (`MainActivity` itself carries no launcher intent filter), so switching an
 * icon is only ever a pair of component-enabled flips — enable the new alias
 * first so at least one launcher component is alive at any moment.
 *
 * `Original` is the pre-existing generated vector adaptive icon; its alias
 * points straight at `@mipmap/ic_launcher`, so it ships no PNGs of its own.
 *
 * The same choice drives the notification shade: [statusIconRes] is the
 * monochrome 24 dp status-bar glyph and [notificationColorRes] its accent tint
 * (with no notification largeIcon, so ColorOS keeps the chosen art on the left).
 * [largeIconRes] is the launcher art rendered by [LauncherIconArt] for picker
 * thumbnails and the boot screen. [splashThemeRes] and [splashIconRes] drive the
 * Android 12+ cold-start splash: MainActivity persists [splashThemeRes] via
 * SplashScreen.setSplashScreenTheme so PMS uses it for subsequent cold starts,
 * and the base Theme.BaiduNetGo leaves windowSplashScreenAnimatedIcon unset so
 * a first launch without a persisted theme falls back to this alias's icon.
 */
enum class LauncherIcon(
    val labelRes: Int,
    /** Manifest alias class name, relative to the application id. */
    val alias: String,
    /** The launcher icon resource art (picker thumbnails and boot screen). */
    val largeIconRes: Int,
    /** Monochrome 24 dp status-bar glyph for notifications. */
    val statusIconRes: Int,
    /** Accent colour tinting the notification glyph and its actions. */
    val notificationColorRes: Int,
    /** Splash theme persisted via SplashScreen.setSplashScreenTheme. */
    val splashThemeRes: Int,
    /** Plain VectorDrawable drawn on the Splash theme's card background. */
    val splashIconRes: Int,
) {
    Classic(
        R.string.icon_classic,
        "com.pengstem.baidunetgo.LauncherClassic",
        R.mipmap.ic_launcher_classic,
        R.drawable.ic_stat_icon_classic,
        R.color.ic_stat_color_classic,
        R.style.Theme_BaiduNetGo_Splash_Classic,
        R.drawable.ic_splash_classic,
    ),
    International(
        R.string.icon_international,
        "com.pengstem.baidunetgo.LauncherIntl",
        R.mipmap.ic_launcher_intl,
        R.drawable.ic_stat_icon_intl,
        R.color.ic_stat_color_intl,
        R.style.Theme_BaiduNetGo_Splash_International,
        R.drawable.ic_splash_intl,
    ),
    Svip(
        R.string.icon_svip,
        "com.pengstem.baidunetgo.LauncherSvip",
        R.mipmap.ic_launcher_svip,
        R.drawable.ic_stat_icon_svip,
        R.color.ic_stat_color_svip,
        R.style.Theme_BaiduNetGo_Splash_Svip,
        R.drawable.ic_splash_svip,
    ),
    NewYear(
        R.string.icon_new_year,
        "com.pengstem.baidunetgo.LauncherOp",
        R.mipmap.ic_launcher_op,
        R.drawable.ic_stat_icon_op,
        R.color.ic_stat_color_op,
        R.style.Theme_BaiduNetGo_Splash_NewYear,
        R.drawable.ic_splash_op,
    ),
    Original(
        R.string.icon_original,
        "com.pengstem.baidunetgo.LauncherOriginal",
        R.mipmap.ic_launcher,
        R.drawable.ic_stat_icon_original,
        R.color.ic_launcher_background,
        R.style.Theme_BaiduNetGo_Splash_Original,
        R.drawable.ic_splash_original,
    ),
}

/**
 * Flips the manifest's launcher aliases through
 * [PackageManager.setComponentEnabledSetting]. Component work is cheap but
 * still binder IO: call it from a worker thread (the ViewModel does).
 */
object LauncherIcons {

    /** Package-scoped broadcast sent after the launcher icon actually changed. */
    const val ACTION_ICON_CHANGED = "com.pengstem.baidunetgo.action.LAUNCHER_ICON_CHANGED"

    /**
     * Enables [target]'s alias and, once it is in effect, disables every other
     * enabled alias (including the manifest-default Classic when another alias
     * was picked). The new component goes live **before** the old ones are
     * turned off, so the launcher never ends up with zero icons even if a later
     * call fails. Returns the icon actually enabled after the call: [target]
     * when it took effect, otherwise whatever alias is active (never claiming
     * [target] succeeded when PackageManager did not enable it).
     */
    fun apply(context: Context, target: LauncherIcon): LauncherIcon {
        val pm = context.packageManager
        val pkg = context.packageName
        val before = current(context)
        val targetComponent = ComponentName(pkg, target.alias)
        if (pm.getComponentEnabledSetting(targetComponent) != PackageManager.COMPONENT_ENABLED_STATE_ENABLED) {
            pm.setComponentEnabledSetting(
                targetComponent,
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                PackageManager.DONT_KILL_APP,
            )
        }
        if (effectivelyEnabled(pm, pkg, target)) {
            for (icon in LauncherIcon.entries) {
                if (icon == target || !effectivelyEnabled(pm, pkg, icon)) continue
                pm.setComponentEnabledSetting(
                    ComponentName(pkg, icon.alias),
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    PackageManager.DONT_KILL_APP,
                )
            }
        }
        val after = active(context)
        if (after != before) {
            notifyIconChanged(context)
        }
        return after
    }

    /**
     * The alias currently enabled: an explicitly enabled alias wins over the
     * manifest-default Classic; only when none is explicitly enabled does
     * Classic's DEFAULT state count as enabled. Null when no alias is enabled.
     */
    fun current(context: Context): LauncherIcon? {
        val pm = context.packageManager
        val pkg = context.packageName
        val explicit = LauncherIcon.entries.firstOrNull {
            pm.getComponentEnabledSetting(ComponentName(pkg, it.alias)) ==
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        }
        if (explicit != null) return explicit
        return if (effectivelyEnabled(pm, pkg, LauncherIcon.Classic)) LauncherIcon.Classic else null
    }

    /**
     * The icon in effect right now, read from the package manager so
     * background components (the backup service, WorkManager's worker) see
     * the same choice as the launcher entry without keeping any state of their
     * own. Falls back to Classic when no alias reports enabled.
     */
    fun active(context: Context): LauncherIcon = current(context) ?: LauncherIcon.Classic

    /**
     * Tells a running backup to repaint its notification with the new icon
     * and colour immediately instead of waiting for the next progress tick.
     * The broadcast only reaches this app (package-scoped) and is a no-op when
     * nothing is running; a failure must never undo the icon switch.
     */
    private fun notifyIconChanged(context: Context) {
        // Clear first, then broadcast: BackupService answers the broadcast by
        // reposting its live progress notification with the new icon, so a
        // post-broadcast cancel could race and remove that fresh notification.
        runCatching {
            com.pengstem.baidunetgo.service.BackupNotifications
                .clearStaleNotifications(context, includeProgress = true)
        }
        runCatching {
            context.sendBroadcast(
                Intent(ACTION_ICON_CHANGED).setPackage(context.packageName),
            )
        }
    }

    private fun effectivelyEnabled(
        pm: PackageManager,
        pkg: String,
        icon: LauncherIcon,
    ): Boolean = when (pm.getComponentEnabledSetting(ComponentName(pkg, icon.alias))) {
        PackageManager.COMPONENT_ENABLED_STATE_ENABLED -> true
        PackageManager.COMPONENT_ENABLED_STATE_DEFAULT -> icon == LauncherIcon.Classic
        else -> false
    }
}
