package com.alarm.sync.sync_alarm

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.BatteryManager
import android.os.PowerManager

/**
 * Tracks screen on/off and unlock events on this device in SharedPreferences for multi-device sleep detection.
 */
class SleepActivityReceiver : BroadcastReceiver() {

    companion object {
        @Volatile
        var onScreenStateChanged: ((isScreenOn: Boolean, isCharging: Boolean, nowMs: Long) -> Unit)? = null
    }

    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val nowMs = System.currentTimeMillis()

        val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        val isScreenOn = when (action) {
            Intent.ACTION_SCREEN_OFF -> false
            Intent.ACTION_SCREEN_ON, Intent.ACTION_USER_PRESENT -> true
            else -> pm.isInteractive
        }

        val bm = context.getSystemService(Context.BATTERY_SERVICE) as BatteryManager
        val isCharging = bm.isCharging

        prefs.edit()
            .putLong("flutter.genta_last_screen_active_ms", nowMs)
            .putBoolean("flutter.genta_is_screen_on", isScreenOn)
            .putBoolean("flutter.genta_is_charging", isCharging)
            .apply()

        onScreenStateChanged?.invoke(isScreenOn, isCharging, nowMs)
    }
}
