package de.dbauer.expensetracker

import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import de.dbauer.expensetracker.widget.ExpensesWidgetProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.system.exitProcess

class MainActivity : FlutterActivity() {
    private val channelName = "expenses_native"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setWidgetData" -> {
                        val title = call.argument<String>("title") ?: "Expenses"
                        val subtitle = call.argument<String>("subtitle") ?: ""
                        val accent = call.argument<String>("accent") ?: "#00C9B7"
                        getSharedPreferences(ExpensesWidgetProvider.PREFS_NAME, MODE_PRIVATE)
                            .edit()
                            .putString("title", title)
                            .putString("subtitle", subtitle)
                            .putString("accent", accent)
                            .apply()
                        ExpensesWidgetProvider.refreshAll(applicationContext)
                        result.success(true)
                    }
                    "restartApp" -> {
                        result.success(true)
                        Handler(Looper.getMainLooper()).postDelayed({
                            val intent = packageManager.getLaunchIntentForPackage(packageName)
                            if (intent != null) {
                                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
                                startActivity(intent)
                            }
                            finishAffinity()
                            exitProcess(0)
                        }, 200)
                    }
                    "getDynamicSeedColor" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            val color = applicationContext.resources.getColor(
                                android.R.color.system_accent1_600,
                                applicationContext.theme,
                            )
                            result.success(color)
                        } else {
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
