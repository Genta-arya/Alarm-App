package com.alarm.sync.sync_alarm

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var sleepReceiverRegistered = false
    private var systemChannel: MethodChannel? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        RestartTrampolineActivity.cancelPendingRestartAlarm(applicationContext)

        if (!sleepReceiverRegistered) {
            sleepReceiverRegistered = true
            val filter = IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_USER_PRESENT)
            }
            applicationContext.registerReceiver(SleepActivityReceiver(), filter)
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.alarm/widget")
            .setMethodCallHandler { call, result ->
                if (call.method == "updateWidget") {
                    GentaAlarmWidgetProvider.updateAllWidgets(applicationContext)
                    result.success(true)
                } else {
                    result.notImplemented()
                }
            }

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.alarm/system")
        systemChannel = channel
        SleepActivityReceiver.onScreenStateChanged = { isScreenOn, isCharging, nowMs ->
            mainHandler.post {
                try {
                    systemChannel?.invokeMethod(
                        "onScreenStateChanged",
                        mapOf(
                            "isScreenOn" to isScreenOn,
                            "isCharging" to isCharging,
                            "lastScreenActiveMs" to nowMs
                        )
                    )
                } catch (_: Exception) {
                }
            }
        }
        channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "openBatteryOptimizationSettings" -> {
                        try {
                            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                                    data = Uri.parse("package:$packageName")
                                }
                            } else {
                                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                                    data = Uri.parse("package:$packageName")
                                }
                            }
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            openAppDetails()
                            result.success(true)
                        }
                    }
                    "openMiuiAutostart" -> {
                        val candidates = listOf(
                            ComponentName("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity"),
                            ComponentName("com.miui.securitycenter", "com.miui.permcenter.permissions.PermissionsEditorActivity")
                        )
                        var opened = false
                        for (comp in candidates) {
                            try {
                                val intent = Intent().apply {
                                    component = comp
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(intent)
                                opened = true
                                break
                            } catch (_: Exception) {
                            }
                        }
                        if (!opened) {
                            openAppDetails()
                        }
                        result.success(true)
                    }
                    "openAppDetails" -> {
                        openAppDetails()
                        result.success(true)
                    }
                    "getDevicePowerState" -> {
                        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                        val bm = getSystemService(Context.BATTERY_SERVICE) as BatteryManager
                        val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                        val lastMs = prefs.getLong("flutter.genta_last_screen_active_ms", System.currentTimeMillis())
                        result.success(
                            mapOf(
                                "isScreenOn" to pm.isInteractive,
                                "isCharging" to bm.isCharging,
                                "lastScreenActiveMs" to lastMs
                            )
                        )
                    }
                    "restartApp" -> {
                        result.success(true)
                        mainHandler.postDelayed({
                            try {
                                // Stop sticky foreground service before restarting so the old process
                                // exits cleanly; LocalAlarmService.init() restarts it upon relaunch.
                                try {
                                    val fgIntent = Intent().apply {
                                        component = ComponentName(
                                            packageName,
                                            "com.dexterous.flutterlocalnotifications.ForegroundService"
                                        )
                                    }
                                    applicationContext.stopService(fgIntent)
                                } catch (_: Exception) {
                                }
                                RestartTrampolineActivity.triggerRestart(applicationContext)
                                finishAffinity()
                                mainHandler.postDelayed({
                                    android.os.Process.killProcess(android.os.Process.myPid())
                                    kotlin.system.exitProcess(0)
                                }, 80L)
                            } catch (_: Exception) {
                            }
                        }, 100L)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        SleepActivityReceiver.onScreenStateChanged = null
        systemChannel = null
        super.onDestroy()
    }

    private fun openAppDetails() {
        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
            data = Uri.parse("package:$packageName")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }
}
