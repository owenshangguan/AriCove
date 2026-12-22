package com.workbuddy.local_music_player

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest

/**
 * 内嵌封面提取桥（通道 aricove/cover）。
 *
 * 为什么必须有它：从第一版到现在，曲库列表里所有歌都没有封面——
 * 因为扫描只读 MediaStore 的标题/歌手/专辑，**没有任何一处去读音频文件里内嵌的
 * 专辑封面**（Song.coverUri 永远是 null），于是封面位置只能显示音符占位，
 * 而"动态取色"拿不到图，全 App 的封面染色自然一直没效果。
 *
 * 做法：用系统自带的 MediaMetadataRetriever 取 embedded picture，
 * 压成 JPEG 落到应用私有目录（filesDir/covers/<key>.jpg），把路径回给 Dart 侧；
 * Dart 侧缓存路径（内存 + 设置文件），下次直接读图，不再重复解码。
 *
 * 只读本机文件、不联网、不上传。
 */
class CoverBridge private constructor(private val context: Context) :
    MethodChannel.MethodCallHandler {

    companion object {
        private const val TAG = "AriCoveCover"
        private const val CHANNEL = "aricove/cover"

        fun register(context: Context, flutterEngine: FlutterEngine) {
            val bridge = CoverBridge(context.applicationContext)
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
                .setMethodCallHandler(bridge)
            Log.i(TAG, "封面通道已注册：$CHANNEL")
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "extract" -> {
                val uri = call.argument<String>("uri")
                val key = call.argument<String>("key") ?: uri
                if (uri.isNullOrEmpty() || key.isNullOrEmpty()) {
                    result.success(null)
                    return
                }
                // 解码有 IO + 位图操作，放到工作线程，别卡 UI 帧。
                Thread {
                    val path = try {
                        extract(uri, key)
                    } catch (e: Exception) {
                        Log.w(TAG, "封面提取失败: $uri", e)
                        null
                    }
                    // MethodChannel.Result 必须在主线程回。
                    android.os.Handler(context.mainLooper).post {
                        result.success(path)
                    }
                }.start()
            }
            else -> result.notImplemented()
        }
    }

    /** 提取并落盘；没有任何可用封面返回 null（这是正常情况，不是错误）。 */
    private fun extract(uriOrPath: String, key: String): String? {
        val dir = File(context.filesDir, "covers").apply { mkdirs() }
        val target = File(dir, "${md5(key)}.jpg")
        if (target.exists() && target.length() > 0) return target.absolutePath

        val retriever = MediaMetadataRetriever()
        try {
            if (uriOrPath.startsWith("content://")) {
                retriever.setDataSource(context, Uri.parse(uriOrPath))
            } else {
                if (!File(uriOrPath).exists()) return null
                retriever.setDataSource(uriOrPath)
            }
            val embedded = retriever.embeddedPicture
            if (embedded != null && embedded.isNotEmpty()) {
                // 内嵌封面：解码采样后落盘。
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(embedded, 0, embedded.size, bounds)
                var sample = 1
                val longest = maxOf(bounds.outWidth, bounds.outHeight)
                while (longest / sample > 640) sample *= 2
                val opts = BitmapFactory.Options().apply { inSampleSize = sample }
                val bitmap = BitmapFactory.decodeByteArray(embedded, 0, embedded.size, opts)
                    ?: return null
                return saveBitmap(bitmap, target)
            }
        } catch (e: Exception) {
            Log.w(TAG, "embeddedPicture 读取失败: $uriOrPath", e)
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {
            }
        }

        // v0.16.3：没有内嵌封面时，回退到系统媒体缩略图（MediaStore 专辑封面）。
        // 很多歌曲的封面只存在于系统媒体库（下载/专辑图），并不内嵌进音频文件；
        // 此前只认 embeddedPicture → 这类歌拿不到图，列表是占位、取色回退固定色。
        if (uriOrPath.startsWith("content://") &&
            android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.Q
        ) {
            try {
                val thumb = context.contentResolver.loadThumbnail(
                    Uri.parse(uriOrPath),
                    android.util.Size(640, 640),
                    null,
                )
                return saveBitmap(thumb, target)
            } catch (e: Exception) {
                // 没缩略图 / 没权限 / 机型不支持：静默返回 null，不算错误。
                Log.i(TAG, "loadThumbnail 无封面: $uriOrPath (${e.javaClass.simpleName})")
            }
        }
        return null
    }

    /** 把 bitmap 压成 JPEG 落到 target，返回绝对路径。 */
    private fun saveBitmap(bitmap: Bitmap, target: File): String? {
        return try {
            ByteArrayOutputStream().use { out ->
                bitmap.compress(Bitmap.CompressFormat.JPEG, 88, out)
                target.outputStream().use { it.write(out.toByteArray()) }
            }
            target.absolutePath
        } catch (e: Exception) {
            Log.w(TAG, "封面落盘失败", e)
            null
        } finally {
            try {
                bitmap.recycle()
            } catch (_: Exception) {
            }
        }
    }

    private fun md5(text: String): String {
        val digest = MessageDigest.getInstance("MD5").digest(text.toByteArray())
        return digest.joinToString("") { "%02x".format(it) }
    }
}
