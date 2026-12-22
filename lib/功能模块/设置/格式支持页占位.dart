// 功能模块/设置：本机支持格式（v0.9.7 改成真实检测结果）。
//
// 用户要求：
//   "生成一些短的不同格式的音频，用于测试设备支持什么解码格式；
//    启动应用时自动后台静默测试，不能影响前台正常使用"
//
// 因此本页现在是**真实结果**：
//   · 启动后后台已用 assets/audio_probe/ 的 0.6 秒样本逐个试过；
//   · 这里按格式列出"支持 / 不支持 / 未测"，可手动重新检测；
//   · 静态平台能力表降级为一句说明（真机结果比文档更可信）。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/页面空壳.dart';
import '../../数据层/取数仓库/音频格式探测.dart';
import '../../状态层/音频能力状态/音频格式状态.dart';
import '../../核心层/多语言/多语言服务.dart';

class FormatSupportPageStub extends ConsumerWidget {
  const FormatSupportPageStub({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final state = ref.watch(audioFormatSupportProvider);
    final hwMimes =
        ref.watch(audioHardwareMimesProvider).valueOrNull ?? const <String>{};
    final result = state.result;
    final supportedCount = result?.supported.length ?? 0;

    return PageShell(
      // v0.16.3：标题改为"查看支持解码的格式"（用户反馈原文案太像"本机参数清单"）。
      title: t('查看支持解码的格式'),
      showBackButton: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
        children: [
          Text(
            state.testing
                ? t('正在后台检测…（不影响播放，随时可以退出本页）')
                : result == null
                    ? t('还没有检测结果：点下方按钮，用内置的 0.6 秒样本逐个试一遍。')
                    : '${t('检测于')} ${_fmtTime(result.at)} · ${t('支持')} '
                        '$supportedCount / ${kAudioFormatSamples.length} ${t('种')}',
            style: TextStyle(
              fontSize: 12,
              height: 1.6,
              color: scheme.onSurface.withValues(alpha: 0.55),
            ),
          ),
          const SizedBox(height: 10),
          // 批次13反馈：实测不支持的格式不占卡片，一行小字带过（页面追求轻量）。
          if (!state.testing && result != null && result.unsupported.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                '${t('实测不支持解码')}：${result.unsupportedLabels.join('、')}'
                '（${t('当前内核的软件解码器也解不了这些格式')}）',
                style: TextStyle(
                  fontSize: 11,
                  height: 1.5,
                  color: scheme.onSurface.withValues(alpha: 0.5),
                ),
              ),
            ),
          if (state.testing)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    state.currentId == null
                        ? t('准备中…')
                        : '${t('刚测完')}：${state.currentId}',
                    style: TextStyle(
                        fontSize: 11,
                        color: scheme.onSurface.withValues(alpha: 0.5)),
                  ),
                ],
              ),
            ),
          for (final sample in kAudioFormatSamples)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SoftCard(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    Icon(
                      _iconOf(state.supports(sample.id)),
                      size: 20,
                      color: _colorOf(state.supports(sample.id), scheme),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(sample.label,
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600)),
                          Text('${sample.hint} · ${sample.decoder}',
                              style: TextStyle(
                                  fontSize: 10.5,
                                  color: scheme.onSurface.withValues(alpha: 0.45))),
                          Text(
                            '${t('硬件解码')}：${_hardwareLabel(sample.id, hwMimes)}',
                            style: TextStyle(
                              fontSize: 10,
                              color: _hardwareSupported(sample.id, hwMimes)
                                  ? const Color(0xFF2E9E62)
                                  : scheme.onSurface.withValues(alpha: 0.38),
                            ),
                          ),
                          // v0.16.3：每格下方展示该格式的来历 + 常见用途。
                          if (sample.description.isNotEmpty)
                            Text(
                              t(sample.description),
                              style: TextStyle(
                                fontSize: 10,
                                height: 1.45,
                                color: scheme.onSurface.withValues(alpha: 0.4),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Text(
                      _labelOf(state.supports(sample.id)),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: _colorOf(state.supports(sample.id), scheme),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: state.testing
                ? null
                : () => _runProbeWithFeedback(context, ref),
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text(state.testing ? t('检测中…') : t('重新检测'),
                style: const TextStyle(fontSize: 13)),
          ),
          const SizedBox(height: 14),
          Text(
            t('检测方式：用内置的 0.6 秒极短样本交给播放内核装载（不发声、不播放），'
                '能读出时长就说明这台设备能解这种格式。结果会存下来，下次启动只在需要时重测。'
                '检测使用独立的静音实例，正在听歌时也可以检测（只是节奏更慢）。'
                '说明：播放内核（libmpv/FFmpeg）的音频路径仍走软件解码；'
                '“硬件解码”一行是查询本机 MediaCodec 得到的硬件解码器能力，供参考。'),
            style: TextStyle(
              fontSize: 10.5,
              height: 1.6,
              color: scheme.onSurface.withValues(alpha: 0.42),
            ),
          ),
        ],
      ),
    );
  }

  // 批次13反馈：点"重新检测"要有即时交互反馈——开始时提示、结束时汇报结果，
  // 不再静默跑（用户"不知道是成功还是失败"）。
  static Future<void> _runProbeWithFeedback(
      BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(t('开始检测本机解码格式…（约十几秒，不影响播放）')),
        duration: Duration(seconds: 3),
      ));
    await ref
        .read(audioFormatSupportProvider.notifier)
        .runIfNeeded(force: true);
    if (!context.mounted) return;
    final result = ref.read(audioFormatSupportProvider).result;
    messenger.hideCurrentSnackBar();
    if (result == null || result.support.isEmpty) {
      messenger.showSnackBar(SnackBar(
        content: Text(t('本轮检测没有完成：请稍后重试')),
        duration: Duration(seconds: 3),
      ));
    } else {
      messenger.showSnackBar(SnackBar(
        content: Text(
            '${t('检测完成')}：${t('本机支持')} ${result.supported.length} / '
            '${kAudioFormatSamples.length} ${t('种格式')}'
            '${result.unsupported.isEmpty ? '' : '，${t('不支持')}：${result.unsupportedLabels.join('、')}'}'),
        duration: const Duration(seconds: 4),
      ));
    }
  }

  /// 本机是否有该格式的硬件解码器。
  static bool _hardwareSupported(String id, Set<String> hwMimes) {
    final mimes = kAudioFormatMimeTypes[id] ?? const <String>[];
    return mimes.any(hwMimes.contains);
  }

  static String _hardwareLabel(String id, Set<String> hwMimes) {
    if (hwMimes.isEmpty) return t('未读取到系统解码器信息');
    return _hardwareSupported(id, hwMimes)
        ? t('支持（系统 MediaCodec）')
        : t('不支持（由 FFmpeg 软件解码）');
  }

  static IconData _iconOf(bool? ok) {
    if (ok == null) return Icons.help_outline_rounded;
    return ok ? Icons.check_circle_rounded : Icons.cancel_outlined;
  }

  static Color _colorOf(bool? ok, ColorScheme scheme) {
    if (ok == null) return scheme.onSurface.withValues(alpha: 0.35);
    return ok ? const Color(0xFF2E9E62) : const Color(0xFFC1554F);
  }

  static String _labelOf(bool? ok) {
    if (ok == null) return t('未测');
    return ok ? t('支持') : t('不支持');
  }

  static String _fmtTime(DateTime at) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${at.month}-${two(at.day)} ${two(at.hour)}:${two(at.minute)}';
  }
}
