// 数据层/取数仓库：外观资源仓库（背景图 / 配色方案 / 动态取色 / 光斑布局）。
//
// 规格十二·补 B 与 F2：
//   - 背景图：导入、更换、删除、列表（只存本机路径，不上传）；
//   - 配色方案：保存为命名方案、长按删除、应用；
//   - 动态取色：从封面提取主色，结果作为**全 App 共享数据源**；
//   - 光斑：按参数 + 固定种子生成静态布局（供中间层雾化使用）。
//
// 本阶段：文件与数据库读写、取色算法均未实现（抛未实现/返回占位）；
// 但"光斑布局生成"是纯计算，已给出可测试的实现，便于 UI 阶段直接使用。

import 'dart:math' as math;

import '../数据模型/外观自定义模型.dart';
// 光斑布局使用 动效视效模型.dart 里的 AmbientSpot / AmbientSpotConfig。
import '../数据模型/动效视效模型.dart';

/// 外观资源仓库抽象（AppearanceRepository）。
///
/// 分层位置：背景图文件、配色方案表、取色缓存都属"资源与持久化"，
/// 只能由取数仓库层接触；状态层调用本接口，页面不直接读写文件。
abstract class AppearanceRepository {
  // ── 背景图管理（规格 B4） ──

  /// 导入一张背景图（从用户选择的文件复制到应用私有目录）。
  ///
  /// 参数 [sourcePath]：用户选择的原始文件路径（只读，不允许原地修改）。
  /// 返回：登记后的条目（含新生成的 imageId 与应用内路径）。
  /// 失败抛异常（文件不可读/格式不支持），禁止静默忽略。
  Future<BackgroundImageItem> importBackgroundImage(String sourcePath);

  /// 删除背景图条目，并删除应用私有目录内的副本文件。
  /// 参数 [imageId]：条目 ID；不存在时幂等忽略。
  Future<void> deleteBackgroundImage(String imageId);

  /// 列出全部背景图（按添加时间倒序）。
  Future<List<BackgroundImageItem>> listBackgroundImages();

  // ── 配色方案管理（规格 B3） ──

  /// 读取全部用户自定义配色方案（内置方案不在此列）。
  Future<List<SkinPreset>> loadUserPresets();

  /// 保存（新增或覆盖）用户配色方案。
  Future<void> saveUserPreset(SkinPreset preset);

  /// 删除用户配色方案（内置方案应拒绝：isBuiltIn == true 时抛异常或忽略）。
  Future<void> deleteUserPreset(String presetId);

  // ── 动态取色（规格 B5） ──

  /// 从封面提取配色。
  ///
  /// 参数 [songId]：歌曲 ID（用于标记取色来源，换歌时判断是否重算）。
  /// 参数 [coverUri]：封面地址（本地文件或内嵌封面导出路径）；null 表示无封面。
  /// 参数 [isDark]：当前是否深色模式（同一封面在明暗模式下应给不同亮度）。
  /// 失败或封面不可解析时，实现方应返回 [DynamicPalette.isFallback] == true 的回落色，
  /// **不得抛异常打断界面**（彩色只是装饰）。
  Future<DynamicPalette> extractPalette({
    required String? songId,
    required String? coverUri,
    required bool isDark,
  });
}

/// 光斑布局生成器（AmbientSpotLayout）：纯计算，无 IO、无随机源依赖。
///
/// 为什么要有它：
///   "随机位置缓慢漂移"如果每次构建都重新随机，会导致光斑乱跳；
///   这里用**固定种子 + 线性同余伪随机**生成一次布局，渲染层只按相位推进时间，
///   既稳定又可复现（测试可断言数量与范围）。
class AmbientSpotLayout {
  const AmbientSpotLayout._();

  /// 生成光斑布局。
  ///
  /// 参数 [config]：光斑参数（数量、半径范围、种子、透明度等）。
  /// 参数 [palette]：动态取色结果（为主色/次色交替上色）；null 时使用中性色。
  /// 返回：长度等于 config.spotCount 的布局列表。
  ///
  /// 调参影响：
  ///   - 改 [AmbientSpotConfig.seed] 会整体换一套布局；
  ///   - 改 [AmbientSpotConfig.spotCount] 会增删光斑；
  ///   - 改半径范围只影响大小，不改变位置。
  static List<AmbientSpot> build(
    AmbientSpotConfig config,
    DynamicPalette? palette,
  ) {
    if (config.spotCount <= 0) return const <AmbientSpot>[];

    // 线性同余伪随机（LCG）：常数取自 Numerical Recipes，足够做视觉抖动。
    var seed = config.seed & 0x7FFFFFFF;
    int nextInt(int max) {
      seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
      return max <= 0 ? 0 : seed % max;
    }

    double nextUnit() => nextInt(10000) / 10000.0;

    final minR = math.min(config.minRadiusRatio, config.maxRadiusRatio);
    final maxR = math.max(config.minRadiusRatio, config.maxRadiusRatio);
    final primary = palette?.primaryColor ?? 0x66FFFFFF;
    final secondary = palette?.secondaryColor ?? 0x33FFFFFF;

    return <AmbientSpot>[
      for (var i = 0; i < config.spotCount; i++)
        AmbientSpot(
          // 圆心留出 10% 边距，避免光斑全挤在屏幕边缘被裁掉一半。
          centerXRatio: 0.1 + nextUnit() * 0.8,
          centerYRatio: 0.1 + nextUnit() * 0.8,
          radiusRatio: minR + nextUnit() * (maxR - minR),
          phase: nextUnit() * math.pi * 2,
          // 交替使用主色/次色，让雾化后的光晕有层次。
          colorArgb: i.isEven ? primary : secondary,
        ),
    ];
  }
}
