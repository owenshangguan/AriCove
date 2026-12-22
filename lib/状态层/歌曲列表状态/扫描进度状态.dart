// 状态层：扫描进度（ScanStatus，v1.0.2 新增）。
//
// 为什么单开一份而不是塞进 songListProvider：
//   曲库状态里挂着全部歌曲，扫描时"每发现一个文件就 copyWith 一次"会让
//   整棵曲库树重建——几千个文件的目录能重建几千次，正好是用户反馈的
//   "点了过一会儿才有反应"。进度条只关心三件事：是否在扫 / 已发现几首 /
//   扫了多久，独立成轻量 provider，并按 150ms 节流，刷新不足以拖慢扫描。
//
// 与曲库状态的分工：
//   · 曲库状态（songListProvider）：扫完之后的结果（歌曲列表、四态）。
//   · 本状态（scanStatusProvider）：扫的过程（进度条文案、结束提示）。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 扫描进度快照（不可变，供 UI watch）。
class ScanStatus {
  const ScanStatus({
    this.active = false,
    this.found = 0,
    this.elapsed = Duration.zero,
    this.doneNote,
  });

  /// 是否正在扫描。
  final bool active;

  /// 已发现（已通过格式过滤）的音频文件数。
  final int found;

  /// 已用时长（扫描进行中每 250ms 刷新一次）。
  final Duration elapsed;

  /// 刚结束时的一句话结果（"扫描完成：曲库 6 首 · 耗时 99 毫秒"）。
  ///
  /// 只有"扫描确实久到提示已上屏"时才给——6 首小库 100ms 扫完，
  /// 提示从未出现，也就没有结束提示，避免闪一下又消失。
  final String? doneNote;

  bool get hasDoneNote => (doneNote ?? '').isNotEmpty;

  ScanStatus copyWith({
    bool? active,
    int? found,
    Duration? elapsed,
    String? doneNote,
  }) {
    return ScanStatus(
      active: active ?? this.active,
      found: found ?? this.found,
      elapsed: elapsed ?? this.elapsed,
      doneNote: doneNote ?? this.doneNote,
    );
  }
}

/// 扫描进度控制器（ScanStatusNotifier）。
class ScanStatusNotifier extends Notifier<ScanStatus> {
  /// 计时器：扫描期间每 250ms 把"已扫描 X 秒"推上去（拿不到文件数时用户
  /// 靠它知道程序没死）。
  Timer? _ticker;

  DateTime? _startedAt;

  DateTime? _lastPushAt;

  @override
  ScanStatus build() {
    ref.onDispose(() {
      _ticker?.cancel();
      _ticker = null;
    });
    return const ScanStatus();
  }

  Duration get _elapsed {
    final start = _startedAt;
    if (start == null) return Duration.zero;
    return DateTime.now().difference(start);
  }

  /// 开始一次扫描（重置计数与计时）。
  void begin() {
    _ticker?.cancel();
    _startedAt = DateTime.now();
    _lastPushAt = null;
    state = const ScanStatus(active: true);
    _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!state.active) return;
      state = state.copyWith(elapsed: _elapsed);
    });
  }

  /// 分段回报"已发现 N 首"（150ms 内只推最后一次，数量没变不推）。
  void reportCount(int count) {
    if (!state.active) return;
    if (count == state.found) return;
    final now = DateTime.now();
    final last = _lastPushAt;
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 150)) {
      return;
    }
    _lastPushAt = now;
    state = state.copyWith(found: count, elapsed: _elapsed);
  }

  /// 结束扫描。[note] 为结果说明（会挂在结束提示上）。
  void end({String? note}) {
    _ticker?.cancel();
    _ticker = null;
    final wasActive = state.active;
    state = ScanStatus(
      active: false,
      found: state.found,
      elapsed: _elapsed,
      doneNote: wasActive ? note : note,
    );
  }

  /// 清掉结束提示（UI 停留计时到点后调用）。
  void clearNote() {
    if (state.doneNote == null) return;
    state = ScanStatus(
      active: false,
      found: state.found,
      elapsed: state.elapsed,
    );
  }
}

/// 全局扫描进度（唯一真源）。
final scanStatusProvider =
    NotifierProvider<ScanStatusNotifier, ScanStatus>(ScanStatusNotifier.new);