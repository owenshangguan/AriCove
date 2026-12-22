// 数据层/取数仓库：曲库缓存（v0.16.1）。
//
// 为什么需要：曲库此前只存在内存里，冷启动后必须重新扫描才有歌，
// 于是"退出重进点播放"会因为曲库为空而无法恢复上次播放。
// 这里把扫描结果（曲库 + 归档区）落成一个 JSON 文件（应用支持目录），
// 启动先读缓存 → 播放状态层可直接恢复队列与进度 → 点播放/上一首/下一首
// 立即生效；随后用户手动扫描时再用新结果覆盖。
//
// 失败策略：读失败视为无缓存；写失败只记日志，绝不影响扫描与播放。

import 'dart:convert';
import 'dart:io';

import '../../核心层/工具/应用日志.dart';
import '../数据模型/歌曲模型.dart';

class LibraryCacheStore {
  LibraryCacheStore._();

  static final LibraryCacheStore instance = LibraryCacheStore._();

  String? _filePath;

  /// 注入缓存文件路径（启动时由主入口调用；测试可不注入，自动降级为空操作）。
  void attach(String path) => _filePath = path;

  bool get isAttached => _filePath != null;

  /// 保存曲库缓存（原子写入：先写 .tmp 再改名）。
  Future<void> save({
    required List<Song> songs,
    required List<Song> archived,
  }) async {
    final path = _filePath;
    if (path == null) return;
    try {
      final file = File(path);
      await file.parent.create(recursive: true);
      final tmp = File('$path.tmp');
      await tmp.writeAsString(jsonEncode(<String, Object?>{
        'version': 1,
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'songs': [for (final s in songs) s.toJson()],
        'archived': [for (final s in archived) s.toJson()],
      }));
      await tmp.rename(path);
    } catch (e) {
      AppLog.w('library', '曲库缓存写入失败（不影响使用）', detail: '$e');
    }
  }

  /// 缓存写入时间（毫秒时间戳）；无缓存/读失败返回 null。
  Future<int?> savedAtMillis() async {
    final path = _filePath;
    if (path == null) return null;
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map) return null;
      final v = raw['savedAt'];
      return v is int ? v : null;
    } catch (_) {
      return null;
    }
  }

  /// 曲库是否可能已经变了（v1.0.2 的便宜问法：只看目录 mtime，不遍历文件）。
  ///
  /// 返回 true  = 要重扫：无缓存 / 上次曲库是空的 / 根目录或一层子目录比缓存新。
  /// 返回 false = 可以跳过全量扫描，首启直接用缓存。
  ///
  /// 已知局限（如实记下）：只往下看一层目录。文件被丢在二层以下的深目录里，
  /// 根目录与一层子目录的 mtime 都不会变，那种情况要用户手动点「扫描本地音乐」。
  Future<bool> changedSinceCache(List<String> roots) async {
    final saved = await savedAtMillis();
    if (saved == null) return true;
    final (songs, archived) = await load();
    if (songs.isEmpty && archived.isEmpty) return true;
    for (final root in roots) {
      final dir = Directory(root);
      bool exists;
      try {
        exists = await dir.exists();
      } catch (_) {
        exists = false;
      }
      if (!exists) continue;
      try {
        final st = await dir.stat();
        if (st.modified.millisecondsSinceEpoch > saved) return true;
      } catch (_) {
        // 读不到 mtime 就当没变化：宁可少扫一次，也别每次启动全盘扫。
      }
      try {
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is! Directory) continue;
          try {
            final st = await entity.stat();
            if (st.modified.millisecondsSinceEpoch > saved) return true;
          } catch (_) {
            continue;
          }
        }
      } catch (_) {
        continue;
      }
    }
    return false;
  }

  /// 读取曲库缓存；无缓存/损坏返回两个空表。
  Future<(List<Song>, List<Song>)> load() async {
    final path = _filePath;
    if (path == null) return (const <Song>[], const <Song>[]);
    try {
      final file = File(path);
      if (!await file.exists()) return (const <Song>[], const <Song>[]);
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map) return (const <Song>[], const <Song>[]);
      final songs = <Song>[];
      final archived = <Song>[];
      void addAll(List<Song> target, Object? list) {
        if (list is! List) return;
        for (final item in list) {
          final song = Song.fromJson(item);
          if (song != null) target.add(song);
        }
      }
      addAll(songs, raw['songs']);
      addAll(archived, raw['archived']);
      return (songs, archived);
    } catch (e) {
      AppLog.w('library', '曲库缓存读取失败（视为无缓存）', detail: '$e');
      return (const <Song>[], const <Song>[]);
    }
  }
}
