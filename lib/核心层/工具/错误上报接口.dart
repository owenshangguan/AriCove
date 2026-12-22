// 核心层/工具：远程崩溃上报抽象接口（规格十七·补第 2 条）。
//
// 本阶段：**只留抽象接口位，默认关闭**；默认行为 = 只写本地日志（AppLog）。
// 以后接 Sentry / Crashlytics / Bugly 任选一家再插入实现；
// 本阶段不绑定具体服务、不联网上报（联网边界与依赖纪律约束）。

import '应用日志.dart';

/// 错误上报器（CrashReporter）。
abstract class CrashReporter {
  /// 是否已启用。默认实现恒为 false（不上报任何数据）。
  bool get enabled;

  /// 上报一条错误（仅在 enabled == true 时允许发出网络请求；
  /// enabled == false 时实现体必须只写本地日志或直接忽略）。
  Future<void> recordError(
    Object error,
    StackTrace? stack, {
    String? context,
  });
}

/// 默认的"仅本地"上报器（LocalOnlyCrashReporter）：默认关、只写 AppLog。
class LocalOnlyCrashReporter implements CrashReporter {
  const LocalOnlyCrashReporter();

  @override
  bool get enabled => false;

  @override
  Future<void> recordError(
    Object error,
    StackTrace? stack, {
    String? context,
  }) async {
    // 默认策略：不联网，只落本地日志；context 用于将来区分崩溃场景。
    AppLog.e('crash', error.toString(),
        detail: context == null
            ? stack?.toString()
            : '$context\n${stack ?? ''}');
  }
}
