// 数据层/取数仓库：音效预设交换文件（.aricoveeq）。
//
// 固定格式（JSON，UTF-8），用于"导出给朋友 / 导入别人给的预设"：
// {
//   "format": "aricove.effect-preset",
//   "version": 1,
//   "exportedAt": "2026-11-28T...",
//   "preset": { "name", "preamp", "gains"[12], "chainBypassed", "nodes"[...] }
// }
//
// 只做文件编解码与校验，不碰状态；导入后的重名处理由音效状态层负责。

import 'dart:convert';

import '../../数据层/数据模型/均衡器模型.dart';
import '../../核心层/多语言/多语言服务.dart';

const String kEffectPresetFormat = 'aricove.effect-preset';
const int kEffectPresetVersion = 1;

/// 固定扩展名（不随语言变化，方便跨设备互传）。
const String kEffectPresetExtension = 'aricoveeq';

/// 把预设编码成可分享的文本。
String encodeEffectPreset(EqPreset preset) {
  return const JsonEncoder.withIndent('  ').convert(<String, Object?>{
    'format': kEffectPresetFormat,
    'version': kEffectPresetVersion,
    'exportedAt': DateTime.now().toIso8601String(),
    'preset': preset.toJson(),
  });
}

/// 解析文本；格式不符 / 版本过新 / 数据损坏一律返回 null。
EqPreset? decodeEffectPreset(String text) {
  try {
    final raw = jsonDecode(text);
    if (raw is! Map) return null;
    if (raw['format'] != kEffectPresetFormat) return null;
    final version = raw['version'];
    if (version is! num || version > kEffectPresetVersion) return null;
    return EqPreset.fromJson(raw['preset']);
  } catch (_) {
    return null;
  }
}

/// 导出文件名（去掉文件系统非法字符）。
String effectPresetFileName(String name) {
  final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
  final base = safe.isEmpty ? t('AriCove音效预设') : safe;
  return '$base.$kEffectPresetExtension';
}
