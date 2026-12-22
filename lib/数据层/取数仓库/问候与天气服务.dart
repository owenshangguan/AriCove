// 数据层/取数仓库：问候与天气服务（规格十二·补 A2）。
//
// 职责边界：
//   - 天气数据获取（两条路径：定位自动取 / 用户手动填城市）；
//   - 问候语与天气的拼装（纯函数，便于测试）；
//   - **绝不主动申请定位权限**：只有用户在弹窗中明确选择"允许定位"后，
//     页面才会调用 [WeatherService.requestLocationPermission]。
//
// 本阶段不实现任何网络请求与权限调用（全部抛"未实现"或返回占位），
// 但把接口、错误类型、降级策略先定死，避免后续各页面自己发明一套。

import '../数据模型/问候与天气模型.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 天气服务错误（WeatherException）。
///
/// 说明：天气是可选装饰，**获取失败不得影响首页可用性**；
/// 调用方捕获后应回落到 [WeatherSnapshot.isStale] 的旧数据或直接显示云朵占位。
class WeatherException implements Exception {
  const WeatherException(this.message, {this.isPermissionDenied = false});

  /// 用户可读的错误说明（页面直接展示）。
  final String message;

  /// 是否因为权限被拒（true → 应引导用户改用手动填城市，而不是反复弹权限）。
  final bool isPermissionDenied;

  @override
  String toString() => 'WeatherException: $message';
}

/// 定位权限状态（LocationPermissionStatus）。
enum LocationPermissionStatus {
  /// 尚未询问
  notDetermined,

  /// 已授权
  granted,

  /// 已拒绝（可再次询问）
  denied,

  /// 永久拒绝（需去系统设置）
  permanentlyDenied,

  /// 设备不支持定位（桌面端常见的降级情形）
  unsupported,
}

/// 天气服务抽象（WeatherService）。
///
/// 实现位置（后续阶段）：平台通道 / 系统定位能力 + 用户配置的天气数据源。
/// 约束：
///   1. 只按用户输入的定位或城市取数，不上传任何用户文件；
///   2. 失败必须抛 [WeatherException]（禁止静默返回空数据）；
///   3. 结果需缓存（30 分钟内不重复请求，见 WeatherSnapshot.isFresh）。
abstract class WeatherService {
  /// 查询定位权限当前状态（**只查询，不弹窗**）。
  Future<LocationPermissionStatus> checkLocationPermission();

  /// 请求定位权限（仅在用户明确选择"允许定位"后调用）。
  ///
  /// 注意：桌面端通常不支持定位，返回 [LocationPermissionStatus.unsupported]，
  /// 此时页面应引导用户改用手动填城市。
  Future<LocationPermissionStatus> requestLocationPermission();

  /// 按设备定位取天气（需已授权；未授权抛 [WeatherException]）。
  Future<WeatherSnapshot> fetchByLocation();

  /// 按城市名取天气（不涉及任何权限；城市为空非法）。
  Future<WeatherSnapshot> fetchByCity(String cityName);
}

/// 问候语拼装器（GreetingComposer）：纯函数，不依赖时间以外的外部状态。
///
/// 为什么单独抽出来：
///   问候文案与天气拼接规则需要被测试覆盖（不同时段、有无天气、离线过期），
///   抽成纯函数就能在单元测试里给定任意时间与快照，不依赖真实时钟与网络。
class GreetingComposer {
  const GreetingComposer._();

  /// 按时间生成问候语。
  ///
  /// 参数 [now]：当前时间（传入以便测试；生产代码用 DateTime.now()）。
  /// 参数 [weather]：天气快照；null 或过期时不拼天气。
  /// 参数 [settings]：用户问候设置（关闭问候时返回空串，由页面决定不显示）。
  ///
  /// 返回：可直接展示的一行文本，如 "早上好 · 晴 22°C"。
  static String compose({
    required DateTime now,
    WeatherSnapshot? weather,
    required GreetingSettings settings,
  }) {
    if (!settings.greetingEnabled) return '';

    final slot = TimeSlot.fromHour(now.hour);
    final texts = GreetingTexts.bySlot[slot] ?? <String>[t('你好')];
    // 同一天同一时段固定同一条文案：用"年内第几天 + 时段序号"做轮换下标，
    // 这样刷新页面不会跳文案，换天才会换（避免每次重建都变）。
    final dayOfYear = now.difference(DateTime(now.year)).inDays;
    final base = texts[(dayOfYear + slot.index) % texts.length];

    if (weather == null || !settings.showWeatherInline) return base;
    // 过期数据仍可展示（用户至少知道大概天气），但应在 UI 上标注"缓存"。
    return GreetingTexts.weatherTemplate
        .replaceFirst('{greeting}', base)
        .replaceFirst('{weather}', weather.shortText);
  }

  /// 生成"离线/过期"提示文案（UI 在天气旁显示的小字，可为空）。
  static String staleHint(WeatherSnapshot? weather, {DateTime? now}) {
    if (weather == null) return '';
    if (weather.isFresh(now: now)) return '';
    return t('天气为缓存数据');
  }
}
