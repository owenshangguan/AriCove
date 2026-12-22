// 共用组件：传输控件（上一首 / 播放暂停 / 下一首）的统一配色。
//
// 用户要求（第十批）："所有位置的上一首下一首 播放暂停控件 全部默认与背景
// 反明度反色相"——即控件颜色要和背景明显区分开，而不是半透明的灰。
//
// 实现：
//   1. 有封面取色时用取色，否则用主题强调色；
//   2. 做"反相相 + 反明度"，再按背景对比度兜底（<4.5 就再拉一档，<3.0 回落中性）；
//   3. 结果缓存到同一次 build 里用，不做重复计算（纯函数，代价很小）。
//
// 为什么不直接用 scheme.onSurface：onSurface 是"文字色"，在彩色封面上会糊；
// 反相后的强调色既有颜色又能保证可读，这正是用户要的。

import 'package:flutter/material.dart';

import '../../核心层/主题/自适应字色.dart';

/// 取传输控件的颜色。
///
/// [context]：用于读当前主题与明暗；
/// [accent]：封面取色（null 时用主题 primary）。
Color transportControlColor(BuildContext context, Color? accent) {
  final scheme = Theme.of(context).colorScheme;
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return adaptiveTextColor(
    accent: accent ?? scheme.primary,
    dark: isDark,
    invertHue: true,
    invertLightness: true,
    background: scheme.surface,
  );
}
