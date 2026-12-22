// 数据层/取数仓库：系统权限与系统级能力（v0.9.6）。
//
// 用户的明确要求：「以后要用到其他功能时都自动去申请必要的权限，让系统弹出授权
// 给用户操作，如果遇到不可跨越的系统级阻碍就引导用户手动开启」。
//
// 所以这里只有一件事：把"申请 → 结果"做成 Future<bool>，UI 永远拿到真实结果，
// 不再靠猜。悬浮窗（SYSTEM_ALERT_WINDOW）是特殊权限，只能跳系统页由用户手动开，
// 因此单独给 canDraw / openSettings，并在 UI 上如实显示当前状态。
//
// 非 Android 平台：麦克风/定位/通知一律返回 false（没有对应通道），悬浮窗返回
// false；调用方据此显示"当前平台不支持"，而不是假装成功。

import 'dart:io';

import 'package:flutter/services.dart';

import '../../核心层/工具/应用日志.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 一次录音的保存结果（v0.9.8）。
class RecordingSaveResult {
  const RecordingSaveResult({
    required this.path,
    required this.name,
    this.savedPath,
  });

  /// 应用私有目录里的原文件（应用内列表与播放用这份）。
  final String path;

  /// 文件名（AricoveMIC-年-月-日-时-分-秒.m4a）。
  final String name;

  /// 导出到公共音乐目录的路径（用户可感知的位置）。
  final String? savedPath;

  /// 给用户看的保存位置：优先公共目录，其次私有目录。
  String get displayLocation => savedPath ?? path;

  /// 更口语化的位置（"内部存储/Music/AriCove/xxx.m4a"）。
  ///
  /// 直接把 `/storage/emulated/0/...` 甩给用户等于没说——没人知道那是什么。
  String get friendlyLocation {
    final raw = displayLocation;
    if (raw.startsWith('/storage/emulated/0/')) {
      return t('内部存储/{0}').replaceAll('{0}', '${raw.substring('/storage/emulated/0/'.length)}');
    }
    return raw;
  }
}

class SystemCapability {
  SystemCapability._();

  static const MethodChannel _capability = MethodChannel('aricove/capability');
  static const MethodChannel _overlay = MethodChannel('aricove/overlay');
  static const MethodChannel _recorder = MethodChannel('aricove/recorder');

  // ─────────────────────────── 运行时权限 ───────────────────────────

  static Future<bool> requestMicrophone() => _request('requestMicrophone');

  static Future<bool> requestLocation() => _request('requestLocation');

  static Future<bool> requestNotification() => _request('requestNotification');

  /// 申请媒体音频读取权限（v0.14.0 扫描加固：原生直申）。
  ///
  /// Android 13+ = READ_MEDIA_AUDIO；12 及以下 = READ_EXTERNAL_STORAGE。
  /// 走原生 Activity.requestPermissions 经典路径，比第三方权限插件可靠
  /// （插件在部分机型上会不弹窗直接返回拒绝，导致扫描永远 0 首）。
  static Future<bool> requestMediaAudio() => _request('requestMediaAudio');

  /// 申请通知权限（v0.16.0 锁屏控制台修复：原生直申）。
  ///
  /// Android 13+ 通知权限被拒时，系统会隐藏媒体通知 → 锁屏/状态栏没有
  /// 播放操作台、前台服务也失去可见凭证。与扫描权限同款原因：第三方
  /// 权限插件可能静默失败，所以走 Activity.requestPermissions 经典路径。
  /// Android 12 及以下无需运行时通知权限，直接返回 true。
  static Future<bool> requestNotificationNative() =>
      _request('requestNotificationPermission');

  /// 本应用是否已在电池优化白名单（v0.16.0 保活加固）。
  static Future<bool> isIgnoringBatteryOptimizations() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _capability
              .invokeMethod<bool>('isIgnoringBatteryOptimizations') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// 一键弹出系统"忽略电池优化？"确认框（用户点"允许"即入白名单）。
  ///
  /// 返回 true 表示弹窗已拉起（或本就已在白名单）；false 表示连弹窗
  /// 通道都被 ROM 封了，只能引导用户走系统设置页。
  static Future<bool> requestIgnoreBatteryOptimizations() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _capability
              .invokeMethod<bool>('requestIgnoreBatteryOptimizations') ??
          false;
    } catch (e) {
      AppLog.w('perm', '电池优化白名单申请失败', detail: '$e');
      return false;
    }
  }

  /// 本机**硬件音频解码器**支持的 MIME 列表（v0.16.2 格式页标注用）。
  ///
  /// 只反映系统 MediaCodec 的硬件能力；当前播放内核（libmpv/FFmpeg）
  /// 仍走软件解码，因此 UI 要分开写"播放内核：软件"与"硬件解码：支持/不支持"。
  static Future<Set<String>> audioHardwareMimeTypes() async {
    if (!Platform.isAndroid) return const <String>{};
    try {
      final raw = await _capability.invokeMethod<List<Object?>>(
          'audioHardwareCodecs');
      return <String>{
        if (raw != null)
          for (final item in raw)
            if (item is String) item,
      };
    } catch (e) {
      AppLog.w('probe', '读取硬件解码器能力失败', detail: '$e');
      return const <String>{};
    }
  }

  static Future<bool> has(String name) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _capability.invokeMethod<bool>(
            'hasPermission',
            <String, Object?>{'name': name},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// 是否已能枚举公共目录里的文件（字体扫描用）。
  ///
  /// Android 13+ 媒体权限不覆盖 .ttf/.otf 这类文档，只能看"所有文件访问"是否开启。
  static Future<bool> canManageAllFiles() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _capability.invokeMethod<bool>('canManageAllFiles') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 申请"所有文件访问"（Android 12 及以下为普通读存储权限）。
  ///
  /// 返回 true 表示已获得；false 表示需要用户去系统设置手动开启
  /// （Android 13+ 会直接跳到"所有文件访问"页）。
  static Future<bool> requestAllFilesAccess() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _capability.invokeMethod<bool>('requestAllFilesAccess') ??
          false;
    } on MissingPluginException {
      return false;
    } catch (e) {
      AppLog.w('perm', '存储权限申请失败', detail: '$e');
      return false;
    }
  }

  static Future<bool> _request(String method) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _capability.invokeMethod<bool>(method) ?? false;
    } on MissingPluginException {
      AppLog.w('perm', '权限通道不可用（安装包未包含原生桥）');
      return false;
    } catch (e) {
      AppLog.w('perm', '权限申请失败', detail: '$e');
      return false;
    }
  }

  // ─────────────────────────── 定位 ───────────────────────────

  /// 取系统"最后一次已知位置"（纬度, 经度）；没有定位结果返回 null。
  ///
  /// 只读最后已知位置：不常驻 GPS、不做持续定位——天气只需要城市级精度。
  static Future<(double, double)?> currentLocation() async {
    if (!Platform.isAndroid) return null;
    try {
      final raw = await _capability.invokeMethod<Map<Object?, Object?>>('getLocation');
      if (raw == null) return null;
      final lat = raw['lat'];
      final lon = raw['lon'];
      if (lat is num && lon is num) return (lat.toDouble(), lon.toDouble());
      return null;
    } on PlatformException catch (e) {
      AppLog.w('perm', '定位失败', detail: '${e.code} ${e.message}');
      return null;
    } catch (e) {
      AppLog.w('perm', '定位通道异常', detail: '$e');
      return null;
    }
  }

  // ─────────────────────────── 悬浮窗 ───────────────────────────

  static Future<bool> canDrawOverlay() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _capability.invokeMethod<bool>('canDrawOverlay') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 打开系统"显示在其他应用上层"设置页（授予后返回 App 需重新查询状态）。
  static Future<void> openOverlaySettings() async {
    if (!Platform.isAndroid) return;
    try {
      await _capability.invokeMethod<bool>('openOverlaySettings');
    } catch (e) {
      AppLog.w('perm', '打开悬浮窗设置失败', detail: '$e');
    }
  }

  static Future<void> openAppSettings() async {
    if (!Platform.isAndroid) return;
    try {
      await _capability.invokeMethod<bool>('openAppSettings');
    } catch (e) {
      AppLog.w('perm', '打开应用设置失败', detail: '$e');
    }
  }

  /// 打开系统"电池优化"列表，让用户把本应用设为"不受限制"。
  ///
  /// 为什么不直接申请 REQUEST_IGNORE_BATTERY_OPTIMIZATIONS：那需要额外权限声明，
  /// 且商店审核更严；把用户送到系统页面，由用户自己选择更稳妥也更透明。
  static Future<bool> openBatterySettings() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _capability.invokeMethod<bool>('openBatterySettings') ?? false;
    } catch (e) {
      AppLog.w('perm', '打开电池优化设置失败', detail: '$e');
      return false;
    }
  }

  /// 播放期间持有 CPU 唤醒锁（v0.16.5 保活）。
  ///
  /// 之前后台播放一段时间会被系统挂起/杀死，主要缺一个持久的
  /// PARTIAL_WAKE_LOCK；播放开始获取、暂停/停止释放。
  static Future<void> setWakeLock(bool on) async {
    if (!Platform.isAndroid) return;
    try {
      await _capability
          .invokeMethod<bool>(on ? 'acquireWakeLock' : 'releaseWakeLock');
    } catch (_) {
      // 拿不到锁不应影响播放本身。
    }
  }

  /// 修复 audio_service 硬编码的 IMPORTANCE_LOW 通知渠道（v0.16.6）。
  /// Android 8+ 的 IMPORTANCE_LOW 通知**不会显示在锁屏**——必须改成 HIGH。
  static Future<void> fixNotificationChannel() async {
    if (!Platform.isAndroid) return;
    try {
      await _capability.invokeMethod<bool>('fixNotificationChannel');
    } catch (_) {}
  }

  /// 显示/更新系统悬浮窗；未授权返回 false（调用方负责引导授权）。
  static Future<bool> showOverlay({
    required String text,
    required int colorArgb,
    double fontSize = 15,
    double opacity = 0.9,
    int maxLines = 2,
    bool underline = false,
    double? xRatio,
    double? yRatio,
    double maxWidthRatio = 0.9,
    bool clickThrough = false,
    bool locked = false,
    double highlightRatio = 0,
    int? highlightColorArgb,
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _overlay.invokeMethod<bool>('showOverlay', <String, Object?>{
            'text': text,
            // 注意：不要传超出 Int32 的"无符号"值，Android 侧统一按 Number 收。
            'color': colorArgb,
            'fontSize': fontSize,
            'opacity': opacity,
            'maxLines': maxLines,
            'underline': underline,
            // 逐字高亮：当前行已唱比例 + 高亮色（0 = 不高亮）。
            'highlightRatio': highlightRatio,
            'highlightColor': highlightColorArgb,
            // v0.11.0：位置/宽度/穿透/锁定（null 位置 = 用原生上次拖到的位置）。
            'xRatio': xRatio,
            'yRatio': yRatio,
            'maxWidthRatio': maxWidthRatio,
            'clickThrough': clickThrough,
            'locked': locked,
          }) ??
          false;
    } catch (e) {
      AppLog.w('overlay', '显示系统悬浮窗失败', detail: '$e');
      return false;
    }
  }

  static Future<void> updateOverlay({
    String? text,
    int? colorArgb,
    double? fontSize,
    double? opacity,
    int? maxLines,
    bool? underline,
    double? maxWidthRatio,
    bool? clickThrough,
    bool? locked,
    double? highlightRatio,
    int? highlightColorArgb,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _overlay.invokeMethod<bool>('updateOverlay', <String, Object?>{
        'text': text,
        'color': colorArgb,
        'fontSize': fontSize,
        'opacity': opacity,
        'maxLines': maxLines,
        'underline': underline,
        'maxWidthRatio': maxWidthRatio,
        'clickThrough': clickThrough,
        'locked': locked,
        'highlightRatio': highlightRatio,
        'highlightColor': highlightColorArgb,
      });
    } catch (_) {
      // 悬浮窗已被系统回收时会失败，下一帧 showOverlay 会重新拉起。
    }
  }

  static Future<void> hideOverlay() async {
    if (!Platform.isAndroid) return;
    try {
      await _overlay.invokeMethod<bool>('hideOverlay');
    } catch (_) {}
  }

  // ─────────────────────────── 录音 ───────────────────────────

  /// 开始录音，返回录音文件路径；失败返回 null（原因已写日志）。
  static Future<String?> startRecording() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _recorder.invokeMethod<String>('startRecording');
    } on PlatformException catch (e) {
      AppLog.w('recorder', '录音启动失败', detail: '${e.code} ${e.message}');
      return null;
    } catch (e) {
      AppLog.w('recorder', '录音通道异常', detail: '$e');
      return null;
    }
  }

  /// 结束录音；返回保存结果（太短/无效返回 null）。
  ///
  /// 返回里有两个路径：
  ///   · [RecordingSaveResult.path]：应用私有目录的原文件（应用内列表/播放用它）；
  ///   · [RecordingSaveResult.savedPath]：导出到「内部存储/Music/AriCove」的副本，
  ///     用户能在文件管理器里找到、也能分享出去（导出失败时为 null）。
  static Future<RecordingSaveResult?> stopRecording() async {
    if (!Platform.isAndroid) return null;
    try {
      final raw =
          await _recorder.invokeMethod<Map<Object?, Object?>>('stopRecording');
      if (raw == null) return null;
      final path = raw['path'];
      if (path is! String || path.isEmpty) return null;
      return RecordingSaveResult(
        path: path,
        name: raw['name'] is String
            ? raw['name']! as String
            : path.split('/').last,
        savedPath: raw['savedPath'] is String && (raw['savedPath']! as String).isNotEmpty
            ? raw['savedPath']! as String
            : null,
      );
    } catch (e) {
      AppLog.w('recorder', '录音结束失败', detail: '$e');
      return null;
    }
  }

  static Future<void> cancelRecording() async {
    if (!Platform.isAndroid) return;
    try {
      await _recorder.invokeMethod<void>('cancelRecording');
    } catch (_) {}
  }

  /// 删除一条录音：私有原文件 + 公共「Music/AriCove/录音」同名副本一起删。
  /// 返回是否真的删掉了至少一处（避免 UI 假成功）。
  static Future<bool> deleteRecording(String path, String name) async {
    if (!Platform.isAndroid) {
      try {
        final f = File(path);
        if (await f.exists()) {
          await f.delete();
          return true;
        }
      } catch (_) {}
      return false;
    }
    try {
      final ok = await _recorder.invokeMethod<bool>('deleteRecording', {
        'path': path,
        'name': name,
      });
      return ok ?? false;
    } catch (e) {
      AppLog.w('recorder', '删除录音失败', detail: '$e');
      return false;
    }
  }
}
