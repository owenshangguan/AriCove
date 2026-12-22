// 共用组件：音效快捷面板（沉浸页弹窗用）。
//
// 为什么单独抽出来：沉浸歌词页要在弹窗里直接调 EQ / 音效，
// 如果只是"跳去设置页"就又变成打断沉浸的跳转。
// 这里把 12 段滑杆 + 预设 + 预增益做成紧凑版，弹窗里能直接拖，
// 与 设置 → 音效设置 用的是同一个 effectStateProvider，改哪边都同步。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../数据层/取数仓库/音效/均衡器引擎.dart';
import '../数据层/数据模型/均衡器模型.dart';
import '../数据层/取数仓库/音效链/音效节点接口.dart';
import '../状态层/音效状态/音效状态.dart';
import '设计令牌.dart';
import '预设绑定面板.dart';
import '../核心层/多语言/多语言服务.dart';

/// EQ 快捷面板（总开关 + 预设 + 12 段 + 预增益）。
class EqQuickPanel extends ConsumerWidget {
  const EqQuickPanel({
    super.key,
    this.compact = true,
    this.showBindingBar = true,
  });

  final bool compact;

  /// 是否在面板内自带"绑定当前歌曲/歌单"条。
  ///
  /// 播放页把绑定条挂在面板外（两种面板共用一条），这里传 false 避免出现两张。
  final bool showBindingBar;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final state = ref.watch(effectStateProvider);
    final notifier = ref.read(effectStateProvider.notifier);
    final eq = state.eq;
    final gains = eq.effectiveGains;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(AppIcons.equalizer, size: 18, color: scheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(t('均衡器'),
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            ),
            Text(
              t('本机 {0} 段').replaceAll('{0}', '${MpvFxEngine.instance.deviceBandCount}'),
              style: TextStyle(
                  fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.4)),
            ),
            Switch(
              value: eq.enabled,
              onChanged: (v) => notifier.setEqEnabled(v),
            ),
          ],
        ),
        const SizedBox(height: 4),
        // 预设：横向可滚（弹窗里不做长列表）。
        SizedBox(
          height: 34,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: state.allPresets.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final preset = state.allPresets[index];
              final active = state.activePreset?.presetId == preset.presetId;
              return ChoiceChip(
                label: Text(preset.name, style: const TextStyle(fontSize: 12)),
                selected: active,
                // 只应用，不弹窗：试听要能连点十几个预设。
                onSelected: (_) => notifier.applyPreset(preset),
              );
            },
          ),
        ),
        // 绑定条常驻在预设下面（用户选到合适的自己点）。
        if (showBindingBar) const PresetBindingBar(dense: true),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
          decoration: BoxDecoration(
            color: scheme.onSurface.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              for (var i = 0; i < EqBands.count; i++)
                Expanded(
                  child: _MiniBand(
                    band: EqBands.all[i],
                    gain: gains[i],
                    enabled: eq.enabled,
                    height: compact ? 96 : 128,
                    onChanged: (v) => notifier.setBandGain(i, v),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Text(t('预增益'),
                style: TextStyle(
                    fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.7))),
            Expanded(
              child: Slider(
                value: eq.effectivePreampDb.clamp(-12.0, 12.0),
                min: -12,
                max: 12,
                divisions: 48,
                onChanged: eq.enabled ? (v) => notifier.setPreampDb(v) : null,
              ),
            ),
            Text(
              '${eq.effectivePreampDb >= 0 ? '+' : ''}'
              '${eq.effectivePreampDb.toStringAsFixed(1)} dB',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: scheme.primary),
            ),
          ],
        ),
        Align(
          alignment: Alignment.centerRight,
          child: Wrap(
            spacing: 4,
            children: [
              // 误碰滑杆后回到"刚才选的预设值"（与平坦不同：保留预设曲线）。
              TextButton.icon(
                onPressed: () => notifier.restorePresetValues(),
                icon: const Icon(Icons.settings_backup_restore_rounded,
                    size: 16),
                label: Text(t('恢复预设值'), style: TextStyle(fontSize: 12)),
              ),
              TextButton.icon(
                onPressed: () => notifier.resetEq(),
                icon: const Icon(Icons.restart_alt_rounded, size: 16),
                label: Text(t('恢复平坦'), style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MiniBand extends StatelessWidget {
  const _MiniBand({
    required this.band,
    required this.gain,
    required this.enabled,
    required this.height,
    required this.onChanged,
  });

  final EqBand band;
  final double gain;
  final bool enabled;
  final double height;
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
            fontSize: 8.5,
            fontWeight: FontWeight.w600,
            color: gain.abs() < 0.05
                ? scheme.onSurface.withValues(alpha: 0.3)
                : scheme.primary,
          ),
        ),
        SizedBox(
          height: height,
          child: RotatedBox(
            quarterTurns: 3,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2.5,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4.5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 9),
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
              fontSize: 8, color: scheme.onSurface.withValues(alpha: 0.4)),
        ),
      ],
    );
  }
}

/// 按歌曲绑定预设（v0.9.5，v0.11.0 起改用常驻绑定条）。
///
/// 保留这个类名是因为播放页/沉浸页已经在用它；实现改成 [PresetBindingBar]，
/// 这样两处都能同时拿到"绑定歌曲 / 绑定歌单 / 解除"三个动作（之前只有歌曲）。
class EqSongBindingTile extends StatelessWidget {
  const EqSongBindingTile({super.key});

  @override
  Widget build(BuildContext context) => const PresetBindingBar();
}

/// 音效节点链面板：只列**当前平台真能生效**的节点，
/// 不支持的节点直接写明原因并置灰（不做"打开没反应"的假开关）。
class EffectChainPanel extends ConsumerWidget {
  const EffectChainPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final state = ref.watch(effectStateProvider);
    final notifier = ref.read(effectStateProvider.notifier);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(AppIcons.source, size: 18, color: scheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(t('音效'),
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          t('mpv 后端下每个节点都是真滤镜。开关只控制"是否启用"，参数在 设置 → 音效设置 里细调；点下方任一音效即可加入上面的链。'),
          style: TextStyle(
              fontSize: 11, height: 1.6, color: scheme.onSurface.withValues(alpha: 0.5)),
        ),
        const SizedBox(height: 8),
        for (final node in state.chain.nodes)
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(
              EffectNodeSpecs.specFor(node.type)?.displayName ??
                  node.type.name,
              style: const TextStyle(fontSize: 13),
            ),
            subtitle: Text(
              state.isNodeSupported(node.type)
                  ? t('当前内核可生效')
                  : t('当前内核不支持（接入 DSP 后可用）'),
              style: const TextStyle(fontSize: 10.5),
            ),
            value: node.enabled && state.isNodeSupported(node.type),
            onChanged: state.isNodeSupported(node.type)
                ? (v) => notifier.setNodeEnabled(node.nodeId, v)
                : null,
          ),
        // v0.16.2：把"还没加进链"的全部音效都摆在下面，点一下加进上面的列表。
        // 之前这里只显示链里预置的 3 个节点，用户以为"只有三种音效"。
        if (EffectNodeType.values.any((t) =>
            t != EffectNodeType.multiBandEqualizer &&
            !state.chain.nodes.any((n) => n.type == t))) ...[
          const SizedBox(height: 10),
          Text(t('添加音效（点一下加入上面的链）'),
              style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface.withValues(alpha: 0.55))),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final type in EffectNodeType.values)
                if (type != EffectNodeType.multiBandEqualizer &&
                    !state.chain.nodes.any((n) => n.type == type))
                  _EffectAddChip(
                    type: type,
                    supported: state.isNodeSupported(type),
                    onAdd: () async {
                      final ok = await notifier.addNode(type);
                      if (!context.mounted) return;
                      if (!ok) {
                        ScaffoldMessenger.of(context)
                          ..clearSnackBars()
                          ..showSnackBar(SnackBar(
                              content: Text(t('这个音效已经在链上了')),
                              duration: const Duration(milliseconds: 1400)));
                      }
                    },
                  ),
            ],
          ),
        ],
      ],
    );
  }
}

/// "添加音效"小标签：不支持的也摆出来但置灰（不藏起来骗人）。
class _EffectAddChip extends StatelessWidget {
  const _EffectAddChip({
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
        color: scheme.onSurface.withValues(alpha: supported ? 0.06 : 0.02),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: scheme.onSurface.withValues(alpha: supported ? 0.12 : 0.05),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(supported ? Icons.add_rounded : Icons.block_rounded,
              size: 13,
              color: scheme.onSurface
                  .withValues(alpha: supported ? 0.6 : 0.22)),
          const SizedBox(width: 4),
          Text(
            supported ? name : t('{0}（不支持）').replaceAll('{0}', '${name}'),
            style: TextStyle(
              fontSize: 11,
              color: scheme.onSurface.withValues(alpha: supported ? 0.72 : 0.28),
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
