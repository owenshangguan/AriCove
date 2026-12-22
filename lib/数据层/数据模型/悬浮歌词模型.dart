// 数据层/数据模型：悬浮歌词（规格十二·补 C3，跨端降级）。
import '../../核心层/多语言/多语言服务.dart';
//
// 需求要点：
//   - 安卓：真·桌面悬浮窗（需悬浮窗权限，可拖动、可调字号/颜色/透明度/位置记忆）；
//   - iOS / Windows / macOS / Linux：无桌面悬浮窗，降级为 **App 内可拖动歌词浮层**；
//   - 歌词滚动速度可手动调整；**点击歌词不跳转**（tapToSeek 默认 false）；
//   - 本阶段只建开关、参数结构、平台能力位与通道接口（见 取数仓库/悬浮歌词通道.dart）。
//
// 不实现：悬浮窗创建、权限申请、拖动、渲染。

/// 悬浮歌词模式（FloatingLyricsMode）。
enum FloatingLyricsMode {
  /// 系统级桌面悬浮窗（仅安卓）
  desktopOverlay,

  /// App 内浮层（其余平台的降级形态：只在应用内可见）
  inAppOverlay,

  /// 关闭
  off,
}

/// 悬浮歌词配置（FloatingLyricsConfig）：挂在设置状态层持久化。
class FloatingLyricsConfig {
  const FloatingLyricsConfig({
    this.enabled = false,
    this.fontSize = 18.0,
    this.textColor = 0xFFFFFFFF,
    this.opacity = 0.9,
    this.positionX = 0.5,
    this.positionY = 0.15,
    this.locked = false,
    this.clickThrough = true,
    this.showNextLine = false,
    this.maxWidthRatio = 0.8,
    this.scrollSpeed = 1.0,
    this.tapToSeek = false,
    this.lineCount = 2,
    this.underline = false,
  });

  /// 是否启用悬浮歌词（默认关闭）。
  /// 调参影响：打开时安卓需先获得悬浮窗权限，未授权须提示并保持关闭。
  final bool enabled;

  /// 字号（逻辑像素）。默认 18。
  /// 调参影响：12–32 较合理；过大会遮挡内容，过小在桌面上看不清。
  final double fontSize;

  /// 文字颜色（ARGB int）。默认白色。
  /// 说明：桌面悬浮窗背景不可控，**文字对比色需按悬浮窗自身背景计算**，
  /// 用户可手动调（见 核心层/工具/对比色工具.dart 的对比色建议接口）。
  final int textColor;

  /// 整体不透明度（0.1–1.0）。默认 0.9。
  /// 调参影响：过低影响可读性；建议不低于 0.4。
  final double opacity;

  /// 水平位置（0–1，相对屏幕宽度；0 = 最左，1 = 最右）。默认居中 0.5。
  final double positionX;

  /// 垂直位置（0–1，相对屏幕高度；0 = 顶部，1 = 底部）。默认靠上 0.15。
  final double positionY;

  /// 是否锁定位置（锁定后拖动无效，防误碰）。
  final bool locked;

  /// 是否点击穿透（true = 触摸穿过悬浮层，不打断下方操作）。
  /// 调参影响：true 时无法点悬浮层选中/拖动，需从设置页解锁；桌面场景通常用 true。
  final bool clickThrough;

  /// 是否显示下一句歌词（双行模式）。
  final bool showNextLine;

  /// 最大宽度（占屏幕宽度比例，0.3–1.0）。默认 0.8。
  /// 调参影响：太长会占满整行；歌词换行策略由渲染层决定。
  final double maxWidthRatio;

  /// 歌词滚动速度倍率（0.5–2.0，默认 1.0）。**用户可手动调整**（规格 C3）。
  /// 调参影响：>1 滚动更快（适合快歌），<1 更从容；只影响滚动动画节奏，
  /// 不改变逐行时间轴本身。
  final double scrollSpeed;

  /// 点击歌词是否跳转到该句播放位置。默认 **false**：点击歌词**不跳转**（规格 C3）。
  /// 说明：规格要求"点击歌词不跳转"，这里显式成参数位并默认关；
  /// 即便未来放开，也应只在应用内浮层启用（桌面悬浮窗点击穿透时本就收不到点击）。
  final bool tapToSeek;

  /// 系统悬浮窗最多显示几行（1–4；默认 2）。
  /// 用户反馈"显示几行要交给用户自己选"，这里落到真实参数。
  final int lineCount;

  /// 是否给歌词加下划线（默认关）。
  final bool underline;

  /// 根据平台能力给出实际生效的模式。
  ///
  /// 参数 [capability]：当前平台能力位。
  /// 规则：未启用 → off；安卓且支持桌面悬浮 → desktopOverlay；其余 → inAppOverlay。
  FloatingLyricsMode resolveMode(FloatingLyricsCapability capability) {
    if (!enabled) return FloatingLyricsMode.off;
    if (capability.supportsDesktopOverlay) {
      return FloatingLyricsMode.desktopOverlay;
    }
    return FloatingLyricsMode.inAppOverlay;
  }

  /// 夹紧后的可写入参数（防 UI 传越界值导致渲染异常）。
  FloatingLyricsConfig sanitized() {
    return FloatingLyricsConfig(
      enabled: enabled,
      fontSize: fontSize.clamp(10.0, 48.0),
      textColor: textColor,
      opacity: opacity.clamp(0.1, 1.0),
      positionX: positionX.clamp(0.0, 1.0),
      positionY: positionY.clamp(0.0, 1.0),
      locked: locked,
      clickThrough: clickThrough,
      showNextLine: showNextLine,
      maxWidthRatio: maxWidthRatio.clamp(0.3, 1.0),
      scrollSpeed: scrollSpeed.clamp(0.5, 2.0).toDouble(),
      tapToSeek: tapToSeek,
      lineCount: lineCount.clamp(1, 4),
      underline: underline,
    );
  }

  FloatingLyricsConfig copyWith({
    bool? enabled,
    double? fontSize,
    int? textColor,
    double? opacity,
    double? positionX,
    double? positionY,
    bool? locked,
    bool? clickThrough,
    bool? showNextLine,
    double? maxWidthRatio,
    double? scrollSpeed,
    bool? tapToSeek,
    int? lineCount,
    bool? underline,
  }) {
    return FloatingLyricsConfig(
      enabled: enabled ?? this.enabled,
      fontSize: fontSize ?? this.fontSize,
      textColor: textColor ?? this.textColor,
      opacity: opacity ?? this.opacity,
      positionX: positionX ?? this.positionX,
      positionY: positionY ?? this.positionY,
      locked: locked ?? this.locked,
      clickThrough: clickThrough ?? this.clickThrough,
      showNextLine: showNextLine ?? this.showNextLine,
      maxWidthRatio: maxWidthRatio ?? this.maxWidthRatio,
      scrollSpeed: scrollSpeed ?? this.scrollSpeed,
      tapToSeek: tapToSeek ?? this.tapToSeek,
      lineCount: lineCount ?? this.lineCount,
      underline: underline ?? this.underline,
    );
  }
}

/// 悬浮歌词平台能力（FloatingLyricsCapability）。
///
/// 桌面悬浮窗是**平台强差异项**：只有安卓能真正盖在别的应用上；
/// 其余平台一律降级为 App 内浮层，UI 必须如实说明（不能承诺桌面上能看）。
class FloatingLyricsCapability {
  const FloatingLyricsCapability({
    required this.platformKey,
    required this.supportsDesktopOverlay,
    required this.requiresOverlayPermission,
    required this.noteForUi,
  });

  /// 平台标识。
  final String platformKey;

  /// 是否支持系统级桌面悬浮窗。
  final bool supportsDesktopOverlay;

  /// 是否需要用户授予"显示在其他应用上层"权限。
  final bool requiresOverlayPermission;

  /// 给用户看的降级说明（非安卓平台展示）。
  final String noteForUi;

  /// 各平台能力占位。
  static final Map<String, FloatingLyricsCapability> byPlatform =
      <String, FloatingLyricsCapability>{
    'android': FloatingLyricsCapability(
      platformKey: 'android',
      supportsDesktopOverlay: true,
      requiresOverlayPermission: true,
      noteForUi: t('需授予"显示在其他应用上层"权限，否则仅在应用内显示。'),
    ),
    'ios': FloatingLyricsCapability(
      platformKey: 'ios',
      supportsDesktopOverlay: false,
      requiresOverlayPermission: false,
      noteForUi: t('iOS 不支持桌面悬浮窗，已降级为应用内可拖动歌词浮层。'),
    ),
    'macos': FloatingLyricsCapability(
      platformKey: 'macos',
      supportsDesktopOverlay: false,
      requiresOverlayPermission: false,
      noteForUi: t('macOS 暂不支持桌面悬浮窗，已降级为应用内浮层。'),
    ),
    'windows': FloatingLyricsCapability(
      platformKey: 'windows',
      supportsDesktopOverlay: false,
      requiresOverlayPermission: false,
      noteForUi: t('Windows 暂不支持桌面悬浮窗，已降级为应用内浮层。'),
    ),
    'linux': FloatingLyricsCapability(
      platformKey: 'linux',
      supportsDesktopOverlay: false,
      requiresOverlayPermission: false,
      noteForUi: t('Linux 暂不支持桌面悬浮窗，已降级为应用内浮层。'),
    ),
  };
}
