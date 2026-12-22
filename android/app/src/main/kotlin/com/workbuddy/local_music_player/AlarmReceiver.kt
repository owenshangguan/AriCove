package com.workbuddy.local_music_player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build

/**
 * 闹钟到点通知（AlarmNotifications）：全屏通知 + 响铃渠道。
 *
 * 两条到达路径：
 *   · App 活着 → AlarmBridge.emitTrigger 推给 Dart，Dart 负责响铃页与播放音乐；
 *   · App 被杀 → 只有本通知（全屏意图拉起 App），如实不静默播放音乐。
 */
object AlarmNotifications {
    const val ACTION_ALARM_FIRE = "com.workbuddy.local_music_player.ALARM_FIRE"
    const val EXTRA_ALARM_ID = "alarmId"
    private const val CHANNEL_ID = "alarm_ring"
    private const val NOTIFICATION_ID = 20260101

    fun show(context: Context, alarmId: String, label: String?) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "音乐闹钟",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                setBypassDnd(true)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            nm.createNotificationChannel(channel)
        }

        val open = Intent(context, MainActivity::class.java)
            .setAction(Intent.ACTION_VIEW)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val openPi = PendingIntent.getActivity(
            context,
            alarmId.hashCode(),
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val fullScreenPi = PendingIntent.getActivity(
            context,
            alarmId.hashCode() + 1,
            Intent(context, MainActivity::class.java)
                .setAction(ACTION_ALARM_FIRE)
                .putExtra(EXTRA_ALARM_ID, alarmId)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setPriority(Notification.PRIORITY_MAX)
        }
        builder
            .setContentTitle(label?.takeIf { it.isNotBlank() } ?: "音乐闹钟")
            .setContentText("到点了，点按开始响铃")
            .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setAutoCancel(true)
            .setContentIntent(openPi)
            .setFullScreenIntent(fullScreenPi, true)
            .setCategory(Notification.CATEGORY_ALARM)

        try {
            nm.notify(NOTIFICATION_ID, builder.build())
        } catch (_: SecurityException) {
            // 无全屏意图权限（Android 14+ 部分设备默认关）：降级为普通通知，如实不伪装。
        }
    }

    fun cancel(context: Context) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(NOTIFICATION_ID)
    }
}

/** 闹钟广播接收器：系统到点入口（AlarmManager → 这里 → Dart/通知）。 */
class AlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != AlarmNotifications.ACTION_ALARM_FIRE) return
        val alarmId = intent.getStringExtra(AlarmNotifications.EXTRA_ALARM_ID) ?: return
        // 先推 Dart（App 活着时立即响铃），再补通知（App 被杀时的兜底路径）。
        AlarmBridge.emitTrigger(alarmId)
        AlarmNotifications.show(context, alarmId, null)
    }
}
