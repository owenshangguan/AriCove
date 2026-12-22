// 共用组件：页面空壳脚手架。
// 所有页面空壳统一用它：顶栏标题 + 空白占位正文；不做卡片、按钮等具体样式。
// UI 设计稿就绪后逐页替换正文，框架与数据/状态链路不动。

import 'package:flutter/material.dart';

import '桌面适配.dart';

/// 通用页面空壳（PageShell）。
class PageShell extends StatelessWidget {
  const PageShell({
    super.key,
    required this.title,
    this.body,
    this.showBackButton = false,
    this.actions,
    this.fab,
  });

  /// 页面标题（顶栏）。
  final String title;

  /// 正文占位（默认空白）。
  final Widget? body;

  /// 是否显示返回键（用于二级页）。
  final bool showBackButton;

  /// 顶栏右侧动作（可选；闹钟页权限说明等）。
  final List<Widget>? actions;

  /// 页面级浮动按钮（可选；闹钟页新增等）。
  final Widget? fab;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        automaticallyImplyLeading: showBackButton,
        actions: actions,
      ),
      // 桌面：二级页内容限宽居中（宽屏下列表不横跨整窗）。
      body: body == null
          ? const SizedBox.shrink()
          : (AppLayout.isDesktopPlatform
              ? MaxWidthCenter(maxWidth: 980, child: body!)
              : body!),
      floatingActionButton: fab,
    );
  }
}
