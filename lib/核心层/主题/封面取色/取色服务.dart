// 核心层/主题/封面取色：LRU 缓存 + 取色服务（并发/防抖/丢弃过期结果）。
//
// 设计约束（任务书）：
//   · 缓存键 = 歌曲 id + 封面指纹（文件大小 + 修改时间），上限 100–200；
//   · 快速切歌时用 token 丢弃过期结果（旧歌的解码结果绝不允许覆盖新歌）；
//   · 切歌后延迟 80–150ms 再启动取色，把 CPU 让给切歌动画本身。

import 'dart:collection';
import 'dart:io';

import '../../工具/应用日志.dart';
import '取色核心.dart';

/// 封面配色 LRU 缓存（容量 150）。
class CoverPaletteLruCache {
  CoverPaletteLruCache(this.capacity);

  final int capacity;
  final LinkedHashMap<String, CoverPaletteResult> _map =
      LinkedHashMap<String, CoverPaletteResult>();

  int _hits = 0;
  int _misses = 0;

  int get length => _map.length;
  int get hits => _hits;
  int get misses => _misses;

  CoverPaletteResult? get(String key) {
    final value = _map.remove(key);
    if (value == null) {
      _misses++;
      return null;
    }
    // 重新插入 = 移到最近使用端。
    _map[key] = value;
    _hits++;
    return value;
  }

  void put(String key, CoverPaletteResult value) {
    _map.remove(key);
    _map[key] = value;
    while (_map.length > capacity) {
      _map.remove(_map.keys.first);
    }
  }

  void clear() {
    _map.clear();
    _hits = 0;
    _misses = 0;
  }
}

/// 取色服务（全局单例）：负责缓存、防抖、过期结果丢弃。
class CoverPaletteService {
  CoverPaletteService._();

  static final CoverPaletteService instance = CoverPaletteService._();

  static const int cacheCapacity = 150;
  static const Duration defaultDelay = Duration(milliseconds: 110);

  final CoverPaletteLruCache _cache = CoverPaletteLruCache(cacheCapacity);

  /// 每次请求自增；返回前检查是否仍是最新请求。
  int _generation = 0;

  int get cacheSize => _cache.length;
  int get cacheHits => _cache.hits;
  int get cacheMisses => _cache.misses;

  void clearCache() => _cache.clear();

  /// 取一首歌的配色。
  ///
  /// [coverPath] 为空 = 没有封面，直接返回中性兜底（不进缓存）。
  /// 返回 null 表示本次结果已过期（调用方应该忽略）。
  Future<CoverPaletteResult?> paletteFor({
    required String songId,
    String? coverPath,
    Duration delay = defaultDelay,
    int targetWidth = CoverPaletteExtractor.defaultTargetWidth,
  }) async {
    final token = ++_generation;
    final sw = Stopwatch()..start();

    // 让出 80–150ms：切歌后的头几帧是动画，取色不该抢 CPU。
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (!_isLive(token)) return null;

    if (coverPath == null || coverPath.isEmpty) {
      AppLog.i('palette', '没有封面，使用中性兜底 songId=$songId');
      return CoverPaletteResult(
        palette: CoverPalette.neutral(),
        metrics: const CoverPaletteMetrics(
          sourceBytes: 0,
          decodeMs: 0,
          quantizeMs: 0,
          totalMs: 0,
          decodedWidth: 0,
          decodedHeight: 0,
          pixels: 0,
          decodedBytes: 0,
          uniqueColors: 0,
          averageChroma: 0,
          gray: true,
          fallback: true,
          seedArgb: 0xFFF7F5F2,
        ),
      );
    }

    String key;
    try {
      final stat = await File(coverPath).stat();
      if (!_isLive(token)) return null;
      key = '$songId|${stat.size}|${stat.modified.millisecondsSinceEpoch}';
    } catch (_) {
      key = '$songId|missing';
    }

    final cached = _cache.get(key);
    if (cached != null) {
      AppLog.i('palette', '缓存命中 songId=$songId key=$key');
      return cached;
    }

    final result = await CoverPaletteExtractor.extract(
      coverPath,
      targetWidth: targetWidth,
    );
    if (!_isLive(token)) {
      AppLog.i('palette', '过期结果已丢弃 songId=$songId');
      return null;
    }

    _cache.put(key, result);
    AppLog.i(
      'palette',
      '取色完成 songId=$songId 总耗时=${sw.elapsedMilliseconds}ms ${result.metrics}',
    );
    return result;
  }

  bool _isLive(int token) => token == _generation;
}
