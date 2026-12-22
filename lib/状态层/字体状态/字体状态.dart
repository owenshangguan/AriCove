// 状态层：用户字体（字体管理页 + 全局主题共用）。
//
// 真源仍是 SettingsData.fontConfig（路径/名称/是否启用），
// 这里只负责"把路径变成可用的字体族名"这一异步动作：
// Flutter 的 FontLoader 必须在运行期注册字体后 ThemeData 才能用。

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/主题/字体配置.dart';
import '../设置状态/设置状态.dart';

/// 已导入字体列表（导入/删除后 invalidate 本 provider 刷新）。
final importedFontsProvider = FutureProvider<List<ImportedFont>>((ref) async {
  return FontManagerImpl.listImported();
});

/// 当前生效的自定义字体族名（null = 系统默认）。
///
/// 应用根 watch 它并把结果传给 ThemeData.fontFamily：
/// 换字体只改这里，整套 UI 立即跟着变。
///
/// v0.9.7：内置字体（pubspec 原生声明）直接返回族名，无需 FontLoader；
/// 用户导入字体仍走 ensureLoaded 运行期注册，优先级：导入 > 内置。
final userFontFamilyProvider = FutureProvider<String?>((ref) async {
  final config = ref.watch(settingsProvider).fontConfig;
  if (!config.useCustomFont) return null;
  final path = config.customFontFilePath;
  if (path != null && path.isNotEmpty) {
    final font = ImportedFont.fromPath(path);
    return FontManagerImpl.ensureLoaded(font);
  }
  final builtin = config.builtinFamily;
  if (builtin != null && builtin.isNotEmpty) return builtin;
  return null;
});
