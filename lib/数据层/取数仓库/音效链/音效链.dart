// 数据层/取数仓库/音效链：音效链本体（EffectChain）与持久化结构。
//
// 信号流向（规格第十一节）：
//   音源（PlayableUri） → [节点1] → [节点2] → … → 输出
//
// 默认行为：**旁路直通**（bypassed = true），未启用时音频样本原样透传，
// 保证"加音效链"这件事本身不改变原始听感。
//
// 本阶段范围：只建链结构与顺序管理，不实现任何 DSP 算法、不引入 DSP 库。
// 真正处理音频的时机在第三阶段（接入播放内核）之后，由平台侧 DSP 节点实现。

import '音效节点接口.dart';

/// 单个音效节点的持久化配置（EffectNodeConfig）。
///
/// 为什么单独存配置而不是直接存 EffectNode：
///   节点实例含音频线程资源，不能直接序列化；持久化只存"类型 + 开关 + 参数"，
///   启动时按配置重建节点（见 EffectChain.fromConfigs）。
class EffectNodeConfig {
  const EffectNodeConfig({
    required this.nodeId,
    required this.type,
    this.enabled = false,
    this.parameters = const <String, double>{},
  });

  /// 节点实例 ID（链内唯一）。
  final String nodeId;

  /// 节点类型。
  final EffectNodeType type;

  /// 是否启用（默认 false：新建即旁路）。
  final bool enabled;

  /// 参数值（键=EffectParameterSpec.key；缺失键回落到规格默认值）。
  final Map<String, double> parameters;

  /// 复制并修改。
  EffectNodeConfig copyWith({
    bool? enabled,
    Map<String, double>? parameters,
  }) {
    return EffectNodeConfig(
      nodeId: nodeId,
      type: type,
      enabled: enabled ?? this.enabled,
      parameters: parameters ?? this.parameters,
    );
  }
}

/// 音效链持久化设置（EffectChainSettings）：存入设置表，随设置状态层读写。
///
/// 字段说明与调参影响：
/// - [bypassed]：整链旁路开关。默认 true（不改原声）；false 时才按节点处理。
/// - [nodes]：**有序**节点列表，顺序即处理顺序。空列表 = 无音效。
/// - 整链旁路优先于单节点开关：整链旁路时即使节点 enabled 也不处理。
class EffectChainSettings {
  const EffectChainSettings({
    this.bypassed = true,
    this.nodes = const <EffectNodeConfig>[],
  });

  /// 整链是否旁路（默认 true）。
  final bool bypassed;

  /// 有序节点配置列表。
  final List<EffectNodeConfig> nodes;

  /// 空链判断。
  bool get isEmpty => nodes.isEmpty;

  /// 复制并修改（不可变更新；改完由设置状态层统一持久化下发）。
  EffectChainSettings copyWith({
    bool? bypassed,
    List<EffectNodeConfig>? nodes,
  }) {
    return EffectChainSettings(
      bypassed: bypassed ?? this.bypassed,
      nodes: nodes ?? this.nodes,
    );
  }
}

/// 音效链（EffectChain）：运行期的节点串联容器。
///
/// 本阶段只有"顺序与开关"的结构能力：
/// - [nodes] 保持顺序，[moveNode] 调整顺序（节点顺序变化会改变声音，UI 拖拽排序用）；
/// - [isBypassed] 为 true 或链为空时，[process] 原样返回输入（直通）。
///
/// 注意：本阶段 [process] 不实现任何处理，仅做"直通语义"的占位，
/// 这样上层调用方可以先把链路接好，后期替换实现时不改调用点。
class EffectChain {
  EffectChain({List<EffectNode> nodes = const [], bool bypassed = true})
      : _nodes = List<EffectNode>.of(nodes),
        _bypassed = bypassed;

  /// 从持久化配置重建链（启动时调用；节点实例由平台侧工厂创建）。
  /// 参数 [nodeFactory]：按类型创建节点实例；返回 null 表示该平台不支持此节点，跳过。
  factory EffectChain.fromConfigs(
    EffectChainSettings settings,
    EffectNode? Function(EffectNodeConfig config) nodeFactory,
  ) {
    final nodes = <EffectNode>[];
    for (final config in settings.nodes) {
      final node = nodeFactory(config);
      if (node != null) nodes.add(node);
    }
    return EffectChain(nodes: nodes, bypassed: settings.bypassed);
  }

  final List<EffectNode> _nodes;
  bool _bypassed;

  /// 只读节点列表（顺序即处理顺序；禁止外部直接修改，须走 moveNode/addNode）。
  List<EffectNode> get nodes => List<EffectNode>.unmodifiable(_nodes);

  /// 整链是否旁路。
  bool get isBypassed => _bypassed || _nodes.isEmpty;

  /// 设置整链旁路。
  /// 调参影响：true 时完全跳过所有节点（最省电、最保真）；false 才按节点处理。
  void setBypassed(bool bypassed) {
    _bypassed = bypassed;
  }

  /// 追加节点到链尾。
  void addNode(EffectNode node) {
    _nodes.add(node);
  }

  /// 移除节点（按 nodeId）；不存在时静默忽略（幂等，便于 UI 重复点击）。
  void removeNode(String nodeId) {
    _nodes.removeWhere((node) => node.nodeId == nodeId);
  }

  /// 调整节点顺序（把 nodeId 移到 newIndex）。
  ///
  /// 参数 [newIndex] 会被夹紧到 [0, nodes.length - 1]，避免调用方越界导致崩溃。
  void moveNode(String nodeId, int newIndex) {
    final currentIndex = _nodes.indexWhere((node) => node.nodeId == nodeId);
    if (currentIndex < 0) return;
    final clampedIndex = newIndex.clamp(0, _nodes.length - 1);
    if (clampedIndex == currentIndex) return;
    final node = _nodes.removeAt(currentIndex);
    _nodes.insert(clampedIndex, node);
  }

  /// 把输入样本按链处理。
  ///
  /// 本阶段：旁路时原样返回；非旁路时同样原样返回（算法未实现，占位），
  /// 但保留函数签名，后期替换为逐节点处理即可，调用方无需改动。
  /// 参数 [samples] 交错的 PCM 样本（由播放内核侧提供）。
  List<double> process(List<double> samples) {
    // TODO(第三/后续阶段)：按 _nodes 顺序逐节点处理；节点异常要隔离（跳过该节点）。
    return samples;
  }

  /// 导出当前链状态为可持久化配置（设置页"保存"或退出时调用）。
  EffectChainSettings toSettings() {
    return EffectChainSettings(
      bypassed: _bypassed,
      nodes: [
        for (final node in _nodes)
          EffectNodeConfig(
            nodeId: node.nodeId,
            type: node.type,
            enabled: node.enabled,
            parameters: Map<String, double>.of(node.parameters),
          ),
      ],
    );
  }
}
