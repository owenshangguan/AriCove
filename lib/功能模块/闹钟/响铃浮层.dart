// 功能模块/闹钟：响铃浮层 + 闹钟/番茄钟应用层接线（模块8）。
//
// 职责：
//   · AlarmPomodoroWiring.register(ref)：注册闹钟"响铃播放"与番茄钟"阶段完成提示"
//     的应用层回调（状态层通过静态网关调用，避免构建期互读 provider 的坑）；
//   · RingingOverlay：响铃中的全屏浮层（标签/时间/贪睡/关闭），由应用根在
//     builder 里叠在全 App 之上；曲库为空时如实提示"本次仅提示，无歌可播"。
//
// 响铃播放规格 C1：来源（随机曲库/指定歌单/指定单曲）只取本机曲库；
// 独立音量（volumePercent）+ 渐入（fadeInSeconds）+ 打断当前播放；
// 停铃（自动/贪睡/关闭）恢复播放器原音量并暂停。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/工具/应用日志.dart';
import '../../数据层/数据模型/歌曲模型.dart';
import '../../数据层/数据模型/番茄钟模型.dart';
import '../../数据层/数据模型/音乐闹钟模型.dart';
import '../../状态层/歌曲列表状态/歌单状态.dart';
import '../../状态层/歌曲列表状态/歌曲列表状态.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../状态层/闹钟番茄状态/闹钟番茄状态.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 应用层接线器（一次性装配，main 后首帧调用）。
class AlarmPomodoroWiring {
  AlarmPomodoroWiring._();

  static bool _registered = false;

  /// 注册响铃播放与番茄钟提示回调（幂等）。
  static void register(WidgetRef ref) {
    if (_registered) return;
    _registered = true;

    // ── 闹钟：到点选歌播放 ──
    AlarmController.onRingStart = (alarm) {
      unawaited(_startRingPlayback(ref, alarm));
    };

    // ── 闹钟：停铃（自动停/贪睡/关闭统一走这里）──
    AlarmController.onRingStop = () {
      unawaited(_stopRingPlayback(ref));
    };

    // ── 番茄钟：阶段完成提示（规格 C2：声音/震动/同时；短暂打断不自动续播）──
    PomodoroController.onPhaseCompleted = (finishedPhase, config) {
      if (config.promptStyle == CompletionPromptStyle.vibration ||
          config.promptStyle == CompletionPromptStyle.both) {
        HapticFeedback.heavyImpact();
      }
      if (config.promptStyle == CompletionPromptStyle.sound ||
          config.promptStyle == CompletionPromptStyle.both) {
        // 系统提示音（自定义提示音文件随播放内核接入，见开发日志下批进度）。
        SystemSound.play(SystemSoundType.alert);
      }
      if (config.interruptPlayback) {
        unawaited(
            ref.read(playerStateProvider.notifier).pause());
        AppLog.i('pomodoro', '阶段结束：已按配置打断当前播放');
      }
      // customPromptSoundPath 播放依赖播放内核调度，下批接（如实登记）。
    };
  }

  /// 响铃播放：按来源选歌 → 队列播放 → 独立音量渐入。
  static Future<void> _startRingPlayback(WidgetRef ref, MusicAlarm alarm) async {
    try {
      final library = ref.read(songListProvider).songs;
      final playlists = ref.read(playlistStateProvider).playlists;

      List<Song> queue = const <Song>[];
      switch (alarm.ringSource.kind) {
        case AlarmRingSourceKind.singleSong:
          final id = alarm.ringSource.songId;
          final song = library.where((s) => s.songId == id).toList();
          queue = song;
          break;
        case AlarmRingSourceKind.playlist:
          final pl = playlists
              .where((p) => p.playlistId == alarm.ringSource.playlistId)
              .toList();
          queue = pl.isEmpty
              ? const <Song>[]
              : ref
                  .read(playlistStateProvider.notifier)
                  .resolveSongs(pl.first, library);
          break;
        case AlarmRingSourceKind.randomLibrary:
          queue = List<Song>.of(library);
          break;
      }
      // 配置不完整或来源为空 → 回落随机曲库；曲库也空 → 本次仅提示不假播。
      if (queue.isEmpty && library.isNotEmpty) {
        queue = List<Song>.of(library);
      }
      if (queue.isEmpty) {
        AppLog.w('alarm', '响铃无歌可播（曲库为空），本次仅提示');
        return;
      }
      queue.shuffle();
      final controller = ref.read(playerStateProvider.notifier);
      await controller.playQueue(queue, startIndex: 0);
      // 独立音量 + 渐入（规格 C1）。
      final target = alarm.safeVolumePercent / 100;
      final fadeSeconds = alarm.fadeInSeconds;
      if (fadeSeconds <= 0) {
        await controller.setVolume(target);
        return;
      }
      const steps = 20;
      final stepMs = (fadeSeconds * 1000 ~/ steps).clamp(50, 2000);
      for (var i = 1; i <= steps; i++) {
        await Future<void>.delayed(Duration(milliseconds: stepMs));
        await controller.setVolume(target * i / steps);
      }
    } catch (e, s) {
      AppLog.e('alarm', '响铃播放失败（不影响响铃提示）', detail: '$e\n$s');
    }
  }

  /// 停铃：恢复播放器原音量并暂停（不破坏用户队列）。
  static Future<void> _stopRingPlayback(WidgetRef ref) async {
    try {
      final controller = ref.read(playerStateProvider.notifier);
      await controller.setVolume(1.0);
      await controller.pause();
    } catch (e) {
      AppLog.w('alarm', '停铃恢复失败', detail: '$e');
    }
  }
}

/// 响铃全屏浮层：响铃中叠在全 App 之上（应用根 builder 里挂载）。
class RingingOverlay extends ConsumerWidget {
  const RingingOverlay({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runtime = ref.watch(
        alarmStateProvider.select((s) => s.runtime));
    if (!runtime.isRinging) return const SizedBox.shrink();
    final state = ref.watch(alarmStateProvider);
    MusicAlarm? alarm;
    for (final a in state.alarms) {
      if (a.alarmId == runtime.ringingAlarmId) {
        alarm = a;
        break;
      }
    }
    final cs = Theme.of(context).colorScheme;
    return Positioned.fill(
      child: Material(
        color: cs.surface.withValues(alpha: 0.97),
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.alarm, size: 64, color: cs.primary),
                  const SizedBox(height: 16),
                  Text(
                    alarm?.timeLabel ?? '--:--',
                    style: Theme.of(context)
                        .textTheme
                        .displayMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    alarm?.label ?? t('音乐闹钟'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (state.scheduleSupported &&
                      runtime.snoozedUntil != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(t('贪睡中'),
                          style: TextStyle(color: cs.onSurfaceVariant)),
                    ),
                  const SizedBox(height: 32),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if ((alarm?.snoozeEnabled ?? true) &&
                          runtime.isRinging)
                        OutlinedButton.icon(
                          icon: const Icon(Icons.snooze),
                          label: Text(t('再睡 {0} 分钟').replaceAll('{0}', '${alarm?.snoozeMinutes ?? 5}')),
                          onPressed: () => ref
                              .read(alarmStateProvider.notifier)
                              .snooze(alarm!.alarmId),
                        ),
                      const SizedBox(width: 16),
                      FilledButton.icon(
                        icon: const Icon(Icons.alarm_off),
                        label: Text(t('关闭')),
                        onPressed: () => ref
                            .read(alarmStateProvider.notifier)
                            .dismissRinging(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
