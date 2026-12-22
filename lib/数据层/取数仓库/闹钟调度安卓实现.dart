// 数据层/取数仓库：闹钟调度 Android 实现（AlarmManager 精确触发，模块8）。
//
// 通道约定（见 android/.../AlarmBridge.kt）：
//   MethodChannel 'aricove/alarm'      —— 注册/取消/权限；
//   EventChannel   'aricove/alarmEvents' —— 系统到点事件回推；
//   MethodChannel 'aricove/keepawake'   —— FLAG_KEEP_SCREEN_ON 常亮。
//
// 如实边界：
//   · Android 12+ 需"闹钟和提醒"特殊权限；未授予时原生降级 10 分钟窗口近似触发，
//     本实现 schedule 前不阻止（权限引导由 UI 层调 requestPermissions），但
//     hasRequiredPermissions() 为 false 时 UI 应提示"可能延迟响铃"；
//   · 设备重启会清掉系统闹钟计划：应用启动时 AlarmController 调 rescheduleAll 恢复；
//   · iOS/桌面实现后续分端接入；factory 对其余平台仍返回 null（UI 置灰）。

import 'package:flutter/services.dart';

import '../../核心层/工具/应用日志.dart';
import '../数据模型/音乐闹钟模型.dart';
import '常亮与屏幕固定接口.dart';
import '闹钟调度接口.dart';
import '../../核心层/多语言/多语言服务.dart';

/// Android AlarmManager 调度器（AndroidAlarmScheduler）。
class AndroidAlarmScheduler implements AlarmScheduler {
  AndroidAlarmScheduler._();

  static final AndroidAlarmScheduler instance = AndroidAlarmScheduler._();

  static const MethodChannel _method = MethodChannel('aricove/alarm');
  static const EventChannel _events = EventChannel('aricove/alarmEvents');

  /// 触发事件流（惰性创建，保持单一订阅广播）。
  Stream<AlarmTriggerEvent>? _triggerStream;

  @override
  bool get supportsExactWake => true;

  @override
  Future<bool> hasRequiredPermissions() async {
    try {
      return await _method.invokeMethod<bool>('hasExactPermission') ?? false;
    } on PlatformException catch (e) {
      AppLog.w('alarm', '精确闹钟权限查询失败', detail: '$e');
      return false;
    }
  }

  @override
  Future<bool> requestPermissions() async {
    try {
      return await _method.invokeMethod<bool>('requestExactPermission') ?? false;
    } on PlatformException catch (e) {
      AppLog.w('alarm', '精确闹钟权限引导失败', detail: '$e');
      return false;
    }
  }

  @override
  Future<void> schedule(MusicAlarm alarm, DateTime nextTriggerAt) async {
    if (!alarm.enabled) {
      // 禁用闹钟不该被调度：调用方过滤，这里再拦一道（防御）。
      return;
    }
    try {
      final ok = await _method.invokeMethod<bool>('scheduleExact', <String, Object?>{
        'alarmId': alarm.alarmId,
        'epochMs': nextTriggerAt.millisecondsSinceEpoch,
      });
      if (ok != true) {
        throw AlarmScheduleException(t('系统未能注册该闹钟计划'));
      }
      AppLog.i('alarm', '已注册精确闹钟',
          detail: '${alarm.alarmId} @ $nextTriggerAt');
    } on PlatformException catch (e) {
      throw AlarmScheduleException(
        t('系统注册闹钟失败：{0}').replaceAll('{0}', '${e.message ?? e.code}'),
        needsPermission: e.code == 'schedule_failed',
      );
    }
  }

  @override
  Future<void> cancel(String alarmId) async {
    try {
      await _method.invokeMethod<bool>(
          'cancelExact', <String, Object?>{'alarmId': alarmId});
    } on PlatformException catch (e) {
      // 取消失败只记日志：残留计划最多触发一次，响铃页可关闭。
      AppLog.w('alarm', '取消闹钟计划失败', detail: '$alarmId: $e');
    }
  }

  @override
  Future<void> cancelAll() async {
    // 通道未提供 cancelAll：由调用方按闹钟列表逐条 cancel（覆盖式注册也安全）。
  }

  @override
  Future<void> rescheduleAll(List<MusicAlarm> alarms) async {
    for (final alarm in alarms) {
      if (!alarm.enabled) continue;
      final next = _nextTriggerFor(alarm, DateTime.now());
      if (next != null) {
        await schedule(alarm, next);
      }
    }
  }

  @override
  Future<void> snooze(String alarmId, int minutes) async {
    final at = DateTime.now().add(Duration(minutes: minutes));
    try {
      await _method.invokeMethod<bool>('scheduleExact', <String, Object?>{
        'alarmId': alarmId,
        'epochMs': at.millisecondsSinceEpoch,
      });
    } on PlatformException catch (e) {
      throw AlarmScheduleException(t('贪睡注册失败：{0}').replaceAll('{0}', '${e.message ?? e.code}'));
    }
  }

  @override
  Future<void> stopRinging() async {
    try {
      // 撤掉到点通知（播放停止由播放器状态层处理）。
      await _method.invokeMethod<bool>('stopRingingNotification');
    } on PlatformException catch (e) {
      AppLog.w('alarm', '停止响铃通知失败', detail: '$e');
    }
  }

  @override
  Stream<AlarmTriggerEvent> get triggers {
    return _triggerStream ??= _events
        .receiveBroadcastStream()
        .map<AlarmTriggerEvent>((raw) {
          if (raw is! Map) {
            return AlarmTriggerEvent(
                alarmId: '', triggeredAt: DateTime.now());
          }
          final id = raw['alarmId'];
          final at = raw['triggeredAt'];
          return AlarmTriggerEvent(
            alarmId: id is String ? id : '',
            triggeredAt: at is int
                ? DateTime.fromMillisecondsSinceEpoch(at)
                : DateTime.now(),
          );
        });
  }

  /// 下次触发时间计算（与状态层规则一致；此处复用状态层纯函数的简化版，
  /// 避免取数仓库反向依赖状态层——规则为：逐日找 enabled 且 matchesDate 的未来时刻）。
  DateTime? _nextTriggerFor(MusicAlarm alarm, DateTime from) {
    for (var offset = 0; offset <= 7; offset++) {
      final day =
          DateTime(from.year, from.month, from.day).add(Duration(days: offset));
      final candidate =
          DateTime(day.year, day.month, day.day, alarm.hour, alarm.minute);
      if (!candidate.isAfter(from)) continue;
      if (alarm.repeat.kind == AlarmRepeatKind.once && offset > 0) return null;
      if (!alarm.repeat.matchesDate(candidate)) continue;
      return candidate;
    }
    return null;
  }
}

/// 屏幕常亮 Android 实现（FLAG_KEEP_SCREEN_ON；引用计数，模块8）。
///
/// 说明：不引入 wakelock_plus，直接走自家平台通道（零新依赖）；
/// 桌面/iOS 的常亮后续分端接入（工厂返回 null → 控制器降级为不常亮）。
class KeepAwakeAndroid implements KeepAwakeService {
  KeepAwakeAndroid._();

  static final KeepAwakeAndroid instance = KeepAwakeAndroid._();

  static const MethodChannel _method = MethodChannel('aricove/keepawake');

  final Map<String, int> _reasonCounts = <String, int>{};
  bool _active = false;

  @override
  bool get supported => true;

  @override
  bool get isActive => _active;

  @override
  Future<bool> acquire(String reason) async {
    _reasonCounts[reason] = (_reasonCounts[reason] ?? 0) + 1;
    if (_active) return true;
    final ok = await _set(true);
    if (ok) {
      _active = true;
      AppLog.i('keepawake', '屏幕常亮开启', detail: reason);
    }
    return ok;
  }

  @override
  Future<void> release(String reason) async {
    final count = _reasonCounts[reason] ?? 0;
    if (count <= 1) {
      _reasonCounts.remove(reason);
    } else {
      _reasonCounts[reason] = count - 1;
    }
    if (_reasonCounts.isEmpty && _active) {
      final ok = await _set(false);
      if (ok) {
        _active = false;
        AppLog.i('keepawake', '屏幕常亮释放');
      }
    }
  }

  @override
  Future<void> releaseAll() async {
    _reasonCounts.clear();
    if (_active) {
      await _set(false);
      _active = false;
    }
  }

  Future<bool> _set(bool on) async {
    try {
      return await _method
              .invokeMethod<bool>('setKeepScreenOn', <String, Object?>{'on': on}) ??
          false;
    } on PlatformException catch (e) {
      AppLog.w('keepawake', '常亮设置失败（不影响功能）', detail: '$e');
      return false;
    } on MissingPluginException {
      // 非 Android 平台无该通道：如实返回 false。
      return false;
    }
  }
}

/// 屏幕常亮服务工厂：Android → 平台通道实现；其余平台 → null（降级不常亮，
/// UI 查能力说明如实提示；桌面/iOS 后续分端接入）。
class KeepAwakeServiceFactory {
  const KeepAwakeServiceFactory._();

  static KeepAwakeService? forPlatform(String platformKey) {
    if (platformKey == 'android') return KeepAwakeAndroid.instance;
    return null;
  }
}
