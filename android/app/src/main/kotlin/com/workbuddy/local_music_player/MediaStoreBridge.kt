package com.workbuddy.local_music_player

import android.app.Activity
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * MediaStore 音频查询桥（通道 aricove/mediastore）。
 *
 * 为什么必须走 MediaStore：
 *   Android 11+ 分区存储（Scoped Storage）下，普通 app 用 POSIX 遍历
 *   /storage/emulated/0 会被系统直接拒绝（OS Error 13 Permission denied），
 *   Dart 侧 Directory.list 一个文件都拿不到——这正是"曲库一首也扫不出来"的根因。
 *   MediaStore 是系统媒体库索引，只要有 READ_MEDIA_AUDIO（Android 13+）或
 *   READ_EXTERNAL_STORAGE（12 及以下）就能读到全部音频元数据，
 *   并且 content:// URI 可直接交给 ExoPlayer 播放，无需文件路径权限。
 *
 * 查询范围：所有 audio 类型（不按 IS_MUSIC 过滤），录音也要收，
 *   由 Dart 侧按路径/时长/格式规则分到"录音及其他"归档区。
 */
object MediaStoreBridge {
    private const val CHANNEL = "aricove/mediastore"
    private const val TAG = "AriCoveMediaStore"

    /** 系统"是否删除这些媒体文件"对话框的请求码（Android 11+）。 */
    private const val REQ_DELETE = 0x5E12

    /** 等待用户确认的删除请求（系统对话框是异步的，结果从 onActivityResult 回来）。 */
    private var pendingDelete: MethodChannel.Result? = null

    fun register(context: Context, engine: FlutterEngine) {
        val app = context.applicationContext
        val activity = context as? Activity
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "queryAudio" -> {
                        try {
                            result.success(queryAudio(app))
                        } catch (e: SecurityException) {
                            result.error(
                                "NO_PERMISSION",
                                "未获得媒体读取权限：请在系统设置中允许访问音乐和音频",
                                null
                            )
                        } catch (e: Throwable) {
                            result.error("QUERY_FAILED", e.message ?: e.toString(), null)
                        }
                    }
                    // 是否已授予"所有文件访问权限"（用于补充扫描未被媒体库索引的文件）
                    "hasAllFilesAccess" -> result.success(hasAllFilesAccess())
                    // 跳系统"所有文件访问权限"设置页
                    "requestAllFilesAccess" -> {
                        result.success(requestAllFilesAccess(app))
                    }
                    // 删除本地音频（v0.9.8 用户反馈：搜索结果/播放页三点菜单要能删歌）
                    "deleteAudio" -> {
                        deleteAudio(
                            app,
                            activity,
                            call.argument<String>("uri"),
                            call.argument<String>("path"),
                            result
                        )
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** 系统删除确认对话框的结果回传（MainActivity 转发进来）。 */
    fun handleActivityResult(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode != REQ_DELETE) return false
        val result = pendingDelete ?: return true
        pendingDelete = null
        // 用户点"允许"时，系统自己已经把条目删了；点"取消"则什么也没发生。
        result.success(if (resultCode == Activity.RESULT_OK) "deleted" else "denied")
        return true
    }

    /**
     * 删除一首歌的本地文件。
     *
     * 三种情况，逐一兜底（任一成功即返回 "deleted"）：
     *   1. 有 content:// URI：直接 ContentResolver.delete（自己录的音、自己写的文件能过）；
     *   2. 被系统拒绝（别人的文件）：Android 11+ 拉起系统"删除确认"对话框，
     *      用户同意后由系统完成删除 —— 这是分区存储下唯一合规的删除路径；
     *   3. 有真实路径：File.delete()（拿到"所有文件访问权限"时可行）。
     * 失败返回 "failed"（调用方提示原因，不假装删掉）。
     */
    private fun deleteAudio(
        context: Context,
        activity: Activity?,
        uriText: String?,
        path: String?,
        result: MethodChannel.Result,
    ) {
        val uri = uriText?.takeIf { it.startsWith("content://") }?.let { Uri.parse(it) }
        if (uri != null) {
            try {
                val rows = context.contentResolver.delete(uri, null, null)
                if (rows > 0) {
                    deletePathQuietly(context, path)
                    result.success("deleted")
                    return
                }
            } catch (e: SecurityException) {
                // 需要用户点确认：走系统对话框。
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && activity != null) {
                    try {
                        pendingDelete = result
                        val intent = MediaStore.createDeleteRequest(
                            context.contentResolver,
                            listOf(uri)
                        )
                        activity.startIntentSenderForResult(
                            intent.intentSender, REQ_DELETE, null, 0, 0, 0
                        )
                        return
                    } catch (inner: Throwable) {
                        pendingDelete = null
                        Log.w(TAG, "删除确认对话框拉起失败", inner)
                    }
                }
            } catch (e: Throwable) {
                Log.w(TAG, "MediaStore 删除失败", e)
            }
        }
        // 兜底：直接删文件路径。
        if (!path.isNullOrEmpty()) {
            val file = File(path)
            if (file.exists()) {
                val ok = try {
                    file.delete()
                } catch (e: Throwable) {
                    Log.w(TAG, "文件删除失败: $path", e)
                    false
                }
                if (ok) {
                    MediaScannerConnection.scanFile(
                        context, arrayOf(path), null, null
                    )
                    result.success("deleted")
                    return
                }
            } else if (uri == null) {
                // 文件本来就不在：对用户来说目标已达成。
                result.success("deleted")
                return
            }
        }
        result.success("failed")
    }

    private fun deletePathQuietly(context: Context, path: String?) {
        if (path.isNullOrEmpty()) return
        try {
            val file = File(path)
            if (file.exists() && file.delete()) {
                MediaScannerConnection.scanFile(context, arrayOf(path), null, null)
            }
        } catch (_: Throwable) {
        }
    }

    /** Android 11+ 才有"所有文件访问权限"概念；更低版本读存储即可全盘。 */
    private fun hasAllFilesAccess(): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            true
        }

    private fun requestAllFilesAccess(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return true
        return try {
            val intent = android.content.Intent(
                android.provider.Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                android.net.Uri.parse("package:${context.packageName}")
            ).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            true
        } catch (e: Throwable) {
            try {
                context.startActivity(
                    android.content.Intent(
                        android.provider.Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION
                    ).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                )
                true
            } catch (_: Throwable) {
                false
            }
        }
    }

    private fun queryAudio(context: Context): List<Map<String, Any?>> {
        val out = ArrayList<Map<String, Any?>>()
        // v0.14.0（第十四批"扫描不到音乐"加固）：主备两个集合——
        // VOLUME_EXTERNAL 在个别 ROM 上查询异常，退回 VOLUME_EXTERNAL_PRIMARY 再试。
        val collections = mutableListOf(
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
            } else {
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            }
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            collections.add(MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY))
        }

        // 第十一批反馈"流派点开提示读不到内嵌标签"：Android 10+ 的媒体库
        // 直接提供 genre 列，扫描时一并带出，流派分组即刻可用。
        // v0.14.0 加固：部分机型/ROM 的 audio 表不接受 genre 列（查询直接抛
        // IllegalArgumentException，整条媒体库通道被拖死 → 扫描 0 首）。
        // 带 genre 查询失败时**去掉 genre 重试**——少流派信息好过一首都扫不到。
        val baseProjection = mutableListOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.DISPLAY_NAME,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.ALBUM_ID,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.MIME_TYPE,
            MediaStore.Audio.Media.DATA,
            MediaStore.Audio.Media.TRACK,
            MediaStore.Audio.Media.YEAR,
        )

        for (collection in collections) {
            var projection = baseProjection.toMutableList()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                projection.add("genre")
            }
            var cursor: android.database.Cursor? = null
            try {
                cursor = context.contentResolver.query(
                    collection,
                    projection.toTypedArray(),
                    "${MediaStore.Audio.Media.SIZE} > 0",
                    null,
                    "${MediaStore.Audio.Media.DISPLAY_NAME} ASC"
                )
            } catch (e: IllegalArgumentException) {
                // genre 列不被当前设备接受：去掉 genre 重试一次。
                Log.w(TAG, "genre 列查询失败，降级为无 genre 重试", e)
                projection = baseProjection.toMutableList()
                try {
                    cursor = context.contentResolver.query(
                        collection,
                        projection.toTypedArray(),
                        "${MediaStore.Audio.Media.SIZE} > 0",
                        null,
                        "${MediaStore.Audio.Media.DISPLAY_NAME} ASC"
                    )
                } catch (inner: Throwable) {
                    Log.w(TAG, "媒体库查询失败（无 genre 重试仍失败）", inner)
                }
            } catch (e: Throwable) {
                Log.w(TAG, "媒体库查询异常，尝试下一个集合", e)
            }
            if (cursor == null) continue

            var genreIdx = -1
            cursor.use { c ->
                val idIdx = c.getColumnIndex(MediaStore.Audio.Media._ID)
                val nameIdx = c.getColumnIndex(MediaStore.Audio.Media.DISPLAY_NAME)
                val titleIdx = c.getColumnIndex(MediaStore.Audio.Media.TITLE)
                val artistIdx = c.getColumnIndex(MediaStore.Audio.Media.ARTIST)
                val albumIdx = c.getColumnIndex(MediaStore.Audio.Media.ALBUM)
                val albumIdIdx = c.getColumnIndex(MediaStore.Audio.Media.ALBUM_ID)
                val durIdx = c.getColumnIndex(MediaStore.Audio.Media.DURATION)
                val sizeIdx = c.getColumnIndex(MediaStore.Audio.Media.SIZE)
                val mimeIdx = c.getColumnIndex(MediaStore.Audio.Media.MIME_TYPE)
                val dataIdx = c.getColumnIndex(MediaStore.Audio.Media.DATA)
                val trackIdx = c.getColumnIndex(MediaStore.Audio.Media.TRACK)
                val yearIdx = c.getColumnIndex(MediaStore.Audio.Media.YEAR)
                genreIdx =
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) c.getColumnIndex("genre") else -1

                while (c.moveToNext()) {
                    if (idIdx < 0) break
                    val id = c.getLong(idIdx)
                    val uri = ContentUris.withAppendedId(collection, id)
                    val albumId = if (albumIdIdx >= 0) c.getLong(albumIdIdx) else -1L
                    out.add(
                        mapOf(
                            "id" to id,
                            "uri" to uri.toString(),
                            "displayName" to (if (nameIdx >= 0) c.getString(nameIdx) else null),
                            "title" to (if (titleIdx >= 0) c.getString(titleIdx) else null),
                            "artist" to (if (artistIdx >= 0) c.getString(artistIdx) else null),
                            "album" to (if (albumIdx >= 0) c.getString(albumIdx) else null),
                            "albumId" to albumId,
                            "durationMs" to (if (durIdx >= 0) c.getLong(durIdx) else 0L),
                            "size" to (if (sizeIdx >= 0) c.getLong(sizeIdx) else 0L),
                            "mimeType" to (if (mimeIdx >= 0) c.getString(mimeIdx) else null),
                            "data" to (if (dataIdx >= 0) c.getString(dataIdx) else null),
                            "track" to (if (trackIdx >= 0) c.getInt(trackIdx) else 0),
                            "year" to (if (yearIdx >= 0) c.getInt(yearIdx) else 0),
                            "genre" to (if (genreIdx >= 0) c.getString(genreIdx) else null),
                        )
                    )
                }
            }
            if (out.isNotEmpty()) return out // 主集合已有结果就不再试备用集合
        }
        return out
    }
}
