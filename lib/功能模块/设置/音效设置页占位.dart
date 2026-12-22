// 功能模块：音效设置（12 段均衡器）——本轮从"只读说明"改为真实可调。
//
// 真实生效路线：just_audio 的 AndroidEqualizer（ExoPlayer 效果链），
// 12 段参数按对数频率映射到设备实际段数下发。设备段数由系统决定
// （常见 4–5 段），页面会如实显示"本机 N 段"，不假装 12 段物理段。
//
// 交互：总开关 / 8 组内置预设（真实曲线）/ 12 段竖向滑杆 / 预增益 /
// 保存为自定义预设 / 恢复平坦。全部改动即时下发并落盘。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mpv_audio_kit/mpv_audio_kit.dart' show Format;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/说明段落.dart';
import '../../共用组件/预设绑定面板.dart';
import '../../共用组件/页面空壳.dart';
import '../../数据层/数据模型/均衡器模型.dart';
import '../../数据层/数据模型/播放增强模型.dart' show ReplayGainMode;
import '../../数据层/取数仓库/播放内核.dart';
import '../../数据层/取数仓库/系统选择器.dart';
import '../../数据层/取数仓库/音效/autoeq.dart';
import '../../数据层/取数仓库/音效预设文件.dart';
import '../../数据层/取数仓库/音效链/音效节点接口.dart';
import '../../数据层/取数仓库/音效链/音效链.dart';
import '../../状态层/音效状态/音效状态.dart';
import '../../状态层/歌曲列表状态/歌曲列表状态.dart';
import '../../状态层/歌曲列表状态/歌单状态.dart';
import '../../核心层/多语言/多语言服务.dart';

class EqualizerPageStub extends ConsumerWidget {
  const EqualizerPageStub({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(effectStateProvider);
    final notifier = ref.read(effectStateProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final eq = data.eq;
    final gains = eq.effectiveGains;
    final en = data.enhancement;

    return PageShell(
      title: t('音效设置'),
      showBackButton: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 28),
        children: [
          // ── 引擎状态（mpv 后端：12 段参数级 EQ，全平台真滤镜） ──
          NoteBlock(
            title: t('十二段均衡器'),
            icon: Icons.graphic_eq_rounded,
            text: t('v0.13.0 起播放内核是 libmpv：12 段全部是参数级真均衡器（中心频率 / Q / 增益独立可调），拖动滑杆立即改变声音，不再有"12 段挤进 4–5 个物理段"的合并近似。'),
          ),
          const SizedBox(height: 12),

          // ── 总开关 ──
          Container(
            decoration: BoxDecoration(
              color: scheme.onSurface.withValues(alpha: 0.035),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: scheme.onSurface.withValues(alpha: 0.05)),
            ),
            child: SwitchListTile(
              title: Text(t('启用均衡器'),
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
              subtitle: Text(
                eq.enabled ? t('已开启：按下方曲线处理音频') : t('已关闭：完全旁路，不改变原声'),
                style: TextStyle(
                    fontSize: 11.5,
                    height: 1.4,
                    color: scheme.onSurface.withValues(alpha: 0.5)),
              ),
              value: eq.enabled,
              onChanged: (v) => notifier.setEqEnabled(v),
            ),
          ),
          const SizedBox(height: 14),

          // ── 预设 ──
          _Label(t('预设'), trailing: t('长按自定义预设可删除')),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in data.allPresets)
                _PresetChip(
                  label: preset.name,
                  selected: eq.activePresetId == preset.presetId,
                  // 只应用，不弹窗（试听要能连点）。
                  onTap: () => notifier.applyPreset(preset),
                  onLongPress: preset.isBuiltIn
                      ? null
                      : () => notifier.deleteUserPreset(preset.presetId),
                ),
            ],
          ),
          // 绑定条常驻在预设下方：选到合适的自己点绑定。
          const PresetBindingBar(),
          const SizedBox(height: 10),
          _PresetBindingsSection(effect: notifier),
          const SizedBox(height: 18),

          // ── 12 段滑杆 ──
          _Label(t('频段增益（±15 dB）'), trailing: t('mpv 参数级 · 12 段')),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
            decoration: BoxDecoration(
              color: scheme.onSurface.withValues(alpha: 0.035),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: scheme.onSurface.withValues(alpha: 0.05)),
            ),
            child: Row(
              children: [
                for (var i = 0; i < EqBands.count; i++)
                  Expanded(
                    child: _BandSlider(
                      band: EqBands.all[i],
                      gain: gains[i],
                      enabled: eq.enabled,
                      onChanged: (v) => notifier.setBandGain(i, v),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          // 频段速查小字（第十二批反馈："调音控制台下方给提示，各频段突出什么"）。
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              t('频段速查（客观参考）：\n· 25–60 Hz 超低频：鼓组下潜、低音弹性；过量易浑浊\n· 60–150 Hz 低频：底鼓与贝斯的力量感、男声胸腔共鸣\n· 150–400 Hz 中低频：人声与乐器的"厚度"；偏多会发闷\n· 400 Hz–1.2 kHz 中频：人声主体、吉他/钢琴基音\n· 1.2–3.5 kHz 中高频：人声存在感与咬字；过量易刺耳\n· 3.5–8 kHz 高频：镲片、弦乐泛音、气声与齿音\n· 8–16 kHz 超高频：空气感、泛音亮度；过量有"沙沙"毛边'),
              style: TextStyle(fontSize: 10.5, height: 1.55),
            ),
          ),
          const SizedBox(height: 6),
          // 误碰滑条后一键回原值（v0.11.0 用户要求）。
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () async {
                await notifier.restorePresetValues();
                if (!context.mounted) return;
                final name = ref.read(effectStateProvider).activePreset?.name;
                ScaffoldMessenger.of(context)
                  ..clearSnackBars()
                  ..showSnackBar(SnackBar(
                    content: Text(name == null
                        ? t('已恢复为平坦曲线')
                        : t('已恢复「{0}」的原值').replaceAll('{0}', '${name}')),
                    duration: const Duration(milliseconds: 1500),
                  ));
              },
              icon: const Icon(Icons.settings_backup_restore_rounded, size: 16),
              label: Text(t('恢复原预设值'), style: TextStyle(fontSize: 12)),
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
            decoration: BoxDecoration(
              color: scheme.onSurface.withValues(alpha: 0.035),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: scheme.onSurface.withValues(alpha: 0.05)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(t('预增益'),
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w500)),
                    ),
                    Text(
                      '${eq.effectivePreampDb >= 0 ? '+' : ''}'
                      '${eq.effectivePreampDb.toStringAsFixed(1)} dB',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: scheme.primary),
                    ),
                  ],
                ),
                Slider(
                  value: eq.effectivePreampDb,
                  min: -12,
                  max: 12,
                  divisions: 48,
                  onChanged: eq.enabled
                      ? (v) => notifier.setPreampDb(v)
                      : null,
                ),
                Text(
                  t('整体电平补偿：大幅提升某段后用它拉回余量，避免削波'),
                  style: TextStyle(
                      fontSize: 11,
                      height: 1.4,
                      color: scheme.onSurface.withValues(alpha: 0.42)),
                ),
                const SizedBox(height: 4),
              ],
            ),
          ),
          const SizedBox(height: 16),

          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => notifier.resetEq(),
                  icon: const Icon(Icons.restart_alt_rounded, size: 18),
                  label: Text(t('恢复平坦'), style: TextStyle(fontSize: 13)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _savePreset(context, ref),
                  icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                  label: Text(t('保存为预设'), style: TextStyle(fontSize: 13)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _exportPreset(context, ref),
                  icon: const Icon(Icons.ios_share_rounded, size: 17),
                  label: Text(t('导出预设'), style: TextStyle(fontSize: 13)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _importPreset(context, ref),
                  icon: const Icon(Icons.file_download_outlined, size: 17),
                  label: Text(t('导入预设'), style: TextStyle(fontSize: 13)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            t('导出的 .aricoveeq 文件含 EQ 曲线与音效链参数，可直接发给别人导入。'),
            style: TextStyle(
                fontSize: 10.5,
                height: 1.45,
                color: scheme.onSurface.withValues(alpha: 0.4)),
          ),
          const SizedBox(height: 18),

          // ── 音效增强（节点链，v0.11.0 起真能开关） ──
          _Label(t('音效增强'), trailing: t('拖滑杆即时生效')),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            decoration: BoxDecoration(
              color: scheme.onSurface.withValues(alpha: 0.035),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: scheme.onSurface.withValues(alpha: 0.05)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(t('音效总开关'),
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w500)),
                    ),
                    Switch(
                      value: !data.chain.bypassed,
                      onChanged: (v) => notifier.setChainBypassed(!v),
                    ),
                  ],
                ),
                Text(
                  data.chain.bypassed
                      ? t('已关闭：整条音效链旁路，不改变原声')
                      : t('已开启：按下方节点顺序处理音频'),
                  style: TextStyle(
                      fontSize: 11,
                      height: 1.4,
                      color: scheme.onSurface.withValues(alpha: 0.45)),
                ),
                const SizedBox(height: 2),
                for (final node in data.chain.nodes) ...[
                  _EffectNodeRow(node: node, notifier: notifier),
                  if (node != data.chain.nodes.last)
                    Divider(
                        height: 1,
                        color: scheme.onSurface.withValues(alpha: 0.05)),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final type in const [
                      EffectNodeType.loudnessEnhancer,
                      EffectNodeType.bassBoost,
                      EffectNodeType.trebleBoost,
                      EffectNodeType.crossfeed,
                      EffectNodeType.stereo3D,
                      EffectNodeType.reverb,
                    ])
                      if (!data.chain.nodes.any((n) => n.type == type))
                        _AddNodeChip(
                          type: type,
                          supported: data.isNodeSupported(type),
                          onAdd: () async {
                            if (!data.isNodeSupported(type)) return;
                            final ok = await notifier.addNode(type);
                            if (!context.mounted) return;
                            if (!ok) {
                              ScaffoldMessenger.of(context)
                                ..clearSnackBars()
                                ..showSnackBar(SnackBar(
                                    content: Text(t('这个音效已经在链上了'))));
                            }
                          },
                        ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  t('mpv 后端（FFmpeg 滤镜链）：每个节点都是真滤镜。交叉馈音（Crossfeed）与立体声扩展二选一——加了其一，另一个会自动旁路。增幅（0–15 dB）走解码后真增益。'),
                  style: TextStyle(
                      fontSize: 10,
                      height: 1.5,
                      color: scheme.onSurface.withValues(alpha: 0.4)),
                ),
                const SizedBox(height: 8),
                // 高级音效（折叠区，默认收起；不占主界面）。
                Theme(
                  data: Theme.of(context)
                      .copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    initiallyExpanded: false,
                    title: Text(t('高级音效（回声 / 压缩 / 限幅 / 卷积混响 / 滤波 / 淡入淡出）'),
                        style: TextStyle(fontSize: 12.5)),
                    childrenPadding: const EdgeInsets.only(bottom: 8),
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final type in const [
                              EffectNodeType.echo,
                              EffectNodeType.loudnessCompressor,
                              EffectNodeType.limiter,
                              EffectNodeType.convReverb,
                              EffectNodeType.highPass,
                              EffectNodeType.lowPass,
                              EffectNodeType.fadeInOut,
                              EffectNodeType.stereoWiden,
                            ])
                              if (!data.chain.nodes.any((n) => n.type == type))
                                _AddNodeChip(
                                  type: type,
                                  supported: data.isNodeSupported(type),
                                  onAdd: () async {
                                    final ok = await notifier.addNode(type);
                                    if (!context.mounted) return;
                                    if (!ok) {
                                      ScaffoldMessenger.of(context)
                                        ..clearSnackBars()
                                        ..showSnackBar(SnackBar(
                                            content: Text(t('这个音效已经在链上了'))));
                                    }
                                  },
                                ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          t('压缩/限幅默认关：压限是"广播响度"取向，会压平动态；卷积混响用内置自研合成 IR（小房间/音乐厅/金属板），也可在设置里换成自己导入的 IR WAV。afir 在个别机型不可用时该节点自动跳过，不影响其它音效。'),
                          style: TextStyle(
                              fontSize: 10,
                              height: 1.5,
                              color: scheme.onSurface.withValues(alpha: 0.4)),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // ── 发烧播放增强（gapless / crossfade / ReplayGain / 音调 / AutoEq） ──
          _Label(t('发烧播放增强'), trailing: t('参数落盘重启恢复')),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            decoration: BoxDecoration(
              color: scheme.onSurface.withValues(alpha: 0.035),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: scheme.onSurface.withValues(alpha: 0.05)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(t('无缝播放（Gapless）'),
                      style: TextStyle(fontSize: 13)),
                  subtitle: Text(
                    en.gapless.enabled
                        ? t('相邻曲目零间隙衔接，不重开音频输出')
                        : t('与交叉淡变二选一：开交叉淡变时自动让位'),
                    style: TextStyle(
                        fontSize: 11,
                        height: 1.4,
                        color: scheme.onSurface.withValues(alpha: 0.5)),
                  ),
                  value: en.gapless.enabled,
                  onChanged: (v) => notifier.setGaplessEnabled(v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(t('交叉淡入淡出（Crossfade，近似）'),
                      style: TextStyle(fontSize: 13)),
                  subtitle: Text(
                    en.crossfade.enabled
                        ? t('曲尾 {0}ms 淡出，下一曲淡入（单播放器近似，不重叠）').replaceAll('{0}', '${en.crossfade.durationMs}')
                        : t('开启后自动关闭无缝播放（二选一）'),
                    style: TextStyle(
                        fontSize: 11,
                        height: 1.4,
                        color: scheme.onSurface.withValues(alpha: 0.5)),
                  ),
                  value: en.crossfade.enabled,
                  onChanged: (v) => notifier.setCrossfadeEnabled(v),
                ),
                if (en.crossfade.enabled)
                  Slider(
                    value: en.crossfade.durationMs.toDouble(),
                    min: 500,
                    max: 8000,
                    divisions: 15,
                    label: '${en.crossfade.durationMs}ms',
                    onChanged: (v) =>
                        notifier.setCrossfadeDuration(v.round()),
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(t('响度归一（ReplayGain）'),
                      style: TextStyle(fontSize: 13)),
                  subtitle: Text(
                    en.replayGain.enabled
                        ? t('按 {0}增益拉平音量；无标签的歌不强算').replaceAll('{0}', '${en.replayGain.mode == ReplayGainMode.album ? t("专辑") : t("曲目")}')
                        : t('读取曲目/专辑增益标签统一响度（默认关）'),
                    style: TextStyle(
                        fontSize: 11,
                        height: 1.4,
                        color: scheme.onSurface.withValues(alpha: 0.5)),
                  ),
                  value: en.replayGain.enabled,
                  onChanged: (v) => notifier.setReplayGainEnabled(v),
                ),
                if (en.replayGain.enabled)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        for (final mode in ReplayGainMode.values)
                          _PresetChip(
                            label: mode == ReplayGainMode.track
                                ? t('按曲目')
                                : t('按专辑'),
                            selected: en.replayGain.mode == mode,
                            onTap: () => notifier.setReplayGainMode(mode),
                          ),
                      ],
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                        child: Text(t('独立音调（变调不变速）'),
                            style: TextStyle(fontSize: 13))),
                    Text(
                      '${(data.pitch * 100).round()}%',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: scheme.primary),
                    ),
                  ],
                ),
                Slider(
                  value: data.pitch,
                  min: 0.5,
                  max: 2.0,
                  divisions: 30,
                  onChanged: (v) => notifier.setPitch(v),
                ),
                const SizedBox(height: 6),
                // AutoEq 耳机校正（曲线来自 AutoEq 项目，MIT）。
                Text(t('AutoEq 耳机校正'),
                    style: TextStyle(fontSize: 13)),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _PresetChip(
                        label: t('关闭'),
                        selected: data.autoEqModel == null,
                        onTap: () => notifier.setAutoEqModel(null),
                      ),
                      for (final model in kAutoEqModels)
                        _PresetChip(
                          label: model,
                          selected: data.autoEqModel == model,
                          onTap: () => notifier.setAutoEqModel(model),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  t('按耳机型号套用频响补偿（先校正再进 EQ）。曲线取自 AutoEq 项目（MIT），打包的只有几 KB 参数文本。'),
                  style: TextStyle(
                      fontSize: 10,
                      height: 1.5,
                      color: scheme.onSurface.withValues(alpha: 0.4)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // ── 信号链诊断（只读，不伪造规格） ──
          _Label(t('信号链诊断'), trailing: t('只读')),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: scheme.onSurface.withValues(alpha: 0.035),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: scheme.onSurface.withValues(alpha: 0.05)),
            ),
            child: const _SignalChainDiagnostic(enabled: true),
          ),
          const SizedBox(height: 18),
        ],
      ),
    );
  }

  Future<void> _exportPreset(BuildContext context, WidgetRef ref) async {
    final effect = ref.read(effectStateProvider);
    final preset = effect.activePreset;
    if (preset == null) {
      _toast(context, t('先在预设列表里选一个（或先「保存为预设」）再导出'));
      return;
    }
    final outcome = await SystemPicker.saveTextFile(
      suggestedName: effectPresetFileName(preset.name),
      content: encodeEffectPreset(preset),
    );
    if (!context.mounted) return;
    if (outcome.ok) {
      _toast(context, t('已导出「{0}」').replaceAll('{0}', '${preset.name}'));
    } else if (!outcome.cancelled) {
      _toast(context, outcome.error ?? t('导出失败'));
    }
  }

  Future<void> _importPreset(BuildContext context, WidgetRef ref) async {
    final picked = await SystemPicker.pickConfig();
    if (!context.mounted) return;
    if (!picked.ok) {
      if (!picked.cancelled) _toast(context, picked.error ?? t('选择文件失败'));
      return;
    }
    EqPreset? preset;
    try {
      final text = await File(picked.path!).readAsString();
      preset = decodeEffectPreset(text);
    } catch (e) {
      if (!context.mounted) return;
      _toast(context, t('读取文件失败：{0}').replaceAll('{0}', '${e}'));
      return;
    }
    if (preset == null) {
      if (!context.mounted) return;
      _toast(context, t('不是有效的 AriCove 音效预设文件（.aricoveeq）'));
      return;
    }
    final imported =
        await ref.read(effectStateProvider.notifier).importPreset(preset);
    if (!context.mounted) return;
    _toast(context, t('已导入「{0}」并应用').replaceAll('{0}', '${imported.name}'));
  }

  void _toast(BuildContext context, String text) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(text),
        duration: const Duration(milliseconds: 1700),
      ));
  }

  Future<void> _savePreset(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('保存为预设'), style: TextStyle(fontSize: 16)),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: const TextStyle(fontSize: 14),
          decoration: InputDecoration(hintText: t('例如：我的车载曲线')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(t('保存')),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    await ref.read(effectStateProvider.notifier).saveCurrentAsPreset(name);
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text, {this.trailing});

  final String text;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Row(
        children: [
          Text(text,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface.withValues(alpha: 0.45),
              )),
          const Spacer(),
          if (trailing != null)
            Text(trailing!,
                style: TextStyle(
                    fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.35))),
        ],
      ),
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.onLongPress,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.16)
              : scheme.onSurface.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? scheme.primary.withValues(alpha: 0.38)
                : scheme.onSurface.withValues(alpha: 0.05),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? scheme.primary : scheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
      ),
    );
  }
}

/// 单段竖向滑杆（RotatedBox 让 Slider 竖起来；底部显示频率标签与当前 dB）。
class _BandSlider extends StatelessWidget {
  const _BandSlider({
    required this.band,
    required this.gain,
    required this.enabled,
    required this.onChanged,
  });

  final EqBand band;
  final double gain;
  final bool enabled;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          gain.abs() < 0.05
              ? '0'
              : '${gain > 0 ? '+' : ''}${gain.toStringAsFixed(0)}',
          style: TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.w600,
            color: gain.abs() < 0.05
                ? scheme.onSurface.withValues(alpha: 0.3)
                : scheme.primary,
          ),
        ),
        SizedBox(
          height: 128,
          child: RotatedBox(
            quarterTurns: 3,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
              ),
              child: Slider(
                value: gain.clamp(band.minGainDb, band.maxGainDb).toDouble(),
                min: band.minGainDb,
                max: band.maxGainDb,
                onChanged: enabled ? onChanged : null,
              ),
            ),
          ),
        ),
        Text(
          band.label,
          style: TextStyle(
            fontSize: 8.5,
            color: scheme.onSurface.withValues(alpha: 0.4),
          ),
        ),
      ],
    );
  }
}


/// 预设绑定总览（歌曲 / 歌单），可逐条解除。
///
/// 用户要求绑定"可以查看和解除"——只在弹窗里给绑定入口、却看不到已经绑了什么，
/// 时间一长就会变成一堆看不见的规则。
class _PresetBindingsSection extends ConsumerWidget {
  const _PresetBindingsSection({required this.effect});

  final EffectController effect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final songs = effect.songPresetBindings;
    final playlists = effect.playlistPresetBindings;
    if (songs.isEmpty && playlists.isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Text(
          t('还没有绑定：点预设时会问你"只这次用 / 记住这首歌 / 记住某个歌单"。'),
          style: TextStyle(
              fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.42)),
        ),
      );
    }

    final library = ref.watch(songListProvider).songs;
    final byId = {for (final s in library) s.songId: s};
    final marks = ref.watch(playlistStateProvider);
    // 从 provider 读预设表（不直接摸 Notifier.state：那是受保护成员）。
    final presetName = <String, String>{
      for (final p in ref.watch(effectStateProvider).allPresets)
        p.presetId: p.name,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Label(t('预设绑定'), trailing: t('{0} 条').replaceAll('{0}', '${songs.length + playlists.length}')),
        const SizedBox(height: 6),
        for (final entry in playlists.entries)
          _BindingRow(
            icon: Icons.queue_music_rounded,
            title: marks.playlists
                    .where((p) => p.playlistId == entry.key)
                    .map((p) => p.name)
                    .firstOrNull ??
                entry.key,
            subtitle: t('歌单 → {0}').replaceAll('{0}', '${presetName[entry.value] ?? entry.value}'),
            onRemove: () => effect.unbindPlaylist(entry.key),
          ),
        for (final entry in songs.entries)
          _BindingRow(
            icon: Icons.music_note_rounded,
            title: byId[entry.key]?.title ?? entry.key,
            subtitle: t('单曲 → {0}').replaceAll('{0}', '${presetName[entry.value] ?? entry.value}'),
            onRemove: () => effect.unbindSong(entry.key),
          ),
      ],
    );
  }
}

class _BindingRow extends StatelessWidget {
  const _BindingRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onRemove,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(icon, size: 15, color: scheme.primary.withValues(alpha: 0.8)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5)),
                Text(subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 10.5,
                        color: scheme.onSurface.withValues(alpha: 0.5))),
              ],
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: t('解除绑定'),
            onPressed: onRemove,
            icon: Icon(Icons.close_rounded,
                size: 16, color: scheme.onSurface.withValues(alpha: 0.4)),
          ),
        ],
      ),
    );
  }
}

/// 单个音效节点行（开关 + 主参数滑杆）。
class _EffectNodeRow extends StatelessWidget {
  const _EffectNodeRow({required this.node, required this.notifier});

  final EffectNodeConfig node;
  final EffectController notifier;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final spec = EffectNodeSpecs.specFor(node.type);
    if (spec == null || spec.parameters.isEmpty) {
      return const SizedBox.shrink();
    }
    final param = spec.parameters.first;
    final value = node.parameters[param.key] ?? param.defaultValue;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(spec.displayName,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w500)),
              ),
              if (node.enabled)
                Text(
                  '${value.toStringAsFixed(param.step < 1 ? 1 : 0)}${param.unit}',
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.primary),
                ),
              Switch(
                value: node.enabled,
                onChanged: (v) => notifier.setNodeEnabled(node.nodeId, v),
              ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            ),
            child: Slider(
              value: value.clamp(param.min, param.max).toDouble(),
              min: param.min,
              max: param.max,
              divisions: ((param.max - param.min) / param.step).round(),
              onChanged: node.enabled
                  ? (v) => notifier.setNodeParameter(node.nodeId, param.key, v)
                  : null,
            ),
          ),
          if (node.type == EffectNodeType.loudnessEnhancer)
            Text(
              t('小音量听不清时用；抬太多会削波，建议不超过 +8 dB。'),
              style: TextStyle(
                  fontSize: 10,
                  height: 1.4,
                  color: scheme.onSurface.withValues(alpha: 0.4)),
            ),
        ],
      ),
    );
  }
}

/// "添加音效"chip：不支持的节点也摆出来，但置灰 + 写明原因（不藏起来骗人）。
class _AddNodeChip extends StatelessWidget {
  const _AddNodeChip({
    required this.type,
    required this.supported,
    required this.onAdd,
  });

  final EffectNodeType type;
  final bool supported;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = EffectNodeSpecs.specFor(type)?.displayName ?? type.name;
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: supported ? 0.05 : 0.02),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: scheme.onSurface.withValues(alpha: supported ? 0.10 : 0.05),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(supported ? Icons.add_rounded : Icons.block_rounded,
              size: 12,
              color: scheme.onSurface
                  .withValues(alpha: supported ? 0.55 : 0.22)),
          const SizedBox(width: 4),
          Text(
            supported ? name : t('{0}（不支持）').replaceAll('{0}', '${name}'),
            style: TextStyle(
              fontSize: 11,
              color: scheme.onSurface.withValues(alpha: supported ? 0.68 : 0.28),
            ),
          ),
        ],
      ),
    );
    if (!supported) {
      return Tooltip(
        message: EffectNodePlatformSupport.unsupportedNote(type),
        triggerMode: TooltipTriggerMode.tap,
        child: chip,
      );
    }
    return GestureDetector(onTap: onAdd, child: chip);
  }
}

/// 信号链诊断（只读）：显示采样率 / 位深格式 / 声道 / 码率 / 解码器，
/// 全部来自 mpv 实测属性，不伪造规格；没在放歌时如实显示"待机"。
class _SignalChainDiagnostic extends StatelessWidget {
  const _SignalChainDiagnostic({required this.enabled});

  final bool enabled;

  String _fmtLabel(Format? f) {
    if (f == null) return t('未知');
    final name = f.mpvValue;
    final pretty = <String, String>{
      'u8': t('8bit 无符号'), 'u8p': t('8bit 无符号(平面)'),
      's16': '16bit', 's16p': t('16bit(平面)'),
      's32': '32bit', 's32p': t('32bit(平面)'),
      'float': t('32bit 浮点'), 'floatp': t('32bit 浮点(平面)'),
      'double': t('64bit 浮点'), 'doublep': t('64bit 浮点(平面)'),
    };
    return pretty[name] ?? name;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurface.withValues(alpha: 0.55);
    if (AudioEngine.isTestEnv) {
      return Text(t('测试环境不读取内核状态'),
          style: TextStyle(fontSize: 11, color: muted));
    }
    final engine = AudioEngine.instance;
    final hasPlayer = !AudioEngine.isTestEnv && engine.isLoaded;
    final p = hasPlayer ? engine.audioParams : null;
    final bitrate = hasPlayer ? engine.audioBitrate : null;
    if (!hasPlayer || (p == null && bitrate == null)) {
      return Text(t('待机：装载并播放一首歌后显示实测参数'),
          style: TextStyle(fontSize: 11, color: muted));
    }
    final rows = <(String, String)>[
      (t('解码器'), p?.codecName ?? p?.codec ?? t('未知')),
      (t('采样率'), p?.sampleRate == null ? t('未知') : '${p!.sampleRate} Hz'),
      (t('位深/格式'), _fmtLabel(p?.format)),
      (t('声道'), p?.hrChannels ??
          (p?.channelCount == null ? t('未知') : '${p!.channelCount} ch')),
      if (bitrate != null) (t('码率'), '${bitrate.round()} kbps'),
      (t('输出驱动'), p == null ? '-' : t('经 FFmpeg 滤镜链 → 音频输出')),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (k, v) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                SizedBox(
                    width: 76,
                    child: Text(k,
                        style: TextStyle(
                            fontSize: 11, color: scheme.onSurface
                                .withValues(alpha: 0.45)))),
                Expanded(
                  child: Text(v,
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w500)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
