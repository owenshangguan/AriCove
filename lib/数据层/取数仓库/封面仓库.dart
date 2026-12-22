// 数据层/取数仓库：封面仓库（CoverStore）。
//
// 背景（用户反馈第 9 条）：从第一版到现在，所有歌的封面都没加载出来，
// 所以"封面动态取色"也一直看不到效果。原因很直接：`Song.coverUri` 从来没人写过，
// 扫描只读 MediaStore 的标题/歌手/专辑，**没有读音频内嵌封面**。
//
// 本文件负责：
//   1. 按需向内嵌封面通道（aricove/cover）要封面文件路径；
//   2. 内存 + 本地索引（SettingsKeys.coverIndex）双层缓存，避免每次滚动都解码；
//   3. 提取限并发（默认 3 路），不抢占播放与滚动的帧预算；
//   4. 失败/无封面一律返回 null，由界面画音符占位——不抛异常、不假装有图。
//
// 非 Android 平台没有该通道：直接返回 null（桌面端后续可接 ffmpeg 侧实现）。

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/工具/应用日志.dart';
import '../数据模型/歌曲模型.dart';

class CoverStore {
  CoverStore._();

  static final CoverStore instance = CoverStore._();

  static const MethodChannel _channel = MethodChannel('aricove/cover');

  /// 内存缓存：songId → 封面文件路径（null 表示"确认没有封面"）。
  final Map<String, String?> _memory = <String, String?>{};

  /// 本地索引（songId → 路径），启动时读一次，之后写入合并。
  Map<String, String> _index = <String, String>{};
  bool _indexLoaded = false;

  /// 并发闸门：同时最多 3 个原生提取。
  int _running = 0;
  final List<Completer<void>> _waiting = <Completer<void>>[];
  static const int _maxConcurrent = 3;

  Future<void> _ensureIndex() async {
    if (_indexLoaded) return;
    _indexLoaded = true;
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      final raw = await store.readJson(SettingsKeys.coverIndex);
      if (raw is Map) {
        _index = <String, String>{
          for (final entry in raw.entries)
            if (entry.value is String)
              entry.key.toString(): entry.value as String,
        };
      }
    } catch (e) {
      AppLog.w('cover', '封面索引读取失败', detail: '$e');
    }
  }

  /// 只查"本地是否已经有封面文件"，**不触发提取**。
  ///
  /// 用途（v0.11.0）：补齐时先问一句，有就跳过——用户要求"检测到下载过的
  /// 并且已经有本地可用的文件了 就不要再继续下载"。
  Future<String?> cachedPathFor(Song song) async {
    final known = song.coverUri;
    if (known != null && known.isNotEmpty && File(known).existsSync()) {
      return known;
    }
    if (_memory.containsKey(song.songId)) {
      final cached = _memory[song.songId];
      return (cached != null && File(cached).existsSync()) ? cached : null;
    }
    await _ensureIndex();
    final fromIndex = _index[song.songId];
    if (fromIndex != null && File(fromIndex).existsSync()) return fromIndex;
    return null;
  }

  /// 取某首歌的封面路径；没有内嵌封面返回 null。
  ///
  /// 参数 [song]：目标歌曲（优先用已解析的 coverUri，其次 localFilePath / 播放地址）。
  Future<String?> coverFor(Song song) async {
    final known = song.coverUri;
    if (known != null && known.isNotEmpty && File(known).existsSync()) {
      return known;
    }
    if (_memory.containsKey(song.songId)) return _memory[song.songId];

    await _ensureIndex();
    final cached = _index[song.songId];
    if (cached != null && File(cached).existsSync()) {
      _memory[song.songId] = cached;
      return cached;
    }

    if (!Platform.isAndroid) {
      _memory[song.songId] = null;
      return null;
    }

    // 用 content:// 播放地址优先（分区存储下最稳），其次真实文件路径。
    final uri = song.playableUri.uri;
    final candidate = uri.startsWith('content://')
        ? uri
        : (song.localFilePath ?? uri);
    if (candidate.isEmpty) {
      _memory[song.songId] = null;
      return null;
    }

    await _acquire();
    try {
      final path = await _channel.invokeMethod<String>('extract', {
        'uri': candidate,
        'key': song.songId,
      });
      _memory[song.songId] = path;
      if (path != null) {
        _index[song.songId] = path;
        unawaited(_persistIndex());
      }
      return path;
    } on MissingPluginException {
      // 通道没注册（旧安装包/非 Android）：记住"没有"，不反复尝试。
      _memory[song.songId] = null;
      return null;
    } catch (e) {
      AppLog.w('cover', '封面提取失败', detail: '${song.title}: $e');
      _memory[song.songId] = null;
      return null;
    } finally {
      _release();
    }
  }

  Future<void> _persistIndex() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      await store.writeJson(SettingsKeys.coverIndex, _index);
    } catch (e) {
      AppLog.w('cover', '封面索引保存失败', detail: '$e');
    }
  }

  Future<void> _acquire() async {
    if (_running < _maxConcurrent) {
      _running++;
      return;
    }
    final waiter = Completer<void>();
    _waiting.add(waiter);
    await waiter.future;
    _running++;
  }

  void _release() {
    _running--;
    if (_waiting.isNotEmpty) {
      _waiting.removeAt(0).complete();
    }
  }

  /// 清空内存缓存（曲库重扫后调用；索引仍保留，命中的会直接复用文件）。
  void clearMemory() => _memory.clear();
}
