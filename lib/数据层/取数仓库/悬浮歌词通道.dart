// 数据层/取数仓库：悬浮歌词通道（规格十二·补 C3）。
//
// 职责：把"要在屏幕上显示一行歌词"这件事，转成平台能力调用：
//   - 安卓：系统级悬浮窗（需"显示在其他应用上层"权限）；
//   - 其余平台：降级为 **App 内浮层**（不需要任何权限，只在应用内可见）。
//
// 本阶段只定义通道接口与降级判定，不实现悬浮窗、不申请权限、不做拖动。

import '../数据模型/悬浮歌词模型.dart';

/// 悬浮歌词通道抽象（FloatingLyricsGateway）。
///
/// 实现约定（实装时）：
/// 1. 桌面悬浮窗只由安卓实现类负责（平台通道）；其余平台实现类只做"应用内浮层"的数据下发；
/// 2. 权限未授予时 [show] 必须返回 false 并给出原因，**不得静默失败**；
/// 3. 悬浮层仅显示歌词文本，不接收播放控制命令（避免绕过状态层）；
/// 4. 更新频率应与歌词行变化同步（逐行更新），不要每帧推送，省电。
abstract class FloatingLyricsGateway {
  /// 当前平台的能力位（UI 据此决定文案与置灰项）。
  FloatingLyricsCapability get capability;

  /// 桌面悬浮窗权限是否已授予（非安卓平台恒为 true 或无意义）。
  Future<bool> isOverlayPermissionGranted();

  /// 请求桌面悬浮窗权限（仅安卓；其余平台直接返回 false 并提示不可用）。
  Future<bool> requestOverlayPermission();

  /// 显示悬浮歌词。
  ///
  /// 参数 [config]：字号/颜色/透明度/位置等；实现方需先 [config.sanitized] 再使用。
  /// 参数 [text]：当前行歌词；参数 [nextText]：下一行（config.showNextLine 为 true 时使用）。
  /// 返回 false 表示未能显示（权限不足/平台不支持），调用方应提示用户并关闭开关。
  Future<bool> show(
    FloatingLyricsConfig config, {
    required String text,
    String? nextText,
  });

  /// 更新歌词文本（拖动/换行时不必重建悬浮层）。
  Future<void> updateText(String text, {String? nextText});

  /// 更新样式/位置参数（用户在设置里改字号、拖动后保存位置时调用）。
  Future<void> updateConfig(FloatingLyricsConfig config);

  /// 隐藏悬浮歌词（关闭开关、退出应用时调用）。
  Future<void> hide();
}

/// 通道工厂（FloatingLyricsGatewayFactory）。
///
/// 本阶段恒返回 null —— 表示实现尚未落地；
/// 状态层与 UI 必须处理 null（开关置灰并提示），不得空指针崩溃。
class FloatingLyricsGatewayFactory {
  const FloatingLyricsGatewayFactory._();

  /// 按平台取实现。
  /// TODO(悬浮歌词实装阶段)：
  ///   - android → 平台通道实现（WindowManager + 前台服务 + 权限申请）；
  ///   - 其余 → 应用内浮层实现（OverlayEntry，无需权限）。
  static FloatingLyricsGateway? forPlatform(String platformKey) {
    return null;
  }

  /// 该平台实际会使用哪种形态（用于设置页文案，避免用户误解）。
  static FloatingLyricsMode modeForPlatform(String platformKey) {
    final capability = FloatingLyricsCapability.byPlatform[platformKey];
    if (capability == null) return FloatingLyricsMode.inAppOverlay;
    return capability.supportsDesktopOverlay
        ? FloatingLyricsMode.desktopOverlay
        : FloatingLyricsMode.inAppOverlay;
  }
}
