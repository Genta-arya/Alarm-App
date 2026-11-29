package com.alarm.sync.sync_alarm

import android.app.Activity
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Process
import kotlin.system.exitProcess

/**
 * Out-of-process (:restart) trampoline activity (ProcessPhoenix pattern).
 * Terminates the old main process cleanly so Shorebird initializes the newly downloaded
 * OTA patch in a fresh process, then immediately relaunches [MainActivity] from the foreground
 * without triggering Android's "Force removing ActivityRecord: app died, no saved state".
 */
class RestartTrampolineActivity : Activity() {
    private val handler = Handler(Looper.getMainLooper())

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val mainPid = intent.getIntExtra(EXTRA_MAIN_PID, -1)
        if (mainPid != -1 && mainPid != Process.myPid()) {
            try {
                Process.killProcess(mainPid)
            } catch (_: Exception) {
            }
        }

        // Wait briefly for ActivityManagerService to finish reaping the old main process
        // before launching MainActivity in a brand-new main process.
        handler.postDelayed({
            relaunchMainActivity()
        }, 240L)
    }

    private fun relaunchMainActivity() {
        val launchIntent = Intent(applicationContext, MainActivity::class.java).apply {
            action = Intent.ACTION_MAIN
            addCategory(Intent.CATEGORY_LAUNCHER)
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TASK or
                    Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED or
                    Intent.FLAG_ACTIVITY_NO_ANIMATION
            )
        }

        // Arm an exact AlarmClock backup PendingIntent (900ms) in case an OEM ROM delays
        // cross-process activity start; MainActivity cancels it as soon as it boots.
        try {
            val pi = PendingIntent.getActivity(
                applicationContext,
                RESTART_ALARM_REQ_CODE,
                launchIntent,
                PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val am = getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val triggerAt = System.currentTimeMillis() + 900L
            am.setAlarmClock(AlarmManager.AlarmClockInfo(triggerAt, pi), pi)
        } catch (_: Exception) {
        }

        try {
            startActivity(launchIntent)
            overridePendingTransition(0, 0)
        } catch (_: Exception) {
        } finally {
            finish()
            overridePendingTransition(0, 0)
            handler.postDelayed({
                Process.killProcess(Process.myPid())
                exitProcess(0)
            }, 350L)
        }
    }

    companion object {
        private const val EXTRA_MAIN_PID = "extra_main_pid"
        const val RESTART_ALARM_REQ_CODE = 90912399

        fun cancelPendingRestartAlarm(context: Context) {
            try {
                val launchIntent = Intent(context.applicationContext, MainActivity::class.java).apply {
                    action = Intent.ACTION_MAIN
                    addCategory(Intent.CATEGORY_LAUNCHER)
                }
                val pi = PendingIntent.getActivity(
                    context.applicationContext,
                    RESTART_ALARM_REQ_CODE,
                    launchIntent,
                    PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
                )
                if (pi != null) {
                    val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
                    am.cancel(pi)
                    pi.cancel()
                }
            } catch (_: Exception) {
            }
        }

        fun triggerRestart(context: Context) {
            val intent = Intent(context, RestartTrampolineActivity::class.java).apply {
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TASK or
                        Intent.FLAG_ACTIVITY_NO_ANIMATION
                )
                putExtra(EXTRA_MAIN_PID, Process.myPid())
            }
            context.startActivity(intent)
        }
    }
}
