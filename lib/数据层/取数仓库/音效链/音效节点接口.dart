// 数据层/取数仓库/音效链：音效节点抽象接口（EffectNode）。
//
// 规格依据（第十一节）：
//   - 在播放器与输出之间建可串联的"音效链"空骨架，
//     信号流向：音源 → 音效节点链 → 输出；
//   - 默认旁路直通，未启用不改原声；
//   - 定义节点抽象接口：启用开关、参数值结构、参数读写、节点顺序可配、预设存取；
//   - 参数由设置状态层统一管理并持久化，UI 只经状态层调用；
//   - **本阶段不实现任何算法、不引入 DSP 库**；引擎按平台分别接（安卓先落地）。
//
// 为什么要"参数规格"而不是裸 Map：
//   UI 适配阶段要按参数自动生成滑杆（范围、默认值、单位都来自规格），
//   避免每个页面各写一套魔法数字；改范围只改这里，所有页面同步生效。

import '../../../核心层/多语言/多语言服务.dart';
import '../../数据模型/均衡器模型.dart';

/// 音效节点类型（EffectNodeType）：预留位，本阶段全部未实现。
///
/// 调参影响：新增类型时在此扩枚举 + 在 [EffectNodeSpecs.specFor] 补参数规格
/// + 在 [EffectNodePlatformSupport] 补平台能力，设置页会自动出现对应可调项；
/// 不需要改音效链本体与播放器状态层。
enum EffectNodeType {
  /// 十二段图形 EQ：按频段增益（通常是链上第一个节点，见 [EqBands]）。
  multiBandEqualizer,

  /// 低音增强：提升低频量感。
  bassBoost,

  /// 高音增强：提升高频明亮度。
  trebleBoost,

  /// 3D / 立体声扩展：加宽声场。
  stereo3D,

  /// 混响：模拟空间残响（房间/厅堂，干湿比）。
  reverb,

  /// 回声：延时反馈。
  echo,

  /// 响度压缩：压平动态，避免小音量听不清。
  loudnessCompressor,

  /// 限幅器：输出峰值限制，防止削波爆音（建议放链尾）。
  limiter,

  /// 输出增益：主音量增益补偿（纯电平调整，不做频率处理）。
  outputGain,

  /// 增幅（系统响度增强，v0.11.0）：Android `LoudnessEnhancer`，
  /// 在**解码后、输出前**整体抬电平。和"输出增益"的区别是：
  /// 输出增益走 EQ 的预增益（受均衡器段数限制），增幅是系统级真增益，
  /// 小音量听不清时最有用，但抬太多会削波（所以上限 15dB 且建议配限幅）。
  loudnessEnhancer,

  /// ReplayGain 响度归一：按曲目/专辑增益拉平音量（复用本链）。
  replayGain,

  /// 卷积混响（v0.13.0，mpv afir）：加载 IR WAV 脉冲做真卷积，
  /// 内置 3 个自研合成 IR（免版税），支持用户自导入，干湿比可调。
  convReverb,

  /// 耳机交叉馈音（v0.13.0，mpv crossfeed）：把左/右声道按强度互相
  /// 混入，模拟扬声器听感；与立体声扩展二选一（互斥，UI 有提示）。
  crossfeed,

  /// 立体声加宽（v0.13.0，mpv stereowiden）：延时反馈加宽声场；
  /// 与 crossfeed 二选一（互斥）。
  stereoWiden,

  /// 高通滤波（v0.13.0，mpv highpass）：截止频率以下被滤除。
  highPass,

  /// 低通滤波（v0.13.0，mpv lowpass）：截止频率以上被滤除。
  lowPass,

  /// 播放淡入淡出（v0.13.0，mpv afade）：起播软起、停播软落，时长可调。
  fadeInOut,
}

/// 单个可调参数的定义（EffectParameterSpec）。
///
/// 用途：UI 生成控件、校验写入值、设置页显示范围提示。
class EffectParameterSpec {
  EffectParameterSpec({
    required this.key,
    required this.label,
    required this.min,
    required this.max,
    required this.defaultValue,
    this.unit = '',
    this.step = 1.0,
  });

  /// 参数键名（持久化键；同一节点类型内唯一，不可随意改名否则旧配置失效）。
  final String key;

  /// 显示名称（中文，直接展示）。
  final String label;

  /// 允许的最小值（写入时会被夹紧到该范围内）。
  final double min;

  /// 允许的最大值（写入时会被夹紧到该范围内）。
  final double max;

  /// 默认值（新建节点时的初始值，也是"恢复默认"的目标值）。
  final double defaultValue;

  /// 单位后缀（如 'dB'、'%'、'ms'）；空串表示无量纲。
  final String unit;

  /// 滑杆步进（UI 拖动粒度）。调小更精细但操作次数多；默认 1.0。
  final double step;

  /// 把任意输入夹紧到 [min, max]（非法值不会写入链，避免把音量/增益搞炸）。
  double clamp(double value) => value < min ? min : (value > max ? max : value);
}

/// 节点类型规格（EffectNodeSpec）：某类型有哪些参数、默认是否启用。
class EffectNodeSpec {
  const EffectNodeSpec({
    required this.type,
    required this.displayName,
    required this.parameters,
    this.defaultEnabled = false,
    this.supportsPresets = false,
  });

  /// 节点类型。
  final EffectNodeType type;

  /// 显示名称（设置页/音效页展示）。
  final String displayName;

  /// 该类型的参数清单（顺序即 UI 展示顺序）。
  final List<EffectParameterSpec> parameters;

  /// 新节点默认是否启用。
  /// 默认 false：符合"未启用不改原声"，用户显式打开才生效。
  final bool defaultEnabled;

  /// 该节点是否支持预设（目前只有 12 段 EQ 支持，见 EqPreset）。
  final bool supportsPresets;

  /// 按参数键取规格；不存在返回 null（调用方应跳过该参数而不是崩溃）。
  EffectParameterSpec? parameterOf(String key) {
    for (final spec in parameters) {
      if (spec.key == key) return spec;
    }
    return null;
  }
}

/// 各节点类型的参数规格表（EffectNodeSpecs）。
///
/// 说明：以下数值是**占位默认值**，不代表已调好的听感；
/// 实装 DSP 时按实际算法再校准（改这里即可，UI 自动跟随）。
class EffectNodeSpecs {
  const EffectNodeSpecs._();

  /// 12 段 EQ 的参数规格：**直接由 [EqBands] 生成**，保证"频段定义"与"UI 参数"永远一致。
  ///
  /// 为什么用 static final 而不是 const：
  ///   参数列表需要按 EqBands.all 逐条构造（运行时生成），const 无法表达。
  static final EffectNodeSpec equalizerSpec = EffectNodeSpec(
    type: EffectNodeType.multiBandEqualizer,
    displayName: t('十二段均衡器'),
    supportsPresets: true,
    parameters: <EffectParameterSpec>[
      // 预增益：整体电平补偿（负值腾出削波余量）。
      EffectParameterSpec(
        key: 'preampDb',
        label: t('预增益'),
        min: -12,
        max: 12,
        defaultValue: 0,
        unit: 'dB',
        step: 0.5,
      ),
      // 12 个频段：键名固定为 band1..band12（1 起），与 EqBands 下标 +1 对应。
      for (final band in EqBands.all)
        EffectParameterSpec(
          key: 'band${band.index + 1}',
          label: '${band.label}Hz',
          min: band.minGainDb,
          max: band.maxGainDb,
          defaultValue: band.defaultGainDb,
          unit: 'dB',
          step: 0.5,
        ),
    ],
  );

  /// 按类型取规格；未知类型返回 null（调用方应跳过该节点而不是崩溃）。
  static EffectNodeSpec? specFor(EffectNodeType type) {
    switch (type) {
      case EffectNodeType.multiBandEqualizer:
        return equalizerSpec;
      case EffectNodeType.bassBoost:
        return EffectNodeSpec(
          type: EffectNodeType.bassBoost,
          displayName: t('低音增强'),
          parameters: [
            EffectParameterSpec(
                key: 'strength',
                label: t('强度'),
                min: 0,
                max: 100,
                // v0.16.2：默认 0 导致"打开低音增强却没变化"，看起来像假开关。
                defaultValue: 40,
                unit: '%'),
          ],
        );
      case EffectNodeType.trebleBoost:
        return EffectNodeSpec(
          type: EffectNodeType.trebleBoost,
          displayName: t('高音增强'),
          parameters: [
            EffectParameterSpec(
                key: 'strength',
                label: t('强度'),
                min: 0,
                max: 100,
                // 默认 30%：打开即有明显高音变化（仍可由用户调到 0）。
                defaultValue: 30,
                unit: '%'),
          ],
        );
      case EffectNodeType.stereo3D:
        return EffectNodeSpec(
          type: EffectNodeType.stereo3D,
          displayName: t('3D 立体声扩展'),
          parameters: [
            EffectParameterSpec(
                key: 'width',
                label: t('声场宽度'),
                min: 0,
                max: 100,
                defaultValue: 0,
                unit: '%'),
          ],
        );
      case EffectNodeType.reverb:
        return EffectNodeSpec(
          type: EffectNodeType.reverb,
          displayName: t('混响'),
          parameters: [
            EffectParameterSpec(
                key: 'roomSize',
                label: t('空间大小'),
                min: 0,
                max: 100,
                defaultValue: 30,
                unit: '%'),
            EffectParameterSpec(
                key: 'damping',
                label: t('高频衰减'),
                min: 0,
                max: 100,
                defaultValue: 50,
                unit: '%'),
            // 干湿比：0 = 全干（原声），100 = 全湿（只有混响）。
            EffectParameterSpec(
                key: 'wet',
                label: t('干湿比'),
                min: 0,
                max: 100,
                defaultValue: 25,
                unit: '%'),
          ],
        );
      case EffectNodeType.echo:
        return EffectNodeSpec(
          type: EffectNodeType.echo,
          displayName: t('回声'),
          parameters: [
            EffectParameterSpec(
                key: 'delayMs',
                label: t('延时'),
                min: 20,
                max: 1000,
                defaultValue: 200,
                unit: 'ms'),
            EffectParameterSpec(
                key: 'feedback',
                label: t('反馈量'),
                min: 0,
                max: 90,
                defaultValue: 30,
                unit: '%'),
            // 回声电平：避免叠加后整体音量被抬高。
            EffectParameterSpec(
                key: 'level',
                label: t('回声电平'),
                min: 0,
                max: 100,
                defaultValue: 40,
                unit: '%'),
          ],
        );
      case EffectNodeType.loudnessCompressor:
        return EffectNodeSpec(
          type: EffectNodeType.loudnessCompressor,
          displayName: t('响度压缩'),
          parameters: [
            EffectParameterSpec(
                key: 'threshold',
                label: t('阈值'),
                min: -40,
                max: 0,
                defaultValue: -20,
                unit: 'dB'),
            EffectParameterSpec(
                key: 'ratio',
                label: t('压缩比'),
                min: 1,
                max: 20,
                defaultValue: 4,
                unit: ':1'),
            // 攻击/释放：控制压缩的跟随速度（占位值）。
            EffectParameterSpec(
                key: 'attackMs',
                label: t('攻击'),
                min: 1,
                max: 200,
                defaultValue: 10,
                unit: 'ms'),
            EffectParameterSpec(
                key: 'releaseMs',
                label: t('释放'),
                min: 20,
                max: 1000,
                defaultValue: 150,
                unit: 'ms'),
          ],
        );
      case EffectNodeType.limiter:
        return EffectNodeSpec(
          type: EffectNodeType.limiter,
          displayName: t('限幅器'),
          parameters: [
            // 输出上限：0dBFS 为数字满刻度，越低越安全但整体越轻。
            EffectParameterSpec(
                key: 'ceilingDb',
                label: t('输出上限'),
                min: -6,
                max: 0,
                defaultValue: -0.3,
                unit: 'dB',
                step: 0.1),
          ],
        );
      case EffectNodeType.outputGain:
        return EffectNodeSpec(
          type: EffectNodeType.outputGain,
          displayName: t('输出增益'),
          parameters: [
            EffectParameterSpec(
                key: 'gainDb',
                label: t('增益'),
                min: -24,
                max: 12,
                defaultValue: 0,
                unit: 'dB',
                step: 0.5),
          ],
        );
      case EffectNodeType.loudnessEnhancer:
        return EffectNodeSpec(
          type: EffectNodeType.loudnessEnhancer,
          displayName: t('增幅（响度增强）'),
          defaultEnabled: true,
          parameters: [
            EffectParameterSpec(
                key: 'targetGainDb',
                label: t('增益'),
                min: 0,
                max: 15,
                defaultValue: 4,
                unit: 'dB',
                step: 0.5),
          ],
        );
      case EffectNodeType.replayGain:
        return EffectNodeSpec(
          type: EffectNodeType.replayGain,
          displayName: t('响度归一（ReplayGain）'),
          parameters: [
            // 目标响度：常见 -18（流媒体近似）或 -14；本项目以 dB 近似占位。
            EffectParameterSpec(
                key: 'targetDb',
                label: t('目标响度'),
                min: -24,
                max: -8,
                defaultValue: -18,
                unit: 'dB'),
            // 预放大：整体再抬一点（需配合限幅器）。
            EffectParameterSpec(
                key: 'preampDb',
                label: t('预放大'),
                min: -12,
                max: 12,
                defaultValue: 0,
                unit: 'dB',
                step: 0.5),
          ],
        );
      case EffectNodeType.convReverb:
        return EffectNodeSpec(
          type: EffectNodeType.convReverb,
          displayName: t('卷积混响（IR 脉冲）'),
          parameters: [
            // IR 选择：0–2 为内置（小房间/音乐厅/金属板），≥1000 为用户自导入序号。
            EffectParameterSpec(
                key: 'irIndex',
                label: t('脉冲样本'),
                min: 0,
                max: 1002,
                defaultValue: 1,
                step: 1),
            // 干湿比：0 = 全干（原声），100 = 全湿（只有混响）。
            EffectParameterSpec(
                key: 'wet',
                label: t('干湿比'),
                min: 0,
                max: 100,
                defaultValue: 30,
                unit: '%'),
          ],
        );
      case EffectNodeType.highPass:
        return EffectNodeSpec(
          type: EffectNodeType.highPass,
          displayName: t('高通滤波'),
          parameters: [
            EffectParameterSpec(
                key: 'frequency',
                label: t('截止频率'),
                min: 10,
                max: 20000,
                defaultValue: 0,
                unit: 'Hz',
                step: 10),
          ],
        );
      case EffectNodeType.lowPass:
        return EffectNodeSpec(
          type: EffectNodeType.lowPass,
          displayName: t('低通滤波'),
          parameters: [
            EffectParameterSpec(
                key: 'frequency',
                label: t('截止频率'),
                min: 10,
                max: 20000,
                defaultValue: 20000,
                unit: 'Hz',
                step: 10),
          ],
        );
      case EffectNodeType.fadeInOut:
        return EffectNodeSpec(
          type: EffectNodeType.fadeInOut,
          displayName: t('播放淡入淡出'),
          parameters: [
            EffectParameterSpec(
                key: 'fadeInMs',
                label: t('淡入时长'),
                min: 0,
                max: 5000,
                defaultValue: 0,
                unit: 'ms',
                step: 100),
            EffectParameterSpec(
                key: 'fadeOutMs',
                label: t('淡出时长'),
                min: 0,
                max: 5000,
                defaultValue: 0,
                unit: 'ms',
                step: 100),
          ],
        );
      case EffectNodeType.stereoWiden:
        return EffectNodeSpec(
          type: EffectNodeType.stereoWiden,
          displayName: t('立体声加宽（Stereowiden）'),
          parameters: [
            EffectParameterSpec(
                key: 'strength',
                label: t('宽度'),
                min: 0,
                max: 100,
                defaultValue: 40,
                unit: '%'),
          ],
        );
      case EffectNodeType.crossfeed:
        return EffectNodeSpec(
          type: EffectNodeType.crossfeed,
          displayName: t('耳机交叉馈音（Crossfeed）'),
          parameters: [
            EffectParameterSpec(
                key: 'strength',
                label: t('强度'),
                min: 0,
                max: 100,
                defaultValue: 30,
                unit: '%'),
          ],
        );
    }
  }
}

/// 节点平台能力（EffectNodePlatformSupport）。
///
/// 规格要求："平台不支持某节点时，该节点在 UI 置灰并提示，不报错、不影响其他节点"。
///
/// v0.13.0 起：播放内核是 libmpv（FFmpeg lavfi 滤镜链），之前 just_audio
/// 时代"只有 Android 能挂 EQ"的边界不复存在——所有节点在所有平台都是真滤镜。
/// （当年标着支持却打不开的"假开关"问题，随内核替换自然消除。）
class EffectNodePlatformSupport {
  const EffectNodePlatformSupport._();

  /// 各平台支持的节点集合（mpv 后端：全部节点全平台可用）。
  static final Map<String, Set<EffectNodeType>> supportedByPlatform =
      <String, Set<EffectNodeType>>{
    for (final platform in const ['android', 'ios', 'macos', 'windows', 'linux'])
      platform: Set<EffectNodeType>.of(EffectNodeType.values),
  };

  /// 某平台是否支持某节点（平台未知时返回 false，UI 应置灰）。
  static bool isSupported(String platformKey, EffectNodeType type) {
    final set = supportedByPlatform[platformKey];
    if (set == null) return false;
    return set.contains(type);
  }

  /// 不支持时的提示文案（mpv 后端下一般不会走到；保留兜底）。
  static String unsupportedNote(EffectNodeType type) {
    final name = EffectNodeSpecs.specFor(type)?.displayName ?? t('该音效');
    return t('当前播放内核不支持"{0}"。').replaceAll('{0}', name);
  }
}

/// 音效节点抽象接口（EffectNode）。
///
/// 实现约定（实装时）：
/// 1. 节点只处理"音频样本 → 音频样本"，不碰播放控制、不碰 UI、不碰数据库；
/// 2. 参数读写只经 [setParameter]（内部夹紧 + 通知音频线程），
///    禁止外部直接改内部字段；
/// 3. 节点必须可安全旁路：[setEnabled] false 时输出必须与输入完全一致（不加任何处理）。
abstract class EffectNode {
  /// 节点实例 ID（链内唯一；用于排序、持久化与 UI 定位）。
  String get nodeId;

  /// 节点类型（决定参数规格与实现类）。
  EffectNodeType get type;

  /// 是否启用（false = 完全旁路，不改原声）。
  bool get enabled;

  /// 当前参数值（键来自 EffectNodeSpecs；缺失键按默认值处理）。
  Map<String, double> get parameters;

  /// 启用/旁路本节点。
  Future<void> setEnabled(bool enabled);

  /// 读取单个参数值；未设置时返回该参数的默认值。
  double readParameter(String key);

  /// 写入单个参数值（实现方必须用 EffectParameterSpec.clamp 夹紧）。
  Future<void> setParameter(String key, double value);
}
