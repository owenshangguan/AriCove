// 本地存储：收藏、历史读写封装。
// 只被取数仓库层调用；页面层与状态层禁止直接访问。
// 本阶段只定接口，实现后续阶段补齐。

import '数据库助手.dart';

/// 收藏存储封装（占位）。
class FavoriteStore {
  FavoriteStore({DatabaseHelper? database}) : _db = database ?? DatabaseHelper.instance;

  // ignore: unused_field -- 第四阶段实现 CRUD 时使用。
  final DatabaseHelper _db;

  Future<List<Map<String, Object?>>> listAllFavorites() {
    // TODO(第四阶段)：实现。
    throw UnimplementedError('FavoriteStore.listAllFavorites 尚未实现');
  }

  Future<void> addFavorite(String songId, String sourceTag) {
    // TODO(第四阶段)：实现。
    throw UnimplementedError('FavoriteStore.addFavorite 尚未实现');
  }

  Future<void> removeFavorite(String songId) {
    // TODO(第四阶段)：实现。
    throw UnimplementedError('FavoriteStore.removeFavorite 尚未实现');
  }
}

/// 播放历史存储封装（占位）。
class HistoryStore {
  HistoryStore({DatabaseHelper? database}) : _db = database ?? DatabaseHelper.instance;

  // ignore: unused_field -- 第四阶段实现 CRUD 时使用。
  final DatabaseHelper _db;

  Future<List<Map<String, Object?>>> listRecent({int limit = 100}) {
    // TODO(第四阶段)：实现。
    throw UnimplementedError('HistoryStore.listRecent 尚未实现');
  }

  Future<void> recordPlay(String songId, String sourceTag) {
    // TODO(第四阶段)：实现。
    throw UnimplementedError('HistoryStore.recordPlay 尚未实现');
  }
}
