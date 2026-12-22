// 功能模块/曲库：歌单歌曲列表页（v0.17.0 歌单页改版）。
//
// 左一屏（歌单库屏）改版后只列歌单条目，点某个歌单/系统列表才进到这里：
//   · 顶栏标题 = 歌单名（系统列表用其名称）；
//   · 正文只有"这一份歌单的歌曲"：曲目数 + 播放全部 + 逐首列表（长按出操作菜单）；
//   · 右侧 A-Z 索引条（v0.17.1 重做）：按住字母条上下拖动即可连续定位，
//     松手停在对应分组的首曲；字母高亮 + 触感反馈 + 跟手（无动画等待）。
//     列表改为 ListView.builder + 固定行高（懒加载），不再一次性构建全部行、
//     也不再逐行挂入场动画——这是之前"滑动卡、点进去卡"的主因；
//   · 自建歌单可在右上角重命名 / 删除；删除后自动返回左一屏。
//
// 路由：RoutePaths.librarySongs（/library/songs），
// query 参数 playlist=<歌单 id> 或 section=<LibrarySection 名>。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/页面空壳.dart';
import '../../共用组件/歌曲操作菜单.dart';
import '../../共用组件/设计令牌.dart';
import '../../核心层/多语言/多语言服务.dart';
import '../../数据层/数据模型/播放日常模型.dart' show Playlist;
import '../../数据层/数据模型/歌曲模型.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../状态层/歌曲列表状态/歌单状态.dart';
import '../../状态层/歌曲列表状态/歌曲列表状态.dart';
import '../首页/首页界面状态.dart';

/// 歌单歌曲列表页（PlaylistSongsPage）。
class PlaylistSongsPage extends ConsumerWidget {
  const PlaylistSongsPage({super.key, this.playlistId, this.section});

  /// 自建歌单 id（与 [section] 二选一）。
  final String? playlistId;

  /// 系统列表（全部歌曲 / 我喜欢的 / 收藏 / 最近播放）。
  final LibrarySection? section;

  static String _sectionTitle(LibrarySection s) {
    switch (s) {
      case LibrarySection.all:
        return t('全部歌曲');
      case LibrarySection.liked:
        return t('我喜欢的');
      case LibrarySection.favorites:
        return t('收藏');
      case LibrarySection.recent:
        return t('最近播放');
      case LibrarySection.recentAdded:
        return t('最近添加');
      case LibrarySection.mostPlayed:
        return t('最常播放');
      case LibrarySection.history:
        return t('播放历史');
    }
  }

  static List<Song> _songsForSection(
    LibrarySection section,
    SongListStateData list,
    PlaylistStateData marks,
  ) {
    switch (section) {
      case LibrarySection.all:
        return list.songs;
      case LibrarySection.liked:
        return list.songs.where((s) => marks.likes.contains(s.songId)).toList();
      case LibrarySection.favorites:
        return list.songs
            .where((s) => marks.favorites.contains(s.songId))
            .toList();
      case LibrarySection.recent:
      case LibrarySection.mostPlayed:
      case LibrarySection.history:
        final byId = {for (final s in list.songs) s.songId: s};
        return [
          for (final id in marks.recentlyPlayedIds)
            if (byId[id] != null) byId[id]!,
        ];
      case LibrarySection.recentAdded:
        return list.songs.reversed.take(50).toList();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final list = ref.watch(songListProvider);
    final marks = ref.watch(playlistStateProvider);

    Playlist? playlist;
    if (playlistId != null) {
      for (final p in marks.playlists) {
        if (p.playlistId == playlistId) {
          playlist = p;
          break;
        }
      }
    }

    final wantedSection = section ?? LibrarySection.all;
    final songs = playlist != null
        ? ref
              .read(playlistStateProvider.notifier)
              .resolveSongs(playlist, list.songs)
        : _songsForSection(wantedSection, list, marks);
    final title = playlist?.name ?? _sectionTitle(wantedSection);

    return PageShell(
      title: title,
      showBackButton: true,
      actions: playlist == null
          ? null
          : <Widget>[
              PopupMenuButton<String>(
                icon: Icon(
                  AppIcons.more,
                  size: 20,
                  color: scheme.onSurface.withValues(alpha: 0.6),
                ),
                onSelected: (value) async {
                  if (value == 'rename') {
                    final name = await askPlaylistName(
                      context,
                      initial: playlist!.name,
                    );
                    if (name == null || name.trim().isEmpty) return;
                    await ref
                        .read(playlistStateProvider.notifier)
                        .renamePlaylist(playlist!.playlistId, name);
                  } else if (value == 'delete') {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (dialogContext) => AlertDialog(
                        title: Text(t('删除歌单')),
                        content: Text(playlist!.name),
                        actions: [
                          TextButton(
                            onPressed: () =>
                                Navigator.pop(dialogContext, false),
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
                        .deletePlaylist(playlist!.playlistId);
                    if (context.mounted) context.pop();
                  }
                },
                itemBuilder: (menuContext) => [
                  PopupMenuItem(value: 'rename', child: Text(t('重命名'))),
                  PopupMenuItem(value: 'delete', child: Text(t('删除歌单'))),
                ],
              ),
            ],
      body: playlistId != null && playlist == null
          ? _EmptyBody(message: t('歌单为空'), actionText: null, onAction: null)
          : songs.isEmpty
          ? _EmptyBody(
              message: playlist != null
                  ? t('这个歌单还没有歌')
                  : (wantedSection == LibrarySection.all
                        ? t('曲库为空，先扫描本地音乐')
                        : t('这里还没有歌')),
              actionText: playlist != null
                  ? null
                  : (wantedSection == LibrarySection.all ? t('开始扫描') : null),
              onAction: playlist != null
                  ? null
                  : () => ref.read(songListProvider.notifier).scanAndRefresh(),
            )
          : _SongsWithIndex(songs: songs, playlistId: playlist?.playlistId),
    );
  }
}

/// 空态正文（整页居中的可点提示，不是一行白板）。
class _EmptyBody extends StatelessWidget {
  const _EmptyBody({
    required this.message,
    required this.actionText,
    required this.onAction,
  });

  final String message;
  final String? actionText;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.page),
        child: EmptyHint(
          icon: AppIcons.folder,
          message: message,
          actionText: actionText,
          onAction: onAction,
        ),
      ),
    );
  }
}

/// 带 A-Z 索引条的歌曲列表（v0.17.1）。
///
/// 为什么重做：
///   · 旧版索引条只响应"点字母"，没有拖动；列表还是 ListView(children:)
///     一次性把所有行连同入场动画一起建出来，歌一多就明显掉帧。
///   · 现在列表走 ListView.builder + itemExtent（懒加载、布局可预算），
///     行不再挂逐行入场动画；索引条按住即可上下滑动，字母切换只做
///     jumpTo（无动画等待）+ 触感反馈，做到"跟手"。
class _SongsWithIndex extends ConsumerStatefulWidget {
  const _SongsWithIndex({required this.songs, this.playlistId});

  final List<Song> songs;

  /// 当前歌单 id（右键菜单里的"从本歌单移除"需要；系统列表为 null）。
  final String? playlistId;

  @override
  ConsumerState<_SongsWithIndex> createState() => _SongsWithIndexState();
}

class _SongsWithIndexState extends ConsumerState<_SongsWithIndex> {
  final ScrollController _controller = ScrollController();

  /// 索引条每个字母占的高度（固定值：拖动时按像素换算字母，无需测量）。
  static const double _letterExtent = 13;

  /// 字母条容器上下内边距（换算时要从 localPosition 里减掉）。
  static const double _barPad = 6;

  List<String> _letters = const <String>[];
  Map<String, int> _firstIndex = <String, int>{};
  String? _activeLetter;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _rebuildIndex();
  }

  @override
  void didUpdateWidget(covariant _SongsWithIndex oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.songs, widget.songs)) _rebuildIndex();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _rebuildIndex() {
    final first = <String, int>{};
    for (var i = 0; i < widget.songs.length; i++) {
      first.putIfAbsent(_letterOf(widget.songs[i]), () => i);
    }
    final letters = first.keys.toList()
      ..sort((a, b) {
        if (a == '#') return 1;
        if (b == '#') return -1;
        return a.compareTo(b);
      });
    _firstIndex = first;
    _letters = letters;
  }

  /// 取首字母：A–Z 直接用；中文/符号归到「#」（不猜拼音，避免跳错位置）。
  static String _letterOf(Song song) {
    final title = song.title.trim();
    if (title.isEmpty) return '#';
    final c = title.codeUnitAt(0);
    if (c >= 97 && c <= 122) return String.fromCharCode(c - 32);
    if (c >= 65 && c <= 90) return String.fromCharCode(c);
    return '#';
  }

  /// 行高：SongRow 固定 62（封面 46 + 上下 8）。字放大时按倍数放宽，
  /// 上限 1.35，避免大字被裁；itemExtent 固定后滚动与定位都可预算。
  double get _rowExtent {
    final scale = MediaQuery.textScalerOf(context).scale(1).toDouble();
    return 62 * scale.clamp(1.0, 1.35);
  }

  void _jumpToLetter(String letter) {
    if (!_controller.hasClients) return;
    final index = _firstIndex[letter];
    if (index == null) return;
    final max = _controller.position.maxScrollExtent;
    final target = (index * _rowExtent).clamp(0.0, max);
    // jumpTo 而不是 animateTo：拖动索引条时要即时跟手，不能等动画。
    _controller.jumpTo(target);
  }

  void _handleBar(Offset local) {
    if (_letters.isEmpty) return;
    final raw = (local.dy - _barPad) / _letterExtent;
    final i = raw.floor().clamp(0, _letters.length - 1);
    final letter = _letters[i];
    if (letter == _activeLetter) return;
    HapticFeedback.selectionClick();
    setState(() => _activeLetter = letter);
    _jumpToLetter(letter);
  }

  void _setDragging(bool value) {
    if (_dragging == value) return;
    setState(() => _dragging = value);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final songs = widget.songs;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.page,
            6,
            AppSpacing.page,
            0,
          ),
          child: Row(
            children: [
              Text(
                t('{0} 首').replaceAll('{0}', '${songs.length}'),
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
              const Spacer(),
              FilledButton.tonalIcon(
                onPressed: () =>
                    ref.read(playerStateProvider.notifier).playQueue(songs),
                icon: Icon(AppIcons.play, size: 18),
                label: Text(t('播放全部')),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: Stack(
            children: [
              ListView.builder(
                controller: _controller,
                // 右边留出索引条宽度，避免压住行尾的「更多」按钮。
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.page,
                  2,
                  AppSpacing.page + 24,
                  24,
                ),
                itemExtent: _rowExtent,
                itemCount: songs.length,
                itemBuilder: (context, i) {
                  final song = songs[i];
                  return SongRow(
                    song: song,
                    onTap: () => ref
                        .read(playerStateProvider.notifier)
                        .playQueue(songs, startIndex: i),
                    onLongPress: () => showSongActions(context, ref, song),
                    // 桌面右键：光标处弹出同一套歌曲操作。
                    onSecondaryTapAt: (position) => showSongActionsAt(
                      context,
                      ref,
                      song,
                      position,
                      fromPlaylist: widget.playlistId != null,
                      playlistId: widget.playlistId,
                    ),
                    trailing: IconButton(
                      icon: Icon(
                        AppIcons.more,
                        size: 18,
                        color: scheme.onSurface.withValues(alpha: 0.45),
                      ),
                      onPressed: () => showSongActions(context, ref, song),
                    ),
                  );
                },
              ),
              // A-Z 索引条：按住上下滑动连续定位（不是只能点）。
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                child: Center(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragStart: (d) {
                      _setDragging(true);
                      _handleBar(d.localPosition);
                    },
                    onVerticalDragUpdate: (d) => _handleBar(d.localPosition),
                    onVerticalDragEnd: (_) => _setDragging(false),
                    onVerticalDragCancel: () => _setDragging(false),
                    onTapDown: (d) {
                      _setDragging(true);
                      _handleBar(d.localPosition);
                    },
                    onTapUp: (_) => _setDragging(false),
                    onTapCancel: () => _setDragging(false),
                    child: Container(
                      width: 26,
                      padding: const EdgeInsets.symmetric(vertical: _barPad),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final letter in _letters)
                            SizedBox(
                              height: _letterExtent,
                              child: Center(
                                child: Text(
                                  letter,
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    height: 1.0,
                                    fontWeight: letter == _activeLetter
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: letter == _activeLetter
                                        ? scheme.primary
                                        : scheme.onSurface.withValues(
                                            alpha: 0.45,
                                          ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // 拖动时的字母气泡（只看不点，所以 IgnorePointer）。
              if (_dragging && _activeLetter != null)
                IgnorePointer(
                  child: Center(
                    child: Container(
                      width: 74,
                      height: 74,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: scheme.surface.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(AppRadii.card),
                        boxShadow: [
                          BoxShadow(
                            color: scheme.shadow.withValues(alpha: 0.18),
                            blurRadius: 18,
                          ),
                        ],
                      ),
                      child: Text(
                        _activeLetter!,
                        style: TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w600,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
