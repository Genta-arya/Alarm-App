package com.alarm.sync.sync_alarm

import android.app.NotificationManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import org.json.JSONObject

class GentaAlarmWidgetProvider : AppWidgetProvider() {

    companion object {
        const val ACTION_WIDGET_DISMISS = "com.alarm.ACTION_WIDGET_DISMISS"
        private const val PREFS_NAME = "FlutterSharedPreferences"

        fun updateAllWidgets(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, GentaAlarmWidgetProvider::class.java)
            )
            for (id in ids) {
                updateAppWidget(context, manager, id)
            }
        }

        fun updateAppWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val time = prefs.getString("flutter.genta_widget_time", "--:--") ?: "--:--"
            val label = prefs.getString("flutter.genta_widget_label", "Tidak ada alarm aktif")
                ?: "Tidak ada alarm aktif"
            val badge = prefs.getString("flutter.genta_widget_badge", "SINKRON") ?: "SINKRON"
            val isRinging = prefs.getBoolean("flutter.genta_widget_ringing", false)

            val views = RemoteViews(context.packageName, R.layout.genta_alarm_widget)
            views.setTextViewText(R.id.widget_time, time)
            views.setTextViewText(R.id.widget_label, label)
            views.setTextViewText(R.id.widget_badge, if (isRinging) "BERBUNYI" else badge)
            views.setTextViewText(R.id.widget_action_btn, if (isRinging) "Matikan" else "Buka")

            val openIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val openPending = PendingIntent.getActivity(
                context,
                1001,
                openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_root, openPending)

            if (isRinging) {
                val dismissIntent = Intent(context, GentaAlarmWidgetProvider::class.java).apply {
                    action = ACTION_WIDGET_DISMISS
                }
                val dismissPending = PendingIntent.getBroadcast(
                    context,
                    1002,
                    dismissIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                views.setOnClickPendingIntent(R.id.widget_action_btn, dismissPending)
            } else {
                views.setOnClickPendingIntent(R.id.widget_action_btn, openPending)
            }

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (appWidgetId in appWidgetIds) {
            updateAppWidget(context, appWidgetManager, appWidgetId)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_WIDGET_DISMISS) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val nid = prefs.getLong("flutter.genta_widget_ringing_nid", -1L).toInt()
            if (nid != -1) {
                val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                nm.cancel(nid)
            }

            val rawAlarm = prefs.getString("flutter.active_ringing_alarm_v1", null)
            val editor = prefs.edit()
                .putBoolean("flutter.genta_widget_ringing", false)
                .remove("flutter.active_ringing_alarm_v1")

            if (rawAlarm != null) {
                try {
                    val json = JSONObject(rawAlarm)
                    val alarmId = json.optString("id", "")
                    val isGlobal = json.optBoolean("isGlobal", false)
                    if (alarmId.isNotEmpty() && isGlobal) {
                        editor.putString("flutter.genta_pending_widget_dismiss_id", alarmId)
                    }
                } catch (_: Exception) {
                }
            }

            editor.apply()
            updateAllWidgets(context)
        }
    }
}
