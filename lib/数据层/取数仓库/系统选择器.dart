// 数据层/取数仓库：系统选择器（文件夹 / 图片 / 字体）。
//
// 为什么走原生通道：普通用户不可能手输 /storage/emulated/0/... 这类路径，
// 必须用系统自带的"选择文件夹 / 选择图片 / 选择字体"界面点选。
// 原生实现见 android/app/src/main/kotlin/.../PickerBridge.kt（通道 aricove/picker）。
//
// 失败语义（v0.9.4 改）：
//   上一版失败统一返回 null，调用方分不清"用户取消"和"根本没弹出来"，
//   于是静默什么都不发生——用户看到的就是"点了没反应"。
//   现在返回 [PickerOutcome]：成功 / 取消 / 失败（带可读原因），
//   失败必须给用户一句提示，不允许静默。

import 'package:flutter/services.dart';

import '../../核心层/工具/应用日志.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 选择结果（三态：成功 / 用户取消 / 失败）。
class PickerOutcome {
  const PickerOutcome._(this.path, this.error);

  const PickerOutcome.success(String path) : this._(path, null);
  const PickerOutcome.cancelled() : this._(null, null);
  const PickerOutcome.failed(String error) : this._(null, error);

  /// 选中文件/目录的本地绝对路径（取消或失败时为 null）。
  final String? path;

  /// 失败原因（可读中文；取消时为 null）。
  final String? error;

  bool get ok => path != null;
  bool get cancelled => path == null && error == null;
}

/// 扫描到的一个本机字体候选（还没导入，只是"发现了"）。
class FontCandidate {
  const FontCandidate({
    required this.name,
    required this.sizeBytes,
    required this.uri,
    required this.source,
  });

  final String name;
  final int sizeBytes;

  /// content:// 或文件绝对路径（导入时原样回传）。
  final String uri;

  /// 发现位置（"媒体库" / "本机目录"），界面用来解释"为什么没找到"。
  final String source;

  factory FontCandidate.fromMap(Map<Object?, Object?> map) => FontCandidate(
        name: map['name']?.toString() ?? t('未命名字体'),
        sizeBytes: (map['size'] as num?)?.toInt() ?? 0,
        uri: map['uri']?.toString() ?? '',
        source: map['source']?.toString() ?? '',
      );
}

class SystemPicker {
  const SystemPicker._();

  static const MethodChannel _channel = MethodChannel('aricove/picker');

  /// 选择文件夹，返回本机绝对路径。
  static Future<PickerOutcome> pickFolder() => _invoke('pickFolder', t('文件夹'));

  /// 选择图片（复制到应用私有目录）。
  static Future<PickerOutcome> pickImage() => _invoke('pickImage', t('图片'));

  /// 选择字体文件（ttf/otf，复制到私有目录）。
  static Future<PickerOutcome> pickFont() => _invoke('pickFont', t('字体'));

  /// 选择音源配置文件（json/yaml/toml，复制到私有目录）。
  static Future<PickerOutcome> pickConfig() => _invoke('pickConfig', t('配置文件'));

  /// 用系统"保存到…"对话框导出一段文本（音效预设等）。
  ///
  /// 返回的 path 是目标文档的 content:// URI（仅用于提示，不需要再读）。
  static Future<PickerOutcome> saveTextFile({
    required String suggestedName,
    required String content,
  }) async {
    try {
      final uri = await _channel.invokeMethod<String>('saveTextFile', {
        'name': suggestedName,
        'content': content,
      });
      if (uri == null || uri.isEmpty) return const PickerOutcome.cancelled();
      return PickerOutcome.success(uri);
    } on MissingPluginException {
      AppLog.e('picker', '保存对话框通道不可用（MissingPluginException）');
      return PickerOutcome.failed(t('保存对话框不可用：请确认安装的是最新版本'));
    } on PlatformException catch (e) {
      final message = (e.message?.trim().isNotEmpty ?? false)
          ? e.message!.trim()
          : t('保存失败（{0}）').replaceAll('{0}', '${e.code}');
      AppLog.w('picker', '保存文件失败', detail: '${e.code} / $message');
      return PickerOutcome.failed(message);
    } catch (e) {
      AppLog.e('picker', '保存文件异常', detail: '$e');
      return PickerOutcome.failed(t('保存失败：{0}').replaceAll('{0}', '${e}'));
    }
  }

  /// 自动扫描本机字体（ttf/otf）。返回空列表 = 真的没找到，
  /// 由界面提示"需要所有文件访问权限"或改用文件选择器——不静默。
  static Future<List<FontCandidate>> scanFonts() async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('scanFonts');
      if (raw == null) return const <FontCandidate>[];
      return <FontCandidate>[
        for (final item in raw)
          if (item is Map) FontCandidate.fromMap(item),
      ];
    } on MissingPluginException {
      AppLog.e('picker', '字体扫描通道不可用（MissingPluginException）');
      return const <FontCandidate>[];
    } catch (e) {
      AppLog.w('picker', '字体扫描失败', detail: '$e');
      return const <FontCandidate>[];
    }
  }

  /// 导入扫描结果中的某一项（复制进应用私有目录）。
  static Future<PickerOutcome> importFontUri(String uri) async {
    try {
      final path = await _channel.invokeMethod<String>(
          'importFontUri', <String, Object?>{'uri': uri});
      if (path == null || path.isEmpty) {
        return PickerOutcome.failed(t('字体复制失败：没有拿到文件路径'));
      }
      return PickerOutcome.success(path);
    } on MissingPluginException {
      return PickerOutcome.failed(t('字体导入通道不可用：请确认安装的是最新版本'));
    } on PlatformException catch (e) {
      return PickerOutcome.failed(
          (e.message?.trim().isNotEmpty ?? false) ? e.message!.trim() : t('字体导入失败（{0}）').replaceAll('{0}', '${e.code}'));
    } catch (e) {
      return PickerOutcome.failed(t('字体导入失败：{0}').replaceAll('{0}', '${e}'));
    }
  }

  static Future<PickerOutcome> _invoke(String method, String what) async {
    try {
      final path = await _channel.invokeMethod<String>(method);
      if (path == null || path.isEmpty) {
        return const PickerOutcome.cancelled();
      }
      return PickerOutcome.success(path);
    } on MissingPluginException {
      // 通道没注册（原生桥缺失 / 宿主 Activity 类型不对）——这是 bug，不是取消。
      AppLog.e('picker', '系统$what选择器通道不可用（MissingPluginException）');
      return PickerOutcome.failed(t('系统{0}选择器不可用：请确认安装的是最新版本').replaceAll('{0}', '${what}'));
    } on PlatformException catch (e) {
      final message = (e.message?.trim().isNotEmpty ?? false)
          ? e.message!.trim()
          : t('系统{0}选择器打开失败（{1}）').replaceAll('{0}', '${what}').replaceAll('{1}', '${e.code}');
      AppLog.w('picker', '选择$what失败', detail: '${e.code} / $message');
      return PickerOutcome.failed(message);
    } catch (e) {
      AppLog.e('picker', '选择$what异常', detail: '$e');
      return PickerOutcome.failed(t('系统{0}选择器打开失败：{1}').replaceAll('{0}', '${what}').replaceAll('{1}', '${e}'));
    }
  }

  /// 路径短名（用于界面展示：/storage/emulated/0/Music → 内部存储/Music）。
  static String shortPath(String path) {
    const prefix = '/storage/emulated/0';
    if (path == prefix) return t('内部存储（全盘）');
    if (path.startsWith('$prefix/')) {
      return t('内部存储/{0}').replaceAll('{0}', '${path.substring(prefix.length + 1)}');
    }
    return path;
  }
}
