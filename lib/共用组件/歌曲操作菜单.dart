// 共用组件：歌曲操作菜单（长按/更多按钮弹出）。
//
// 对照 功能逻辑说明书 §3 / 页面规划第二节列表长按菜单：
//   下一首播放 / 加入队列 / 收藏 / 喜欢（两个独立状态）/ 加入歌单 /
//   不再播放 / 标记纯音乐。评分与标签入口保留（详情弹窗内），列表不显示评分标签。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../数据层/数据模型/歌曲模型.dart';
// import '../数据层/取数仓库/歌词与索引接口.dart'; // TODO(下批恢复 audiotags)
import '../状态层/播放器状态/播放器状态.dart';
import '../状态层/歌曲列表状态/歌单状态.dart';
import '删除歌曲对话框.dart';
import '桌面适配.dart';
import '设计令牌.dart';
import '../核心层/多语言/多语言服务.dart';

/// 弹出歌曲操作菜单。
/// 标签编辑对话框（模块9：标题/歌手/专辑/流派/年份，写回文件后刷新列表）。
Future<void> _editTags(
  BuildContext context,
  WidgetRef ref,
  Song song,
) async {
  final titleCtrl = TextEditingController(text: song.title);
  final artistCtrl = TextEditingController(text: song.artist ?? '');
  final albumCtrl = TextEditingController(text: song.album ?? '');
  final genreCtrl = TextEditingController(text: song.genre ?? '');
  final yearCtrl = TextEditingController(text: song.year?.toString() ?? '');
  final saved = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(t('编辑标签'), style: TextStyle(fontSize: 16)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _tagField(t('标题'), titleCtrl),
            _tagField(t('歌手'), artistCtrl),
            _tagField(t('专辑'), albumCtrl),
            _tagField(t('流派'), genreCtrl),
            _tagField(t('年份'), yearCtrl),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(t('取消')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(t('保存并写回')),
        ),
      ],
    ),
  );
  if (saved != true || !context.mounted) return;
  // TODO(下批恢复 audiotags)：写回文件（本地标签编辑服务已实装）。
  // 本批构建环境 Rust 拉取超时暂未打包 audiotags，不假成功：
  // 仅提示"引擎切换中"，不写库不改状态，用户数据零风险。
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(t('标签写回引擎切换中，下一版恢复；本次未保存'))),
    );
  }
}

Widget _tagField(String label, TextEditingController ctrl) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(
        controller: ctrl,
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
      ),
    );

Future<void> showSongActions(
  BuildContext context,
  WidgetRef ref,
  Song song, {
  bool fromPlaylist = false,
  String? playlistId,
}) {
  // 弹窗关闭后还要用页面 context 起"删除确认"，先留一份（弹窗内 context 会失效）。
  final pageContext = context;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      return Consumer(
        builder: (context, ref, _) {
          final marks = ref.watch(playlistStateProvider);
          final mark = markOf(marks, song.songId);
          final scheme = Theme.of(context).colorScheme;

          Future<void> close() async => Navigator.pop(sheetContext);

          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    song.artist ?? t('未知歌手'),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _ActionTile(
                    icon: AppIcons.queue,
                    label: t('下一首播放'),
                    onTap: () async {
                      await ref.read(playerStateProvider.notifier).playNext(song);
                      await close();
                    },
                  ),
                  _ActionTile(
                    icon: AppIcons.playlistAdd,
                    label: t('加入播放队列'),
                    onTap: () async {
                      await ref.read(playerStateProvider.notifier).addToQueue(song);
                      await close();
                    },
                  ),
                  _ActionTile(
                    icon: mark.favorited
                        ? AppIcons.bookmarkFilled
                        : AppIcons.bookmark,
                    label: mark.favorited ? t('取消收藏') : t('收藏'),
                    color: mark.favorited ? AppColors.bookmarkGold : null,
                    onTap: () async {
                      await ref
                          .read(playlistStateProvider.notifier)
                          .toggleFavorite(song.songId);
                      await close();
                    },
                  ),
                  _ActionTile(
                    icon: mark.liked ? AppIcons.heartFilled : AppIcons.heart,
                    label: mark.liked ? t('取消喜欢') : t('喜欢'),
                    color: mark.liked ? AppColors.heartRed : null,
                    onTap: () async {
                      await ref
                          .read(playlistStateProvider.notifier)
                          .toggleLike(song.songId);
                      await close();
                    },
                  ),
                  _ActionTile(
                    icon: AppIcons.playlistAdd,
                    label: t('加入歌单…'),
                    onTap: () async {
                      await _pickPlaylist(context, ref, song);
                      if (sheetContext.mounted) Navigator.pop(sheetContext);
                    },
                  ),
                  if (fromPlaylist && playlistId != null)
                    _ActionTile(
                      icon: AppIcons.delete,
                      label: t('从本歌单移除'),
                      onTap: () async {
                        await ref
                            .read(playlistStateProvider.notifier)
                            .removeSongFromPlaylist(playlistId, song.songId);
                        await close();
                      },
                    ),
                  _ActionTile(
                    icon: AppIcons.edit,
                    label: t('编辑标签（写回文件）'),
                    onTap: () async {
                      await _editTags(context, ref, song);
                      if (sheetContext.mounted) Navigator.pop(sheetContext);
                    },
                  ),
                  _ActionTile(
                    icon: mark.skipForever
                        ? Icons.visibility_rounded
                        : Icons.visibility_off_rounded,
                    label: mark.skipForever
                ? t('恢复播放')
                : t('不再播放（随机/连播跳过）'),
                    onTap: () async {
                      await ref
                          .read(playlistStateProvider.notifier)
                          .toggleSkipForever(song.songId);
                      await close();
                    },
                  ),
                  _ActionTile(
                    icon: Icons.music_off_rounded,
                    label: t('标记为纯音乐（隐藏歌词区）'),
                    onTap: () async {
                      // TODO(后续)：纯音乐标记落库；本阶段先给可读提示，不假成功。
                      if (sheetContext.mounted) {
                        ScaffoldMessenger.of(sheetContext).showSnackBar(
                          SnackBar(
                            content: Text(t('纯音乐标记将在标签编辑阶段落库')),
                          ),
                        );
                      }
                    },
                  ),
                  // v0.16.2：用户反馈"每首歌都出现两次，不知道是不是两个文件夹"。
                  // 先把真实路径亮出来，能立刻判断是不是同一首歌的两份拷贝。
                  _ActionTile(
                    icon: Icons.folder_open_rounded,
                    label: t('查看文件所在位置'),
                    onTap: () async {
                      Navigator.pop(sheetContext);
                      await _showFileLocation(pageContext, song);
                    },
                  ),
                  // v0.9.8（第九批反馈）：播放页/列表的三点菜单要有删除入口。
                  // 先收起菜单再问"列表 / 本地文件"，避免两层弹窗叠在一起。
                  _ActionTile(
                    icon: AppIcons.delete,
                    label: t('删除…（仅列表 / 连文件）'),
                    color: const Color(0xFFD9534F),
                    onTap: () async {
                      Navigator.pop(sheetContext);
                      await confirmDeleteSong(pageContext, ref, song);
                    },
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

/// 查看歌曲真实路径（用户排查"重复歌曲/文件在哪"用）。
Future<void> _showFileLocation(BuildContext context, Song song) async {
  final path = (song.localFilePath?.isNotEmpty ?? false)
      ? song.localFilePath!
      : song.playableUri.uri;
  final friendly = path.startsWith('/storage/emulated/0/')
      ? t('内部存储/{0}').replaceAll('{0}', '${path.substring('/storage/emulated/0/'.length)}')
      : path;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(t('文件所在位置'), style: const TextStyle(fontSize: 16)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(song.title,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          SelectableText(friendly,
              style: const TextStyle(fontSize: 12, height: 1.5)),
          if (friendly != path) ...[
            const SizedBox(height: 6),
            SelectableText(path,
                style: TextStyle(
                    fontSize: 10.5,
                    color: Theme.of(dialogContext)
                        .colorScheme
                        .onSurface
                        .withValues(alpha: 0.45))),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(t('关闭')),
        ),
      ],
    ),
  );
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadii.chip),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 2),
        child: Row(
          children: [
            Icon(icon, size: 20, color: color ?? scheme.onSurface.withValues(alpha: 0.7)),
            const SizedBox(width: 12),
            Text(
              label,
              style: TextStyle(fontSize: 13.5, color: scheme.onSurface),
            ),
          ],
        ),
      ),
    );
  }
}

/// 选择歌单（无歌单时可直接新建）。
Future<void> _pickPlaylist(BuildContext context, WidgetRef ref, Song song) async {
  final controller = ref.read(playlistStateProvider.notifier);
  final playlists = ref.read(playlistStateProvider).playlists;
  final chosen = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsets.only(bottom: 6),
            child: Text(t('加入歌单'), style: TextStyle(fontSize: 14)),
          ),
          for (final p in playlists)
            ListTile(
              dense: true,
              leading: const Icon(AppIcons.library, size: 20),
              title: Text(p.name, style: const TextStyle(fontSize: 13.5)),
              subtitle: Text(t('{0} 首').replaceAll('{0}', '${p.songCount}'),
                  style: const TextStyle(fontSize: 11)),
              onTap: () => Navigator.pop(context, p.playlistId),
            ),
          ListTile(
            dense: true,
            leading: const Icon(AppIcons.add, size: 20),
            title: Text(t('新建歌单…'), style: TextStyle(fontSize: 13.5)),
            onTap: () => Navigator.pop(context, '__new__'),
          ),
        ],
      ),
    ),
  );
  if (chosen == null) return;
  if (!context.mounted) return;
  if (chosen == '__new__') {
    final name = await _askPlaylistName(context);
    if (!context.mounted) return;
    if (name == null || name.trim().isEmpty) return;
    final p = await controller.createPlaylist(name);
    if (p != null) await controller.addSongToPlaylist(p.playlistId, song.songId);
    return;
  }
  await controller.addSongToPlaylist(chosen, song.songId);
}

/// 输入歌单名（新建/重命名共用）。
Future<String?> askPlaylistName(BuildContext context, {String initial = ''}) =>
    _askPlaylistName(context, initial: initial);

Future<String?> _askPlaylistName(BuildContext context,
    {String initial = ''}) async {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(initial.isEmpty ? t('新建歌单') : t('重命名歌单'),
          style: const TextStyle(fontSize: 16)),
      content: TextField(
        controller: controller,
        autofocus: true,
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(hintText: t('歌单名称')),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text),
          child: Text(t('确定')),
        ),
      ],
    ),
  );
}

/// 桌面右键菜单：在光标处弹出歌曲操作（手机端自动回退到长按底部弹层）。
///
/// 与 [showSongActions] 用同一批动作、同一套状态接口，只是落点从"底部弹层"
/// 换成"光标处弹出"，符合桌面右键习惯。
Future<void> showSongActionsAt(
  BuildContext context,
  WidgetRef ref,
  Song song,
  Offset globalPosition, {
  bool fromPlaylist = false,
  String? playlistId,
}) {
  if (!AppLayout.isDesktopPlatform) {
    return showSongActions(context, ref, song,
        fromPlaylist: fromPlaylist, playlistId: playlistId);
  }
  final marks = ref.read(playlistStateProvider);
  final mark = markOf(marks, song.songId);
  return showDesktopMenu(
    context,
    globalPosition: globalPosition,
    maxWidth: 300,
    builder: (menuContext) {
      Future<void> close() async {
        if (Navigator.of(menuContext).canPop()) {
          Navigator.of(menuContext).pop();
        }
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600),
                ),
                Text(
                  song.artist ?? t('未知歌手'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 10.5,
                      color: Theme.of(menuContext)
                          .colorScheme
                          .onSurface
                          .withValues(alpha: 0.5)),
                ),
              ],
            ),
          ),
          _ActionTile(
            icon: AppIcons.queue,
            label: t('下一首播放'),
            onTap: () async {
              await ref.read(playerStateProvider.notifier).playNext(song);
              await close();
            },
          ),
          _ActionTile(
            icon: AppIcons.playlistAdd,
            label: t('加入播放队列'),
            onTap: () async {
              await ref.read(playerStateProvider.notifier).addToQueue(song);
              await close();
            },
          ),
          _ActionTile(
            icon: mark.favorited ? AppIcons.bookmarkFilled : AppIcons.bookmark,
            label: mark.favorited ? t('取消收藏') : t('收藏'),
            color: mark.favorited ? AppColors.bookmarkGold : null,
            onTap: () async {
              await ref
                  .read(playlistStateProvider.notifier)
                  .toggleFavorite(song.songId);
              await close();
            },
          ),
          _ActionTile(
            icon: mark.liked ? AppIcons.heartFilled : AppIcons.heart,
            label: mark.liked ? t('取消喜欢') : t('喜欢'),
            color: mark.liked ? AppColors.heartRed : null,
            onTap: () async {
              await ref
                  .read(playlistStateProvider.notifier)
                  .toggleLike(song.songId);
              await close();
            },
          ),
          _ActionTile(
            icon: AppIcons.playlistAdd,
            label: t('加入歌单…'),
            onTap: () async {
              await close();
              await _pickPlaylist(context, ref, song);
            },
          ),
          if (fromPlaylist && playlistId != null)
            _ActionTile(
              icon: AppIcons.delete,
              label: t('从本歌单移除'),
              onTap: () async {
                await ref
                    .read(playlistStateProvider.notifier)
                    .removeSongFromPlaylist(playlistId, song.songId);
                await close();
              },
            ),
          _ActionTile(
            icon: Icons.folder_open_rounded,
            label: t('查看文件所在位置'),
            onTap: () async {
              await close();
              await _showFileLocation(context, song);
            },
          ),
          _ActionTile(
            icon: AppIcons.delete,
            label: t('删除…（仅列表 / 连文件）'),
            color: const Color(0xFFD9534F),
            onTap: () async {
              await close();
              await confirmDeleteSong(context, ref, song);
            },
          ),
        ],
      );
    },
  );
}
