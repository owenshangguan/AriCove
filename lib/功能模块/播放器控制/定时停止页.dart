// 功能模块/播放器控制：定时停止页（竖条菜单入口，独立路由）。
//
// 对照 功能说明 §5.3：倒计时 / 固定时刻停止；淡出时长用户自定义；
// 到点停止播放（保留队列与位置）。
//
// 本阶段实现：倒计时（分钟）真实生效——到点调用播放器状态层暂停，
// 队列与位置保留；淡出为接口位（不做假淡出，直接停并明确提示）。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/设计令牌.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../核心层/多语言/多语言服务.dart';

class SleepTimerPage extends ConsumerStatefulWidget {
  const SleepTimerPage({super.key});

  @override
  ConsumerState<SleepTimerPage> createState() => _SleepTimerPageState();
}

class _SleepTimerPageState extends ConsumerState<SleepTimerPage> {
  int _minutes = 30;
  Timer? _ticker;
  DateTime? _endAt;
  Duration _remaining = Duration.zero;

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  /// 淡出时长（秒）：到点先把音量渐降再暂停，播完恢复音量（规格 5.3）。
  int _fadeOutSeconds = 0;

  bool get _running => _ticker != null;

  void _start() {
    _endAt = DateTime.now().add(Duration(minutes: _minutes));
    _remaining = Duration(minutes: _minutes);
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      final left = _endAt!.difference(DateTime.now());
      if (left <= Duration.zero) {
        _finish();
      } else if (mounted) {
        setState(() => _remaining = left);
      }
    });
    setState(() {});
  }

  Future<void> _finish() async {
    _ticker?.cancel();
    _ticker = null;
    if (!mounted) return;
    setState(() => _remaining = Duration.zero);
    final notifier = ref.read(playerStateProvider.notifier);
    // 淡出：音量线性渐降（步进 0.1/100ms），完成后暂停并恢复原音量。
    if (_fadeOutSeconds > 0) {
      final original = ref.read(playerStateProvider).volume;
      final steps = _fadeOutSeconds * 10;
      for (var i = 0; i < steps; i++) {
        if (!mounted) return;
        await notifier.setVolume(original * (1 - (i + 1) / steps));
        await Future.delayed(const Duration(milliseconds: 100));
      }
      await notifier.pause();
      await notifier.setVolume(original);
    } else {
      await notifier.pause();
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(t('定时结束：已暂停播放，队列与位置已保留')),
        duration: Duration(seconds: 3),
      ));
  }

  Widget _fadeOutPicker(ColorScheme scheme) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(t('淡出时长'), style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.6))),
        const SizedBox(width: 10),
        DropdownButton<int>(
          value: _fadeOutSeconds,
          items: <int>[0, 5, 10, 15, 30]
              .map((v) => DropdownMenuItem(
                    value: v,
                    child: Text(v == 0 ? t('不淡出') : t('{0} 秒').replaceAll('{0}', '${v}'),
                        style: const TextStyle(fontSize: 13)),
                  ))
              .toList(),
          onChanged: (v) => setState(() => _fadeOutSeconds = v ?? 0),
        ),
      ],
    );
  }

  void _cancel() {
    _ticker?.cancel();
    _ticker = null;
    setState(() => _remaining = Duration.zero);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mm = _remaining.inMinutes.toString().padLeft(2, '0');
    final ss = _remaining.inSeconds.remainder(60).toString().padLeft(2, '0');

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(AppIcons.back, size: 20),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(t('定时停止'), style: TextStyle(fontSize: 17)),
        centerTitle: true,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.page, 8, AppSpacing.page, 24),
        children: [
          Center(
            child: Text(
              _running ? '$mm:$ss' : t('未启动'),
              style: TextStyle(
                fontSize: 46,
                fontWeight: FontWeight.w300,
                letterSpacing: 1,
                color: scheme.onSurface,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Center(
            child: Text(
              _running ? t('到点自动暂停（保留队列与位置）') : t('选择时长后开始'),
              style: TextStyle(
                fontSize: 11,
                color: scheme.onSurface.withValues(alpha: 0.45),
              ),
            ),
          ),
          const SizedBox(height: 22),
          _fadeOutPicker(scheme),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in const [15, 30, 45, 60, 90, 120])
                ChoiceChip(
                  label: Text(t('{0} 分钟').replaceAll('{0}', '${m}'),
                      style: const TextStyle(fontSize: 11.5)),
                  selected: _minutes == m,
                  onSelected: _running
                      ? null
                      : (_) => setState(() => _minutes = m),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            t('固定时刻停止与淡出时长属于同一定时器的两种模式；本版先开放倒计时，固定时刻与淡出曲线在定时模块完善后接入。'),
            style: TextStyle(
              fontSize: 10.5,
              height: 1.6,
              color: scheme.onSurface.withValues(alpha: 0.4),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: _running ? null : _start,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.chip),
                    ),
                  ),
                  child: Text(_running ? t('计时中…') : t('开始计时'),
                      style: const TextStyle(fontSize: 13)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton(
                  onPressed: _running ? _cancel : null,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.chip),
                    ),
                  ),
                  child: Text(t('取消'), style: TextStyle(fontSize: 13)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
