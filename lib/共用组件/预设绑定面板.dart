// 共用组件：音效预设的"绑定条"（常驻，不弹窗）。
//
// 第十一批用户反馈原文：
//   "用户切换预设试听时 不要弹窗询问 因为一首歌要试听调整很多次 每次都弹窗出来
//    还要关弹窗才能试听下一个预设 直接把绑定该歌曲/绑定歌单+提供在下方
//    等他选到合适的预设自己去点击绑定 像上一版一样 只是加几个可选择的绑定对象"
//
// 所以：
//   · 点预设 = **只应用**，不弹任何东西（试听要能连点十几下）；
//   · 绑定入口是列表下方这条常驻的条：绑定当前歌曲 / 绑定歌单 / 解除；
//   · 真正需要用户选东西时（选哪个歌单）才弹，且只在用户主动点了"绑定歌单"之后。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../数据层/数据模型/均衡器模型.dart';
import '../状态层/播放器状态/播放器状态.dart';
import '../状态层/歌曲列表状态/歌单状态.dart';
import '../状态层/音效状态/音效状态.dart';
import '../数据层/取数仓库/音效链/音效节点接口.dart';
import '设计令牌.dart';
import '../核心层/多语言/多语言服务.dart';

/// 预设绑定条（放在预设列表下方，常驻）。
class PresetBindingBar extends ConsumerStatefulWidget {
  const PresetBindingBar({super.key, this.dense = false});

  /// 紧凑模式：用于播放页/沉浸页的弹窗（少占高度）。
  final bool dense;

  @override
  ConsumerState<PresetBindingBar> createState() => _PresetBindingBarState();
}

class _PresetBindingBarState extends ConsumerState<PresetBindingBar> {
  /// 就地反馈（v0.17.0+52）：底部面板里的 SnackBar 会被面板盖住，
  /// 用户点绑定看不到任何变化，所以改成面板内常驻一行提示。
  String? _inline;

  void _say(String msg) {
    if (!mounted) return;
    setState(() => _inline = msg);
    Future<void>.delayed(const Duration(seconds: 5), () {
      if (mounted && _inline == msg) setState(() => _inline = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final effect = ref.watch(effectStateProvider);
    final notifier = ref.read(effectStateProvider.notifier);
    final song = ref.watch(playerStateProvider.select((s) => s.currentSong));
    final playlists = ref.watch(playlistStateProvider).playlists;
    final active = effect.activePreset;

    final songBoundId = song == null ? null : notifier.songPresetBindings[song.songId];
    final songBound = songBoundId == null
        ? null
        : _presetName(effect.allPresets, songBoundId);
    final playlistId = notifier.playlistOfSong(song?.songId);
    final playlistBoundId = playlistId == null
        ? null
        : notifier.playlistPresetBindings[playlistId];
    final playlistName = playlistId == null
        ? null
        : playlists
            .where((p) => p.playlistId == playlistId)
            .map((p) => p.name)
            .firstOrNull;
    // 绑定结果就地显示：弹窗里的 Toast 会被面板盖住，用户看不出到底绑上没有。
    final boundPlaylists = <String>[
      for (final entry in notifier.playlistPresetBindings.entries)
        '${playlists.where((p) => p.playlistId == entry.key).map((p) => p.name).firstOrNull ?? entry.key}'
            ' → ${_presetName(effect.allPresets, entry.value) ?? entry.value}',
    ];
    final boundPresetOfPlaylist = playlistBoundId == null
        ? null
        : _presetName(effect.allPresets, playlistBoundId);
    final bound = songBound != null || playlistBoundId != null;
    // 绑定记住的不只是预设，还有当时打开的音效节点——小字一起列出来。
    final boundNodesText = _boundNodesSummary(songBound != null
        ? notifier.boundNodeNamesFor(song?.songId)
        : (playlistBoundId != null
            ? notifier.boundNodeNamesOfPlaylist(playlistId!)
            : null));
    final statusText = songBound != null
        ? t('本歌已绑预设「{0}」').replaceAll('{0}', songBound)
        : (playlistBoundId != null
            ? t('当前歌单「{0}」已绑预设「{1}」')
                .replaceAll('{0}', '${playlistName ?? ''}')
                .replaceAll('{1}', '${boundPresetOfPlaylist ?? ''}')
            : t('还没绑定：先在下面选一个预设，再点上面的绑定按钮'));

    return Container(
      margin: EdgeInsets.only(top: widget.dense ? 6 : 10),
      padding: EdgeInsets.fromLTRB(12, widget.dense ? 8 : 10, 12, widget.dense ? 6 : 8),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(AppRadii.card),
        border: Border.all(color: scheme.onSurface.withValues(alpha: 0.06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.push_pin_outlined,
                  size: 13, color: scheme.onSurface.withValues(alpha: 0.45)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  active == null
                      ? t('先点下面任一预设试听，觉得合适再绑定')
                      : t('当前预设：{0}（绑定的是整条 EQ + 音效链）').replaceAll('{0}', '${active.name}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: widget.dense ? 11 : 11.5,
                    color: scheme.onSurface.withValues(alpha: 0.62),
                  ),
                ),
              ),
            ],
          ),
          if (_inline != null) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(Icons.info_outline_rounded, size: 13, color: scheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(_inline!,
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: scheme.primary)),
                ),
              ],
            ),
          ],
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _BindChip(
                icon: Icons.music_note_rounded,
                label: songBound != null
                    ? "${t('本歌已绑')}：$songBound"
                    : t('绑定当前歌曲'),
                // 常可点：没选预设时给一句明确提示，不再点了没反应。
                enabled: true,
                filled: songBound != null,
                onTap: () async {
                  if (active == null) {
                    _toast(context,
                        t('先到下面「EQ 调节」里点一个预设，再绑定到这首歌'));
                    return;
                  }
                  if (song == null) {
                    _say(t('当前没有在播的歌曲，无法绑定'));
                    return;
                  }
                  await notifier.bindPresetToSong(song.songId, active.presetId);
                  _say(t('已绑定「{0}」到《{1}》').replaceAll('{0}', '${active.name}').replaceAll('{1}', '${song.title}'));
                },
              ),
              _BindChip(
                icon: Icons.queue_music_rounded,
                label: playlistName == null
                    ? t('绑定某个歌单')
                    : (playlistBoundId != null
                        ? t('歌单「{0}」已绑').replaceAll('{0}', '${playlistName}')
                        : t('绑定歌单「{0}」').replaceAll('{0}', '${playlistName}')),
                enabled: true,
                filled: playlistBoundId != null,
                onTap: () async {
                  // 歌单绑定管理：任意歌单都可绑定/更换/解绑（旧版只能绑一次且无解绑入口）。
                  await showModalBottomSheet<void>(
                    context: context,
                    showDragHandle: true,
                    builder: (sheetContext) => StatefulBuilder(
                      builder: (sheetContext, setSheet) {
                        final eState = ref.read(effectStateProvider);
                        final all = ref.read(playlistStateProvider).playlists;
                        final cur = eState.activePreset;
                        final bindings = notifier.playlistPresetBindings;
                        final nodeMap = notifier.playlistBoundNodes;
                        return SafeArea(
                          top: false,
                          child: ListView(
                            shrinkWrap: true,
                            // 底部留白：手势导航条会吃掉贴边 80px 的点击，「解绑」原本点不到。
                            padding: const EdgeInsets.only(bottom: 72),
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                                child: Text(
                                    cur == null
                                        ? t('选择要绑定/解绑的歌单')
                                        : t('点歌单名 = 用「{0}」绑定或更换；点「解绑」= 取消绑定')
                                            .replaceAll('{0}', cur.name),
                                    style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600)),
                              ),
                              for (final p in all)
                                ListTile(
                                  dense: true,
                                  title: Text(p.name,
                                      style: const TextStyle(fontSize: 13)),
                                  subtitle: Text(
                                    (bindings[p.playlistId] == null
                                            ? t('{0} 首 · 未绑定')
                                                .replaceAll('{0}', '${p.songIds.length}')
                                            : t('{0} 首 · 已绑「{1}」')
                                                .replaceAll('{0}', '${p.songIds.length}')
                                                .replaceAll('{1}',
                                                    '${_presetName(eState.allPresets, bindings[p.playlistId]!) ?? ''}')) +
                                        (_boundNodesSummary(nodeMap[p.playlistId]) == null
                                            ? ''
                                            : '\n${_boundNodesSummary(nodeMap[p.playlistId])}'),
                                    style: const TextStyle(fontSize: 11, height: 1.3),
                                  ),
                                  trailing: bindings[p.playlistId] == null
                                      ? null
                                      : TextButton(
                                          onPressed: () async {
                                            await notifier
                                                .unbindPlaylist(p.playlistId);
                                            _say(t('已解除歌单「{0}」的预设绑定')
                                                .replaceAll('{0}', p.name));
                                            setSheet(() {});
                                          },
                                          child: Text(t('解绑'),
                                              style: const TextStyle(
                                                  fontSize: 12)),
                                        ),
                                  onTap: cur == null
                                      ? null
                                      : () async {
                                          await notifier.bindPresetToPlaylist(
                                              p.playlistId, cur.presetId);
                                          _say(t('已绑定「{0}」到歌单「{1}」')
                                              .replaceAll('{0}', cur.name)
                                              .replaceAll('{1}', p.name));
                                          setSheet(() {});
                                        },
                                ),
                              if (all.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Text(t('还没有歌单：先建一个歌单，把歌放进去再绑定'),
                                      style: const TextStyle(fontSize: 12)),
                                ),
                              const SizedBox(height: 8),
                            ],
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
              if (songBoundId != null && song != null)
                _BindChip(
                  icon: Icons.link_off_rounded,
                  label: t('解除本歌绑定'),
                  enabled: true,
                  onTap: () async {
                    await notifier.unbindSong(song.songId);
                    _say(t('已解除《{0}》的预设绑定').replaceAll('{0}', '${song.title}'));
                  },
                ),
              if (active != null)
                _BindChip(
                  icon: Icons.public_rounded,
                  label: t('应用全局（不绑定）'),
                  enabled: true,
                  filled: songBoundId == null && playlistBoundId == null,
                  onTap: () async {
                    if (song != null) await notifier.unbindSong(song.songId);
                    if (playlistId != null) {
                      await notifier.unbindPlaylist(playlistId);
                    }
                    _say(t('「{0}」已应用为全局音效').replaceAll('{0}', '${active.name}'));
                  },
                ),
            ],
          ),
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: bound
                  ? scheme.primary.withValues(alpha: 0.08)
                  : scheme.onSurface.withValues(alpha: 0.03),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      bound
                          ? Icons.check_circle_rounded
                          : Icons.info_outline_rounded,
                      size: 13,
                      color: bound
                          ? scheme.primary
                          : scheme.onSurface.withValues(alpha: 0.45),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        statusText,
                        style: TextStyle(
                          fontSize: widget.dense ? 10.5 : 11,
                          color: bound
                              ? scheme.primary
                              : scheme.onSurface.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                  ],
                ),
                if (boundNodesText != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    boundNodesText,
                    style: TextStyle(
                      fontSize: widget.dense ? 10 : 10.5,
                      color: scheme.onSurface.withValues(alpha: 0.55),
                    ),
                  ),
                ],
                if (boundPlaylists.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    t('已绑歌单：{0}').replaceAll('{0}', boundPlaylists.join('、')),
                    style: TextStyle(
                      fontSize: widget.dense ? 10 : 10.5,
                      color: scheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (!widget.dense) ...[
            const SizedBox(height: 4),
            Text(
              t('绑定后播到这首歌 / 这个歌单会自动套用该预设；单曲绑定优先于歌单。全部绑定可在 设置 → 音效设置 里查看与解除。'),
              style: TextStyle(
                  fontSize: 10,
                  height: 1.45,
                  color: scheme.onSurface.withValues(alpha: 0.38)),
            ),
          ],
        ],
      ),
    );
  }

  static String? _presetName(List<EqPreset> presets, String id) {
    for (final p in presets) {
      if (p.presetId == id) return p.name;
    }
    return null;
  }

  static void _toast(BuildContext context, String text) =>
      _toastRaw(ScaffoldMessenger.of(context), text);

  static void _toastM(ScaffoldMessengerState messenger, String text) =>
      _toastRaw(messenger, text);

  static void _toastRaw(ScaffoldMessengerState messenger, String text) {
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(text),
        duration: const Duration(milliseconds: 1600),
      ));
  }
}

class _BindChip extends StatelessWidget {
  const _BindChip({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
    this.filled = false,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = !enabled
        ? scheme.onSurface.withValues(alpha: 0.28)
        : (filled ? scheme.primary : scheme.onSurface.withValues(alpha: 0.72));
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: filled
              ? scheme.primary.withValues(alpha: 0.12)
              : scheme.onSurface.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: filled
                ? scheme.primary.withValues(alpha: 0.35)
                : scheme.onSurface.withValues(alpha: 0.08),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
            Text(label, style: TextStyle(fontSize: 11, color: color)),
          ],
        ),
      ),
    );
  }
}

/// 绑定快照里的节点名 → 中文名，拼成「音效：混响、限幅器」。
///
/// v0.17.0+54：绑定的是"预设 + 当时打开的音效节点"整套，所以小字要把两边都说清。
String? _boundNodesSummary(List<String>? names) {
  if (names == null) return null;
  if (names.isEmpty) return t('仅套用预设曲线（绑定时没开音效节点）');
  final labels = <String>[];
  for (final name in names) {
    EffectNodeType? type;
    for (final v in EffectNodeType.values) {
      if (v.name == name) {
        type = v;
        break;
      }
    }
    labels.add(
        type == null ? name : (EffectNodeSpecs.specFor(type)?.displayName ?? name));
  }
  return t('音效：{0}').replaceAll('{0}', labels.join('、'));
}
