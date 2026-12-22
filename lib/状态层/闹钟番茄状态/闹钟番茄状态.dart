// 状态层：闹钟与番茄钟状态（全 App 唯一数据存放处）。
//
// 规格十二·补 C1/C2 + 模块8（第二批实装）：
//   - 音乐闹钟：持久化 + AlarmManager 精确调度（Android）+ 触发事件订阅 +
//     响铃状态机（响 1 分钟自动停 → 3 分钟未关再响一次 → 彻底停）+ 贪睡；
//   - 番茄钟：真实计时（结束时刻校正，不受定时器漂移影响）+ 常亮申请/释放 +
//     阶段完成回调（提示音/震动由应用层播放）。
//
// 播放接线纪律：状态层**不直接读播放器/曲库 provider**（构建期互读坑），
// 通过静态回调网关（onRingStart / onRingStop / onPhaseCompleted）由应用层注册。

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/工具/应用日志.dart';
import '../../核心层/工具/平台判定.dart';
import '../../数据层/数据模型/番茄钟模型.dart';
import '../../数据层/数据模型/音乐闹钟模型.dart';
import '../../数据层/取数仓库/闹钟番茄持久仓库.dart';
import '../../数据层/取数仓库/常亮与屏幕固定接口.dart';
import '../../数据层/取数仓库/闹钟调度安卓实现.dart';
import '../../数据层/取数仓库/闹钟调度接口.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 闹钟状态数据（AlarmStateData）。
class AlarmStateData {
  const AlarmStateData({
    this.alarms = const <MusicAlarm>[],
    this.runtime = const AlarmRuntimeState(),
    required this.platformKey,
    this.scheduleSupported = false,
  });

  /// 全部闹钟（含禁用项；调度时只取 enabled）。
  final List<MusicAlarm> alarms;

  /// 运行态（正在响 / 贪睡中）。
  final AlarmRuntimeState runtime;

  /// 当前平台（决定调度能力与提示文案）。
  final String platformKey;

  /// 当前平台是否有系统调度器（false → 新增闹钟入口置灰并提示）。
  final bool scheduleSupported;

  /// 已启用的闹钟（按时间升序，便于 UI 显示"下一个闹钟"）。
  List<MusicAlarm> get enabledAlarms {
    final list = alarms.where((a) => a.enabled).toList()
      ..sort((a, b) => (a.hour * 60 + a.minute) - (b.hour * 60 + b.minute));
    return list;
  }

  /// 平台能力说明（UI 直接展示）。
  AlarmPlatformCapability get capability =>
      AlarmPlatformCapability.byPlatform[platformKey] ??
      AlarmPlatformCapability(
        platformKey: 'unknown',
        exactWakeSupported: false,
        backgroundPlaybackSupported: false,
        noteForUi: t('当前平台未登记闹钟能力，无法保证准时响铃。'),
      );

  /// 下一个将触发的启用闹钟（列表展示"下一个"）。
  MusicAlarm? get nextAlarm {
    DateTime? best;
    MusicAlarm? bestAlarm;
    for (final a in enabledAlarms) {
      final t = nextTriggerFor(a, DateTime.now());
      if (t != null && (best == null || t.isBefore(best))) {
        best = t;
        bestAlarm = a;
      }
    }
    return bestAlarm;
  }

  AlarmStateData copyWith({
    List<MusicAlarm>? alarms,
    AlarmRuntimeState? runtime,
    bool? scheduleSupported,
  }) {
    return AlarmStateData(
      alarms: alarms ?? this.alarms,
      runtime: runtime ?? this.runtime,
      platformKey: platformKey,
      scheduleSupported: scheduleSupported ?? this.scheduleSupported,
    );
  }
}

/// 闹钟控制器（AlarmController）——模块8 实装。
class AlarmController extends Notifier<AlarmStateData> {
  /// 调度器解析（测试可注入 fake；默认按平台取真实实现）。
  static AlarmScheduler? Function() schedulerResolver =
      () => AlarmSchedulerFactory.forPlatform(PlatformKeys.current);

  /// 响铃开始回调（应用层注册）：参数为触发闹钟；应用层负责选歌播放与响铃音量。
  static void Function(MusicAlarm alarm)? onRingStart;

  /// 响铃结束回调（自动停铃/贪睡/手动关闭都会走）：应用层恢复音量与暂停播放。
  static void Function()? onRingStop;

  /// 权限引导回调（应用层注册）：调度发现缺权限时通知 UI 弹说明。
  static void Function()? onNeedsPermission;

  /// 常亮服务（触发响铃时短暂不需要；桌面/iOS 为 null → 跳过）。
  static KeepAwakeService? keepAwakeResolver() =>
      KeepAwakeServiceFactory.forPlatform(PlatformKeys.current);

  Timer? _ringStopTimer;
  Timer? _reRingTimer;
  StreamSubscription<AlarmTriggerEvent>? _triggerSub;

  @override
  AlarmStateData build() {
    final scheduler = schedulerResolver();
    ref.onDispose(() {
      _triggerSub?.cancel();
      _ringStopTimer?.cancel();
      _reRingTimer?.cancel();
    });
    // 持久化读取与触发订阅都是异步：微任务执行，不阻塞首帧。
    Future.microtask(() async {
      await _restore(scheduler);
      await _subscribeTriggers(scheduler);
    });
    return AlarmStateData(
      platformKey: PlatformKeys.current,
      scheduleSupported: scheduler != null,
    );
  }

  /// 启动恢复：读持久化闹钟 + 按列表重注册系统计划（重启后系统计划被清，靠这里恢复）。
  Future<void> _restore(AlarmScheduler? scheduler) async {
    final alarms = await AlarmPomodoroStore.loadAlarms();
    state = state.copyWith(alarms: alarms);
    if (scheduler != null && alarms.isNotEmpty) {
      try {
        await scheduler.rescheduleAll(
            alarms.where((a) => a.enabled).toList());
        AppLog.i('alarm', '闹钟计划已恢复',
            detail: '${alarms.where((a) => a.enabled).length} 条启用中');
      } on AlarmScheduleException catch (e) {
        AppLog.w('alarm', '闹钟计划恢复失败', detail: '$e');
        onNeedsPermission?.call();
      }
    }
  }

  Future<void> _subscribeTriggers(AlarmScheduler? scheduler) async {
    if (scheduler == null) return;
    try {
      _triggerSub = scheduler.triggers.listen(_handleTrigger);
    } catch (e) {
      AppLog.w('alarm', '触发事件订阅失败（该平台可能不支持）', detail: '$e');
    }
  }

  /// 系统到点：进入响铃状态 + 通知应用层播放。
  Future<void> _handleTrigger(AlarmTriggerEvent event) async {
    final alarm = _findAlarm(event.alarmId);
    if (alarm == null || !alarm.enabled) return;
    // 同一分钟去重（系统重复派发防护）。
    final last = state.runtime.lastTriggeredAt;
    if (last != null &&
        alarm.alarmId == state.runtime.ringingAlarmId &&
        event.triggeredAt.difference(last).inMinutes.abs() < 1) {
      return;
    }
    await _beginRinging(alarm, event.triggeredAt);
  }

  /// 进入响铃（触发/再响共用）。
  Future<void> _beginRinging(MusicAlarm alarm, DateTime at) async {
    state = state.copyWith(
      runtime: state.runtime.copyWith(
        ringingAlarmId: alarm.alarmId,
        lastTriggeredAt: at,
        clearSnooze: true,
        stoppedButNotDismissed: false,
      ),
    );
    onRingStart?.call(alarm);
    // 响铃自动停止（规格 C1：默认 60 秒）。
    _ringStopTimer?.cancel();
    _ringStopTimer = Timer(
      Duration(seconds: alarm.ringStopSeconds),
      () => _autoStopRinging(alarm),
    );
  }

  /// 响铃到时自动停止；若用户未关闭且再响次数未用完，倒计时后再响一次。
  void _autoStopRinging(MusicAlarm alarm) {
    onRingStop?.call();
    state = state.copyWith(
      runtime: state.runtime.copyWith(stoppedButNotDismissed: true),
    );
    if (state.runtime.reRingUsed) return;
    _reRingTimer?.cancel();
    _reRingTimer = Timer(
      Duration(seconds: alarm.reRingAfterSeconds),
      () async {
        if (state.runtime.ringingAlarmId != alarm.alarmId) return;
        if (!state.runtime.stoppedButNotDismissed) return;
        state = state.copyWith(
          runtime: state.runtime.copyWith(
            reRingUsed: true, // 只再响一次（规格 C1），先标记防重复。
            stoppedButNotDismissed: false,
          ),
        );
        await _beginRinging(alarm, DateTime.now());
      },
    );
  }

  /// 新增一条闹钟：入库 + 持久化 + 立即调度。
  Future<String?> addAlarm(MusicAlarm alarm) async {
    return _upsertAlarm(alarm);
  }

  /// 更新一条闹钟（按 alarmId 覆盖）。
  Future<String?> updateAlarm(MusicAlarm alarm) async {
    return _upsertAlarm(alarm);
  }

  /// 统一落库+调度（返回 null 成功；返回错误文案给 UI 展示，不假成功）。
  Future<String?> _upsertAlarm(MusicAlarm alarm) async {
    final exists = _findAlarm(alarm.alarmId) != null;
    state = state.copyWith(
      alarms: exists
          ? [
              for (final a in state.alarms)
                a.alarmId == alarm.alarmId ? alarm : a,
            ]
          : <MusicAlarm>[...state.alarms, alarm],
    );
    final err = await _persistAndSchedule(alarm);
    if (err == null) {
      try {
        await AlarmPomodoroStore.saveAlarms(state.alarms);
      } catch (e) {
        return t('保存失败：{0}').replaceAll('{0}', '${e}');
      }
    }
    return err;
  }

  /// 删除一条闹钟（同时取消系统计划）。
  Future<void> removeAlarm(String alarmId) async {
    schedulerResolver()?.cancel(alarmId);
    state = state.copyWith(
      alarms: state.alarms.where((a) => a.alarmId != alarmId).toList(),
    );
    try {
      await AlarmPomodoroStore.saveAlarms(state.alarms);
    } catch (e) {
      AppLog.w('alarm', '删除后保存失败', detail: '$e');
    }
  }

  /// 启用/停用闹钟（启用→按规则调度；停用→取消计划）。
  Future<String?> setAlarmEnabled(String alarmId, bool enabled) async {
    final alarm = _findAlarm(alarmId);
    if (alarm == null) return null;
    return _upsertAlarm(alarm.copyWith(enabled: enabled));
  }

  /// 调度单条（启用→覆盖式注册下次触发；禁用→取消）。返回错误文案或 null。
  Future<String?> _persistAndSchedule(MusicAlarm alarm) async {
    final scheduler = schedulerResolver();
    if (scheduler == null) {
      return t('当前平台暂不支持系统闹钟（依赖应用运行，后续版本接入）');
    }
    final granted = await scheduler.hasRequiredPermissions();
    if (!granted) {
      // 权限缺失仍允许保存（原生降级近似触发），但必须如实提示并可引导授权。
      onNeedsPermission?.call();
    }
    try {
      if (alarm.enabled) {
        final next = nextTriggerFor(alarm, DateTime.now());
        if (next == null) {
          // 一次性闹钟时刻已过：自动停用，不假装已设。
          final disabled = alarm.copyWith(enabled: false);
          state = state.copyWith(
            alarms: [
              for (final a in state.alarms)
                a.alarmId == alarm.alarmId ? disabled : a,
            ],
          );
          return null;
        }
        await scheduler.schedule(alarm, next);
      } else {
        await scheduler.cancel(alarm.alarmId);
      }
      return null;
    } on AlarmScheduleException catch (e) {
      return e.message;
    }
  }

  /// 贪睡（响铃中点"再睡一会"）：停铃 + 定时再触发。
  Future<void> snooze(String alarmId) async {
    final alarm = _findAlarm(alarmId);
    if (alarm == null) return;
    final until = DateTime.now().add(Duration(minutes: alarm.snoozeMinutes));
    _ringStopTimer?.cancel();
    _reRingTimer?.cancel();
    onRingStop?.call();
    schedulerResolver()?.stopRinging();
    state = state.copyWith(
      runtime: state.runtime.copyWith(
        clearRinging: true,
        stoppedButNotDismissed: false,
        snoozedUntil: until,
        reRingUsed: false,
      ),
    );
    try {
      await schedulerResolver()?.snooze(alarmId, alarm.snoozeMinutes);
    } on AlarmScheduleException catch (e) {
      AppLog.w('alarm', '贪睡注册失败', detail: '$e');
    }
    // 系统计划外兜底：应用内计时再响（App 在前台时保证响）。
    Timer(Duration(minutes: alarm.snoozeMinutes), () async {
      if (state.runtime.snoozedUntil == null) return;
      state = state.copyWith(
        runtime: state.runtime.copyWith(clearSnooze: true),
      );
      await _beginRinging(alarm, DateTime.now());
    });
  }

  /// 关闭当前响铃（用户点"关闭"）：彻底停，不再响。
  Future<void> dismissRinging() async {
    final ringingId = state.runtime.ringingAlarmId;
    _ringStopTimer?.cancel();
    _reRingTimer?.cancel();
    onRingStop?.call();
    schedulerResolver()?.stopRinging();
    state = state.copyWith(
      runtime: state.runtime.copyWith(
        clearRinging: true,
        clearSnooze: true,
        stoppedButNotDismissed: false,
        lastTriggeredAt: DateTime.now(),
      ),
    );
    // 一次性闹钟响过后自动停用（规格 C1）。
    if (ringingId != null) {
      final alarm = _findAlarm(ringingId);
      if (alarm != null &&
          alarm.repeat.kind == AlarmRepeatKind.once &&
          alarm.enabled) {
        await setAlarmEnabled(ringingId, false);
      }
    }
  }

  MusicAlarm? _findAlarm(String alarmId) {
    for (final a in state.alarms) {
      if (a.alarmId == alarmId) return a;
    }
    return null;
  }
}

/// 计算某条闹钟在 [from] 之后的下一次触发时间（纯函数，可单元测试）。
///
/// 规则：
///   - 从 from 开始，逐日往后找（最多 8 天，覆盖"自定义周几"最坏情况）；
///   - 当天的时分若已过，则看下一天；
///   - **一次性闹钟**只在当天未来时段触发，当天已过则返回 null（不推到明天）。
///
/// 参数 [alarm]：闹钟配置；参数 [from]：基准时间（测试可注入）。
DateTime? nextTriggerFor(MusicAlarm alarm, DateTime from) {
  for (var offset = 0; offset <= 7; offset++) {
    final day = DateTime(from.year, from.month, from.day)
        .add(Duration(days: offset));
    final candidate =
        DateTime(day.year, day.month, day.day, alarm.hour, alarm.minute);
    if (!candidate.isAfter(from)) {
      // 当天时刻已过：一次性闹钟不再触发；其余规则继续看下一天。
      if (alarm.repeat.kind == AlarmRepeatKind.once) return null;
      continue;
    }
    if (!alarm.repeat.matchesDate(candidate)) continue;
    return candidate;
  }
  return null;
}

/// 番茄钟状态数据（PomodoroStateData）。
class PomodoroStateData {
  const PomodoroStateData({
    this.config = const PomodoroConfig(),
    this.runtime = const PomodoroRuntimeState(),
    required this.platformKey,
    this.keepAwakeActive = false,
  });

  /// 用户配置（时长、自动开始、常亮等）。
  final PomodoroConfig config;

  /// 运行态（阶段、剩余时间、完成数）。
  final PomodoroRuntimeState runtime;

  /// 当前平台（能力位）。
  final String platformKey;

  /// 常亮是否真实生效（申请失败/平台不支持时 false，UI 如实提示）。
  final bool keepAwakeActive;

  /// 当前阶段进度（0–1）。
  double get progress => runtime.progressFor(config);

  PomodoroStateData copyWith({
    PomodoroConfig? config,
    PomodoroRuntimeState? runtime,
    bool? keepAwakeActive,
  }) {
    return PomodoroStateData(
      config: config ?? this.config,
      runtime: runtime ?? this.runtime,
      platformKey: platformKey,
      keepAwakeActive: keepAwakeActive ?? this.keepAwakeActive,
    );
  }
}

/// 番茄钟控制器（PomodoroController）——模块8 实装：真实计时 + 常亮。
class PomodoroController extends Notifier<PomodoroStateData> {
  /// 阶段完成回调（应用层注册）：参数为刚结束的阶段；应用层负责
  /// 提示音/震动/打断播放（规格 C2：短暂打断，默认不自动续播）。
  static void Function(PomodoroPhase finishedPhase, PomodoroConfig config)?
      onPhaseCompleted;

  /// 常亮服务解析（测试可注入 null；默认按平台取实现）。
  static KeepAwakeService? Function() keepAwakeResolver =
      () => KeepAwakeServiceFactory.forPlatform(PlatformKeys.current);

  Timer? _timer;
  DateTime? _endAt;
  KeepAwakeService? _keepAwake;

  @override
  PomodoroStateData build() {
    ref.onDispose(() {
      _timer?.cancel();
      _keepAwake?.release('pomodoro');
    });
    _keepAwake = keepAwakeResolver();
    const config = PomodoroConfig();
    return PomodoroStateData(
      config: config,
      runtime: PomodoroRuntimeState(
          remaining: config.durationOf(PomodoroPhase.work)),
      platformKey: PlatformKeys.current,
    );
  }

  /// 修改配置（时长等）。进行中的阶段不被强制重置；持久化异步落盘。
  Future<void> setConfig(PomodoroConfig config) async {
    final wasRunning = state.runtime.isRunning;
    state = state.copyWith(config: config);
    if (!wasRunning) {
      // 未在计时：新时长立即生效（重置展示值）。
      state = state.copyWith(
        runtime: state.runtime.copyWith(
            remaining: config.durationOf(state.runtime.phase)),
      );
    }
    try {
      await AlarmPomodoroStore.savePomodoroConfig(config);
    } catch (_) {
      // 写失败已由仓库层记日志；配置留在内存，本次会话仍可用。
    }
  }

  /// 启动/继续计时：常亮按配置申请；结束时刻固定（每秒校正，防漂移）。
  ///
  /// 说明：计时状态（isRunning/remaining/Timer）在同步段先行生效，常亮申请
  /// 结果异步后补（keepAwakeActive）——界面不被权限/通道延迟卡住。
  Future<void> start() async {
    if (state.runtime.isRunning) return;
    state = state.copyWith(
      runtime: state.runtime.copyWith(
        isRunning: true,
        startedAt: state.runtime.startedAt ?? clock.now(),
      ),
    );
    _endAt = clock.now().add(state.runtime.remaining);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    final keepAwake = _keepAwake;
    if (keepAwake != null && state.config.keepScreenOn) {
      final ok = await keepAwake.acquire('pomodoro');
      state = state.copyWith(keepAwakeActive: ok);
    }
  }

  /// 暂停计时。
  Future<void> pause() async {
    if (!state.runtime.isRunning) return;
    _timer?.cancel();
    _timer = null;
    await _syncRemainingFromClock();
    state = state.copyWith(runtime: state.runtime.copyWith(isRunning: false));
    await _releaseKeepAwakeIfNeeded();
  }

  /// 重置当前阶段（回到该阶段完整时长）。
  Future<void> reset() async {
    _timer?.cancel();
    _timer = null;
    _endAt = null;
    state = state.copyWith(
      runtime: state.runtime.copyWith(
        isRunning: false,
        remaining: state.config.durationOf(state.runtime.phase),
      ),
    );
    await _releaseKeepAwakeIfNeeded();
  }

  /// 每秒 tick：以结束时刻校正剩余时间（定时器漂移不累积）。
  void _tick() {
    final end = _endAt;
    if (end == null) return;
    final left = end.difference(clock.now());
    if (left <= Duration.zero) {
      state = state.copyWith(
        runtime: state.runtime.copyWith(remaining: Duration.zero),
      );
      _onPhaseTimeUp();
    } else {
      state = state.copyWith(runtime: state.runtime.copyWith(remaining: left));
    }
  }

  /// 阶段计时结束：完成计数/切阶段规则走 [advancePhase]，再通知应用层提示。
  void _onPhaseTimeUp() {
    _timer?.cancel();
    _timer = null;
    _endAt = null;
    final finishedPhase = state.runtime.phase;
    advancePhase();
    onPhaseCompleted?.call(finishedPhase, state.config);
    if (!state.runtime.isRunning) {
      // 未自动开始下一阶段：释放常亮（等用户再点开始）。
      // 异步执行即可（结果由 keepAwakeActive 反映）。
      Future.microtask(_releaseKeepAwakeIfNeeded);
    } else {
      // 自动开始下一阶段：续接常亮与新结束时刻。
      _endAt = clock.now().add(state.runtime.remaining);
      if (_keepAwake != null && state.config.keepScreenOn) {
        Future.microtask(() async {
          final ok = await _keepAwake!.acquire('pomodoro');
          state = state.copyWith(keepAwakeActive: ok);
        });
      }
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    }
  }

  /// 结束当前阶段并进入下一阶段（纯规则计算，不含计时）。
  ///
  /// 规则：
  ///   - 工作结束 → 完成数 +1；若达到长休息间隔则进入长休息，否则短休息；
  ///   - 休息结束 → 回到工作阶段。
  void advancePhase() {
    final current = state.runtime;
    if (current.phase == PomodoroPhase.work) {
      final completed = current.completedWorkCycles + 1;
      final nextPhase = state.config.shouldTakeLongBreak(completed)
          ? PomodoroPhase.longBreak
          : PomodoroPhase.shortBreak;
      state = state.copyWith(
        runtime: current.copyWith(
          phase: nextPhase,
          isRunning: state.config.autoStartNext,
          remaining: state.config.durationOf(nextPhase),
          completedWorkCycles: completed,
          startedAt: state.config.autoStartNext ? DateTime.now() : null,
        ),
      );
      return;
    }
    // 休息结束 → 回到工作
    state = state.copyWith(
      runtime: current.copyWith(
        phase: PomodoroPhase.work,
        isRunning: state.config.autoStartNext,
        remaining: state.config.durationOf(PomodoroPhase.work),
        startedAt: state.config.autoStartNext ? DateTime.now() : null,
      ),
    );
  }

  Future<void> _syncRemainingFromClock() async {
    final end = _endAt;
    if (end != null) {
      final left = end.difference(clock.now());
      state = state.copyWith(
        runtime: state.runtime.copyWith(
          remaining: left <= Duration.zero ? Duration.zero : left,
        ),
      );
    }
    _endAt = null;
  }

  Future<void> _releaseKeepAwakeIfNeeded() async {
    final keepAwake = _keepAwake;
    if (keepAwake == null) return;
    await keepAwake.release('pomodoro');
    state = state.copyWith(keepAwakeActive: false);
  }
}

/// 闹钟 Provider（全 App 唯一）。
final alarmStateProvider =
    NotifierProvider<AlarmController, AlarmStateData>(AlarmController.new);

/// 番茄钟 Provider（全 App 唯一）。
final pomodoroStateProvider =
    NotifierProvider<PomodoroController, PomodoroStateData>(
        PomodoroController.new);
