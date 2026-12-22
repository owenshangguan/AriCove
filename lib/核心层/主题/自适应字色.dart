// 核心层/主题：自适应文字色（v0.9.7 · 用户要求）。
//
// 用户原话：
//   "字体增加2个功能：取主题色动态反明度 默认开启；取主题色做动态反色 默认开启；
//    开启时询问是否作用于歌词"
//
// 语义解释（落在实现里，避免含糊）：
//   · 动态反明度：文字明度跟**背景**反向自适应（背景暗→浅字、背景亮→深字），
//     色相仍借一点主题色，让字不是纯灰。
//   · 动态反色：文字取主题色的**补色**（色相 +180°），明度按背景反向，
//     保证"既跟封面主色呼应、又不会和主色糊在一起"。
//   · 两者可同时开：反色本身已含明度处理，所以反色优先；只开反明度时走第一档。
//
// 兜底纪律（不能被设置项弄坏界面）：
//   算出来的颜色一律过一遍对比度检查，不达标就往"近黑/近白"方向再拉一档，
//   仍不达标则直接回落到主题中性字色——宁可没效果，也不能看不见字。

import 'package:flutter/material.dart' show Color, HSLColor;

import '../工具/对比色工具.dart';
import '../../共用组件/设计令牌.dart';

/// 计算自适应文字色。
///
/// [accent] 当前主题色（封面取色）；[dark] 是否深色主题；
/// [baseColor] 用户自选字色（优先作为起点）；[background] 文字所在背景。
Color adaptiveTextColor({
  required Color accent,
  required bool dark,
  bool invertLightness = true,
  bool invertHue = true,
  Color? baseColor,
  Color? background,
}) {
  final bg = background ??
      (dark ? AppColors.darkBackground : AppColors.lightBackground);
  final fallback =
      baseColor ?? (dark ? AppColors.darkOnSurface : AppColors.lightOnSurface);

  // 两个开关都关：完全不动，交回原字色/主题字色。
  if (!invertLightness && !invertHue) return fallback;

  final hsl = HSLColor.fromColor(accent);

  if (invertHue) {
    // 反色：补色 + 反向明度。饱和度压一档，避免大面积文字过于艳。
    final hue = (hsl.hue + 180) % 360;
    final sat = (hsl.saturation * 0.62).clamp(0.06, 0.45).toDouble();
    var c = HSLColor.fromAHSL(
      1,
      hue,
      sat,
      dark ? 0.88 : 0.16,
    ).toColor();
    if (contrastRatio(c, bg) < 4.5) {
      c = HSLColor.fromAHSL(1, hue, sat, dark ? 0.96 : 0.09).toColor();
    }
    if (contrastRatio(c, bg) < 3.0) return fallback;
    return c;
  }

  // 只开反明度：把主题色的明度反向映射到"可读区间"，色相仍取主题色。
  final targetL = dark
      ? (0.94 - hsl.lightness * 0.16).clamp(0.74, 0.96).toDouble()
      : (0.12 + (1 - hsl.lightness) * 0.14).clamp(0.08, 0.28).toDouble();
  final sat = (hsl.saturation * 0.30).clamp(0.0, 0.30).toDouble();
  final c = HSLColor.fromAHSL(1, hsl.hue, sat, targetL).toColor();
  if (contrastRatio(c, bg) < 3.0) return fallback;
  return c;
}
