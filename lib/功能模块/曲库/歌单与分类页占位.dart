// 功能模块/曲库：歌单与分类页（v0.10 实装）。
//
// 之前这一页是"结构占位列表"——用户点进去只有五行说明，什么都做不了，
// 正是第十批反馈里"所有界面及弹窗/卡片不允许出现白板"点名的对象。
//
// 现在是真的分类浏览：
//   · 三个维度：歌手 / 专辑 / 文件夹；
//   · 每个分组显示名称与首数，点开就地展开歌曲列表，可整组播放；
//   · 空分组不展示；曲库为空时给可点的扫描引导（不是干瘪一行字）。
//
// 说明：自建歌单本身在首页「自建歌单」标签流里管理（新建/重命名/删除），
// 本页只做"按维度归类看歌"，避免两个地方各管一套造成不一致。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/设计令牌.dart';
import '../../共用组件/页面空壳.dart';
import '../../数据层/数据模型/歌曲模型.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../状态层/歌曲列表状态/歌曲列表状态.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 分类维度。
enum _Dimension { artist, album, folder }

class PlaylistAndGroupPageStub extends ConsumerStatefulWidget {
  const PlaylistAndGroupPageStub({super.key});

  @override
  ConsumerState<PlaylistAndGroupPageStub> createState() =>
      _PlaylistAndGroupPageState();
}

class _PlaylistAndGroupPageState
    extends ConsumerState<PlaylistAndGroupPageStub> {
  _Dimension _dimension = _Dimension.artist;
  String? _expanded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final listState = ref.watch(songListProvider);
    final songs = listState.songs;
    final groups = _groupOf(songs, _dimension);

    return PageShell(
      title: t('歌单与分类'),
      showBackButton: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.page, 6, AppSpacing.page, 28),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final d in _Dimension.values)
                _DimChip(
                  label: switch (d) {
                    _Dimension.artist => t('按歌手'),
                    _Dimension.album => t('按专辑'),
                    _Dimension.folder => t('按文件夹'),
                  },
                  selected: _dimension == d,
                  onTap: () => setState(() {
                    _dimension = d;
                    _expanded = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (songs.isEmpty)
            EmptyHint(
              icon: AppIcons.folder,
              message: listState.scanning
                  ? t('正在扫描本地音乐…')
                  : t('曲库还是空的\n点这里回首页扫描本地音乐'),
              actionText: listState.scanning ? null : t('去扫描'),
              compact: true,
              onTap: listState.scanning
                  ? null
                  : () => ref.read(songListProvider.notifier).scanAndRefresh(),
              onAction: listState.scanning
                  ? null
                  : () => ref.read(songListProvider.notifier).scanAndRefresh(),
            )
          else ...[
            Text(
              t('共 {0} 组 · {1} 首').replaceAll('{0}', '${groups.length}').replaceAll('{1}', '${songs.length}'),
              style: TextStyle(
                  fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.45)),
            ),
            const SizedBox(height: 6),
            for (final group in groups) ...[
              _GroupTile(
                name: group.name,
                songs: group.songs,
                expanded: _expanded == '${_dimension.name}:${group.name}',
                onToggle: () => setState(() {
                  final key = '${_dimension.name}:${group.name}';
                  _expanded = _expanded == key ? null : key;
                }),
                onPlayAll: () => ref
                    .read(playerStateProvider.notifier)
                    .playQueue(group.songs),
                onPlayAt: (index) => ref
                    .read(playerStateProvider.notifier)
                    .playQueue(group.songs, startIndex: index),
              ),
            ],
          ],
        ],
      ),
    );
  }

  /// 按维度分组；同名的合到一组，组内保持曲库顺序。
  List<_Group> _groupOf(List<Song> songs, _Dimension dimension) {
    final map = <String, List<Song>>{};
    for (final song in songs) {
      final key = switch (dimension) {
        _Dimension.artist => (song.artist ?? '').trim().isEmpty
            ? t('未知歌手')
            : song.artist!.trim(),
        _Dimension.album => (song.album ?? '').trim().isEmpty
            ? t('未知专辑')
            : song.album!.trim(),
        _Dimension.folder => _folderOf(song),
      };
      map.putIfAbsent(key, () => <Song>[]).add(song);
    }
    final groups = [
      for (final entry in map.entries)
        _Group(name: entry.key, songs: entry.value),
    ];
    // 歌多的排前面：常用分组不用翻。
    groups.sort((a, b) {
      final byCount = b.songs.length.compareTo(a.songs.length);
      return byCount != 0 ? byCount : a.name.compareTo(b.name);
    });
    return groups;
  }

  String _folderOf(Song song) {
    final path = song.localFilePath ?? song.playableUri.uri;
    if (!path.contains('/')) return t('其他');
    final dir = path.substring(0, path.lastIndexOf('/'));
    final name = dir.substring(dir.lastIndexOf('/') + 1);
    return name.isEmpty ? t('其他') : name;
  }
}

class _Group {
  const _Group({required this.name, required this.songs});
  final String name;
  final List<Song> songs;
}

class _DimChip extends StatelessWidget {
  const _DimChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.16)
              : scheme.onSurface.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? scheme.primary.withValues(alpha: 0.42)
                : scheme.onSurface.withValues(alpha: 0.08),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color:
                selected ? scheme.primary : scheme.onSurface.withValues(alpha: 0.65),
          ),
        ),
      ),
    );
  }
}

class _GroupTile extends StatelessWidget {
  const _GroupTile({
    required this.name,
    required this.songs,
    required this.expanded,
    required this.onToggle,
    required this.onPlayAll,
    required this.onPlayAt,
  });

  final String name;
  final List<Song> songs;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onPlayAll;
  final ValueChanged<int> onPlayAt;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SoftCard(
        padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
        child: Column(
          children: [
            InkWell(
              onTap: onToggle,
              borderRadius: BorderRadius.circular(AppRadii.card),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${songs.length}',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: scheme.primary),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w500),
                      ),
                    ),
                    IconButton(
                      tooltip: t('播放整组'),
                      visualDensity: VisualDensity.compact,
                      onPressed: onPlayAll,
                      icon: Icon(Icons.play_circle_fill_rounded,
                          size: 22, color: scheme.primary),
                    ),
                    Icon(
                      expanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 18,
                      color: scheme.onSurface.withValues(alpha: 0.35),
                    ),
                  ],
                ),
              ),
            ),
            if (expanded)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Column(
                  children: [
                    for (var i = 0; i < songs.length; i++)
                      InkWell(
                        onTap: () => onPlayAt(i),
                        borderRadius: BorderRadius.circular(8),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 7),
                          child: Row(
                            children: [
                              Text('${i + 1}',
                                  style: TextStyle(
                                      fontSize: 10,
                                      color:
                                          scheme.onSurface.withValues(alpha: 0.3))),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  songs[i].title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                              ),
                              Text(
                                _durationText(songs[i].duration),
                                style: TextStyle(
                                    fontSize: 10,
                                    color: scheme.onSurface.withValues(alpha: 0.35)),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _durationText(Duration? duration) {
    if (duration == null || duration.inSeconds <= 0) return '';
    final m = duration.inMinutes;
    final s = duration.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}
