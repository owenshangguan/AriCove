// 主题：字体配置结构与多语言回退链。

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show FontLoader;
import 'package:path_provider/path_provider.dart';

import '../工具/应用日志.dart';
//
// 字体规范（见规格文档第十节第4条）：
// - 默认主字体：得意黑（Smiley Sans，SIL OFL 1.1，可商用），
//   仅覆盖简体中文、英文、越南文，不含日文假名、韩文、西里尔。
// - 兜底字体：思源黑体（Source Han Sans / Noto Sans CJK，SIL OFL）或 Noto Sans。
// - 回退链：得意黑 → 思源黑体/Noto Sans → 系统默认无衬线。
// - 用户自定义导入：设置内"字体管理"入口（本阶段留空），导入 TTF/OTF，
//   启用后按回退链替换主字体；导入字体仅本机显示，不上传服务器。

/// 全局字体回退链常量。
class FontFallbackChain {
  /// 主字体（得意黑 Smiley Sans）。
  static const primary = '得意黑';

  /// 兜底字体（思源黑体 / Noto Sans）。
  static const fallbackCjk = '思源黑体';
  static const fallbackLatin = 'Noto Sans';

  /// 完整回退链：得意黑 → 思源黑体/Noto Sans → 系统默认无衬线。
  /// 系统默认无衬线不入 fontFamily 列表（Flutter 自动兜底）。
  static const List<String> fullChain = [primary, fallbackCjk, fallbackLatin];
}

/// 用户字体配置：随设置存本地；本阶段仅结构定义。
class UserFontConfig {
  const UserFontConfig({
    this.useCustomFont = false,
    this.customFontFilePath,
    this.customFontName,
    this.builtinFamily,
    this.invertLightness = true,
    this.invertHue = true,
    this.invertToLyrics = true,
  });

  /// 是否启用了自定义字体（导入的或内置的）。
  final bool useCustomFont;

  /// 导入的 TTF/OTF 文件在本机的保存路径（不上传服务器）。
  final String? customFontFilePath;

  /// 用户导入字体时自命名或文件名提取的字体名。
  final String? customFontName;

  /// 内置字体的族名（v0.9.7）：非空时优先生效（原生 pubspec 声明，
  /// 无需 FontLoader）；此时 [customFontFilePath] 为 null。
  final String? builtinFamily;

  /// 取主题色动态反明度（默认开启）。
  ///
  /// 含义：文字明度随主题色（封面主色）明暗反向自适应——
  /// 主色偏亮时文字压暗、偏暗时文字提亮，保证在取色背景上始终有对比。
  final bool invertLightness;

  /// 取主题色做动态反色（默认开启）。
  ///
  /// 含义：文字色取主题色的补色（色相转 180°），明度按背景反向，
  /// 让文字既跟主题色呼应、又不会和主题色糊在一起。
  /// 开启时优先于 [invertLightness]（两者能同时开，反色结果已含明度处理）。
  final bool invertHue;

  /// 上面两档是否同时作用于沉浸式歌词（开启时弹窗询问用户）。
  final bool invertToLyrics;

  UserFontConfig copyWith({
    bool? useCustomFont,
    String? customFontFilePath,
    String? customFontName,
    String? builtinFamily,
    bool? invertLightness,
    bool? invertHue,
    bool? invertToLyrics,
  }) {
    return UserFontConfig(
      useCustomFont: useCustomFont ?? this.useCustomFont,
      customFontFilePath: customFontFilePath ?? this.customFontFilePath,
      customFontName: customFontName ?? this.customFontName,
      builtinFamily: builtinFamily ?? this.builtinFamily,
      invertLightness: invertLightness ?? this.invertLightness,
      invertHue: invertHue ?? this.invertHue,
      invertToLyrics: invertToLyrics ?? this.invertToLyrics,
    );
  }
}

/// 字体管理器接口：字体加载与按回退链替换的接口位置。
/// 本阶段只留结构，不实现加载逻辑。
abstract class FontManager {
  /// 校验并导入用户字体文件（TTF/OTF），存到本机私有目录。
  Future<void> importFont(String sourceFilePath);

  /// 启用某个已导入字体（按回退链替换主字体）。
  Future<void> activateFont(String fontName);

  /// 停用自定义字体，回到默认回退链。
  Future<void> deactivateCustomFont();

  /// 列出已导入字体。
  Future<List<UserFontConfig>> listImportedFonts();
}

/// 一个已导入的本机字体文件。
class ImportedFont {
  const ImportedFont({
    required this.path,
    required this.displayName,
    required this.family,
    required this.sizeBytes,
  });

  final String path;
  final String displayName;

  /// 注册到 Flutter 的字体族名（按文件派生，保证不同文件互不覆盖）。
  final String family;
  final int sizeBytes;

  factory ImportedFont.fromPath(String path, {int size = 0}) {
    final fileName = path.split('/').last;
    final dot = fileName.lastIndexOf('.');
    final stem = dot > 0 ? fileName.substring(0, dot) : fileName;
    // 原生导入时加了时间戳前缀 `<毫秒>_<原名>`，展示时去掉。
    final display = stem.replaceFirst(RegExp(r'^\d{10,}_'), '');
    return ImportedFont(
      path: path,
      displayName: display,
      family: 'AriCoveFont_$stem',
      sizeBytes: size,
    );
  }
}

/// 字体管理器实现：真实运行时加载（FontLoader）+ 私有目录管理。
///
/// 说明：Flutter 的 FontLoader 只能在运行时注册新字体族，注册后立即可用于
/// ThemeData.fontFamily；这里按文件派生唯一 family 名，切换字体只改主题即可，
/// 不需要重启应用。
class FontManagerImpl {
  FontManagerImpl._();

  static final Set<String> _loaded = <String>{};

  /// 字体存放目录（应用私有，卸载即清除；不上传服务器）。
  static Future<Directory> fontDirectory() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/fonts');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 列出已导入字体（按文件名排序）。
  static Future<List<ImportedFont>> listImported() async {
    try {
      final dir = await fontDirectory();
      final out = <ImportedFont>[];
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final lower = entity.path.toLowerCase();
        if (!lower.endsWith('.ttf') && !lower.endsWith('.otf')) continue;
        final stat = await entity.stat();
        out.add(ImportedFont.fromPath(entity.path, size: stat.size));
      }
      out.sort((a, b) => a.displayName.compareTo(b.displayName));
      return out;
    } catch (e) {
      AppLog.w('font', '字体列表读取失败', detail: '$e');
      return const <ImportedFont>[];
    }
  }

  /// 加载字体并返回族名；失败返回 null（UI 提示，不假装成功）。
  static Future<String?> ensureLoaded(ImportedFont font) async {
    if (_loaded.contains(font.family)) return font.family;
    try {
      final bytes = await File(font.path).readAsBytes();
      if (bytes.isEmpty) return null;
      final loader = FontLoader(font.family)
        ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
      await loader.load();
      _loaded.add(font.family);
      return font.family;
    } catch (e) {
      AppLog.w('font', '字体加载失败', detail: '${font.path}: $e');
      return null;
    }
  }

  /// 删除字体文件（同时从已加载集合移除；正在使用由调用方先停用）。
  static Future<bool> delete(ImportedFont font) async {
    try {
      final file = File(font.path);
      if (await file.exists()) await file.delete();
      _loaded.remove(font.family);
      return true;
    } catch (e) {
      AppLog.w('font', '字体删除失败', detail: '$e');
      return false;
    }
  }
}
