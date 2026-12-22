// 核心层工具：全局轻提示（SnackBar）。
//
// 为什么需要它：播放失败、音效降级这些判断都在状态层，拿不到 BuildContext；
// 而 0.18.5 之前所有失败原因只写进 `播放器状态.errorText`，全应用没有任何
// 界面读它 —— 用户看到的就是"本地歌全部无声、一句提示都没有"（20261215）。
// 这里挂一个全局 ScaffoldMessenger（应用根 挂到 MaterialApp.router），
// 状态层直接调 [show]，失败原因一定能上屏。

import 'package:flutter/material.dart';

class AppToast {
  AppToast._();

  /// 由 应用根.dart 挂到 MaterialApp.router 的 scaffoldMessengerKey。
  static final GlobalKey<ScaffoldMessengerState> messengerKey =
      GlobalKey<ScaffoldMessengerState>();

  static DateTime _lastAt = DateTime(0);
  static String _lastText = '';

  /// 显示一条轻提示。
  ///
  /// [dedupeMs] 内重复文案只显示一次（防"每首失败都弹一次"刷屏）。
  static void show(
    String text, {
    int dedupeMs = 1500,
    Duration duration = const Duration(seconds: 4),
  }) {
    if (text.isEmpty) return;
    final now = DateTime.now();
    if (text == _lastText &&
        now.difference(_lastAt) < Duration(milliseconds: dedupeMs)) {
      return;
    }
    _lastAt = now;
    _lastText = text;
    final messenger = messengerKey.currentState;
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(text),
        duration: duration,
        // 1.0.6：显式关掉 persist，避免以后有人给 toast 加 action 时又变成
        // 「永远不消失」（Flutter 默认 persist = action != null）。
        persist: false,
        behavior: SnackBarBehavior.floating,
      ));
  }
}
