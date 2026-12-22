// 功能模块/播放日常：播放与曲库设置页（本轮从纯文字占位改为真实控件）。
//
// 真实生效的部分（不是摆样子）：
//   · 播放模式：直接改播放器模式，立即生效并持久化；
//   · 倍速：直接改内核速度，立即听到变化并持久化；
//   · 扫描设置：跳到首页扫描卡（那里有目录/规则的真实控件）；
//   · 备份导出：真的把歌单/收藏/设置写成 JSON 到本机，并把路径复制到剪贴板。
//
// 不做假开关：无缝/交叉淡变/ReplayGain 需要可编程音频管线或双播放器，
// 当前内核不具备，因此这里只说明，不放"开了也没用"的开关。

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../共用组件/说明段落.dart';
import '../../共用组件/页面空壳.dart';
import '../../数据层/数据模型/播放日常模型.dart' show PlayMode;
import '../../状态层/歌曲列表状态/歌曲列表状态.dart';
import '../../状态层/歌曲列表状态/歌单状态.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../状态层/设置状态/设置状态.dart';
import '../../状态层/音效状态/音效状态.dart';
import '../首页/首页界面状态.dart';
import '../../核心层/多语言/多语言服务.dart';

class PlayDailySettingsPageStub extends ConsumerStatefulWidget {
  const PlayDailySettingsPageStub({super.key});

  @override
  ConsumerState<PlayDailySettingsPageStub> createState() =>
      _PlayDailySettingsPageStubState();
}

class _PlayDailySettingsPageStubState
    extends ConsumerState<PlayDailySettingsPageStub> {
  /// 最近一次导出备份的完整路径（导出后直接显示在那一栏，并给复制按钮）。
  String? _lastBackupPath;

  @override
  Widget build(BuildContext context) {
    final player = ref.watch(playerStateProvider);
    final scheme = Theme.of(context).colorScheme;
    final mode = player.mode;
    final speed = player.speedConfig.safeSpeed;

    return PageShell(
      title: t('播放与曲库'),
      showBackButton: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          _GroupLabel(t('播放')),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: _cardDecoration(scheme),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t('默认播放模式'),
                    style: TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w500)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in [
                      (PlayMode.sequential, t('顺序播放')),
                      (PlayMode.singleLoop, t('单曲循环')),
                      (PlayMode.listLoop, t('列表循环')),
                      (PlayMode.shuffle, t('随机播放')),
                    ])
                      ChoiceChip(
                        label: Text(entry.$2,
                            style: const TextStyle(fontSize: 12)),
                        selected: mode == entry.$1,
                        onSelected: (_) => ref
                            .read(playerStateProvider.notifier)
                            .setPlayMode(entry.$1),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  t('随机播放不重复：一轮播完才会重复，并避开最近播过的 10 首。'),
                  style: TextStyle(
                      fontSize: 11,
                      height: 1.4,
                      color: scheme.onSurface.withValues(alpha: 0.42)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
            decoration: _cardDecoration(scheme),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(t('播放速度'),
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w500)),
                    ),
                    Text('${speed.toStringAsFixed(2)}×',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: scheme.primary)),
                  ],
                ),
                Slider(
                  value: speed.clamp(0.5, 2.0).toDouble(),
                  min: 0.5,
                  max: 2.0,
                  divisions: 30,
                  onChanged: (v) =>
                      ref.read(playerStateProvider.notifier).setSpeed(v),
                ),
                Text(
                  t('拖动立即改变当前播放速度；下次启动沿用。'),
                  style: TextStyle(
                      fontSize: 11,
                      height: 1.4,
                      color: scheme.onSurface.withValues(alpha: 0.42)),
                ),
                const SizedBox(height: 4),
              ],
            ),
          ),

          const SizedBox(height: 20),
          _GroupLabel(t('曲库')),
          Container(
            decoration: _cardDecoration(scheme),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.manage_search_rounded, size: 20),
                  title: Text(t('扫描设置'),
                      style: TextStyle(fontSize: 13.5)),
                  subtitle: Text(
                    t('扫描范围 / 排除目录 / 录音归档规则 / 按格式扫描'),
                    style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurface.withValues(alpha: 0.5)),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                  onTap: () {
                    // 回到首页并打开扫描设置卡（那里是真实的目录选择与规则控件）。
                    Navigator.of(context).popUntil((r) => r.isFirst);
                    ref
                        .read(homeUiProvider.notifier)
                        .toggleOverlay(HomeOverlayCard.scan);
                  },
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                ListTile(
                  leading: const Icon(Icons.backup_outlined, size: 20),
                  title: Text(t('导出备份'),
                      style: TextStyle(fontSize: 13.5)),
                  subtitle: _lastBackupPath == null
                      ? Text(
                          t('歌单 / 收藏 / 设置 / 音源 写成 JSON 存到本机（不上传）'),
                          style: TextStyle(
                              fontSize: 11.5,
                              color: scheme.onSurface.withValues(alpha: 0.5)),
                        )
                      : Text(
                          _lastBackupPath!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 10.5,
                              height: 1.35,
                              color: scheme.primary.withValues(alpha: 0.85)),
                        ),
                  trailing: _lastBackupPath == null
                      ? const Icon(Icons.chevron_right_rounded, size: 20)
                      : IconButton(
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          tooltip: t('复制路径'),
                          onPressed: () async {
                            await Clipboard.setData(
                                ClipboardData(text: _lastBackupPath!));
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context)
                              ..clearSnackBars()
                              ..showSnackBar(SnackBar(
                                  content: Text(t('备份路径已复制')),
                                  duration: Duration(seconds: 2)));
                          },
                        ),
                  onTap: () => _exportBackup(context),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),
          _GroupLabel(t('暂不可用（说明原因，不放空开关）')),
          NoteBlock(
            card: false,
            text: t('无缝播放 / 交叉淡变需要双解码器与可编程混音管线；ReplayGain 需要读取并分析响度标签。当前播放内核（just_audio + ExoPlayer）不具备这些能力，因此不提供开关，避免"打开没反应"。'),
          ),
        ],
      ),
    );
  }

  BoxDecoration _cardDecoration(ColorScheme scheme) => BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.onSurface.withValues(alpha: 0.05)),
      );

  Future<void> _exportBackup(BuildContext context) async {
    try {
      final songs = ref.read(songListProvider).songs;
      final marks = ref.read(playlistStateProvider);
      final settings = ref.read(settingsProvider);
      final scan = ref.read(songListProvider.notifier).scanSettings;

      final payload = <String, Object?>{
        'app': 'AriCove',
        'schema': 1,
        'exportedAt': DateTime.now().toIso8601String(),
        'songs': [
          for (final s in songs)
            {
              'id': s.songId,
              'title': s.title,
              'artist': s.artist,
              'album': s.album,
              'durationMs': s.duration?.inMilliseconds,
              'path': s.localFilePath,
            },
        ],
        'playlists': [
          for (final p in marks.playlists)
            {
              'id': p.playlistId,
              'name': p.name,
              'songIds': p.songIds,
            },
        ],
        'likes': marks.likes.toList(),
        'favorites': marks.favorites.toList(),
        'recentlyPlayed': marks.recentlyPlayedIds,
        'settings': {
          'brightness': settings.brightnessMode.name,
          'sources': [
            for (final s in settings.sourceConfigs)
              {
                'id': s.sourceId,
                'name': s.name,
                'url': s.sourceUrl,
                'kind': s.kind.name,
                'status': s.status.name,
              },
          ],
        },
        'scan': {
          'include': scan.includeDirectories,
          'exclude': scan.excludeDirectories,
          'byFormat': scan.scanByFormat,
          'recordingMaxSeconds': scan.recordingMaxDurationSeconds,
        },
        'eq': {
          'enabled': ref.read(effectStateProvider).eq.enabled,
          'gains': ref.read(effectStateProvider).eq.effectiveGains,
        },
      };

      final base = await getApplicationDocumentsDirectory();
      final dir = Directory(t('{0}/AriCove备份').replaceAll('{0}', '${base.path}'));
      if (!await dir.exists()) await dir.create(recursive: true);
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .split('.')
          .first;
      final file = File('${dir.path}/AriCove_backup_$stamp.json');
      await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(payload),
      );
      await Clipboard.setData(ClipboardData(text: file.path));
      if (!context.mounted) return;
      setState(() => _lastBackupPath = file.path);
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(
          content: Text(t('已导出（{0} 首元数据）\n路径已复制：{1}').replaceAll('{0}', '${songs.length}').replaceAll('{1}', '${file.path}')),
          duration: const Duration(seconds: 4),
        ));
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(t('导出失败：{0}').replaceAll('{0}', '${e}'))));
    }
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: scheme.onSurface.withValues(alpha: 0.45),
          )),
    );
  }
}
