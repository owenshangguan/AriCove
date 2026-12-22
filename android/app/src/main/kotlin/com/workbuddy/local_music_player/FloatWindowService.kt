package com.workbuddy.local_music_player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.IBinder
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.TextView

/**
 * 系统级悬浮歌词窗（v0.9.6）。
 *
 * 为什么要有它：之前悬浮歌词只是"应用内浮层"，切到桌面/别的 App 就看不到；
 * 而且 Manifest 里没有 SYSTEM_ALERT_WINDOW，用户在系统设置的悬浮窗列表里
 * 根本搜不到本应用。现在补齐三件事：
 *   ① Manifest 声明 SYSTEM_ALERT_WINDOW + 本服务；
 *   ② 授权后由本服务用 WindowManager 添加真正的系统悬浮窗；
 *   ③ 歌词文本/颜色/字号/透明度由 Dart 侧实时推送（update）。
 *
 * 交互：单指拖动移动位置；轻点回到 App；长按无动作（避免误触）。
 * 隐私：只绘制用户当前在听的歌词文本，不读取屏幕内容、不上传任何数据。
 */
class FloatWindowService : Service() {

    companion object {
        private const val TAG = "AriCoveOverlay"
        const val EXTRA_TEXT = "text"
        const val EXTRA_COLOR = "color"
        const val EXTRA_FONT_SIZE = "font_size"
        const val EXTRA_OPACITY = "opacity"
        const val EXTRA_MAX_LINES = "max_lines"
        const val EXTRA_UNDERLINE = "underline"
        // v0.11.0：把设置页里的位置/宽度/锁定/穿透也真下发，
        // 否则"设了位置却不动、设了穿透还挡手"——用户说的"外面那个大部分调不了"就是它。
        const val EXTRA_X_RATIO = "x_ratio"
        const val EXTRA_Y_RATIO = "y_ratio"
        const val EXTRA_MAX_WIDTH_RATIO = "max_width_ratio"
        const val EXTRA_CLICK_THROUGH = "click_through"
        const val EXTRA_LOCKED = "locked"
        // v0.16.5：当前行已唱比例 + 高亮色（逐字变色提示唱到哪儿）。
        const val EXTRA_HIGHLIGHT_RATIO = "highlight_ratio"
        const val EXTRA_HIGHLIGHT_COLOR = "highlight_color"
        private const val CHANNEL_ID = "aricove_floating_lyrics"
        private const val NOTIFICATION_ID = 4821
        private const val PREFS = "aricove_floating"
        private const val KEY_X = "x_ratio"
        private const val KEY_Y = "y_ratio"

        private var active: FloatWindowService? = null

        fun start(
            context: Context,
            text: String,
            color: Int,
            fontSize: Float,
            opacity: Float,
            maxLines: Int = 2,
            underline: Boolean = false,
            xRatio: Float = -1f,
            yRatio: Float = -1f,
            maxWidthRatio: Float = 0.9f,
            clickThrough: Boolean = false,
            locked: Boolean = false,
            highlightRatio: Float = 0f,
            highlightColor: Int = Color.WHITE
        ) {
            val intent = Intent(context, FloatWindowService::class.java).apply {
                putExtra(EXTRA_TEXT, text)
                putExtra(EXTRA_COLOR, color)
                putExtra(EXTRA_FONT_SIZE, fontSize)
                putExtra(EXTRA_OPACITY, opacity)
                putExtra(EXTRA_MAX_LINES, maxLines)
                putExtra(EXTRA_UNDERLINE, underline)
                putExtra(EXTRA_X_RATIO, xRatio)
                putExtra(EXTRA_Y_RATIO, yRatio)
                putExtra(EXTRA_MAX_WIDTH_RATIO, maxWidthRatio)
                putExtra(EXTRA_CLICK_THROUGH, clickThrough)
                putExtra(EXTRA_LOCKED, locked)
                putExtra(EXTRA_HIGHLIGHT_RATIO, highlightRatio)
                putExtra(EXTRA_HIGHLIGHT_COLOR, highlightColor)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun update(
            text: String?,
            color: Int?,
            fontSize: Float?,
            opacity: Float?,
            maxLines: Int?,
            underline: Boolean?,
            clickThrough: Boolean? = null,
            locked: Boolean? = null,
            maxWidthRatio: Float? = null,
            highlightRatio: Float? = null,
            highlightColor: Int? = null
        ) {
            active?.applyConfig(
                text, color, fontSize, opacity, maxLines, underline,
                clickThrough, locked, maxWidthRatio, highlightRatio, highlightColor
            )
        }

        fun stop(context: Context) {
            active?.removeWindow()
            context.stopService(Intent(context, FloatWindowService::class.java))
        }
    }

    private var windowManager: WindowManager? = null
    private var view: TextView? = null
    private var params: WindowManager.LayoutParams? = null

    private var text: String = ""
    private var textColor: Int = Color.WHITE
    private var fontSize: Float = 15f
    private var opacity: Float = 0.9f
    private var maxLines: Int = 2
    private var underline: Boolean = false
    private var xRatio: Float = 0.06f
    private var yRatio: Float = 0.18f
    private var maxWidthRatio: Float = 0.9f
    private var clickThrough: Boolean = false
    private var locked: Boolean = false
    private var highlightRatio: Float = 0f
    private var highlightColor: Int = Color.WHITE

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        active = this
        windowManager = getSystemService(WINDOW_SERVICE) as WindowManager
        // 上次拖到哪儿，这次就还在哪儿（用户拖完重启 App 不会跳回左上角）。
        val prefs = getSharedPreferences(PREFS, MODE_PRIVATE)
        xRatio = prefs.getFloat(KEY_X, xRatio)
        yRatio = prefs.getFloat(KEY_Y, yRatio)
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // 前台服务：Android 8+ 必须在 5 秒内 startForeground，否则系统直接杀进程。
        startForegroundCompat()
        intent?.let {
            text = it.getStringExtra(EXTRA_TEXT) ?: text
            textColor = it.getIntExtra(EXTRA_COLOR, textColor)
            fontSize = it.getFloatExtra(EXTRA_FONT_SIZE, fontSize)
            opacity = it.getFloatExtra(EXTRA_OPACITY, opacity)
            maxLines = it.getIntExtra(EXTRA_MAX_LINES, maxLines)
            underline = it.getBooleanExtra(EXTRA_UNDERLINE, underline)
            val rx = it.getFloatExtra(EXTRA_X_RATIO, -1f)
            val ry = it.getFloatExtra(EXTRA_Y_RATIO, -1f)
            if (rx >= 0f) xRatio = rx
            if (ry >= 0f) yRatio = ry
            maxWidthRatio = it.getFloatExtra(EXTRA_MAX_WIDTH_RATIO, maxWidthRatio)
            clickThrough = it.getBooleanExtra(EXTRA_CLICK_THROUGH, clickThrough)
            locked = it.getBooleanExtra(EXTRA_LOCKED, locked)
            highlightRatio = it.getFloatExtra(EXTRA_HIGHLIGHT_RATIO, highlightRatio)
            highlightColor = it.getIntExtra(EXTRA_HIGHLIGHT_COLOR, highlightColor)
        }
        ensureWindow()
        render()
        return START_STICKY
    }

    private fun startForegroundCompat() {
        // 只用两参版本：具体类型由 Manifest 的 foregroundServiceType 决定（specialUse）。
        // 为什么不用 mediaPlayback：audio_service 已占用该类型，同一类型第二个前台服务
        // 在 Android 14+ 会被系统拒绝，当时就会崩在 startForeground 上。
        startForeground(NOTIFICATION_ID, buildNotification())
    }

    private fun buildNotification(): Notification {
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setContentTitle("悬浮歌词已开启")
            .setContentText("歌词正在屏幕上显示；点通知回到 AriCove")
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentIntent(open)
            .setOngoing(true)
            .build()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            val channel = NotificationChannel(
                CHANNEL_ID,
                "悬浮歌词",
                NotificationManager.IMPORTANCE_MIN
            ).apply {
                description = "系统悬浮歌词运行时显示的低优先级通知"
                setShowBadge(false)
            }
            manager.createNotificationChannel(channel)
        }
    }

    private fun ensureWindow() {
        if (view != null) return
        val wm = windowManager ?: return
        val tv = TextView(this).apply {
            setTextColor(textColor)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, fontSize)
            typeface = Typeface.DEFAULT_BOLD
            setPadding(dp(16), dp(10), dp(16), dp(10))
            ellipsize = android.text.TextUtils.TruncateAt.END
            this.maxLines = maxLines
        }
        val lp = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            else
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.TYPE_PHONE,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS or
                if (clickThrough) WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE else 0,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
        }
        tv.setOnTouchListener(object : View.OnTouchListener {
            private var downX = 0f
            private var downY = 0f
            private var startX = 0
            private var startY = 0
            private var dragging = false

            override fun onTouch(v: View, event: MotionEvent): Boolean {
                // 锁定位置 / 点击穿透时不吃任何手势：既不拖动，也不误开 App。
                if (locked || clickThrough) return false
                when (event.action) {
                    MotionEvent.ACTION_DOWN -> {
                        downX = event.rawX
                        downY = event.rawY
                        startX = lp.x
                        startY = lp.y
                        dragging = false
                        return true
                    }
                    MotionEvent.ACTION_MOVE -> {
                        val dx = event.rawX - downX
                        val dy = event.rawY - downY
                        if (!dragging && (kotlin.math.abs(dx) > dp(6) ||
                                kotlin.math.abs(dy) > dp(6))
                        ) {
                            dragging = true
                        }
                        if (dragging) {
                            // v0.16.5：把窗口夹在屏幕内。FLAG_LAYOUT_NO_LIMITS 允许
                            // 拖出屏幕，原来没有边界判断，用户能把歌词滑到屏幕外找不回来。
                            val dm = resources.displayMetrics
                            val w = if (v.width > 0) v.width else dp(200)
                            val h = if (v.height > 0) v.height else dp(48)
                            val maxX = (dm.widthPixels - w).coerceAtLeast(0)
                            val maxY = (dm.heightPixels - h).coerceAtLeast(0)
                            lp.x = (startX + dx).toInt().coerceIn(0, maxX)
                            lp.y = (startY + dy).toInt().coerceIn(0, maxY)
                            try {
                                wm.updateViewLayout(v, lp)
                            } catch (_: Exception) {
                            }
                        }
                        return true
                    }
                    MotionEvent.ACTION_UP -> {
                        if (dragging) {
                            rememberPosition(lp, v)
                        } else {
                            openApp()
                        }
                        return true
                    }
                }
                return false
            }
        })
        try {
            wm.addView(tv, lp)
            view = tv
            params = lp
            // 宽度依赖测量结果，等第一帧布局完成再按比例摆位置。
            tv.post {
                applyWidthAndPosition()
            }
        } catch (e: Exception) {
            Log.w(TAG, "系统悬浮窗添加失败（可能权限被收回）", e)
            stopSelf()
        }
    }

    /** 按"屏宽/屏高比例"摆放窗口，并把最大宽度也按比例夹住。 */
    private fun applyWidthAndPosition() {
        val tv = view ?: return
        val lp = params ?: return
        val dm = resources.displayMetrics
        tv.maxWidth = (dm.widthPixels * maxWidthRatio.coerceIn(0.3f, 1f)).toInt()
        val w = if (tv.width > 0) tv.width else (dm.widthPixels * 0.6f).toInt()
        val h = if (tv.height > 0) tv.height else dp(48)
        lp.x = ((dm.widthPixels - w) * xRatio.coerceIn(0f, 1f)).toInt()
        lp.y = ((dm.heightPixels - h) * yRatio.coerceIn(0f, 1f)).toInt()
        try {
            windowManager?.updateViewLayout(tv, lp)
        } catch (_: Exception) {
        }
    }

    /** 拖动结束后把"相对位置"存下来（换分辨率也不跑偏）。 */
    private fun rememberPosition(lp: WindowManager.LayoutParams, v: View) {
        val dm = resources.displayMetrics
        val w = if (v.width > 0) v.width else 1
        val h = if (v.height > 0) v.height else 1
        val rx = (lp.x.toFloat() / (dm.widthPixels - w).coerceAtLeast(1)).coerceIn(0f, 1f)
        val ry = (lp.y.toFloat() / (dm.heightPixels - h).coerceAtLeast(1)).coerceIn(0f, 1f)
        xRatio = rx
        yRatio = ry
        getSharedPreferences(PREFS, MODE_PRIVATE).edit()
            .putFloat(KEY_X, rx).putFloat(KEY_Y, ry).apply()
    }

    private fun openApp() {
        try {
            startActivity(
                Intent(this, MainActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                }
            )
        } catch (e: Exception) {
            Log.w(TAG, "打开应用失败", e)
        }
    }

    private fun applyConfig(
        text: String?,
        color: Int?,
        fontSize: Float?,
        opacity: Float?,
        maxLines: Int?,
        underline: Boolean?,
        clickThrough: Boolean? = null,
        locked: Boolean? = null,
        maxWidthRatio: Float? = null,
        highlightRatio: Float? = null,
        highlightColor: Int? = null
    ) {
        if (text != null) this.text = text
        if (color != null) textColor = color
        if (fontSize != null) this.fontSize = fontSize
        if (opacity != null) this.opacity = opacity
        if (maxLines != null) this.maxLines = maxLines.coerceIn(1, 6)
        if (underline != null) this.underline = underline
        if (clickThrough != null) this.clickThrough = clickThrough
        if (locked != null) this.locked = locked
        if (maxWidthRatio != null) this.maxWidthRatio = maxWidthRatio
        if (highlightRatio != null) this.highlightRatio = highlightRatio
        if (highlightColor != null) this.highlightColor = highlightColor
        render()
    }

    private fun render() {
        val tv = view ?: return
        // 逐字高亮：当前行（第一行）已唱的字用高亮色，其余保持常规色。
        if (highlightRatio > 0f) {
            val firstEnd = text.indexOf('\n').let { if (it < 0) text.length else it }
            val cut = (firstEnd * highlightRatio).toInt().coerceIn(0, firstEnd)
            if (cut > 0) {
                val sp = android.text.SpannableString(text)
                sp.setSpan(
                    android.text.style.ForegroundColorSpan(highlightColor),
                    0, cut, android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE
                )
                tv.text = sp
            } else {
                tv.text = text
            }
        } else {
            tv.text = text
        }
        tv.setTextColor(textColor)
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, fontSize)
        tv.alpha = opacity.coerceIn(0.2f, 1f)
        // 行数 / 下划线由用户在外观设置里自选（第十批需求）。
        tv.maxLines = maxLines
        if (underline) {
            tv.paintFlags = tv.paintFlags or android.graphics.Paint.UNDERLINE_TEXT_FLAG
        } else {
            tv.paintFlags = tv.paintFlags and android.graphics.Paint.UNDERLINE_TEXT_FLAG.inv()
        }
        val bg = GradientDrawable().apply {
            cornerRadius = dp(14).toFloat()
            setColor(Color.argb(150, 0, 0, 0))
            setStroke(dp(1), Color.argb(40, 255, 255, 255))
        }
        tv.background = bg
        // 穿透/锁定要落到窗口标志上，否则"设了穿透还是挡住下面"。
        val lp = params
        if (lp != null) {
            lp.flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS or
                if (clickThrough) WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE else 0
            try {
                windowManager?.updateViewLayout(tv, lp)
            } catch (_: Exception) {
            }
        }
        // 宽度/位置可能刚变（设置页拖了滑杆），重新按比例摆放。
        tv.post { applyWidthAndPosition() }
    }

    private fun removeWindow() {
        val tv = view ?: return
        try {
            windowManager?.removeView(tv)
        } catch (_: Exception) {
        }
        view = null
        params = null
    }

    override fun onDestroy() {
        removeWindow()
        active = null
        super.onDestroy()
    }

    private fun dp(value: Int): Int =
        (value * resources.displayMetrics.density).toInt()
}
