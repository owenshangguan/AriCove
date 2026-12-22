// 取数仓库层：统一搜索编排器（SearchOrchestrator）。
// 一个统一搜索框，两个可勾选来源（本地 / 已导入音源），可单选、可同选；
// 结果同屏分区显示（本地区块 / 在线区块），不混排，每条结果带来源标记。
// 要求：搜索加防抖；旧请求返回须丢弃；处理 loading/空/错误/有结果四态。
// 本阶段只定编排结构：本地搜索先做（占位），在线源实现占位。

import '../数据模型/搜索模型.dart';
import '本地音源.dart';
import '音源抽象接口.dart';

/// 统一搜索编排器。
class SearchOrchestrator {
  SearchOrchestrator({
    required LocalAudioSource local,
    List<AudioSource> onlineSources = const [],
  })  : _local = local,
        _onlineSources = onlineSources;

  // ignore: unused_field -- 第二阶段实现本地搜索时使用。
  final LocalAudioSource _local;

  /// 用户导入且启用的在线音源实现列表（本阶段为空占位）。
  final List<AudioSource> _onlineSources;

  /// 是否有可用的已导入在线音源（无可用源时页面提示"先导入"）。
  bool get hasAvailableOnlineSource =>
      _onlineSources.any((source) => source.available);

  /// 请求序号：旧请求返回时序号不符即丢弃（防竞态）。
  int _requestSeq = 0;

  /// 统一搜索入口。
  ///
  /// 编排规则：
  /// 1. 勾选本地 → 只查本地，结果进本地区块；
  /// 2. 勾选已导入音源 → 并行查所有启用的在线源，结果进在线区块；
  /// 3. 同选 → 同屏分区显示，不混排；
  /// 4. 网络或音源出错向上抛出（经 SearchResultState）并在页面提示，禁止空抓错。
  Future<SearchResultState> search({
    required String keyword,
    required SearchSourceSelection selection,
  }) async {
    final seq = ++_requestSeq;

    // TODO(第二阶段)：本地搜索实现（现恒为空）。
    // TODO(后续阶段)：在线源搜索实现（现无可用源）。
    // TODO(UI适配阶段)：防抖计时器接入页面输入流（常量见 SearchConstants.debounceMs）。

    if (seq != _requestSeq) {
      // 已有更新的请求发出，本次结果作废。
      return const SearchResultState();
    }

    return const SearchResultState(
      status: SearchStatus.empty,
      group: SearchGroup(),
    );
  }
}
