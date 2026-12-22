// 模块8 测试：闹钟调度状态机 / 番茄钟真实计时 / 模型 JSON 往返。
// 调度器用 fake 注入（不触真实平台通道）；Timer 用 FakeAsync 控制。

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:local_music_player/数据层/数据模型/番茄钟模型.dart';
import 'package:local_music_player/数据层/数据模型/音乐闹钟模型.dart';
import 'package:local_music_player/数据层/取数仓库/闹钟调度安卓实现.dart';
import 'package:local_music_player/数据层/取数仓库/闹钟调度接口.dart';
import 'package:local_music_player/状态层/闹钟番茄状态/闹钟番茄状态.dart';

/// 可注入的假调度器：记录调用序列、手动派发触发事件。
class FakeAlarmScheduler implements AlarmScheduler {
  final List<String> scheduled = <String>[];
  final List<String> cancelled = <String>[];
  final StreamController<AlarmTriggerEvent> _events =
      StreamController<AlarmTriggerEvent>.broadcast();

  @override
  bool get supportsExactWake => true;

  @override
  Future<bool> hasRequiredPermissions() async => true;

  @override
  Future<bool> requestPermissions() async => true;

  @override
  Future<void> schedule(MusicAlarm alarm, DateTime nextTriggerAt) async {
    scheduled.add(alarm.alarmId);
  }

  @override
  Future<void> cancel(String alarmId) async {
    cancelled.add(alarmId);
  }

  @override
  Future<void> cancelAll() async {}

  @override
  Future<void> rescheduleAll(List<MusicAlarm> alarms) async {}

  @override
  Future<void> snooze(String alarmId, int minutes) async {
    scheduled.add(alarmId);
  }

  @override
  Future<void> stopRinging() async {}

  @override
  Stream<AlarmTriggerEvent> get triggers => _events.stream;

  void fire(String alarmId) {
    _events.add(AlarmTriggerEvent(
        alarmId: alarmId, triggeredAt: DateTime.now()));
  }
}

MusicAlarm _alarm({
  String id = 'a1',
  int hour = 7,
  int minute = 30,
  AlarmRepeatKind kind = AlarmRepeatKind.daily,
}) {
  return MusicAlarm(
    alarmId: id,
    hour: hour,
    minute: minute,
    repeat: AlarmRepeat(kind: kind),
  );
}

void main() {
  setUp(() {
    // 番茄钟常亮注入 null：测试环境无平台通道（避免 Binding 未初始化崩溃）。
    PomodoroController.keepAwakeResolver = () => null;
  });

  tearDown(() {
    // 恢复默认解析器与回调，避免影响其它测试文件。
    PomodoroController.keepAwakeResolver =
        () => KeepAwakeServiceFactory.forPlatform('unknown');
    AlarmController.schedulerResolver =
        () => AlarmSchedulerFactory.forPlatform('unknown');
    AlarmController.onRingStart = null;
    AlarmController.onRingStop = null;
    PomodoroController.onPhaseCompleted = null;
  });

  group('模型 JSON 往返', () {
    test('MusicAlarm toJson/fromJson 保留全部关键字段', () {
      final alarm = MusicAlarm(
        alarmId: 'x1',
        hour: 6,
        minute: 45,
        label: '起床',
        repeat: AlarmRepeat(kind: AlarmRepeatKind.custom, customDays: {1, 3, 5}),
        ringSource: AlarmRingSource(
            kind: AlarmRingSourceKind.singleSong, songId: 'song-9'),
        fadeInSeconds: 20,
        snoozeMinutes: 10,
        volumePercent: 80,
      );
      final restored = MusicAlarm.fromJson(alarm.toJson());
      expect(restored.alarmId, 'x1');
      expect(restored.hour, 6);
      expect(restored.minute, 45);
      expect(restored.label, '起床');
      expect(restored.repeat.kind, AlarmRepeatKind.custom);
      expect(restored.repeat.customDays, {1, 3, 5});
      expect(restored.ringSource.kind, AlarmRingSourceKind.singleSong);
      expect(restored.ringSource.songId, 'song-9');
      expect(restored.fadeInSeconds, 20);
      expect(restored.volumePercent, 80);
    });

    test('MusicAlarm.fromJson 坏数据回落默认值不抛出', () {
      final a = MusicAlarm.fromJson(<String, Object?>{
        'alarmId': 'bad',
        'hour': 'not-int',
        'volumePercent': 500,
      });
      expect(a.hour, 7); // 默认
      expect(a.volumePercent, 100); // 夹紧
      expect(MusicAlarm.fromJson(null).alarmId, 'invalid');
    });

    test('PomodoroConfig JSON 往返 + 越界夹紧', () {
      const config = PomodoroConfig(
        workMinutes: 50,
        shortBreakMinutes: 8,
        keepScreenOn: false,
        promptStyle: CompletionPromptStyle.vibration,
        autoStartNext: true,
      );
      final restored = PomodoroConfig.fromJson(config.toJson());
      expect(restored.workMinutes, 50);
      expect(restored.shortBreakMinutes, 8);
      expect(restored.keepScreenOn, false);
      expect(restored.promptStyle, CompletionPromptStyle.vibration);
      expect(restored.autoStartNext, true);
      final clamped = PomodoroConfig.fromJson(
          <String, Object?>{'workMinutes': 99999});
      expect(clamped.workMinutes, PomodoroConfig.maxWorkMinutes);
    });
  });

  group('nextTriggerFor 规则', () {
    test('当天已过 → 明天同时刻', () {
      final alarm = _alarm(kind: AlarmRepeatKind.daily);
      final from = DateTime(2026, 11, 25, 8, 0); // 07:30 已过
      final next = nextTriggerFor(alarm, from);
      expect(next, DateTime(2026, 11, 26, 7, 30));
    });

    test('一次性闹钟当天时刻已过 → null（不推到明天）', () {
      final alarm = _alarm(kind: AlarmRepeatKind.once);
      expect(
          nextTriggerFor(alarm, DateTime(2026, 11, 25, 8, 0)), isNull);
    });

    test('工作日规则跳过周末', () {
      final alarm = _alarm(kind: AlarmRepeatKind.workdays, hour: 9, minute: 0);
      // 2026-11-27 是周五：9 点已过 → 下次是下周一 2026-11-30。
      final next = nextTriggerFor(alarm, DateTime(2026, 11, 27, 10, 0));
      expect(next, DateTime(2026, 11, 30, 9, 0));
    });

    test('自定义周几只命中所选日', () {
      final alarm = MusicAlarm(
        alarmId: 'c1',
        hour: 12,
        minute: 0,
        repeat: AlarmRepeat(kind: AlarmRepeatKind.custom, customDays: {1}),
      );
      // 2026-11-25 是周三 → 下一个周一 2026-11-30。
      final next = nextTriggerFor(alarm, DateTime(2026, 11, 25, 13, 0));
      expect(next, DateTime(2026, 11, 30, 12, 0));
    });
  });

  group('闹钟控制器（fake 调度器）', () {
    test('新增/停用/删除闹钟的调度调用序列', () async {
      final fake = FakeAlarmScheduler();
      AlarmController.schedulerResolver = () => fake;
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(alarmStateProvider.notifier);
      await Future<void>.delayed(Duration.zero); // 等启动恢复微任务
      expect(fake.scheduled, isEmpty);

      final err = await notifier.addAlarm(_alarm());
      expect(err, isNull, reason: '新增不应报错');
      expect(fake.scheduled, ['a1'], reason: '启用闹钟应立即注册计划');
      expect(notifier.state.alarms.length, 1);

      await notifier.setAlarmEnabled('a1', false);
      expect(fake.cancelled, ['a1'], reason: '停用应取消计划');

      await notifier.removeAlarm('a1');
      expect(notifier.state.alarms, isEmpty);
    });

    test('触发 → 响铃 → 60 秒自动停 → 3 分钟后再响一次 → 关闭', () {
      fakeAsync((async) {
        final fake = FakeAlarmScheduler();
        AlarmController.schedulerResolver = () => fake;
        var ringStarts = 0;
        var ringStops = 0;
        AlarmController.onRingStart = (_) => ringStarts++;
        AlarmController.onRingStop = () => ringStops++;

        final container = ProviderContainer();
        final notifier = container.read(alarmStateProvider.notifier);
        async.flushMicrotasks();
        notifier
            .addAlarm(_alarm(id: 'ring1'))
            .then((_) => fake.fire('ring1'));
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 10));

        expect(notifier.state.runtime.isRinging, isTrue);
        expect(ringStarts, 1);

        // 响 60 秒后自动停铃（未关闭）。
        async.elapse(const Duration(seconds: 61));
        expect(notifier.state.runtime.isRinging, isTrue,
            reason: '停铃后仍是"响铃中"状态（stoppedButNotDismissed）');
        expect(
            notifier.state.runtime.stoppedButNotDismissed, isTrue);
        expect(ringStops, 1);

        // 3 分钟后未关闭 → 再响一次（且只一次）。
        async.elapse(const Duration(seconds: 181));
        expect(ringStarts, 2, reason: '停铃 3 分钟未关应再响一次');
        expect(notifier.state.runtime.stoppedButNotDismissed, isFalse);

        // 再响 60 秒自动停后不再触发第三次。
        async.elapse(const Duration(seconds: 61 + 181 + 5));
        expect(ringStarts, 2, reason: '再响次数固定 1 次');

        // 手动关闭 → 彻底停。
        notifier.dismissRinging();
        async.flushMicrotasks();
        expect(notifier.state.runtime.isRinging, isFalse);
        container.dispose();
      });
    });

    test('贪睡：停铃并按贪睡间隔再触发', () {
      fakeAsync((async) {
        final fake = FakeAlarmScheduler();
        AlarmController.schedulerResolver = () => fake;
        var ringStarts = 0;
        AlarmController.onRingStart = (_) => ringStarts++;

        final container = ProviderContainer();
        final notifier = container.read(alarmStateProvider.notifier);
        async.flushMicrotasks();
        notifier
            .addAlarm(_alarm(id: 'sn1'))
            .then((_) => fake.fire('sn1'));
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 10));
        expect(ringStarts, 1);

        notifier.snooze('sn1');
        async.flushMicrotasks();
        expect(notifier.state.runtime.isRinging, isFalse,
            reason: '贪睡应先停铃');
        expect(notifier.state.runtime.isSnoozing, isTrue);

        // 贪睡 5 分钟后（应用内兜底计时）再响。
        async.elapse(const Duration(minutes: 5, seconds: 2));
        expect(ringStarts, 2);
        container.dispose();
      });
    });

    test('当前平台无调度器时新增闹钟返回明确错误（不假成功）', () async {
      AlarmController.schedulerResolver = () => null;
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(alarmStateProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      final err = await notifier.addAlarm(_alarm());
      expect(err, isNotNull);
      expect(err, contains('平台'));
    });
  });

  group('番茄钟控制器', () {
    test('计时走秒 → 到时切阶段 + 完成回调 + autoStartNext 续计时', () {
      fakeAsync((async) {
        var completions = 0;
        PomodoroController.onPhaseCompleted = (_, __) => completions++;
        final container = ProviderContainer();
        final notifier = container.read(pomodoroStateProvider.notifier);
        notifier.setConfig(const PomodoroConfig(
            workMinutes: 1, shortBreakMinutes: 1, autoStartNext: true));
        notifier.start();
        expect(notifier.state.runtime.isRunning, isTrue);

        async.elapse(const Duration(seconds: 61));
        expect(completions, 1, reason: '工作阶段结束应回调一次');
        expect(notifier.state.runtime.phase, PomodoroPhase.shortBreak);
        expect(notifier.state.runtime.isRunning, isTrue,
            reason: 'autoStartNext 应自动开始休息');
        expect(notifier.state.runtime.completedWorkCycles, 1);

        async.elapse(const Duration(seconds: 61));
        expect(completions, 2);
        expect(notifier.state.runtime.phase, PomodoroPhase.work);
        container.dispose();
      });
    });

    test('暂停保留剩余时间；重置恢复完整时长', () {
      fakeAsync((async) {
        final container = ProviderContainer();
        final notifier = container.read(pomodoroStateProvider.notifier);
        notifier.setConfig(const PomodoroConfig(workMinutes: 1));
        notifier.start();
        async.elapse(const Duration(seconds: 10));
        notifier.pause();
        async.flushMicrotasks();
        final left = notifier.state.runtime.remaining;
        expect(left.inSeconds, inInclusiveRange(49, 51));
        expect(notifier.state.runtime.isRunning, isFalse);

        notifier.reset();
        expect(notifier.state.runtime.remaining,
            const Duration(minutes: 1));
        container.dispose();
      });
    });
  });
}
