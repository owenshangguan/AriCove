// 统一接口层：外观皮肤接口（仅改视觉，纯数据）。
// 规格文档第八节第1条。皮肤引擎/外部能力经此接口改视觉，
// 只能提交纯数据（SkinData），不能接触组件实现与状态层内部。

import '../核心层/主题/明暗模式.dart' show BrightnessMode;

/// 皮肤数据（SkinData）：一套完整外观描述，纯数据、可序列化。
class SkinData {
  const SkinData({
    this.primaryColor,
    this.backgroundColor,
    this.textColor,
    this.accentColor,
    this.cardColor,
    this.dividerColor,
    this.cornerRadius,
    this.fontFamily,
    this.spacingScale,
    this.backgroundConfig,
    this.brightnessMode,
  });

  /// 配色配置（均为 ARGB int；null = 使用当前主题默认值）。
  final int? primaryColor; // 主色
  final int? backgroundColor; // 背景色
  final int? textColor; // 文字色
  final int? accentColor; // 强调色
  final int? cardColor; // 卡片底色
  final int? dividerColor; // 分隔线色

  /// 圆角配置（全局基础圆角，像素；影响卡片/按钮/输入框等圆角）。
  final double? cornerRadius;

  /// 字体配置（字族名；须为已注册字体，否则回退到默认回退链）。
  final String? fontFamily;

  /// 间距配置（全局间距系数，1.0 = 默认；影响卡片间距、列表行距）。
  final double? spacingScale;

  /// 背景配置（首页背景来源：0=纯色 1=动态取色 2=用户图片）。
  final int? backgroundConfig;

  /// 明暗模式（浅色/深色/跟随系统；切换时整套配色联动）。
  final BrightnessMode? brightnessMode;

  SkinData copyWith({
    int? primaryColor,
    int? backgroundColor,
    int? textColor,
    int? accentColor,
    int? cardColor,
    int? dividerColor,
    double? cornerRadius,
    String? fontFamily,
    double? spacingScale,
    int? backgroundConfig,
    BrightnessMode? brightnessMode,
  }) {
    return SkinData(
      primaryColor: primaryColor ?? this.primaryColor,
      backgroundColor: backgroundColor ?? this.backgroundColor,
      textColor: textColor ?? this.textColor,
      accentColor: accentColor ?? this.accentColor,
      cardColor: cardColor ?? this.cardColor,
      dividerColor: dividerColor ?? this.dividerColor,
      cornerRadius: cornerRadius ?? this.cornerRadius,
      fontFamily: fontFamily ?? this.fontFamily,
      spacingScale: spacingScale ?? this.spacingScale,
      backgroundConfig: backgroundConfig ?? this.backgroundConfig,
      brightnessMode: brightnessMode ?? this.brightnessMode,
    );
  }
}

/// 外观皮肤接口（SkinApi）。
/// UI 适配阶段实现；实现位置：核心层/主题/应用主题.dart 消费 SkinData。
abstract class SkinApi {
  /// 读取当前生效的皮肤数据。
  Future<SkinData> readSkin();

  /// 应用皮肤数据（仅改视觉；经设置状态层持久化，重启保留）。
  Future<void> applySkin(SkinData skin);
}
