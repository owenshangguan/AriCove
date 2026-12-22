// 共用组件：可换形态的播放进度条（吃 动效设置.progressStyle）。
//
// v0.9.5（用户反馈）重写：
//   ① 形态精简为 6 种：平滑 / 流光 / 波浪 / 频谱柱 / 海浪 / K 线图；
//   ② 删掉"直线轨道"这个通用底衬——非直线形态背后不再压一条直线进度条
//      （上一版所有形态都先画一条直线轨道，波浪和柱状叠在上面非常难看）；
//   ③ 动效全部做在**线条/柱体本身**：波浪与海浪的振幅加大、相位滚动明显，
//      K 线图的蜡烛体上下跳动；只有"平滑"还保留一个很小的圆点端点。
//
// 为什么自绘：设置里的"进度条形态"必须有真实消费方，否则就是假开关。
// 拖拽与点击均可定位（非纯装饰）。

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../数据层/数据模型/动效视效模型.dart';

class StyledProgressBar extends StatefulWidget {
  const StyledProgressBar({
    super.key,
    required this.value,
    this.style = ProgressBarStyle.smoothSlider,
    this.color,
    this.onChanged,
    this.animate = true,
    this.height = 26,
    this.lineWidth = 4,
    this.amplitude = 1.0,
  });

  /// 进度 0–1。
  final double value;

  /// 形态。
  final ProgressBarStyle style;

  /// 主色（null 用主题 primary）。
  final Color? color;

  /// 拖动/点击回调（null = 只读）。
  final ValueChanged<double>? onChanged;

  /// 是否播放装饰动画（动效级别 off 时传 false）。
  final bool animate;

  final double height;
  final double lineWidth;

  /// 波动幅度倍率（来自设置里的"幅度"参数，默认 1.0）。
  final double amplitude;

  @override
  State<StyledProgressBar> createState() => _StyledProgressBarState();
}

class _StyledProgressBarState extends State<StyledProgressBar>
    with SingleTickerProviderStateMixin {
    late final AnimationController _controller = AnimationController(
      vsync: this,
      // 24 秒一轮（v0.9.7 用户第二次反馈"几秒钟就重复、闪一下太突兀"）。
      //
      // 关键不在周期长短，而在**回环是否连续**：所有形态的时间项都改成
      // 2π 的整数倍（1 或 2 圈），phase 从 1 回到 0 时图案与上一帧完全重合，
      // 因此不会有"跳一下"的闪动；周期再拉长只是让整体变化更慢更安静。
      duration: const Duration(milliseconds: 24000),
    );

  @override
  void initState() {
    super.initState();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant StyledProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate ||
        oldWidget.style != widget.style) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    if (!widget.animate) {
      _controller.stop();
      _controller.value = 0;
      return;
    }
    if (!_controller.isAnimating) _controller.repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _seek(Offset localPosition, double width) {
    final onChanged = widget.onChanged;
    if (onChanged == null || width <= 0) return;
    final ratio = (localPosition.dx / width).clamp(0.0, 1.0);
    onChanged(ratio);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = widget.color ?? scheme.primary;
    // 未播放段原来的 0.12 太淡，深色底上几乎看不见，用户会以为"进度条不动"。
    // 提到 0.26，已播/未播一眼能分。
    final track = scheme.onSurface.withValues(alpha: 0.26);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _seek(d.localPosition, width),
          onHorizontalDragUpdate: (d) => _seek(d.localPosition, width),
          child: SizedBox(
            height: widget.height,
            width: double.infinity,
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                return CustomPaint(
                  painter: _ProgressPainter(
                    value: widget.value.clamp(0.0, 1.0),
                    style: widget.style,
                    color: color,
                    trackColor: track,
                    lineWidth: widget.lineWidth,
                    phase: _controller.value,
                    animate: widget.animate,
                    amplitude: widget.amplitude.clamp(0.6, 2.4),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class _ProgressPainter extends CustomPainter {
  _ProgressPainter({
    required this.value,
    required this.style,
    required this.color,
    required this.trackColor,
    required this.lineWidth,
    required this.phase,
    required this.animate,
    required this.amplitude,
  });

  final double value;
  final ProgressBarStyle style;
  final Color color;
  final Color trackColor;
  final double lineWidth;
  final double phase;
  final bool animate;
  final double amplitude;

  /// 动画相位（不播动画时恒为 0，保证静态可截图）。
  double get _t => animate ? phase * 2 * math.pi : 0;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final w = size.width;
    final filled = (w * value).clamp(0.0, w);

    switch (style) {
      case ProgressBarStyle.smoothSlider:
        _paintSmooth(canvas, size, filled, cy, w);
        break;
      case ProgressBarStyle.glowFlow:
        _paintGlowFlow(canvas, size, filled, cy, w);
        break;
      case ProgressBarStyle.wave:
        _paintWave(canvas, size, filled, cy, w);
        break;
      case ProgressBarStyle.spectrumBars:
        _paintBars(canvas, size, filled);
        break;
      case ProgressBarStyle.oceanWave:
        _paintOcean(canvas, size, filled, cy, w);
        break;
      case ProgressBarStyle.candlestick:
        _paintCandles(canvas, size, filled, cy);
        break;
      case ProgressBarStyle.heartPulse:
        _paintHeartPulse(canvas, size, filled, cy);
        break;
      case ProgressBarStyle.mountainRange:
        _paintMountainRange(canvas, size, filled, cy);
        break;
      case ProgressBarStyle.ribbonFlow:
        _paintRibbon(canvas, size, filled, cy);
        break;
    }
  }

  // ── 平滑：直线轨道 + 已播直线 + 小圆点 ──
  void _paintSmooth(Canvas canvas, Size size, double filled, double cy, double w) {
    canvas.drawLine(
      Offset(0, cy),
      Offset(w, cy),
      Paint()
        ..color = trackColor
        ..strokeWidth = lineWidth
        ..strokeCap = StrokeCap.round,
    );
    if (filled <= 0) return;
    canvas.drawLine(
      Offset(0, cy),
      Offset(filled, cy),
      Paint()
        ..color = color
        ..strokeWidth = lineWidth
        ..strokeCap = StrokeCap.round,
    );
    // 端点做小（用户明确说不要"前面那个大圆点"抢戏）。
    canvas.drawCircle(Offset(filled, cy), lineWidth * 0.85, Paint()..color = color);
  }

  // ── 流光：直线 + 一道白色高光沿已播段来回扫 ──
  void _paintGlowFlow(
      Canvas canvas, Size size, double filled, double cy, double w) {
    final line = Paint()
      ..strokeWidth = lineWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(0, cy), Offset(w, cy), line..color = trackColor);
    if (filled <= 0) return;
    canvas.drawLine(Offset(0, cy), Offset(filled, cy), line..color = color);

    final span = math.max(filled, 1.0);
    // 用正弦往返代替线性扫过：端点速度为 0，回到起点时不会"啪"地跳回去。
    final sweep = (math.sin(_t - math.pi / 2) + 1) / 2;
    final glowX = sweep * span;
    final glowPaint = Paint()
      ..shader = const LinearGradient(
        colors: [Colors.transparent, Colors.white, Colors.transparent],
      ).createShader(
          Rect.fromLTWH(glowX - 26, cy - 8, 52, 16))
      ..strokeWidth = lineWidth + 1.6
      ..strokeCap = StrokeCap.round
      ..blendMode = BlendMode.plus;
    canvas.drawLine(Offset(0, cy), Offset(filled, cy), glowPaint);
  }

  // ── 波浪：两条正弦叠加，已播段实、未播段淡；无直线底衬 ──
  void _paintWave(Canvas canvas, Size size, double filled, double cy, double w) {
    final amp = (size.height * 0.20) * amplitude;
    Path build(double startX, double endX) {
      final path = Path();
      var first = true;
      for (var x = startX; x <= endX; x += 3) {
        // 时间项取 1 / 2 圈（整数）→ 一轮结束无缝接上，不闪。
        final y = cy +
            math.sin(x / 26 + _t * 4) * amp +
            math.sin(x / 11 - _t * 6) * amp * 0.35;
        if (first) {
          path.moveTo(x, y);
          first = false;
        } else {
          path.lineTo(x, y);
        }
      }
      return path;
    }

    // 未播段：淡到几乎看不见，但仍能看出总长（不画直线）。
    if (w > filled) {
      canvas.drawPath(
        build(filled, w),
        Paint()
          ..color = trackColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = lineWidth * 0.9
          ..strokeCap = StrokeCap.round,
      );
    }
    if (filled > 0) {
      canvas.drawPath(
        build(0, filled),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = lineWidth
          ..strokeCap = StrokeCap.round,
      );
      // 波峰上的一点高光，让"在流动"更明显（不是滑块圆点）。
      final cx = filled;
      final cyy = cy +
          math.sin(cx / 26 + _t * 4) * amp +
          math.sin(cx / 11 - _t * 6) * amp * 0.35;
      canvas.drawCircle(
        Offset(cx, cyy),
        lineWidth * 0.7,
        Paint()..color = Colors.white.withValues(alpha: 0.85),
      );
    }
  }

  // ── 频谱柱：整排柱子，已播高、未播矮；无直线底衬 ──
  void _paintBars(Canvas canvas, Size size, double filled) {
    final count = math.max(10, (size.width / 9).floor());
    final step = size.width / count;
    final barW = step * 0.58;
    for (var i = 0; i < count; i++) {
      final x = i * step + step / 2;
      final inFilled = x <= filled;
      final wave = (math.sin(_t + i * 0.55) + 1) / 2;
      final h = inFilled
          ? size.height * (0.30 + 0.62 * wave) * amplitude.clamp(0.8, 1.25)
          : size.height * 0.12;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
              center: Offset(x, size.height / 2), width: barW, height: h),
          Radius.circular(barW / 2),
        ),
        Paint()
          ..color = inFilled ? color : trackColor,
      );
    }
  }

  // ── 海浪：实心水体 + 波峰线 + 第二层错相浪，起伏比"波浪"更大 ──
  void _paintOcean(Canvas canvas, Size size, double filled, double cy, double w) {
    final amp = (size.height * 0.26) * amplitude;

    double crestY(double x, double phaseShift) =>
        cy +
        math.sin(x / 30 + _t * 4 + phaseShift) * amp +
        math.sin(x / 12 - _t * 6 + phaseShift) * amp * 0.42;

    // 未播段：淡浪线（保持"总长可见"但不画直线）。
    if (w > filled) {
      final faint = Path();
      for (var x = filled; x <= w; x += 3) {
        final y = crestY(x, 0);
        x == filled ? faint.moveTo(x, y) : faint.lineTo(x, y);
      }
      canvas.drawPath(
        faint,
        Paint()
          ..color = trackColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = lineWidth * 0.9
          ..strokeCap = StrokeCap.round,
      );
    }

    if (filled <= 0) return;

    // 水体：波峰线到基线之间填充（低透明度），像一截海水。
    final body = Path()..moveTo(0, size.height);
    for (var x = 0.0; x <= filled; x += 3) {
      body.lineTo(x, crestY(x, 0));
    }
    body.lineTo(filled, size.height);
    body.close();
    canvas.drawPath(
      body,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.55), color.withValues(alpha: 0.10)],
        ).createShader(Rect.fromLTWH(0, 0, filled, size.height)),
    );

    // 主波峰 + 副波峰（错相），两条都在动。
    for (var layer = 0; layer < 2; layer++) {
      final path = Path();
      for (var x = 0.0; x <= filled; x += 3) {
        final y = crestY(x, layer * 0.9) - layer * 2.0;
        x == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = layer == 0
              ? color
              : Colors.white.withValues(alpha: 0.28)
          ..style = PaintingStyle.stroke
          ..strokeWidth = layer == 0 ? lineWidth : lineWidth * 0.7
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  // ── K 线图：已播段一排蜡烛体 + 上下影线，整体上下跳动 ──
  void _paintCandles(Canvas canvas, Size size, double filled, double cy) {
    final slot = math.max(10.0, lineWidth * 2.4);
    final count = math.max(1, (size.width / slot).floor());
    final step = size.width / count;
    final bodyW = step * 0.55;
    final maxBody = size.height * 0.46 * amplitude.clamp(0.8, 1.6);

    for (var i = 0; i < count; i++) {
      final x = i * step + step / 2;
      final inFilled = x <= filled;
      // 每根蜡烛的高度按正弦独立起伏（找到"跳动"的感觉，不是整齐一条线）。
      final h = maxBody *
          (0.30 + 0.55 * ((math.sin(_t + i * 0.9) + 1) / 2));
      final up = math.sin(_t + i * 0.9) >= 0;
      final bodyColor = inFilled
          ? (up ? color : color.withValues(alpha: 0.55))
          : trackColor;
      final offset = math.sin(_t * 2 + i * 0.6) * size.height * 0.06;

      // 影线
      canvas.drawLine(
        Offset(x, cy - h - 3 + offset),
        Offset(x, cy + h * 0.2 + 3 + offset),
        Paint()
          ..color = bodyColor
          ..strokeWidth = 1.2,
      );
      // 蜡烛体
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
              center: Offset(x, cy - h / 2 + offset), width: bodyW, height: h),
          const Radius.circular(1.5),
        ),
        Paint()..color = bodyColor,
      );
    }
  }

  // ── 心跳波：双峰搏动沿轨道滚动，已播实色、未播淡色 ──
  void _paintHeartPulse(Canvas canvas, Size size, double filled, double cy) {
    final amp = size.height * 0.30 * amplitude.clamp(0.7, 1.7);
    const span = 120.0;
    double ecg(double u) {
      // u ∈ [0,1)：前 55% 平缓基线，后 45% 一次"双峰"搏动。
      if (u < 0.55) return math.sin(u * math.pi * 2) * 0.05;
      final v = (u - 0.55) / 0.45;
      return math.sin(v * math.pi * 2) * 0.58 +
          math.sin(v * math.pi * 4) * 0.30;
    }

    void stroke(double from, double to, Color strokeColor, double width) {
      final path = Path();
      var started = false;
      for (var x = from; x <= to; x += 2.5) {
        // 平移量取整圈 → 回环时波形恰好接上（原来是 0.55 圈，回环会跳）。
        final u = (((x / span) - _t * 2) % 1 + 1) % 1;
        final y = cy - ecg(u) * amp;
        if (!started) {
          path.moveTo(x, y);
          started = true;
        } else {
          path.lineTo(x, y);
        }
      }
      if (!started) return;
      canvas.drawPath(
        path,
        Paint()
          ..color = strokeColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // 未播段：淡基线（不叠直线，心跳本身就是轨道）。
    stroke(0, size.width, trackColor, lineWidth * 0.85);
    if (filled > 0) stroke(0, filled, color, lineWidth);
  }

  // ── 山峦：三层三角山脊缓慢平移，已播段实色、未播段淡色 ──
  void _paintMountainRange(Canvas canvas, Size size, double filled, double cy) {
    final amp = size.height * 0.36 * amplitude.clamp(0.7, 1.8);
    for (var layer = 0; layer < 3; layer++) {
      // 周期加大到 200/260/320，速度取整数圈：山脊更宽、移动更缓，
      // 且一轮结束无缝衔接（之前 0.10/0.15/0.20 圈会造成回环跳变）。
      final period = 200.0 - layer * 40;
      const speed = 1.0;
      final level = 1 - layer * 0.16;
      Path ridge(double from, double to) {
        final path = Path();
        var started = false;
        for (var x = from; x <= to; x += 2.5) {
          final u = ((x / period) + _t * speed) % 1;
          final peak = 1 - (u * 2 - 1).abs(); // 三角山脊 0→1→0
          final y = cy + amp * (0.42 - peak * 0.78) * level;
          if (!started) {
            path.moveTo(x, y);
            started = true;
          } else {
            path.lineTo(x, y);
          }
        }
        return path;
      }

      // 未播段（淡）
      canvas.drawPath(
        ridge(0, size.width),
        Paint()
          ..color = trackColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = lineWidth * 0.8,
      );
      if (filled <= 0) continue;
      // 已播段：山体填充 + 主色山脊
      final main = ridge(0, filled);
      final body = Path.from(main)
        ..lineTo(filled, size.height)
        ..lineTo(0, size.height)
        ..close();
      canvas.drawPath(
        body,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              color.withValues(alpha: 0.42 - layer * 0.10),
              color.withValues(alpha: 0.02),
            ],
          ).createShader(Rect.fromLTWH(0, 0, filled, size.height)),
      );
      canvas.drawPath(
        main,
        Paint()
          ..color = layer == 0 ? color : color.withValues(alpha: 0.75)
          ..style = PaintingStyle.stroke
          ..strokeWidth = layer == 0 ? lineWidth : lineWidth * 0.7,
      );
    }
  }

  // ── 丝带：两条同频错相的曲线夹出一条飘带 ──
  void _paintRibbon(Canvas canvas, Size size, double filled, double cy) {
    final amp = size.height * 0.26 * amplitude.clamp(0.7, 1.8);
    double waveY(double x, double shift) =>
        cy + amp * math.sin(x / 26 + _t * 4 + shift);

    void drawBand(double from, double to, double opacity) {
      if (to <= from) return;
      final top = Path();
      final bottom = Path();
      var started = false;
      for (var x = from; x <= to; x += 2.5) {
        final y1 = waveY(x, 0);
        final y2 = waveY(x, 0.85);
        if (!started) {
          top.moveTo(x, y1);
          bottom.moveTo(x, y2);
          started = true;
        } else {
          top.lineTo(x, y1);
          bottom.lineTo(x, y2);
        }
      }
      final band = Path.from(top)
        ..lineTo(to, waveY(to, 0.85));
      for (var x = to; x >= from; x -= 2.5) {
        band.lineTo(x, waveY(x, 0.85));
      }
      band.close();
      canvas.drawPath(band, Paint()..color = color.withValues(alpha: opacity * 0.35));
      canvas.drawPath(
        top,
        Paint()
          ..color = color.withValues(alpha: opacity)
          ..style = PaintingStyle.stroke
          ..strokeWidth = lineWidth
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawPath(
        bottom,
        Paint()
          ..color = color.withValues(alpha: opacity * 0.6)
          ..style = PaintingStyle.stroke
          ..strokeWidth = lineWidth * 0.75
          ..strokeCap = StrokeCap.round,
      );
    }

    drawBand(0, size.width, 0.22);
    if (filled > 0) drawBand(0, filled, 1.0);
  }

  @override
  bool shouldRepaint(covariant _ProgressPainter oldDelegate) =>
      oldDelegate.value != value ||
      oldDelegate.style != style ||
      oldDelegate.color != color ||
      oldDelegate.phase != phase ||
      oldDelegate.animate != animate ||
      oldDelegate.amplitude != amplitude;
}
