// 功能模块：播放器控制——锁屏/通知栏控制（占位）。
// 后台、锁屏、通知栏控制基于 audio_service；本阶段只留接入位置与契约说明，
// 第三阶段接入时必须对照 audio_service 官方文档实现，不得臆造底层调用。

/// 锁屏/通知栏控制接入点（LockScreenControlStub；占位类，实现第三阶段补齐）。
///
/// 接入约定：
/// - 初始化位置：主入口.dart（程序启动后、runApp 前）。
/// - 状态同步：锁屏/通知栏显示内容与播放器状态层保持单向一致
///   （状态层 → 通知；通知栏按钮动作 → 状态层下发，双向均不绕过状态层）。
/// - 事件只上报，不打断播放主流程。
class LockScreenControlStub {
  LockScreenControlStub._();

  /// 初始化后台音频服务（占位）。
  static Future<void> initialize() async {
    // TODO(第三阶段)：对照 audio_service 官方文档实现 AudioHandler。
    throw UnimplementedError('LockScreenControlStub.initialize 尚未实现');
  }
}
