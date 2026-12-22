// 状态层：歌单 / 收藏 / 喜欢 / 最近播放（全 App 唯一真源）。
//
// 对照 功能逻辑说明书 §3：
//   · 自建歌单：新建/重命名/删除、加歌/移除/排序；一首歌可进多个歌单；
//   · 收藏与喜欢是两个独立状态，互不联动；
//   · "不再播放"标记：随机/自动连播时跳过（本阶段先记录状态，跳过逻辑接内核时启用）。
//
// 持久化：SettingsKeys.playlists（JSON）；先存本地 → 再更新状态。
// 本阶段歌单只存 songId 列表，歌曲元数据以曲库真源为准（避免双份数据不一致）。

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/工具/应用日志.dart';
import '../../数据层/数据模型/播放日常模型.dart'
    show Playlist, PlayEvent, SongMark;
import '../../数据层/数据模型/歌曲模型.dart';

/// 歌单与标记状态（PlaylistStateData）。
class PlaylistStateData {
  const PlaylistStateData({
    this.playlists = const [],
    this.favorites = const {},
    this.likes = const {},
    this.skipForever = const {},
    this.recentlyPlayedIds = const [],
    this.playEvents = const [],
  });

  /// 用户自建歌单（顺序即展示顺序）。
  final List<Playlist> playlists;

  /// 收藏（"我的收藏"清单成员）。
  final Set<String> favorites;

  /// 喜欢（独立于收藏的红心）。
  final Set<String> likes;

  /// 不再播放（随机/自动连播跳过）。
  final Set<String> skipForever;

  /// 最近播放（新的在前；最多 50 条）。
  final List<String> recentlyPlayedIds;

  /// 播放事件流水（新的在前，最多 2000 条）：收听统计按它聚合周/月。
  ///
  /// 为什么要流水而不是只留"最近播放 50 条"：统计需要**时间**才能算
  /// "本周/本月"，只存去重后的 id 列表永远算不出来——这也正是上一版
  /// 收听统计页只有一句"暂无完整统计"的原因。
  final List<PlayEvent> playEvents;

  PlaylistStateData copyWith({
    List<Playlist>? playlists,
    Set<String>? favorites,
    Set<String>? likes,
    Set<String>? skipForever,
    List<String>? recentlyPlayedIds,
    List<PlayEvent>? playEvents,
  }) {
    return PlaylistStateData(
      playlists: playlists ?? this.playlists,
      favorites: favorites ?? this.favorites,
      likes: likes ?? this.likes,
      skipForever: skipForever ?? this.skipForever,
      recentlyPlayedIds: recentlyPlayedIds ?? this.recentlyPlayedIds,
      playEvents: playEvents ?? this.playEvents,
    );
  }
}

/// 歌单控制器（PlaylistController）。
class PlaylistController extends Notifier<PlaylistStateData> {
  @override
  PlaylistStateData build() => const PlaylistStateData();

  // ── 歌单 CRUD ──

  Future<Playlist?> createPlaylist(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final playlist = Playlist(
      playlistId: 'pl_${DateTime.now().microsecondsSinceEpoch}',
      name: trimmed,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    state = state.copyWith(playlists: [...state.playlists, playlist]);
    await _persist();
    AppLog.i('playlist', '新建歌单', detail: trimmed);
    return playlist;
  }

  Future<void> renamePlaylist(String playlistId, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    state = state.copyWith(
      playlists: [
        for (final p in state.playlists)
          p.playlistId == playlistId
              ? p.copyWith(name: trimmed, updatedAt: DateTime.now())
              : p,
      ],
    );
    await _persist();
  }

  Future<void> deletePlaylist(String playlistId) async {
    state = state.copyWith(
      playlists:
          state.playlists.where((p) => p.playlistId != playlistId).toList(),
    );
    await _persist();
    AppLog.i('playlist', '删除歌单', detail: playlistId);
  }

  /// 加歌（重复添加自动去重，规格 3.1）。
  Future<void> addSongToPlaylist(String playlistId, String songId) async {
    state = state.copyWith(
      playlists: [
        for (final p in state.playlists)
          p.playlistId == playlistId && !p.songIds.contains(songId)
              ? p.copyWith(
                  songIds: [...p.songIds, songId],
                  updatedAt: DateTime.now(),
                )
              : p,
      ],
    );
    await _persist();
  }

  Future<void> removeSongFromPlaylist(String playlistId, String songId) async {
    state = state.copyWith(
      playlists: [
        for (final p in state.playlists)
          p.playlistId == playlistId
              ? p.copyWith(
                  songIds: p.songIds.where((id) => id != songId).toList(),
                  updatedAt: DateTime.now(),
                )
              : p,
      ],
    );
    await _persist();
  }

  // ── 收藏 / 喜欢 / 不再播放（互不联动） ──

  Future<void> toggleFavorite(String songId) async {
    final set = {...state.favorites};
    set.contains(songId) ? set.remove(songId) : set.add(songId);
    state = state.copyWith(favorites: set);
    await _persist();
  }

  Future<void> toggleLike(String songId) async {
    final set = {...state.likes};
    set.contains(songId) ? set.remove(songId) : set.add(songId);
    state = state.copyWith(likes: set);
    await _persist();
  }

  Future<void> toggleSkipForever(String songId) async {
    final set = {...state.skipForever};
    set.contains(songId) ? set.remove(songId) : set.add(songId);
    state = state.copyWith(skipForever: set);
    await _persist();
    AppLog.i('playlist', '切换不再播放', detail: '$songId → ${set.contains(songId)}');
  }

  /// 记录一次播放（最近播放列表，去重前置）。
  Future<void> markPlayed(String songId) async {
    final list = [songId, ...state.recentlyPlayedIds.where((id) => id != songId)];
    // 同一首歌 30 秒内重复上报（换曲回调抖动）只记一次，避免统计虚高。
    final now = DateTime.now();
    final recent = state.playEvents.isEmpty ? null : state.playEvents.first;
    final duplicated = recent != null &&
        recent.songId == songId &&
        now.difference(recent.at).inSeconds < 30;
    final events = duplicated
        ? state.playEvents
        : <PlayEvent>[
            PlayEvent(songId: songId, at: now),
            ...state.playEvents,
          ].take(2000).toList();
    state = state.copyWith(
      recentlyPlayedIds: list.take(50).toList(),
      playEvents: events,
    );
    await _persist();
  }

  /// 清空收听统计（设置页/统计页入口用；只删流水，不动收藏与歌单）。
  Future<void> clearPlayEvents() async {
    state = state.copyWith(playEvents: const []);
    await _persist();
    AppLog.i('playlist', '收听统计已清空');
  }

  /// 把歌单里的 songId 解析为歌曲对象（以曲库真源为准，缺失的忽略）。
  List<Song> resolveSongs(Playlist playlist, List<Song> library) {
    final byId = {for (final s in library) s.songId: s};
    return [
      for (final id in playlist.songIds)
        if (byId[id] != null) byId[id]!,
    ];
  }

  // ── 持久化 ──

  Future<void> _persist() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      await store.writeJson(SettingsKeys.playlists, {
        'playlists': [
          for (final p in state.playlists)
            {
              'id': p.playlistId,
              'name': p.name,
              'songIds': p.songIds,
            },
        ],
        'favorites': state.favorites.toList(),
        'likes': state.likes.toList(),
        'skipForever': state.skipForever.toList(),
        'recent': state.recentlyPlayedIds,
        'events': [
          for (final e in state.playEvents)
            {'id': e.songId, 'at': e.at.millisecondsSinceEpoch},
        ],
      });
    } catch (e) {
      AppLog.w('playlist', '歌单数据持久化失败', detail: '$e');
    }
  }

  /// 启动时恢复（main 装配时调用一次）。
  Future<void> restore() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      final raw = await store.readJson(SettingsKeys.playlists);
      if (raw is! Map) return;
      final playlists = <Playlist>[];
      if (raw['playlists'] is List) {
        for (final item in (raw['playlists'] as List)) {
          if (item is! Map) continue;
          final id = item['id'];
          final name = item['name'];
          if (id is! String || name is! String) continue;
          playlists.add(Playlist(
            playlistId: id,
            name: name,
            songIds: [
              if (item['songIds'] is List)
                for (final s in (item['songIds'] as List))
                  if (s is String) s,
            ],
          ));
        }
      }
      Set<String> strSet(Object? raw) => {
            if (raw is List)
              for (final s in raw)
                if (s is String) s,
          };
      state = PlaylistStateData(
        playlists: playlists,
        favorites: strSet(raw['favorites']),
        likes: strSet(raw['likes']),
        skipForever: strSet(raw['skipForever']),
        recentlyPlayedIds: [
          if (raw['recent'] is List)
            for (final s in (raw['recent'] as List))
              if (s is String) s,
        ],
        playEvents: [
          if (raw['events'] is List)
            for (final item in (raw['events'] as List))
              if (item is Map && item['id'] is String && item['at'] is num)
                PlayEvent(
                  songId: item['id'] as String,
                  at: DateTime.fromMillisecondsSinceEpoch(
                      (item['at'] as num).toInt()),
                ),
        ],
      );
      AppLog.i('playlist', '歌单数据已恢复',
          detail: '${playlists.length} 个歌单，${state.favorites.length} 收藏');
    } catch (e) {
      AppLog.w('playlist', '歌单数据恢复失败', detail: '$e');
    }
  }
}

/// 歌单状态 Provider（全 App 唯一）。
final playlistStateProvider =
    NotifierProvider<PlaylistController, PlaylistStateData>(
        PlaylistController.new);

/// 歌曲标记（供列表长按菜单读取单项状态；收藏/喜欢分开判断）。
SongMark markOf(PlaylistStateData data, String songId) => SongMark(
      songId: songId,
      favorited: data.favorites.contains(songId),
      liked: data.likes.contains(songId),
      skipForever: data.skipForever.contains(songId),
    );
