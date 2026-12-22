// 负一屏：冷门浏览（低频，横向滑到，不占黄金位）。
//
// 对照 页面与导航规划 第三节：专辑 / 艺人 / 文件夹 / 流派 / 年份 分组 +
// 收听统计（总时长/总首数、周/月入口）+ 录音及其他归档区。
//
// 第十一批起流派/年份来自真实数据：Android 10+ 媒体库直接带 genre/year 列，
// 目录遍历扫描的文件再由 audiotags 读内嵌标签兜底；都没有的归入"未知"分组。
// 点分组卡片先看到组列表，点组进歌曲列表（点歌播放、头部可播放全部）。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/基础卡片.dart';
import '../../核心层/工具/收听统计.dart';
import '../../共用组件/歌曲操作菜单.dart';
import '../../共用组件/设计令牌.dart';
import '../../共用组件/桌面适配.dart';
import '../../数据层/数据模型/播放日常模型.dart'
    show ListenStatsPeriod, PlayEvent;
import '../../数据层/数据模型/歌曲模型.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../状态层/歌曲列表状态/歌曲列表状态.dart';
import '../../状态层/歌曲列表状态/歌单状态.dart';
import '../../核心层/多语言/多语言服务.dart';

class DeepBrowseScreen extends ConsumerStatefulWidget {
  const DeepBrowseScreen({super.key});

  @override
  ConsumerState<DeepBrowseScreen> createState() => _DeepBrowseScreenState();
}

class _DeepBrowseScreenState extends ConsumerState<DeepBrowseScreen> {
  ListenStatsPeriod _period = ListenStatsPeriod.week;

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(songListProvider);
    final scheme = Theme.of(context).colorScheme;

    // 桌面：内容限宽约 1180 居中，顶部不再让出状态栏高度。
    final double sidePad = AppLayout.isDesktopPlatform
        ? ((MediaQuery.sizeOf(context).width - 1180) / 2).clamp(18.0, 3000.0)
        : AppSpacing.page;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        sidePad,
        AppLayout.isDesktopPlatform
            ? 22
            : MediaQuery.of(context).padding.top + 64,
        sidePad,
        AppLayout.isDesktopPlatform ? 20 : 96,
      ),
      children: [
        SectionHeader(title: t('分组浏览'), padding: EdgeInsets.only(bottom: 8)),
        // 六宫格统一尺寸（用户反馈：同一排卡片一大一小很难看）。
        // 每行固定高度 + stretch，保证同排、跨行都齐平；宽度由 Expanded 填满。
        _browseRow(
          left: _BrowseTile(
            icon: AppIcons.album,
            label: t('专辑'),
            count: _groupCount(list.songs, (s) => s.album ?? t('未知专辑')),
            onTap: () => _openGroups(
              title: t('专辑'),
              groups: _group(list.songs, (s) => s.album ?? t('未知专辑')),
            ),
          ),
          right: _BrowseTile(
            icon: AppIcons.artist,
            label: t('艺人'),
            count: _groupCount(list.songs, (s) => s.artist ?? t('未知歌手')),
            onTap: () => _openGroups(
              title: t('艺人'),
              groups: _group(list.songs, (s) => s.artist ?? t('未知歌手')),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.gap),
        _browseRow(
          left: _BrowseTile(
            icon: AppIcons.folder,
            label: t('文件夹'),
            count: _groupCount(
                list.songs, (s) => _folderNameOf(s)),
            onTap: () => _openGroups(
              title: t('文件夹'),
              groups: _group(list.songs, _folderNameOf),
            ),
          ),
          right: _BrowseTile(
            // 第十一批反馈"流派点开提示读不到内嵌标签"：媒体库（Android 10+）
            // 与 audiotags 内嵌标签都已接入，流派现在真分组；没有流派标签的
            // 歌归入"未知流派"，不再整页弹提示拦着。
            icon: AppIcons.genre,
            label: t('流派'),
            count: _groupCount(list.songs, _genreOf),
            onTap: () => _openGroups(
              title: t('流派'),
              groups: _group(list.songs, _genreOf),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.gap),
        _browseRow(
          left: _BrowseTile(
            icon: AppIcons.year,
            label: t('年份'),
            count: _groupCount(list.songs, (s) => t('{0}').replaceAll('{0}', '${s.year ?? t('未知')}')),
            onTap: () => _openGroups(
              title: t('年份'),
              groups: _group(list.songs, (s) => t('{0}').replaceAll('{0}', '${s.year ?? t('未知年份')}')),
            ),
          ),
          right: _BrowseTile(
            icon: AppIcons.recorder,
            label: t('录音及其他'),
            count: list.archivedSongs.length,
            onTap: () => _openArchived(list.archivedSongs),
          ),
        ),
        const SizedBox(height: AppSpacing.section),

        SectionHeader(title: t('收听统计'), padding: EdgeInsets.only(bottom: 8)),
        _ListenStatsCard(
          period: _period,
          onPeriodChanged: (p) => setState(() => _period = p),
          songs: list.songs,
          events: ref.watch(playlistStateProvider).playEvents,
          onPlaySong: (song) =>
              ref.read(playerStateProvider.notifier).playQueue([song]),
        ),
        const SizedBox(height: AppSpacing.section),
        Text(
          t('提示：流派/年份取自系统媒体库与音频内嵌标签，没写标签的歌会归入「未知」分组；重新扫描一次即可补全。'),
          style: TextStyle(
            fontSize: 10.5,
            height: 1.6,
            color: scheme.onSurface.withValues(alpha: 0.38),
          ),
        ),
      ],
    );
  }

  /// 一行两张等宽等高卡片（固定 84 高，避免内容多少决定卡片大小）。
  Widget _browseRow({required Widget left, required Widget right}) {
    return SizedBox(
      height: 84,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: left),
          const SizedBox(width: AppSpacing.gap),
          Expanded(child: right),
        ],
      ),
    );
  }

  Map<String, List<Song>> _group(
      List<Song> songs, String Function(Song) key) {
    final map = <String, List<Song>>{};
    for (final s in songs) {
      map.putIfAbsent(key(s), () => []).add(s);
    }
    return map;
  }

  /// 流派分组键：空/<unknown> 归"未知流派"（不臆造，但也不再整页拦住）。
  String _genreOf(Song s) {
    final g = s.genre?.trim();
    if (g == null || g.isEmpty || g.toLowerCase() == '<unknown>') {
      return t('未知流派');
    }
    return g;
  }

  /// 文件夹分组键：取路径的末级目录名。
  String _folderNameOf(Song s) {
    final path = s.localFilePath ?? s.playableUri.uri;
    if (!path.contains('/')) return t('其他');
    final dir = path.substring(0, path.lastIndexOf('/'));
    final name = dir.substring(dir.lastIndexOf('/') + 1);
    return name.isEmpty ? t('其他') : name;
  }

  int _groupCount(List<Song> songs, String Function(Song) key) =>
      songs.isEmpty ? 0 : _group(songs, key).length;

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openGroups({
    required String title,
    required Map<String, List<Song>> groups,
  }) async {
    if (groups.isEmpty) {
      _toast(t('暂无分组数据，先扫描本地音乐'));
      return;
    }
    // 全是"未知"组（流派/年份标签缺失）时如实说一句，但仍然让进。
    if (groups.length == 1 && groups.keys.first.startsWith(t('未知'))) {
      _toast(t('这批歌大多没写{0}标签，先用「未知{1}」分组看着；重新扫描后标签会补全').replaceAll('{0}', '${title == t('流派') ? t('流派') : t('年份')}').replaceAll('{1}', '${title}'));
    }
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (context, controller) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(title, style: const TextStyle(fontSize: 14)),
            ),
            Expanded(
              child: ListView(
                controller: controller,
                children: [
                  // 第十一批反馈："点开后单击文件夹应显示歌曲列表而不是直接播放"。
                  // 点组 = 进歌曲列表；想整组播去列表头部点「播放全部」。
                  for (final entry in groups.entries)
                    ListTile(
                      dense: true,
                      leading: Icon(_iconFor(title), size: 20),
                      title: Text(entry.key,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13)),
                      subtitle: Text(t('{0} 首').replaceAll('{0}', '${entry.value.length}'),
                          style: const TextStyle(fontSize: 11)),
                      trailing: Icon(Icons.chevron_right_rounded,
                          size: 20,
                          color: Theme.of(context)
                              .colorScheme
                              .onSurface
                              .withValues(alpha: 0.35)),
                      onTap: () => _openGroupSongs(
                        context,
                        title: '$title · ${entry.key}',
                        songs: entry.value,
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

  /// 二级列表：一组里的歌逐首列出；头部可直接播放全部。
  Future<void> _openGroupSongs(
    BuildContext sheetContext, {
    required String title,
    required List<Song> songs,
  }) {
    return showModalBottomSheet<void>(
      context: sheetContext,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        maxChildSize: 0.92,
        builder: (context, controller) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 10, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      t('{0} · {1} 首').replaceAll('{0}', '${title}').replaceAll('{1}', '${songs.length}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: songs.isEmpty
                        ? null
                        : () {
                            Navigator.pop(context);
                            ref
                                .read(playerStateProvider.notifier)
                                .playQueue(songs);
                          },
                    icon: const Icon(AppIcons.play, size: 15),
                    label: Text(t('播放全部'),
                        style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                controller: controller,
                itemCount: songs.length,
                itemBuilder: (context, index) => SongRow(
                  song: songs[index],
                  dense: true,
                  onTap: () {
                    Navigator.pop(context);
                    ref
                        .read(playerStateProvider.notifier)
                        .playQueue(songs, startIndex: index);
                  },
                  onLongPress: () =>
                      showSongActions(context, ref, songs[index]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  IconData _iconFor(String title) {
    switch (title) {
      case '专辑':
        return AppIcons.album;
      case '艺人':
        return AppIcons.artist;
      default:
        return AppIcons.folder;
    }
  }

  Future<void> _openArchived(List<Song> archived) async {
    if (archived.isEmpty) {
      _toast(t('暂无录音及其他文件'));
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (context, controller) => Column(
          children: [
            Padding(
              padding: EdgeInsets.only(bottom: 6),
              child: Text(t('录音及其他（不进正式曲库与历史）'),
                  style: TextStyle(fontSize: 13)),
            ),
            Expanded(
              child: ListView.builder(
                controller: controller,
                itemCount: archived.length,
                itemBuilder: (context, index) => SongRow(
                  song: archived[index],
                  dense: true,
                  onTap: () {
                    Navigator.pop(context);
                    // 一次性播放：只播这一首（不并入曲库队列）。
                    ref
                        .read(playerStateProvider.notifier)
                        .playQueue([archived[index]]);
                  },
                  onLongPress: () =>
                      showSongActions(context, ref, archived[index]),
                  // 手动提升为音乐（整改7：用户可把单曲归档/提升）。
                  trailing: IconButton(
                    icon: Icon(AppIcons.library,
                        size: 18,
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withValues(alpha: 0.5)),
                    tooltip: t('提升为音乐'),
                    onPressed: () {
                      final song = archived[index];
                      Navigator.pop(context);
                      ref
                          .read(songListProvider.notifier)
                          .promoteToLibrary(song);
                      _toast(t('已提升为音乐：{0}').replaceAll('{0}', '${song.title}'));
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BrowseTile extends StatelessWidget {
  const _BrowseTile({
    required this.icon,
    required this.label,
    required this.count,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SoftCard(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Icon(icon, size: 20, color: scheme.primary.withValues(alpha: 0.8)),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface)),
              const SizedBox(height: 2),
              Text(
                '$count',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.45)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatBlock extends StatelessWidget {
  const _StatBlock({
    required this.value,
    required this.label,
    this.compact = false,
  });

  final String value;
  final String label;

  /// 数字较长时（如"2 小时 13 分"）用小字号，避免撑破两栏布局。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Text(value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: compact ? 15 : 20,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface)),
        const SizedBox(height: 2),
        Text(label,
            style: TextStyle(
                fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.45))),
      ],
    );
  }
}


/// 收听统计卡：本周 / 本月真实聚合（播放流水 + 曲库真实时长）。
class _ListenStatsCard extends StatelessWidget {
  const _ListenStatsCard({
    required this.period,
    required this.onPeriodChanged,
    required this.songs,
    required this.events,
    required this.onPlaySong,
  });

  final ListenStatsPeriod period;
  final ValueChanged<ListenStatsPeriod> onPeriodChanged;
  final List<Song> songs;
  final List<PlayEvent> events;
  final ValueChanged<Song> onPlaySong;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final byId = {for (final s in songs) s.songId: s};
    final summary = summarizeListenStats(
      events: events,
      songsById: byId,
      period: period,
    );
    final label = period == ListenStatsPeriod.week ? t('本周') : t('本月');

    return SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: _StatBlock(
                  value: '${summary.plays}',
                  label: t('{0}播放次数').replaceAll('{0}', '${label}'),
                ),
              ),
              Container(
                width: 1,
                height: 30,
                color: scheme.onSurface.withValues(alpha: 0.08),
              ),
              Expanded(
                child: _StatBlock(
                  value: formatListenDuration(summary.totalDuration),
                  label: t('{0}累计时长').replaceAll('{0}', '${label}'),
                  compact: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              PillTabs(
                labels: [t('本周'), t('本月')],
                currentIndex: period == ListenStatsPeriod.week ? 0 : 1,
                onChanged: (i) => onPeriodChanged(i == 0
                    ? ListenStatsPeriod.week
                    : ListenStatsPeriod.month),
              ),
              const Spacer(),
              Text(
                t('共 {0} 首不同曲目').replaceAll('{0}', '${summary.uniqueSongs}'),
                style: TextStyle(
                  fontSize: 10.5,
                  color: scheme.onSurface.withValues(alpha: 0.45),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (summary.isEmpty)
            Text(
              t('{0}还没有播放记录。听过的歌会自动记进统计（只存本机，不上传）。').replaceAll('{0}', '${label}'),
              style: TextStyle(
                fontSize: 11,
                height: 1.6,
                color: scheme.onSurface.withValues(alpha: 0.5),
              ),
            )
          else ...[
            Text(
              t('最常听'),
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
            const SizedBox(height: 4),
            for (final id in summary.topSongIds)
              if (byId[id] != null)
                InkWell(
                  onTap: () => onPlaySong(byId[id]!),
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Icon(AppIcons.note,
                            size: 15,
                            color: scheme.primary.withValues(alpha: 0.75)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            byId[id]!.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: scheme.onSurface.withValues(alpha: 0.85),
                            ),
                          ),
                        ),
                        Icon(AppIcons.play,
                            size: 15, color: scheme.onSurface.withValues(alpha: 0.35)),
                      ],
                    ),
                  ),
                ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    t('按播放流水聚合，列表更新即刻重算'),
                    style: TextStyle(
                      fontSize: 10,
                      color: scheme.onSurface.withValues(alpha: 0.35),
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => _confirmClear(context),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 30),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: Text(t('清空统计'), style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _confirmClear(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('清空收听统计？'), style: TextStyle(fontSize: 16)),
        content: Text(t('只清播放记录流水，收藏、歌单、喜欢都不动。'),
            style: TextStyle(fontSize: 13, height: 1.6)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('清空')),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) {
      // Provider 在 build 作用域外取：用 ProviderScope.containerOf 拿容器。
      ProviderScope.containerOf(context, listen: false)
          .read(playlistStateProvider.notifier)
          .clearPlayEvents();
    }
  }
}
