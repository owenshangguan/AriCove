// 状态层：WebDAV 目录浏览（v0.12 批次）。
//
// 保存配置 → 进入浏览视图 → PROPFIND 列目录 → 下钻 → 点歌播放。
// 进入目录时顺手把同名 .lrc 预下载进歌词缓存（播放时歌词直接命中）。

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../数据层/取数仓库/webdav仓库.dart';
import '../../数据层/取数仓库/在线歌词补全.dart';
import '../../核心层/工具/应用日志.dart';
import '../../核心层/多语言/多语言服务.dart';

class WebdavBrowseState {
  const WebdavBrowseState({
    this.path = '/',
    this.entries = const <WebdavEntry>[],
    this.loading = false,
    this.error,
    this.client,
  });

  /// 当前目录（相对服务器根，以 / 开头；根 = '/'）。
  final String path;

  /// 当前目录条目（目录在前）。
  final List<WebdavEntry> entries;

  final bool loading;

  /// 加载失败的中文原因（界面直接展示）。
  final String? error;

  final WebdavClient? client;

  WebdavBrowseState copyWith({
    String? path,
    List<WebdavEntry>? entries,
    bool? loading,
    String? error,
    WebdavClient? client,
    bool clearError = false,
  }) =>
      WebdavBrowseState(
        path: path ?? this.path,
        entries: entries ?? this.entries,
        loading: loading ?? this.loading,
        error: clearError ? null : (error ?? this.error),
        client: client ?? this.client,
      );
}

class WebdavBrowseController extends Notifier<WebdavBrowseState> {
  @override
  WebdavBrowseState build() => const WebdavBrowseState();

  /// 打开（或刷新）某个目录。
  Future<void> open(String path) async {
    final config = await WebdavConfig.load();
    if (!config.isConfigured) {
      state = state.copyWith(loading: false, error: t('还没有配置 WebDAV 地址'));
      return;
    }
    final client = WebdavClient(config);
    state = state.copyWith(
      loading: true,
      path: path,
      client: client,
      clearError: true,
    );
    try {
      final entries = await client.list(path);
      state = state.copyWith(entries: entries, loading: false);
      // 后台预下载同目录 .lrc（不阻塞列表显示）。
      _prefetchLyrics(client, entries);
    } on WebdavException catch (e) {
      state = state.copyWith(loading: false, error: e.message);
    } catch (e) {
      AppLog.w('webdav', '列目录异常', detail: '$e');
      state = state.copyWith(loading: false, error: t('列目录失败：{0}').replaceAll('{0}', '${e}'));
    }
  }

  /// 回上一级。
  Future<void> up() async {
    final parts =
        state.path.split('/').where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty) {
      await open('/');
      return;
    }
    parts.removeLast();
    await open(parts.isEmpty ? '/' : '/${parts.join('/')}/');
  }

  /// 同目录同名 .lrc → 预下载进歌词缓存（键 = webdav:<音频路径>，与 Song.songId 一致）。
  Future<void> _prefetchLyrics(
      WebdavClient client, List<WebdavEntry> entries) async {
    final map = client.lrcMapOf(entries);
    if (map.isEmpty) return;
    for (final audio in entries.where((e) => !e.isDir)) {
      final lrc = map[audio.name];
      if (lrc == null) continue;
      final songId = 'webdav:${audio.path}';
      // 已有缓存就不重复下载。
      if (await OnlineLyricsService.hasCache(songId)) continue;
      final text = await client.fetchText(lrc.path);
      if (text != null && text.trim().isNotEmpty) {
        await OnlineLyricsService.writeExternalCache(songId, text);
        AppLog.i('webdav', '已预下载歌词 ${lrc.name}');
      }
    }
  }
}

final webdavBrowseProvider =
    NotifierProvider<WebdavBrowseController, WebdavBrowseState>(
        WebdavBrowseController.new);
