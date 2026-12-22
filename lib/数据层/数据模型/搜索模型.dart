// 数据模型：统一搜索的来源勾选与结果分组数据结构。
// 本阶段只定结构；本地搜索实现先做，在线源实现占位（见规格文档第九节）。

import '歌曲模型.dart';

/// 统一搜索的来源勾选（SearchSourceSelection）。
/// 一个统一搜索框，提供"本地""已导入音源"两个可勾选来源，可单选、可同选。
class SearchSourceSelection {
  const SearchSourceSelection({
    this.localSelected = true,
    this.importedSourcesSelected = false,
  });

  /// 勾选本地
  final bool localSelected;

  /// 勾选已导入音源
  final bool importedSourcesSelected;

  bool get noneSelected => !localSelected && !importedSourcesSelected;

  SearchSourceSelection copyWith({
    bool? localSelected,
    bool? importedSourcesSelected,
  }) {
    return SearchSourceSelection(
      localSelected: localSelected ?? this.localSelected,
      importedSourcesSelected:
          importedSourcesSelected ?? this.importedSourcesSelected,
    );
  }
}

/// 搜索四态（页面据此渲染：加载/空/错误/有结果）。
enum SearchStatus { loading, hasResults, empty, error }

/// 单条搜索结果：带来源标记。
class SearchEntry {
  const SearchEntry({
    required this.song,
    required this.sourceTag,
    required this.fromLocal,
  });

  final Song song;

  /// 来源标记：如"本地"、用户导入音源名称。
  final String sourceTag;

  /// 是否来自本地（true=本地；false=已导入音源）。
  final bool fromLocal;
}

/// 搜索结果分组（SearchGroup）：本地区块与在线区块分开，同屏分区显示、不混排。
class SearchGroup {
  const SearchGroup({
    this.localSection = const [],
    this.onlineSection = const [],
  });

  /// 只勾本地：结果仅进本地区块。
  final List<SearchEntry> localSection;

  /// 只勾已导入音源：结果仅进在线区块（无可用源时页面提示先导入）。
  final List<SearchEntry> onlineSection;

  bool get isEmpty => localSection.isEmpty && onlineSection.isEmpty;
}

/// 搜索结果整体状态（SearchResultState）：数据 + 四态标记 + 错误信息。
class SearchResultState {
  const SearchResultState({
    this.status = SearchStatus.empty,
    this.group = const SearchGroup(),
    this.errorMessage,
  });

  final SearchStatus status;
  final SearchGroup group;
  final String? errorMessage;
}
