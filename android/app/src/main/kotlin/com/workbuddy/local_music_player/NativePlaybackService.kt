package com.workbuddy.local_music_player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.BitmapFactory
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.IBinder
import android.util.Log
import io.flutter.plugin.common.MethodChannel

/**
 * 原生媒体通知 + MediaSession 前台服务（v0.16.7）。
 *
 * 为什么不用 audio_service：
 *   - audio_service 0.18.19 的通知依赖它自己的会话与渠道，且历史上
 *     IMPORTANCE_LOW 导致锁屏不显示，多轮修复仍不稳定；
 *   - mpv_audio_kit 自带 MediaSession 但不发通知。
 * 这里自己掌控：
 *   1. 一个真正的 MediaSession（系统据此识别"正在播放音乐"，Android 13+
 *      的媒体控件、锁屏卡片、耳机键都来自它）；
 *   2. 一条 MediaStyle 前台通知（Android 11/12 的锁屏控件依赖通知）；
 *   3. 通知按钮 → 通过 MethodChannel 回调 Dart（切歌逻辑仍留在状态层）。
 */
class NativePlaybackService : Service() {

    companion object {
        private const val TAG = "NativeMedia"
        private const val CHANNEL_ID = "aricove_media_v3"
        private const val NOTIF_ID = 0x4152

        private const val ACTION_UPDATE = "com.workbuddy.local_music_player.UPDATE"
        private const val ACTION_PLAY = "com.workbuddy.local_music_player.PLAY"
        private const val ACTION_PAUSE = "com.workbuddy.local_music_player.PAUSE"
        private const val ACTION_NEXT = "com.workbuddy.local_music_player.NEXT"
        private const val ACTION_PREV = "com.workbuddy.local_music_player.PREV"
        private const val ACTION_STOP = "com.workbuddy.local_music_player.STOP"

        /** 由 MainActivity 注册，用于把通知/锁屏按钮回传给 Dart。 */
        var channel: MethodChannel? = null

        @Volatile
        private var instance: NativePlaybackService? = null

        /** 更新通知与会话（未播放时也会常驻通知，方便锁屏暂停/继续）。 */
        fun update(
            ctx: Context,
            title: String,
            artist: String,
            album: String,
            artPath: String?,
            durationMs: Long,
            positionMs: Long,
            playing: Boolean,
        ) {
            val intent = Intent(ctx, NativePlaybackService::class.java).apply {
                action = ACTION_UPDATE
                putExtra("title", title)
                putExtra("artist", artist)
                putExtra("album", album)
                putExtra("artPath", artPath)
                putExtra("durationMs", durationMs)
                putExtra("positionMs", positionMs)
                putExtra("playing", playing)
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    ctx.startForegroundService(intent)
                } else {
                    ctx.startService(intent)
                }
            } catch (e: Exception) {
                Log.w(TAG, "启动媒体通知服务失败", e)
            }
        }

        fun stop(ctx: Context) {
            try {
                ctx.stopService(Intent(ctx, NativePlaybackService::class.java))
            } catch (_: Exception) {
            }
        }
    }

    private var session: MediaSession? = null
    private var playing = false
    private var title = ""
    private var artist = ""
    private var album = ""
    private var artPath: String? = null
    private var durationMs = 0L
    private var positionMs = 0L
    private var foregroundStarted = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        createChannel()
        session = MediaSession(this, "AriCove").apply {
            setFlags(
                MediaSession.FLAG_HANDLES_MEDIA_BUTTONS or
                    MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS
            )
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() {
                    sendToDart("onPlay")
                }

                override fun onPause() {
                    sendToDart("onPause")
                }

                override fun onSkipToNext() {
                    sendToDart("onNext")
                }

                override fun onSkipToPrevious() {
                    sendToDart("onPrevious")
                }

                override fun onSeekTo(pos: Long) {
                    sendToDart("onSeekTo", pos)
                }

                override fun onStop() {
                    sendToDart("onStop")
                }
            })
            isActive = true
        }
        Log.i(TAG, "媒体会话服务已创建")
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                sendToDart("onStop")
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_PLAY -> sendToDart("onPlay")
            ACTION_PAUSE -> sendToDart("onPause")
            ACTION_NEXT -> sendToDart("onNext")
            ACTION_PREV -> sendToDart("onPrevious")
        }
        intent?.let {
            title = it.getStringExtra("title") ?: title
            artist = it.getStringExtra("artist") ?: artist
            album = it.getStringExtra("album") ?: album
            artPath = it.getStringExtra("artPath") ?: artPath
            durationMs = it.getLongExtra("durationMs", durationMs)
            positionMs = it.getLongExtra("positionMs", positionMs)
            playing = it.getBooleanExtra("playing", playing)
        }
        publish()
        return START_STICKY
    }

    override fun onDestroy() {
        try {
            session?.isActive = false
            session?.release()
        } catch (_: Exception) {
        }
        session = null
        if (foregroundStarted) {
            try {
                stopForeground(true)
            } catch (_: Exception) {
            }
            foregroundStarted = false
        }
        instance = null
        Log.i(TAG, "媒体会话服务已销毁")
    }

    private fun sendToDart(method: String, arg: Any? = null) {
        try {
            channel?.invokeMethod(method, arg)
        } catch (e: Exception) {
            Log.w(TAG, "回调 Dart 失败: $method", e)
        }
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val existing = nm.getNotificationChannel(CHANNEL_ID)
        if (existing == null) {
            val ch = NotificationChannel(
                CHANNEL_ID, "播放控制", NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "锁屏与状态栏的音乐播放控制"
                setShowBadge(false)
                enableVibration(false)
                setSound(null, null)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            nm.createNotificationChannel(ch)
        } else if (existing.importance < NotificationManager.IMPORTANCE_DEFAULT) {
            // 老版本可能被建成了 LOW：删掉重建（系统不允许直接改重要性）。
            nm.deleteNotificationChannel(CHANNEL_ID)
            val ch = NotificationChannel(
                CHANNEL_ID, existing.name, NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                setShowBadge(false)
                enableVibration(false)
                setSound(null, null)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            nm.createNotificationChannel(ch)
        }
    }

    private fun publish() {
        val s = session ?: return
        // 1. 会话元数据：锁屏标题/歌手/封面/时长
        val meta = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, artist)
            .putString(MediaMetadata.METADATA_KEY_ALBUM, album)
            .putLong(MediaMetadata.METADATA_KEY_DURATION, durationMs)
        loadArt()?.let {
            meta.putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, it)
            meta.putBitmap(MediaMetadata.METADATA_KEY_DISPLAY_ICON, it)
        }
        s.setMetadata(meta.build())

        // 2. 播放状态（系统据此画进度条与"正在播放"）
        val state = if (playing) {
            PlaybackState.STATE_PLAYING
        } else {
            PlaybackState.STATE_PAUSED
        }
        s.setPlaybackState(
            PlaybackState.Builder()
                .setActions(
                    PlaybackState.ACTION_PLAY or
                        PlaybackState.ACTION_PAUSE or
                        PlaybackState.ACTION_PLAY_PAUSE or
                        PlaybackState.ACTION_SKIP_TO_NEXT or
                        PlaybackState.ACTION_SKIP_TO_PREVIOUS or
                        PlaybackState.ACTION_SEEK_TO or
                        PlaybackState.ACTION_STOP
                )
                .setState(state, positionMs, if (playing) 1f else 0f)
                .build()
        )

        // 3. MediaStyle 通知
        val notification = buildNotification()
        try {
            if (!foregroundStarted) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    startForeground(
                        NOTIF_ID, notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                    )
                } else {
                    startForeground(NOTIF_ID, notification)
                }
                foregroundStarted = true
            } else {
                val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                nm.notify(NOTIF_ID, notification)
            }
        } catch (e: Exception) {
            Log.w(TAG, "前台通知失败", e)
        }
    }

    private fun loadArt() = try {
        val p = artPath
        if (p.isNullOrEmpty()) {
            null
        } else {
            BitmapFactory.decodeFile(p)
        }
    } catch (_: Exception) {
        null
    }

    private fun buildNotification(): Notification {
        val openIntent = packageManager.getLaunchIntentForPackage(packageName)?.apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentPi = PendingIntent.getActivity(
            this, 0, openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        builder
            .setSmallIcon(R.drawable.ic_stat_aricove)
            .setContentTitle(title.ifEmpty { "AriCove" })
            .setContentText(artist)
            .setSubText(album.ifEmpty { null })
            .setContentIntent(contentPi)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setOngoing(playing)
            .addAction(
                android.R.drawable.ic_media_previous, "上一首", actionPi(ACTION_PREV, 1)
            )
            .addAction(
                if (playing) android.R.drawable.ic_media_pause
                else android.R.drawable.ic_media_play,
                if (playing) "暂停" else "播放",
                actionPi(if (playing) ACTION_PAUSE else ACTION_PLAY, 2)
            )
            .addAction(
                android.R.drawable.ic_media_next, "下一首", actionPi(ACTION_NEXT, 3)
            )
        loadArt()?.let { builder.setLargeIcon(it) }
        builder.setStyle(
            Notification.MediaStyle()
                .setMediaSession(session?.sessionToken)
                .setShowActionsInCompactView(0, 1, 2)
        )
        return builder.build()
    }

    private fun actionPi(action: String, code: Int): PendingIntent {
        val intent = Intent(this, NativePlaybackService::class.java).apply {
            this.action = action
        }
        return PendingIntent.getService(
            this, code, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }
}

