// 数据层/取数仓库：音乐闹钟调度接口（规格十二·补 C1 的"触发接口位"）。
//
// 职责边界：
//   - 把"某条闹钟下次何时该响"交给系统（Android AlarmManager / iOS 通知 / 桌面定时器）；
//   - 到点回调触发事件，由状态层决定"播哪首歌、怎么渐入"；
//   - **本阶段不实现任何调度**：接口、事件、平台能力判断先定死。
//
// 关键约束（务必遵守）：
//   1. 闹钟只播**本机曲库**内容，不依赖网络（断网也必须能响）；
//   2. 调度失败必须明确提示（如安卓未授予"精确闹钟"权限），不能假装已设；
//   3. 触发事件只做通知，不得拦截或打断正在进行的播放主流程。
//
// 平台差异（见 数据模型/音乐闹钟模型.dart 的 AlarmPlatformCapability）：
//   - Android：可精确定时（需 SCHEDULE_EXACT_ALARM 权限），支持后台响铃；
//   - iOS：不允许第三方抢占系统响铃，后台/被杀时可能不响，UI 必须如实说明；
//   - 桌面：依赖应用运行，系统睡眠时可能不响。

import '../数据模型/音乐闹钟模型.dart';
import '闹钟调度安卓实现.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 闹钟调度错误（AlarmScheduleException）。
class AlarmScheduleException implements Exception {
  const AlarmScheduleException(this.message, {this.needsPermission = false});

  /// 用户可读说明（页面直接展示）。
  final String message;

  /// 是否因为缺少系统权限（true → 应引导去系统设置授予）。
  final bool needsPermission;

  @override
  String toString() => 'AlarmScheduleException: $message';
}

/// 闹钟触发事件（AlarmTriggerEvent）。
///
/// 说明：事件只描述"哪条闹钟该响了"，不含播放动作；
/// 播放由状态层收到事件后经播放器状态层发起，避免调度层直接碰播放内核。
class AlarmTriggerEvent {
  const AlarmTriggerEvent({
    required this.alarmId,
    required this.triggeredAt,
    this.isSnooze = false,
  });

  /// 触发的是哪条闹钟。
  final String alarmId;

  /// 触发时间。
  final DateTime triggeredAt;

  /// 是否是贪睡后的再次触发（UI 可显示"贪睡中"）。
  final bool isSnooze;
}

/// 闹钟调度器抽象（AlarmScheduler）。
///
/// 实现约定（实装时）：
/// 1. 一个平台一个实现类（Android/iOS/桌面），由 [AlarmSchedulerFactory] 选择；
/// 2. 同一条闹钟重复调用 [schedule] 应"覆盖旧计划"，不产生重复触发；
/// 3. 应用重启后应能根据已保存的闹钟列表重新注册（实现方负责，调用方只调 [rescheduleAll]）。
abstract class AlarmScheduler {
  /// 当前平台是否支持精确唤醒（Android 通常 true，iOS/桌面 false）。
  bool get supportsExactWake;

  /// 当前是否已具备调度所需的权限（Android 精确闹钟权限等）。
  Future<bool> hasRequiredPermissions();

  /// 引导用户授予所需权限（跳系统设置页）。
  /// 返回 true 表示已授予；桌面/iOS 可返回 false 并给出说明。
  Future<bool> requestPermissions();

  /// 注册/覆盖一条闹钟的下次触发。
  ///
  /// 参数 [alarm]：已启用（enabled == true）的闹钟；调用方负责过滤禁用项。
  /// 参数 [nextTriggerAt]：计算好的下次触发时间（由状态层按重复规则算出，
  ///   不交给平台算，避免各平台对"工作日/自定义周几"的解释不一致）。
  /// 失败抛 [AlarmScheduleException]。
  Future<void> schedule(MusicAlarm alarm, DateTime nextTriggerAt);

  /// 取消某条闹钟的全部计划。
  Future<void> cancel(String alarmId);

  /// 取消所有闹钟计划（清空/重置用）。
  Future<void> cancelAll();

  /// 按当前闹钟列表重新注册全部计划（应用启动、时区变更、权限变更后调用）。
  Future<void> rescheduleAll(List<MusicAlarm> alarms);

  /// 贪睡：在 [minutes] 分钟后再次触发同一条闹钟。
  Future<void> snooze(String alarmId, int minutes);

  /// 停止当前响铃（用户点"关闭"）。
  Future<void> stopRinging();

  /// 触发事件流（状态层订阅；只监听，不拦截）。
  Stream<AlarmTriggerEvent> get triggers;
}

/// 调度器工厂（AlarmSchedulerFactory）：按平台返回实现。
///
/// 本阶段恒返回 null —— 表示"该平台实现尚未落地"；
/// 状态层与 UI 必须处理 null（置灰入口并提示），不得空指针崩溃。
class AlarmSchedulerFactory {
  const AlarmSchedulerFactory._();

  /// 取当前平台的调度器实现。
  ///
  /// 参数 [platformKey]：'android' / 'ios' / 'macos' / 'windows' / 'linux'。
  /// Android：AlarmManager 精确触发（见 闹钟调度安卓实现.dart）；
  /// iOS/桌面：尚未分端实装，返回 null（UI 置灰并如实提示，不得假装已设）。
  static AlarmScheduler? forPlatform(String platformKey) {
    if (platformKey == 'android') return AndroidAlarmScheduler.instance;
    return null;
  }

  /// 取某平台的能力说明（UI 直接展示，避免承诺做不到的事）。
  static AlarmPlatformCapability capabilityOf(String platformKey) {
    return AlarmPlatformCapability.byPlatform[platformKey] ??
        AlarmPlatformCapability(
          platformKey: 'unknown',
          exactWakeSupported: false,
          backgroundPlaybackSupported: false,
          noteForUi: t('当前平台未登记闹钟能力，无法保证准时响铃。'),
        );
  }
}
