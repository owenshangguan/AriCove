// 数据层/数据模型：动效、视效与交互（规格十二·补 E、F）。
//
// 本文件只定义结构与参数位，不实现动画：
//   E1 多形态进度条（含实时频谱接口位）
//   E2 渲染底层（Impeller 属构建配置，落点在 构建与体积约定.dart）
//   E3 转场与手势（返回栈统一、页面转场、共享元素、跟手惯性）
//   E4 视觉反馈（按压、爱心、交错、删除位移、骨架屏、封面呼吸）
//   E5 动效总开关（全局降级）
//   F1 沉浸式歌词（隐藏全部信息 + 控件显隐状态机）
//   F2 中间层条件光斑雾化（毛玻璃透明度 >30% 时显示）
//   D17 防烧屏（静置防残影）：静置 10 分钟触发；常驻元素极小幅度缓慢微漂
//       + 反色轮换辅助（反色须保证文字控件清晰可见）；
//       只做"算偏移"的纯函数，不创建任何动画/Ticker
//
// 依赖纪律：只用 dart:math（SDK 自带）算正弦，不引入任何动画/DSP 第三方库。

import 'dart:math' as math;

/// 进度条形态（ProgressBarStyle）——v0.9.5 按用户要求重定。
///
/// 用户原话："目前的进度条动效仅保留 平滑 流光 波浪 频谱柱，除了平滑和流光之外
/// 都删掉，然后再加几种，比如海浪、K线图等，上下浮动大一些，动作跳跃一些，
/// 动效主要做在线条波动方面，而不是前面那个圆点。"
///
/// 因此本版只剩 6 种：4 种保留 + 2 种新增；并且**动效全部做在线条本身**，
/// 平滑/流光之外不再画那个圆点滑块。
enum ProgressBarStyle {
  /// 平滑滑块（默认，最省性能；也是"静态进度条"的兜底形态）
  smoothSlider,

  /// 流光（高光沿已达部分扫过）
  glowFlow,

  /// 波浪（正弦波随进度流动，波动幅度较大）
  wave,

  /// 频谱柱（柱状随节奏起伏）
  spectrumBars,

  /// 海浪（双层波峰交错滚动，像海面起伏）
  oceanWave,

  /// K 线图（蜡烛体上下跳动，涨跌用主色明暗表示）
  candlestick,

  /// 心跳波（双峰搏动，幅度大、有节奏感）
  heartPulse,

  /// 山峦（锯齿山脊随进度生长，层次分明）
  mountainRange,

  /// 丝带（两条曲线交错扭转，像飘带）
  ribbonFlow,
}

/// 进度条分组（ProgressBarGroup）：基础组 / 夸张组（动效减弱时只有基础组可选）。
enum ProgressBarGroup {
  /// 基础组（平滑、流光、波浪、频谱柱）
  basic,

  /// 夸张组（海浪、K 线图：波动幅度大，弱机/无障碍可关）
  fancy,
}

/// 进度条参数（ProgressStyleParams）：所有形态共用一份参数结构。
class ProgressStyleParams {
  const ProgressStyleParams({
    this.lineWidth = 4.0,
    this.waveAmplitude = 3.0,
    this.glowIntensity = 0.6,
    this.particleCount = 12,
    this.spectrumBarCount = 32,
    this.trailFadeMs = 400,
    this.speed = 1.0,
    this.amplitude = 1.0,
    this.density = 1.0,
    this.colorArgb,
  });

  /// 轨道线宽（px）。默认 4。
  /// 调参影响：2–6 较协调；过粗会压住文字。
  final double lineWidth;

  /// 波浪振幅（px）。仅 wave 使用，默认 3。
  /// 调参影响：>8 会显得晃眼；0 = 直线。
  final double waveAmplitude;

  /// 流光强度（0–1）。仅 glowFlow 使用。
  final double glowIntensity;

  /// 粒子数量。仅 particleTrail 使用。
  /// 调参影响：粒子越多越华丽，但每帧计算量上升；移动端建议 ≤ 16。
  final int particleCount;

  /// 频谱柱数量。仅 spectrumBars 使用。
  /// 调参影响：16–64 常见；需要原生 FFT 提供频域数据（接口位见下）。
  final int spectrumBarCount;

  /// 拖尾淡出时长（毫秒）。仅 particleTrail 使用。
  final int trailFadeMs;

  /// 动效速度倍率（0.25–3.0，默认 1.0）。规格 E1"速度"参数位，全部形态共用。
  final double speed;

  /// 动效幅度倍率（0.25–3.0，默认 1.0）。规格 E1"幅度"参数位；
  /// 炫酷组的"大幅度跳跃"即由此放大（>1.5 建议仅在旗舰机开启）。
  final double amplitude;

  /// 密度倍率（0.25–3.0，默认 1.0）。控制粒子/柱状/波纹的数量密度。
  final double density;

  /// 自定义主色（ARGB；null = 跟随主题/动态取色）。规格 E1"颜色"参数位。
  final int? colorArgb;

  /// 某个进度条形态是否需要律动数据（声波类形态的降级判断）。
  ///
  /// 说明：律动数据来自**装饰性律动接口**（[RhythmPulseSource]），
  /// 按播放状态/节拍/音量包络生成，**不采集当前播放音频、不申请录音权限**；
  /// 数据不可用时 UI 回落到 smoothSlider，而不是显示一排空柱子。
  static bool styleNeedsRhythmData(ProgressBarStyle style) =>
      style == ProgressBarStyle.spectrumBars;

  /// 形态所属分组的代表形态（默认值用）。
  static ProgressBarStyle groupOf(ProgressBarGroup group) =>
      group == ProgressBarGroup.basic
          ? ProgressBarStyle.smoothSlider
          : ProgressBarStyle.oceanWave;

  /// 判断形态属于哪个组。
  static ProgressBarGroup groupFor(ProgressBarStyle style) {
    switch (style) {
      case ProgressBarStyle.smoothSlider:
      case ProgressBarStyle.glowFlow:
      case ProgressBarStyle.wave:
      case ProgressBarStyle.spectrumBars:
        return ProgressBarGroup.basic;
      case ProgressBarStyle.oceanWave:
      case ProgressBarStyle.candlestick:
      case ProgressBarStyle.heartPulse:
      case ProgressBarStyle.mountainRange:
      case ProgressBarStyle.ribbonFlow:
        return ProgressBarGroup.fancy;
    }
  }

  ProgressStyleParams copyWith({
    double? lineWidth,
    double? waveAmplitude,
    double? glowIntensity,
    int? particleCount,
    int? spectrumBarCount,
    int? trailFadeMs,
    double? speed,
    double? amplitude,
    double? density,
    int? colorArgb,
    bool clearColor = false,
  }) {
    return ProgressStyleParams(
      lineWidth: lineWidth ?? this.lineWidth,
      waveAmplitude: waveAmplitude ?? this.waveAmplitude,
      glowIntensity: glowIntensity ?? this.glowIntensity,
      particleCount: particleCount ?? this.particleCount,
      spectrumBarCount: spectrumBarCount ?? this.spectrumBarCount,
      trailFadeMs: trailFadeMs ?? this.trailFadeMs,
      speed: speed ?? this.speed,
      amplitude: amplitude ?? this.amplitude,
      density: density ?? this.density,
      colorArgb: clearColor ? null : (colorArgb ?? this.colorArgb),
    );
  }
}

/// 装饰性律动帧（RhythmFrame）：一帧律动数据的纯数据描述。
///
/// **不采集当前播放音频**（规格十二·补 E2：本阶段不申请 RECORD_AUDIO、
/// 不挂 Visualizer、不旁路捕获播放音频）；数据由上层按播放状态/节拍/
/// 音量包络合成，仅用于柱状/波形的视觉起伏。
class RhythmFrame {
  const RhythmFrame({
    required this.barLevels,
    required this.beatPhase,
    required this.volumeEnvelope,
    required this.isPlaying,
  });

  /// 各柱能量（0–1，长度 = 柱数量；纯装饰数值，非真实频谱）。
  final List<double> barLevels;

  /// 节拍相位（0–1，一个拍点周期内的进度；驱动"跳跃感"）。
  final double beatPhase;

  /// 音量包络（0–1；暂停时趋近 0，柱状随之趴下）。
  final double volumeEnvelope;

  /// 当前是否播放中（暂停/停止时渲染层应让律动静止）。
  final bool isPlaying;
}

/// 装饰性律动数据源（RhythmPulseSource）：全端统一、无需原生 FFT。
///
/// 规格 E2 要点：
///   · 全平台统一装饰性律动：按播放状态（播放/暂停）、节拍与音量包络驱动，
///     柱状/波形随播放节奏起伏跳动，**不采集当前播放音频**；
///   · 上层统一接口 + Canvas 渲染，平台无需原生实现；
///   · 只读：不得反向影响播放；未来 K 歌/录音功能再单独评估麦克风权限。
abstract class RhythmPulseSource {
  /// 当前是否可用（总开关开启且有播放状态数据）。
  bool get available;

  /// 订阅律动帧流；不可用时返回 null（UI 回落平滑滑块）。
  Stream<RhythmFrame>? get frames;
}

/// 动效级别（MotionLevel）：全局降级开关（规格 E5，兼顾弱机与无障碍）。
enum MotionLevel {
  /// 完整动效
  full,

  /// 减弱动效（保留必要过渡，去掉装饰性动画）
  reduced,

  /// 关闭动效（直接切换，无动画）
  off,
}

/// 页面转场类型（PageTransitionKind）。
enum PageTransitionKind {
  /// 跟随平台默认（iOS 侧滑返回、Android 默认）
  platform,

  /// 水平滑动
  slide,

  /// 淡入淡出
  fade,

  /// 缩放
  scale,

  /// 共享元素（封面从列表飞入播放页）
  sharedElementCover,
}

/// 动效设置（MotionSettings）：挂在设置状态层持久化。
class MotionSettings {
  const MotionSettings({
    this.level = MotionLevel.full,
    this.progressStyle = ProgressBarStyle.smoothSlider,
    this.progressParams = const ProgressStyleParams(),
    this.pageTransition = PageTransitionKind.platform,
    this.buttonFeedback = true,
    this.heartPop = true,
    this.listStagger = true,
    this.deleteSlide = true,
    this.skeletonShimmer = true,
    this.coverBreathing = true,
    this.sharedElementTransitions = true,
  });

  /// 全局动效级别（默认完整）。
  /// 调参影响：reduced/off 会同时关闭下述所有装饰动画，
  /// 但**不影响功能**（播放、切页、点按都照常）。
  final MotionLevel level;

  /// 进度条形态（默认平滑滑块）。
  final ProgressBarStyle progressStyle;

  /// 进度条参数。
  final ProgressStyleParams progressParams;

  /// 页面转场类型。
  final PageTransitionKind pageTransition;

  /// 按钮按压缩放/涟漪。
  final bool buttonFeedback;

  /// 收藏爱心弹出。
  final bool heartPop;

  /// 列表交错进入。
  final bool listStagger;

  /// 删除条目位移。
  final bool deleteSlide;

  /// 骨架屏微光占位。
  final bool skeletonShimmer;

  /// 播放中封面呼吸/律动光圈。
  final bool coverBreathing;

  /// 共享元素转场（封面列表 → 播放页）。
  final bool sharedElementTransitions;

  /// 实际应渲染的进度条形态（规格 E1：动效总开关关闭时**退回静态进度条**）。
  ///
  /// 规则：
  ///   · off → 一律平滑滑块（静态，无动画）；
  ///   · reduced → 若当前选了炫酷组形态，回落到平滑滑块（只保留克制的基础动效）；
  ///   · full → 用户选择原样生效。
  ProgressBarStyle get effectiveProgressStyle {
    switch (level) {
      case MotionLevel.off:
        return ProgressBarStyle.smoothSlider;
      case MotionLevel.reduced:
        return ProgressStyleParams.groupFor(progressStyle) ==
                ProgressBarGroup.fancy
            ? ProgressBarStyle.smoothSlider
            : progressStyle;
      case MotionLevel.full:
        return progressStyle;
    }
  }

  /// 某项装饰动画是否应当播放（统一受全局级别约束）。
  ///
  /// 参数 [featureEnabled]：该动画自身的开关。
  /// 规则：全局 off → 一律不播；reduced → 只保留"必要"动画（由调用方决定哪些算必要）。
  bool shouldAnimate(bool featureEnabled, {bool essential = false}) {
    if (level == MotionLevel.off) return false;
    if (level == MotionLevel.reduced) return essential && featureEnabled;
    return featureEnabled;
  }

  MotionSettings copyWith({
    MotionLevel? level,
    ProgressBarStyle? progressStyle,
    ProgressStyleParams? progressParams,
    PageTransitionKind? pageTransition,
    bool? buttonFeedback,
    bool? heartPop,
    bool? listStagger,
    bool? deleteSlide,
    bool? skeletonShimmer,
    bool? coverBreathing,
    bool? sharedElementTransitions,
  }) {
    return MotionSettings(
      level: level ?? this.level,
      progressStyle: progressStyle ?? this.progressStyle,
      progressParams: progressParams ?? this.progressParams,
      pageTransition: pageTransition ?? this.pageTransition,
      buttonFeedback: buttonFeedback ?? this.buttonFeedback,
      heartPop: heartPop ?? this.heartPop,
      listStagger: listStagger ?? this.listStagger,
      deleteSlide: deleteSlide ?? this.deleteSlide,
      skeletonShimmer: skeletonShimmer ?? this.skeletonShimmer,
      coverBreathing: coverBreathing ?? this.coverBreathing,
      sharedElementTransitions:
          sharedElementTransitions ?? this.sharedElementTransitions,
    );
  }
}

/// 沉浸式歌词的控件可见性（ImmersiveLyricsVisibility）。
///
/// 状态机（规格 F1）：
///   进入页面 → 隐藏全部信息与系统栏，只留歌词与动效进度条；
///   点任意位置 → 控件显示；再点 → 再隐藏（来回切换）；
///   隐藏后**不留任何呼出热区**（没有常驻小浮标/边缘热区，唯一交互是整页点按）。
enum ImmersiveLyricsVisibility {
  /// 控件可见（此时可退出、可切歌）
  controlsVisible,

  /// 控件隐藏（沉浸状态）
  controlsHidden,
}

/// 沉浸式歌词运行态（ImmersiveLyricsState）：**瞬时状态**，不持久化。
class ImmersiveLyricsState {
  const ImmersiveLyricsState({
    this.visibility = ImmersiveLyricsVisibility.controlsHidden,
    this.hideSystemBars = true,
    this.lastInteractionAt,
  });

  /// 控件可见性（默认进入即隐藏，符合"沉浸"预期）。
  final ImmersiveLyricsVisibility visibility;

  /// 是否隐藏系统状态栏/导航栏（全屏沉浸）。
  final bool hideSystemBars;

  /// 上次交互时间（用于"3 秒无操作自动隐藏"这类行为，实装时用）。
  final DateTime? lastInteractionAt;

  /// 控件当前是否可见。
  bool get isControlsVisible =>
      visibility == ImmersiveLyricsVisibility.controlsVisible;

  /// 点击任意位置时切换显隐（返回新状态，不改原对象）。
  ImmersiveLyricsState toggled({DateTime? now}) {
    return ImmersiveLyricsState(
      visibility: isControlsVisible
          ? ImmersiveLyricsVisibility.controlsHidden
          : ImmersiveLyricsVisibility.controlsVisible,
      hideSystemBars: hideSystemBars,
      lastInteractionAt: now ?? DateTime.now(),
    );
  }
}

/// 光斑雾化参数（AmbientSpotConfig）：规格 F2 中间层条件光斑。
///
/// 条件（写死在参数结构里，避免 UI 各处判断不一致）：
///   中间层不透明度 > [minFrostedOpacity] 时才显示光斑；
///   ≤ 30% 不显示（此时毛玻璃太薄，光斑会露馅、变脏）。
class AmbientSpotConfig {
  const AmbientSpotConfig({
    this.enabled = true,
    this.minFrostedOpacity = 0.30,
    this.spotCount = 4,
    this.minRadiusRatio = 0.35,
    this.maxRadiusRatio = 0.85,
    this.driftSpeed = 0.02,
    this.opacity = 0.35,
    this.seed = 20260101,
  });

  /// 用户是否开启光斑效果（还要同时满足透明度条件才真正显示）。
  final bool enabled;

  /// 触发光斑所需的最小毛玻璃不透明度。默认 0.30（即"大于 30%"）。
  /// 调参影响：调低会让薄毛玻璃也出现光斑（更花）；调高只在厚毛玻璃时出现（更干净）。
  final double minFrostedOpacity;

  /// 光斑数量（建议 3–6；过多会显得杂乱）。
  final int spotCount;

  /// 最小半径（相对屏幕短边比例）。默认 0.35。
  final double minRadiusRatio;

  /// 最大半径（相对屏幕短边比例）。默认 0.85。
  final double maxRadiusRatio;

  /// 漂移速度（相对屏幕/秒）。默认 0.02（很慢，避免分散注意力）。
  /// 调参影响：>0.06 会明显移动，适合动态背景，但功耗上升。
  final double driftSpeed;

  /// 光斑整体透明度（0–1）。
  final double opacity;

  /// 随机种子（固定种子保证每次布局一致，不会每次启动都重新洗牌）。
  final int seed;

  /// 给定当前毛玻璃不透明度，判断光斑是否应当显示。
  ///
  /// 参数 [frostedOpacity]：中间层当前不透明度（0–1）。
  bool shouldRender(double frostedOpacity) =>
      enabled && frostedOpacity > minFrostedOpacity;

  AmbientSpotConfig copyWith({
    bool? enabled,
    double? minFrostedOpacity,
    int? spotCount,
    double? minRadiusRatio,
    double? maxRadiusRatio,
    double? driftSpeed,
    double? opacity,
    int? seed,
  }) {
    return AmbientSpotConfig(
      enabled: enabled ?? this.enabled,
      minFrostedOpacity: minFrostedOpacity ?? this.minFrostedOpacity,
      spotCount: spotCount ?? this.spotCount,
      minRadiusRatio: minRadiusRatio ?? this.minRadiusRatio,
      maxRadiusRatio: maxRadiusRatio ?? this.maxRadiusRatio,
      driftSpeed: driftSpeed ?? this.driftSpeed,
      opacity: opacity ?? this.opacity,
      seed: seed ?? this.seed,
    );
  }
}

/// 单个光斑的布局（AmbientSpot）：由参数 + 种子生成的静态布局数据。
///
/// 说明：这里只存"在哪、多大、相位"，不存动画对象；
/// 渲染层用相位 + 时间计算位置（无状态、可重放）。
class AmbientSpot {
  const AmbientSpot({
    required this.centerXRatio,
    required this.centerYRatio,
    required this.radiusRatio,
    required this.phase,
    required this.colorArgb,
  });

  /// 圆心 X（相对屏幕宽度 0–1）。
  final double centerXRatio;

  /// 圆心 Y（相对屏幕高度 0–1）。
  final double centerYRatio;

  /// 半径（相对屏幕短边）。
  final double radiusRatio;

  /// 漂移相位（0–2π；渲染层按时间推进）。
  final double phase;

  /// 光斑颜色（取自动态取色主/次色，ARGB）。
  final int colorArgb;
}

// ─────────────────────────────────────────────────────────────────────────────
// 防烧屏（D11 · 静置防残影）
// ─────────────────────────────────────────────────────────────────────────────
//
// 为什么需要：OLED 屏幕长时间显示同一静态画面时，固定位置的像素老化程度不同，
// 会留下"残影/烧屏"（如常驻的底部导航图标、迷你播放条、歌词控件、封面边缘）。
// 做法（规格 D17，两招并用）：
//   ① **静置 10 分钟无操作后**，让常驻元素的绘制位置做极小幅度缓慢位移微漂
//      （默认 ±2px、45 秒一轮），让像素老化分布均匀，肉眼几乎察觉不到；
//   ② **反色轮换**辅助防残影（周期性反相显示），反色时必须保证
//      文字与控件仍清晰可见（安全对比度参数位见 [invertSafeContrastRatio]）。
//
// 与"动效"的关系：
//   · 它不是装饰动画，而是保护性行为 —— 所以**独立开关**，且默认开启；
//   · 动效总开关（MotionLevel.off）关闭装饰动画时，微漂**默认仍保留**
//     （see [BurnInGuardConfig.keepWhenMotionOff]），否则"关了动效 = 更容易烧屏"。
//
// 本阶段边界（规格十七）：
//   只给开关、参数结构位与纯计算函数（[BurnInDriftCalculator]）；
//   **不创建 AnimationController / Ticker，不做任何实际位移**——渲染层在 UI 适配阶段调用。

/// 防烧屏微漂配置（BurnInGuardConfig；持久化键 SettingsKeys.burnInGuard）。
///
/// 仅管理"要不要漂、漂多大、多久漂一轮、静置多久算静置"四件事；
/// 具体哪些元素参与漂移由渲染层决定（见下方"生效范围"注释）。
class BurnInGuardConfig {
  const BurnInGuardConfig({
    this.enabled = true,
    this.idleTriggerSeconds = 600,
    this.driftAmplitudePx = 2.0,
    this.driftPeriodSeconds = 45,
    this.keepWhenMotionOff = true,
    this.invertRotationEnabled = true,
    this.invertRotationMinutes = 30,
    this.invertSafeContrastRatio = 4.5,
  });

  /// 总开关。默认 **true**（保护性行为，默认开启；规格 D17）。
  /// 调参影响：false 时完全不漂也不反色（省电、适合 LCD 屏），
  /// OLED 长期静态画面有残影风险。
  final bool enabled;

  /// 静置多久（秒）后开始微漂。默认 **600 秒（10 分钟）**（规格 D17：静置 10 分钟触发）。
  /// 调参影响：调小更早开始漂（更护屏，但正常阅读时也可能看到轻微移动）；
  /// 调大只在真正长时间挂机时才漂。
  final int idleTriggerSeconds;

  /// 微漂幅度（px，相对基准位置的最大偏移）。默认 2.0（规格 D17：幅度小）。
  /// 调参影响：1–3px 肉眼几乎无感且足够打散残影；>4px 会被看出"画面在动"，
  /// 且可能让控件边缘与背板错位（背板若与图标一起漂则无此问题）。
  final double driftAmplitudePx;

  /// 漂移周期（秒，走完一个完整回环的时间）。默认 45 秒（规格 D17：周期正常）。
  /// 调参影响：越短漂得越"快"（越容易被察觉）；45–90 秒最自然；
  /// 过短（<20s）反而像抖动，观感差且增加重绘。
  final int driftPeriodSeconds;

  /// 动效总开关关闭（[MotionLevel.off]）时是否仍保留微漂。默认 **true**（规格 E5：
  /// 防烧屏属保护性功能，动效总开关关闭时仍保留，不随一般动效关闭）。
  final bool keepWhenMotionOff;

  /// 是否启用**反色轮换**辅助防残影（规格 D17：与微漂并用）。
  /// 默认 true；反色时必须保证文字与控件仍清晰可见（见 [invertSafeContrastRatio]）。
  final bool invertRotationEnabled;

  /// 反色轮换间隔（分钟）。默认 30；调参影响：过短会频繁闪变（易晕），建议 ≥ 10。
  final int invertRotationMinutes;

  /// 反色时的**安全对比度下限**（文字/控件与背景的对比度比值）。默认 4.5
  /// （WCAG AA 正文标准）。低于该值的反色方案必须放弃或调整，
  /// 判断可复用 核心层/工具/对比色工具.dart 的对比度计算。
  final double invertSafeContrastRatio;

  // ── 参数合法范围（写入时由 [sanitized] 夹紧，UI 滑杆也按此设范围） ──

  /// 静置触发时长下限（秒）：太短会在正常阅读时就开始漂（1 分钟）。
  static const int minIdleSeconds = 60;

  /// 静置触发时长上限（秒）：1 小时（规格默认值 10 分钟在区间中段）。
  static const int maxIdleSeconds = 3600;

  /// 反色轮换间隔下限（分钟）：低于 10 分钟闪变过频。
  static const int minInvertRotationMinutes = 10;

  /// 反色轮换间隔上限（分钟）：超过 240 分钟基本等于不轮换。
  static const int maxInvertRotationMinutes = 240;

  /// 安全对比度合法下限（规格：反色须保证文字与控件清晰可见）。
  static const double minSafeContrastRatio = 3.0;

  /// 微漂幅度下限（px）：0 等于不漂，没有意义，故下限取 0.5。
  static const double minAmplitudePx = 0.5;

  /// 微漂幅度上限（px）：超过 4px 容易被看出来。
  static const double maxAmplitudePx = 4.0;

  /// 漂移周期下限（秒）：低于 20 秒像抖动。
  static const int minPeriodSeconds = 20;

  /// 漂移周期上限（秒）：3 分钟，再长就等于"几乎不动"。
  static const int maxPeriodSeconds = 180;

  /// 当前是否已经在静置阈值之外（可以开始漂）。
  ///
  /// 参数 [idle]：距最后一次用户交互（点击/滑动/按键）经过的时长。
  bool isIdleEnough(Duration idle) =>
      idle.inMilliseconds >= idleTriggerSeconds * 1000;

  /// 在给定动效级别下，微漂是否应当运行。
  ///
  /// 这是"唯一判断点"：渲染层不要自己写 `if (motionOff && ...)`，
  /// 否则各页面会出现"有的地方关了动效还在漂、有的地方不漂"的不一致。
  bool shouldRun(MotionLevel level) {
    if (!enabled) return false;
    if (level == MotionLevel.off) return keepWhenMotionOff;
    return true;
  }

  /// 便捷入口：直接算某一静置时长下的偏移（等价于调用 [BurnInDriftCalculator]）。
  BurnInDrift driftFor(Duration idle) =>
      BurnInDriftCalculator.compute(this, idle);

  /// 某个反色方案的对比度是否达标（规格 D17：反色须保证文字控件清晰可见）。
  ///
  /// 参数 [contrastRatio]：由 对比色工具.dart 计算出的文字/背景对比度比值。
  bool isInvertContrastSafe(double contrastRatio) =>
      contrastRatio >= invertSafeContrastRatio &&
      contrastRatio >= minSafeContrastRatio;

  /// 返回夹紧后的配置（越界值收敛到合法范围；持久化前必须调用）。
  BurnInGuardConfig sanitized() {
    return BurnInGuardConfig(
      enabled: enabled,
      idleTriggerSeconds:
          idleTriggerSeconds.clamp(minIdleSeconds, maxIdleSeconds),
      driftAmplitudePx:
          driftAmplitudePx.clamp(minAmplitudePx, maxAmplitudePx).toDouble(),
      driftPeriodSeconds:
          driftPeriodSeconds.clamp(minPeriodSeconds, maxPeriodSeconds),
      keepWhenMotionOff: keepWhenMotionOff,
      invertRotationEnabled: invertRotationEnabled,
      invertRotationMinutes: invertRotationMinutes
          .clamp(minInvertRotationMinutes, maxInvertRotationMinutes),
      invertSafeContrastRatio: invertSafeContrastRatio < minSafeContrastRatio
          ? minSafeContrastRatio
          : invertSafeContrastRatio,
    );
  }

  BurnInGuardConfig copyWith({
    bool? enabled,
    int? idleTriggerSeconds,
    double? driftAmplitudePx,
    int? driftPeriodSeconds,
    bool? keepWhenMotionOff,
    bool? invertRotationEnabled,
    int? invertRotationMinutes,
    double? invertSafeContrastRatio,
  }) {
    return BurnInGuardConfig(
      enabled: enabled ?? this.enabled,
      idleTriggerSeconds: idleTriggerSeconds ?? this.idleTriggerSeconds,
      driftAmplitudePx: driftAmplitudePx ?? this.driftAmplitudePx,
      driftPeriodSeconds: driftPeriodSeconds ?? this.driftPeriodSeconds,
      keepWhenMotionOff: keepWhenMotionOff ?? this.keepWhenMotionOff,
      invertRotationEnabled:
          invertRotationEnabled ?? this.invertRotationEnabled,
      invertRotationMinutes:
          invertRotationMinutes ?? this.invertRotationMinutes,
      invertSafeContrastRatio:
          invertSafeContrastRatio ?? this.invertSafeContrastRatio,
    );
  }
}

/// 一次微漂的偏移量（BurnInDrift）：相对基准位置的 px 偏移。
///
/// 只描述"往哪偏多少"，不描述"怎么动"：渲染层把它加在基准位置上即可
/// （`Transform.translate(offset: Offset(dx, dy))`），**基准布局本身不变**。
class BurnInDrift {
  const BurnInDrift(this.dx, this.dy);

  /// 不偏移（未开启、未到静置阈值时的返回值）。
  static const BurnInDrift zero = BurnInDrift(0, 0);

  /// 水平偏移（px，正为右）。
  final double dx;

  /// 垂直偏移（px，正为下）。
  final double dy;

  /// 是否为零偏移（渲染层可用于跳过 Transform，省一层合成）。
  bool get isZero => dx == 0 && dy == 0;

  @override
  String toString() =>
      'BurnInDrift(dx: ${dx.toStringAsFixed(2)}, dy: ${dy.toStringAsFixed(2)})';
}

/// 微漂计算器（BurnInDriftCalculator）：纯函数，无状态、无随机、可单元测试。
///
/// 数学形式（两条不同频率的正弦叠加 → 李萨如曲线）：
///   t = 静置时长 - 触发阈值（秒）
///   dx = A · sin(2π·t / T)
///   dy = A · sin(2π·t / T · 0.618 + π/3)
/// 为什么不用固定圆：
///   · 单圆轨迹会让元素沿同一路径反复走，某些像素仍可能长期被"反复点亮"；
///   · 0.618（近似黄金比）+ 相位差让轨迹不闭合、不重复，覆盖更多位置；
///   · 双轴频率不成整数比时，轨迹分布更均匀，护屏效果更好且观感是"轻微呼吸"。
///
/// 为什么是纯函数而不是 AnimationController：
///   ① 可测试（同输入必得同输出，无需等真实时间）；
///   ② 渲染层可用任意时钟驱动（页面不可见时停表，不耗电）；
///   ③ 状态层不需要持有动画对象，避免"关页面还在跑"的泄漏。
class BurnInDriftCalculator {
  const BurnInDriftCalculator._();

  /// 纵向频率相对横向的比值（0.618 ≈ 黄金比，保证轨迹不闭合）。
  static const double verticalFrequencyRatio = 0.618;

  /// 纵向相位差（弧度）：避免两轴同时过零点（那样会走成一条斜线）。
  static const double verticalPhase = 1.0471975511965976; // π/3

  /// 计算偏移。
  ///
  /// 参数 [config]：微漂配置（关闭时直接返回 [BurnInDrift.zero]）。
  /// 参数 [idle]：距最后一次用户交互经过的时长；未达 `idleTriggerSeconds` 返回零偏移。
  static BurnInDrift compute(BurnInGuardConfig config, Duration idle) {
    // 关掉开关 → 永不偏移（省电优先，且不打扰）。
    if (!config.enabled) return BurnInDrift.zero;

    // 还没静置够久 → 不动。否则用户正在看屏幕时会觉得"界面在飘"。
    if (!config.isIdleEnough(idle)) return BurnInDrift.zero;

    // 进入漂移阶段后的时间（秒）。从这里开始算相位，保证切换瞬间从 0 开始（无跳变）。
    final double t =
        (idle.inMilliseconds - config.idleTriggerSeconds * 1000) / 1000.0;

    // 角频率：一个周期 T 走 2π。
    final double omega = 2 * 3.141592653589793 / config.driftPeriodSeconds;
    final double amplitude = config.driftAmplitudePx;

    return BurnInDrift(
      amplitude * math.sin(omega * t),
      amplitude * math.sin(omega * verticalFrequencyRatio * t + verticalPhase),
    );
  }
}
