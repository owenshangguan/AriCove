// 共用组件：歌曲"三点"快捷操作（搜索结果/列表行右侧的侧滑小面板）。
//
// v0.9.4（用户反馈）：搜索出来的歌，右边要有三个点；点开向左伸出一个窄条，
// 里面是「喜欢」「加入歌单 / 播放队列」，网络音源的歌再加一个「下载」。
//
// 为什么做成行内向左展开，而不是弹窗：用户要的是"就地处理"，
// 弹窗会盖住结果列表、还得再点一次关闭；行内展开一屏能看完、点錯也不打断。
// 展开宽度固定，行高不变——列表不会因为展开而跳版。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../数据层/数据模型/播放日常模型.dart' show Playlist;
import '../数据层/数据模型/歌曲模型.dart';
import '../状态层/播放器状态/播放器状态.dart';
import '../状态层/歌曲列表状态/歌单状态.dart';
import '删除歌曲对话框.dart';
import '设计令牌.dart';
import '../核心层/多语言/多语言服务.dart';

class SongQuickActions extends ConsumerStatefulWidget {
  const SongQuickActions({super.key, required this.song, this.dense = true});

  final Song song;
  final bool dense;

  @override
  ConsumerState<SongQuickActions> createState() => _SongQuickActionsState();
}

class _SongQuickActionsState extends ConsumerState<SongQuickActions> {
  bool _open = false;

  /// 展开面板的固定宽度（每个图标位 41；网络源多一个下载键，宽一点）。
  double get _panelWidth {
    final remote = !widget.song.playableUri.isLocal;
    return remote ? 164 : 123;
  }

  /// 面板固定高度。
  ///
  /// v0.9.5 修 bug：上一版 OverflowBox 只给了宽度约束、没给高度，
  /// 它被放进 ListView 的行里时高度约束是无限的 → 布局阶段直接抛
  /// "RenderConstrainedOverboxBox was given an infinite size"，
  /// 整块搜索结果渲染失败，表现就是"搜索框搜不出东西"（其实数据一直在）。
  /// 高度写死和行高一致，展开/收起都不改行高。
  static const double _panelHeight = 34;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final marks = ref.watch(playlistStateProvider);
    final liked = marks.likes.contains(widget.song.songId);
    final remote = !widget.song.playableUri.isLocal;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 向左展开的窄面板：宽度 0 → 定宽，内容用 OverflowBox 固定尺寸，
        // 展开/收起时不挤压文字列，避免"点了三点整行文字重排"。
        AnimatedContainer(
          duration: const Duration(milliseconds: 190),
          curve: Curves.easeOutCubic,
          width: _open ? _panelWidth : 0,
          height: _panelHeight,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              maxWidth: _panelWidth,
              minWidth: _panelWidth,
              minHeight: _panelHeight,
              maxHeight: _panelHeight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _MiniAction(
                    icon: liked ? AppIcons.heartFilled : AppIcons.heart,
                    color: liked ? scheme.primary : null,
                    tooltip: liked ? t('取消喜欢') : t('喜欢'),
                    onTap: () async {
                      await ref
                          .read(playlistStateProvider.notifier)
                          .toggleLike(widget.song.songId);
                      if (!mounted) return;
                      _toast(liked ? t('已取消喜欢') : t('已加入「我喜欢的」'));
                    },
                  ),
                  _MiniAction(
                    icon: AppIcons.add,
                    tooltip: t('加入歌单 / 播放队列'),
                    onTap: _openAddSheet,
                  ),
                  if (remote)
                    _MiniAction(
                      icon: AppIcons.download,
                      tooltip: t('下载'),
                      onTap: _download,
                    ),
                  // v0.9.8（第九批反馈）：搜索结果的三个点里要有删除。
                  _MiniAction(
                    icon: AppIcons.delete,
                    tooltip: t('删除（列表 / 本地文件）'),
                    onTap: _delete,
                  ),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.all(4),
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          icon: Icon(
            _open ? Icons.chevron_right_rounded : AppIcons.more,
            size: 18,
            color: scheme.onSurface.withValues(alpha: 0.55),
          ),
          tooltip: _open ? t('收起') : t('更多操作'),
          onPressed: () => setState(() => _open = !_open),
        ),
      ],
    );
  }

  Future<void> _openAddSheet() async {
    final playlists = ref.read(playlistStateProvider).playlists;
    final picked = await showModalBottomSheet<Object?>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      t('加入「{0}」').replaceAll('{0}', '${widget.song.title}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
            ListTile(
              dense: true,
              leading: const Icon(AppIcons.queue, size: 20),
              title: Text(t('加入播放队列'), style: TextStyle(fontSize: 13.5)),
              subtitle: Text(t('排在当前歌曲之后'),
                  style: TextStyle(fontSize: 11)),
              onTap: () => Navigator.pop(context, 'queue'),
            ),
            if (playlists.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    t('还没有自建歌单，先新建一个：'),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Theme.of(context)
                          .colorScheme
                          .onSurface
                          .withValues(alpha: 0.5),
                    ),
                  ),
                ),
              ),
            for (final Playlist p in playlists)
              ListTile(
                dense: true,
                leading: const Icon(AppIcons.playlist, size: 20),
                title: Text(p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5)),
                subtitle: Text(t('{0} 首').replaceAll('{0}', '${p.songIds.length}'),
                    style: const TextStyle(fontSize: 11)),
                trailing: p.songIds.contains(widget.song.songId)
                    ? const Icon(Icons.check_rounded, size: 18)
                    : null,
                onTap: () => Navigator.pop(context, p.playlistId),
              ),
            ListTile(
              dense: true,
              leading: const Icon(AppIcons.add, size: 20),
              title: Text(t('新建歌单并加入'), style: TextStyle(fontSize: 13.5)),
              onTap: () => Navigator.pop(context, 'new'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted || picked == null) return;

    final songId = widget.song.songId;
    if (picked == 'queue') {
      await ref.read(playerStateProvider.notifier).addToQueue(widget.song);
      if (!mounted) return;
      _toast(t('已加入播放队列'));
      return;
    }
    if (picked == 'new') {
      final name = await _askPlaylistName();
      if (name == null) return;
      final created =
          await ref.read(playlistStateProvider.notifier).createPlaylist(name);
      if (created == null) return;
      await ref
          .read(playlistStateProvider.notifier)
          .addSongToPlaylist(created.playlistId, songId);
      if (!mounted) return;
      _toast(t('已新建「{0}」并加入').replaceAll('{0}', '${created.name}'));
      return;
    }
    final playlistId = picked as String;
    final already = ref
        .read(playlistStateProvider)
        .playlists
        .firstWhere((p) => p.playlistId == playlistId)
        .songIds
        .contains(songId);
    if (already) {
      _toast(t('这首歌已经在这个歌单里了'));
      return;
    }
    await ref
        .read(playlistStateProvider.notifier)
        .addSongToPlaylist(playlistId, songId);
    if (!mounted) return;
    _toast(t('已加入歌单'));
  }

  Future<String?> _askPlaylistName() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('新建歌单'), style: TextStyle(fontSize: 16)),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
            labelText: t('歌单名称'),
            hintText: t('例如：通勤循环'),
          ),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: Text(t('创建')),
          ),
        ],
      ),
    );
    controller.dispose();
    final trimmed = name?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  void _download() {
    // 如实说明：下载执行层依赖在线音源接入（当前尚未接入），
    // 这里不做"假下载进度条"，只把用户引到设置里的下载配置页。
    _toast(t('下载尚未接入：当前版本无在线音源，可在 设置 → 下载设置 里先配置偏好'));
  }

  /// 删除（先收起面板，再问"仅列表 / 连文件"）。
  Future<void> _delete() async {
    setState(() => _open = false);
    final removed = await confirmDeleteSong(context, ref, widget.song);
    if (removed && mounted) setState(() => _open = false);
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(message),
        duration: const Duration(milliseconds: 1800),
      ));
  }
}

class _MiniAction extends StatelessWidget {
  const _MiniAction({
    required this.icon,
    required this.onTap,
    required this.tooltip,
    this.color,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String tooltip;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap,
        radius: 18,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
          child: Icon(icon, size: 19, color: color ?? scheme.onSurface.withValues(alpha: 0.62)),
        ),
      ),
    );
  }
}
