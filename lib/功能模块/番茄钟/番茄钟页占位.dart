// 功能模块/番茄钟：番茄钟页（模块8 接真）。
//
// 本页接全局 pomodoroStateProvider（计时 clock 校正、常亮按配置、
// 阶段完成提示由应用层接线）。沉浸式歌词页内有全屏番茄钟模式（环形进度），
// 本页为快速入口：大倒计时 + 开始/暂停/重置 + 时长调整。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../数据层/数据模型/番茄钟模型.dart';
import '../../状态层/闹钟番茄状态/闹钟番茄状态.dart';
import '../../共用组件/页面空壳.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 番茄钟页（PomodoroPageStub；类名保留兼容路由）。
class PomodoroPageStub extends ConsumerWidget {
  const PomodoroPageStub({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pomodoro = ref.watch(pomodoroStateProvider);
    final notifier = ref.read(pomodoroStateProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final remaining = pomodoro.runtime.remaining;
    final timeLabel =
        '${remaining.inMinutes.toString().padLeft(2, '0')}:'
        '${(remaining.inSeconds % 60).toString().padLeft(2, '0')}';

    String phaseLabel;
    switch (pomodoro.runtime.phase) {
      case PomodoroPhase.work:
        phaseLabel = t('专注');
        break;
      case PomodoroPhase.shortBreak:
        phaseLabel = t('短休息');
        break;
      case PomodoroPhase.longBreak:
        phaseLabel = t('长休息');
        break;
    }

    return PageShell(
      title: t('番茄钟'),
      showBackButton: true,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(phaseLabel,
                style: TextStyle(
                    fontSize: 13,
                    letterSpacing: 3,
                    color: scheme.onSurfaceVariant)),
            const SizedBox(height: 12),
            Text(timeLabel,
                style: TextStyle(
                    fontSize: 64,
                    fontWeight: FontWeight.w300,
                    color: scheme.onSurface)),
            const SizedBox(height: 4),
            Text(t('已完成 {0} 个专注周期').replaceAll('{0}', '${pomodoro.runtime.completedWorkCycles}'),
                style: TextStyle(
                    fontSize: 12, color: scheme.onSurfaceVariant)),
            if (!pomodoro.keepAwakeActive && pomodoro.config.keepScreenOn)
              Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(t('常亮在计时开始时生效（当前平台不支持时不提示）'),
                    style: TextStyle(
                        fontSize: 10.5, color: scheme.onSurfaceVariant)),
              ),
            SizedBox(height: 24),
            SegmentedButton<PomodoroPhase>(
              segments: [
                ButtonSegment(value: PomodoroPhase.work, label: Text(t('专注'))),
                ButtonSegment(
                    value: PomodoroPhase.shortBreak, label: Text(t('短休'))),
                ButtonSegment(
                    value: PomodoroPhase.longBreak, label: Text(t('长休'))),
              ],
              selected: {pomodoro.runtime.phase},
              onSelectionChanged: pomodoro.runtime.isRunning
                  ? null
                  : (s) => notifier.reset(), // 未计时切阶段=重置到该阶段时长
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: () => pomodoro.runtime.isRunning
                      ? notifier.pause()
                      : notifier.start(),
                  icon: Icon(pomodoro.runtime.isRunning
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded),
                  label: Text(pomodoro.runtime.isRunning ? t('暂停') : t('开始')),
                ),
                const SizedBox(width: 12),
                OutlinedButton(
                  onPressed: () => notifier.reset(),
                  child: Text(t('重置')),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              t('工作 {0} 分钟 · 短休 {1} · 长休 {2}（每 {3} 轮）').replaceAll('{0}', '${pomodoro.config.workMinutes}').replaceAll('{1}', '${pomodoro.config.shortBreakMinutes}').replaceAll('{2}', '${pomodoro.config.longBreakMinutes}').replaceAll('{3}', '${pomodoro.config.longBreakEvery}'),
              style: TextStyle(
                  fontSize: 11.5, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 4),
            Text(t('沉浸式歌词页内有全屏番茄钟模式（环形进度）'),
                style: TextStyle(
                    fontSize: 10.5, color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}
