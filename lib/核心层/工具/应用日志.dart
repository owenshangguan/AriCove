// 核心层/工具：统一本地日志（规格十七·补第 1 条，本阶段集成）。
//
// 规则（红线）：
//   · 全 App 功能块统一走 [AppLog]，**禁止零散 print / debugPrint 混用**；
//   · 日志只落本地（环形内存缓冲 + 文件写入钩子），**不联网、不上传**；
//   · 设置里可查看/复制/导出（导出属用户主动行为，走本地分享/保存）；
//   · release 可降级（debugLevel 之下不记录），debug 级可开。
//
// 全局错误兜底：[installErrorHooks] 捕获 FlutterError 与未捕获异步异常，
// 先写本地日志，不导致白屏崩溃（配合 主入口.dart 使用）。

import 'package:flutter/foundation.dart';

/// 日志级别（AppLogLevel）：调试 < 信息 < 警告 < 错误。
enum AppLogLevel {
  /// 调试（默认不记录，可在设置打开）
  debug,

  /// 信息（默认记录）
  info,

  /// 警告
  warn,

  /// 错误（必须记录）
  error,
}

/// 一条日志（AppLogEntry）。
class AppLogEntry {
  const AppLogEntry({
    required this.time,
    required this.level,
    required this.tag,
    required this.message,
    this.detail,
  });

  /// 记录时间。
  final DateTime time;

  /// 级别。
  final AppLogLevel level;

  /// 来源标识（如 'settings'、'player'；便于过滤）。
  final String tag;

  /// 一句话描述。
  final String message;

  /// 详情（如堆栈/错误串；可空）。
  final String? detail;

  /// 单行文本（列表展示/导出用）。
  String toLine() {
    final l = switch (level) {
      AppLogLevel.debug => 'D',
      AppLogLevel.info => 'I',
      AppLogLevel.warn => 'W',
      AppLogLevel.error => 'E',
    };
    final t = time.toIso8601String().substring(0, 23);
    final d = detail == null ? '' : ' | $detail';
    return '$t $l [$tag] $message$d';
  }
}

/// 统一日志工具（AppLog）。
///
/// 用法：`AppLog.i('player', '切歌', detail: songId);`
/// 为什么自己写而不用 logger 包：本工具极小、无依赖、带"全局错误兜底"接线，
/// 引第三方日志库反而增加体积与协议核对成本（体积纪律）。
class AppLog {
  AppLog._();

  /// 内存环形缓冲上限（条）。超出淘汰最旧的；导出时再拼接文件钩子内容。
  static const int maxBufferEntries = 500;

  /// 当前生效级别（默认 info：debug 级不记录；release 也可整体调到 warn）。
  static AppLogLevel minLevel = AppLogLevel.info;

  /// 内存缓冲（最新在后）。
  static final List<AppLogEntry> _buffer = <AppLogEntry>[];

  /// 文件写入钩子（由取数仓库层注入，实现"落本地文件"）。
  /// 签名返回 Future：注入方自行排队写盘，本工具不等待（日志不阻塞主流程）。
  static void Function(AppLogEntry entry)? fileSink;

  /// 记录一条日志（统一入口；低于 [minLevel] 的直接丢弃）。
  static void log(AppLogLevel level, String tag, String message,
      {String? detail}) {
    if (level.index < minLevel.index) return;
    final entry = AppLogEntry(
      time: DateTime.now(),
      level: level,
      tag: tag,
      message: message,
      detail: detail,
    );
    _buffer.add(entry);
    if (_buffer.length > maxBufferEntries) {
      _buffer.removeRange(0, _buffer.length - maxBufferEntries);
    }
    fileSink?.call(entry);
  }

  /// 调试级。
  static void d(String tag, String message, {String? detail}) =>
      log(AppLogLevel.debug, tag, message, detail: detail);

  /// 信息级。
  static void i(String tag, String message, {String? detail}) =>
      log(AppLogLevel.info, tag, message, detail: detail);

  /// 警告级。
  static void w(String tag, String message, {String? detail}) =>
      log(AppLogLevel.warn, tag, message, detail: detail);

  /// 错误级（错误必须记录并上抛提示，禁止空抓）。
  static void e(String tag, String message, {String? detail}) =>
      log(AppLogLevel.error, tag, message, detail: detail);

  /// 当前缓冲快照（设置页"查看日志"用；只读副本）。
  static List<AppLogEntry> snapshot() => List<AppLogEntry>.unmodifiable(_buffer);

  /// 全部日志拼接为文本（设置页"复制/导出"用；只含内存缓冲 + 钩子已写内容）。
  static String exportText() =>
      _buffer.map((e) => e.toLine()).join('\n');

  /// 清空内存缓冲（用户手动清理用；文件清理由取数仓库层实现）。
  static void clearBuffer() => _buffer.clear();

  /// 安装全局错误兜底（在 main 里调用一次）。
  ///
  /// 捕获两类错误，都先写本地日志、不中断应用：
  ///   ① Flutter 框架错误（FlutterError.onError）；
  ///   ② 未捕获的异步/平台错误（PlatformDispatcher.onError）。
  /// 注意：这里只做"记录 + 放行默认处理"，不吞错误、不弹自定义崩溃页（UI 阶段定）。
  static void installErrorHooks() {
    final previousFlutterError = FlutterError.onError;
    FlutterError.onError = (details) {
      e('flutter',
          details.exceptionAsString(),
          detail: details.stack?.toString().split('\n').take(8).join('\n'));
      // 保留 Flutter 默认的错误报告行为（debug 下红屏等），不拦截主流程。
      previousFlutterError?.call(details);
    };
    // 平台/未捕获异步错误：返回 false 交回默认处理，同时记入本地日志。
    PlatformDispatcher.instance.onError = (error, stack) {
      e('uncaught', error.toString(),
          detail: stack.toString().split('\n').take(8).join('\n'));
      return false; // 交回默认处理，不吞错。
    };
  }
}
