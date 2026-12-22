// 核心层/主题/封面取色：Antunes 取色思路的 Dart 自研落地（未搬运任何 LGPL/AGPL 代码）。
//
// 与 Antunes 原实现的关键差异（也是上一版反复"取色不明显"的根因）：
//   · 用 ui.instantiateImageCodec(targetWidth: 56) **直接把封面解到 48–64px**，
//     纥不先按原尺寸解码再缩 —— 3000×3000 的封面按原尺寸解码要 36MB 位图，
//     在手机上必然触发 GC 抖动甚至 OOM。
//   · 量化用 material_color_utilities（Apache-2.0）的 QuantizerCelebi + Score，
//     与 Material 3 官方取色同源，输出稳定、可比对。
//   · Score 在"没取到任何颜色"时会回 Material 默认蓝 0xFF0000FF。
//     全灰度封面、纯黑封面、透明 PNG 都会走到这条路 —— 必须先识别再换成
//     AriCove 自己的中性默认配色，绠不允许 App 忽然变蓝。
//
// 输出的 token（本文件是唯一取色口径，八种光效一律从这里拿色）：
//   surfaceTop / surfaceBottom  低彩度氛围底（上浅下深）
//   secondary                   低饱和次色（渐变下半段）
//   glow                        左上角高光（低饱和、偏亮）
//   accentText                  对 surfaceTop 对比度 ≥ 4.5:1 的强调文字色
//   lyricScrim                  歌词区遮罩（浅色底=米白半透，深色底=炭黑半透）

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:material_color_utilities/material_color_utilities.dart';

import '../../../共用组件/设计令牌.dart' show AppColors;

/// 封面取色强度（设置项：关闭 / 50% / 100%）。
enum CoverPaletteMode {
  off('off'),
  half('half'),
  full('full');

  const CoverPaletteMode(this.code);

  final String code;

  /// 0 = 关闭，0.5 = 半强度，1 = 全强度。
  double get strength => switch (this) {
    CoverPaletteMode.off => 0.0,
    CoverPaletteMode.half => 0.5,
    CoverPaletteMode.full => 1.0,
  };

  static CoverPaletteMode fromCode(String? code) => switch (code) {
    'off' => CoverPaletteMode.off,
    'half' => CoverPaletteMode.half,
    _ => CoverPaletteMode.full,
  };
}

/// 单套（亮/暗）配色 token。
@immutable
class CoverPaletteScheme {
  const CoverPaletteScheme({
    required this.surfaceTop,
    required this.surfaceBottom,
    required this.secondary,
    required this.glow,
    required this.accentText,
    required this.lyricScrim,
  });

  final Color surfaceTop;
  final Color surfaceBottom;
  final Color secondary;
  final Color glow;
  final Color accentText;
  final Color lyricScrim;

  CoverPaletteScheme lerpTo(CoverPaletteScheme other, double t) {
    if (t <= 0) return this;
    if (t >= 1) return other;
    return CoverPaletteScheme(
      surfaceTop: Color.lerp(surfaceTop, other.surfaceTop, t)!,
      surfaceBottom: Color.lerp(surfaceBottom, other.surfaceBottom, t)!,
      secondary: Color.lerp(secondary, other.secondary, t)!,
      glow: Color.lerp(glow, other.glow, t)!,
      accentText: Color.lerp(accentText, other.accentText, t)!,
      lyricScrim: Color.lerp(lyricScrim, other.lyricScrim, t)!,
    );
  }
}

/// 一首歌的完整氛围配色（亮暗两套）。
@immutable
class CoverPalette {
  const CoverPalette({
    required this.light,
    required this.dark,
    required this.seedArgb,
    required this.fromFallback,
  });

  final CoverPaletteScheme light;
  final CoverPaletteScheme dark;

  /// 量化出的主色（日志/诊断用；兜底时是中性色）。
  final int seedArgb;

  /// 是否走了兜底（全灰度/取色失败/默认蓝）。
  final bool fromFallback;

  CoverPaletteScheme forBrightness(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  CoverPalette lerpTo(CoverPalette other, double t) {
    if (t <= 0) return this;
    if (t >= 1) return other;
    return CoverPalette(
      light: light.lerpTo(other.light, t),
      dark: dark.lerpTo(other.dark, t),
      seedArgb: t < 0.5 ? seedArgb : other.seedArgb,
      fromFallback: t < 0.5 ? fromFallback : other.fromFallback,
    );
  }

  /// 强度缩放：50% = 与中性默认配色各取一半，颜色还在但更收。
  CoverPalette withStrength(double strength) {
    final s = strength.clamp(0.0, 1.0);
    if (s >= 0.999) return this;
    final neutral = CoverPalette.neutral();
    return neutral.lerpTo(this, s);
  }

  /// AriCove 自己的中性默认配色。
  ///
  /// 这是"全灰度封面"与"取色失败"唯一允许的落点：米白/炭灰 + 极低彩度冷灰次色，
  /// 与 App 默认主题（AppColors.lightBackground / darkBackground）同一族，
  /// 不会出现 Material 默认蓝那种"外来色"。
  static CoverPalette neutral() => CoverPalette(
    light: CoverPaletteScheme(
      surfaceTop: AppColors.lightBackground,
      surfaceBottom: const Color(0xFFEDE9E3),
      secondary: const Color(0xFF7C8A83),
      glow: const Color(0xFFBFCBC4),
      accentText: const Color(0xFF1F2A26),
      lyricScrim: AppColors.lightBackground.withValues(alpha: 0.62),
    ),
    dark: CoverPaletteScheme(
      surfaceTop: AppColors.darkBackground,
      surfaceBottom: const Color(0xFF101214),
      secondary: const Color(0xFF8FA09A),
      glow: const Color(0xFF3A4A45),
      accentText: const Color(0xFFEDF3F0),
      lyricScrim: Colors.black.withValues(alpha: 0.66),
    ),
    seedArgb: 0xFFF7F5F2,
    fromFallback: true,
  );
}

/// 取色耗时/内存实测数据（验证时写日志）。
@immutable
class CoverPaletteMetrics {
  const CoverPaletteMetrics({
    required this.sourceBytes,
    required this.decodeMs,
    required this.quantizeMs,
    required this.totalMs,
    required this.decodedWidth,
    required this.decodedHeight,
    required this.pixels,
    required this.decodedBytes,
    required this.uniqueColors,
    required this.averageChroma,
    required this.gray,
    required this.fallback,
    required this.seedArgb,
  });

  final int sourceBytes;
  final int decodeMs;
  final int quantizeMs;
  final int totalMs;
  final int decodedWidth;
  final int decodedHeight;
  final int pixels;

  /// 解码后 RGBA 缓冲字节数（= 峰值位图内存的主要部分）。
  final int decodedBytes;
  final int uniqueColors;
  final double averageChroma;
  final bool gray;
  final bool fallback;
  final int seedArgb;

  String get hex =>
      '#${seedArgb.toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';

  @override
  String toString() =>
      'source=${(sourceBytes / 1024).toStringAsFixed(1)}KB '
      'decode=${decodeMs}ms quantize=${quantizeMs}ms total=${totalMs}ms '
      'size=${decodedWidth}x$decodedHeight buffer=${(decodedBytes / 1024).toStringAsFixed(1)}KB '
      'unique=$uniqueColors chroma=${averageChroma.toStringAsFixed(1)} '
      'gray=$gray fallback=$fallback seed=$hex';
}

/// 一次取色的结果。
@immutable
class CoverPaletteResult {
  const CoverPaletteResult({required this.palette, required this.metrics});

  final CoverPalette palette;
  final CoverPaletteMetrics metrics;
}

/// 取色执行器（纯计算，无状态；缓存与并发控制在 [CoverPaletteService]）。
class CoverPaletteExtractor {
  const CoverPaletteExtractor._();

  /// 量化前的目标宽度：48–64px。56 是实测"够准又不贵"的甜点。
  static const int defaultTargetWidth = 56;

  /// Material 取色库在无结果时的默认蓝（必须识别，绠不能让它上屏）。
  static const int materialDefaultBlue = 0xFF0000FF;

  /// 从封面文件提取配色。任何异常都返回中性兜底，不会把异常抛给 UI 层。
  static Future<CoverPaletteResult> extract(
    String path, {
    int targetWidth = defaultTargetWidth,
  }) async {
    final total = Stopwatch()..start();
    ui.Image? image;
    try {
      final bytes = await File(path).readAsBytes();
      final decode = Stopwatch()..start();
      // 关键：targetWidth 让引擎在解码阶段就缩小，不产生原尺寸位图。
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: targetWidth.clamp(48, 64),
      );
      final frame = await codec.getNextFrame();
      image = frame.image;
      final decoded = image;
      final byteData = await decoded.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      decode.stop();
      if (byteData == null) {
        return _neutralResult(
          sourceBytes: bytes.length,
          decodeMs: decode.elapsedMilliseconds,
          totalMs: total.elapsedMilliseconds,
        );
      }

      final rgba = byteData.buffer.asUint8List();
      final quantize = Stopwatch()..start();
      final argb = _toArgbPixels(rgba, decoded.width, decoded.height);
      final quantized = await QuantizerCelebi().quantize(argb, 128);
      final ranked = Score.score(
        quantized.colorToCount,
        desired: 4,
        // 兜底色也走中性色：万一拿不到就直接落 AriCove 默认配色，不给蓝。
        fallbackColorARGB: 0xFFF7F5F2,
      );
      final chroma = _averageChroma(argb);
      quantize.stop();

      final seed = ranked.isEmpty ? 0 : ranked.first;
      final seedHct = Hct.fromInt(seed == 0 ? 0xFFF7F5F2 : seed);
      final gray = chroma < 4.0 || seedHct.chroma < 5.0;
      final unusable = seed == 0 ||
          seed == materialDefaultBlue ||
          seedHct.tone <= 3 ||
          seedHct.tone >= 99;
      final fallback = gray || unusable;

      final palette = fallback ? CoverPalette.neutral() : _build(seed);
      return CoverPaletteResult(
        palette: palette,
        metrics: CoverPaletteMetrics(
          sourceBytes: bytes.length,
          decodeMs: decode.elapsedMilliseconds,
          quantizeMs: quantize.elapsedMilliseconds,
          totalMs: total.elapsedMilliseconds,
          decodedWidth: decoded.width,
          decodedHeight: decoded.height,
          pixels: argb.length,
          decodedBytes: rgba.length,
          uniqueColors: quantized.colorToCount.length,
          averageChroma: chroma,
          gray: gray,
          fallback: fallback,
          seedArgb: palette.seedArgb,
        ),
      );
    } catch (_) {
      return _neutralResult(
        sourceBytes: 0,
        decodeMs: 0,
        totalMs: total.elapsedMilliseconds,
      );
    } finally {
      image?.dispose();
    }
  }

  static CoverPaletteResult _neutralResult({
    required int sourceBytes,
    required int decodeMs,
    required int totalMs,
  }) {
    return CoverPaletteResult(
      palette: CoverPalette.neutral(),
      metrics: CoverPaletteMetrics(
        sourceBytes: sourceBytes,
        decodeMs: decodeMs,
        quantizeMs: 0,
        totalMs: totalMs,
        decodedWidth: 0,
        decodedHeight: 0,
        pixels: 0,
        decodedBytes: 0,
        uniqueColors: 0,
        averageChroma: 0,
        gray: true,
        fallback: true,
        seedArgb: 0xFFF7F5F2,
      ),
    );
  }

  /// RGBA → ARGB 整数数组；透明像素按"压在浅底上"合成（透明 PNG 不会变成黑）。
  static List<int> _toArgbPixels(Uint8List rgba, int width, int height) {
    final count = width * height;
    final out = <int>[];
    for (var i = 0; i < count; i++) {
      final o = i * 4;
      final a = rgba[o + 3];
      var r = rgba[o];
      var g = rgba[o + 1];
      var b = rgba[o + 2];
      if (a < 255) {
        // 与浅色默认底混合，避免"透明 PNG = 一片黑"的量化结果。
        final af = a / 255.0;
        r = (r * af + 247 * (1 - af)).round().clamp(0, 255);
        g = (g * af + 245 * (1 - af)).round().clamp(0, 255);
        b = (b * af + 242 * (1 - af)).round().clamp(0, 255);
      }
      out.add(0xFF000000 | (r << 16) | (g << 8) | b);
    }
    return out;
  }

  /// 平均彩度（HCT chroma）：判断"这张封面到底有没有颜色"。
  static double _averageChroma(List<int> argb) {
    if (argb.isEmpty) return 0;
    final step = math.max(1, argb.length ~/ 512);
    var sum = 0.0;
    var n = 0;
    for (var i = 0; i < argb.length; i += step) {
      sum += Hct.fromInt(argb[i]).chroma;
      n++;
    }
    return n == 0 ? 0 : sum / n;
  }

  static CoverPalette _build(int seed) {
    final seedHct = Hct.fromInt(seed);
    final hue = seedHct.hue;
    final chroma = seedHct.chroma;

    // 底：极低彩度（8 以内），保证只是"染色"而不是"彩色屏"。
    final neutral = TonalPalette.of(
      hue,
      math.max(3.0, math.min(8.0, chroma * 0.20)),
    );
    // 次色：低饱和，上限 26。
    final secondary = TonalPalette.of(
      hue,
      math.max(8.0, math.min(26.0, chroma * 0.55)),
    );
    // 高光：比次色略鲜一点，但依然压着（<=40），且取高明度。
    final glow = TonalPalette.of(
      hue,
      math.max(10.0, math.min(40.0, chroma * 0.80)),
    );

    final lightTop = Color(neutral.get(98));
    final lightBottom = Color(neutral.get(92));
    final darkTop = Color(neutral.get(18));
    final darkBottom = Color(neutral.get(11));

    return CoverPalette(
      light: CoverPaletteScheme(
        surfaceTop: lightTop,
        surfaceBottom: lightBottom,
        secondary: Color(secondary.get(58)),
        glow: Color(glow.get(82)),
        accentText: _pickAccentText(secondary, lightTop, dark: false),
        lyricScrim: AppColors.lightBackground.withValues(alpha: 0.62),
      ),
      dark: CoverPaletteScheme(
        surfaceTop: darkTop,
        surfaceBottom: darkBottom,
        secondary: Color(secondary.get(74)),
        glow: Color(glow.get(58)),
        accentText: _pickAccentText(secondary, darkTop, dark: true),
        lyricScrim: Colors.black.withValues(alpha: 0.66),
      ),
      seedArgb: seed,
      fromFallback: false,
    );
  }

  /// 在给定底色上挑一个对比度 ≥ 4.5:1 的强调文字色。
  static Color _pickAccentText(
    TonalPalette palette,
    Color bg, {
    required bool dark,
  }) {
    if (dark) {
      for (var tone = 70; tone <= 98; tone += 2) {
        final c = Color(palette.get(tone));
        if (_contrastRatio(c, bg) >= 4.5) return c;
      }
      return Colors.white;
    }
    for (var tone = 55; tone >= 8; tone -= 2) {
      final c = Color(palette.get(tone));
      if (_contrastRatio(c, bg) >= 4.5) return c;
    }
    return Colors.black;
  }

  /// WCAG 相对亮度对比度。
  static double _contrastRatio(Color a, Color b) {
    final la = _relativeLuminance(a);
    final lb = _relativeLuminance(b);
    final hi = math.max(la, lb);
    final lo = math.min(la, lb);
    return (hi + 0.05) / (lo + 0.05);
  }

  static double _relativeLuminance(Color color) {
    double channel(double v) {
      final c = v.clamp(0.0, 1.0);
      return c <= 0.03928
          ? c / 12.92
          : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
    }

    final argb = color.toARGB32();
    final r = channel(((argb >> 16) & 0xFF) / 255.0);
    final g = channel(((argb >> 8) & 0xFF) / 255.0);
    final b = channel((argb & 0xFF) / 255.0);
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
  }

  /// 提供给外部验证页/自检用的对比度。
  static double contrastOf(Color a, Color b) => _contrastRatio(a, b);
}
