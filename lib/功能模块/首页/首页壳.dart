// 功能模块：首页壳（主页唯一路由，横向四屏容器）。
//
// 结构：四层叠放（见 首页四层结构.dart）。
// 返工指令整改1：删除底部 AI 自行多加的迷你播放条——底部只保留设计稿里
// 首页卡片流中的那一个"正在播放卡片"，不再额外叠加小播放器。
//
// 返回行为（本轮整改）：
//   · 有任何弹窗卡打开 → 先收弹窗（一层）；
//   · 不在首页屏（设置/歌单库/冷门浏览）→ 只回上一屏（历史栈，最多回首页）；
//   · 已在首页屏 → 弹二次确认"确定退出吗？"，确认才退回系统桌面。
//   除首页四屏外的路由（播放页/设置二级页/沉浸层）由 go_router 栈逐层 pop，
//   同样每次只回上一层。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '首页四层结构.dart';
import '首页界面状态.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 首页壳（HomePageShell）。
class HomePageShell extends ConsumerWidget {
  const HomePageShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopScope<bool>(
      // 根层不允许系统默认直接退出；返回键/边缘滑动统一走下面的分层判断。
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final ui = ref.read(homeUiProvider);
        final nav = ref.read(homeUiProvider.notifier);
        // 1) 弹窗卡打开：先收弹窗。
        if (ui.overlay != HomeOverlayCard.none) {
          nav.closeOverlay();
          return;
        }
        // 2) 不在首页：只回上一层（历史栈）。
        if (nav.backOneLayer()) return;
        // 3) 已在首页：二次确认后退出。
        final exit = await _confirmExit(context);
        if (exit == true && context.mounted) {
          AppExitGuard.exitToDesktop();
        }
      },
      child: const Scaffold(
        body: FourLayerHome(),
      ),
    );
  }

  /// 退出二次确认框（返回 true = 确认退出）。
  Future<bool?> _confirmExit(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('确定退出吗？')),
        content: Text(
          t('正在播放的音乐会在后台继续；\n确认退出将停止应用进程。'),
          style: TextStyle(
            fontSize: 13,
            height: 1.5,
            color: scheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(t('退出')),
          ),
        ],
      ),
    );
  }
}

/// 退出守护（AppExitGuard）：确认后真正退回系统桌面。
///
/// 独立成类便于测试与后续"最小化而非退出"策略切换；
/// SystemNavigator.pop 是 Flutter 推荐的、兼容 Android 预测返回的退出方式。
class AppExitGuard {
  const AppExitGuard._();

  static Future<void> exitToDesktop() => SystemNavigator.pop();
}
