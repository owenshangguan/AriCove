// 功能模块/首页：桌面宽屏首页。
//
// 排版原则（对齐 MoeKoeMusic / YesPlayMusic / Apple Music 桌面版）：
//   1. 所有块共用同一条左右边线（统一内容宽度 + 统一 16/24 间距），
//      不出现"一段在左、一段在右、中间空一大块"的散乱感；
//   2. 只有一种卡片形态：实心表面 + 10px 圆角 + 1px 描边，不再有玻璃/渐变；
//   3. 信息密度从大到小排：正在播放 → 快捷入口（一行四个）→ 最近添加 → 全部歌曲；
//   4. 不渲染漂浮的表情圆/歌词气泡（桌面上会悬在内容中间，看着乱）。
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/桌面适配.dart';
import '../../共用组件/设计令牌.dart';
import '../../核心层/工具/应用日志.dart';
import '../../核心层/常量/应用常量.dart';
import '../../核心层/多语言/多语言服务.dart';
import '../../数据层/数据模型/歌曲模型.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../状态层/歌曲列表状态/歌单状态.dart';
import '../../状态层/歌曲列表状态/歌曲列表状态.dart';
import '首页界面状态.dart';

/// 桌面卡片表面色：比页面底色亮一档，卡片边界肉眼可辨（纯 surface 会和
/// 背景糊成一片，看着像"图标浮在黑底上"，这正是上一版被说乱的原因）。
Color desktopCardColor(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return dark ? const Color(0xFF17181C) : const Color(0xFFFFFFFF);
}

Color desktopCardBorder(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return (dark ? Colors.white : Colors.black).withValues(alpha: dark ? 0.07 : 0.06);
}

class DesktopHomePage extends ConsumerWidget {
  const DesktopHomePage({super.key, required this.onOpenLibrary});

  /// 点专辑封面墙时切到曲库页（桌面外壳提供的回调）。
  final VoidCallback onOpenLibrary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(songListProvider);
    final songs = data.songs;
    final scanning = data.scanning;
    void scan() => ref.read(songListProvider.notifier).scanAndRefresh();
    return MaxWidthCenter(
      maxWidth: 1240,
      child: SingleChildScrollView(
        // 底部留出播放条高度：否则最后一屏内容会被常驻播放条盖住
          // （上一版"全部歌曲"第一行正好压在播放条下面）。
          padding: EdgeInsets.fromLTRB(32, 24, 32, AppLayout.playerBarHeight + 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Header(
              songCount: songs.length,
              scanning: scanning,
              progress: data.scanProgressText,
              onScan: scan,
            ),
            const SizedBox(height: 20),
            const _NowPlayingBanner(),
            const SizedBox(height: 16),
            const _QuickRow(),
            const SizedBox(height: 26),
            if (songs.isEmpty)
              _EmptyLibrary(scanning: scanning, onScan: scan)
            else ...[
              _SectionTitle(title: t('最近添加'), hint: '${songs.length} ${t('首')}'),
              const SizedBox(height: 12),
              _AlbumWall(songs: songs, onTap: onOpenLibrary),
              const SizedBox(height: 26),
              _SectionTitle(title: t('全部歌曲'), hint: ''),
              const SizedBox(height: 10),
              _SongRows(all: songs, limit: 12),
            ],
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.songCount,
    required this.scanning,
    required this.onScan,
    this.progress,
  });

  final int songCount;
  final bool scanning;
  final String? progress;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              t('首页'),
              style: TextStyle(
                fontSize: 24,
                height: 1.1,
                fontWeight: FontWeight.w700,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              scanning
                  ? (progress?.isNotEmpty == true ? progress! : t('正在扫描本地音乐…'))
                  : '$songCount ${t('首')}',
              style: TextStyle(
                fontSize: 12,
                color: scheme.onSurface.withValues(alpha: dark ? 0.45 : 0.5),
              ),
            ),
          ],
        ),
        const Spacer(),
        SizedBox(
          height: 34,
          child: OutlinedButton.icon(
            onPressed: scanning ? null : onScan,
            icon: Icon(scanning ? Icons.hourglass_top : Icons.refresh, size: 15),
            label: Text(t('扫描本地音乐'), style: const TextStyle(fontSize: 12.5)),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              side: BorderSide(color: scheme.onSurface.withValues(alpha: 0.14)),
              foregroundColor: scheme.onSurface.withValues(alpha: 0.85),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 正在播放横幅：一条内容线（封面 / 文本 / 播控），不再塞表情圆。
class _NowPlayingBanner extends ConsumerWidget {
  const _NowPlayingBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final player = ref.watch(playerStateProvider);
    final song = player.currentSong;
    final notifier = ref.read(playerStateProvider.notifier);
    // 小窗（1200x600 这类）里横幅占掉四分之一屏太挤：矮窗整体降一档，
    // 高度 148→120、封面 112→84，内边距同步收紧（1.0.6 修小窗溢出）。
    final compact = MediaQuery.sizeOf(context).height < 660;
    final double bannerHeight = compact ? 120 : 148;
    final double coverSize = compact ? 84 : 112;
    final double bannerPad = compact ? 14 : 18;
    return HoverRegion(
      radius: 10,
      onTap: () {
        AppLog.i('ui', 'banner-open-player');
        context.push(RoutePaths.playPage);
      },
      cursor: SystemMouseCursors.click,
      child: Container(
      height: bannerHeight,
      padding: EdgeInsets.all(bannerPad),
      decoration: BoxDecoration(
        color: desktopCardColor(context),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: desktopCardBorder(context)),
      ),
      child: Row(
        children: [
          CoverThumb(song: song, size: coverSize, radius: 8),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  song?.title ?? t('还没有播放'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  song?.artist ?? t('从曲库选一首开始'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: scheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    _RoundButton(
                      icon: AppIcons.previous,
                      onTap: song == null ? null : () => notifier.previous(),
                    ),
                    const SizedBox(width: 10),
                    _RoundButton(
                      icon: player.isPlaying ? AppIcons.pause : AppIcons.play,
                      primary: true,
                      onTap: song == null ? null : () => notifier.togglePlay(),
                    ),
                    const SizedBox(width: 10),
                    _RoundButton(
                      icon: AppIcons.next,
                      onTap: song == null ? null : () => notifier.next(),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            song == null ? '--:--' : _fmt(song.duration ?? Duration.zero),
            style: TextStyle(
              fontSize: 12,
              color: scheme.onSurface.withValues(alpha: dark ? 0.4 : 0.45),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
      ),
    );
  }

  static String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return d.inHours > 0 ? '${d.inHours}:$m:$s' : '$m:$s';
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, this.onTap, this.primary = false});
  final IconData icon;
  final VoidCallback? onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final size = primary ? 36.0 : 32.0;
    return HoverRegion(
      radius: size / 2,
      onTap: onTap,
      enabled: onTap != null,
      cursor: SystemMouseCursors.click,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: primary
              ? scheme.onSurface.withValues(alpha: 0.92)
              : Colors.transparent,
          border: primary
              ? null
              : Border.all(color: scheme.onSurface.withValues(alpha: 0.16)),
        ),
        child: Icon(
          icon,
          size: primary ? 19 : 16,
          color: primary
              ? scheme.surface
              : scheme.onSurface.withValues(alpha: onTap == null ? 0.3 : 0.8),
        ),
      ),
    );
  }
}

/// 一排四个快捷入口（等宽、等距、同一行），替代原来的 2×2 方块。
class _QuickRow extends ConsumerWidget {
  const _QuickRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final songs = ref.watch(songListProvider).songs;
    final marks = ref.watch(playlistStateProvider);
    final player = ref.read(playerStateProvider.notifier);
    final items = <(IconData, String, String, VoidCallback)>[
      (
        AppIcons.heart,
        t('我喜欢的'),
        '${marks.likes.length} ${t('首')}',
        // 用户 2026-12-17：点卡片直接进这份歌单，别先跳曲库。
        () => context.push(
            '${RoutePaths.librarySongs}?section=${LibrarySection.liked.name}'),
      ),
      (
        AppIcons.shuffle,
        t('随机漫游'),
        t('避开最近 10 首'),
        () {
          if (songs.isEmpty) return;
          final shuffled = [...songs]..shuffle();
          player.playQueue(shuffled, startIndex: 0);
        },
      ),
      (
        AppIcons.history,
        t('最近播放'),
        '${marks.recentlyPlayedIds.length} ${t('首')}',
        () => context.push(
            '${RoutePaths.librarySongs}?section=${LibrarySection.recent.name}'),
      ),
      (
        AppIcons.folder,
        t('本地音乐'),
        '${songs.length} ${t('首')}',
        () => context.push(
            '${RoutePaths.librarySongs}?section=${LibrarySection.all.name}'),
      ),
    ];
    return Row(
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(width: 16),
          Expanded(
            child: HoverRegion(
              radius: 10,
              onTap: items[i].$4,
              child: Container(
                height: 74,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: desktopCardColor(context),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: desktopCardBorder(context)),
                ),
                child: Row(
                  children: [
                    Icon(items[i].$1,
                        size: 18,
                        color: scheme.onSurface.withValues(alpha: 0.7)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            items[i].$2,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            items[i].$3,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: scheme.onSurface.withValues(alpha: 0.45),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.hint});
  final String title;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: scheme.onSurface,
          ),
        ),
        const SizedBox(width: 10),
        if (hint.isNotEmpty)
          Text(
            hint,
            style: TextStyle(
              fontSize: 11.5,
              color: scheme.onSurface.withValues(alpha: 0.42),
            ),
          ),
      ],
    );
  }
}

/// 专辑封面墙：等宽卡片横向排布，与内容区左边缘对齐。
class _AlbumWall extends StatelessWidget {
  const _AlbumWall({required this.songs, required this.onTap});
  final List<Song> songs;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final seen = <String>{};
    final tiles = <(Song, int)>[];
    for (final s in songs) {
      final key = (s.album ?? '').isEmpty ? s.songId : s.album!;
      if (!seen.add(key)) continue;
      tiles.add((s, songs.where((x) => (x.album ?? '') == (s.album ?? '')).length));
      if (tiles.length >= 8) break;
    }
    // 成熟播放器的做法：自适应网格（宽窗 7~8 列，窄窗 3~4 列），
    // 不再横向滚动——桌面鼠标没有横滑习惯，一屏看全也更整齐。
    return LayoutBuilder(builder: (context, c) {
      const gap = 16.0;
      const target = 156.0;
      final cols = ((c.maxWidth + gap) / (target + gap)).floor().clamp(2, 8);
      final tileW = (c.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(
        spacing: gap,
        runSpacing: 18,
        children: [
          for (var i = 0; i < tiles.length; i++)
          SizedBox(
            width: tileW,
            child: HoverRegion(
              radius: 8,
              onTap: onTap,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CoverThumb(song: tiles[i].$1, size: tileW, radius: 10),
                  const SizedBox(height: 8),
                  Text(
                    (tiles[i].$1.album?.isNotEmpty ?? false)
                        ? tiles[i].$1.album!
                        : tiles[i].$1.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${tiles[i].$1.artist ?? t('未知歌手')} · ${tiles[i].$2} ${t('首')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: scheme.onSurface.withValues(alpha: 0.42),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    });
  }
}

/// 紧凑歌曲行：点一行从该行起播。
class _SongRows extends ConsumerWidget {
  const _SongRows({required this.all, required this.limit});
  final List<Song> all;
  final int limit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final list = all.take(limit).toList();
    return Column(
      children: [
        // 表头：成熟播放器（YesPlayMusic / Apple Music）都是"序号 · 标题 ·
        // 歌手 · 时长"四列对齐，列表因此显得有骨架，而不是一叠卡片。
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
          child: Row(
            children: [
              SizedBox(
                width: 34,
                child: Text('#',
                    style: TextStyle(
                        fontSize: 10.5,
                        color: scheme.onSurface.withValues(alpha: 0.35))),
              ),
              Expanded(
                child: Text(t('标题'),
                    style: TextStyle(
                        fontSize: 10.5,
                        color: scheme.onSurface.withValues(alpha: 0.35))),
              ),
              SizedBox(
                width: 190,
                child: Text(t('歌手'),
                    style: TextStyle(
                        fontSize: 10.5,
                        color: scheme.onSurface.withValues(alpha: 0.35))),
              ),
              SizedBox(
                width: 52,
                child: Text(t('时长'),
                    textAlign: TextAlign.right,
                    style: TextStyle(
                        fontSize: 10.5,
                        color: scheme.onSurface.withValues(alpha: 0.35))),
              ),
            ],
          ),
        ),
        Divider(
            height: 1, color: scheme.onSurface.withValues(alpha: 0.06)),
        for (var i = 0; i < list.length; i++)
          HoverRegion(
            radius: 8,
            onTap: () =>
                ref.read(playerStateProvider.notifier).playQueue(all, startIndex: i),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 34,
                    child: Text('${i + 1}'.padLeft(2, '0'),
                        style: TextStyle(
                            fontSize: 11.5,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color:
                                scheme.onSurface.withValues(alpha: 0.35))),
                  ),
                  CoverThumb(song: list[i], size: 36, radius: 6),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      list[i].title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 190,
                    child: Text(
                      list[i].artist ?? t('未知歌手'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurface.withValues(alpha: 0.5),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 52,
                    child: Text(
                      _fmt(list[i].duration),
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurface.withValues(alpha: 0.42),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  static String _fmt(Duration? d) {
    if (d == null) return '--:--';
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.scanning, required this.onScan});
  final bool scanning;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 44),
      decoration: BoxDecoration(
        color: desktopCardColor(context),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: desktopCardBorder(context)),
      ),
      child: Column(
        children: [
          Icon(Icons.library_music_outlined,
              size: 40, color: scheme.onSurface.withValues(alpha: 0.32)),
          const SizedBox(height: 12),
          Text(
            t('还没有本地音乐'),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: scheme.onSurface.withValues(alpha: 0.85),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            t('点「扫描本地音乐」把电脑上的歌收进来'),
            style: TextStyle(
              fontSize: 12,
              color: scheme.onSurface.withValues(alpha: 0.45),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: scanning ? null : onScan,
            icon: const Icon(Icons.search, size: 16),
            label: Text(t('扫描本地音乐')),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
