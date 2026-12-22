// 核心层/工具：当前平台判定（统一的平台标识）。
//
// 为什么需要它：
//   闹钟、悬浮歌词、屏幕钉住、音效节点等能力**按平台差异很大**，
//   各页面若各自写 `Platform.isAndroid`，会散落一堆判断且难以测试。
//   这里统一给一个字符串标识（与各模型里的 byPlatform 表键名一致），
//   让 UI/状态层只查表，不写平台分支。
//
// 说明：使用 Flutter foundation 的 defaultTargetPlatform（不依赖 dart:io），
// 因此 Web 也能编译；本项目目标平台不含 Web，但保持写法通用。

import 'package:flutter/foundation.dart';

/// 平台标识工具（PlatformKeys）。
class PlatformKeys {
  const PlatformKeys._();

  static const android = 'android';
  static const ios = 'ios';
  static const macos = 'macos';
  static const windows = 'windows';
  static const linux = 'linux';
  static const fuchsia = 'fuchsia';
  static const unknown = 'unknown';

  /// 当前运行平台标识。
  ///
  /// 注意：macOS 在 Flutter 中单独标识为 macos（不是 ios），
  /// 与各模型的 byPlatform 表键名保持一致。
  static String get current {
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      case TargetPlatform.macOS:
        return macos;
      case TargetPlatform.windows:
        return windows;
      case TargetPlatform.linux:
        return linux;
      case TargetPlatform.fuchsia:
        return fuchsia;
    }
  }

  /// 是否是移动端（影响"桌面悬浮窗/桌面小部件"等能力的文案）。
  static bool get isMobile => current == android || current == ios;
}
