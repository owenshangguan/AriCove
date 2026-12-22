// =============================================================================
// 📄 歌单库屏.dart
// =============================================================================
// 所属层级：功能模块（首页左一屏）
// 职责：v0.17.0 歌单页改版后，本屏只做「歌单目录」——自建歌单列表 + 新建歌单入口，
//       另加 4 个系统列表条目（全部歌曲 / 我喜欢的 / 收藏 / 最近播放）。
//       本屏不再内嵌任何歌曲列表：点条目跳独立页 PlaylistSongsPage
//       （RoutePaths.librarySongs = /library/songs），在线侧仍只展示用户自行导入的已授权音源。
// 关键依赖：flutter_riverpod（songListProvider / playlistStateProvider）、
//           go_router（context.push 跳到歌单歌曲列表页）、播放日常模型（Playlist）
// 被谁用：首页壳（首页四层结构.dart）左一屏入口
// 维护提示：本屏只列"条目"，歌曲一律在 PlaylistSongsPage 里看；
//           改版前这里是"歌单标签流 + 页内就地展开歌曲列表 + 全部歌曲列表 + A-Z 索引条"，
//           上下两段混排被用户指出迷惑，故整段移除（索引条随全部歌曲列表一起搬走）。
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/歌曲操作菜单.dart';
import '../../共用组件/动效反馈.dart';
import '../../共用组件/设计令牌.dart';
import '../../共用组件/桌面适配.dart';
import '../../核心层/常量/应用常量.dart';
import '../../数据层/数据模型/播放日常模型.dart' show Playlist;
import '../../状态层/歌曲列表状态/歌单状态.dart';
import '../../状态层/歌曲列表状态/歌曲列表状态.dart';
import '首页界面状态.dart';
import '../../核心层/多语言/多语言服务.dart';
import '网络存储卡片区.dart';

/// 歌单库屏（LibraryScreen）。
class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(homeUiProvider);
    final scheme = Theme.of(context).colorScheme;
    // edge-to-edge 后内容从屏幕顶端开始：加回状态栏高度，避免标签贴到状态栏下。
    final topInset = MediaQuery.of(context).padding.top;
    // 桌面：顶栏不再让出状态栏高度（22 就够），底部不留手势条高度。
    final bool desktop = AppLayout.isDesktopPlatform;
    final double bottomPad = desktop ? 16 : 96;
    return MaxWidthCenter(
      maxWidth: 1080,
      child: Padding(
      padding: EdgeInsets.fromLTRB(
          AppSpacing.page, desktop ? 22 : topInset + 64, AppSpacing.page, bottomPad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PillTabs(
                labels: [t('本地'), t('在线')],
                currentIndex: ui.libraryTabIndex,
                onChanged: (i) =>
                    ref.read(homeUiProvider.notifier).setLibraryTab(i),
              ),
              const Spacer(),
              IconButton(
                icon: Icon(AppIcons.search,
                    size: 20, color: scheme.onSurface.withValues(alpha: 0.65)),
                onPressed: () => ref
                    .read(homeUiProvider.notifier)
                    .toggleOverlay(HomeOverlayCard.search),
                tooltip: t('搜索'),
              ),
              // v0.16.5：刷新本地曲库——重新扫一遍"哪些还在/新增了哪些"，
              // 本地已删除的从全部歌曲移除（歌单里置灰）。
              IconButton(
                icon: Icon(Icons.refresh_rounded,
                    size: 20, color: scheme.onSurface.withValues(alpha: 0.65)),
                onPressed: () async {
                  final notifier = ref.read(songListProvider.notifier);
                  await notifier.scanAndRefresh();
                  final removed = await notifier.refreshPresence();
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context)
                    ..clearSnackBars()
                    ..showSnackBar(SnackBar(
                      content: Text(removed == 0
                          ? t('曲库已刷新，文件都在')
                          : t('曲库已刷新，移除 {0} 首已不存在的歌曲')
                              .replaceAll('{0}', '$removed')),
                      duration: const Duration(seconds: 2),
                    ));
                },
                tooltip: t('刷新曲库'),
              ),
              // v0.9.4：首页搜索条右边那个"扫描"圆钮搬到这一屏——
              // 扫描属于"曲库"的事，放在曲库页比放在首页搜索条旁边更合理。
              IconButton(
                icon: Icon(AppIcons.scan,
                    size: 20, color: scheme.onSurface.withValues(alpha: 0.65)),
                onPressed: () => ref
                    .read(homeUiProvider.notifier)
                    .toggleOverlay(HomeOverlayCard.scan),
                tooltip: t('扫描本地音乐'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: ui.libraryTabIndex == 0
                ? const _LocalLibraryView()
                : const _OnlineLibraryView(),
          ),
        ],
      ),
      ),
    );
  }
}

/// 左一屏：只列"歌单条目"和"新建歌单"，点条目再跳独立歌曲列表页。
///
/// 用户反馈：原来"上面歌单标签、下面歌曲列表"挤在一屏，看起来迷惑；
/// 改成成熟做法——本屏只做歌单（自建歌单 + 系统列表），歌曲一律点进去看。
class _LocalLibraryView extends ConsumerWidget {
  const _LocalLibraryView();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(songListProvider);
    final marks = ref.watch(playlistStateProvider);
    final scheme = Theme.of(context).colorScheme;

    // 系统列表也当成"歌单条目"：点进去看对应歌曲列表，本屏不内嵌歌曲。
    final smartLists = <(LibrarySection, String, IconData, int)>[
      (
        LibrarySection.all,
        t('全部歌曲'),
        Icons.library_music_outlined,
        list.songs.length,
      ),
      (
        LibrarySection.liked,
        t('我喜欢的'),
        Icons.favorite_border_rounded,
        list.songs.where((s) => marks.likes.contains(s.songId)).length,
      ),
      (
        LibrarySection.favorites,
        t('收藏'),
        Icons.bookmark_border_rounded,
        list.songs.where((s) => marks.favorites.contains(s.songId)).length,
      ),
      (
        LibrarySection.recent,
        t('最近播放'),
        Icons.history_rounded,
        marks.recentlyPlayedIds.length,
      ),
    ];

    return ListView(
      padding: const EdgeInsets.only(bottom: 12),
      children: [
        if (list.scanning) ...[
          Row(
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 8),
              Text(
                list.scanProgressText ?? t('正在扫描…'),
                style: TextStyle(
                  fontSize: 11.5,
                  color: scheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        if (list.errorMessage != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SoftCard(
              color: scheme.error.withValues(alpha: 0.08),
              borderColor: scheme.error.withValues(alpha: 0.3),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded,
                      size: 16, color: scheme.error),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      list.errorMessage!,
                      style: TextStyle(fontSize: 11.5, color: scheme.error),
                    ),
                  ),
                ],
              ),
            ),
          ),

        // ── 自建歌单：只列歌单本身 + 新建入口 ──
        SectionHeader(
          title: t('自建歌单'),
          actionText: t('新建歌单'),
          onAction: () => _createPlaylist(context, ref),
        ),
        if (marks.playlists.isEmpty)
          _CreatePlaylistEntryTile(onTap: () => _createPlaylist(context, ref))
        else
          // 宽屏多列（3~4 列），窄屏保持单列——卡片不再被拉满整窗。
          LayoutBuilder(
            builder: (gridContext, constraints) {
              final cols = (constraints.maxWidth / 300).floor().clamp(1, 4);
              final tileWidth =
                  (constraints.maxWidth - (cols - 1) * AppSpacing.gap) / cols;
              return Wrap(
                spacing: AppSpacing.gap,
                runSpacing: AppSpacing.gap,
                children: [
                  for (var i = 0; i < marks.playlists.length; i++)
                    SizedBox(
                      width: tileWidth,
                      child: StaggerIn(
                        index: i,
                        child: _PlaylistEntryTile(playlist: marks.playlists[i]),
                      ),
                    ),
                ],
              );
            },
          ),
        const SizedBox(height: 18),

        // ── 系统列表：同样是"条目"，点进去才是歌曲列表 ──
        LayoutBuilder(
          builder: (gridContext, constraints) {
            final cols = (constraints.maxWidth / 260).floor().clamp(1, 4);
            final tileWidth =
                (constraints.maxWidth - (cols - 1) * AppSpacing.gap) / cols;
            return Wrap(
              spacing: AppSpacing.gap,
              runSpacing: AppSpacing.gap,
              children: [
                for (var i = 0; i < smartLists.length; i++)
                  SizedBox(
                    width: tileWidth,
                    child: StaggerIn(
                      index: i,
                      child: _SmartListEntryTile(
                        label: smartLists[i].$2,
                        icon: smartLists[i].$3,
                        count: smartLists[i].$4,
                        onTap: () => context.push(
                          '${RoutePaths.librarySongs}?section=${smartLists[i].$1.name}',
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 18),

        // ── 网络存储快捷入口（v1.0.5）：WebDAV / SMB / NAS 存过就留一张卡片 ──
        const NetworkStorageSection(),
      ],
    );
  }

  /// 新建歌单（空态整块点击与"新建歌单"按钮共用同一入口）。
  Future<void> _createPlaylist(BuildContext context, WidgetRef ref) async {
    final name = await askPlaylistName(context);
    if (name == null || name.trim().isEmpty) return;
    await ref.read(playlistStateProvider.notifier).createPlaylist(name);
  }
}

/// 歌单条目：名称 + 曲目数 + 右侧菜单（重命名 / 删除），点击进入歌曲列表。
class _PlaylistEntryTile extends ConsumerWidget {
  const _PlaylistEntryTile({required this.playlist});

  final Playlist playlist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SoftCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        onTap: () => context.push(
          '${RoutePaths.librarySongs}?playlist=${playlist.playlistId}',
        ),
        // 桌面右键：在原位弹重命名 / 删除（与右侧三点菜单同一套动作）。
        onSecondaryTapAt: (position) => showDesktopMenu(
          context,
          globalPosition: position,
          maxWidth: 220,
          builder: (menuContext) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ContextRow(
                label: t('重命名'),
                onTap: () {
                  Navigator.of(menuContext).pop();
                  _playlistMenuAction(context, ref, playlist, 'rename');
                },
              ),
              _ContextRow(
                label: t('删除歌单'),
                color: const Color(0xFFD9534F),
                onTap: () {
                  Navigator.of(menuContext).pop();
                  _playlistMenuAction(context, ref, playlist, 'delete');
                },
              ),
            ],
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(AppIcons.library, size: 20, color: scheme.primary),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    playlist.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    t('{0} 首').replaceAll('{0}', '${playlist.songCount}'),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurface.withValues(alpha: 0.55),
                    ),
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              icon: Icon(AppIcons.more,
                  size: 18, color: scheme.onSurface.withValues(alpha: 0.45)),
              onSelected: (value) =>
                  _playlistMenuAction(context, ref, playlist, value),
              itemBuilder: (menuContext) => [
                PopupMenuItem(value: 'rename', child: Text(t('重命名'))),
                PopupMenuItem(value: 'delete', child: Text(t('删除歌单'))),
              ],
            ),
            Icon(AppIcons.chevronRight,
                size: 18, color: scheme.onSurface.withValues(alpha: 0.35)),
          ],
        ),
      ),
    );
  }
}

/// 新建歌单条目（空态常驻入口，占位虚线卡片风格）。
class _CreatePlaylistEntryTile extends StatelessWidget {
  const _CreatePlaylistEntryTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SoftCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        onTap: onTap,
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.add_rounded, size: 20, color: scheme.primary),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                t('新建歌单'),
                style:
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
            Icon(AppIcons.chevronRight,
                size: 18, color: scheme.onSurface.withValues(alpha: 0.35)),
          ],
        ),
      ),
    );
  }
}

/// 系统列表条目（全部歌曲 / 我喜欢的 / 收藏 / 最近播放）。
class _SmartListEntryTile extends StatelessWidget {
  const _SmartListEntryTile({
    required this.label,
    required this.icon,
    required this.count,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SoftCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        onTap: onTap,
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: scheme.secondaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, size: 20, color: scheme.onSecondaryContainer),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style:
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
            Text(
              t('{0} 首').replaceAll('{0}', '$count'),
              style: TextStyle(
                fontSize: 11.5,
                color: scheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
            const SizedBox(width: 6),
            Icon(AppIcons.chevronRight,
                size: 18, color: scheme.onSurface.withValues(alpha: 0.35)),
          ],
        ),
      ),
    );
  }
}

class _OnlineLibraryView extends StatelessWidget {
  const _OnlineLibraryView();

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: EmptyHint(
        icon: AppIcons.source,
        message: t('尚未导入在线音源\n仅展示您自行导入的已授权音源内容，不内置任何源'),
        actionText: t('去音源管理'),
        onAction: () =>
            context.push('${RoutePaths.settings}/${RoutePaths.sourceManageSub}'),
      ),
    );
  }
}

/// 歌单操作（重命名 / 删除）：右侧三点菜单与桌面右键共用。
Future<void> _playlistMenuAction(
  BuildContext context,
  WidgetRef ref,
  Playlist playlist,
  String value,
) async {
  if (value == 'rename') {
    final name = await askPlaylistName(context, initial: playlist.name);
    if (name == null || name.trim().isEmpty) return;
    await ref
        .read(playlistStateProvider.notifier)
        .renamePlaylist(playlist.playlistId, name);
  } else if (value == 'delete') {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('删除歌单')),
        content: Text(playlist.name),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(t('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(t('删除')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref
        .read(playlistStateProvider.notifier)
        .deletePlaylist(playlist.playlistId);
  }
}

/// 右键菜单里的一行（简易版操作项）。
class _ContextRow extends StatelessWidget {
  const _ContextRow({required this.label, required this.onTap, this.color});

  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Row(
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 13, color: color ?? scheme.onSurface),
            ),
          ],
        ),
      ),
    );
  }
}
