// 共用组件：Windows 原生窗口外观。
//
// 顶部那条标题栏（AriCove / 最小化 / 最大化 / 关闭）是 Windows 自己画的，
// Flutter 层改不到；这里通过 MethodChannel 让 runner 调 DWM 接口把标题栏
// 染成跟应用主题一致的颜色（用户 2026-12-17 反馈"一直是白条很别扭"）。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class WindowChrome {
  const WindowChrome._();

  static const MethodChannel _channel = MethodChannel('aricove/window');

  /// 上一次下发的值：主题不变就不重复跨平台调用。
  static bool? _lastDark;
  static int? _lastArgb;

  /// 把当前主题的明暗与底色同步给原生标题栏（仅 Windows 生效）。
  static Future<void> sync(ColorScheme scheme) async {
    if (!Platform.isWindows) return;
    final dark = scheme.brightness == Brightness.dark;
    // 标题栏底色取应用底色，和内容区连成一片（浅色主题给近白灰，
    // 深色主题给比卡片更沉一点的深灰，避免和卡片糊在一起）。
    final base = dark ? const Color(0xFF14151A) : const Color(0xFFF2F3F7);
    final argb = ((base.r * 255).round() << 16) |
        ((base.g * 255).round() << 8) |
        (base.b * 255).round();
    if (_lastDark == dark && _lastArgb == argb) return;
    _lastDark = dark;
    _lastArgb = argb;
    try {
      await _channel.invokeMethod<void>(
        'setCaptionTheme',
        <String, Object>{'dark': dark, 'color': argb},
      );
    } catch (_) {
      // 非 Windows runner / 旧版 runner 没有这个方法：忽略即可。
    }
  }
}
