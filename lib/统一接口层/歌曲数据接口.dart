// 统一接口层：歌曲数据接口（只读为主）。
// 规格文档第八节第3条。外部经此接口读歌曲数据，
// 内部转发到 状态层/歌曲列表状态 + 取数仓库层；禁止外部直接访问数据库/文件系统。

import '../数据层/数据模型/歌曲模型.dart';
import '../数据层/取数仓库/音源抽象接口.dart' show TrackInfo;

/// 歌曲数据接口（SongDataApi）。
abstract class SongDataApi {
  /// 本地歌曲列表（全量快照；大库建议配合 filter 分页取用）。
  Future<List<Song>> listLocalSongs();

  /// 按条件筛选（参数：关键词/分类；实现在第二阶段定筛选字段约定）。
  Future<List<Song>> filter({String? keyword, String? category});

  /// 读取元数据（单曲信息）。
  Future<TrackInfo> readMetadata(String songId);

  /// 读取收藏列表。
  Future<List<Map<String, Object?>>> readFavorites();

  /// 读取播放历史。
  Future<List<Map<String, Object?>>> readHistory({int limit = 100});

  // ── 受控写操作（需校验；内部经收藏存储 + 设置状态层） ──

  /// 收藏（受控写：校验歌曲存在后写入）。
  Future<void> addFavorite(String songId, String sourceTag);

  /// 取消收藏。
  Future<void> removeFavorite(String songId);

  /// 加入歌单（受控写：需校验歌单存在与歌曲合法性）。
  Future<void> addToPlaylist(String playlistId, String songId);
}
