// 核心层/工具：检查更新抽象接口（规格十七·补第 3 条）。
//
// 本阶段：**只留抽象接口位，默认关闭**；只读本地版本号。
// 发布渠道（应用商店 / 自托管）确定后再实现；本阶段不联网拉版本、不弹更新框。

/// 版本信息（AppVersionInfo）：读本地常量，不发起任何请求。
class AppVersionInfo {
  const AppVersionInfo({
    required this.versionName,
    required this.buildNumber,
  });

  /// 版本名（如 '0.7.0'；与 pubspec version 对应，实装时用 package_info 读取）。
  final String versionName;

  /// 构建号。
  final int buildNumber;

  /// 展示文案（如 '0.7.0 (7)'）。
  String get displayText => '$versionName ($buildNumber)';
}

/// 检查更新的抽象接口（UpdateChecker）。
abstract class UpdateChecker {
  /// 是否已启用。默认实现恒为 false（不联网检查）。
  bool get enabled;

  /// 读取本地版本信息（纯本地，任何时候都安全）。
  AppVersionInfo localVersion();

  /// 检查新版本（仅在 enabled == true 时允许联网；返回 null = 无更新/未启用）。
  Future<AppVersionInfo?> checkForUpdate();
}

/// 默认的"不检查"实现（NoopUpdateChecker）：默认关，只回本地版本。
class NoopUpdateChecker implements UpdateChecker {
  const NoopUpdateChecker({
    this.versionName = '0.7.0',
    this.buildNumber = 7,
  });

  /// 本地版本名（与 pubspec 同步维护；实装后改由 package_info 读取）。
  final String versionName;

  /// 本地构建号。
  final int buildNumber;

  @override
  bool get enabled => false;

  @override
  AppVersionInfo localVersion() =>
      AppVersionInfo(versionName: versionName, buildNumber: buildNumber);

  @override
  Future<AppVersionInfo?> checkForUpdate() async => null;
}
