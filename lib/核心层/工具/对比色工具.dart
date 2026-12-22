// 工具：文字自动对比色计算（见规格文档第五节）。
//
// 规则：文字颜色不写死；根据文字所在背景的亮度/对比度自动选择深色或浅色文字：
// 背景亮用深字、背景暗用浅字，颜色相近时自动翻转保证可读。
// - 纯色、动态取色背景：直接取色计算（本阶段实现基础版）。
// - 用户图片背景：按文字所在区域平均亮度计算（后期实现）。

import 'dart:math' as math;
import 'dart:ui' show Color;

/// 计算对比文字色：背景亮用深字、背景暗用浅字；对比不足时自动翻转保证可读。
Color contrastTextColor(Color background) {
  const darkText = Color(0xE6000000); // 深色文字（近黑）
  const lightText = Color(0xF2FFFFFF); // 浅色文字（近白）

  final vsDark = contrastRatio(background, darkText);
  final vsLight = contrastRatio(background, lightText);

  // 对深色文字对比度更高 → 背景偏亮 → 用深字；反之用浅字。
  return vsDark >= vsLight ? darkText : lightText;
}

/// WCAG 相对亮度（0.0–1.0）。
double relativeLuminance(Color color) {
  double normalize(int channel) {
    final v = channel / 255.0;
    return v <= 0.03928
        ? v / 12.92
        : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  }

  final r = normalize(((color.r * 255.0).round()));
  final g = normalize((color.g * 255.0).round());
  final b = normalize((color.b * 255.0).round());
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/// WCAG 对比度（1.0–21.0）。
double contrastRatio(Color a, Color b) {
  final la = relativeLuminance(a);
  final lb = relativeLuminance(b);
  final lighter = math.max(la, lb);
  final darker = math.min(la, lb);
  return (lighter + 0.05) / (darker + 0.05);
}

// TODO(后期)：用户图片背景按文字所在区域平均亮度计算对比色——后期实现。
