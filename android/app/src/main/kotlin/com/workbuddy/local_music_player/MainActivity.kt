package com.workbuddy.local_music_player

import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.core.view.WindowCompat
import io.flutter.embedding.engine.FlutterEngine
import com.ryanheise.audioservice.AudioServiceActivity

// 继承 AudioServiceActivity（其本身已继承 FlutterActivity）：audio_service 媒体前台服务必需（后台保活整改3b）。
class MainActivity : AudioServiceActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 真全屏铺满（本轮整改）：让 Flutter 视图延伸到状态栏/导航栏之下，
        // 系统栏透明；沉浸层不再出现顶部黑条。
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT
        // 刘海/挖孔区允许内容延伸：否则状态栏两侧会留出一条与内容不同的底色。
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 模块8：AlarmManager 精确闹钟（aricove/alarm / aricove/alarmEvents）+ 屏幕常亮（aricove/keepawake）。
        AlarmBridge.register(this, flutterEngine)
        // 本轮：系统文件夹 / 图片选择器（aricove/picker）。
        PickerBridge.register(this, flutterEngine)
        // 本地曲库扫描主通道：MediaStore 音频查询（aricove/mediastore）。
        // 分区存储下 dart:io 无法遍历公共目录，必须靠系统媒体库索引。
        MediaStoreBridge.register(this, flutterEngine)
        // v0.9.5：内嵌专辑封面提取（aricove/cover）。
        // 之前曲库从来没有封面，就是因为没人读内嵌图 → 封面与取色双双失效。
        CoverBridge.register(this, flutterEngine)
        // v0.9.6：运行时权限 / 系统悬浮窗 / 录音（aricove/capability、overlay、recorder）。
        AppCapabilityBridge.register(this, flutterEngine)
        // v0.10：JS 音源沙箱（aricove/js）——独立 WebView + 受控 HTTP，不引三方引擎。
        JsSandboxBridge.register(this, flutterEngine)
        // v0.16.7：原生媒体通知 + MediaSession（锁屏/状态栏控件，替代 audio_service）。
        NativePlaybackBridge.register(this, flutterEngine.dartExecutor.binaryMessenger)
        // v1.0.5：网络存储密码的本机保险箱（aricove/secret，AndroidKeyStore AES-GCM）。
        SecretBridge.register(this, flutterEngine)
    }

    // 运行时权限结果：AppCapabilityBridge 需要把"用户点了允许还是拒绝"回传给 Dart。
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        if (AppCapabilityBridge.onRequestPermissionsResult(requestCode, grantResults)) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    // 系统选择器结果回传：PickerBridge 走经典 startActivityForResult
    // （FlutterActivity 不是 ComponentActivity，用不了 Activity Result API，
    //  上一版正是因为那个类型判断被静默 return，导致点按钮什么都不弹）。
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (PickerBridge.handleActivityResult(requestCode, resultCode, data)) return
        // v0.9.8：系统"删除媒体文件"确认框的结果。
        if (MediaStoreBridge.handleActivityResult(requestCode, resultCode)) return
        super.onActivityResult(requestCode, resultCode, data)
    }
}

