// 数据层/数据模型：十二段图形 EQ 数据模型（规格十一节第 1 条）。
//
// 本文件**只定义数据结构与占位预设清单**，不实现任何滤波算法、
// 不引入 DSP 库、不连真实音频——算法在音效引擎阶段按平台实现。
//
// 为什么把 EQ 独立成文件（而不是塞进 音效节点接口.dart）：
//   音效节点接口描述"链上有哪些节点、每个节点有什么参数"；
//   EQ 还需要频段定义、预设清单、总增益这些**领域数据**，
//   分开放能让"参数规格"与"业务数据"各自演进，互不牵连。

import '../取数仓库/音效链/音效节点接口.dart';
import '../取数仓库/音效链/音效链.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 单个 EQ 频段定义（EqBand）。
///
/// 一个频段 = 一个中心频率 + 一个可调增益范围。
/// 12 段全部是"峰值型（peaking）"频段：只改该频率附近的能量，不影响全频段。
class EqBand {
  const EqBand({
    required this.index,
    required this.centerHz,
    required this.label,
    this.minGainDb = -15.0,
    this.maxGainDb = 15.0,
    this.defaultGainDb = 0.0,
    this.q = 1.0,
  });

  /// 频段序号（0 起；与 [EqSettings.bandGains] 的下标一一对应）。
  /// 注意：序号是持久化约定，**不可重排**，否则用户旧配置的增益会错位到别的频率。
  final int index;

  /// 中心频率（Hz）。
  /// 调参影响：改这里会改变该段实际作用的频率范围；
  /// 只在"重新设计频段划分"时改，且须同步升 [EqBands.layoutVersion] 做配置迁移。
  final double centerHz;

  /// 显示标签（如 '31'、'1k'、'16k'；UI 直接展示，不参与逻辑）。
  final String label;

  /// 该段允许的最小增益（dB）。UI 滑杆下限、写入夹紧都用它。
  final double minGainDb;

  /// 该段允许的最大增益（dB）。UI 滑杆上限、写入夹紧都用它。
  /// 规格十一：**每段增益范围 ±15dB，默认 0**。
  /// 调参影响：±15dB 拉满更容易爆音，实装时必须配合限幅器节点（见音效链）。
  final double maxGainDb;

  /// 默认增益（dB）。0 = 不改变原声，也是"恢复默认"的目标值。
  final double defaultGainDb;

  /// 品质因数（Q）：峰值滤波的带宽参数。
  /// 调参影响：Q 越大作用频带越窄（越"尖"），越小越平滑；1.0 适合 12 段等分。
  /// 本阶段仅作为参数位下发给平台引擎，不在 Dart 侧计算。
  final double q;

  /// 把任意输入夹紧到 [minGainDb, maxGainDb]。
  /// 用途：UI 拖拽、预设应用、旧配置迁移都先过这里，避免非法值把输出搞爆。
  double clampGain(double gainDb) =>
      gainDb < minGainDb ? minGainDb : (gainDb > maxGainDb ? maxGainDb : gainDb);
}

/// 频段布局（EqBands）：固定 12 段的中心频率表。
///
/// 设计说明：
/// - 采用 **ISO 倍频程标准中心频率**：31、62、125、250、500、1k、2k、4k、8k、16k；
/// - 按 1/3 倍频程向两端各补 1 段（25Hz、20kHz）凑足 12 段，
///   **功能阶段再按标准表最终对齐**（规格十一）；
/// - 低频段（25/31/62Hz）主要影响下潜与轰鸣感；
/// - 中频段（250/500/1k/2k）影响人声与乐器主体；
/// - 高频段（4k/8k/16k/20k）影响明亮度与空气感。
class EqBands {
  const EqBands._();

  /// 频段数量（固定 12；测试与 UI 都以此为准，禁止硬编码 12 这个字面量）。
  static const int count = 12;

  /// 布局版本号。频段频率/数量一旦调整必须递增，用于旧配置迁移判断。
  static const String layoutVersion = '1.1';

  /// 12 段定义（顺序即下标，禁止重排）。
  static const List<EqBand> all = <EqBand>[
    EqBand(index: 0, centerHz: 25, label: '25', q: 0.9),
    EqBand(index: 1, centerHz: 31, label: '31', q: 0.9),
    EqBand(index: 2, centerHz: 62, label: '62', q: 1.0),
    EqBand(index: 3, centerHz: 125, label: '125', q: 1.0),
    EqBand(index: 4, centerHz: 250, label: '250', q: 1.0),
    EqBand(index: 5, centerHz: 500, label: '500', q: 1.0),
    EqBand(index: 6, centerHz: 1000, label: '1k', q: 1.0),
    EqBand(index: 7, centerHz: 2000, label: '2k', q: 1.0),
    EqBand(index: 8, centerHz: 4000, label: '4k', q: 1.0),
    EqBand(index: 9, centerHz: 8000, label: '8k', q: 1.0),
    EqBand(index: 10, centerHz: 16000, label: '16k', q: 1.0),
    EqBand(index: 11, centerHz: 20000, label: '20k', q: 0.9),
  ];

  /// 全 0 增益（默认曲线；长度为 [count]）。
  /// 用途：新建 EQ 设置、内置预设未填数据时的占位值。
  static List<double> flatGains() => List<double>.filled(count, 0.0);
}

/// EQ 预设（EqPreset）。
///
/// 内置预设与用户自定义预设共用同一结构，用 [isBuiltIn] 区分：
/// 内置不可删除（只读），用户预设可改名/删除。
class EqPreset {
  const EqPreset({
    required this.presetId,
    required this.name,
    required this.gains,
    this.isBuiltIn = false,
    this.preampDb = 0.0,
    this.chainBypassed,
    this.chainNodes,
  });

  /// 预设 ID（内置用固定字符串如 'builtin.pop'；用户预设用时间戳/UUID 生成）。
  final String presetId;

  /// 预设名称（UI 展示；用户可改名，内置不可改）。
  final String name;

  /// 12 段增益（dB），长度必须等于 [EqBands.count]。
  /// 调参影响：应用预设会把这组值整体写入 EqSettings.bandGains。
  final List<double> gains;

  /// 是否内置预设（true = 只读，不可删除/改名）。
  final bool isBuiltIn;

  /// 预设自带的预增益（dB），用于补偿大幅提升后可能出现的削波。
  /// 调参影响：负值降电平腾出余量；默认 0 表示不补偿。
  final double preampDb;

  /// 保存预设时音效链是否整体旁路（null = 旧预设，不含音效链）。
  final bool? chainBypassed;

  /// 保存预设时的音效链节点快照（null = 旧预设，只含 EQ 曲线）。
  final List<EffectNodeConfig>? chainNodes;

  /// 该预设增益是否与当前频段数匹配（防旧配置长度不符导致越界）。
  bool get isCompatible => gains.length == EqBands.count;

  /// 复制并改名（用户重命名预设用；内置预设不应调用）。
  EqPreset renamed(String newName) => EqPreset(
        presetId: presetId,
        name: newName,
        gains: gains,
        isBuiltIn: isBuiltIn,
        preampDb: preampDb,
        chainBypassed: chainBypassed,
        chainNodes: chainNodes,
      );

  /// 序列化（本地持久化 / 导出分享共用；不含内置标记，导入后一律视为用户预设）。
  Map<String, Object?> toJson() => <String, Object?>{
        'id': presetId,
        'name': name,
        'preamp': preampDb,
        'gains': gains,
        if (chainBypassed != null) 'chainBypassed': chainBypassed,
        if (chainNodes != null)
          'nodes': [
            for (final n in chainNodes!)
              <String, Object?>{
                'type': n.type.name,
                'enabled': n.enabled,
                'params': n.parameters,
              },
          ],
      };

  /// 反序列化；增益长度不符/缺名称返回 null（坏文件不污染预设列表）。
  static EqPreset? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final gains = <double>[];
    final rawGains = raw['gains'];
    if (rawGains is List) {
      for (final g in rawGains) {
        if (g is num) gains.add(g.toDouble());
      }
    }
    if (gains.length != EqBands.count) return null;
    final name = raw['name']?.toString().trim();
    if (name == null || name.isEmpty) return null;
    List<EffectNodeConfig>? nodes;
    final rawNodes = raw['nodes'];
    if (rawNodes is List) {
      final parsed = <EffectNodeConfig>[];
      for (final item in rawNodes) {
        if (item is! Map) continue;
        final typeName = item['type']?.toString();
        EffectNodeType? type;
        for (final t in EffectNodeType.values) {
          if (t.name == typeName) type = t;
        }
        if (type == null) continue;
        final params = <String, double>{};
        final rawParams = item['params'];
        if (rawParams is Map) {
          rawParams.forEach((k, v) {
            if (v is num) params[k.toString()] = v.toDouble();
          });
        }
        parsed.add(EffectNodeConfig(
          nodeId: 'node.${type.name}.${parsed.length}',
          type: type,
          enabled: item['enabled'] == true,
          parameters: params,
        ));
      }
      nodes = parsed;
    }
    final chainBypassed = raw['chainBypassed'];
    return EqPreset(
      presetId: raw['id']?.toString() ?? 'user.${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      gains: [
        for (var i = 0; i < gains.length; i++) EqBands.all[i].clampGain(gains[i]),
      ],
      preampDb: ((raw['preamp'] as num?)?.toDouble() ?? 0).clamp(-12.0, 12.0),
      chainBypassed: chainBypassed is bool ? chainBypassed : null,
      chainNodes: nodes,
    );
  }
}

/// 内置预设清单（EqBuiltInPresets）：**占位清单**，增益数据待功能阶段
/// 按成熟主流播放器的常用曲线核对填充（规格十一）。
///
/// 本阶段所有内置预设的增益都是全 0（= 平坦），仅用于把"预设管理"的结构搭起来：
/// UI 可以列出这些名字、可选中、可应用到 EQ；
/// 后期只需替换本文件的 gains 数值，UI 与状态层代码不用改。
class EqBuiltInPresets {
  const EqBuiltInPresets._();

  /// 内置预设的显示清单（顺序即 UI 展示顺序）。
  static final List<String> names = <String>[
    t('流行'),
    t('摇滚'),
    t('古典'),
    t('人声'),
    t('低音增强'),
    t('爵士'),
    t('电子'),
    t('原声'),
  ];

  /// 内置预设的真实增益曲线（dB，12 段：25/31/62/125/250/500/1k/2k/4k/8k/16k/20k）。
  ///
  /// 这些不是占位 0：选任何一个预设都会让声音真的变化（配合系统均衡器下发）。
  /// 数值按主流播放器的常用听感曲线手工标定，只用保守幅度（±6dB 内），
  /// 避免出现削波与"闷/刺"的极端音色。
  static const List<List<double>> _curves = <List<double>>[
    // 流行：中低频饱满、人声略前、高频微亮
    [1, 2, 2, 1, 0, -1, -1, 0, 1, 2, 2, 1],
    // 摇滚：低频有力、中频略退、中高频提亮
    [3, 3, 2, 1, -1, -1, 0, 1, 2, 3, 3, 2],
    // 古典：接近平坦，极高频微升增加空气感
    [0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 1],
    // 人声：中频突出，两端收敛
    [-2, -2, -1, 0, 2, 3, 3, 2, 1, 0, -1, -2],
    // 低音增强：只抬低频，其余不动
    [6, 6, 5, 3, 1, 0, 0, 0, 0, 0, 0, 0],
    // 爵士：温和的暖调
    [2, 2, 1, 1, 0, 0, 0, 1, 1, 2, 2, 1],
    // 电子：低频与高频双端提升，中频略凹
    [4, 4, 3, 1, 0, -1, 0, 1, 3, 4, 4, 3],
    // 原声：几乎不动，只做轻微平衡
    [0, 1, 1, 1, 0, 0, 1, 1, 1, 1, 0, 0],
  ];

  /// 把名称清单转成带真实增益的预设对象。
  static List<EqPreset> build() {
    return <EqPreset>[
      for (var i = 0; i < names.length; i++)
        EqPreset(
          presetId: 'builtin.${_slugOf(i)}',
          name: names[i],
          gains: i < _curves.length
              ? List<double>.from(_curves[i])
              : EqBands.flatGains(),
          isBuiltIn: true,
        ),
    ];
  }

  /// 内置预设的稳定 ID 后缀（顺序固定，不可随意改动，否则用户"上次选的预设"会丢）。
  static String _slugOf(int index) {
    const slugs = <String>[
      'pop',
      'rock',
      'classical',
      'vocal',
      'bass_boost',
      'jazz',
      'electronic',
      'acoustic',
    ];
    return slugs[index];
  }
}

/// EQ 设置（EqSettings）：挂在设置状态层，统一持久化。
///
/// 与音效链的关系：
///   EQ 是音效链上的第一个节点（EffectNodeType.multiBandEqualizer），
///   本结构是它的**业务视图**（频段值 + 预设），链路顺序与旁路仍由 EffectChainSettings 管理。
class EqSettings {
  const EqSettings({
    this.enabled = false,
    this.preampDb = 0.0,
    this.bandGains,
    this.activePresetId,
    this.userPresets = const <EqPreset>[],
  });

  /// EQ 总开关。默认 false：不启用时不改变原声（与"默认旁路直通"一致）。
  /// 调参影响：false 时即使各段有增益也不处理；true 才按 bandGains 生效。
  final bool enabled;

  /// 总增益 / 预增益（dB），范围 -12…+12。
  /// 调参影响：整体抬高或降低电平，常用来补偿大幅提升后的余量不足。
  final double preampDb;

  /// 12 段增益（dB）。null 表示"全 0 平坦"（见 [effectiveGains]）。
  /// 长度必须为 [EqBands.count]；持久化读回时须校验长度，不符则回落平坦。
  final List<double>? bandGains;

  /// 当前生效的预设 ID（null = 自定义/未选预设）。
  /// 调参影响：仅作 UI 选中态标记；真正生效的是 bandGains。
  final String? activePresetId;

  /// 用户自定义预设列表（内置预设不存这里，见 [EqBuiltInPresets.build]）。
  final List<EqPreset> userPresets;

  /// 实际生效的增益曲线（保证长度正确、数值夹紧）。
  ///
  /// 用途：状态层/引擎读取时统一走这里，避免各调用点自己判空与越界。
  List<double> get effectiveGains {
    final raw = bandGains;
    if (raw == null || raw.length != EqBands.count) {
      return EqBands.flatGains();
    }
    return <double>[
      for (var i = 0; i < EqBands.count; i++)
        EqBands.all[i].clampGain(raw[i]),
    ];
  }

  /// 把总增益夹紧到 -12…+12。
  /// 说明：单段增益已是 ±15dB（规格十一），预增益保持 ±12 作为总电平保险，
  /// 两者用途不同（段内塑形 vs 整体裁剪保护），故不强行一致。
  double get effectivePreampDb =>
      preampDb < -12 ? -12 : (preampDb > 12 ? 12 : preampDb);

  /// 复制并修改（不可变更新；改完由设置状态层统一持久化）。
  EqSettings copyWith({
    bool? enabled,
    double? preampDb,
    List<double>? bandGains,
    String? activePresetId,
    List<EqPreset>? userPresets,
    bool clearActivePreset = false,
  }) {
    return EqSettings(
      enabled: enabled ?? this.enabled,
      preampDb: preampDb ?? this.preampDb,
      bandGains: bandGains ?? this.bandGains,
      activePresetId:
          clearActivePreset ? null : (activePresetId ?? this.activePresetId),
      userPresets: userPresets ?? this.userPresets,
    );
  }

  /// 应用一个预设（返回新设置；不改原对象）。
  ///
  /// 参数 [preset]：内置或用户预设；增益长度不符时**忽略**（返回原设置），
  /// 避免把不兼容的旧预设写进来导致曲线异常。
  EqSettings applyPreset(EqPreset preset) {
    if (!preset.isCompatible) return this;
    return copyWith(
      bandGains: <double>[
        for (var i = 0; i < EqBands.count; i++)
          EqBands.all[i].clampGain(preset.gains[i]),
      ],
      preampDb: preset.preampDb,
      activePresetId: preset.presetId,
    );
  }

  /// 修改单段增益（返回新设置）。越界索引直接忽略（幂等，UI 误点不崩溃）。
  ///
  /// v0.12 批次修复：之前这里 `clearActivePreset: true`——用户误碰一下滑条，
  /// 选中的预设就被悄悄清掉，"恢复原预设值"按钮从此永远变成"恢复平坦"
  /// （用户第十二批反馈"现在两个按钮都是恢复平坦"的根因）。
  /// 现在手调**保留**选中预设：预设名仍在，恢复按钮仍能回到预设原值。
  EqSettings withBandGain(int bandIndex, double gainDb) {
    if (bandIndex < 0 || bandIndex >= EqBands.count) return this;
    final gains = effectiveGains;
    gains[bandIndex] = EqBands.all[bandIndex].clampGain(gainDb);
    return copyWith(bandGains: gains);
  }
}
