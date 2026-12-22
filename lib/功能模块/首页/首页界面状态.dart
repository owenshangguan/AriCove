// 首页界面状态（纯 UI 状态，不属于业务数据）。
//
// 管理：横向四屏当前页、三个弹窗卡片（搜索/竖条菜单/扫描设置）的开关、
// 左一屏"本地/在线"标签、左一屏当前分组（我喜欢的/最近播放/…）。
// 为什么单独放：这些只影响展示，不落库、不跨端同步，放业务状态层反而污染数据层。
//
// 返回层级（本轮整改）：
//   四屏之间维护一份"访问过的屏"历史栈。返回键/边缘滑动回退时**只回上一层**
//   （设置 → 歌单库 → 首页），最多回到首页；只有停在首页时再按返回才退出应用
//   （由 首页壳 弹二次确认）。历史栈最多保留 8 层，防止来回滑动无限增长。

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/工具/应用日志.dart';

/// 三个弹窗卡片（同一时刻最多开一个）。
enum HomeOverlayCard { none, search, menu, scan }

/// 左一屏本地分组。
enum LibrarySection { all, liked, favorites, recent, recentAdded, mostPlayed, history }

/// 首页界面状态（HomeUiState）。
class HomeUiState {
  const HomeUiState({
    this.pageIndex = HomeUiState.homeIndex,
    this.overlay = HomeOverlayCard.none,
    this.libraryTabIndex = 0,
    this.section = LibrarySection.all,
    this.pageHistory = const <int>[],
  });

  /// 横向四屏当前页（0 设置 / 1 歌单库 / 2 首页 / 3 冷门浏览；默认首页）。
  ///
  /// 结构（返工指令第二节）：左二屏(设置) ← 左一屏(歌单库) ← 首页(中) → 负一屏(冷门浏览)。
  final int pageIndex;

  static const int settingsIndex = 0;
  static const int libraryIndex = 1;
  static const int homeIndex = 2;
  static const int deepBrowseIndex = 3;

  /// 访问历史（栈顶 = 上一屏；不含当前屏）。
  final List<int> pageHistory;

  /// 当前打开的弹窗卡片。
  final HomeOverlayCard overlay;

  /// 左一屏标签（0 本地 / 1 在线）。
  final int libraryTabIndex;

  /// 左一屏当前分组。
  final LibrarySection section;

  HomeUiState copyWith({
    int? pageIndex,
    HomeOverlayCard? overlay,
    int? libraryTabIndex,
    LibrarySection? section,
    List<int>? pageHistory,
  }) {
    return HomeUiState(
      pageIndex: pageIndex ?? this.pageIndex,
      overlay: overlay ?? this.overlay,
      libraryTabIndex: libraryTabIndex ?? this.libraryTabIndex,
      section: section ?? this.section,
      pageHistory: pageHistory ?? this.pageHistory,
    );
  }
}

/// 首页界面控制器。
class HomeUiController extends Notifier<HomeUiState> {
  /// PageView 程序化滑动期间为 true：此时的 onPageChanged 是动画中间帧，
  /// 不写入历史（否则从设置跳首页会把中间的歌单库也塞进历史）。
  bool _programmaticScroll = false;

  @override
  HomeUiState build() => const HomeUiState();

  /// 标记程序化滑动（由四层结构在 animateToPage 前后调用）。
  void markProgrammaticScroll(bool value) => _programmaticScroll = value;

  /// 切页（按钮/快捷方块/菜单）：记录历史，供返回键逐层回退。
  void goPage(int index) {
    final target = index.clamp(0, 3);
    if (target == state.pageIndex) return;
    // 切页日志：桌面上没有路由栈可看，靠这行定位“点排/导航栏/快捷方块”是否真的切了页。
    AppLog.i('ui', 'page-switch from=${state.pageIndex} to=$target by=action');
    state = state.copyWith(
      pageIndex: target,
      pageHistory: _pushHistory(state.pageHistory, state.pageIndex),
    );
  }

  /// PageView 手势翻页回调：相邻屏滑动时记录历史；程序化动画忽略。
  void syncPageFromGesture(int index) {
    final target = index.clamp(0, 3);
    if (target == state.pageIndex) return;
    if (_programmaticScroll) {
      state = state.copyWith(pageIndex: target);
      return;
    }
    final adjacent = (target - state.pageIndex).abs() == 1;
    AppLog.i('ui', 'page-switch from=${state.pageIndex} to=$target by=gesture');
    state = state.copyWith(
      pageIndex: target,
      pageHistory:
          adjacent ? _pushHistory(state.pageHistory, state.pageIndex) : state.pageHistory,
    );
  }

  /// 返回一层：非首页时回到"上一屏"（无历史则回首页）；已在首页返回 false。
  ///
  /// 返回值语义：true = 本次返回被本层消费（已切换页面）；false = 已在首页，
  /// 交由调用方弹退出确认。
  bool backOneLayer() {
    if (state.pageIndex == HomeUiState.homeIndex) return false;
    final history = List<int>.of(state.pageHistory);
    int target = HomeUiState.homeIndex;
    while (history.isNotEmpty) {
      final candidate = history.removeLast();
      if (candidate != state.pageIndex) {
        target = candidate;
        break;
      }
    }
    state = state.copyWith(pageIndex: target, pageHistory: history);
    return true;
  }

  static List<int> _pushHistory(List<int> history, int page) {
    final next = <int>[...history, page];
    if (next.length > 8) next.removeRange(0, next.length - 8);
    return next;
  }

  /// 打开/收起弹窗卡（点同一个控件 = 收起）。
  void toggleOverlay(HomeOverlayCard card) {
    state = state.copyWith(
      overlay: state.overlay == card ? HomeOverlayCard.none : card,
    );
  }

  /// 关闭弹窗（点空白/返回）。
  void closeOverlay() => state = state.copyWith(overlay: HomeOverlayCard.none);

  void setLibraryTab(int index) =>
      state = state.copyWith(libraryTabIndex: index.clamp(0, 1));

  void setSection(LibrarySection section) =>
      state = state.copyWith(section: section);

  /// 跳到左一屏并指定分组（首页快捷方块用：点「本地音乐/我喜欢的」等）。
  void openLibrarySection(LibrarySection section) {
    if (state.pageIndex != HomeUiState.libraryIndex) {
      state = state.copyWith(
        pageHistory: _pushHistory(state.pageHistory, state.pageIndex),
      );
    }
    state = state.copyWith(
      pageIndex: HomeUiState.libraryIndex,
      libraryTabIndex: 0,
      section: section,
      overlay: HomeOverlayCard.none,
    );
  }

  /// 跳到左二屏设置（三点菜单「设置」= 滑到设置屏，也可继续左滑到达）。
  void openSettings() {
    if (state.pageIndex != HomeUiState.settingsIndex) {
      state = state.copyWith(
        pageHistory: _pushHistory(state.pageHistory, state.pageIndex),
      );
    }
    state = state.copyWith(
      pageIndex: HomeUiState.settingsIndex,
      overlay: HomeOverlayCard.none,
    );
  }
}

/// 首页界面状态 Provider。
final homeUiProvider =
    NotifierProvider<HomeUiController, HomeUiState>(HomeUiController.new);
