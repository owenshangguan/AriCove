// 数据层/数据模型：高度自定义外观（规格十二·补 B）。
//
// 本文件只定义结构：质感皮肤、色轮取色结果、配色方案（可命名/可删除）、
// 背景图管理、动态取色共享结果。
//
// 不实现：取色算法、模糊渲染、图片裁剪、UI。

import 'package:flutter/foundation.dart';
import '../../核心层/多语言/多语言服务.dart';
import '../../核心层/主题/封面取色/取色核心.dart'
    show CoverPaletteMode;

// 让 数据层/取色持久化 一处 import 就能拿到这个枚举（避免重复声明）。
export '../../核心层/主题/封面取色/取色核心.dart' show CoverPaletteMode;

/// 表面质感类型（TextureKind）。
///
/// 说明：这里的"质感"是**卡片/按钮/弹窗层的视觉材质**，
/// 与"背景来源"是两个独立维度，可自由组合。
///
/// v0.9.5（用户反馈）删掉了「液态玻璃」与「纸质」：
/// 这两种材质都靠**整卡渐变覆盖**做效果（液态玻璃的顶部镜面渐变、纸质的
/// 对角染色渐变），真机上叠在取色光晕上就表现为"卡片只有一半有颜色"。
/// 与其在外层继续叠补丁，不如直接把这两个材质撤掉，换成三种
/// **表面始终单色铺满**（效果只走描边/细纹/边缘光）的新材质。
enum TextureKind {
  /// 无质感（纯色块，最省性能）
  plain,

  /// 毛玻璃（半透明 + 沿走向的细雾丝纹）
  frostedGlass,

  /// 亮光釉（陶瓷基底 + 内圈釉面高光 + 窄高光带）
  ceramicGlaze,

  /// 皮革（荔枝纹细密颗粒 + 低频明暗，哑光）
  leather,

  /// 丝绸/缎面（斜向柔和高光带 + 细经纬纹）
  silk,

  /// 陶瓷·哑光（陶瓷基底去高光、加轻噪点）
  ceramicMatte,
}

/// 材质展示名（界面直接用，避免各处各写一套）。
String textureKindLabel(TextureKind kind) => switch (kind) {
      TextureKind.plain => t('纯色'),
      TextureKind.frostedGlass => t('毛玻璃'),
      TextureKind.ceramicGlaze => t('亮光釉'),
      TextureKind.leather => t('皮革'),
      TextureKind.silk => t('丝绸'),
      TextureKind.ceramicMatte => t('陶瓷哑光'),
    };

/// 旧材质名 → 当前 6 种材质的兼容映射。
///
/// 为什么保留：纹理名写在设置文件里，直接删枚举会让老文件解析不到值
/// （表现为"升级后材质突然变成默认"却不知道为什么）。
/// v0.9.7 用户要求把材质收敛到 6 种，这里把被裁掉的旧值映射到观感最接近的
/// 保留材质，老用户的观感不会突然大变。
TextureKind textureKindFromName(String? name) {
  switch (name) {
    case 'liquidGlass':
    case 'ice':
      return TextureKind.frostedGlass;
    case 'paper':
    case 'matte':
    case 'terrazzo':
      return TextureKind.ceramicMatte;
    case 'ceramic':
    case 'marble':
      return TextureKind.ceramicGlaze;
    case 'graphite':
    case 'neonEdge':
    case 'brushedMetal':
      return TextureKind.plain;
    default:
      for (final v in TextureKind.values) {
        if (v.name == name) return v;
      }
      return TextureKind.frostedGlass;
  }
}

/// 中间层光斑风格（AmbientSpotStyle）——用户可选的几种光效。
///
/// 只在"中间层"生效（背景与卡片之间那一层）；卡片表面永远保持单色。
enum AmbientSpotStyle {
  /// 柔和光斑（默认：几团大而淡的圆斑缓慢漂移，每次随机起点与方向）
  softBlobs,

  /// 光环（同心细环向外扩散）
  halo,

  /// 聚光（一束主光，位置随机）
  spotlight,

  /// 散景（一堆小光点，像镜头散景）
  bokeh,

  /// 雾状晕染（大团椭圆薄雾缓慢游走、缓慢旋转）
  mist,

  /// 柔光呼吸（几团柔光缓慢放大缩小，像在呼吸）
  breathe,

  /// 星点飘散（细小亮点向随机方向飘散并闪烁）
  stardust,

  /// 流光扫过（一条随机角度的高光带横扫而过）
  sweep,
}

/// 背景底色来源（BackgroundColorMode）。
///
/// 与"背景图"是并列关系：有背景图时图在上面，这一层仍决定图被压暗后的色调。
enum BackgroundColorMode {
  /// 跟随封面取色（默认：底色跟着当前歌的封面色走）
  followCover,

  /// 中性（浅色米白 / 深色炭灰，不带任何彩色）
  neutral,

  /// 自定义颜色（用户从色轮里挑一个）
  custom,
}

/// 背景底色来源的展示名。
String backgroundColorModeLabel(BackgroundColorMode mode) => switch (mode) {
      BackgroundColorMode.followCover => t('跟随封面'),
      BackgroundColorMode.neutral => t('中性'),
      BackgroundColorMode.custom => t('自定义'),
    };

/// 光斑风格的展示名（界面直接用，避免各处各写一套）。
String ambientSpotStyleLabel(AmbientSpotStyle style) => switch (style) {
      AmbientSpotStyle.softBlobs => t('柔和光斑'),
      AmbientSpotStyle.mist => t('雾状晕染'),
      AmbientSpotStyle.breathe => t('柔光呼吸'),
      AmbientSpotStyle.stardust => t('星点飘散'),
      AmbientSpotStyle.sweep => t('流光扫过'),
      AmbientSpotStyle.halo => t('光环'),
      AmbientSpotStyle.spotlight => t('聚光'),
      AmbientSpotStyle.bokeh => t('散景'),
    };

/// 质感参数（TextureParams）：每种质感的可调数值。
///
/// 所有字段都有安全默认值；未使用的字段对当前质感无影响（保持默认即可）。
class TextureParams {
  const TextureParams({
    this.blurSigma = 18.0,
    this.grainIntensity = 0.25,
    this.refractionStrength = 0.35,
    this.specularOpacity = 0.12,
    // v0.14.0（第十四批）：表面染色默认 **18%**（此前 30%）——首次发行版预设置，
    // 用户可在个性化页自行调到 0% 或其他档位。
    this.tintOpacity = 0.18,
    this.grainDirection = 0.0,
  });

  /// 背景模糊半径（px）。仅毛玻璃/液态玻璃使用。
  /// 调参影响：越大越"糊"，但 GPU 开销线性上升；移动端建议 ≤ 24。
  final double blurSigma;

  /// 颗粒/纹理强度（0–1）。仅纸质/磨砂使用。
  /// 调参影响：>0.4 会明显看出噪点，长时间观看易疲劳。
  final double grainIntensity;

  /// 折射强度（0–1）。仅液态玻璃使用。
  /// 调参影响：越高越像真实玻璃，但需要更重的着色器实现；0 = 关闭折射。
  final double refractionStrength;

  /// 高光透明度（0–1）。液态玻璃/毛玻璃的边缘高光。
  /// 调参影响：只影响"有没有一道亮边"，过大显得油腻。
  final double specularOpacity;

  /// 染色透明度（0–1）：把动态取色主色轻轻铺在质感上。
  /// 调参影响：0 = 完全中性；0.2–0.35 是较自然的范围。
  final double tintOpacity;

  /// 纹理走向（0–1，映射到 0–360°）：颗粒/脉络/丝纹的方向角。
  /// v0.9.7 新增（第 5 个旋钮）：大理石脉络、拉丝金属丝纹、丝绸高光带、
  /// 冰纹裂纹、毛玻璃雾纹的方向都跟着它转。
  final double grainDirection;

  /// 纹理走向对应的角度（弧度）。
  double get grainDirectionRad => grainDirection.clamp(0.0, 1.0) * 6.2831853;

  /// 把当前质感不使用的参数归位（避免切换质感后旧参数继续影响渲染）。
  TextureParams normalizedFor(TextureKind kind) {
    switch (kind) {
      case TextureKind.plain:
        return const TextureParams(
          blurSigma: 0,
          grainIntensity: 0,
          refractionStrength: 0,
          specularOpacity: 0,
          tintOpacity: 0,
        );
      case TextureKind.frostedGlass:
        return TextureParams(
          blurSigma: blurSigma,
          grainIntensity: grainIntensity,
          refractionStrength: 0,
          specularOpacity: specularOpacity,
          tintOpacity: tintOpacity,
          grainDirection: grainDirection,
        );
      case TextureKind.leather:
      case TextureKind.silk:
        return TextureParams(
          blurSigma: 0,
          grainIntensity: grainIntensity,
          refractionStrength: 0,
          specularOpacity: specularOpacity,
          tintOpacity: tintOpacity,
          grainDirection: grainDirection,
        );
      case TextureKind.ceramicMatte:
        return TextureParams(
          blurSigma: 0,
          grainIntensity: grainIntensity,
          refractionStrength: 0,
          specularOpacity: 0,
          tintOpacity: tintOpacity,
        );
      case TextureKind.ceramicGlaze:
        return TextureParams(
          blurSigma: 0,
          grainIntensity: 0,
          refractionStrength: 0,
          specularOpacity: specularOpacity,
          tintOpacity: tintOpacity,
          grainDirection: grainDirection,
        );
    }
  }

  TextureParams copyWith({
    double? blurSigma,
    double? grainIntensity,
    double? refractionStrength,
    double? specularOpacity,
    double? tintOpacity,
    double? grainDirection,
  }) {
    return TextureParams(
      blurSigma: blurSigma ?? this.blurSigma,
      grainIntensity: grainIntensity ?? this.grainIntensity,
      refractionStrength: refractionStrength ?? this.refractionStrength,
      specularOpacity: specularOpacity ?? this.specularOpacity,
      tintOpacity: tintOpacity ?? this.tintOpacity,
      grainDirection: grainDirection ?? this.grainDirection,
    );
  }
}

/// 一套命名配色方案（SkinPreset）。
///
/// 用途（规格 B3）：用户在色轮里调好颜色后可"保存为方案"，
/// 方案列表支持应用与长按删除（内置方案不可删）。
class SkinPreset {
  const SkinPreset({
    required this.presetId,
    required this.name,
    required this.primaryColor,
    required this.backgroundColor,
    required this.textColor,
    required this.accentColor,
    required this.cardColor,
    required this.dividerColor,
    this.isBuiltIn = false,
    this.createdAt,
  });

  /// 方案 ID（内置固定串，用户方案用时间戳生成）。
  final String presetId;

  /// 方案名称（用户可命名；内置不可改）。
  final String name;

  /// 主色（ARGB int）。
  final int primaryColor;

  /// 背景色（ARGB int）。
  final int backgroundColor;

  /// 文字色（ARGB int）。
  final int textColor;

  /// 强调色（ARGB int）。
  final int accentColor;

  /// 卡片底色（ARGB int）。
  final int cardColor;

  /// 分隔线色（ARGB int）。
  final int dividerColor;

  /// 是否内置方案（true = 不可删除、不可改名）。
  final bool isBuiltIn;

  /// 创建时间（用户方案用于列表排序：新的在前）。
  final DateTime? createdAt;

  /// 是否深色方案（由背景色亮度粗略判断，用于决定图标/状态栏样式）。
  ///
  /// 说明：这里只做结构判定，真正的文字对比色仍由 核心层/工具/对比色工具.dart 计算。
  bool get isDarkBackground {
    final alpha = (backgroundColor >> 24) & 0xFF;
    final r = (backgroundColor >> 16) & 0xFF;
    final g = (backgroundColor >> 8) & 0xFF;
    final b = backgroundColor & 0xFF;
    // 透明色视为跟随主题（返回 false，由调用方决定）。
    if (alpha == 0) return false;
    final luminance = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0;
    return luminance < 0.5;
  }

  SkinPreset renamed(String newName) => SkinPreset(
        presetId: presetId,
        name: newName,
        primaryColor: primaryColor,
        backgroundColor: backgroundColor,
        textColor: textColor,
        accentColor: accentColor,
        cardColor: cardColor,
        dividerColor: dividerColor,
        isBuiltIn: isBuiltIn,
        createdAt: createdAt,
      );
}

/// 内置配色方案占位清单（SkinPresetBuiltIns）。
///
/// 说明：色值全部为**占位值**，等 UI 设计稿定稿后整套替换；
/// 结构（6 个色 + 名称 + 是否内置）不变。
class SkinPresetBuiltIns {
  const SkinPresetBuiltIns._();

  static final List<SkinPreset> all = <SkinPreset>[
    SkinPreset(
      presetId: 'builtin.daylight',
      name: t('白昼'),
      primaryColor: 0xFF3D5AFE,
      backgroundColor: 0xFFF7F8FA,
      textColor: 0xFF1A1C1E,
      accentColor: 0xFF00BFA5,
      cardColor: 0xFFFFFFFF,
      dividerColor: 0x1F000000,
      isBuiltIn: true,
    ),
    SkinPreset(
      presetId: 'builtin.midnight',
      name: t('午夜'),
      primaryColor: 0xFF82B1FF,
      backgroundColor: 0xFF101215,
      textColor: 0xFFE8EAED,
      accentColor: 0xFF64FFDA,
      cardColor: 0xFF1B1E22,
      dividerColor: 0x1FFFFFFF,
      isBuiltIn: true,
    ),
  ];
}

/// 背景图片条目（BackgroundImageItem）。
///
/// 说明：图片只存**本机文件路径**，不上传服务器、不做用户间分享。
///
/// v0.11.0（用户要求）：新增"内置图"概念。内置图随包装在 `assets/backgrounds/`
/// 里，用户**不可删除**，也**不占**那 8 个自定义位置——8 个位置仍然全归用户。
/// 用 [assetPath] 区分：非空 = 内置 asset 图，[filePath] 只在自定义图上有意义。
class BackgroundImageItem {
  const BackgroundImageItem({
    required this.imageId,
    required this.filePath,
    required this.addedAt,
    this.assetPath,
    this.isBuiltIn = false,
    this.displayName,
    this.blurForText = 0.0,
  });

  /// 图片 ID（时间戳生成；内置图为 `builtin.xxx` 固定串）。
  final String imageId;

  /// 本机文件路径（应用私有目录；删除条目时由取数仓库层负责删文件）。
  /// 内置图这里是空串，真正来源看 [assetPath]。
  final String filePath;

  /// 内置图的 asset 路径（null = 用户自己添加的图片）。
  final String? assetPath;

  /// 是否内置图（true = 不可删除、不计入 8 张上限）。
  final bool isBuiltIn;

  /// 添加时间（列表按此倒序）。
  final DateTime addedAt;

  /// 显示名称（默认取文件名；可改）。
  final String? displayName;

  /// 为提升文字可读性附加的模糊量（0–1，0 = 不糊）。
  /// 调参影响：图片太花时调大能让文字更清楚，但会削弱图片观感。
  final double blurForText;

  /// 是否是 asset 图（界面据此决定用 `Image.asset` 还是 `Image.file`）。
  bool get isAsset => (assetPath ?? '').isNotEmpty;

  /// 列表里显示的名字（演示图有固定中文名）。
  String get label =>
      (displayName?.trim().isNotEmpty ?? false)
          ? displayName!.trim()
          : (isAsset
              ? t('演示用图')
              : filePath.split('/').last);
}

/// 出厂内置背景图（v0.11.0）。
///
/// 两张图由用户提供：一张竖版（远山雾林，给**手机端**）、一张横版（湖畔雾林，
/// 给**电脑端**）。第十二批用户要求按端分配：
/// - 手机端（android/ios）只见竖版；电脑端（windows/macos/linux）只见横版；
/// - 用户自己导入的图片不受方向/端限制；
/// - 内置图不可删除（行为不变），界面文案一律写「演示用图」。
class BuiltInBackgrounds {
  const BuiltInBackgrounds._();

  static const String verticalId = 'builtin.vertical';
  static const String horizontalId = 'builtin.horizontal';

  /// 内置图清单（全量；界面展示与可选范围以 [forPlatform] 为准）。
  static final List<BackgroundImageItem> all = <BackgroundImageItem>[
    BackgroundImageItem(
      imageId: verticalId,
      filePath: '',
      assetPath: 'assets/backgrounds/builtin_vertical.jpg',
      isBuiltIn: true,
      displayName: t('雾林 · 竖版'),
      addedAt: DateTime.fromMillisecondsSinceEpoch(0),
    ),
    BackgroundImageItem(
      imageId: horizontalId,
      filePath: '',
      assetPath: 'assets/backgrounds/builtin_horizontal.jpg',
      isBuiltIn: true,
      displayName: t('湖畔 · 横版'),
      addedAt: DateTime.fromMillisecondsSinceEpoch(0),
    ),
  ];

  /// 这张内置图是否属于给当前平台的那张（竖版→手机端，横版→电脑端）。
  static bool matchesPlatform(BackgroundImageItem item) {
    final isDesktop = switch (defaultTargetPlatform) {
      TargetPlatform.windows ||
      TargetPlatform.linux ||
      TargetPlatform.macOS => true,
      _ => false,
    };
    final isVertical = item.imageId == verticalId;
    return isDesktop ? !isVertical : isVertical;
  }

  /// 当前平台应展示的内置图（手机端=竖版，电脑端=横版）。
  static List<BackgroundImageItem> get forPlatform =>
      all.where(matchesPlatform).toList();

  /// 按 ID 取内置图（不是内置图返回 null；
  /// 属于别的端的内置图也返回 null——手机端永远解析不出横版内置图）。
  static BackgroundImageItem? byId(String? id) {
    if (id == null) return null;
    for (final item in all) {
      if (item.imageId == id) return item;
    }
    return null;
  }
}

/// 动态取色结果（DynamicPalette）——**全 App 共享的唯一取色数据源**。
///
/// 规格 B5：取当前封面主色，统一喂给卡片染色、背景光斑、歌词页、番茄钟。
/// 因此取色只算一次、结果放这里，各处订阅同一份，避免各页面各算一套导致颜色不一致。
class DynamicPalette {
  const DynamicPalette({
    required this.primaryColor,
    required this.secondaryColor,
    required this.surfaceTint,
    required this.brightnessModeIsDark,
    required this.extractedAt,
    this.sourceSongId,
    this.isFallback = false,
  });

  /// 主色（封面最具代表性的颜色，ARGB）。
  final int primaryColor;

  /// 次色（用于渐变第二端/光斑副色，ARGB）。
  final int secondaryColor;

  /// 表面染色（低饱和版本，用于卡片左上角渐变染色，ARGB）。
  final int surfaceTint;

  /// 取色时是否按深色模式适配（同一封面在明/暗模式下应给不同亮度）。
  final bool brightnessModeIsDark;

  /// 取色时间（用于判断是否需要对当前封面重新取色）。
  final DateTime extractedAt;

  /// 来源歌曲 ID（换歌时比对，决定是否重算）。
  final String? sourceSongId;

  /// 是否回落色（取色失败/无封面时使用主题色，避免界面无色可染）。
  final bool isFallback;

  /// 是否需要针对当前歌曲重新取色。
  ///
  /// 参数 [songId]：当前歌曲 ID；参数 [isDark]：当前是否深色模式。
  /// 调参影响：换歌或切明暗模式都会触发重算，保证染色始终协调。
  bool needsRefresh(String? songId, bool isDark) {
    if (isFallback) return true;
    if (sourceSongId != songId) return true;
    return brightnessModeIsDark != isDark;
  }
}

/// 外观设置（AppearanceSettings）：挂在设置状态层持久化。
/// 用户自定义数量上限（规格十二·补 B）。
class AppearanceLimits {
  const AppearanceLimits._();

  /// 配色方案上限：**10 套**（规格 B3；超出时保存动作须拒绝并提示，不静默丢弃）。
  static const int maxUserSkinPresets = 10;

  /// 背景图上限：**8 张**（规格 B4；超出时导入动作须拒绝并提示）。
  static const int maxBackgroundImages = 8;
}

/// 背景图轮换设置（规格 B4：用户自己设置是否轮换及轮换间隔）。
class BackgroundRotationSettings {
  const BackgroundRotationSettings({
    this.enabled = false,
    this.intervalHours = 24,
  });

  /// 是否自动轮换背景图（默认关：避免用户选定的背景被悄悄换掉）。
  final bool enabled;

  /// 轮换间隔（小时）。默认 24；调参影响：过短会频繁闪变，建议 ≥ 1。
  final int intervalHours;

  BackgroundRotationSettings copyWith({bool? enabled, int? intervalHours}) {
    return BackgroundRotationSettings(
      enabled: enabled ?? this.enabled,
      intervalHours: intervalHours ?? this.intervalHours,
    );
  }
}

/// 色轮选色草稿（规格 B2：选色后**可先预览效果再保存**）。
///
/// 预览期间只在渲染层试挂颜色（previewing = true），不写入任何方案/设置；
/// 用户确认后才由状态层走正式保存路径。
class ColorWheelDraft {
  const ColorWheelDraft({
    this.selectedColorArgb,
    this.previewing = false,
  });

  /// 色轮当前选中的颜色（null = 尚未选色）。
  final int? selectedColorArgb;

  /// 是否处于预览态（true = 只改显示，不落盘）。
  final bool previewing;

  bool get hasColor => selectedColorArgb != null;

  ColorWheelDraft copyWith({int? selectedColorArgb, bool? previewing}) {
    return ColorWheelDraft(
      selectedColorArgb: selectedColorArgb ?? this.selectedColorArgb,
      previewing: previewing ?? this.previewing,
    );
  }
}

class AppearanceSettings {
  const AppearanceSettings({
    this.texture = TextureKind.frostedGlass,
    this.textureParams = const TextureParams(),
    this.activePresetId,
    this.userPresets = const <SkinPreset>[],
    this.backgroundImages = const <BackgroundImageItem>[],
    this.activeBackgroundImageId,
    this.backgroundImageEnabled = false,
    this.backgroundRotation = const BackgroundRotationSettings(),
    this.dynamicPalette,
    this.useDynamicTintOnCard = true,
    this.tintCornerStrength = 0.6,
    this.ambientSpotsEnabled = true,
    this.ambientSpotStyle = AmbientSpotStyle.softBlobs,
    this.ambientSpotStrength = 0.20,
    this.ambientSpotPeriodSeconds = 36,
    this.ambientSpotScale = 1.0,
    this.ambientOpacity = 0.5,
    this.cardOpacity = 1.0,
    this.cardColorArgb,
    this.glassBlurEnabled = true,
    this.particlesEnabled = true,
    this.particleDensity = ParticleDensity.standard,
    this.coverPaletteMode = CoverPaletteMode.full,
    this.backgroundColorMode = BackgroundColorMode.followCover,
    this.backgroundColorArgb,
  });

  /// 当前质感类型（默认毛玻璃，最接近规格描述的中间层效果）。
  final TextureKind texture;

  /// 当前质感参数。
  final TextureParams textureParams;

  /// 当前生效的配色方案 ID（null = 使用主题默认）。
  final String? activePresetId;

  /// 用户自定义配色方案列表（内置方案不存这里）。
  final List<SkinPreset> userPresets;

  /// 用户添加的背景图片列表。
  final List<BackgroundImageItem> backgroundImages;

  /// 当前选中的背景图片 ID（背景来源为 userImage 时使用）。
  final String? activeBackgroundImageId;

  /// 背景图总开关（v0.9.5 用户反馈：设了背景图后没法关，只能换一张）。
  ///
  /// 关掉 = 回到"中性底 + 取色渐变"，图片与选择都保留，
  /// 下次打开开关仍然是原来那张——不是删图。
  /// v0.18.11：默认关闭——首次启动或未自定义过时走纯色底，不铺壁纸；
  /// 用户手动打开过会被存成 true 并一直保留，不会被这里改回去。
  final bool backgroundImageEnabled;

  /// 背景图自动轮换设置（规格 B4；默认关闭）。
  final BackgroundRotationSettings backgroundRotation;

  /// 最近一次动态取色结果（全 App 共享）。
  final DynamicPalette? dynamicPalette;

  /// 「取封面颜色全局染色」总开关（默认开启）。
  ///
  /// 注意语义（v0.9.5 用户明确要求）：染色**不是把颜色整片铺在卡片上**，
  /// 而是从卡片**左上角**开始的一小片光，明度与饱和度向外渐弱到透明。
  final bool useDynamicTintOnCard;

  /// 左上角染色的强度（0–1，默认 0.6）。
  final double tintCornerStrength;

  /// 是否启用中间层光斑（还受中间层透明度 >30% 条件约束）。
  final bool ambientSpotsEnabled;

  /// 中间层光斑风格（柔和光斑 / 极光 / 光环 / 聚光 / 散景）。
  final AmbientSpotStyle ambientSpotStyle;

  /// 光斑强弱（0.06–0.45，默认 0.20）。
  ///
  /// 直接决定光斑层的最大不透明度：越小越若有若无，越大越明显。
  /// 设置页给"轻 / 中 / 强"三档（0.10 / 0.20 / 0.34）。
  /// 注意它和"中间层透明度"是两个独立维度——后者是雾面厚薄。
  final double ambientSpotStrength;

  /// 光斑一轮漂移的时长（秒，8–90，默认 36）。
  ///
  /// 用户要的"刷新时间"：一轮走完回到起点的时间。调长后光斑变化更慢、更安静。
  final int ambientSpotPeriodSeconds;

  /// 光斑覆盖范围倍率（0.6–1.6，默认 1.0）。
  ///
  /// 作用于光斑半径与铺开程度：<1 更集中在中部，>1 铺满更多屏幕区域。
  final double ambientSpotScale;

  /// 中间层透明度（0–1，默认 0.5）。
  ///
  /// 具体含义：背景之上那一层"雾面"的不透明度——越大背景图/光晕被压得越淡、
  /// 卡片越干净；越小背景越显眼。光斑是否显示也由它决定（>0.3 才显示）。
  final double ambientOpacity;

  /// 卡片 / 按钮 / 弹窗层的表面透明度（0.55–1，默认 1 = 完全不透明）。
  ///
  /// 与材质叠加：材质决定的基底透明度再乘本值。
  final double cardOpacity;

  /// 卡片层底色（ARGB；null = 跟随主题 surface）。
  ///
  /// v0.9.7 用户要求"卡片层增加颜色选项，由用户自己选色"：
  /// 选中后所有卡片/按钮/弹窗的表面都用这个颜色打底，
  /// 材质纹理与左上角取色光仍然叠加在它上面（不冲突）。
  final int? cardColorArgb;

  /// 底部标签卡（GlassDock）是否开真模糊。
  ///
  /// 桌面默认真模糊，可手动关（降级为纯色卡）；移动端低端机 / 老版安卓自动降级。
  final bool glassBlurEnabled;

  /// 氛围粒子总开关（v1.0.5 第五轮）：关掉后粒子层不渲染、也不跑 Ticker。
  final bool particlesEnabled;

  /// 粒子密度档位（轻盈 / 标准 / 丰富）。
  final ParticleDensity particleDensity;

  /// 封面氛围取色强度（v1.0.5：关闭 / 50% / 100%，默认 100%）。
  ///
  /// 只影响氛围层（播放页背景、首页氛围底、歌词遮罩）与八种光效取色；
  /// 导航栏、按钮强调色、EQ 状态色、语义色一律不受它控制。
  final CoverPaletteMode coverPaletteMode;

  /// 背景底色来源（跟随封面 / 中性 / 自定义）。
  final BackgroundColorMode backgroundColorMode;

  /// 自定义背景底色（ARGB；仅 [backgroundColorMode] == custom 时使用）。
  final int? backgroundColorArgb;

  /// 当前生效的背景图（没有或开关关闭则 null）。
  ///
  /// v0.11.0：优先按"内置图"解析——内置图不在 [backgroundImages] 列表里，
  /// 之前只查列表会把它当成"图丢了"，首页就退回中性底。
  BackgroundImageItem? get activeBackgroundImage {
    if (!backgroundImageEnabled) return null;
    final id = activeBackgroundImageId;
    // v0.16.8：没选过图（id 为空）时默认用本平台的内置演示图，
    // 而不是退回干巴巴的中性底；用户可在外观设置里关闭或换成自己的图。
    if (id == null) {
      final defaults = BuiltInBackgrounds.forPlatform;
      return defaults.isEmpty ? null : defaults.first;
    }
    final builtIn = BuiltInBackgrounds.byId(id);
    if (builtIn != null) {
      // 第十二批：内置图按端分配——手机端选不出横版内置图（反之亦然），
      // 旧数据里存了另一端的 ID 时不生效（退回中性底），不会出现"用错方向"。
      return BuiltInBackgrounds.matchesPlatform(builtIn) ? builtIn : null;
    }
    for (final image in backgroundImages) {
      if (image.imageId == id) return image;
    }
    return null;
  }

  /// 已选中的背景图（不论开关是否打开，用于设置页展示"当前选择"）。
  BackgroundImageItem? get selectedBackgroundImage {
    final id = activeBackgroundImageId;
    if (id == null) {
      final defaults = BuiltInBackgrounds.forPlatform;
      return defaults.isEmpty ? null : defaults.first;
    }
    final builtIn = BuiltInBackgrounds.byId(id);
    if (builtIn != null) {
      return BuiltInBackgrounds.matchesPlatform(builtIn) ? builtIn : null;
    }
    for (final image in backgroundImages) {
      if (image.imageId == id) return image;
    }
    return null;
  }

  /// 可选的背景图全集：**本平台的**演示图在前、用户图在后（界面一处遍历即可）。
  ///
  /// 第十二批用户要求：手机端不出现横版演示图、电脑端不出现竖版演示图；
  /// 用户自己导入的图片不遵守这个规则（全部显示）。
  List<BackgroundImageItem> get allBackgroundImages =>
      <BackgroundImageItem>[...BuiltInBackgrounds.forPlatform, ...backgroundImages];

  AppearanceSettings copyWith({
    TextureKind? texture,
    TextureParams? textureParams,
    String? activePresetId,
    List<SkinPreset>? userPresets,
    List<BackgroundImageItem>? backgroundImages,
    String? activeBackgroundImageId,
    bool? backgroundImageEnabled,
    BackgroundRotationSettings? backgroundRotation,
    DynamicPalette? dynamicPalette,
    bool? useDynamicTintOnCard,
    double? tintCornerStrength,
    bool? ambientSpotsEnabled,
    AmbientSpotStyle? ambientSpotStyle,
    double? ambientSpotStrength,
    int? ambientSpotPeriodSeconds,
    double? ambientSpotScale,
    double? ambientOpacity,
    double? cardOpacity,
    int? cardColorArgb,
    bool? glassBlurEnabled,
    bool? particlesEnabled,
    ParticleDensity? particleDensity,
    CoverPaletteMode? coverPaletteMode,
    BackgroundColorMode? backgroundColorMode,
    int? backgroundColorArgb,
    bool clearActivePreset = false,
    bool clearActiveImage = false,
    bool clearCardColor = false,
  }) {
    return AppearanceSettings(
      texture: texture ?? this.texture,
      textureParams: textureParams ?? this.textureParams,
      activePresetId:
          clearActivePreset ? null : (activePresetId ?? this.activePresetId),
      userPresets: userPresets ?? this.userPresets,
      backgroundImages: backgroundImages ?? this.backgroundImages,
      activeBackgroundImageId: clearActiveImage
          ? null
          : (activeBackgroundImageId ?? this.activeBackgroundImageId),
      backgroundImageEnabled:
          backgroundImageEnabled ?? this.backgroundImageEnabled,
      backgroundRotation: backgroundRotation ?? this.backgroundRotation,
      dynamicPalette: dynamicPalette ?? this.dynamicPalette,
      useDynamicTintOnCard: useDynamicTintOnCard ?? this.useDynamicTintOnCard,
      tintCornerStrength: tintCornerStrength ?? this.tintCornerStrength,
      ambientSpotsEnabled: ambientSpotsEnabled ?? this.ambientSpotsEnabled,
      ambientSpotStyle: ambientSpotStyle ?? this.ambientSpotStyle,
      ambientSpotStrength: ambientSpotStrength ?? this.ambientSpotStrength,
      ambientSpotPeriodSeconds:
          ambientSpotPeriodSeconds ?? this.ambientSpotPeriodSeconds,
      ambientSpotScale: ambientSpotScale ?? this.ambientSpotScale,
      ambientOpacity: ambientOpacity ?? this.ambientOpacity,
      cardOpacity: cardOpacity ?? this.cardOpacity,
      cardColorArgb:
          clearCardColor ? null : (cardColorArgb ?? this.cardColorArgb),
      glassBlurEnabled: glassBlurEnabled ?? this.glassBlurEnabled,
      particlesEnabled: particlesEnabled ?? this.particlesEnabled,
      particleDensity: particleDensity ?? this.particleDensity,
      coverPaletteMode: coverPaletteMode ?? this.coverPaletteMode,
      backgroundColorMode: backgroundColorMode ?? this.backgroundColorMode,
      backgroundColorArgb: backgroundColorArgb ?? this.backgroundColorArgb,
    );
  }
}

/// 氛围粒子密度档位（v1.0.5 第五轮）。
///
/// light = 轻盈（数量少、更安静），standard = 标准，rich = 丰富（含更多流星）。
enum ParticleDensity { light, standard, rich }