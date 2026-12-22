package com.workbuddy.local_music_player

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * 系统选择器桥（v0.9.4 重写）。
 *
 * 为什么重写：上一版用 `registerForActivityResult`（Activity Result API），
 * 它要求宿主 Activity 是 `androidx.activity.ComponentActivity`。而
 * `AudioServiceActivity → FlutterActivity → android.app.Activity`，
 * 并不是 ComponentActivity —— 于是 `if (activity !is ComponentActivity) return`
 * 直接静默返回，**通道处理器根本没注册**，Dart 侧每次调用都是
 * MissingPluginException（日志里那句"当前平台无系统字体选择器"就是它），
 * 用户看到的就是"点了没反应、不弹文件管理器"。
 *
 * 现在改用最稳的经典方式：`startActivityForResult` + 宿主 `onActivityResult`
 * 转发。这条路在 `android.app.Activity` 上一直可用，不依赖 AndroidX activity 库。
 */
class PickerBridge private constructor(private val activity: Activity) :
    MethodChannel.MethodCallHandler {

    companion object {
        private const val TAG = "AriCovePicker"
        private const val CHANNEL = "aricove/picker"

        private const val REQ_FOLDER = 51821
        private const val REQ_IMAGE = 51822
        private const val REQ_FONT = 51823
        private const val REQ_CONFIG = 51824
        private const val REQ_SAVE = 51825

        /** onActivityResult 需要一个稳定引用（通道回调不保证同一实例）。 */
        @Volatile
        private var active: PickerBridge? = null

        fun register(activity: Activity, flutterEngine: FlutterEngine) {
            val bridge = PickerBridge(activity)
            active = bridge
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
                .setMethodCallHandler(bridge)
            Log.i(TAG, "选择器通道已注册：$CHANNEL")
        }

        /** 宿主 Activity 必须转发：MainActivity.onActivityResult → 这里。 */
        @JvmStatic
        fun handleActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
            val bridge = active ?: return false
            return bridge.onResult(requestCode, resultCode, data)
        }
    }

    private var pendingFolder: MethodChannel.Result? = null
    private var pendingImage: MethodChannel.Result? = null
    private var pendingFont: MethodChannel.Result? = null
    private var pendingConfig: MethodChannel.Result? = null
    private var pendingSave: MethodChannel.Result? = null
    private var pendingSaveContent: String? = null

    override fun onMethodCall(call: io.flutter.plugin.common.MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pickFolder" -> launch(call.method, REQ_FOLDER, result)
            "pickImage" -> launch(call.method, REQ_IMAGE, result)
            "pickFont" -> launch(call.method, REQ_FONT, result)
            // v0.9.5：音源配置文件（json/yaml/toml）。
            "pickConfig" -> launch(call.method, REQ_CONFIG, result)
            // v0.9.5：自动扫描本机字体（不用用户自己翻文件夹）。
            "scanFonts" -> Thread {
                val list = try {
                    scanFonts()
                } catch (e: Exception) {
                    Log.w(TAG, "字体扫描失败", e)
                    emptyList<Map<String, Any?>>()
                }
                android.os.Handler(activity.mainLooper).post { result.success(list) }
            }.start()
            // 扫描结果里选中的条目：把文件复制进应用私有目录。
            "importFontUri" -> {
                val uriText = call.argument<String>("uri")
                if (uriText.isNullOrEmpty()) {
                    result.error("bad_args", "缺少字体地址", null)
                } else {
                    try {
                        result.success(importFontUri(Uri.parse(uriText)))
                    } catch (e: Exception) {
                        result.error("copy_failed", e.message ?: "字体复制失败", null)
                    }
                }
            }
            // v0.16.1：导出音效预设等文本文件（系统"保存到…"对话框）。
            "saveTextFile" -> {
                val name = call.argument<String>("name") ?: "aricove_preset.json"
                val content = call.argument<String>("content") ?: ""
                launchSave(name, content, result)
            }
            else -> result.notImplemented()
        }
    }

    private fun launchSave(name: String, content: String, result: MethodChannel.Result) {
        if (pendingSave != null) {
            result.error("busy", "保存对话框已打开", null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/json"
            putExtra(Intent.EXTRA_TITLE, name)
        }
        pendingSave = result
        pendingSaveContent = content
        try {
            activity.startActivityForResult(intent, REQ_SAVE)
        } catch (e: Exception) {
            pendingSave = null
            pendingSaveContent = null
            result.error(
                "launch_failed",
                e.message ?: "无法打开保存对话框（设备可能未安装文档界面）",
                null
            )
        }
    }

    /**
     * 扫描本机字体文件。
     *
     * 两条路一起走（任何一条命中都算）：
     *   ① MediaStore.Files：系统索引里 display_name 以 .ttf/.otf 结尾的文件
     *      （Android 13+ 需要"所有文件访问权限"，否则这一路大概率空）；
     *   ② 常见目录直接遍历：Download / Documents / Fonts / .fonts /
     *      Android/data 之外的公共目录（有读权限时才有结果）。
     * 返回 [{name,size,uri,source}]，Dart 侧去重后给用户勾选。
     */
    private fun scanFonts(): List<Map<String, Any?>> {
        val out = LinkedHashMap<String, Map<String, Any?>>()

        fun put(name: String, size: Long, uri: String, source: String) {
            val lower = name.lowercase()
            if (!lower.endsWith(".ttf") && !lower.endsWith(".otf")) return
            val key = "$name|$size"
            if (out.containsKey(key)) return
            out[key] = mapOf(
                "name" to name,
                "size" to size,
                "uri" to uri,
                "source" to source
            )
        }

        // ① 媒体库
        try {
            val collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                android.provider.MediaStore.Files.getContentUri(
                    android.provider.MediaStore.VOLUME_EXTERNAL
                )
            } else {
                android.provider.MediaStore.Files.getContentUri("external")
            }
            val projection = arrayOf(
                android.provider.MediaStore.Files.FileColumns._ID,
                android.provider.MediaStore.Files.FileColumns.DISPLAY_NAME,
                android.provider.MediaStore.Files.FileColumns.SIZE
            )
            val selection =
                "lower(${android.provider.MediaStore.Files.FileColumns.DISPLAY_NAME}) LIKE ? OR " +
                    "lower(${android.provider.MediaStore.Files.FileColumns.DISPLAY_NAME}) LIKE ?"
            activity.contentResolver.query(
                collection, projection, selection,
                arrayOf("%.ttf", "%.otf"), null
            )?.use { c ->
                val idIdx = c.getColumnIndexOrThrow(
                    android.provider.MediaStore.Files.FileColumns._ID
                )
                val nameIdx = c.getColumnIndexOrThrow(
                    android.provider.MediaStore.Files.FileColumns.DISPLAY_NAME
                )
                val sizeIdx = c.getColumnIndexOrThrow(
                    android.provider.MediaStore.Files.FileColumns.SIZE
                )
                while (c.moveToNext() && out.size < 400) {
                    val id = c.getLong(idIdx)
                    val name = c.getString(nameIdx) ?: continue
                    val size = c.getLong(sizeIdx)
                    put(
                        name, size,
                        android.content.ContentUris.withAppendedId(collection, id).toString(),
                        "媒体库"
                    )
                }
            }
        } catch (e: Exception) {
            Log.i(TAG, "媒体库字体查询不可用（可能需要所有文件访问权限）: ${e.message}")
        }

        // ② 常见目录遍历（深度限制，避免全盘慢扫）
        // v0.9.7：用户反馈"手机里有字体却没扫出来"——除了系统下载/文档，
        // 补上各家聊天工具与网盘的收文件目录（字体大多是这么传进来的）。
        val ext = Environment.getExternalStorageDirectory()
        val roots = listOf(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS),
            File(ext, "Fonts"),
            File(ext, ".fonts"),
            File(ext, "fonts"),
            File(ext, "MIUI/theme"),
            File(ext, "tencent/MicroMsg/Download"),
            File(ext, "tencent/QQfile_recv"),
            File(ext, "Android/media"),
            File(ext, "BaiduNetdisk"),
            File(ext, "Download/WeiXin")
        )
        for (root in roots) {
            if (!root.exists() || !root.canRead()) continue
            walkFonts(root, 0, out) { name, size, file ->
                put(name, size, file.absolutePath, "本机目录")
            }
            if (out.size >= 400) break
        }
        return out.values.toList()
    }

    private fun walkFonts(
        dir: File,
        depth: Int,
        out: Map<String, Map<String, Any?>>,
        sink: (String, Long, File) -> Unit
    ) {
        if (depth > 4 || out.size >= 400) return
        val children = try {
            dir.listFiles() ?: return
        } catch (_: Exception) {
            return
        }
        for (child in children) {
            if (out.size >= 400) return
            if (child.isDirectory) {
                if (!child.name.startsWith(".")) walkFonts(child, depth + 1, out, sink)
            } else {
                val lower = child.name.lowercase()
                if (lower.endsWith(".ttf") || lower.endsWith(".otf")) {
                    sink(child.name, child.length(), child)
                }
            }
        }
    }

    /** 把扫描到的字体复制进应用私有目录（content:// 走输入流，文件路径直接拷）。 */
    private fun importFontUri(uri: Uri): String {
        val name = if (uri.scheme == "content") {
            queryDisplayName(uri) ?: "font_${System.currentTimeMillis()}.ttf"
        } else {
            File(uri.path ?: "").name.ifEmpty { "font_${System.currentTimeMillis()}.ttf" }
        }
        val lower = name.lowercase()
        if (!lower.endsWith(".ttf") && !lower.endsWith(".otf")) {
            throw IllegalArgumentException("只能导入 .ttf / .otf（选中的是 $name）")
        }
        val dir = File(activity.filesDir, "fonts").apply { mkdirs() }
        val target = File(dir, "${System.currentTimeMillis()}_$name")
        if (uri.scheme == "content") {
            activity.contentResolver.openInputStream(uri)?.use { input ->
                target.outputStream().use { output -> input.copyTo(output) }
            } ?: throw IllegalStateException("无法读取该字体文件")
        } else {
            val src = File(uri.path ?: throw IllegalStateException("字体路径无效"))
            if (!src.exists()) throw IllegalStateException("字体文件已不存在")
            src.copyTo(target, overwrite = true)
        }
        return target.absolutePath
    }

    private fun launch(method: String, requestCode: Int, result: MethodChannel.Result) {
        if (isBusy(requestCode)) {
            result.error("busy", "选择器已打开", null)
            return
        }
        val intent = try {
            buildIntent(requestCode)
        } catch (e: Exception) {
            result.error("launch_failed", e.message ?: "无法构造选择器意图", null)
            return
        }
        hold(requestCode, result)
        try {
            activity.startActivityForResult(intent, requestCode)
        } catch (e: Exception) {
            hold(requestCode, null)
            result.error(
                "launch_failed",
                e.message ?: "没有可用的文件管理器（设备可能未安装文档界面）",
                null
            )
        }
    }

    private fun buildIntent(requestCode: Int): Intent {
        return when (requestCode) {
            REQ_FOLDER -> {
                // ACTION_OPEN_DOCUMENT_TREE：系统"选择文件夹"界面。
                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
            }
            REQ_IMAGE -> {
                Intent(Intent.ACTION_GET_CONTENT).apply {
                    type = "image/*"
                    addCategory(Intent.CATEGORY_OPENABLE)
                }
            }
            REQ_CONFIG -> {
                // 配置文件：真机反馈"本地文件选不中"——国产文件管理器对 .yaml/.toml
                // 的 MIME 标记五花八门，白名单会把文件灰掉。这里彻底放开 */*，
                // 选完再由 Dart 侧按内容嗅探格式（扩展名不重要）。
                Intent(Intent.ACTION_GET_CONTENT).apply {
                    type = "*/*"
                    addCategory(Intent.CATEGORY_OPENABLE)
                }
            }
            else -> {
                // 字体：文档界面里字体的 MIME 各家不一，统一用 */* + 类型白名单。
                Intent(Intent.ACTION_GET_CONTENT).apply {
                    type = "*/*"
                    addCategory(Intent.CATEGORY_OPENABLE)
                    putExtra(
                        Intent.EXTRA_MIME_TYPES,
                        arrayOf(
                            "font/ttf",
                            "font/otf",
                            "application/x-font-ttf",
                            "application/x-font-opentype",
                            "application/octet-stream"
                        )
                    )
                }
            }
        }
    }

    private fun isBusy(requestCode: Int): Boolean = when (requestCode) {
        REQ_FOLDER -> pendingFolder != null
        REQ_IMAGE -> pendingImage != null
        REQ_FONT -> pendingFont != null
        REQ_SAVE -> pendingSave != null
        else -> pendingConfig != null
    }

    private fun hold(requestCode: Int, result: MethodChannel.Result?) {
        when (requestCode) {
            REQ_FOLDER -> pendingFolder = result
            REQ_IMAGE -> pendingImage = result
            REQ_FONT -> pendingFont = result
            REQ_SAVE -> pendingSave = result
            else -> pendingConfig = result
        }
    }

    private fun take(requestCode: Int): MethodChannel.Result? = when (requestCode) {
        REQ_FOLDER -> pendingFolder
        REQ_IMAGE -> pendingImage
        REQ_FONT -> pendingFont
        REQ_SAVE -> pendingSave
        else -> pendingConfig
    }.also { hold(requestCode, null) }

    /** 宿主转发进来（返回 true 表示本桥消费了这次结果）。 */
    private fun onResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQ_FOLDER && requestCode != REQ_IMAGE &&
            requestCode != REQ_FONT && requestCode != REQ_CONFIG &&
            requestCode != REQ_SAVE
        ) {
            return false
        }
        val result = take(requestCode) ?: return true
        val uri: Uri? = if (resultCode == Activity.RESULT_OK) data?.data else null
        if (uri == null) {
            if (requestCode == REQ_SAVE) pendingSaveContent = null
            result.success(null) // 用户取消
            return true
        }
        if (requestCode == REQ_SAVE) {
            val content = pendingSaveContent
            pendingSaveContent = null
            if (content == null) {
                result.error("save_failed", "没有待写入的内容", null)
                return true
            }
            try {
                activity.contentResolver.openOutputStream(uri)?.use { out ->
                    out.write(content.toByteArray(Charsets.UTF_8))
                } ?: throw IllegalStateException("无法写入所选位置")
                result.success(uri.toString())
            } catch (e: Exception) {
                result.error("save_failed", e.message ?: "保存失败", null)
            }
            return true
        }
        when (requestCode) {
            REQ_FOLDER -> onFolderPicked(uri, result)
            REQ_IMAGE -> onImagePicked(uri, result)
            REQ_FONT -> onFontPicked(uri, result)
            else -> onConfigPicked(uri, result)
        }
        return true
    }

    private fun onFolderPicked(uri: Uri, result: MethodChannel.Result) {
        // 尽量保留读权限（下次启动同一目录仍可读；失败不影响主流程）。
        try {
            activity.contentResolver.takePersistableUriPermission(
                uri, Intent.FLAG_GRANT_READ_URI_PERMISSION
            )
        } catch (_: Exception) {
        }
        val path = treeUriToPath(uri)
        if (path == null) {
            result.error(
                "unsupported_tree",
                "该系统文件夹不在本机存储上（或为云盘），请选择「内部存储」里的文件夹",
                null
            )
        } else {
            result.success(path)
        }
    }

    private fun onImagePicked(uri: Uri, result: MethodChannel.Result) {
        try {
            val dir = File(activity.filesDir, "backgrounds").apply { mkdirs() }
            val target = File(dir, "bg_${System.currentTimeMillis()}.jpg")
            activity.contentResolver.openInputStream(uri)?.use { input ->
                target.outputStream().use { output -> input.copyTo(output) }
            } ?: throw IllegalStateException("无法读取所选图片（可能已被删除或无权限）")
            result.success(target.absolutePath)
        } catch (e: Exception) {
            result.error("copy_failed", e.message ?: "图片复制失败", null)
        }
    }

    private fun onFontPicked(uri: Uri, result: MethodChannel.Result) {
        try {
            val name = queryDisplayName(uri) ?: "font_${System.currentTimeMillis()}.ttf"
            val lower = name.lowercase()
            if (!lower.endsWith(".ttf") && !lower.endsWith(".otf")) {
                result.error("bad_font", "只能选择 .ttf 或 .otf 字体文件（选中的是 $name）", null)
                return
            }
            val dir = File(activity.filesDir, "fonts").apply { mkdirs() }
            // 文件名加时间戳前缀，避免同名覆盖用户已导入的字体。
            val target = File(dir, "${System.currentTimeMillis()}_$name")
            activity.contentResolver.openInputStream(uri)?.use { input ->
                target.outputStream().use { output -> input.copyTo(output) }
            } ?: throw IllegalStateException("无法读取所选字体文件")
            result.success(target.absolutePath)
        } catch (e: Exception) {
            result.error("copy_failed", e.message ?: "字体复制失败", null)
        }
    }

    /** 配置文件：复制进私有目录，Dart 侧再读文本解析（保留原扩展名用于格式判断）。 */
    private fun onConfigPicked(uri: Uri, result: MethodChannel.Result) {
        try {
            val name = queryDisplayName(uri) ?: "source_${System.currentTimeMillis()}.json"
            val dir = File(activity.filesDir, "source_configs").apply { mkdirs() }
            val target = File(dir, "${System.currentTimeMillis()}_$name")
            activity.contentResolver.openInputStream(uri)?.use { input ->
                target.outputStream().use { output -> input.copyTo(output) }
            } ?: throw IllegalStateException("无法读取所选配置文件")
            result.success(target.absolutePath)
        } catch (e: Exception) {
            result.error("copy_failed", e.message ?: "配置文件复制失败", null)
        }
    }

    /** 读取 SAF 文档的显示名（用于保留原字体文件名）。 */
    private fun queryDisplayName(uri: Uri): String? {
        return try {
            activity.contentResolver.query(uri, null, null, null, null)?.use { c ->
                val idx = c.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME)
                if (idx >= 0 && c.moveToFirst()) c.getString(idx) else null
            }
        } catch (_: Exception) {
            null
        }
    }

    /** SAF 树 URI → 本机路径（仅 externalstorage 文档提供者可转）。 */
    private fun treeUriToPath(uri: Uri): String? {
        if (uri.authority != "com.android.externalstorage.documents") return null
        val docId = try {
            DocumentsContract.getTreeDocumentId(uri)
        } catch (e: Exception) {
            return null
        }
        val parts = docId.split(":", limit = 2)
        val volume = parts[0]
        val relative = if (parts.size > 1) parts[1] else ""
        val base = if (volume.equals("primary", ignoreCase = true)) {
            Environment.getExternalStorageDirectory().absolutePath
        } else {
            "/storage/$volume"
        }
        return if (relative.isEmpty()) base else "$base/$relative"
    }
}
