// 数据层/取数仓库：屏幕常亮与屏幕钉住接口（规格十二·补 C2 的 wakelock / lock task 位）。
import '../../核心层/多语言/多语言服务.dart';
//
// 需求：
//   - 防息屏保持常亮：**全平台**（番茄钟、沉浸式歌词、大播放界面都用得上）；
//   - 安卓真·屏幕钉住（lock task）：留后期位，iOS/桌面不支持。
//
// 本阶段只定义接口与平台能力判断，不实现任何原生调用、不引入 wakelock 依赖。
// 实装时：常亮走各平台官方能力或宽松协议插件（引入前核对 LICENSE 并登记）；
//        屏幕钉住走 Android 平台通道（DevicePolicyManager.startLockTask）。

/// 屏幕常亮接口（KeepAwakeService）。
///
/// 实现约定：
/// 1. **引用计数**：多个页面可能同时要求常亮（番茄钟 + 沉浸式歌词），
///    实现方应内部计数，最后一个释放时才真正允许息屏；
/// 2. 失败不抛给 UI 主流程，只返回 false 并记录（常亮失败不影响功能）；
/// 3. 应用退到后台时应自动释放（避免用户忘了关导致耗电）。
abstract class KeepAwakeService {
  /// 当前平台是否支持常亮（本项目要求全平台可做；不可用时 UI 应提示）。
  bool get supported;

  /// 当前是否处于常亮生效状态。
  bool get isActive;

  /// 申请常亮（可重复调用，内部计数）。
  /// 参数 [reason]：申请原因（'pomodoro' / 'immersiveLyrics' / 'nowPlaying'），便于日志排查。
  Future<bool> acquire(String reason);

  /// 释放常亮（与 acquire 成对调用；计数归零才真正释放）。
  Future<void> release(String reason);

  /// 强制释放全部（页面异常退出时的兜底，避免常亮泄漏）。
  Future<void> releaseAll();
}

/// 屏幕钉住接口（LockTaskService）——**仅安卓**，后期实装。
///
/// 说明：真·屏幕钉住属于系统级能力（Android lock task mode），
/// iOS/Windows/macOS/Linux 没有等价能力，因此 [supported] 恒为 false；
/// UI 必须置灰并显示说明，不能假装生效。
abstract class LockTaskService {
  /// 当前平台是否支持屏幕钉住。
  bool get supported;

  /// 当前是否处于钉住状态。
  bool get isPinned;

  /// 进入钉住模式（可能弹系统确认框）。
  /// 返回 true 表示已进入。
  Future<bool> enter();

  /// 退出钉住模式。
  Future<void> exit();
}

/// 平台能力登记（ScreenCapabilities）：把"哪端能做什么"集中一处。
///
/// 用途：UI 直接查这里决定置灰/提示，避免各页面写 `if (Platform.isAndroid)` 散落。
class ScreenCapabilities {
  const ScreenCapabilities._();

  /// 某平台是否支持常亮（本项目目标：全部支持，实现由插件/原生能力提供）。
  static bool keepAwakeSupported(String platformKey) {
    const known = <String>{'android', 'ios', 'macos', 'windows', 'linux'};
    return known.contains(platformKey);
  }

  /// 某平台是否支持屏幕钉住（仅安卓）。
  static bool lockTaskSupported(String platformKey) => platformKey == 'android';

  /// 不支持屏幕钉住时给用户的说明。
  static String lockTaskNote(String platformKey) {
    if (lockTaskSupported(platformKey)) return t('支持屏幕钉住（需系统授权）。');
    return t('当前平台不支持屏幕钉住；已改为"保持屏幕常亮"。');
  }
}
