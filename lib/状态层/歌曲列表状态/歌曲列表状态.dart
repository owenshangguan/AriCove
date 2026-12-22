// 状态层：本地歌曲列表状态（全 App 唯一数据存放处）。
// 本地曲库、录音及其他归档区、扫描进度、筛选结果都在这里；
// 列表数据只从本真源读取，禁止页面自己复制一份缓存。
//
// 第二阶段（真实播放）已实装扫描：底层为 数据层/取数仓库/本地扫描服务.dart。
// 扫描设置（目录/排除/按格式等）持久化在 SettingsKeys.scanSettings。

import 'dart:async';
import 'dart:io' show File;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/工具/应用日志.dart';
import '../../数据层/取数仓库/音频文件操作.dart';
import '../../数据层/取数仓库/本地扫描服务.dart';
import '../../数据层/取数仓库/曲库缓存仓库.dart';
import '../../数据层/数据模型/播放日常模型.dart' show ScanSettings;
import '../../数据层/数据模型/歌曲模型.dart';
import '../../核心层/多语言/多语言服务.dart';
import '扫描进度状态.dart';

/// 列表加载四态（所有异步加载统一处理：正在加载/成功/出错/没有数据）。
enum ListLoadStatus { loading, success, error, empty }

/// 歌曲列表状态数据（SongListStateData）。
class SongListStateData {
  const SongListStateData({
    this.status = ListLoadStatus.empty,
    this.songs = const [],
    this.archivedSongs = const [],
    this.errorMessage,
    this.scanning = false,
    this.scanProgressText,
  });

  final ListLoadStatus status;

  /// 正式曲库。
  final List<Song> songs;

  /// "录音及其他"归档区（可浏览、可一次性播放；不进历史、不进曲库）。
  final List<Song> archivedSongs;

  final String? errorMessage;

  /// 是否正在扫描（四态"加载中"）。
  final bool scanning;

  /// 扫描进度/结果提示文案。
  final String? scanProgressText;

  bool get hasError => status == ListLoadStatus.error;

  SongListStateData copyWith({
    ListLoadStatus? status,
    List<Song>? songs,
    List<Song>? archivedSongs,
    String? errorMessage,
    bool clearError = false,
    bool? scanning,
    String? scanProgressText,
    bool clearProgress = false,
  }) {
    return SongListStateData(
      status: status ?? this.status,
      songs: songs ?? this.songs,
      archivedSongs: archivedSongs ?? this.archivedSongs,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      scanning: scanning ?? this.scanning,
      scanProgressText:
          clearProgress ? null : (scanProgressText ?? this.scanProgressText),
    );
  }
}

/// 歌曲列表控制器（SongListController；扫描与筛选的真实实现）。
class SongListController extends Notifier<SongListStateData> {
  final LocalScanService _scanner = LocalScanService.instance;

  @override
  SongListStateData build() => const SongListStateData();

  /// 读取持久化的扫描设置；没有则返回默认（默认目录 + 按格式扫描开）。
  Future<ScanSettings> loadScanSettings() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return const ScanSettings(scanByFormat: true, scanOnStartup: true);
    try {
      final raw = await store.readJson(SettingsKeys.scanSettings);
      if (raw is! Map) return const ScanSettings(scanByFormat: true, scanOnStartup: true);
      return ScanSettings(
        includeDirectories: [
          if (raw['include'] is List)
            for (final d in (raw['include'] as List))
              if (d is String) d,
        ],
        excludeDirectories: [
          if (raw['exclude'] is List)
            for (final d in (raw['exclude'] as List))
              if (d is String) d,
        ],
        scanByFormat: raw['scanByFormat'] as bool? ?? true,
        skipUnsupportedFormats: raw['skipUnsupported'] as bool? ?? false,
        scanOnStartup: raw['scanOnStartup'] as bool? ?? true,
        recordingMaxDurationSeconds:
            raw['recordingMaxSeconds'] as int? ?? 30,
      );
    } catch (e) {
      AppLog.w('scan', '扫描设置读取失败，使用默认', detail: '$e');
      return const ScanSettings(scanByFormat: true, scanOnStartup: true);
    }
  }

  /// 当前生效的扫描设置（页面展示用；异步读取后写回内存）。
  ScanSettings scanSettings = const ScanSettings(scanByFormat: true, scanOnStartup: true);

  Future<void> reloadScanSettings() async {
    scanSettings = await loadScanSettings();
  }

  /// 保存扫描设置（先存本地 → 再更新状态 → 页面随刷）。
  Future<void> saveScanSettings(ScanSettings settings) async {
    scanSettings = settings;
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
        await store.writeJson(SettingsKeys.scanSettings, {
          'include': settings.includeDirectories,
          'exclude': settings.excludeDirectories,
          'scanByFormat': settings.scanByFormat,
          'skipUnsupported': settings.skipUnsupportedFormats,
          'scanOnStartup': settings.scanOnStartup,
          'recordingMaxSeconds': settings.recordingMaxDurationSeconds,
        });
      AppLog.i('scan', '扫描设置已保存');
    } catch (e) {
      AppLog.w('scan', '扫描设置保存失败', detail: '$e');
    }
  }

  /// 扫描本地歌曲（权限 → 扫描 → 更新四态）。
  Future<void> scanAndRefresh() async {
    if (state.scanning) return;
    final granted = await _scanner.ensurePermission();
    if (!granted) {
      state = state.copyWith(
        status: ListLoadStatus.error,
        errorMessage: t('未获得音频读取权限：请在系统设置 → 应用权限中允许"音乐和音频"'),
        clearProgress: true,
      );
      return;
    }
    state = state.copyWith(
      scanning: true,
      status: ListLoadStatus.loading,
      clearError: true,
    );
    // v1.0.2：进度只走轻量扫描状态（见 扫描进度状态.dart）。
    // 这里不再"每发现一个文件就 copyWith 一次曲库状态"——几千个文件会把
    // 整棵曲库树重建几千次，正是用户反馈的"点了过一会儿才有反应"。
    final progress = ref.read(scanStatusProvider.notifier);
    progress.begin();
    try {
      final settings = await loadScanSettings();
      scanSettings = settings;
      await loadHiddenIds();
      final result = await _scanner.scan(
        settings: settings,
        onProgress: (p) => progress.reportCount(p.scannedCount),
      );
      // 用户主动"从列表移除"的歌不再回收（文件还在，媒体库当然还会索引到它）。
      final library = [
        for (final s in result.librarySongs)
          if (!_hiddenIds.contains(s.song.songId)) s.song,
      ];
      final archived = [
        for (final s in result.archivedSongs)
          if (!_hiddenIds.contains(s.song.songId)) s.song,
      ];
      final total = library.length + archived.length;
      // v0.14.0：结果带诊断信息（媒体库/遍历条数 + 异常说明），
      // 真机上"扫不到"时用户能一眼看出断在哪条通道，便于远程排查。
      final diag = <String>[
        t('媒体库 {0} 条').replaceAll('{0}', '${result.mediaStoreCount}'),
        t('目录遍历新增 {0} 个').replaceAll('{0}', '${result.traversalCount}'),
        ...result.notes,
      ];
      state = state.copyWith(
        status:
            library.isEmpty ? ListLoadStatus.empty : ListLoadStatus.success,
        songs: library,
        archivedSongs: archived,
        scanning: false,
        clearError: true,
        // 三种结果分开说清楚，避免"扫了但什么都没提示"的错觉。
        scanProgressText: total == 0
            ? t('没有找到音频文件（{0}）。请确认手机里有音频文件，且"音乐和音频"权限已开启').replaceAll('{0}', '${diag.join('；')}')
            : library.isEmpty
                ? t('曲库为空：{0} 个文件归入"录音及其他"（可在归档区查看）').replaceAll('{0}', '${archived.length}')
                : t('扫描完成：曲库 {0} 首{1}（媒体库 {2} · 遍历新增 {3}').replaceAll('{0}', '${library.length}').replaceAll('{1}', '${archived.isEmpty ? '' : t(' · 归档 {0} 个').replaceAll('{0}', '${archived.length}')}').replaceAll('{2}', '${result.mediaStoreCount}').replaceAll('{3}', '${result.traversalCount}）'),
      );
      progress.end(
        note: t('扫描完成：曲库 {0} 首 · 耗时 {1} 毫秒')
            .replaceAll('{0}', '${library.length}')
            .replaceAll('{1}', '${result.elapsed.inMilliseconds}'),
      );
      _persistLibraryCache();
      AppLog.i('scan', '扫描状态已更新', detail: 'library=${library.length}');
    } catch (e, s) {
      progress.end();
      AppLog.e('scan', '扫描失败', detail: '$e\n$s');
      state = state.copyWith(
        status: ListLoadStatus.error,
        scanning: false,
        errorMessage: t('扫描失败：{0}').replaceAll('{0}', '${e}'),
        clearProgress: true,
      );
    }
  }

  /// 启动时自动扫描（v1.0.2：默认开启，用户可在"扫描设置"里关掉）。
  ///
  /// 三条闸门，缺一不扫：
  ///   1. 设置里「启动时扫描」开着；
  ///   2. 当前没有别的扫描在跑（手动扫描优先）；
  ///   3. 曲库缓存不存在，或盘上确实有变化（LibraryCacheStore.changedSinceCache）。
  ///
  /// 第 3 条就是"缓存命中不重扫"：缓存还在、目录没动 → 直接用上次曲库，
  /// 不遍历文件、不读标签；首启只有"第一次"或"真变了"才走全量扫描。
  Future<void> autoScanOnStartup() async {
    if (state.scanning) return;
    final settings = await loadScanSettings();
    scanSettings = settings;
    if (!settings.scanOnStartup) {
      AppLog.i('scan', '启动扫描已关闭，跳过');
      return;
    }
    final roots = settings.includeDirectories.isNotEmpty
        ? settings.includeDirectories
        : LocalScanService.defaultDirectories();
    final changed = await LibraryCacheStore.instance.changedSinceCache(roots);
    if (!changed) {
      AppLog.i('scan', '启动扫描跳过：曲库缓存仍有效，直接复用上次结果',
          detail: 'roots=${roots.length}');
      return;
    }
    AppLog.i('scan', '启动扫描开始：缓存缺失或盘上有变化',
        detail: 'roots=${roots.join('、')}');
    await scanAndRefresh();
  }

  /// 冷启动恢复上次扫描的曲库缓存（不联网、不扫描）。
  ///
  /// 目的：退出重进后无需等扫描，播放状态层就能按播放记忆恢复队列与进度，
  /// 点播放/上一首/下一首立即生效。文件已不存在的本地条目会被剔除。
  Future<void> restoreCachedLibrary() async {
    if (state.songs.isNotEmpty || state.archivedSongs.isNotEmpty) return;
    final (songs, archived) = await LibraryCacheStore.instance.load();
    if (songs.isEmpty && archived.isEmpty) return;
    final alive = <Song>[for (final s in songs) if (_cacheEntryAlive(s)) s];
    final aliveArchived = <Song>[
      for (final s in archived)
        if (_cacheEntryAlive(s)) s,
    ];
    if (alive.isEmpty && aliveArchived.isEmpty) return;
    state = state.copyWith(
      status: alive.isEmpty ? ListLoadStatus.empty : ListLoadStatus.success,
      songs: alive,
      archivedSongs: aliveArchived,
      scanProgressText: t('已恢复上次曲库（{0} 首），可直接播放').replaceAll('{0}', '${alive.length}'),
    );
    AppLog.i('library', '曲库缓存已恢复',
        detail: 'library=${alive.length} archived=${aliveArchived.length}');
  }

  /// 本地文件已不存在的缓存条目剔除（content:// 等无本地路径的保留）。
  bool _cacheEntryAlive(Song song) {
    final path = song.localFilePath;
    if (path == null || path.isEmpty) return true;
    if (!path.startsWith('/')) return true;
    try {
      return File(path).existsSync();
    } catch (_) {
      return true;
    }
  }

  /// 曲库变化后落缓存（失败只记日志，不影响界面）。
  void _persistLibraryCache() {
    unawaited(LibraryCacheStore.instance.save(
      songs: state.songs,
      archived: state.archivedSongs,
    ));
  }

  /// 刷新"本地文件是否还在"（v0.16.5）。
  ///
  /// 用户反馈：有些歌本地已经删了，曲库还在，播到就放不了。
  /// 这里只做存在性校验（不重新扫媒体库），把已消失的从「全部歌曲」移除，
  /// 并记进 [missingSongsProvider]——自建歌单据此把对应行置灰提示
  /// "已找不到本地文件"（歌单成员本身不删，等文件回来还能复原）。
  ///
  /// 返回被移除的条数。
  Future<int> refreshPresence() async {
    final missing = <String>{};
    bool alive(Song s) {
      final path = s.localFilePath;
      if (path == null || !path.startsWith('/')) return true;
      try {
        return File(path).existsSync();
      } catch (_) {
        return true;
      }
    }

    final songs = <Song>[];
    for (final s in state.songs) {
      if (alive(s)) {
        songs.add(s);
      } else {
        missing.add(s.songId);
      }
    }
    final archived = <Song>[];
    for (final s in state.archivedSongs) {
      if (alive(s)) {
        archived.add(s);
      } else {
        missing.add(s.songId);
      }
    }
    final removed = missing.length;
    ref.read(missingSongsProvider.notifier).state = missing;
    if (removed == 0) return 0;
    state = state.copyWith(
      songs: songs,
      archivedSongs: archived,
      status: songs.isEmpty ? ListLoadStatus.empty : ListLoadStatus.success,
      scanProgressText: t('已移除 {0} 首本地已不存在的歌曲').replaceAll('{0}', '$removed'),
    );
    _persistLibraryCache();
    AppLog.i('library', '刷新本地文件存在性', detail: '移除 $removed 首');
    return removed;
  }

  /// 取消当前扫描。
  void cancelScan() {
    _scanner.requestCancel();
    AppLog.i('scan', '用户请求取消扫描');
  }

  /// 手动把归档区单曲提升为音乐（进正式曲库；下次全量扫描时也不再按录音归档——
  /// 由提升名单保证，见 [_promotedIds]）。
  void promoteToLibrary(Song song) {
    _promotedIds.add(song.songId);
    final archived = [...state.archivedSongs]..removeWhere((s) => s.songId == song.songId);
    final library = [song, ...state.songs];
    state = state.copyWith(
      songs: library,
      archivedSongs: archived,
      status: ListLoadStatus.success,
    );
    _persistLibraryCache();
    AppLog.i('scan', '手动提升为音乐', detail: song.songId);
  }

  /// 手动把曲库单曲移入"录音及其他"归档区（不删原文件）。
  void moveToArchive(Song song) {
    final library = [...state.songs]..removeWhere((s) => s.songId == song.songId);
    final archived = [song, ...state.archivedSongs];
    state = state.copyWith(
      songs: library,
      archivedSongs: archived,
      status: library.isEmpty ? ListLoadStatus.empty : ListLoadStatus.success,
    );
    _persistLibraryCache();
    AppLog.i('scan', '手动移入归档区', detail: song.songId);
  }

  /// 手动提升过的歌曲 ID（内存级；全量扫描重判时用于保持用户裁决）。
  final Set<String> _promotedIds = <String>{};

  // ── 移出列表 / 删除本地文件（v0.9.8） ──

  /// 用户主动移出列表的歌曲 ID（持久化；重新扫描时跳过）。
  final Set<String> _hiddenIds = <String>{};
  bool _hiddenLoaded = false;

  /// 读取"已移出列表"名单（幂等；扫描前会 await 一次）。
  Future<void> loadHiddenIds() async {
    if (_hiddenLoaded) return;
    _hiddenLoaded = true;
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      final raw = await store.readJson(SettingsKeys.hiddenSongs);
      if (raw is List) {
        for (final id in raw) {
          if (id is String && id.isNotEmpty) _hiddenIds.add(id);
        }
      }
    } catch (e) {
      AppLog.w('library', '已移出列表名单读取失败', detail: '$e');
    }
  }

  Future<void> _persistHidden() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      await store.writeJson(
          SettingsKeys.hiddenSongs, _hiddenIds.toList());
    } catch (e) {
      AppLog.w('library', '已移出列表名单保存失败', detail: '$e');
    }
  }

  /// 从曲库移除一首歌。
  ///
  /// [deleteFile] = true 时先真删本地文件（走 MediaStore，失败就不动列表，
  /// 避免"列表里没了、文件还在"的假成功）；false 时只移出列表并记住这个决定，
  /// 下次扫描不会再收回来。
  ///
  /// 返回：(是否已移出列表, 删除结果；只移出列表时为 null)
  Future<(bool, AudioDeleteOutcome?)> removeSong(
    Song song, {
    required bool deleteFile,
  }) async {
    AudioDeleteOutcome? outcome;
    if (deleteFile) {
      outcome = await AudioFileOps.deleteSongFile(song);
      if (outcome != AudioDeleteOutcome.deleted) {
        AppLog.w('library', '删除本地文件未成功，列表保持不变',
            detail: '${song.title} → ${outcome.name}');
        return (false, outcome);
      }
    }
    await loadHiddenIds();
    _hiddenIds.add(song.songId);
    final library = [...state.songs]..removeWhere((s) => s.songId == song.songId);
    final archived = [...state.archivedSongs]
      ..removeWhere((s) => s.songId == song.songId);
    state = state.copyWith(
      songs: library,
      archivedSongs: archived,
      status: library.isEmpty ? ListLoadStatus.empty : ListLoadStatus.success,
    );
    await _persistHidden();
    _persistLibraryCache();
    AppLog.i(
      'library',
      deleteFile ? '已删除本地文件' : '已从列表移除（文件保留）',
      detail: song.title,
    );
    return (true, outcome);
  }

  /// 重复曲目判定键：标题 + 歌手 + 时长（同曲不同文件夹/不同副本）。
  ///
  /// 不用路径：用户反馈"每首歌出现两次"，多半是同一首歌在两个文件夹里，
  /// 或媒体库与目录遍历各收了一份。标题/歌手/时长相同即视为同一首。
  String _dedupeKey(Song s) {
    final title = s.title.trim().toLowerCase();
    final artist = (s.artist ?? '').trim().toLowerCase();
    final seconds = s.duration?.inSeconds ?? -1;
    return '$title|$artist|$seconds';
  }

  /// 当前曲库里有多少"重复副本"（不修改数据，UI 用来决定是否显示去重入口）。
  int duplicateCount() {
    final seen = <String>{};
    var dup = 0;
    for (final s in state.songs) {
      if (!seen.add(_dedupeKey(s))) dup++;
    }
    return dup;
  }

  /// 一键去重：每组重复只保留第一条，其余移出列表（**不删除本地文件**）。
  ///
  /// 返回移除的条数；被移除的 songId 记入"已移出列表"名单，
  /// 下次扫描不会又收回来（用户仍可在文件管理器里保留两份文件）。
  Future<int> dedupeLibrary() async {
    await loadHiddenIds();
    final seen = <String>{};
    final kept = <Song>[];
    final removed = <String>[];
    for (final s in state.songs) {
      if (!seen.add(_dedupeKey(s))) {
        removed.add(s.songId);
        continue;
      }
      kept.add(s);
    }
    if (removed.isEmpty) return 0;
    _hiddenIds.addAll(removed);
    state = state.copyWith(
      songs: kept,
      status: kept.isEmpty ? ListLoadStatus.empty : ListLoadStatus.success,
    );
    await _persistHidden();
    _persistLibraryCache();
    AppLog.i('library', '一键去重完成', detail: '移除 ${removed.length} 条重复列表项');
    return removed.length;
  }

  /// 把某首歌重新收回列表（撤销"仅从列表移除"；设置页/回收站式入口用）。
  Future<void> restoreHidden(Song song) async {
    await loadHiddenIds();
    if (!_hiddenIds.remove(song.songId)) return;
    await _persistHidden();
    state = state.copyWith(
      songs: [song, ...state.songs],
      status: ListLoadStatus.success,
    );
    _persistLibraryCache();
  }

  /// 查询某首是否被手动提升过（扫描服务下次重判时可跳过录音归档）。
  bool isManuallyPromoted(String songId) => _promotedIds.contains(songId);

  /// 替换曲库中的单曲（标签编辑写回后刷新列表；规格 2.4）。
  void updateSong(Song updated) {
    final idx = state.songs.indexWhere((s) => s.songId == updated.songId);
    if (idx < 0) return;
    final songs = [...state.songs];
    songs[idx] = updated;
    state = state.copyWith(songs: songs);
    _persistLibraryCache();
    AppLog.i('library', '已更新歌曲元数据', detail: updated.title);
  }

  /// 按关键词筛选（标题/歌手/专辑不区分大小写；空关键词返回全列表）。
  List<Song> filter(String keyword) {
    final kw = keyword.trim().toLowerCase();
    if (kw.isEmpty) return state.songs;
    return state.songs
        .where((s) =>
            s.title.toLowerCase().contains(kw) ||
            (s.artist?.toLowerCase().contains(kw) ?? false) ||
            (s.album?.toLowerCase().contains(kw) ?? false))
        .toList();
  }

  /// 分组浏览（冷门屏用）：folder=true 按文件夹，否则按歌手（未知归"未知歌手"）。
  Map<String, List<Song>> groupBy({bool byFolder = true}) {
    final groups = <String, List<Song>>{};
    for (final song in state.songs) {
      final key = byFolder
          // 文件夹分组要用真实路径；content:// 地址没有目录概念。
          ? _parentFolder(song.localFilePath ?? song.playableUri.uri)
          : (song.artist ?? t('未知歌手'));
      groups.putIfAbsent(key, () => []).add(song);
    }
    return groups;
  }

  String _parentFolder(String path) {
    final i = path.lastIndexOf('/');
    return i > 0 ? path.substring(0, i) : path;
  }
}

/// 歌曲列表 Provider（全 App 唯一真源）。
final songListProvider =
    NotifierProvider<SongListController, SongListStateData>(
        SongListController.new);

/// 本地文件已不存在的 songId 集合（自建歌单据此把行置灰并提示）。
final missingSongsProvider = StateProvider<Set<String>>((ref) => <String>{});
