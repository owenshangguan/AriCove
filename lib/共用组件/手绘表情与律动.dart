// 共用组件：手绘风格表情与装饰性律动。
//
// 为什么手绘而不是 Emoji：规格明确"手绘 SVG 积极表情，不用 Emoji、不用黄色表情"。
// 本阶段不打包 SVG 素材，用 CustomPainter 画一套线性表情（圆脸 + 弧线眼 + 微笑），
// 颜色取主题强调色低饱和版本，与整体风格一致；后续换 SVG/Pet 动画时只替换本组件。
//
// 2026-12-15 反馈：
//   · 去掉之前单独加在脸外面的耳朵（尖耳朵），只保留脸的形状；
//   · 备多套正向表情轮换（笑脸 + 猫/狗简约头像），全部共用同一个圆：
//     同一 viewBox、同一中心、同一半径、同一基线，轮换时不会跳大小或错位；
//   · 切换走 AnimatedSwitcher 淡入淡出，不闪。
//
// 律动条：规格 13.2 明确为**装饰性律动**——不申请录音权限、不采集播放音频，
// 只按播放状态驱动正弦相位，视觉上随节奏起伏；关动效时退化为静态条。

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 表情变体（全部正向积极：笑脸 + 猫/狗简约头像，共 8 套）。
///
/// 所有变体都只画在同一个圆脸内，没有向外伸出的耳朵或其他轮廓，
/// 因此轮换时视觉大小、位置与基线完全一致。
enum FaceVariant {
  /// 微笑（圆眼 + 弧线笑）。
  smile,

  /// 大笑（弯眼 ^^ + 张开的笑嘴）。
  laugh,

  /// 俏皮眨眼（一只圆眼 + 一只直线眼 + 微笑）。
  wink,

  /// 满足眯眼（弯眼 + 抿一点的微笑，"舒服~"）。
  content,

  /// 星星眼（双眼五角星 + 开口笑）。
  starEyes,

  /// 吐舌（圆眼 + 笑弧 + 小舌头）。
  tongue,

  /// 猫脸简约头像（无凸出耳朵：靠胡须 + 三角鼻 + ω 嘴辨认）。
  cat,

  /// 狗脸简约头像（无凸出耳朵：靠圆鼻头 + 微笑辨认）。
  dog,
}

/// 手绘表情（HandDrawnFace）。
///
/// [variant] 选择表情变体；[size] 为正方形边长，圆脸半径按边长统一计算。
class HandDrawnFace extends StatelessWidget {
  const HandDrawnFace({
    super.key,
    this.size = 72,
    this.color,
    this.blinking = false,
    this.variant = FaceVariant.smile,
  });

  final double size;
  final Color? color;
  final bool blinking;
  final FaceVariant variant;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _FacePainter(
          color: c,
          blinking: blinking,
          variant: variant,
        ),
      ),
    );
  }
}

/// 缓慢旋转 + 轮换的表情轮（RotatingFaceWheel）。
///
/// 2026-12-15 定稿：
///   · 8 套表情随机轮换，**同一个表情绝不连着出现两次**；
///   · 时间轮换：每 25–70 秒随机换一次（每次重新抽间隔），播放中跟着旋转 tick
///     惰性检查，暂停/后台回来时在 build 里补一次检查；
///   · 手动轮换：点一下表情立刻换下一个（同时保留原来的提示气泡），
///     这样"轮换确实在换"不依赖等一分钟才能看到；
///   · 切换用 AnimatedSwitcher 淡入淡出（380ms），不闪；
///   · 旋转仍是"如专辑"的 48 秒一圈慢转，暂停即停（不空转耗电）。
///
/// 实现注意：时间轮换不走 `Timer`（widget 测试的 fake time 会留下 pending timer，
/// 且 pumpAndSettle 推进 fake 时间会把它打火造成永不停歇）——
/// 改为**惰性检查**：旋转 tick 与每次 build 时比较真实时钟，到点才换表情。
class RotatingFaceWheel extends StatefulWidget {
  const RotatingFaceWheel({
    super.key,
    this.size = 52,
    this.color,
    this.active = true,
    this.onTap,
  });

  final double size;
  final Color? color;

  /// 是否在转（跟播放状态：播放时如专辑缓慢转动，暂停时停在原位）。
  final bool active;

  /// 点表情时的额外回调（首页用来弹提示气泡）。
  final VoidCallback? onTap;

  @override
  State<RotatingFaceWheel> createState() => _RotatingFaceWheelState();
}

class _RotatingFaceWheelState extends State<RotatingFaceWheel>
    with SingleTickerProviderStateMixin {
  /// 匀速慢转：48 秒一圈，速度参考黑胶专辑的观感。
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 48),
  )..addListener(_maybeSwap);

  final math.Random _random = math.Random();

  /// 轮换池：8 套正向表情（6 个笑脸 + 猫 + 狗）。
  static const List<FaceVariant> _pool = <FaceVariant>[
    FaceVariant.smile,
    FaceVariant.laugh,
    FaceVariant.wink,
    FaceVariant.content,
    FaceVariant.starEyes,
    FaceVariant.tongue,
    FaceVariant.cat,
    FaceVariant.dog,
  ];

  /// 当前展示的表情（初始随机，不总是微笑）。
  late FaceVariant _variant = _pickDifferent(null);

  /// 下一次轮换的真实时刻（随机 25–70 秒后）。
  late DateTime _swapAt = _nextSwapAt();

  DateTime _nextSwapAt() =>
      DateTime.now().add(Duration(seconds: 25 + _random.nextInt(46)));

  /// 抽一个**与 [current] 不同**的变体（保证不连着重样）。
  FaceVariant _pickDifferent(FaceVariant? current) {
    FaceVariant next = _pool[_random.nextInt(_pool.length)];
    var guard = 0;
    while (current != null && next == current && guard < 12) {
      next = _pool[_random.nextInt(_pool.length)];
      guard++;
    }
    return next;
  }

  void _swapToNext() {
    _swapAt = _nextSwapAt();
    final next = _pickDifferent(_variant);
    if (mounted && next != _variant) setState(() => _variant = next);
  }

  /// 惰性轮换检查：到点就换一个不同的表情，再抽下个间隔。
  void _maybeSwap() {
    if (DateTime.now().isBefore(_swapAt)) return;
    _swapToNext();
  }

  @override
  void initState() {
    super.initState();
    if (widget.active) _spin.repeat();
  }

  @override
  void didUpdateWidget(covariant RotatingFaceWheel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_spin.isAnimating) {
      _spin.repeat();
    } else if (!widget.active && _spin.isAnimating) {
      _spin.stop();
    }
    // 暂停转了很久再恢复时，build 前也补一次到点检查。
    _maybeSwap();
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 播放暂停期间组件可能因别的原因重建：补一次到点检查，
    // 保证"每 25–70 秒轮换"在没有旋转时也能发生。
    _maybeSwap();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        _swapToNext();
        widget.onTap?.call();
      },
      child: AnimatedBuilder(
        animation: _spin,
        builder: (context, child) {
          final v = _spin.value; // 0..1 循环
          // 眨眼：每圈两次，各占约 0.9 秒里的 0.17 秒（只影响圆眼变体）。
          final blinking =
              (v > 0.31 && v < 0.325) || (v > 0.72 && v < 0.735);
          return Transform.rotate(
            angle: v * math.pi * 2,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 380),
              switchInCurve: Curves.easeOut,
              switchOutCurve: Curves.easeIn,
              child: HandDrawnFace(
                // key 跟着变体走，AnimatedSwitcher 才会做淡入淡出。
                key: ValueKey<FaceVariant>(_variant),
                size: widget.size,
                color: widget.color,
                blinking: blinking,
                variant: _variant,
              ),
            ),
          );
        },
      ),
    );
  }
}

class _FacePainter extends CustomPainter {
  const _FacePainter({
    required this.color,
    required this.blinking,
    this.variant = FaceVariant.smile,
  });

  final Color color;
  final bool blinking;
  final FaceVariant variant;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final center = Offset(w / 2, h / 2);
    final radius = math.min(w, h) / 2 - 2;

    // 脸：浅色填充 + 细描边（线性风格）。
    final fill = Paint()..color = color.withValues(alpha: 0.10);
    final stroke = Paint()
      ..color = color.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.6, radius * 0.055)
      ..strokeCap = StrokeCap.round;

    // 统一的脸圆：所有变体同一中心、同一半径，**没有任何伸出圆外的耳朵**，
    // 所以轮换时视觉大小与基线不会变。
    canvas.drawCircle(center, radius, fill);
    canvas.drawCircle(center, radius, stroke);

    // 猫/狗的识别特征（胡须、鼻子），全部画在脸圆内。
    _drawAnimalMarks(canvas, center, radius, stroke);

    // 眼睛（按变体分型）。
    _drawEyes(canvas, center, radius);

    // 嘴（按变体分型）。
    _drawMouth(canvas, center, radius, fill, stroke);

    // 腮红：两团低透明度圆点（wink 加重，手绘感）。
    final blushAlpha = variant == FaceVariant.wink ? 0.26 : 0.18;
    final blush = Paint()..color = color.withValues(alpha: blushAlpha);
    for (final sign in [-1.0, 1.0]) {
      canvas.drawCircle(
        Offset(center.dx + sign * radius * 0.55, center.dy + radius * 0.18),
        radius * 0.13,
        blush,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // 猫 / 狗的识别特征（都在脸圆内部，不画耳朵）
  // ---------------------------------------------------------------------------

  void _drawAnimalMarks(
      Canvas canvas, Offset center, double radius, Paint stroke) {
    switch (variant) {
      case FaceVariant.cat:
        // 胡须：每侧两根短线，端点全部落在脸圆内。
        final whisker = Paint()
          ..color = color.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.1, radius * 0.035)
          ..strokeCap = StrokeCap.round;
        for (final sign in [-1.0, 1.0]) {
          canvas.drawLine(
            Offset(center.dx + sign * radius * 0.36, center.dy + radius * 0.16),
            Offset(center.dx + sign * radius * 0.74, center.dy + radius * 0.08),
            whisker,
          );
          canvas.drawLine(
            Offset(center.dx + sign * radius * 0.36, center.dy + radius * 0.30),
            Offset(center.dx + sign * radius * 0.72, center.dy + radius * 0.38),
            whisker,
          );
        }
        // 小三角鼻。
        final nose = Path()
          ..moveTo(center.dx - radius * 0.09, center.dy + radius * 0.09)
          ..lineTo(center.dx + radius * 0.09, center.dy + radius * 0.09)
          ..lineTo(center.dx, center.dy + radius * 0.19)
          ..close();
        canvas.drawPath(nose, Paint()..color = color.withValues(alpha: 0.45));
      case FaceVariant.dog:
        // 圆鼻头（狗）。
        final noseCenter = Offset(center.dx, center.dy + radius * 0.13);
        final noseRect = Rect.fromCenter(
            center: noseCenter,
            width: radius * 0.30,
            height: radius * 0.21);
        canvas.drawOval(
            noseRect, Paint()..color = color.withValues(alpha: 0.45));
        canvas.drawOval(noseRect, stroke);
      case FaceVariant.smile:
      case FaceVariant.laugh:
      case FaceVariant.wink:
      case FaceVariant.content:
      case FaceVariant.starEyes:
      case FaceVariant.tongue:
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // 眼睛
  // ---------------------------------------------------------------------------

  /// 眼睛中心位置。
  Offset _eyeAt(Offset center, double radius, double sign) =>
      Offset(center.dx + sign * radius * 0.34, center.dy - radius * 0.18);

  /// 圆弧眼（默认）。
  void _arcEye(Canvas canvas, Offset c, double radius, Paint paint) {
    canvas.drawArc(
      Rect.fromCenter(
          center: Offset(c.dx, c.dy + radius * 0.03),
          width: radius * 0.28,
          height: radius * 0.22),
      math.pi * 1.12,
      math.pi * 0.76,
      false,
      paint,
    );
  }

  /// 直线眼（眨眼/闭眼）。
  void _lineEye(Canvas canvas, Offset c, double radius, Paint paint) {
    canvas.drawLine(
      Offset(c.dx - radius * 0.11, c.dy),
      Offset(c.dx + radius * 0.11, c.dy),
      paint,
    );
  }

  /// 弯弯的开心眼（^ ^，弧口向下）。
  void _happyEye(Canvas canvas, Offset c, double radius, Paint paint) {
    canvas.drawArc(
      Rect.fromCenter(
          center: Offset(c.dx, c.dy + radius * 0.05),
          width: radius * 0.30,
          height: radius * 0.26),
      math.pi * 1.08,
      math.pi * 0.84,
      false,
      paint,
    );
  }

  /// 五角星眼。
  void _starEye(Canvas canvas, Offset c, double radius, Paint paint) {
    final r = radius * 0.13;
    final path = Path();
    for (var i = 0; i < 5; i++) {
      final angle = -math.pi / 2 + i * 4 * math.pi / 5;
      final p = Offset(c.dx + r * math.cos(angle), c.dy + r * math.sin(angle));
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    path.close();
    canvas.drawPath(path, paint);
  }

  void _drawEyes(Canvas canvas, Offset center, double radius) {
    final eyePaint = Paint()
      ..color = color.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.6, radius * 0.06)
      ..strokeCap = StrokeCap.round;
    final left = _eyeAt(center, radius, -1);
    final right = _eyeAt(center, radius, 1);

    switch (variant) {
      case FaceVariant.smile:
      case FaceVariant.tongue:
      case FaceVariant.dog:
        for (final e in [left, right]) {
          if (blinking) {
            _lineEye(canvas, e, radius, eyePaint);
          } else {
            _arcEye(canvas, e, radius, eyePaint);
          }
        }
      case FaceVariant.laugh:
      case FaceVariant.content:
      case FaceVariant.cat:
        // 弯弯的开心眼 ^^。
        _happyEye(canvas, left, radius, eyePaint);
        _happyEye(canvas, right, radius, eyePaint);
      case FaceVariant.wink:
        // 左眼圆弧，右眼常驻直线（俏皮）；眨眼时双眼都直线。
        if (blinking) {
          _lineEye(canvas, left, radius, eyePaint);
        } else {
          _arcEye(canvas, left, radius, eyePaint);
        }
        _lineEye(canvas, right, radius, eyePaint);
      case FaceVariant.starEyes:
        _starEye(canvas, left, radius, eyePaint);
        _starEye(canvas, right, radius, eyePaint);
    }
  }

  // ---------------------------------------------------------------------------
  // 嘴
  // ---------------------------------------------------------------------------

  void _drawMouth(Canvas canvas, Offset center, double radius, Paint fill,
      Paint stroke) {
    switch (variant) {
      case FaceVariant.laugh:
      case FaceVariant.starEyes:
        // 大笑：张开的下半圆嘴。
        final mouthRect = Rect.fromCenter(
          center: Offset(center.dx, center.dy + radius * 0.26),
          width: radius * 0.62,
          height: radius * 0.62,
        );
        final mouthFill = Paint()..color = color.withValues(alpha: 0.32);
        canvas.drawArc(mouthRect, 0, math.pi, false, mouthFill);
        canvas.drawArc(mouthRect, 0, math.pi, false, stroke);
      case FaceVariant.tongue:
        // 微笑弧 + 舌头小椭圆。
        final mouthRect = Rect.fromCenter(
          center: Offset(center.dx, center.dy + radius * 0.28),
          width: radius * 0.66,
          height: radius * 0.34,
        );
        canvas.drawArc(mouthRect, math.pi * 0.15, math.pi * 0.70, false, stroke);
        final tongueRect = Rect.fromCenter(
          center: Offset(center.dx, center.dy + radius * 0.46),
          width: radius * 0.30,
          height: radius * 0.22,
        );
        final tongueFill = Paint()..color = color.withValues(alpha: 0.45);
        canvas.drawOval(tongueRect, tongueFill);
        canvas.drawOval(tongueRect, stroke);
      case FaceVariant.cat:
        // 猫的 ω 形小嘴：两段小弧拼出来（在脸内）。
        final leftRect = Rect.fromCenter(
          center: Offset(center.dx - radius * 0.11, center.dy + radius * 0.26),
          width: radius * 0.26,
          height: radius * 0.22,
        );
        final rightRect = Rect.fromCenter(
          center: Offset(center.dx + radius * 0.11, center.dy + radius * 0.26),
          width: radius * 0.26,
          height: radius * 0.22,
        );
        canvas.drawArc(leftRect, math.pi * 0.05, math.pi * 0.55, false, stroke);
        canvas.drawArc(rightRect, math.pi * 0.40, math.pi * 0.55, false, stroke);
      case FaceVariant.dog:
        // 狗的微笑弧（在小圆鼻下面）。
        final mouthRect = Rect.fromCenter(
          center: Offset(center.dx, center.dy + radius * 0.34),
          width: radius * 0.54,
          height: radius * 0.30,
        );
        canvas.drawArc(mouthRect, math.pi * 0.12, math.pi * 0.76, false, stroke);
      case FaceVariant.smile:
      case FaceVariant.wink:
      case FaceVariant.content:
        // 弧线微笑（content 稍抿一点）。
        final mood = variant == FaceVariant.content ? 0.55 : 0.75;
        final mouthRect = Rect.fromCenter(
          center: Offset(center.dx, center.dy + radius * 0.30),
          width: radius * (0.62 + mood * 0.22),
          height: radius * (0.18 + mood * 0.30),
        );
        canvas.drawArc(
          mouthRect,
          math.pi * 0.18,
          math.pi * 0.64,
          false,
          stroke,
        );
    }
  }

  @override
  bool shouldRepaint(covariant _FacePainter old) =>
      old.color != color ||
      old.blinking != blinking ||
      old.variant != variant;
}

/// 装饰性律动条（RhythmBars）。
///
/// 仅装饰：不采集音频、不做 FFT；[active] 时按正弦相位起伏，否则静态低幅。
class RhythmBars extends StatefulWidget {
  const RhythmBars({
    super.key,
    this.barCount = 18,
    this.height = 22,
    this.active = false,
    this.color,
  });

  final int barCount;
  final double height;
  final bool active;
  final Color? color;

  @override
  State<RhythmBars> createState() => _RhythmBarsState();
}

class _RhythmBarsState extends State<RhythmBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );

  @override
  void initState() {
    super.initState();
    if (widget.active) _controller.repeat();
  }

  @override
  void didUpdateWidget(covariant RhythmBars oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.active && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    return SizedBox(
      height: widget.height,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return CustomPaint(
            painter: _BarsPainter(
              phase: _controller.value * math.pi * 2,
              barCount: widget.barCount,
              color: color,
              active: widget.active,
            ),
          );
        },
      ),
    );
  }
}

class _BarsPainter extends CustomPainter {
  const _BarsPainter({
    required this.phase,
    required this.barCount,
    required this.color,
    required this.active,
  });

  final double phase;
  final int barCount;
  final Color color;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    if (barCount <= 0) return;
    final gap = size.width / (barCount * 2.2);
    final barWidth = math.max(1.6, gap * 1.15);
    final paint = Paint()
      ..color = color.withValues(alpha: active ? 0.55 : 0.24)
      ..strokeCap = StrokeCap.round
      ..strokeWidth = barWidth;
    for (var i = 0; i < barCount; i++) {
      final t = i / barCount;
      // 三组不同频率叠加，避免整齐划一的机械感。
      final wave = active
          ? (math.sin(phase + t * math.pi * 3.4) * 0.5 +
                  math.sin(phase * 0.7 + t * math.pi * 7.1) * 0.3 +
                  0.5) /
              1.3
          : 0.28 + (i % 3) * 0.06;
      final h = size.height * (0.18 + wave * 0.82);
      final x = size.width * (i + 0.5) / barCount;
      canvas.drawLine(
        Offset(x, (size.height - h) / 2),
        Offset(x, (size.height + h) / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BarsPainter old) =>
      old.phase != phase || old.active != active || old.color != color;
}
