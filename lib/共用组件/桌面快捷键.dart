// 共用组件：桌面快捷键（空格播放/暂停、左右切歌、Ctrl+F 搜索、Esc 返回）。
//
// 纪律：只在桌面平台挂载；焦点在输入框（搜索/重命名/标签编辑）时一律让位，
// 不抢文字输入。绑定放在应用根，所有页面（首页/播放页/设置/歌单）通用。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../核心层/路由/应用路由.dart';
import '../功能模块/首页/首页界面状态.dart';
import '../状态层/播放器状态/播放器状态.dart';
import '桌面适配.dart';

/// 桌面快捷键宿主（包在 MaterialApp.builder 里）。
class DesktopShortcutHost extends ConsumerStatefulWidget {
  const DesktopShortcutHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<DesktopShortcutHost> createState() =>
      _DesktopShortcutHostState();
}

class _DesktopShortcutHostState extends ConsumerState<DesktopShortcutHost> {
  /// 当前焦点是否在文字输入控件里（是则所有快捷键让位）。
  bool _typing() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    if (ctx.widget is EditableText) return true;
    return ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  void _guard(VoidCallback action) {
    if (_typing()) return;
    action();
  }

  @override
  Widget build(BuildContext context) {
    if (!AppLayout.isDesktopPlatform) return widget.child;
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        // 空格：播放 / 暂停（桌面上最常用的一个键）。
        const SingleActivator(LogicalKeyboardKey.space): () => _guard(() {
              ref.read(playerStateProvider.notifier).togglePlay();
            }),
        // 左右方向键：上一首 / 下一首。
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _guard(() {
              ref.read(playerStateProvider.notifier).previous();
            }),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _guard(() {
              ref.read(playerStateProvider.notifier).next();
            }),
        // Ctrl+F：打开搜索卡（首页内）。
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            () => _guard(() {
                  ref
                      .read(homeUiProvider.notifier)
                      .toggleOverlay(HomeOverlayCard.search);
                }),
        // Esc：退出一层（弹窗卡 → 上一屏 → 上一个路由）。
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_typing()) {
            FocusManager.instance.primaryFocus?.unfocus();
            return;
          }
          final overlay = ref.read(homeUiProvider).overlay;
          if (overlay != HomeOverlayCard.none) {
            ref.read(homeUiProvider.notifier).closeOverlay();
            return;
          }
          // 1.0.6 修复：快捷键宿主包在 MaterialApp.builder 里，位置在
          // Navigator **之上**，所以 Navigator.maybeOf(context) 永远返回 null
          // ——Esc 之前按了等于没按（上一版为了不崩改成了 maybeOf，结果
          // 变成静默失效）。这里直接问 go_router 的 appRouter：
          // 它跟 context 无关，canPop()/pop() 就是真路由栈。
          if (appRouter.canPop()) appRouter.pop();
        },
        // Alt+←：Windows / Linux 上大家习惯的「返回上一页」。
        const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () {
          if (_typing()) return;
          final overlay = ref.read(homeUiProvider).overlay;
          if (overlay != HomeOverlayCard.none) {
            ref.read(homeUiProvider.notifier).closeOverlay();
            return;
          }
          if (appRouter.canPop()) appRouter.pop();
        },
      },
      // autofocus：让根节点拿到键盘焦点，页面内的按钮点击后仍能回落到这里。
      child: Focus(autofocus: true, child: widget.child),
    );
  }
}