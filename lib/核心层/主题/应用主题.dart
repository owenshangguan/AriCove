// 主题：浅色 / 深色两套配色（中性高级底 + 封面动态取色点缀）。
//
// 配色策略（页面与导航规划 第九章，废弃草稿图配色）：
//   · 中性低饱和底：浅色米白 / 深色深炭灰；
//   · 主强调色默认取当前专辑封面主色（经 动态取色.dart 夹紧与对比度校验）；
//   · 无封面/无播放 → 中性雾蓝灰兜底，不硬编彩色；
//   · 卡片、按钮、进度条、歌词页、番茄钟全部从 Theme/强调色派生，保证一致。

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import '../../共用组件/设计令牌.dart';
import '../../数据层/数据模型/动效视效模型.dart';
import '../工具/对比色工具.dart';
import '字体配置.dart';
import '自适应字色.dart';

/// 取主题强调色（无封面时用中性兜底）。
Color _accentOf(Color? accent) => accent ?? AppColors.neutralAccent;

/// 构建浅色主题（[accent] 为封面取色结果，null 时中性兜底）。
/// [fontFamily]：用户导入并启用的字体族（null = 系统默认 + 回退链）。
ThemeData buildLightTheme({
  Color? accent,
  PageTransitionKind? transition,
  String? fontFamily,
  Color? fontColor,
  bool invertLightness = false,
  bool invertHue = false,
}) =>
    _baseTheme(Brightness.light, _accentOf(accent), transition, fontFamily,
        fontColor, invertLightness, invertHue);

/// 构建深色主题。
ThemeData buildDarkTheme({
  Color? accent,
  PageTransitionKind? transition,
  String? fontFamily,
  Color? fontColor,
  bool invertLightness = false,
  bool invertHue = false,
}) =>
    _baseTheme(Brightness.dark, _accentOf(accent), transition, fontFamily,
        fontColor, invertLightness, invertHue);

/// 把设置里的转场类型映射到 Material 页面转场构建器。
///
/// 说明：go_router 的普通 push 走 MaterialPage，统一受 PageTransitionsTheme 控制，
/// 因此这里改一次即可对整个 App 生效（无需逐路由改）。
/// "共享元素封面"需要播放页封面联动，先按"缩放"执行。
PageTransitionsTheme _transitionsFor(PageTransitionKind? kind) {
  final builder = switch (kind) {
    null || PageTransitionKind.platform => null,
    PageTransitionKind.slide => const CupertinoPageTransitionsBuilder(),
    PageTransitionKind.fade => const FadeUpwardsPageTransitionsBuilder(),
    PageTransitionKind.scale ||
    PageTransitionKind.sharedElementCover =>
      const ZoomPageTransitionsBuilder(),
  };
  if (builder == null) return const PageTransitionsTheme();
  return PageTransitionsTheme(
    builders: {
      TargetPlatform.android: builder,
      TargetPlatform.iOS: builder,
      TargetPlatform.windows: builder,
      TargetPlatform.macOS: builder,
      TargetPlatform.linux: builder,
    },
  );
}

ThemeData _baseTheme(
  Brightness brightness,
  Color accent, [
  PageTransitionKind? transition,
  String? fontFamily,
  Color? fontColor,
  bool invertLightness = false,
  bool invertHue = false,
]) {
  final isDark = brightness == Brightness.dark;
  // 强调色在深色模式提亮一档、浅色模式压暗一档，保证按钮/文字可读。
  final hsl = HSLColor.fromColor(accent);
  final primary = isDark
      ? hsl.withLightness(hsl.lightness.clamp(0.55, 0.78)).toColor()
      : hsl.withLightness(hsl.lightness.clamp(0.30, 0.55)).toColor();

  // 用户自定义字色（v0.12 批次重写语义，修"选了没反应"）：
  //   · **固定了颜色** → 以所选颜色为基底：**反明度固定启用**（浅色背景把字
  //     压到可读深区间、深色背景提到可读亮区间，保留用户选的色相/饱和度），
  //     **反色相由用户开关**（fontConfig.invertHue，开 = 色相 +180°）；
  //     之前这里只在对比度 ≥3.0 时才套用、否则静默丢弃，再被自适应逻辑
  //     无条件盖掉——用户怎么选都看不出变化。
  //   · **没固定颜色（彩色字体模式）** → 实时与背景反明度 + 反色相。
  //   兜底纪律不变：不达标往近黑/近白拉一档，仍不行回落主题中性字色。
  var textColor = isDark ? AppColors.darkOnSurface : AppColors.lightOnSurface;
  if (fontColor != null) {
    textColor = _fixedColorAdaptive(
      fontColor,
      dark: isDark,
      invertHue: invertHue,
      bg: isDark ? AppColors.darkBackground : AppColors.lightBackground,
    );
  } else if (invertHue || invertLightness) {
    textColor = adaptiveTextColor(
      accent: accent,
      dark: isDark,
      invertHue: invertHue,
      invertLightness: invertLightness,
    );
  }

  final scheme = ColorScheme.fromSeed(
    seedColor: primary,
    brightness: brightness,
  ).copyWith(
    primary: primary,
    onPrimary: contrastTextColor(primary),
    surface: isDark ? AppColors.darkBackground : AppColors.lightBackground,
    onSurface: textColor,
    surfaceTint: Colors.transparent,
  );

  // 自定义字体优先；回退链始终保留，缺字仍能正常显示（不打豆腐块）。
  final textTheme = ThemeData(brightness: brightness).textTheme.apply(
        fontFamily: fontFamily,
        fontFamilyFallback: FontFallbackChain.fullChain,
        bodyColor: scheme.onSurface,
        displayColor: scheme.onSurface,
      );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    pageTransitionsTheme: _transitionsFor(transition),
    fontFamily: fontFamily,
    fontFamilyFallback: FontFallbackChain.fullChain,
    textTheme: textTheme,
    // 卡片：不描边、低阴影，靠圆角与底色分层（毛玻璃质感视觉层另行叠加）。
    cardTheme: CardThemeData(
      elevation: 0,
      color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.card),
      ),
      margin: EdgeInsets.zero,
    ),
    dividerTheme: DividerThemeData(
      color: scheme.onSurface.withValues(alpha: 0.08),
      thickness: 1,
      space: 1,
    ),
    iconTheme: IconThemeData(color: scheme.onSurface, size: 22),
    listTileTheme: ListTileThemeData(
      iconColor: scheme.onSurface.withValues(alpha: 0.75),
      textColor: scheme.onSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.chip),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? scheme.primary
            : scheme.onSurface.withValues(alpha: 0.4),
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? scheme.primary.withValues(alpha: 0.35)
            : scheme.onSurface.withValues(alpha: 0.12),
      ),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: scheme.primary,
      inactiveTrackColor: scheme.onSurface.withValues(alpha: 0.14),
      thumbColor: scheme.primary,
      trackHeight: 3,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: isDark ? const Color(0xFF2A2E32) : const Color(0xFF2E3238),
      contentTextStyle: const TextStyle(color: Color(0xFFF2F3F4)),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.chip),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.sheet)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.sheet),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: isDark ? const Color(0xFF1A1D1F) : AppColors.lightSurface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primary.withValues(alpha: 0.16),
      elevation: 0,
      height: 64,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
    ),
  );
}

/// 用户**固定字色**的自适应处理（v0.12 批次）。
///
/// 语义（用户原话）："如果用户固定选了某一种字体颜色的话，就实时的与背景色
/// 反明度，是否反色相由用户自己选择开启/关闭"：
///   · 反明度固定启用：浅色背景把字压进可读深区间、深色背景提进可读亮区间，
///     **保留用户选的色相与饱和度**（只是明度被拉进可读范围）；
///   · [invertHue] 为 true 时色相 +180°（用户自选的开关）；
///   · 对比度兜底：不达标先往近黑/近白拉一档，仍不达标回落到原色。
Color _fixedColorAdaptive(
  Color color, {
  required bool dark,
  required bool invertHue,
  required Color bg,
}) {
  var hsl = HSLColor.fromColor(color);
  if (invertHue) hsl = hsl.withHue((hsl.hue + 180) % 360);
  final sat = hsl.saturation.clamp(0.0, 0.62).toDouble();
  // 反明度：与背景明度反向——浅色主题（亮背景）字要深，深色主题字要亮。
  var targetL = dark
      ? hsl.lightness.clamp(0.66, 0.95)
      : hsl.lightness.clamp(0.06, 0.40);
  var c = HSLColor.fromAHSL(1, hsl.hue, sat, targetL).toColor();
  if (contrastRatio(c, bg) < 3.0) {
    targetL = dark ? 0.94 : 0.09;
    c = HSLColor.fromAHSL(1, hsl.hue, sat, targetL).toColor();
  }
  if (contrastRatio(c, bg) < 2.0) return color; // 最后兜底：原样返回用户所选
  return c;
}
