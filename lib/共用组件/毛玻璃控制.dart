// 共用组件：卡片真模糊（BackdropFilter 玻璃）的控制层。
//
// 设计原则（v1.0.5 第二轮，用户要求）：
//   · 不做新容器、不改布局 —— 只把真模糊材质做到现有卡片（GlassPanel/SoftCard）上；
//   · 只在卡片这一层开模糊，每张卡自己一个 RepaintBoundary 隔离采样；
//   · 遇到高开销场景可逆：滚动/拖拽期间临时降为半透明，连续掉帧自动降档；
//   · 桌面可手动关（设置里「卡片毛玻璃」开关，关掉等于回到上一版的实心卡片）。
//
// v1.0.5 第四轮修的真因（真机反馈“粒子只有刚打开时在动，一切屏就停”）：
//   帧熔断只升不降 —— 启动期那几十帧（首帧、字体加载、曲库扫描）必然超过
//   20ms，连续 8 帧就把 _level 顶到 2（solid），而 solid 时粒子层直接返回空，
//   且没有任何回升路径，于是“动了几秒就永久静止”。
//   现在改成：降档后进入冷却，冷却期内没有再次掉帧就回升一档，最终回到真模糊；
//   连续两次触发才进 30s 长冷却。另外 freeze 加了 900ms 兜底（ScrollEnd 丢了
//   也会自己解开），避免“滚动过一次以后一直半透明”。

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 卡片画质三档。
///
/// · blur：真 BackdropFilter（默认）；
/// · translucent：半透明无模糊（手势中 / 掉帧一次降档 / 低版本 Android）；
/// · solid：实心卡片（手动关闭 / 再次降档），与 v1.0.4 完全一致。
enum GlassDepth { blur, translucent, solid }

/// 当前卡片画质（GlassPanel 听这个，变了就重建）。
final glassDepthProvider = StateProvider<GlassDepth>((ref) => GlassDepth.blur);

/// 卡片玻璃控制器（全局单例）。
///
/// 为什么用单例而不是 Riverpod Notifier：GlassPanel 是全 App 最高频的组件，
/// 每张卡都去 watch 一个复杂 Notifier 会把构造成本推高；这里只把“画质”一个
/// 枚举同步到 StateProvider，其余状态（冻结计数、帧熔断）自己管。
class GlassBlurController extends ChangeNotifier {
  GlassBlurController._();

  static final GlassBlurController instance = GlassBlurController._();

  // ── 材质参数（实测定档，见汇报）──

  /// 模糊半径（σ）：16–20 区间，18 在 Windows 深/浅两套主题下最稳。
  static const double sigma = 18;

  /// 卡片玻璃上叠的一层白（浅色）。上限 0.14——玻璃感靠模糊不靠叠白。
  static const double whiteAlphaLight = 0.12;

  /// 深色主题叠白（深色下白层再低一档，否则发灰）。
  static const double whiteAlphaDark = 0.10;

  /// 卡片底色保留的透明度：0.62 既能看出背后被糊的色块，又不影响卡内文字对比。
  static const double fillAlpha = 0.62;

  /// 底部播放条专用：比卡片透得多。
  ///
  /// 实测：0.62 叠在深色背景上，背后粒子被压到几乎为 0（像素差只有 2–3 level），
  /// 肉眼看不出“玻璃”；降到 0.34 后卡内能看出横向流动的糊化纹理，
  /// 同时文字仍在模糊背上、对比度足够。
  static const double barFillAlpha = 0.34;

  /// 细噪点（固定 seed，不随时间变化）。
  static const double noiseOpacity = 0.03;

  /// 帧耗时红线与耐心：连续 8 帧 build+raster 超 20ms 就降一档。
  static const double slowFrameMs = 20;
  static const int patience = 8;

  /// 降档后等多久尝试回升（期间再掉帧就重新计时）。
  static const Duration recoverDelay = Duration(seconds: 5);

  /// 连续两次触发降档 → 长冷却（说明这台机器确实扛不住）。
  static const Duration hardCooldown = Duration(seconds: 30);

  /// freeze 兜底：ScrollEnd 通知丢了也要自己解开。
  static const Duration freezeTimeout = Duration(milliseconds: 900);

  /// 滚动停下后再等这么久才恢复真模糊。
  ///
  /// 桌面鼠标滚轮是「一格 = 一对 ScrollStart/ScrollEnd」：一次滑三格，
  /// 就会解冻→冻结→解冻→冻结来回好几次。而每次切 depth 都会让**全部**
  /// GlassPanel 重建（blur ⇄ translucent），设置页那种长列表就明显卡顿。
  /// 把解冻推后 settleDelay、期间再滚就取消，等于整段滚动只冻结一次。
  static const Duration settleDelay = Duration(milliseconds: 260);

  bool _frozen = false;
  int _level = 0;
  int _streak = 0;
  int _strikes = 0;
  bool _attached = false;
  ProviderContainer? _container;
  Timer? _recoverTimer;
  Timer? _freezeTimer;
  Timer? _settleTimer;

  /// 硬件兜底只算一次（每次读 Platform.operatingSystemVersion 都有开销）。
  late final bool _hwSoft = _computeHardwareSoft();

  int get level => _level;
  bool get frozen => _frozen;

  GlassDepth get depth {
    if (_level >= 2) return GlassDepth.solid;
    if (_hwSoft) return GlassDepth.translucent;
    if (_frozen || _level == 1) return GlassDepth.translucent;
    return GlassDepth.blur;
  }

  bool _computeHardwareSoft() {
    if (kIsWeb) return true;
    if (!Platform.isAndroid) return false; // 桌面 / Linux 默认真模糊
    final m = RegExp(r'SDK (\d+)').firstMatch(Platform.operatingSystemVersion);
    final api = m == null ? 99 : int.parse(m.group(1)!);
    if (api < 31) return true;
    return Platform.numberOfProcessors <= 4;
  }

  /// 绑定 Riverpod 容器并挂上帧回调（main 里调一次）。
  void bind(ProviderContainer container) {
    _container = container;
    if (_attached) return;
    _attached = true;
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    _publish();
  }

  /// 手势/滚动期间临时关 blur（begin/end 必须成对，用计数避免嵌套丢失）。
  void freeze() {
    // 正要解冻时又滚了：撤销这次解冻，保持冻结（滚轮连滚不闪）。
    _settleTimer?.cancel();
    _settleTimer = null;
    // 兜底：任何一次 freeze 最多活 900ms，防止 ScrollEnd 丢失后永久半透明。
    _freezeTimer?.cancel();
    _freezeTimer = Timer(freezeTimeout, () {
      _freezeTimer = null;
      if (_frozen) {
        _frozen = false;
        _publish();
      }
    });
    if (_frozen) return;
    _frozen = true;
    _publish();
  }

  /// 滚动刚结束：先别急着解冻，等 settleDelay 没有再滚才真解冻。
  void unfreezeSoon() {
    _settleTimer?.cancel();
    _settleTimer = Timer(settleDelay, () {
      _settleTimer = null;
      unfreeze();
    });
  }

  void unfreeze() {
    _settleTimer?.cancel();
    _settleTimer = null;
    _freezeTimer?.cancel();
    _freezeTimer = null;
    if (!_frozen) return;
    _frozen = false;
    _publish();
  }

  /// 设置项改了就重置降档（用户手动改设置后应该重新试一次真模糊）。
  void resetLevel() {
    _recoverTimer?.cancel();
    _recoverTimer = null;
    if (_level == 0 && _streak == 0) return;
    _level = 0;
    _streak = 0;
    _strikes = 0;
    _publish();
  }

  void _onTimings(List<FrameTiming> timings) {
    if (!_attached) return;
    if (_hwSoft || _level >= 2) return;
    for (final t in timings) {
      final ms = (t.buildDuration + t.rasterDuration).inMicroseconds / 1000.0;
      if (ms <= slowFrameMs) {
        if (_streak > 0) _streak--;
        continue;
      }
      _streak++;
      if (_streak < patience) continue;
      _streak = 0;
      _level++;
      _strikes++;
debugPrint('[glass] downgrade level=$_level depth=${depth.name}');
      _publish();
      _scheduleRecover();
      break;
    }
  }

  /// 降档后安排一次回升：冷却期内没再掉帧就把档位还回去一档。
  void _scheduleRecover() {
    _recoverTimer?.cancel();
    final wait = _strikes >= 2 ? hardCooldown : recoverDelay;
    _recoverTimer = Timer(wait, () {
      _recoverTimer = null;
      if (_level <= 0) return;
      _level--;
      if (_strikes > 0) _strikes--;
      // 真机日志：回升一定要留痕，否则下次又只能靠猜。
      debugPrint('[glass] recover → level=$_level depth=${depth.name}');
      _publish();
      if (_level > 0) _scheduleRecover();
    });
  }

  void _publish() {
    final c = _container;
    if (c != null) {
      final d = depth;
      if (c.read(glassDepthProvider) != d) {
        c.read(glassDepthProvider.notifier).state = d;
      }
    }
    notifyListeners();
  }
}
