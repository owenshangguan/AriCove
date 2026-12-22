// 统一接口层：页面挂载接口（有限开放）。
// 规格文档第八节第5条。允许注册菜单条目、挂载二级页容器、注入首页卡片位；
// 不允许改动全局导航结构（底部三支导航固定）。
// 本阶段只定结构与纯数据，UI 适配阶段接入挂载容器。

/// 菜单条目（MenuEntrySpec）：注册到指定页面的菜单项，纯数据。
class MenuEntrySpec {
  const MenuEntrySpec({
    required this.entryId,
    required this.title,
    this.iconCode,
    this.routePath,
  });

  /// 条目唯一 ID（防重复注册）。
  final String entryId;

  /// 显示标题。
  final String title;

  /// 图标码（Material Icons codePoint；null 则无图标）。
  final int? iconCode;

  /// 点击后跳转的路由（须为已注册路由或经 mountSubPage 挂载的容器路由）。
  final String? routePath;
}

/// 首页卡片位注入描述（HomeCardSlotSpec），纯数据。
class HomeCardSlotSpec {
  const HomeCardSlotSpec({
    required this.slotId,
    required this.targetPage, // 0=左页 1=中页 2=右页
    this.order = 0,
  });

  /// 卡片位唯一 ID。
  final String slotId;

  /// 目标首页卡片页（0=左页 1=中页 2=右页，对应四层叠放的第3层横向三页）。
  final int targetPage;

  /// 排序（越小越靠前）。
  final int order;
}

/// 页面挂载接口（PageMountApi）。
abstract class PageMountApi {
  /// 注册菜单条目（重复 entryId 会被拒绝并报错）。
  Future<void> registerMenuEntry(MenuEntrySpec entry);

  /// 挂载二级页（预留容器路由；返回容器路由路径）。
  Future<String> mountSubPage(String pageId, String title);

  /// 注入首页卡片位（受 targetPage 限制：左/中/右三页）。
  Future<void> injectHomeCardSlot(HomeCardSlotSpec spec);
}
