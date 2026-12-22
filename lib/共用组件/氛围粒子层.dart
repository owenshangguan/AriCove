// 共用组件：封面氛围粒子层（v1.0.5 第五轮重做）。
//
// 第五轮改了两件事（大王真机反馈）：
//   ① “ 只在首页动，换到其他页面就不动了 ”。
//      真因：本层原来挂在首页四层结构的 Stack 里，`paused` 条件带着
//      `ui.pageIndex != centerPage` —— 只要不在中屏，Ticker 就被真的 stop()。
//      曲库 / 浏览 / 设置三屏自己**没有** Scaffold 背景（透明），所以不是被盖住，
//      纯粹是被停掉了。播放页 / 歌词页是独立路由、有自己的不透明渐变，
//      挂在首页 Stack 里怎么改都不可能看到。
//      修：整层提到应用根（MaterialApp.builder 的 Stack，路由之上），
//      全应用只有一份、一个 Ticker；切页 / 进播放页都不重建、不重置。
//   ② 形态按大王要求改：删掉线条和代码块，光点加大，新增“巨型粒子”。
//
// 纪律（前几轮踩过的坑，别改）：
//   · 颜色一律从 palette token（secondary / glow / surfaceTop）取，禁止各自取色；
//   · 点击用 GestureBinding.pointerRouter 全局旁听，**不插 Listener 到 Stack**
//     —— 全屏 Listener 会把上层卡片的点击吃掉；
//   · 每帧只推进一个 ValueNotifier，不 setState 整页；
//   · 关掉开关时既不画也不跑 Ticker（省电），见 _syncRunning。
//   · 1.0.6：粒子位置改成**物理步进**（_simulate），粒子之间真的会碰撞、
//     撞到屏幕四边会反弹。画笔只读 p.pos，解析式只剩巨型和流星在用。

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../数据层/数据模型/外观自定义模型.dart';
import '../状态层/外观状态/外观状态.dart';
import '../状态层/取色状态/封面氛围取色状态.dart';
import '毛玻璃控制.dart';

/// 粒子参数（实测定档见汇报；改这里就能调整观感）。
class AtmosphereParticleSpec {
  const AtmosphereParticleSpec._();

  /// 常驻粒子总数上限（光点 + 尘埃 + 流星 + 巨型）——性能红线。
  static const int maxParticles = 120;

  // 常驻形态基准数量（再乘密度档位 × 玻璃降档系数）。
  static const int dotCount = 40;
  static const int dustCount = 20;
  static const int meteorCount = 3;
  static const int giantCount = 2;

  /// 点击迸发的粒子数（瞬时，不计入常驻上限）。
  static const int burstCount = 14;

  // 尺寸（逻辑像素，固定值，不随窗口缩放）。
  // 第五轮：光点整体放大一圈（1.2–2.6 → 2.2–4.4），数量 64 → 40，
  // 观感“大而少”，比“小而密”更轻盈。
  static const double dotRadiusMin = 2.2;
  static const double dotRadiusMax = 4.4;

  // 尘埃团：上浮的软团，半径比光点大一个量级，alpha 更低。
  static const double dustRadiusMin = 3.4;
  static const double dustRadiusMax = 8.5;
  static const double dustAlphaMin = 0.07;
  static const double dustAlphaMax = 0.15;
  static const double dustRiseMin = 0.004;
  static const double dustRiseMax = 0.013;

  // 巨型粒子：半径是普通光点的 3–6 倍，慢速漂移，低透明度，
  // 一轮里只有 duty 那段时间可见，进出各留几秒淡入淡出（绝不闪）。
  static const double giantRadiusMin = 14;
  static const double giantRadiusMax = 26;
  static const double giantAlphaMin = 0.05;
  static const double giantAlphaMax = 0.10;
  static const double giantSpeedMin = 0.0035;
  static const double giantSpeedMax = 0.0080;
  static const double giantCycleMin = 30; // 整轮周期（秒）
  static const double giantCycleMax = 66;
  static const double giantDutyMin = 0.30; // 可见占整轮的比例
  static const double giantDutyMax = 0.42;
  static const double giantFadeIn = 4.2; // 秒
  static const double giantFadeOut = 5.0; // 秒

  // 速度：每秒走完“最短边的百分之几”，0.012 ≈ 83s 穿屏（慢速漂移）。
  static const double speedMin = 0.012;
  static const double speedMax = 0.032;

  // 不透明度：克制，不喧宾夺主。
  static const double alphaMin = 0.16;
  static const double alphaMax = 0.38;

  // 流星：短拖尾、高速斜向。一个 period 里只有 flyFrac 那段时间在飞。
  static const double meteorAlphaMin = 0.34;
  static const double meteorAlphaMax = 0.56;
  static const double meteorTailMin = 0.10; // 归一化尾长（相对短边）
  static const double meteorTailMax = 0.20;
  static const double meteorFlyDist = 1.55; // 归一化飞行距离
  static const double meteorFlyFrac = 0.24; // 周期里真正飞的占比
  static const double meteorPeriodMin = 3.4; // 出现间隔（秒）
  static const double meteorPeriodMax = 7.6;
  static const double meteorAngleMin = 0.30; // 弧度，约 17 度
  static const double meteorAngleMax = 0.52; // 约 30 度
  static const double meteorStrokeWidth = 1.2;

  // 点击聚拢爆发：几百毫秒结束。
  static const double burstDuration = 0.62; // 秒
  static const double burstRadius = 0.30; // 归一化最大半径
  static const double burstDotRadius = 2.0;

  /// 垂直摆动幅度（归一化，制造弧线路径，避免全员走直线）。
  static const double wobbleAmp = 0.010;

  /// 边缘淡出带宽（归一化）：wrap 回绕时靠它偷偷渐入，不会“啪”地跳出来。
  static const double edgeFade = 0.10;

  /// 固定 seed：同一次运行内粒子分布稳定，不会因重建而重排。
  static const int seed = 20261219;

  // ── 物理（1.0.6 新增：粒子之间真碰撞、撞墙反弹）────────────────────────
  /// 粒子间碰撞的恢复系数（1 = 完全弹性，0.92 = 保留一点能量损失，
  /// 观感上撞完不会「黏在一起」，也不会越弹越快）。
  static const double collisionRestitution = 0.92;

  /// 单帧最大步进（秒）：掉帧 / 切后台回来时不让粒子瞬移。
  static const double maxStep = 0.05;

  /// 摆动转向速率（弧度/秒）：粒子路径是缓慢弧线，不是直线。
  static const double wobbleTurn = 0.55;

  /// 撞墙的软边界（归一化）：正好落在 edgeFade 的中点，
  /// 粒子弹回来时 alpha 还有一半，不会被画到完全透明的边上去。
  static double get wallSoft => edgeFade * 0.5;

  /// 密度档位（设置页里选）。
  static double densityScale(ParticleDensity density) {
    switch (density) {
      case ParticleDensity.light:
        // 1.0.6：轻盈档真机反馈「还是偏多」，基准 60 个 × 0.30 ≈ 18 个，
        // 只留大光点、不放尘埃团，观感是「安静的一层」。
        return 0.30;
      case ParticleDensity.standard:
        return 1.0;
      case ParticleDensity.rich:
        return 1.45;
    }
  }

  /// 玻璃降档系数：掉帧时跟着减量（但永远不归零，否则用户以为动画坏了）。
  static double countScale(GlassDepth depth) {
    switch (depth) {
      case GlassDepth.blur:
        return 1.0;
      case GlassDepth.translucent:
        return 0.78;
      case GlassDepth.solid:
        return 0.5;
    }
  }
}

/// 封面氛围粒子层。
///
/// 用法：挂在**应用根**（MaterialApp.builder 的 Stack），路由之上、
/// 悬浮歌词 / 响铃浮层之下。全应用只有这一份，切页不重置。
class AtmosphereParticles extends ConsumerStatefulWidget {
  const AtmosphereParticles({
    super.key,
    this.paused = false,
    this.opacityScale = 1.0,
  });

  /// 暂停动画（例如系统“减弱动效”之外的临时冻结）。
  final bool paused;

  /// 整体不透明度缩放。
  final double opacityScale;

  @override
  ConsumerState<AtmosphereParticles> createState() =>
      _AtmosphereParticlesState();
}

class _AtmosphereParticlesState extends ConsumerState<AtmosphereParticles>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker = createTicker(_onTick);

  /// 已运行秒数（只推进这一个值，不 setState 整页）。
  // 时钟放在 AtmosphereField 单例里：玻璃卡的雾化替身要读同一条时间轴，
  // 否则卡内的光斑会和卡外的圆点错位、各走各的。
  ValueNotifier<double> get _seconds => AtmosphereField.instance.seconds;

  late final List<_Particle> _particles = _buildScene();
  late final List<_Giant> _giants = _buildGiants();
  late final List<_Meteor> _meteors = _buildMeteors();

  /// 最近几次点击（最多留 3 个，旧的自动出队）。
  final List<_Burst> _bursts = <_Burst>[];

  bool _running = false;

  /// 粒子开关（设置页可关；关闭时不画也不跑 Ticker）。
  bool _enabled = true;

  /// 看门狗：ticker 该跑却没跑时自己拉起来（切页 / 切后台回来）。
  Timer? _watchdog;
  int _healCount = 0;

  /// 诊断开关：--dart-define=PARTICLE_PROBE=true 时每 120 帧打一条日志。
  /// 默认 false，release 包里一行日志也不写。
  static const bool _probe = bool.fromEnvironment('PARTICLE_PROBE');
  int _tickCount = 0;

  // Ticker.stop() then start() resets elapsed to zero; keep a base offset so
  // the scene never jumps back to its initial positions on page return.
  double _base = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 全局旁听：不插 Listener 到 Stack，避免吃掉卡片的点击。
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onGlobalPointer);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onGlobalPointer);
    _watchdog?.cancel();
    _ticker.dispose();
    // 时钟是单例的，这里不 dispose（否则重建后替身读到已释放的 notifier）。
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 切后台回来：引擎可能已经把 ticker 停掉，强制走一次 start。
    if (state == AppLifecycleState.resumed) {
      _running = false;
      _syncRunning(_enabled);
    }
  }

  void _onTick(Duration elapsed) {
    final sec = _base + elapsed.inMicroseconds / 1000000.0;
    // 先跑物理再推时钟：同一帧里根层画笔读到的 pos 一定是步进后的，
    // 不会出现「画到一半又被改」的撕裂。
    _simulate(sec);
    _seconds.value = sec;
    if (_probe) {
      _tickCount++;
      if (_tickCount % 120 == 0) {
        debugPrint(
          '[particle] tick=$_tickCount sec=${sec.toStringAsFixed(1)} '
          'paused=${widget.paused} heal=$_healCount',
        );
      }
    }
  }

  /// 本帧可见粒子数 / 画布尺寸：build 里更新，物理步进要用。
  int _activeCount = 0;
  Size _simSize = Size.zero;
  double _lastSimSec = 0;

  /// 物理步进：摆动转向 → 位移 → 撞墙反弹 → 粒子两两碰撞。
  ///
  /// 为什么要改成「真的跑物理」而不是原来的解析式：
  /// 原来位置是 `start + dir * speed * seconds` 的纯函数，永远各走各的直线，
  /// 粒子之间不可能互相影响。要碰撞就必须有可改写的状态（pos / vel），
  /// 由 Ticker 每帧推进；画笔只负责读，不再自己算位置。
  void _simulate(double sec) {
    var dt = sec - _lastSimSec;
    _lastSimSec = sec;
    if (dt <= 0) return;
    if (dt > AtmosphereParticleSpec.maxStep) dt = 1 / 60;

    final w = _simSize.width;
    final h = _simSize.height;
    if (w <= 0 || h <= 0) return;

    final n = math.min(_activeCount, _particles.length);
    if (n <= 0) return;

    // ① 摆动：方向按正弦缓慢旋转。旋转不改长度，所以速率是恒定的，
    //    路径自然是弧线（原来只往 y 上加偏移，横平竖直的粒子也不会拐弯）。
    for (var i = 0; i < n; i++) {
      final p = _particles[i];
      final dth =
          math.sin(sec * p.wobble + p.phase) * AtmosphereParticleSpec.wobbleTurn * dt;
      if (dth.abs() < 1e-9) continue;
      final c = math.cos(dth);
      final s = math.sin(dth);
      final v = p.vel;
      p.vel = Offset(v.dx * c - v.dy * s, v.dx * s + v.dy * c);
    }

    // ② 位移
    for (var i = 0; i < n; i++) {
      final p = _particles[i];
      p.pos = Offset(p.pos.dx + p.vel.dx * p.speed * dt,
          p.pos.dy + p.vel.dy * p.speed * dt);
    }

    // ③ 撞墙：软边界 + 粒子半径，足够大的粒子也不会半个身子出屏。
    for (var i = 0; i < n; i++) {
      final p = _particles[i];
      final double mx =
          (p.radius / w + AtmosphereParticleSpec.wallSoft).clamp(0.0, 0.45).toDouble();
      final double my =
          (p.radius / h + AtmosphereParticleSpec.wallSoft).clamp(0.0, 0.45).toDouble();
      var x = p.pos.dx;
      var y = p.pos.dy;
      var vx = p.vel.dx;
      var vy = p.vel.dy;
      if (x < mx) {
        x = mx + (mx - x);
        vx = vx.abs();
      } else if (x > 1 - mx) {
        x = 2 * (1 - mx) - x;
        vx = -vx.abs();
      }
      if (y < my) {
        y = my + (my - y);
        vy = vy.abs();
      } else if (y > 1 - my) {
        y = 2 * (1 - my) - y;
        vy = -vy.abs();
      }
      if (x != p.pos.dx || y != p.pos.dy || vx != p.vel.dx || vy != p.vel.dy) {
        p.pos = Offset(
          x.clamp(0.0, 1.0).toDouble(),
          y.clamp(0.0, 1.0).toDouble(),
        );
        p.vel = Offset(vx, vy);
      }
    }

    // ④ 粒子两两碰撞：等质量弹性碰撞（沿法线交换法向速度，留一点能量损失）。
    //    距离在**像素空间**算 —— 半径是逻辑像素，归一化空间里会被屏幕
    //    宽高比拉扁，圆的碰撞就成了椭圆。
    const e = AtmosphereParticleSpec.collisionRestitution;
    for (var i = 0; i < n; i++) {
      final a = _particles[i];
      for (var j = i + 1; j < n; j++) {
        final b = _particles[j];
        final dx = (a.pos.dx - b.pos.dx) * w;
        final dy = (a.pos.dy - b.pos.dy) * h;
        final minD = a.radius + b.radius;
        final d2 = dx * dx + dy * dy;
        if (d2 >= minD * minD || d2 < 1e-9) continue;
        final d = math.sqrt(d2);
        final nx = dx / d;
        final ny = dy / d;

        // 先分开，避免下一帧还判定重叠（粘在一起抖）。
        final push = (minD - d) * 0.5;
        a.pos = Offset(a.pos.dx + nx * push / w, a.pos.dy + ny * push / h);
        b.pos = Offset(b.pos.dx - nx * push / w, b.pos.dy - ny * push / h);

        // 方向换到像素空间做反射，再换回归一化。
        var av = _unitOffset(Offset(a.vel.dx * w, a.vel.dy * h));
        var bv = _unitOffset(Offset(b.vel.dx * w, b.vel.dy * h));
        final da = av.dx * nx + av.dy * ny;
        final db = bv.dx * nx + bv.dy * ny;
        if (da - db <= 0) continue; // 已经在分开，不要再给冲量
        final imp = (1 + e) * (da - db) * 0.5;
        av = Offset(av.dx - imp * nx, av.dy - imp * ny);
        bv = Offset(bv.dx + imp * nx, bv.dy + imp * ny);
        a.vel = _unitOffset(Offset(av.dx / w, av.dy / h));
        b.vel = _unitOffset(Offset(bv.dx / w, bv.dy / h));
      }
    }
  }

  void _syncRunning(bool enabled) {
    final shouldRun = enabled &&
        !widget.paused &&
        (MediaQuery.maybeDisableAnimationsOf(context) != true);
    if (shouldRun == _running) return;
    _running = shouldRun;
    if (shouldRun) {
      _startWatchdog();
      if (!_ticker.isActive) _ticker.start();
    } else {
      _base = _seconds.value;
      _ticker.stop();
    }
  }

  void _startWatchdog() {
    _watchdog ??= Timer.periodic(const Duration(milliseconds: 400), (_) {
      if (!mounted || !_running) return;
      if (_ticker.isActive) return;
      _healCount++;
      _ticker.start();
    });
  }

  /// 全局指针旁听：只认 down，转成归一化坐标丢给爆发层。
  void _onGlobalPointer(PointerEvent event) {
    if (event is! PointerDownEvent) return;
    if (!mounted || !_running) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final size = box.size;
    if (size.width <= 0 || size.height <= 0) return;
    final local = box.globalToLocal(event.position);
    if (local.dx < 0 || local.dy < 0) return;
    if (local.dx > size.width || local.dy > size.height) return;
    _bursts.add(
      _Burst(
        origin: Offset(local.dx / size.width, local.dy / size.height),
        start: _seconds.value,
        seed: (event.pointer * 7919 + local.dx.toInt() + local.dy.toInt()) &
            0x7fffffff,
      ),
    );
    if (_bursts.length > 3) _bursts.removeAt(0);
    if (_probe) {
      final bx = local.dx.toInt();
      final by = local.dy.toInt();
      debugPrint('[particle] burst at=$bx,$by n=${_bursts.length}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final dark = brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;

    // 设置页的两个开关（即时生效，落盘在 appearanceStateProvider 里）。
    final enabled = ref.watch(
      appearanceStateProvider.select((s) => s.settings.particlesEnabled),
    );
    final density = ref.watch(
      appearanceStateProvider.select((s) => s.settings.particleDensity),
    );
    final depth = ref.watch(glassDepthProvider);

    _enabled = enabled;
    _syncRunning(enabled);
    // 关掉就是彻底不渲染：不画、不跑 Ticker，一点电都不费。
    if (!enabled) {
      // 关掉粒子：卡内的雾化替身一起退出树，不留残影。
      AtmosphereField.instance.deactivate();
      return const SizedBox.shrink();
    }

    // 颜色只从 palette token 取（关闭时回落主题色，绝不自取色）。
    final atmosphere = coverSchemeOf(context, ref);
    // 浅色主题下 palette 的高调色叠在白底上几乎不可见 —— 统一往墨色压 55%，
    // 保留色相，又保证“看得出有东西在飘”。
    Color legible(Color c) =>
        dark ? c : (Color.lerp(c, scheme.onSurface, 0.55) ?? c);
    final colors = <Color>[
      legible(atmosphere?.secondary ?? scheme.primary),
      legible(atmosphere?.glow ?? scheme.onSurfaceVariant),
      legible(atmosphere?.surfaceTop ?? scheme.onSurface),
    ];

    // 降档：blur 全量，translucent 七成八，solid 一半（永不为 0）。
    final scale = AtmosphereParticleSpec.densityScale(density) *
        AtmosphereParticleSpec.countScale(depth);
    final count = (_particles.length * scale)
        .round()
        .clamp(1, AtmosphereParticleSpec.maxParticles);
    // 物理只推进「本帧真正画出来」的那批：不可见的粒子不参与，
    // 免得出现「撞到空气」的怪现象。
    _activeCount = count;
    _simSize = MediaQuery.maybeSizeOf(context) ?? Size.zero;
    final giantCount =
        (_giants.length * scale).round().clamp(1, AtmosphereParticleSpec.giantCount);
    final meteorCount = math.max(1, (_meteors.length * scale).round());
    final burstCount = depth == GlassDepth.solid
        ? 0
        : (AtmosphereParticleSpec.burstCount *
                (depth == GlassDepth.blur ? 1.0 : 0.7))
            .round();

    final opacity = widget.opacityScale.clamp(0.2, 1.0) * (dark ? 1.0 : 0.92);

    // 把本帧场景交给 AtmosphereField：玻璃卡的雾化替身用同一份数据、
    // 同一条时间轴重画一遍（放大 + 淡化 + 边缘归零）。
    AtmosphereField.instance.publish(
      particles: _particles,
      giants: _giants,
      meteors: _meteors,
      bursts: _bursts,
      colors: colors,
      count: count,
      giantCount: giantCount,
      meteorCount: meteorCount,
      burstCount: burstCount,
      opacityScale: opacity,
    );

    return RepaintBoundary(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _seconds,
          builder: (context, _) => CustomPaint(
            painter: _ParticlesPainter(
              particles: _particles,
              giants: _giants,
              meteors: _meteors,
              bursts: _bursts,
              seconds: _seconds.value,
              colors: colors,
              count: count,
              giantCount: giantCount,
              meteorCount: meteorCount,
              burstCount: burstCount,
              opacityScale: opacity,
            ),
          ),
        ),
      ),
    );
  }

  /// 固定 seed 生成一场粒子（进程内只跑一次）。
  List<_Particle> _buildScene() {
    final rnd = math.Random(AtmosphereParticleSpec.seed);
    double between(double a, double b) => a + rnd.nextDouble() * (b - a);
    double anyAngle() => rnd.nextDouble() * math.pi * 2;

    final list = <_Particle>[];

    // ① 随机游动的大光点：最基础的一层。
    for (var i = 0; i < AtmosphereParticleSpec.dotCount; i++) {
      final a = anyAngle();
      list.add(
        _Particle(
          start: Offset(rnd.nextDouble(), rnd.nextDouble()),
          dir: Offset(math.cos(a), math.sin(a)),
          speed: between(
            AtmosphereParticleSpec.speedMin,
            AtmosphereParticleSpec.speedMax,
          ),
          radius: between(
            AtmosphereParticleSpec.dotRadiusMin,
            AtmosphereParticleSpec.dotRadiusMax,
          ),
          alpha: between(
            AtmosphereParticleSpec.alphaMin,
            AtmosphereParticleSpec.alphaMax,
          ),
          tone: rnd.nextInt(3),
          form: _ParticleForm.dot,
          phase: rnd.nextDouble() * math.pi * 2,
          wobble: between(0.15, 0.45),
        ),
      );
    }

    // ② 尘埃团：缓慢上浮的软团，横向摆幅更大。
    for (var i = 0; i < AtmosphereParticleSpec.dustCount; i++) {
      list.add(
        _Particle(
          start: Offset(rnd.nextDouble(), rnd.nextDouble()),
          // 方向上偏：绝大多数往上飘，少量斜着走。
          dir: Offset((rnd.nextDouble() - 0.5) * 0.5, -1.0),
          speed: between(
            AtmosphereParticleSpec.dustRiseMin,
            AtmosphereParticleSpec.dustRiseMax,
          ),
          radius: between(
            AtmosphereParticleSpec.dustRadiusMin,
            AtmosphereParticleSpec.dustRadiusMax,
          ),
          alpha: between(
            AtmosphereParticleSpec.dustAlphaMin,
            AtmosphereParticleSpec.dustAlphaMax,
          ),
          tone: rnd.nextInt(3),
          form: _ParticleForm.dust,
          phase: rnd.nextDouble() * math.pi * 2,
          wobble: between(0.20, 0.55),
        ),
      );
    }

    return list;
  }

  /// 巨型粒子：2 个，各自独立周期，绝大多数时间不可见。
  List<_Giant> _buildGiants() {
    final rnd = math.Random(AtmosphereParticleSpec.seed + 31);
    double between(double a, double b) => a + rnd.nextDouble() * (b - a);
    final list = <_Giant>[];
    for (var i = 0; i < AtmosphereParticleSpec.giantCount; i++) {
      final a = rnd.nextDouble() * math.pi * 2;
      list.add(
        _Giant(
          // 起点分散在画面中部，不贴边，淡入淡出时不会被屏幕切一半。
          start: Offset(between(0.18, 0.82), between(0.20, 0.78)),
          dir: Offset(math.cos(a), math.sin(a)),
          speed: between(
            AtmosphereParticleSpec.giantSpeedMin,
            AtmosphereParticleSpec.giantSpeedMax,
          ),
          radius: between(
            AtmosphereParticleSpec.giantRadiusMin,
            AtmosphereParticleSpec.giantRadiusMax,
          ),
          alpha: between(
            AtmosphereParticleSpec.giantAlphaMin,
            AtmosphereParticleSpec.giantAlphaMax,
          ),
          tone: i % 3,
          cycle: between(
            AtmosphereParticleSpec.giantCycleMin,
            AtmosphereParticleSpec.giantCycleMax,
          ),
          duty: between(
            AtmosphereParticleSpec.giantDutyMin,
            AtmosphereParticleSpec.giantDutyMax,
          ),
          // 两个巨型的相位错开，不要同时出现也不要同时消失。
          phase: i == 0 ? between(0.0, 0.45) : between(0.5, 0.95),
        ),
      );
    }
    return list;
  }

  /// 流星：3 条，各自独立周期，随机方向（右下斜飞）。
  List<_Meteor> _buildMeteors() {
    final rnd = math.Random(AtmosphereParticleSpec.seed + 17);
    double between(double a, double b) => a + rnd.nextDouble() * (b - a);
    final list = <_Meteor>[];
    for (var i = 0; i < AtmosphereParticleSpec.meteorCount; i++) {
      final angle = between(
        AtmosphereParticleSpec.meteorAngleMin,
        AtmosphereParticleSpec.meteorAngleMax,
      );
      list.add(
        _Meteor(
          // 起点在左上 / 上中一带，飞出去时穿过整屏。
          start: Offset(between(-0.10, 0.65), between(-0.15, 0.30)),
          dir: Offset(math.cos(angle), math.sin(angle)),
          tailLen: between(
            AtmosphereParticleSpec.meteorTailMin,
            AtmosphereParticleSpec.meteorTailMax,
          ),
          period: between(
            AtmosphereParticleSpec.meteorPeriodMin,
            AtmosphereParticleSpec.meteorPeriodMax,
          ),
          phase: rnd.nextDouble(),
          alpha: between(
            AtmosphereParticleSpec.meteorAlphaMin,
            AtmosphereParticleSpec.meteorAlphaMax,
          ),
          tone: rnd.nextInt(3),
        ),
      );
    }
    return list;
  }
}

enum _ParticleForm { dot, dust }

/// 归一化成单位向量（零长度回落到 +x，避免除零）。
Offset _unitOffset(Offset v) {
  final d = v.distance;
  if (d < 1e-9) return const Offset(1, 0);
  return Offset(v.dx / d, v.dy / d);
}

/// 单个粒子的静态参数（位置随秒数算出来，不存可变状态）。
class _Particle {
  _Particle({
    required this.start,
    required this.dir,
    required this.speed,
    required this.radius,
    required this.alpha,
    required this.tone,
    required this.form,
    required this.phase,
    required this.wobble,
  })  : pos = start,
        vel = _unitOffset(dir);

  /// 起点（归一化 0..1）。
  final Offset start;

  /// 初始方向（单位向量，只作重建参照；运行中用 [vel]）。
  final Offset dir;

  /// 当前位置（归一化 0..1）：物理步进每帧改写，画的时候直接读它。
  Offset pos;

  /// 当前单位方向：撞墙 / 互相碰撞会改写，长度恒为 1。
  Offset vel;

  /// 每秒行程（归一化，相对最短边）。
  final double speed;

  /// 半径（逻辑像素）。
  final double radius;

  /// 基准不透明度。
  final double alpha;

  /// 取哪一条 palette 色（0..2）。
  final int tone;

  final _ParticleForm form;

  /// 摆动相位。
  final double phase;

  /// 摆动快慢。
  final double wobble;
}

/// 巨型粒子：大半径、低透明度、长时间淡入淡出。
class _Giant {
  const _Giant({
    required this.start,
    required this.dir,
    required this.speed,
    required this.radius,
    required this.alpha,
    required this.tone,
    required this.cycle,
    required this.duty,
    required this.phase,
  });

  final Offset start;
  final Offset dir;
  final double speed;
  final double radius;
  final double alpha;
  final int tone;

  /// 整轮周期（秒）。
  final double cycle;

  /// 可见占整轮的比例。
  final double duty;

  /// 相位（0..1）。
  final double phase;
}

/// 流星。
class _Meteor {
  const _Meteor({
    required this.start,
    required this.dir,
    required this.tailLen,
    required this.period,
    required this.phase,
    required this.alpha,
    required this.tone,
  });

  /// 起飞点（归一化，允许在屏幕外）。
  final Offset start;

  /// 单位方向。
  final Offset dir;

  /// 拖尾长度（归一化，相对短边）。
  final double tailLen;

  /// 出现周期（秒）。
  final double period;

  /// 周期相位（0..1），让三条流星错开。
  final double phase;

  final double alpha;
  final int tone;
}

/// 一次点击爆发（聚拢 + 迸发），几百毫秒后自动失效。
class _Burst {
  const _Burst({
    required this.origin,
    required this.start,
    required this.seed,
  });

  /// 点击点（归一化 0..1）。
  final Offset origin;

  /// 起始秒（粒子层自己的时钟）。
  final double start;

  /// 固定随机种子：同一次爆发每帧形状一致，不会抖。
  final int seed;
}

class _ParticlesPainter extends CustomPainter {
  _ParticlesPainter({
    required this.particles,
    required this.giants,
    required this.meteors,
    required this.bursts,
    required this.seconds,
    required this.colors,
    required this.count,
    required this.giantCount,
    required this.meteorCount,
    required this.burstCount,
    required this.opacityScale,
  });

  final List<_Particle> particles;
  final List<_Giant> giants;
  final List<_Meteor> meteors;
  final List<_Burst> bursts;
  final double seconds;
  final List<Color> colors;
  final int count;
  final int giantCount;
  final int meteorCount;
  final int burstCount;
  final double opacityScale;

  /// 本帧玻璃卡矩形（全局逻辑像素；根层是 Positioned.fill 铺满窗口，
  /// 所以全局坐标就是这里的局部坐标）。
  List<Rect> _masks = const <Rect>[];

  /// 卡区羽化：卡外 1.0，贴近卡边线性降到 0，卡内 0（清晰圆点不画，
  /// 交给卡片自己的雾化替身）。
  double _glassFade(Offset p) {
    if (_masks.isEmpty) return 1.0;
    var f = 1.0;
    for (final r in _masks) {
      final dx = math.max(r.left - p.dx, p.dx - r.right);
      final dy = math.max(r.top - p.dy, p.dy - r.bottom);
      final out = math.max(dx, dy); // >0 卡外，<=0 卡内
      if (out <= 0) return 0.0;
      if (out < AtmosphereFogSpec.feather) {
        f = math.min(f, out / AtmosphereFogSpec.feather);
      }
    }
    return f;
  }

  /// 0 = 卡外自由飘散，1 = 完全落在卡片里。
  /// 旧版直接把 gf 乘到 alpha 上，进卡后 alpha 归零，
  /// 表现就是粒子“在卡片上凭空消失”。
  double _blendAt(Offset p) => 1.0 - _glassFade(p);

  static double _edge(double v) {
    const e = AtmosphereParticleSpec.edgeFade;
    if (v < e) return (v / e).clamp(0.0, 1.0);
    if (v > 1 - e) return ((1 - v) / e).clamp(0.0, 1.0);
    return 1.0;
  }

  Color _tone(int i, double alpha) =>
      colors[i.clamp(0, colors.length - 1)].withValues(
        alpha: alpha.clamp(0.0, 1.0),
      );

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // 玻璃卡所在区域：卡内交给卡自己的雾化替身画，这里必须把清晰圆点
    // 羽化掉，否则就是“糊光斑上面叠一个清晰硬边圆点”（真机反馈的原症状）。
    _masks = AtmosphereGlassRegistry.instance.rectsNow();
    if (count > 0) _paintParticles(canvas, size);
    if (giantCount > 0) _paintGiants(canvas, size);
    if (meteorCount > 0) _paintMeteors(canvas, size);
    if (burstCount > 0) _paintBursts(canvas, size);
  }

  void _paintParticles(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final n = math.min(count, particles.length);

    for (var i = 0; i < n; i++) {
      final p = particles[i];
      // 1.0.6：位置由 _simulate 物理步进给出（会碰撞、会撞墙反弹），
      // 画笔只读，不再自己按解析式算 —— 否则画的位置和碰撞算的位置是两套。
      final x = p.pos.dx;
      final y = p.pos.dy;

      final fade = _edge(x) * _edge(y);
      if (fade <= 0.02) continue;

      final c = Offset(x * size.width, y * size.height);
      // 入卡只小幅减亮，剩余能量由下面的光晕扩散接收，
      // 避免 alpha 归零在卡片边界形成真空带。
      final bl = _blendAt(c);
      final a = p.alpha * fade * opacityScale * (1.0 - 0.45 * bl);
      final pr = p.radius * (1.0 + 0.55 * bl);

      switch (p.form) {
        case _ParticleForm.dot:
          paint.color = _tone(p.tone, a);
          canvas.drawCircle(c, pr, paint);
        case _ParticleForm.dust:
          // 软团：三层同心圆递减 alpha，模拟高斯光斑（比 shader 便宜）。
          for (var k = 3; k >= 1; k--) {
            paint.color = _tone(p.tone, a * (0.18 + 0.16 * (3 - k)));
            canvas.drawCircle(c, pr * (0.55 + 0.45 * k), paint);
          }
      }
      if (bl > 0.01) {
        final haloR = pr +
            (AtmosphereFogSpec.radiusBias +
                    pr * (AtmosphereFogSpec.radiusGain - 1.0)) *
                bl;
        const hr = <double>[0.60, 0.85, 1.10, 1.35, 1.60];
        const ha = <double>[0.16, 0.13, 0.10, 0.07, 0.04];
        for (var k = 0; k < 5; k++) {
          paint.color = _tone(p.tone, a * ha[k] * bl);
          canvas.drawCircle(c, haloR * hr[k], paint);
        }
      }
    }
  }

  /// 巨型粒子：径向渐变发光 + 平滑淡入淡出。
  void _paintGiants(Canvas canvas, Size size) {
    final n = math.min(giantCount, giants.length);
    for (var i = 0; i < n; i++) {
      final g = giants[i];
      final u = ((seconds / g.cycle) + g.phase) % 1.0;
      if (u >= g.duty) continue; // 这一轮还没轮到它

      // 进入可见窗多久 / 还剩多久，各自除以淡入淡出时长后取小 ——
      // 两头都是 0，中间是 1，于是出现和消失都有一段渐变，不会闪。
      final into = u * g.cycle;
      final left = (g.duty - u) * g.cycle;
      final fi = (into / AtmosphereParticleSpec.giantFadeIn).clamp(0.0, 1.0);
      final fo = (left / AtmosphereParticleSpec.giantFadeOut).clamp(0.0, 1.0);
      final k = math.min(fi, fo);
      if (k <= 0.01) continue;
      final ease = k * k * (3 - 2 * k); // smoothstep

      // 漂移用“本轮已过秒数”，这样一轮结束时位移刚好跟着淡出归零，不会跳。
      final pos = g.start + g.dir * (g.speed * into);
      final c = Offset(pos.dx * size.width, pos.dy * size.height);
      final gbl = _blendAt(c);
      final a = g.alpha * ease * opacityScale * (1.0 - 0.45 * gbl);
      if (a <= 0.004) continue;

      final r = g.radius *
          (1.0 + (AtmosphereFogSpec.giantRadiusGain - 1.0) * gbl);
      final shader = ui.Gradient.radial(
        c,
        r,
        <Color>[
          _tone(g.tone, a),
          _tone(g.tone, a * 0.62),
          _tone(g.tone, a * 0.26),
          _tone(g.tone, 0.0),
        ],
        <double>[0.0, 0.32, 0.66, 1.0],
      );
      final paint = Paint()
        ..shader = shader
        ..isAntiAlias = true;
      canvas.drawCircle(c, r, paint);
      paint.shader = null;
    }
  }

  void _paintMeteors(Canvas canvas, Size size) {
    final paint = Paint()
      ..isAntiAlias = true
      ..strokeCap = StrokeCap.round;
    final n = math.min(meteorCount, meteors.length);
    const segs = 6;

    for (var i = 0; i < n; i++) {
      final m = meteors[i];
      final cycle = (seconds + m.phase * m.period) / m.period;
      final t = cycle - cycle.floorToDouble(); // 0..1
      const fly = AtmosphereParticleSpec.meteorFlyFrac;
      if (t >= fly) continue; // 周期里大部分时间不出现

      final p = t / fly; // 0..1 飞行进度
      final travel = AtmosphereParticleSpec.meteorFlyDist * p;
      final hx = (m.start.dx + m.dir.dx * travel) * size.width;
      final hy = (m.start.dy + m.dir.dy * travel) * size.height;
      final tail = m.tailLen * size.shortestSide;
      final tx = hx - m.dir.dx * tail;
      final ty = hy - m.dir.dy * tail;

      // 进出都柔：sin 包络，避免“啪”地出现 / 消失。
      final grow = math.sin(math.pi * p).clamp(0.0, 1.0);
      // 流星穿过玻璃卡：拖尾同样交给卡内的雾化替身。
      final mbl = _blendAt(Offset(hx, hy));

      for (var s = 0; s < segs; s++) {
        final a0 = s / segs;
        final a1 = (s + 1) / segs;
        final k = 1 - a0; // 尾端最淡
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = AtmosphereParticleSpec.meteorStrokeWidth *
              (1.0 + (AtmosphereFogSpec.meteorWidthGain - 1.0) * mbl) *
              (0.45 + 0.85 * k)
          ..color =
              _tone(
                  m.tone,
                  m.alpha * grow * k * k * opacityScale * (1.0 - 0.45 * mbl));
        canvas.drawLine(
          Offset(hx + (tx - hx) * a0, hy + (ty - hy) * a0),
          Offset(hx + (tx - hx) * a1, hy + (ty - hy) * a1),
          paint,
        );
      }

      // 头部亮点（流星核）。
      paint.style = PaintingStyle.fill;
      final headA = m.alpha * grow * opacityScale * (1.0 - 0.45 * mbl);
      if (headA > 0.004) {
        paint.color = _tone(m.tone, headA);
        canvas.drawCircle(
          Offset(hx, hy),
          1.7 * (1.0 + 1.6 * mbl),
          paint,
        );
      }
    }
  }

  void _paintBursts(Canvas canvas, Size size) {
    final paint = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.fill;
    final n = math.min(burstCount, 16);

    for (final b in bursts) {
      final age = seconds - b.start;
      const dur = AtmosphereParticleSpec.burstDuration;
      if (age < 0 || age > dur) continue;
      final t = age / dur; // 0..1
      final rnd = math.Random(b.seed);
      final fade = (1 - t) * (1 - t);
      final origin = Offset(
        b.origin.dx * size.width,
        b.origin.dy * size.height,
      );

      // ① 高速聚拢：0–0.55 之间从 0.30 半径冲到点击点，越靠近越亮。
      if (t <= 0.55) {
        final q = t / 0.55;
        final dist = 0.30 * (1 - math.pow(q, 0.55)).toDouble();
        final bright = (0.25 + 0.75 * q) * (1 - q * 0.35);
        for (var i = 0; i < n; i++) {
          final a = rnd.nextDouble() * math.pi * 2;
          final d = dist * (0.55 + rnd.nextDouble() * 0.75);
          paint.color = _tone(
            i % colors.length,
            (0.34 + rnd.nextDouble() * 0.30) * bright * opacityScale,
          );
          canvas.drawCircle(
            Offset(
              origin.dx + math.cos(a) * d * size.shortestSide,
              origin.dy + math.sin(a) * d * size.shortestSide,
            ),
            0.6 + 1.4 * q,
            paint,
          );
        }
      }

      // ② 向外短促迸发：0.35 之后扩散，1.0 完全消失。
      if (t >= 0.35) {
        final q = ((t - 0.35) / 0.65).clamp(0.0, 1.0);
        final ease = 1 - math.pow(1 - q, 2.4).toDouble();
        final dist = AtmosphereParticleSpec.burstRadius * ease;
        final localFade = (1 - q) * (1 - q);
        for (var i = 0; i < n; i++) {
          final a = rnd.nextDouble() * math.pi * 2;
          final d = dist * (0.35 + rnd.nextDouble() * 0.65);
          paint.color = _tone(
            (i + 1) % colors.length,
            (0.30 + rnd.nextDouble() * 0.34) * localFade * opacityScale,
          );
          canvas.drawCircle(
            Offset(
              origin.dx + math.cos(a) * d * size.shortestSide,
              origin.dy + math.sin(a) * d * size.shortestSide,
            ),
            AtmosphereParticleSpec.burstDotRadius *
                (0.55 + rnd.nextDouble() * 0.8) *
                (1 - 0.5 * q),
            paint,
          );
        }

        // ③ 一圈快速扩散的细环，收尾干净。
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = _tone(1, 0.34 * fade * opacityScale);
        canvas.drawCircle(
          origin,
          AtmosphereParticleSpec.burstRadius * ease * size.shortestSide,
          paint,
        );
        paint.style = PaintingStyle.fill;
      }
    }
  }

  @override
  bool shouldRepaint(_ParticlesPainter oldDelegate) =>
      oldDelegate.seconds != seconds ||
      oldDelegate.count != count ||
      oldDelegate.giantCount != giantCount ||
      oldDelegate.meteorCount != meteorCount ||
      oldDelegate.burstCount != burstCount ||
      oldDelegate.opacityScale != opacityScale ||
      !identical(oldDelegate.colors, colors);
}

// ───────────────────────────────────────────────────────────────────────────
// 玻璃下的雾化替身（v1.0.5 第六轮）
//
// 真机反馈：粒子从卡片下方"穿过"时还是一个完整清晰的圆点，没有被玻璃糊开。
//
// 为什么卡片的 BackdropFilter 帮不上（已核实，别再试）：
//   · 本层挂在 MaterialApp.builder 的 Stack 里：child（整个路由）在前、
//     粒子在后 —— 粒子其实画在**所有页面和卡片之上**；
//   · BackdropFilter 只能采样"它之前已经画上去"的像素，粒子那一刻还没画，
//     卡片的 backdrop 里根本没有粒子，sigma 调到多少都没用；
//   · 把粒子挪到页面内容之下也不行：全局 scaffoldBackgroundColor 是不透明
//     surface，播放页 / 歌词页自带不透明渐变 —— 三端都会把粒子整片盖掉
//     （上一轮就是为了"四页 + 播放页 + 歌词页都能看到"才提到最外层的）。
//
// 所以：根层继续画"卡外的清晰粒子"，卡内改由卡片自己重画一份"雾化替身"：
// 同一份场景数据、同一条时间轴（AtmosphereField.seconds），半径放大、
// alpha 抬一点、边缘用四段径向渐变羽化到 0 —— 这就是高斯模糊对一个
// 小圆盘该做的事，但只是一次 drawCircle，不像逐粒子 ImageFiltered 那样掉帧。
// 根层同时按卡片矩形把清晰圆点羽化掉（AtmosphereGlassRegistry），
// 否则会出现"糊光斑上面叠一个清晰硬边圆点"。
// ───────────────────────────────────────────────────────────────────────────

/// 雾化替身的观感参数（改这里就能调"透过玻璃糊到什么程度"）。
class AtmosphereFogSpec {
  const AtmosphereFogSpec._();

  /// 卡区羽化带宽（逻辑像素）：卡外这个距离内，根层的清晰圆点线性消失。
  static const double feather = 18;

  /// 普通光点：半径放大倍数 + 固定加量。
  /// σ18 下 3px 的实心圆盘理论上会糊到几乎看不见（峰值 alpha 掉到百分之几），
  /// 所以不能照搬模糊的数学结果，要"放大 + 提亮"到肉眼能看见的弥散光斑。
  static const double radiusGain = 4.6;
  static const double radiusBias = 7.0;

  /// alpha 抬升：卡片底色 fillAlpha=0.62 压在雾化层上面，
  /// 不抬的话透出来只剩 38%，等于白画。
  static const double alphaGain = 2.6;

  /// 巨型粒子穿过卡片：化成一大片柔和光晕。
  static const double giantRadiusGain = 1.9;
  static const double giantAlphaGain = 2.3;

  /// 流星穿过卡片：拖尾变成一条宽而淡的雾带。
  static const double meteorWidthGain = 3.6;
  static const double meteorAlphaGain = 0.55;

  /// 每帧参与雾化的粒子数上限（性能红线，按卡区裁剪后仍然封顶）。
  static const int maxFogParticles = 64;

  /// 裁剪外扩（逻辑像素）。
  static const double cullMargin = 30;

  /// 四段渐变：中心最亮，0.35 处掉一半，0.68 处只剩一点，边缘归零。
  static const List<double> stops = <double>[0.0, 0.35, 0.68, 1.0];
  static const List<double> alphas = <double>[1.0, 0.55, 0.16, 0.0];
}

/// 当前粒子场景的单例（供玻璃卡读取）。
///
/// 为什么要有它：雾化替身必须和卡外那层粒子用**同一份**场景数据、
/// **同一条**时间轴，否则卡内的光斑会和卡外的圆点对不上、各走各的。
class AtmosphereField {
  AtmosphereField._();

  static final AtmosphereField instance = AtmosphereField._();

  /// 全应用唯一的时间轴（秒）：根层与雾化替身都读它。
  final ValueNotifier<double> seconds = ValueNotifier<double>(0);

  /// 开关状态（关掉粒子时雾化替身直接不出树，不占一帧）。
  final ValueNotifier<bool> activeNotifier = ValueNotifier<bool>(false);

  bool get active => activeNotifier.value;

  List<_Particle> particles = const <_Particle>[];
  List<_Giant> giants = const <_Giant>[];
  List<_Meteor> meteors = const <_Meteor>[];
  List<_Burst> bursts = const <_Burst>[];
  List<Color> colors = const <Color>[Colors.white];
  int count = 0;
  int giantCount = 0;
  int meteorCount = 0;
  int burstCount = 0;
  double opacityScale = 1.0;

  /// 粒子层每帧 build 时把本帧场景交过来（不复制数据，只存引用）。
  void publish({
    required List<_Particle> particles,
    required List<_Giant> giants,
    required List<_Meteor> meteors,
    required List<_Burst> bursts,
    required List<Color> colors,
    required int count,
    required int giantCount,
    required int meteorCount,
    required int burstCount,
    required double opacityScale,
  }) {
    this.particles = particles;
    this.giants = giants;
    this.meteors = meteors;
    this.bursts = bursts;
    this.colors = colors;
    this.count = count;
    this.giantCount = giantCount;
    this.meteorCount = meteorCount;
    this.burstCount = burstCount;
    this.opacityScale = opacityScale;
    if (!activeNotifier.value) activeNotifier.value = true;
  }

  /// 关掉粒子时调用：雾化替身随之退出树。
  void deactivate() {
    if (activeNotifier.value) activeNotifier.value = false;
  }
}

/// 玻璃卡矩形登记处：卡片自己注册，根层粒子每帧来取一次。
///
/// 存 GlobalKey 而不是缓存的 Rect —— 列表滚动时卡片是被**平移**的，
/// 不会触发重绘，缓存的矩形会跟不上，清晰圆点就从羽化区里漏出来了。
class AtmosphereGlassRegistry {
  AtmosphereGlassRegistry._();

  static final AtmosphereGlassRegistry instance = AtmosphereGlassRegistry._();

  final List<GlobalKey> _keys = <GlobalKey>[];

  void register(GlobalKey key) {
    if (!_keys.contains(key)) _keys.add(key);
  }

  void unregister(GlobalKey key) => _keys.remove(key);

  bool get isEmpty => _keys.isEmpty;

  /// 每帧调一次，返回**全局逻辑像素**矩形。
  /// 根层粒子是 Positioned.fill（铺满窗口、原点 0,0），所以全局坐标
  /// 就是它自己的局部坐标，不需要再做矩阵换算。
  List<Rect> rectsNow() {
    if (_keys.isEmpty) return const <Rect>[];
    final out = <Rect>[];
    for (final k in _keys) {
      final ro = k.currentContext?.findRenderObject();
      // 切页时卡片可能已脱离渲染树，此时 localToGlobal
      // 会抛空检异常并中断整帧绘制，这里只跳过。
      if (ro is RenderBox && ro.hasSize && ro.attached) {
        try {
          out.add(ro.localToGlobal(Offset.zero) & ro.size);
        } catch (_) {
          // 本帧跳过，下一帧重试
        }
      }
    }
    return out;
  }
}

/// 玻璃卡内的"粒子雾化替身"。
///
/// 用法：放在玻璃卡 Stack 的**最底层**（底色 surface 之下），
/// 让 0.62 的底色像真玻璃一样压在光斑上面。
class GlassFogBackdrop extends StatefulWidget {
  const GlassFogBackdrop({super.key});

  @override
  State<GlassFogBackdrop> createState() => _GlassFogBackdropState();
}

class _GlassFogBackdropState extends State<GlassFogBackdrop> {
  final GlobalKey _boxKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final field = AtmosphereField.instance;
    return ValueListenableBuilder<bool>(
      valueListenable: field.activeNotifier,
      builder: (context, on, _) {
        if (!on) return const SizedBox.shrink();
        // 只有真的出树时才登记矩形，否则根层会按一个不存在的倍数羽化。
        if (_boxKey.currentContext == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) AtmosphereGlassRegistry.instance.register(_boxKey);
          });
        }
        // 只登记卡片矩形，不再在卡片的局部画布里重复画雾。
        // 原实现用屏幕坐标画在局部画布上（双重偏移），再被圆角裁掉。
        return RepaintBoundary(key: _boxKey, child: const SizedBox.expand());
      },
    );
  }

  @override
  void dispose() {
    AtmosphereGlassRegistry.instance.unregister(_boxKey);
    super.dispose();
  }
}

/// 把粒子场景按"高斯糊开"的样子重画一遍。
