// 取数仓库层：取数仓库（DataRepository，唯一入口）。
// 唯一和文件系统、数据库打交道的地方；页面层和状态层都通过它取数。
// 音频内核（just_audio/audio_service 包装）后续阶段在此层之下接入。

import '../../核心层/本地存储/收藏历史存储.dart';
import '../../核心层/本地存储/设置存储.dart';
import '../数据模型/搜索模型.dart';
import '本地音源.dart';
import '搜索编排器.dart';

/// 取数仓库：全 App 取数唯一入口。
class DataRepository {
  DataRepository._() {
    _localSource = LocalAudioSource();
    _searchOrchestrator = SearchOrchestrator(local: _localSource);
  }

  static final DataRepository instance = DataRepository._();

  late final LocalAudioSource _localSource;
  late final SearchOrchestrator _searchOrchestrator;

  final SettingsStore _settingsStore = SettingsStore.instance;
  final FavoriteStore _favoriteStore = FavoriteStore();
  final HistoryStore _historyStore = HistoryStore();

  // ── 统一搜索 ──

  /// 统一搜索（来源勾选 + 结果分组结构见 搜索模型.dart）。
  Future<SearchResultState> unifiedSearch(
    String keyword,
    SearchSourceSelection selection,
  ) {
    return _searchOrchestrator.search(keyword: keyword, selection: selection);
  }

  /// 是否有可用的已导入在线音源。
  bool get hasAvailableOnlineSource =>
      _searchOrchestrator.hasAvailableOnlineSource;

  // ── 本地歌曲（第二阶段打通） ──

  /// 扫描本地音频：扫文件 → 存库 → 返回列表。
  Future<List<LocalSongEntry>> scanLocalSongs() async {
    // TODO(第二阶段)：实现。
    throw UnimplementedError('DataRepository.scanLocalSongs 尚未实现');
  }

  // ── 音源管理（设置内；后续阶段实现） ──

  /// 用户导入源（粘贴源地址/导入配置）、启用/停用、删除、排序；源配置存本地。
  // TODO(第四阶段)：音源管理读写实现。

  // ── 设置读写 ──
  SettingsStore get settings => _settingsStore;

  // ── 收藏 / 历史 ──
  FavoriteStore get favorites => _favoriteStore;
  HistoryStore get history => _historyStore;
}

/// 扫描返回的本地歌曲条目占位类型（第二阶段替换为 Song）。
typedef LocalSongEntry = Map<String, Object?>;
