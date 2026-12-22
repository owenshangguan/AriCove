// 共用组件：背景漂移光效层（v0.18.12「灵动」重做）。
//
// 用户反馈（2026-12-18）：
//   "中间层的光效每次都是原位刷新，然后又重复一个方向移动"
// 旧实现根因：光点位置用固定种子（20261126 / 77031）生成，
// 漂移是一条固定周期的正弦；每个循环 t 都从 0 重走一遍，
// 于是 起点 / 方向 / 时长 永远一样，看起来就是"卡在原地重播"。
//
// 现在的做法：
//   · 每个循环重新生成一"场"场景：起点、方向、行程、半径、透明度、时长全随机；
//   · 每个光点方向独立 + 摆动相位独立 + 淡入淡出窗口独立，路径不重复；
//   · 循环时长本身也随机（基准 ±25%），避免固定节拍；
//   · 每场都有淡入/淡出包络，换场时不会"跳回原位"。
//
// 风格（v0.18.12）：柔和光斑 / 雾状晕染 / 柔光呼吸 / 星点飘散 /
// 流光扫过 / 光环 / 聚光 / 散景。极光（aurora）因观感不佳移除。
//
// 性能纪律（沿用整改11）：
//   · 整层只有一个 ImageFilter.blur，不随光点数量叠加；
//   · 整层一个 RepaintBoundary，动画只重绘本层；
//   · 非当前屏 / 弹窗打开时停表（Ticker 停掉，零帧开销）；
//   · 每帧只推进一个 ValueNotifier，不 setState 整页。

import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../核心层/工具/应用日志.dart';
import '../数据层/数据模型/外观自定义模型.dart' show AmbientSpotStyle;
import '../状态层/外观状态/外观状态.dart';
import '../状态层/取色状态/取色状态.dart';

/// 漂移光效层（DriftingLightSpots）。
class DriftingLightSpots extends ConsumerStatefulWidget {
  const DriftingLightSpots({
    super.key,
    this.blurSigma = 28,
    this.maxAlpha = 0.16,
    this.paused = false,
  });

  /// 测试钩子：置 true 时不跑 Ticker，pumpAndSettle 可收敛（生产保持 false）。
  static bool debugStaticMode = false;

  /// 每换一场光效打一行日志（默认开：用户反馈时可取证；约半分钟一行）。
  static bool debugLogScenes = true;

  /// 测试/取证用：生成一场随机光效并返回可读描述（不依赖 UI、不绘制）。
  ///
  /// 传 [seed] 时结果可复现，不传则每次都不一样（用于证明"每次随机"）。
  static String describeScene(AmbientSpotStyle style, {int? seed}) {
    final rnd = seed == null ? math.Random() : math.Random(seed);
    return _LightScene.random(style, rnd).describe();
  }

  /// 雾化模糊强度。
  final double blurSigma;

  /// 光效最大不透明度（保持低饱和、不刺眼）。
  final double maxAlpha;

  /// 暂停动画（非当前屏 / 弹窗打开 / 切屏手势期间置 true）。
  final bool paused;

  @override
  ConsumerState<DriftingLightSpots> createState() =>
      _DriftingLightSpotsState();
}

class _DriftingLightSpotsState extends ConsumerState<DriftingLightSpots>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);

  /// 本场进度（0→1），只推进这一个值，不 setState 整页。
  final ValueNotifier<double> _progress = ValueNotifier<double>(0.40);

  final math.Random _rnd = math.Random();

  _LightScene? _scene;
  int _basePeriodSeconds = 36;
  Duration _cycleStart = Duration.zero;
  Duration _cycleLength = const Duration(seconds: 36);
  int _sceneIndex = 0;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    // "刷新时间"（一轮基准时长）由外观设置控制；实际每场再叠加 ±25% 随机。
    ref.listenManual<int>(
      appearanceStateProvider
          .select((s) => s.settings.ambientSpotPeriodSeconds),
      (previous, next) {
        if (previous == next) return;
        _basePeriodSeconds = next.clamp(8, 180);
      },
    );
  }

  void _onTick(Duration elapsed) {
    if (_cycleStart == Duration.zero) {
      _cycleStart = elapsed;
      return;
    }
    final into = elapsed - _cycleStart;
    if (into >= _cycleLength) {
      _cycleStart = elapsed;
      _nextScene();
      return;
    }
    final total = _cycleLength.inMicroseconds;
    _progress.value = total <= 0
        ? 0.0
        : (into.inMicroseconds / total).clamp(0.0, 1.0).toDouble();
  }

  /// 换下一场：新随机参数 + 新随机时长（这就是"不重复"的来源）。
  void _nextScene() {
    final style = _scene?.style ?? AmbientSpotStyle.softBlobs;
    _scene = _LightScene.random(style, _rnd);
    _sceneIndex++;
    final base = _basePeriodSeconds <= 0 ? 36 : _basePeriodSeconds;
    final factor = 0.75 + _rnd.nextDouble() * 0.5;
    _cycleLength = Duration(milliseconds: (base * factor * 1000).round());
    _progress.value = 0.0;
    if (DriftingLightSpots.debugLogScenes) {
      AppLog.i('light', '光效新场景 #$_sceneIndex',
          detail: '${_scene!.describe()} 时长=${(base * factor).toStringAsFixed(1)}s');
    }
  }

  /// 风格变了（用户在外观页切换）：立刻换一场，不用等旧场走完。
  void _ensureScene(AmbientSpotStyle style) {
    if (_scene?.style == style) return;
    _scene = _LightScene.random(style, _rnd);
    _sceneIndex++;
    _cycleStart = Duration.zero;
    if (DriftingLightSpots.debugLogScenes) {
      AppLog.i('light', '光效切换风格 #$_sceneIndex',
          detail: 'style=${style.name} ${_scene!.describe()}');
    }
  }

  /// 决定动画是否应运行：无障碍"减少动画"、非当前屏、弹窗打开时都不跑。
  void _syncRunning({bool? disableAnimations}) {
    final shouldRun = !widget.paused &&
        !DriftingLightSpots.debugStaticMode &&
        (disableAnimations ??
            MediaQuery.maybeDisableAnimationsOf(context) != true);
    if (shouldRun == _running) return;
    _running = shouldRun;
    if (shouldRun) {
      if (!_ticker.isActive) _ticker.start();
    } else {
      _ticker.stop();
      _cycleStart = Duration.zero;
    }
  }

  @override
  void didUpdateWidget(DriftingLightSpots oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncRunning();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncRunning();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = ref.watch(accentColorProvider).valueOrNull;
    final scheme = Theme.of(context).colorScheme;
    final tint = accent ?? scheme.primary;
    final appearance = ref.watch(appearanceStateProvider);
    final style = appearance.settings.ambientSpotStyle;
    _ensureScene(style);
    _syncRunning();
    // 中间层越不透明，光效越淡（否则"厚雾 + 强光"会糊成一团脏色）。
    final opacityFactor = (1.15 - appearance.settings.ambientOpacity * 0.6)
        .clamp(0.35, 1.0)
        .toDouble();
    // 用户可调的"强弱"：以默认档 0.20 为基准，按倍率作用到基准不透明度，
    // 这样调滑杆能明显变浓/变淡，而默认观感与旧版一致。
    final strengthRatio =
        (appearance.settings.ambientSpotStrength / 0.20).clamp(0.3, 2.0);
    final effectiveAlpha = widget.maxAlpha * strengthRatio.toDouble();
    final scale =
        appearance.settings.ambientSpotScale.clamp(0.5, 1.8).toDouble();

    return RepaintBoundary(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _progress,
          builder: (context, _) {
            final scene = _scene;
            if (scene == null) return const SizedBox.shrink();
            return ClipRect(
              child: ImageFiltered(
                // 唯一一次真实模糊：把整层图形雾化成光晕。
                imageFilter: ImageFilter.blur(
                  sigmaX: widget.blurSigma,
                  sigmaY: widget.blurSigma,
                ),
                child: CustomPaint(
                  painter: _SpotsPainter(
                    scene: scene,
                    progress: _progress.value,
                    tint: tint,
                    dark: dark,
                    maxAlpha: effectiveAlpha * opacityFactor,
                    scale: scale,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 单个光点的一场随机参数（一场结束即丢弃，下一场重新抽）。
class _Spot {
  const _Spot({
    required this.start,
    required this.angle,
    required this.travel,
    required this.radius,
    required this.alpha,
    required this.wobble,
    required this.waves,
    required this.phase,
    required this.pulse,
    required this.pulseWaves,
    required this.inAt,
    required this.outAt,
    required this.rot,
    required this.spin,
    required this.tone,
    required this.grow,
  });

  /// 起点（归一化 0..1，相对屏幕宽高）。
  final Offset start;

  /// 移动方向（弧度，随机）。
  final double angle;

  /// 一个循环内的行程（归一化，相对最短边）。
  final double travel;

  /// 半径（归一化，相对最短边）。
  final double radius;

  /// 本光点的相对不透明度。
  final double alpha;

  /// 垂直方向摆动幅度（让路径是弧线，不是直线）。
  final double wobble;

  /// 摆动频率。
  final double waves;

  /// 摆动相位（每个点不同，避免整体同步）。
  final double phase;

  /// 半径呼吸幅度（0 = 不呼吸）。
  final double pulse;

  /// 半径呼吸频率。
  final double pulseWaves;

  /// 淡入开始比例（0..1）。
  final double inAt;

  /// 淡出结束比例（0..1）。
  final double outAt;

  /// 椭圆初始旋转（雾状晕染用）。
  final double rot;

  /// 旋转速度。
  final double spin;

  /// 0 = 主色，1 = 白色（用来做层次）。
  final double tone;

  /// 半径随进度扩张幅度（光环用）。
  final double grow;
}

/// 一场光效（一个循环）：所有随机参数都在这里生成。
class _LightScene {
  _LightScene({
    required this.style,
    required this.spots,
    required this.seed,
    required this.label,
    this.sweepAngle = 0,
    this.sweepWidth = 0.35,
  });

  final AmbientSpotStyle style;
  final List<_Spot> spots;
  final int seed;
  final String label;

  /// 流光扫过的角度（弧度）。
  final double sweepAngle;

  /// 流光带宽度（相对最短边）。
  final double sweepWidth;

  String describe() => 'seed=$seed ${style.name} $label';

  static String _deg(double rad) => (rad * 180 / math.pi).round().toString();

  /// 生成一场随机光效。[rnd] 决定随机性来源（测试可传固定种子的 Random）。
  static _LightScene random(AmbientSpotStyle style, math.Random rnd) {
    final seed = rnd.nextInt(1 << 30);
    final r = math.Random(seed);
    double next(double a, double b) => a + r.nextDouble() * (b - a);
    double anyAngle() => r.nextDouble() * math.pi * 2;
    Offset start([double pad = 0.12]) =>
        Offset(next(pad, 1 - pad), next(pad, 1 - pad));

    _Spot make({
      required Offset at,
      required double radius,
      required double alpha,
      double travel = 0.0,
      double wobble = 0.02,
      double waves = 1.0,
      double? ang,
      double pulse = 0.0,
      double pulseWaves = 1.0,
      double inAt = 0.0,
      double outAt = 1.0,
      double rot = 0.0,
      double spin = 0.0,
      double tone = 0.3,
      double grow = 0.0,
    }) =>
        _Spot(
          start: at,
          angle: ang ?? anyAngle(),
          travel: travel,
          radius: radius,
          alpha: alpha,
          wobble: wobble,
          waves: waves,
          phase: r.nextDouble() * math.pi * 2,
          pulse: pulse,
          pulseWaves: pulseWaves,
          inAt: inAt,
          outAt: outAt,
          rot: rot,
          spin: spin,
          tone: tone,
          grow: grow,
        );

    switch (style) {
      case AmbientSpotStyle.softBlobs:
        final n = 3 + r.nextInt(2);
        final spots = <_Spot>[
          for (var i = 0; i < n; i++)
            make(
              at: start(),
              radius: next(0.20, 0.38),
              alpha: next(0.45, 0.9),
              travel: next(0.16, 0.42),
              wobble: next(0.02, 0.07),
              waves: next(0.7, 1.7),
              pulse: next(0.0, 0.12),
              pulseWaves: next(0.8, 1.6),
              inAt: next(0.0, 0.18),
              outAt: next(0.82, 1.0),
              tone: next(0.05, 0.40),
            ),
        ];
        final f = spots.first;
        return _LightScene(
          style: style,
          spots: spots,
          seed: seed,
          label: '共${spots.length}团 '
              '起点=(${f.start.dx.toStringAsFixed(2)},${f.start.dy.toStringAsFixed(2)}) '
              '方向=${_deg(f.angle)}° 行程=${f.travel.toStringAsFixed(2)} '
              '半径=${f.radius.toStringAsFixed(2)}',
        );

      case AmbientSpotStyle.mist:
        final n = 5 + r.nextInt(2);
        final spots = <_Spot>[
          for (var i = 0; i < n; i++)
            make(
              at: start(0.05),
              radius: next(0.26, 0.50),
              alpha: next(0.22, 0.48),
              travel: next(0.10, 0.26),
              wobble: next(0.02, 0.05),
              waves: next(0.5, 1.2),
              inAt: next(0.0, 0.12),
              outAt: next(0.88, 1.0),
              rot: anyAngle(),
              spin: next(-0.5, 0.5),
              tone: next(0.0, 0.25),
            ),
        ];
        final f = spots.first;
        return _LightScene(
          style: style,
          spots: spots,
          seed: seed,
          label: '共${spots.length}团雾 '
              '起点=(${f.start.dx.toStringAsFixed(2)},${f.start.dy.toStringAsFixed(2)}) '
              '方向=${_deg(f.angle)}° 旋转=${_deg(f.rot)}° '
              '半径=${f.radius.toStringAsFixed(2)}',
        );

      case AmbientSpotStyle.breathe:
        final n = 2 + r.nextInt(2);
        final spots = <_Spot>[
          for (var i = 0; i < n; i++)
            make(
              at: start(0.18),
              radius: next(0.24, 0.40),
              alpha: next(0.45, 0.85),
              travel: next(0.02, 0.09),
              wobble: next(0.01, 0.03),
              waves: next(0.4, 0.9),
              pulse: next(0.15, 0.32),
              pulseWaves: next(0.7, 1.3),
              inAt: next(0.10, 0.22),
              outAt: next(0.78, 0.92),
              tone: next(0.10, 0.45),
            ),
        ];
        final f = spots.first;
        return _LightScene(
          style: style,
          spots: spots,
          seed: seed,
          label: '共${spots.length}团柔光 '
              '起点=(${f.start.dx.toStringAsFixed(2)},${f.start.dy.toStringAsFixed(2)}) '
              '方向=${_deg(f.angle)}° 呼吸=${f.pulseWaves.toStringAsFixed(2)}Hz '
              '半径=${f.radius.toStringAsFixed(2)}',
        );

      case AmbientSpotStyle.stardust:
        final n = 26 + r.nextInt(14);
        final spots = <_Spot>[
          for (var i = 0; i < n; i++)
            make(
              at: start(0.02),
              radius: next(0.004, 0.013),
              alpha: next(0.30, 0.95),
              travel: next(0.18, 0.46),
              wobble: next(0.01, 0.04),
              waves: next(0.6, 1.9),
              inAt: next(0.0, 0.55),
              outAt: next(0.55, 1.0),
              tone: next(0.15, 0.85),
            ),
        ];
        final f = spots.first;
        return _LightScene(
          style: style,
          spots: spots,
          seed: seed,
          label: '共${spots.length}颗 '
              '起点=(${f.start.dx.toStringAsFixed(2)},${f.start.dy.toStringAsFixed(2)}) '
              '方向=${_deg(f.angle)}° 行程=${f.travel.toStringAsFixed(2)}',
        );

      case AmbientSpotStyle.sweep:
        final angle = (r.nextBool() ? 1 : -1) * next(0.35, 0.95);
        final width = next(0.24, 0.44);
        final s = make(
          at: start(0.3),
          radius: 0.5,
          alpha: next(0.55, 0.95),
          tone: next(0.15, 0.55),
        );
        return _LightScene(
          style: style,
          spots: <_Spot>[s],
          seed: seed,
          label: '流光角度=${_deg(angle)}° '
              '宽度=${width.toStringAsFixed(2)} '
              '亮度=${s.alpha.toStringAsFixed(2)}',
          sweepAngle: angle,
          sweepWidth: width,
        );

      case AmbientSpotStyle.halo:
        final n = 2 + r.nextInt(2);
        final spots = <_Spot>[
          for (var i = 0; i < n; i++)
            make(
              at: start(0.2),
              radius: next(0.06, 0.16),
              alpha: next(0.35, 0.85),
              travel: next(0.0, 0.05),
              wobble: next(0.0, 0.02),
              waves: next(0.4, 1.0),
              inAt: next(0.0, 0.12),
              outAt: next(0.85, 1.0),
              grow: next(0.35, 0.6),
              tone: next(0.0, 0.35),
            ),
        ];
        final f = spots.first;
        return _LightScene(
          style: style,
          spots: spots,
          seed: seed,
          label: '共${spots.length}组环 '
              '圆心=(${f.start.dx.toStringAsFixed(2)},${f.start.dy.toStringAsFixed(2)}) '
              '扩张=${f.grow.toStringAsFixed(2)} 半径=${f.radius.toStringAsFixed(2)}',
        );

      case AmbientSpotStyle.spotlight:
        final s = make(
          at: Offset(next(0.15, 0.45), next(0.10, 0.40)),
          radius: next(0.50, 0.72),
          alpha: next(0.55, 0.95),
          travel: next(0.03, 0.08),
          wobble: next(0.01, 0.03),
          waves: next(0.3, 0.8),
          inAt: 0.0,
          outAt: 1.0,
          tone: next(0.10, 0.35),
        );
        return _LightScene(
          style: style,
          spots: <_Spot>[s],
          seed: seed,
          label: '光源=(${s.start.dx.toStringAsFixed(2)},${s.start.dy.toStringAsFixed(2)}) '
              '方向=${_deg(s.angle)}° 半径=${s.radius.toStringAsFixed(2)}',
        );

      case AmbientSpotStyle.bokeh:
        final n = 18 + r.nextInt(8);
        final spots = <_Spot>[
          for (var i = 0; i < n; i++)
            make(
              at: start(0.03),
              radius: next(0.008, 0.045),
              alpha: next(0.25, 0.85),
              travel: next(0.05, 0.20),
              wobble: next(0.01, 0.05),
              waves: next(0.5, 1.5),
              inAt: next(0.0, 0.35),
              outAt: next(0.65, 1.0),
              tone: next(0.0, 0.6),
            ),
        ];
        final f = spots.first;
        return _LightScene(
          style: style,
          spots: spots,
          seed: seed,
          label: '共${spots.length}点 '
              '起点=(${f.start.dx.toStringAsFixed(2)},${f.start.dy.toStringAsFixed(2)}) '
              '方向=${_deg(f.angle)}° 半径=${f.radius.toStringAsFixed(3)}',
        );
    }
  }
}

/// 光效画笔：每场按随机参数画（全部低透明度 + 该层统一的一次模糊）。
class _SpotsPainter extends CustomPainter {
  _SpotsPainter({
    required this.scene,
    required this.progress,
    required this.tint,
    required this.dark,
    required this.maxAlpha,
    this.scale = 1.0,
  });

  final _LightScene scene;
  final double progress;
  final Color tint;
  final bool dark;
  final double maxAlpha;

  /// 覆盖范围倍率：整体围绕屏幕中心放大/缩小（超出部分被 ClipRect 裁掉）。
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final p = progress.clamp(0.0, 1.0).toDouble();
    final alphaBase = maxAlpha * (dark ? 0.95 : 0.8);
    if (scale != 1.0) {
      canvas.save();
      canvas.translate(size.width / 2, size.height / 2);
      canvas.scale(scale);
      canvas.translate(-size.width / 2, -size.height / 2);
    }
    if (scene.style == AmbientSpotStyle.sweep) {
      _paintSweep(canvas, size, p, alphaBase);
    } else {
      for (final spot in scene.spots) {
        _paintSpot(canvas, size, p, alphaBase, spot);
      }
    }
    if (scale != 1.0) canvas.restore();
  }

  /// 淡入淡出包络：两端为 0，换场时不会"跳回原位"。
  double _envelope(double p, double inAt, double outAt) {
    final rise = inAt <= 0 ? 1.0 : (p / inAt).clamp(0.0, 1.0).toDouble();
    final fall =
        outAt >= 1 ? 1.0 : ((1 - p) / (1 - outAt)).clamp(0.0, 1.0).toDouble();
    return math.sin(math.pi * 0.5 * math.min(rise, fall));
  }

  /// 位置：起点 + 随机方向直行 + 垂直方向正弦摆动（路径是弧线）。
  Offset _position(Size size, double p, _Spot s) {
    final e = Curves.easeInOutSine.transform(p.clamp(0.0, 1.0));
    final base = Offset(s.start.dx * size.width, s.start.dy * size.height);
    final dir = Offset(math.cos(s.angle), math.sin(s.angle));
    final perp = Offset(-dir.dy, dir.dx);
    final move = size.shortestSide * s.travel * e;
    final wob = math.sin(p * 2 * math.pi * s.waves + s.phase) *
        size.shortestSide *
        s.wobble;
    return base + dir * move + perp * wob;
  }

  void _paintSpot(
      Canvas canvas, Size size, double p, double alphaBase, _Spot s) {
    final alpha =
        (alphaBase * s.alpha * _envelope(p, s.inAt, s.outAt)).clamp(0.0, 1.0);
    if (alpha <= 0.002) return;
    final center = _position(size, p, s);
    final minSide = size.shortestSide;
    var radius = minSide * s.radius;
    if (s.pulse > 0) {
      radius *= 1 +
          s.pulse * math.sin(p * 2 * math.pi * s.pulseWaves + s.phase);
    }
    if (s.grow > 0) radius *= 1 + s.grow * p;
    if (radius <= 0.2) return;
    final color = Color.lerp(tint, Colors.white, s.tone)!.withValues(alpha: alpha);

    switch (scene.style) {
      case AmbientSpotStyle.halo:
        canvas.drawCircle(
          center,
          radius,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = (minSide * 0.012).clamp(1.0, 6.0)
            ..color = color,
        );
        break;
      case AmbientSpotStyle.spotlight:
        canvas.drawCircle(
          center,
          radius,
          Paint()
            ..shader = RadialGradient(
              colors: <Color>[
                color,
                Color.lerp(tint, Colors.white, s.tone * 0.5)!
                    .withValues(alpha: alpha * 0.45),
                Colors.transparent,
              ],
              stops: const <double>[0.0, 0.55, 1.0],
            ).createShader(
              Rect.fromCircle(center: center, radius: radius),
            ),
        );
        break;
      case AmbientSpotStyle.mist:
        canvas.save();
        canvas.translate(center.dx, center.dy);
        canvas.rotate(s.rot + s.spin * p);
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset.zero,
            width: radius * 2.6,
            height: radius * 1.5,
          ),
          Paint()..color = color,
        );
        canvas.restore();
        break;
      case AmbientSpotStyle.breathe:
        canvas.drawCircle(
          center,
          radius,
          Paint()
            ..shader = RadialGradient(
              colors: <Color>[
                color,
                color.withValues(alpha: alpha * 0.35),
                Colors.transparent,
              ],
              stops: const <double>[0.0, 0.6, 1.0],
            ).createShader(Rect.fromCircle(center: center, radius: radius)),
        );
        break;
      default:
        canvas.drawCircle(center, radius, Paint()..color = color);
        break;
    }
  }

  /// 流光扫过：一条随机角度的高光带从一侧扫到另一侧。
  void _paintSweep(Canvas canvas, Size size, double p, double alphaBase) {
    final spot = scene.spots.isEmpty ? null : scene.spots.first;
    final env = math.sin(math.pi * p).clamp(0.0, 1.0).toDouble();
    final alpha = alphaBase * (spot?.alpha ?? 0.8) * env;
    if (alpha <= 0.002) return;
    final len = size.longestSide * 1.9;
    final width = size.shortestSide * scene.sweepWidth;
    final travel = (p - 0.5) * len * 1.15;
    final color =
        Color.lerp(tint, Colors.white, spot?.tone ?? 0.3)!.withValues(alpha: alpha);
    final clear = color.withValues(alpha: 0.0);

    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(scene.sweepAngle);
    final band = Rect.fromCenter(
      center: Offset(travel, 0),
      width: width,
      height: len,
    );
    canvas.drawRect(
      band,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: <Color>[clear, color, clear],
          stops: const <double>[0.0, 0.5, 1.0],
        ).createShader(band),
    );
    final thin = Rect.fromCenter(
      center: Offset(travel, 0),
      width: width * 0.26,
      height: len,
    );
    canvas.drawRect(
      thin,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: <Color>[
            clear,
            color.withValues(alpha: (alpha * 0.9).clamp(0.0, 1.0)),
            clear,
          ],
        ).createShader(thin),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SpotsPainter old) =>
      old.scene != scene ||
      old.progress != progress ||
      old.tint != tint ||
      old.dark != dark ||
      old.maxAlpha != maxAlpha ||
      old.scale != scale;
}
