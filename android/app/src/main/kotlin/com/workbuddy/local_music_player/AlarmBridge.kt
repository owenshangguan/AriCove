package com.workbuddy.local_music_player

import android.app.Activity
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * 闹钟/常亮平台桥（AlarmBridge）——模块8：AlarmManager 精确触发 + 屏幕常亮。
 *
 * 职责：
 *   · MethodChannel "aricove/alarm"：精确闹钟的注册/取消/权限检查与引导；
 *   · EventChannel   "aricove/alarmEvents"：系统到点事件回推 Dart（Dart 侧负责
 *     选歌、响铃 UI 与播放；原生只负责"准时叫醒"）；
 *   · MethodChannel "aricove/keepawake"：FLAG_KEEP_SCREEN_ON 屏幕常亮（番茄钟等）。
 *
 * 设计取舍（如实说明）：
 *   · 精确闹钟用 setExactAndAllowWhileIdle（Doze 下也能触发）；
 *   · 未授予"精确闹钟"权限（Android 12+）时降级 setWindow（10 分钟窗口），
 *     Dart 侧在调度前会先查权限并引导授予，这里降级只是兜底，不假装精确；
 *   · 重启后系统会清掉已注册的闹钟：Dart 侧启动时按持久化闹钟列表 rescheduleAll
 *     恢复；App 被杀期间到点，原生只发全屏通知（点击打开 App），如实不静默播放。
 */
object AlarmBridge {
    private const val METHOD_CHANNEL = "aricove/alarm"
    private const val EVENT_CHANNEL = "aricove/alarmEvents"
    private const val KEEP_AWAKE_CHANNEL = "aricove/keepawake"

    /** Dart 事件流 sink（响铃事件回推）。 */
    private var eventSink: EventChannel.EventSink? = null

    fun register(activity: Activity, engine: FlutterEngine) {
        val messenger = engine.dartExecutor.binaryMessenger

        MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "hasExactPermission" -> result.success(hasExactPermission(activity))
                "requestExactPermission" -> {
                    requestExactPermission(activity)
                    // 引导后即时值可能仍为 false（设置页返回才刷新）；Dart 侧自行复查。
                    result.success(hasExactPermission(activity))
                }
                "scheduleExact" -> {
                    val alarmId = call.argument<String>("alarmId")
                    val epochMs = call.argument<Long>("epochMs")
                    if (alarmId == null || epochMs == null) {
                        result.error("bad_args", "alarmId/epochMs 必填", null)
                    } else {
                        try {
                            scheduleExact(activity, alarmId, epochMs)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("schedule_failed", e.message, null)
                        }
                    }
                }
                "cancelExact" -> {
                    val alarmId = call.argument<String>("alarmId")
                    if (alarmId == null) {
                        result.error("bad_args", "alarmId 必填", null)
                    } else {
                        cancelExact(activity, alarmId)
                        result.success(true)
                    }
                }
                "stopRingingNotification" -> {
                    AlarmNotifications.cancel(activity)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(messenger, EVENT_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(args: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(args: Any?) {
                    if (eventSink != null) eventSink = null
                }
            }
        )

        MethodChannel(messenger, KEEP_AWAKE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "setKeepScreenOn" -> {
                    val on = call.argument<Boolean>("on") ?: false
                    activity.runOnUiThread {
                        if (on) {
                            activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(true)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun hasExactPermission(ctx: Context): Boolean {
        val am = ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) am.canScheduleExactAlarms() else true
    }

    fun requestExactPermission(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        try {
            val intent = Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM)
                .setData(Uri.parse("package:${ctx.packageName}"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            ctx.startActivity(intent)
        } catch (_: Exception) {
            // 个别 ROM 无此设置页：退回应用详情页让用户手动开。
            try {
                ctx.startActivity(
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                        .setData(Uri.parse("package:${ctx.packageName}"))
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
            } catch (_: Exception) {
            }
        }
    }

    private fun alarmManager(ctx: Context): AlarmManager =
        ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager

    private fun pendingIntent(ctx: Context, alarmId: String): PendingIntent {
        val intent = Intent(ctx, AlarmReceiver::class.java)
            .setAction(AlarmNotifications.ACTION_ALARM_FIRE)
            .putExtra(AlarmNotifications.EXTRA_ALARM_ID, alarmId)
        return PendingIntent.getBroadcast(
            ctx,
            alarmId.hashCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    fun scheduleExact(ctx: Context, alarmId: String, epochMs: Long) {
        val am = alarmManager(ctx)
        val pi = pendingIntent(ctx, alarmId)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !am.canScheduleExactAlarms()) {
            // 未授精确权限的兜底：10 分钟窗口内近似触发（Dart 侧会先引导授权）。
            am.setWindow(AlarmManager.RTC_WAKEUP, epochMs, 10 * 60 * 1000L, pi)
        } else {
            am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, epochMs, pi)
        }
    }

    fun cancelExact(ctx: Context, alarmId: String) {
        alarmManager(ctx).cancel(pendingIntent(ctx, alarmId))
    }

    /** AlarmReceiver → Dart：App 活着时把触发事件推给 Dart（选歌与播放由 Dart 决定）。 */
    fun emitTrigger(alarmId: String) {
        val sink = eventSink ?: return
        sink.success(mapOf("alarmId" to alarmId, "triggeredAt" to System.currentTimeMillis()))
    }
}
