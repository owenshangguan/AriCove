// 共用组件：桌面适配基础设施（断点 / 最大内容宽 / 鼠标悬停 / 右键菜单 / 滚轮滚动）。
//
// 背景（2026-12-16 用户反馈）：Windows 版此前直接沿用手机布局——卡片被拉满整窗、
// 宽屏仍是两列大块、鼠标悬停与右键无反应。本文件提供桌面端共用的最小积木，
// 各页面只按断点选布局，不各自写魔数：
//   · AppLayout：窗口尺寸分档（compact < 760 ≤ medium < 1080 ≤ wide）；
//   · MaxWidthCenter：宽屏内容限宽居中（列表/表单不再横跨 1920）；
//   · HoverRegion：鼠标悬停高亮 + 右键回调（带光标坐标），手机端零影响；
//   · DesktopScrollBehavior：鼠标/触控板可拖动滚动、常显滚动条。
//
// 纪律：这里只放"与业务无关"的桌面能力；手机端行为保持原样（enabled=false）。

import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// 窗口宽度分档（按逻辑像素）。
enum AppWindowSize {
  /// 手机 / 窄窗口（< 760）。
  compact,

  /// 平板 / 小窗（760 ~ 1079）：保留原手机布局，仅收紧留白。
  medium,

  /// 桌面宽屏（≥ 1080）：左侧导航 + 多列内容。
  wide,
}

/// 桌面布局判定与公共尺寸。
class AppLayout {
  const AppLayout._();

  /// 宽屏断点：到这一档才启用左侧导航栏与多列布局。
  static const double wideBreakpoint = 1080;

  /// 中屏断点。
  static const double mediumBreakpoint = 760;

  /// 内容区最大宽度（宽屏下列表/卡片不再横跨整窗）。
  static const double contentMaxWidth = 1180;

  /// 窄内容最大宽度（阅读型页面：设置、播放页）。
  static const double narrowContentMaxWidth = 720;

  /// 左侧导航栏宽度。
  static const double navRailWidth = 232;

  /// 底部播放条高度（桌面常驻）。
  static const double playerBarHeight = 76;

  /// 当前是否是桌面操作系统（Windows / Linux / macOS）。
  static bool get isDesktopPlatform {
    switch (defaultTargetPlatform) {
      case TargetPlatform.windows:
      case TargetPlatform.linux:
      case TargetPlatform.macOS:
        return true;
      default:
        return false;
    }
  }

  /// 按当前窗口宽度取档位。
  static AppWindowSize windowSizeOf(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (width >= wideBreakpoint) return AppWindowSize.wide;
    if (width >= mediumBreakpoint) return AppWindowSize.medium;
    return AppWindowSize.compact;
  }

  /// 是否宽屏（左侧导航 + 多列布局）。
  static bool isWide(BuildContext context) =>
      windowSizeOf(context) == AppWindowSize.wide;

  /// 是否启用桌面交互（悬停/右键/滚轮/快捷键）。
  ///
  /// 只和平台有关，不看窗口宽度：桌面系统上把窗口缩窄，鼠标交互依旧在。
  static bool get hasMouse => isDesktopPlatform;

  /// 桌面页面内边距（替代手机的状态栏 + 底部安全区留白）。
  static EdgeInsets pagePadding(BuildContext context) {
    if (isDesktopPlatform) {
      return const EdgeInsets.fromLTRB(28, 22, 28, 20);
    }
    final top = MediaQuery.of(context).padding.top;
    return EdgeInsets.fromLTRB(18, top + 64, 18, 96);
  }
}

/// 内容限宽居中（宽屏下列表/表单不再被拉到整窗宽度）。
class MaxWidthCenter extends StatelessWidget {
  const MaxWidthCenter({
    super.key,
    required this.child,
    this.maxWidth = AppLayout.contentMaxWidth,
    this.alignment = Alignment.topCenter,
  });

  final Widget child;
  final double maxWidth;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: alignment,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}

/// 鼠标悬停高亮 + 右键菜单区域。
///
/// · 只在桌面平台生效（手机端原样返回 child，不额外套一层手势）；
/// · 悬停时叠一层很淡的提亮，并给出可点击光标（"这里能点"的桌面惯例）；
/// · 右键按下即回调，带上全局坐标，便于在光标处弹出菜单。
class HoverRegion extends StatefulWidget {
  const HoverRegion({
    super.key,
    required this.child,
    this.enabled = true,
    this.highlight = 0.06,
    this.radius = 12,
    this.cursor = SystemMouseCursors.click,
    this.onSecondaryTap,
    this.onTap,
  });

  final Widget child;

  /// 是否启用（例如不可点的静态卡片可传 false）。
  final bool enabled;

  /// 悬停提亮强度（0~1，默认 0.06，深色/浅色都克制）。
  final double highlight;

  /// 悬停高亮的圆角（跟随容器圆角）。
  final double radius;

  /// 悬停光标；不可点时传 [SystemMouseCursors.basic]。
  final MouseCursor cursor;

  /// 右键回调（全局坐标）。
  final ValueChanged<Offset>? onSecondaryTap;

  /// 左键回调（悬停高亮与点击热区合并，省一层 GestureDetector）。
  final VoidCallback? onTap;

  @override
  State<HoverRegion> createState() => _HoverRegionState();
}

class _HoverRegionState extends State<HoverRegion> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    if (!AppLayout.hasMouse) return widget.child;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final overlay = (dark ? Colors.white : Colors.black)
        .withValues(alpha: widget.highlight);
    Widget content = AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
      foregroundDecoration: _hovering && widget.enabled
          ? BoxDecoration(
              color: overlay,
              borderRadius: BorderRadius.circular(widget.radius),
            )
          : null,
      child: widget.child,
    );
    if (widget.onSecondaryTap != null || widget.onTap != null) {
      content = GestureDetector(
        behavior: HitTestBehavior.deferToChild,
        onTap: widget.onTap,
        onSecondaryTapDown: widget.onSecondaryTap == null
            ? null
            : (details) => widget.onSecondaryTap!(details.globalPosition),
        child: content,
      );
    }
    return MouseRegion(
      cursor: widget.enabled ? widget.cursor : MouseCursor.defer,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: content,
    );
  }
}

/// 桌面滚动行为：鼠标可拖动滚动 + 常显滚动条 + 收敛过度回弹。
class DesktopScrollBehavior extends MaterialScrollBehavior {
  const DesktopScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        // 桌面端不把鼠标算进拖拽设备：否则"按下 + 轻微移动 + 抬起"会被
        // 当成拖动，点击按钮就像没反应（用户反馈"点了过一会儿才动"）。
        // 滚轮 / 触控板滚动不受影响。
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
      };

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const ClampingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    if (!AppLayout.isDesktopPlatform) return child;
    final controller = details.controller;
    if (controller == null) return child;
    return Scrollbar(
      controller: controller,
      // 常显滚动条在软件光栅下每帧重绘，改成悬停/滚动时出现。
      thumbVisibility: false,
      interactive: true,
      radius: const Radius.circular(999),
      thickness: 8,
      child: child,
    );
  }

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    // 桌面不需要 Android 的拉伸/发光边缘，滚动到位即止。
    return child;
  }
}

/// 在光标处弹出桌面右键菜单（菜单项由调用方给）。
Future<void> showDesktopMenu(
  BuildContext context, {
  required Offset globalPosition,
  required Widget Function(BuildContext menuContext) builder,
  double maxWidth = 320,
  double maxHeight = 520,
}) async {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
  final size = overlay?.size ?? MediaQuery.sizeOf(context);
  final rect = RelativeRect.fromLTRB(
    globalPosition.dx,
    globalPosition.dy,
    size.width - globalPosition.dx,
    size.height - globalPosition.dy,
  );
  await showMenu<void>(
    context: context,
    position: rect,
    items: <PopupMenuEntry<void>>[
      PopupMenuItem<void>(
        enabled: false,
        padding: EdgeInsets.zero,
        child: Builder(
          builder: (menuContext) => ConstrainedBox(
            constraints:
                BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
            child: SingleChildScrollView(child: builder(menuContext)),
          ),
        ),
      ),
    ],
  );
}