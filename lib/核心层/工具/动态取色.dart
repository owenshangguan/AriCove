// 核心层/工具：封面动态取色（DominantColor）。
//
// v0.16.7 整改：从"分桶取最大"换成主流做法 **k-means 聚类**——
//   1. 封面缩到 64px 宽解码，所有不透明像素扔进 RGB 三维颜色空间；
//   2. 用 k-means++ 初始化 + 8 轮迭代聚成最多 8 簇，每簇中心即候选主题色；
//   3. 综合打分 = 面积权重 × 饱和度 × 对比度 × 视觉显著性（含中心偏置）；
//   4. 对胜出色做 HSL 夹紧 + WCAG 对比度校验（可读性）。
//
// 无封面时由上层（取色状态）随机给一个稳定的颜色，见 accentColorProvider。

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '对比色工具.dart';

/// 封面取色工具（DominantColor）。
class DominantColor {
  DominantColor._();

  /// 计算缓存（键 = 文件路径，值 = 取色结果；null 表示取色失败）。
  static final Map<String, Color?> _cache = <String, Color?>{};

  /// k-means 聚类簇数（8 簇足够覆盖常见封面；再大收益递减）。
  static const int _k = 8;

  /// 迭代轮数（8 轮在这个分辨率下已收敛，再多只是白耗电）。
  static const int _iterations = 8;

  /// 从封面文件提取强调色；失败/无文件返回 null（调用方用中性底兜底）。
  static Future<Color?> fromFile(String? path) async {
    if (path == null || path.isEmpty) return null;
    if (_cache.containsKey(path)) return _cache[path];
    try {
      final file = File(path);
      if (!await file.exists()) {
        _cache[path] = null;
        return null;
      }
      final bytes = await file.readAsBytes();
      final color = await fromBytes(bytes);
      _cache[path] = color;
      return color;
    } catch (_) {
      _cache[path] = null;
      return null;
    }
  }

  /// 从图片字节提取强调色（供内嵌封面/网络封面复用）。
  static Future<Color?> fromBytes(Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 64);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final width = image.width;
      final height = image.height;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      codec.dispose();
      if (data == null) return null;
      return _kmeans(data.buffer.asUint8List(), width, height);
    } catch (_) {
      return null;
    }
  }

  /// k-means 聚类 + 综合打分。
  static Color? _kmeans(Uint8List rgba, int width, int height) {
    // ── 1. 收集不透明像素（RGB + 归一化坐标，用于中心偏置） ──
    final pixels = <_Px>[];
    final total = width * height;
    for (var i = 0, p = 0; i + 3 < rgba.length; i += 4, p++) {
      final a = rgba[i + 3];
      if (a < 128) continue;
      final x = (p % width) / width - 0.5;
      final y = (p ~/ width) / height - 0.5;
      pixels.add(_Px(
        rgba[i].toDouble(),
        rgba[i + 1].toDouble(),
        rgba[i + 2].toDouble(),
        x,
        y,
      ));
    }
    if (pixels.isEmpty) return null;
    if (total <= 0) return null;

    final k = math.min(_k, pixels.length);
    // ── 2. k-means++ 初始化：第一个随机，后续按距离平方概率挑远点 ──
    final rnd = math.Random(20261201);
    final first = pixels[rnd.nextInt(pixels.length)];
    final centers = <_Vec3>[_Vec3(first.r, first.g, first.b)];
    while (centers.length < k) {
      var sum = 0.0;
      final dists = Float64List(pixels.length);
      for (var i = 0; i < pixels.length; i++) {
        var best = double.infinity;
        for (final c in centers) {
          final d = c.distanceSq(pixels[i]);
          if (d < best) best = d;
        }
        dists[i] = best;
        sum += best;
      }
      if (sum <= 0) break;
      var target = rnd.nextDouble() * sum;
      var pick = pixels.length - 1;
      for (var i = 0; i < pixels.length; i++) {
        target -= dists[i];
        if (target <= 0) {
          pick = i;
          break;
        }
      }
      centers.add(_Vec3(pixels[pick].r, pixels[pick].g, pixels[pick].b));
    }

    // ── 3. 迭代分配 / 更新中心 ──
    final assignments = Int32List(pixels.length);
    for (var iter = 0; iter < _iterations; iter++) {
      var changed = false;
      for (var i = 0; i < pixels.length; i++) {
        var best = 0;
        var bestD = double.infinity;
        for (var c = 0; c < centers.length; c++) {
          final d = centers[c].distanceSq(pixels[i]);
          if (d < bestD) {
            bestD = d;
            best = c;
          }
        }
        if (assignments[i] != best) {
          assignments[i] = best;
          changed = true;
        }
      }
      final sums = List<_Vec3>.generate(
          centers.length, (_) => _Vec3(0, 0, 0));
      final counts = List<int>.filled(centers.length, 0);
      for (var i = 0; i < pixels.length; i++) {
        final c = assignments[i];
        final p = pixels[i];
        sums[c] = sums[c] + _Vec3(p.r, p.g, p.b);
        counts[c]++;
      }
      for (var c = 0; c < centers.length; c++) {
        if (counts[c] > 0) {
          centers[c] = _Vec3(
            sums[c].r / counts[c],
            sums[c].g / counts[c],
            sums[c].b / counts[c],
          );
        }
      }
      if (!changed) break;
    }

    // ── 4. 统计每簇：面积、中心偏置（视觉显著性的一部分） ──
    final counts = List<int>.filled(centers.length, 0);
    final cx = List<double>.filled(centers.length, 0);
    final cy = List<double>.filled(centers.length, 0);
    for (var i = 0; i < pixels.length; i++) {
      final c = assignments[i];
      counts[c]++;
      cx[c] += pixels[i].x;
      cy[c] += pixels[i].y;
    }

    // 图像平均亮度：用于"对比度"（与整体基调差异越大越显眼）。
    var avgL = 0.0;
    for (final p in pixels) {
      avgL += _luminance(p.r, p.g, p.b);
    }
    avgL /= pixels.length;

    // ── 5. 综合打分：面积^0.55 × 饱和度 × 对比度 × 视觉显著性 ──
    _ClusterScore? best;
    _ClusterScore? fallback;
    for (var c = 0; c < centers.length; c++) {
      if (counts[c] == 0) continue;
      final center = centers[c];
      final area = counts[c] / pixels.length;
      final color = Color.fromRGBO(
          center.r.round().clamp(0, 255),
          center.g.round().clamp(0, 255),
          center.b.round().clamp(0, 255),
          1);
      final hsl = HSLColor.fromColor(color);
      final l = _luminance(center.r, center.g, center.b);
      // 对比度：与图像平均亮度差 + 亮度不要太极端。
      final contrast = (l - avgL).abs() * 2 + (1 - (l - 0.55).abs() * 2).clamp(0.0, 1.0);
      // 视觉显著性：离画面中心越近权重越高（0.85–1.35）。
      final px = cx[c] / counts[c];
      final py = cy[c] / counts[c];
      final centerBias = 1.35 - (math.sqrt(px * px + py * py) / 0.707).clamp(0.0, 1.0) * 0.5;
      // 色度（max-min）：越"有颜色"越适合作强调色。
      final chroma = (math.max(center.r, math.max(center.g, center.b)) -
              math.min(center.r, math.min(center.g, center.b))) /
          255.0;

      var score = math.pow(area, 0.55).toDouble() *
          (0.35 + hsl.saturation) *
          (0.55 + contrast) *
          centerBias *
          (0.6 + chroma);
      // 审美惩罚：近灰/近黑/近白不适合做主题色（但不能直接丢弃，
      // 否则纯黑白封面会取不到色 → 用 fallback 兜底）。
      if (hsl.saturation < 0.15) score *= 0.30;
      if (l < 0.12 || l > 0.92) score *= 0.20;
      // 避免土黄廉价感（与旧规则一致）。
      if (hsl.hue >= 35 && hsl.hue <= 65 && hsl.saturation < 0.45) {
        score *= 0.35;
      }

      final entry = _ClusterScore(color, score, area);
      if (best == null || score > best.score) best = entry;
      // fallback：分数最高的"面积大"簇（哪怕灰），保证永远有结果。
      if (fallback == null || area > fallback.area) fallback = entry;
    }

    final chosen = (best != null && best.score > 0) ? best : fallback;
    if (chosen == null) return null;
    return sanitize(chosen.color);
  }

  static double _luminance(double r, double g, double b) =>
      (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;

  /// 可读性校验与夹紧：
  ///   饱和度 ≤0.78（不刺眼）、亮度 0.42–0.68；
  ///   与中性底（深炭灰/米白）对比度不足时继续提亮/压暗。
  static Color sanitize(Color color) {
    var hsl = HSLColor.fromColor(color);
    hsl = hsl.withSaturation(hsl.saturation.clamp(0.30, 0.72));
    hsl = hsl.withLightness(hsl.lightness.clamp(0.42, 0.68));
    var result = hsl.toColor();

    // 与深色底（#16181A）和浅色底（#F7F5F2）都要能撑起按钮文字；
    // 取两者中较差的对比度，不足 3.0 时按方向调整亮度。
    const darkBg = Color(0xFF16181A);
    const lightBg = Color(0xFFF7F5F2);
    var guard = 0;
    while (guard++ < 12) {
      final worst = math.min(
        contrastRatio(result, darkBg),
        contrastRatio(result, lightBg),
      );
      if (worst >= 3.0) break;
      final l = HSLColor.fromColor(result).lightness;
      // 亮度偏低 → 提亮；偏高 → 压暗（对比度瓶颈通常来自与近色底）。
      final step = l < 0.55 ? 0.04 : -0.04;
      result = HSLColor.fromColor(result)
          .withLightness((l + step).clamp(0.30, 0.80))
          .toColor();
    }
    return result;
  }

  /// 无封面时的兜底主题色（v0.16.7）。
  ///
  /// 用户要求：没有封面就随机给一个颜色。这里用歌曲 ID 做种子——
  /// 看起来是随机色，但同一首歌每次都是同一个颜色，不会每次进页面都跳色。
  static Color randomFor(String seed) {
    final hash = seed.hashCode.abs();
    final hue = (hash % 360).toDouble();
    return sanitize(HSLColor.fromAHSL(1, hue, 0.62, 0.55).toColor());
  }

  /// 清空缓存（封面更换后手动失效）。
  static void evict(String? path) {
    if (path != null) _cache.remove(path);
  }
}

/// 像素：RGB（0–255）+ 归一化坐标（-0.5..0.5，用于中心偏置）。
class _Px {
  const _Px(this.r, this.g, this.b, this.x, this.y);
  final double r, g, b, x, y;
}

/// 三维颜色向量。
class _Vec3 {
  const _Vec3(this.r, this.g, this.b);
  final double r, g, b;

  _Vec3 operator +(_Vec3 o) => _Vec3(r + o.r, g + o.g, b + o.b);
  _Vec3 operator /(int n) => _Vec3(r / n, g / n, b / n);

  double distanceSq(_Px p) {
    final dr = r - p.r, dg = g - p.g, db = b - p.b;
    return dr * dr + dg * dg + db * db;
  }
}

/// 簇的评分结果。
class _ClusterScore {
  const _ClusterScore(this.color, this.score, this.area);
  final Color color;
  final double score;
  final double area;
}
