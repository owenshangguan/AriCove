// 状态层：定时关闭（沉浸式界面里的 60 分钟圆盘）。
//
// 用户规划：「设置定时关闭时，无论是否播放音乐都显示一个圆形，一圈为 60 分钟，
// 标记出 15/30/45/60 四个刻度，里面有一个指针，拖动指针或点击圆形某位置时设定
// 定时停止播放并开始圆形倒计时；单击屏幕呼出 开始/停止 取消 按钮控件」。
//
// 语义（避免歧义）：
//   · 开始：按指针当前分钟数开始倒计时；到点暂停播放并自动退出倒计时；
//   · 停止：暂停倒计时但保留剩余时间（再点开始继续）；
//   · 取消：清空设定，回到"只用指针选时长"的状态（不停止音乐）。
//
// 用 DateTime 作为真源（不用每秒累减），息屏/后台回来不会漂。

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/工具/应用日志.dart';
import '../播放器状态/播放器状态.dart';

class SleepTimerState {
  const SleepTimerState({
    this.selectedMinutes = 30,
    this.endsAt,
    this.pausedRemaining,
    this.finished = false,
  });

  /// 指针当前指到的分钟数（1–60）。
  final int selectedMinutes;

  /// 倒计时截止时刻（null = 没在倒计时）。
  final DateTime? endsAt;

  /// 暂停时保留的剩余时长。
  final Duration? pausedRemaining;

  /// 是否刚刚到点结束（UI 用来显示"已停止播放"）。
  final bool finished;

  bool get running => endsAt != null;

  Duration get remaining {
    if (pausedRemaining != null) return pausedRemaining!;
    final end = endsAt;
    if (end == null) return Duration(minutes: selectedMinutes);
    final left = end.difference(clock.now());
    return left.isNegative ? Duration.zero : left;
  }

  /// 圆盘进度（剩余/总时长，1 = 满圈）。
  double get fraction {
    final total = selectedMinutes * 60;
    if (total <= 0) return 0;
    return (remaining.inSeconds / total).clamp(0.0, 1.0);
  }

  SleepTimerState copyWith({
    int? selectedMinutes,
    DateTime? endsAt,
    Duration? pausedRemaining,
    bool? finished,
    bool clearEndsAt = false,
    bool clearPaused = false,
  }) =>
      SleepTimerState(
        selectedMinutes: selectedMinutes ?? this.selectedMinutes,
        endsAt: clearEndsAt ? null : (endsAt ?? this.endsAt),
        pausedRemaining:
            clearPaused ? null : (pausedRemaining ?? this.pausedRemaining),
        finished: finished ?? this.finished,
      );
}

class SleepTimerController extends Notifier<SleepTimerState> {
  Timer? _ticker;

  @override
  SleepTimerState build() {
    ref.onDispose(() => _ticker?.cancel());
    return const SleepTimerState();
  }

  /// 指针拖动/点击设定分钟数（1–60）；倒计时中不允许改，先停止/取消。
  void setMinutes(int minutes) {
    if (state.running) return;
    state = state.copyWith(
      selectedMinutes: minutes.clamp(1, 60),
      finished: false,
      clearPaused: true,
    );
  }

  /// 开始（或从暂停继续）：到点暂停播放。
  void start() {
    if (state.running) return;
    final base = state.pausedRemaining ?? Duration(minutes: state.selectedMinutes);
    if (base.inSeconds <= 0) return;
    state = state.copyWith(
      endsAt: clock.now().add(base),
      finished: false,
      clearPaused: true,
    );
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    // 取证用：真机/模拟器日志里能看到"从哪一刻开始、倒计时多久"。
    AppLog.i('sleepTimer', '开始倒计时',
        detail: '设定=${state.selectedMinutes}分 剩余=${state.remaining.inMinutes}分');
  }

  /// 停止倒计时：保留剩余，可继续。
  void pause() {
    if (!state.running) return;
    final left = state.remaining;
    _ticker?.cancel();
    _ticker = null;
    state = state.copyWith(
      pausedRemaining: left,
      clearEndsAt: true,
      finished: false,
    );
    AppLog.i('sleepTimer', '暂停倒计时', detail: '剩余=${left.inMinutes}分');
  }

  /// 取消：清空设定（不停止音乐），回到"只等用户选时长"的未开始状态。
  void cancel() {
    _ticker?.cancel();
    _ticker = null;
    state = state.copyWith(
      clearEndsAt: true,
      clearPaused: true,
      finished: false,
    );
    AppLog.i('sleepTimer', '取消定时', detail: '已回到未开始状态');
  }

  void _tick() {
    if (!state.running) return;
    if (state.remaining.inSeconds > 0) {
      // 剩余时间在变：只推秒级心跳，让「运行中 · 剩余 mm:ss」和圆盘进度重画。
      // 不新建 SleepTimerState，避免每秒把整棵页面（歌词也在这棵树上）重建一次。
      ref.read(sleepTimerTickProvider.notifier).bump();
      return;
    }
    _ticker?.cancel();
    _ticker = null;
    // 到点后保留用户选的分钟数（旧写法 const SleepTimerState() 会把它冲回 30）。
    state = state.copyWith(clearEndsAt: true, clearPaused: true, finished: true);
    try {
      ref.read(playerStateProvider.notifier).pause();
      AppLog.i('sleepTimer', '定时关闭到点，已暂停播放');
    } catch (e) {
      AppLog.w('sleepTimer', '到点暂停播放失败', detail: '$e');
    }
  }
}

final sleepTimerProvider =
    NotifierProvider<SleepTimerController, SleepTimerState>(
        SleepTimerController.new);

/// 秒级心跳（v0.18.12 新增）：定时状态本身不变时，让「剩余 mm:ss」与圆盘进度
/// 也能每秒重画。单独一个 Provider 是为了不让整棵页面跟着重建。
class SleepTimerTick extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state = state + 1;
}

final sleepTimerTickProvider =
    NotifierProvider<SleepTimerTick, int>(SleepTimerTick.new);
