package com.workbuddy.local_music_player

import android.Manifest
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.media.MediaCodecList
import android.media.MediaRecorder
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.PowerManager
import android.provider.MediaStore
import android.provider.Settings
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * 应用能力桥（v0.9.6 第七批）：
 *
 *   aricove/capability —— 运行时权限统一申请（麦克风 / 定位 / 通知）；
 *                         "显示在其他应用上层"权限的查询与跳转。
 *   aricove/overlay    —— 系统级悬浮歌词窗（FloatWindowService）的显示/更新/隐藏。
 *   aricove/recorder   —— 录音（MediaRecorder）：开始 / 停止 / 取消。
 *
 * 为什么要集中一处：用户明确要求"以后要用到其他功能时都自动去申请必要的权限，
 * 让系统弹出授权给用户操作；遇到不可跨越的系统级阻碍就引导用户手动开启"。
 * 于是所有权限都从这里走，授权状态如实回传，UI 只在真的拿不到时给手动引导。
 *
 * 隐私：录音只写入应用私有目录（filesDir/recordings），不上传、不读他人文件。
 */
class AppCapabilityBridge private constructor(private val activity: Activity) :
    MethodChannel.MethodCallHandler {

    companion object {
        private const val TAG = "AriCoveCap"
        private const val REQ_PERMISSION_BASE = 9300

        private var instance: AppCapabilityBridge? = null

        /** 权限请求码 → 等待结果的回调。 */
        private val pending = HashMap<Int, MethodChannel.Result>()
        private var nextRequestCode = REQ_PERMISSION_BASE

        fun register(activity: Activity, engine: FlutterEngine) {
            val bridge = AppCapabilityBridge(activity)
            instance = bridge
            val messenger = engine.dartExecutor.binaryMessenger
            MethodChannel(messenger, "aricove/capability").setMethodCallHandler(bridge)
            MethodChannel(messenger, "aricove/overlay").setMethodCallHandler(bridge)
            MethodChannel(messenger, "aricove/recorder").setMethodCallHandler(bridge)
        }

        /** MainActivity.onRequestPermissionsResult 转发到这里；返回 true 表示已消费。 */
        fun onRequestPermissionsResult(
            requestCode: Int,
            grantResults: IntArray
        ): Boolean {
            val result = pending.remove(requestCode) ?: return false
            val granted = grantResults.isNotEmpty() &&
                grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            result.success(granted)
            return true
        }
    }

    private var recorder: MediaRecorder? = null
    private var recordFile: File? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            // ── 权限 ──
            "requestMicrophone" -> requestPermission(
                result, arrayOf(Manifest.permission.RECORD_AUDIO)
            )
            // v0.16.2：天气只要城市级精度 → 只申请粗略定位，不再要精确位置。
            "requestLocation" -> requestPermission(
                result, arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION)
            )
            "requestNotification" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    requestPermission(
                        result, arrayOf(Manifest.permission.POST_NOTIFICATIONS)
                    )
                } else {
                    result.success(true)
                }
            }
            "hasPermission" -> {
                val name = call.argument<String>("name") ?: ""
                val perm = when (name) {
                    "microphone" -> Manifest.permission.RECORD_AUDIO
                    "location" -> Manifest.permission.ACCESS_COARSE_LOCATION
                    "notification" -> if (Build.VERSION.SDK_INT >= 33)
                        Manifest.permission.POST_NOTIFICATIONS else null
                    else -> null
                }
                result.success(
                    perm == null || activity.checkSelfPermission(perm) ==
                        PackageManager.PERMISSION_GRANTED
                )
            }
            // v0.16.2：本机**硬件音频解码器**能力（格式页标注"硬件/软件"用）。
            // 只列非软件实现、且声明支持 audio/* 的解码器 MIME。
            "audioHardwareCodecs" -> {
                val mimes = LinkedHashSet<String>()
                try {
                    val list = MediaCodecList(MediaCodecList.REGULAR_CODECS)
                    for (info in list.codecInfos) {
                        if (info.isEncoder) continue
                        val softwareOnly =
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                                info.isSoftwareOnly
                            } else {
                                val n = info.name.lowercase(Locale.US)
                                n.contains("google") || n.contains("ffmpeg") ||
                                    n.contains(".sw.")
                            }
                        if (softwareOnly) continue
                        for (type in info.supportedTypes) {
                            if (type.startsWith("audio/")) mimes.add(type)
                        }
                    }
                    result.success(mimes.toList())
                } catch (e: Exception) {
                    Log.w(TAG, "audioHardwareCodecs failed", e)
                    result.success(emptyList<String>())
                }
            }
            "canDrawOverlay" -> result.success(Settings.canDrawOverlays(activity))
            "getLocation" -> {
                // 只取"系统最后一次已知位置"：不做持续定位、不常驻 GPS，
                // 够天气用（城市级精度），也最省电。
                if (activity.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) !=
                    PackageManager.PERMISSION_GRANTED
                ) {
                    result.error("no_permission", "没有定位权限", null)
                    return
                }
                val manager =
                    activity.getSystemService(Context.LOCATION_SERVICE) as LocationManager
                var best: Location? = null
                for (provider in listOf(
                    LocationManager.NETWORK_PROVIDER,
                    LocationManager.GPS_PROVIDER
                )) {
                    try {
                        val candidate = manager.getLastKnownLocation(provider) ?: continue
                        val current = best
                        if (current == null || candidate.time > current.time) {
                            best = candidate
                        }
                    } catch (_: Exception) {
                    }
                }
                val fix = best
                if (fix == null) {
                    result.error(
                        "no_fix",
                        "还没有定位结果：请先打开手机的定位开关，或改用手动填城市",
                        null
                    )
                } else {
                    result.success(
                        mapOf("lat" to fix.latitude, "lon" to fix.longitude)
                    )
                }
            }
            "openOverlaySettings" -> {
                try {
                    activity.startActivity(
                        Intent(
                            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            Uri.parse("package:${activity.packageName}")
                        )
                    )
                    result.success(true)
                } catch (e: Exception) {
                    result.error("open_failed", e.message ?: "无法打开悬浮窗权限页", null)
                }
            }
            // 电池优化白名单设置页（后台保活：不申请特殊权限，只把用户送到系统页面）。
            "openBatterySettings" -> {
                try {
                    val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                    } else {
                        Intent(Settings.ACTION_SETTINGS)
                    }
                    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    activity.startActivity(intent)
                    result.success(true)
                } catch (e: Throwable) {
                    result.success(false)
                }
            }
            "openAppSettings" -> {
                try {
                    activity.startActivity(
                        Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.parse("package:${activity.packageName}")
                        )
                    )
                    result.success(true)
                } catch (e: Exception) {
                    result.error("open_failed", e.message ?: "无法打开应用设置", null)
                }
            }

            // ── 存储权限（字体扫描用） ──
            // Android 13+ 媒体权限不覆盖 .ttf/.otf 这类文档，只能走"所有文件访问"。
            "canManageAllFiles" -> result.success(canManageAllFiles())
            "requestAllFilesAccess" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    try {
                        activity.startActivity(
                            Intent(
                                Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                                Uri.parse("package:${activity.packageName}")
                            )
                        )
                        result.success(false) // 需用户手动开启，回来后再查
                    } catch (e: Exception) {
                        try {
                            activity.startActivity(
                                Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)
                            )
                            result.success(false)
                        } catch (e2: Exception) {
                            result.error("open_failed", e2.message ?: "无法打开所有文件访问设置", null)
                        }
                    }
                } else {
                    // Android 10/11 及以下：普通读存储权限即可。
                    requestPermission(
                        result, arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
                    )
                }
            }

            // ── 系统悬浮窗 ──
            "showOverlay" -> {
                if (!Settings.canDrawOverlays(activity)) {
                    // 权限没给：如实返回 false，Dart 侧负责引导去系统设置。
                    result.success(false)
                    return
                }
                val text = call.argument<String>("text") ?: ""
                // 关键修复（第十批）：Flutter 侧 Color.value 是 0xFFxxxxxx 这样的
                // **无符号 32 位**整数，StandardMessageCodec 会把它编码成 Java Long，
                // 原来写 argument<Int>() 时直接 ClassCastException：
                //   java.lang.Long cannot be cast to java.lang.Integer
                // 用户看到的现象就是"权限给了，悬浮歌词还是只能在应用内显示"。
                // 统一按 Number 收再 toInt()，并保留低位 ARGB。
                val color = (call.argument<Number>("color") ?: 0xFFFFFFFF.toInt()).toInt()
                val fontSize = (call.argument<Number>("fontSize") ?: 15.0).toFloat()
                val opacity = (call.argument<Number>("opacity") ?: 0.9).toFloat()
                val maxLines = (call.argument<Number>("maxLines") ?: 2).toInt().coerceIn(1, 6)
                val underline = call.argument<Boolean>("underline") ?: false
                // v0.11.0：位置/宽度/穿透/锁定也要真下发（设置页调了就得动）。
                val xRatio = (call.argument<Number>("xRatio") ?: -1).toFloat()
                val yRatio = (call.argument<Number>("yRatio") ?: -1).toFloat()
                val maxWidthRatio =
                    (call.argument<Number>("maxWidthRatio") ?: 0.9).toFloat()
                val clickThrough = call.argument<Boolean>("clickThrough") ?: false
                val locked = call.argument<Boolean>("locked") ?: false
                val highlightRatio =
                    (call.argument<Number>("highlightRatio") ?: 0f).toFloat()
                val highlightColor =
                    (call.argument<Number>("highlightColor"))?.toInt()
                        ?: 0xFFFFFFFF.toInt()
                FloatWindowService.start(
                    activity, text, color, fontSize, opacity, maxLines, underline,
                    xRatio, yRatio, maxWidthRatio, clickThrough, locked,
                    highlightRatio, highlightColor
                )
                result.success(true)
            }
            "updateOverlay" -> {
                FloatWindowService.update(
                    text = call.argument<String>("text"),
                    color = (call.argument<Number>("color"))?.toInt(),
                    fontSize = (call.argument<Number>("fontSize"))?.toFloat(),
                    opacity = (call.argument<Number>("opacity"))?.toFloat(),
                    maxLines = (call.argument<Number>("maxLines"))?.toInt(),
                    underline = call.argument<Boolean>("underline"),
                    clickThrough = call.argument<Boolean>("clickThrough"),
                    locked = call.argument<Boolean>("locked"),
                    maxWidthRatio = (call.argument<Number>("maxWidthRatio"))?.toFloat(),
                    highlightRatio = (call.argument<Number>("highlightRatio"))?.toFloat(),
                    highlightColor = (call.argument<Number>("highlightColor"))?.toInt()
                )
                result.success(true)
            }
            "hideOverlay" -> {
                FloatWindowService.stop(activity)
                result.success(true)
            }

            // ── 录音 ──
            "startRecording" -> startRecording(result)
            "stopRecording" -> stopRecording(result)
            "cancelRecording" -> {
                cancelRecording()
                result.success(null)
            }
            // 删除一条录音：私有副本 + 公共「Music/AriCove/录音」里的同名副本一起删，
            // 否则用户在列表里删了，公共目录那份还在（之前"删除没反应"就是这么来的）。
            "deleteRecording" -> {
                val path = call.argument<String>("path")
                val name = call.argument<String>("name")
                result.success(deleteRecording(path, name))
            }
            "recordingState" -> result.success(recorder != null)
            // v0.14.0（第十四批"扫描不到音乐"加固）：媒体音频权限改走**原生直申**——
            // 第三方权限插件在部分机型/系统版本上会静默失败（不弹窗直接返回拒绝），
            // 导致扫描永远 0 首。这里用 Activity.requestPermissions 经典路径，
            // Android 13+ 申请 READ_MEDIA_AUDIO，12 及以下申请 READ_EXTERNAL_STORAGE。
            "requestMediaAudio" -> {
                val perms = if (Build.VERSION.SDK_INT >= 33) {
                    arrayOf(Manifest.permission.READ_MEDIA_AUDIO)
                } else {
                    arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
                }
                requestPermission(result, perms)
            }
            // v0.16.0（锁屏控制台修复）：通知权限也改**原生直申**——
            // 通知权限被拒时 Android 13+ 直接隐藏媒体通知，锁屏/状态栏
            // 就没有播放操作台；此前走第三方插件，与扫描权限一样存在
            // 静默失败的可能。Android 12 及以下无需运行时通知权限。
            "requestNotificationPermission" -> {
                if (Build.VERSION.SDK_INT >= 33) {
                    requestPermission(result, arrayOf(Manifest.permission.POST_NOTIFICATIONS))
                } else {
                    result.success(true)
                }
            }
            // v0.16.5（保活加固）：播放期间持有 PARTIAL_WAKE_LOCK，
            // 避免息屏/后台调度把进程挂起导致"播一会儿就被杀"。
            "acquireWakeLock" -> {
                acquireWakeLock()
                result.success(true)
            }
            "releaseWakeLock" -> {
                releaseWakeLock()
                result.success(true)
            }
            // v0.16.6：修复 audio_service 硬编码的 IMPORTANCE_LOW 通知渠道
            // —— Android 8+ 的 IMPORTANCE_LOW 通知**不会显示在锁屏**。
            // 必须先删后建（系统不允许修改已有渠道的 importance）。
            "fixNotificationChannel" -> {
                fixNotificationChannel()
                result.success(true)
            }
            // v0.16.0（保活加固）：查询本应用是否已在电池优化白名单。
            "isIgnoringBatteryOptimizations" -> {
                val pm = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
                result.success(
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
                        pm.isIgnoringBatteryOptimizations(activity.packageName)
                )
            }
            // v0.16.0（保活加固）：一键弹出系统"忽略电池优化？"确认框
            // （需要 REQUEST_IGNORE_BATTERY_OPTIMIZATIONS 权限声明）。
            // 已在白名单则直接返回 true，不重复打扰。
            "requestIgnoreBatteryOptimizations" -> {
                val pm = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
                    pm.isIgnoringBatteryOptimizations(activity.packageName)
                ) {
                    result.success(true)
                    return
                }
                try {
                    activity.startActivity(
                        Intent(
                            Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                            Uri.parse("package:${activity.packageName}")
                        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    )
                    result.success(true)
                } catch (e: Throwable) {
                    // 个别 ROM 封禁了直接弹窗通道：退回电池优化设置列表页。
                    try {
                        activity.startActivity(
                            Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                        result.success(true)
                    } catch (_: Throwable) {
                        result.success(false)
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    // ─────────────────────────── 权限 ───────────────────────────

    /** 是否已经能枚举公共目录里的字体文件。 */
    private fun canManageAllFiles(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                Environment.isExternalStorageManager()
            } catch (_: Exception) {
                false
            }
        } else {
            activity.checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) ==
                PackageManager.PERMISSION_GRANTED
        }
    }

    private fun requestPermission(result: MethodChannel.Result, perms: Array<String>) {
        val missing = perms.filter {
            activity.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isEmpty()) {
            result.success(true)
            return
        }
        val code = nextRequestCode++
        pending[code] = result
        try {
            activity.requestPermissions(missing.toTypedArray(), code)
        } catch (e: Exception) {
            pending.remove(code)
            result.error("request_failed", e.message ?: "权限申请失败", null)
        }
    }

    // ─────────────────────────── 录音 ───────────────────────────

    private fun startRecording(result: MethodChannel.Result) {
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            result.error("no_permission", "还没有麦克风权限", null)
            return
        }
        if (recorder != null) {
            // 已经在录：返回当前文件，避免重复启动把前一段丢掉。
            result.success(recordFile?.absolutePath)
            return
        }
        val dir = File(activity.filesDir, "recordings").apply { mkdirs() }
        // v0.9.8（第九批反馈）：录音按"可读的时间戳"命名，
        // 用户在文件管理器/分享面板里一眼能看出是什么时候录的。
        // 批次13确认命名规则：AricoveRec_YYYYMMDD_时分秒.m4a
        // 例：AricoveRec_20261126_182406.m4a
        val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
        var target = File(dir, "AricoveRec_$stamp.m4a")
        // 同一秒内连续点两次开始：追加序号，不覆盖前一段。
        var dup = 2
        while (target.exists()) {
            target = File(dir, "AricoveRec_${stamp}_$dup.m4a")
            dup++
        }
        val rec = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            MediaRecorder(activity)
        } else {
            @Suppress("DEPRECATION")
            MediaRecorder()
        }
        try {
            rec.setAudioSource(MediaRecorder.AudioSource.MIC)
            rec.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            rec.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            rec.setAudioEncodingBitRate(128_000)
            rec.setAudioSamplingRate(44_100)
            rec.setOutputFile(target.absolutePath)
            rec.prepare()
            rec.start()
            recorder = rec
            recordFile = target
            Log.i(TAG, "录音开始：${target.absolutePath}")
            result.success(target.absolutePath)
        } catch (e: Exception) {
            try {
                rec.release()
            } catch (_: Exception) {
            }
            recorder = null
            recordFile = null
            result.error("start_failed", e.message ?: "录音启动失败", null)
        }
    }

    private fun stopRecording(result: MethodChannel.Result) {
        val rec = recorder ?: run {
            result.success(null)
            return
        }
        val file = recordFile
        recorder = null
        recordFile = null
        try {
            rec.stop()
        } catch (e: Exception) {
            // stop() 在极短录音时会抛 RuntimeException（没有有效帧）。
            Log.w(TAG, "录音停止异常（可能录得太短）", e)
        } finally {
            try {
                rec.release()
            } catch (_: Exception) {
            }
        }
        if (file != null && file.exists() && file.length() > 1024) {
            // 导出一份到公共音乐目录：私有目录里的文件用户翻不到，
            // 想分享/拷出来就没门。保留私有那份用于应用内播放与管理。
            val savedPath = exportToPublicMusic(file)
            val payload = HashMap<String, Any?>()
            payload["path"] = file.absolutePath
            payload["name"] = file.name
            payload["savedPath"] = savedPath
            result.success(payload)
        } else {
            try {
                file?.delete()
            } catch (_: Exception) {
            }
            result.success(null)
        }
    }

    /**
     * 把录音复制到「内部存储/Music/AriCove/录音」。
     *
     * 单独建「录音」子目录：录音不能和歌曲混在一起（用户反馈歌单里混进录音）。
     * Android 10+ 走 MediaStore（先 IS_PENDING 写入，写完置 0 让媒体库收录）；
     * 10 以下直接写公共目录再触发媒体扫描。失败返回 null。
     */
    private fun exportToPublicMusic(file: File): String? {
        val name = file.name
        val relative = "Music/AriCove/录音"
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val resolver = activity.contentResolver
                val values = ContentValues().apply {
                    put(MediaStore.Audio.Media.DISPLAY_NAME, name)
                    put(MediaStore.Audio.Media.MIME_TYPE, "audio/mp4")
                    put(MediaStore.Audio.Media.RELATIVE_PATH, relative)
                    put(MediaStore.Audio.Media.IS_PENDING, 1)
                }
                val collection = MediaStore.Audio.Media.getContentUri(
                    MediaStore.VOLUME_EXTERNAL_PRIMARY
                )
                val uri = resolver.insert(collection, values)
                if (uri == null) {
                    Log.w(TAG, "录音导出失败：MediaStore 未返回 uri")
                    return null
                }
                resolver.openOutputStream(uri)?.use { out ->
                    file.inputStream().use { it.copyTo(out) }
                }
                values.clear()
                values.put(MediaStore.Audio.Media.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
                "/storage/emulated/0/$relative/$name"
            } else {
                @Suppress("DEPRECATION")
                val musicDir = Environment.getExternalStoragePublicDirectory(
                    Environment.DIRECTORY_MUSIC
                )
                val targetDir = File(File(musicDir, "AriCove"), "录音").apply { mkdirs() }
                val target = File(targetDir, name)
                file.copyTo(target, overwrite = true)
                MediaScannerConnection.scanFile(
                    activity, arrayOf(target.absolutePath), null, null
                )
                target.absolutePath
            }
        } catch (e: Exception) {
            Log.w(TAG, "录音导出到 Music/AriCove/录音 失败", e)
            null
        }
    }

    // ── 播放保活：PARTIAL_WAKE_LOCK ──
    private var wakeLock: PowerManager.WakeLock? = null

    private fun acquireWakeLock() {
        try {
            val pm = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
            val lock = wakeLock ?: pm.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK, "AriCove:Playback"
            ).also { it.setReferenceCounted(false); wakeLock = it }
            if (!lock.isHeld) {
                // 上限 6 小时，避免异常情况下永久占用；暂停/停止会主动释放。
                lock.acquire(6 * 60 * 60 * 1000L)
            }
        } catch (e: Exception) {
            Log.w(TAG, "获取 WakeLock 失败", e)
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
        } catch (e: Exception) {
            Log.w(TAG, "释放 WakeLock 失败", e)
        }
    }

    // ── 修复 audio_service 通知渠道重要性 ──
    private fun fixNotificationChannel() {
        // audio_service 用的渠道 ID（与 Dart 端 androidNotificationChannelId 一致）。
        val channelId = "com.aricove.player.playback"
        val nm = activity.getSystemService(Context.NOTIFICATION_SERVICE)
                as NotificationManager
        try {
            val existing = nm.getNotificationChannel(channelId)
            val target = NotificationManager.IMPORTANCE_HIGH
            if (existing == null) {
                // audio_service 还没创建，直接帮它建好（high importance）。
                val ch = NotificationChannel(channelId, "AriCove 播放", target).apply {
                    setShowBadge(false)
                    enableVibration(false)
                    setSound(null, null)
                }
                nm.createNotificationChannel(ch)
                Log.i(TAG, "首次创建播放通知渠道（HIGH）")
                return
            }
            if (existing.importance == target) {
                return  // 已经是 HIGH，不用再折腾（避免反复删建）。
            }
            // 已存在但 importance 不对：先删后建（系统不允许修改已有渠道的 importance）。
            nm.deleteNotificationChannel(channelId)
            val ch = NotificationChannel(channelId, existing.name, target).apply {
                setShowBadge(false)
                enableVibration(false)
                setSound(null, null)
                existing.description?.let { description = it }
            }
            nm.createNotificationChannel(ch)
            Log.i(TAG, "播放通知渠道 importance 已修复：${existing.importance} → HIGH")
        } catch (e: Exception) {
            Log.w(TAG, "修复通知渠道失败", e)
        }
    }

    /**
     * 删除一条录音：私有原文件 + 公共「Music/AriCove/录音」同名副本。
     * 返回是否至少删掉了一处（避免 UI 提示假成功）。
     */
    private fun deleteRecording(path: String?, name: String?): Boolean {        var removed = false
        if (!path.isNullOrEmpty()) {
            try {
                val f = File(path)
                if (f.exists() && f.delete()) removed = true
            } catch (e: Exception) {
                Log.w(TAG, "删除私有录音失败: $path", e)
            }
        }
        if (!name.isNullOrEmpty()) {
            try {
                val resolver = activity.contentResolver
                val collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                } else {
                    MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
                }
                val rows = resolver.delete(
                    collection,
                    "${MediaStore.Audio.Media.DISPLAY_NAME}=? AND ${MediaStore.Audio.Media.RELATIVE_PATH} LIKE ?",
                    arrayOf(name, "Music/AriCove/%")
                )
                if (rows > 0) removed = true
            } catch (e: Exception) {
                Log.w(TAG, "删除公共录音失败: $name", e)
            }
            // 兜底：直接按路径删（旧版本导出到 Music/AriCove 根目录的文件）。
            try {
                @Suppress("DEPRECATION")
                val musicDir = Environment.getExternalStoragePublicDirectory(
                    Environment.DIRECTORY_MUSIC
                )
                for (dir in listOf(
                    File(File(musicDir, "AriCove"), "录音"),
                    File(musicDir, "AriCove"),
                )) {
                    val f = File(dir, name)
                    if (f.exists() && f.delete()) removed = true
                }
            } catch (_: Exception) {
            }
        }
        return removed
    }

    private fun cancelRecording() {
        val rec = recorder
        recorder = null
        val file = recordFile
        recordFile = null
        try {
            rec?.stop()
        } catch (_: Exception) {
        } finally {
            try {
                rec?.release()
            } catch (_: Exception) {
            }
        }
        try {
            file?.delete()
        } catch (_: Exception) {
        }
    }
}
