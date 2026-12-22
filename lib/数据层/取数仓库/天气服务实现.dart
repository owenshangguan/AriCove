// 数据层/取数仓库：真实天气服务（Open-Meteo，无需 API Key）。
//
// 用户反馈（第七批）：「把录音和天气功能完整落地，用户使用时自动向系统发起权限请求」。
//
// 数据源选择：Open-Meteo 免费、无需注册、无需 Key，返回 WMO 天气代码与温度；
// 只发经纬度/城市名，不发送任何本机信息，符合"天气是可选装饰"的定位。
//
// 两条路径：
//   · 定位：请求 ACCESS_COARSE_LOCATION → 原生取"最后一次已知位置" → 查天气；
//   · 手动城市：Open-Meteo Geocoding 反查经纬度 → 查天气（不碰定位权限）。
//
// 失败一律抛 WeatherException（带中文原因），由 UI 回落到云朵占位或缓存数据。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../核心层/多语言/多语言服务.dart';
import '../../核心层/工具/应用日志.dart';
import '../数据模型/问候与天气模型.dart';
import '问候与天气服务.dart';
import '系统权限.dart';

class OpenMeteoWeatherService implements WeatherService {
  OpenMeteoWeatherService._();

  static final OpenMeteoWeatherService instance = OpenMeteoWeatherService._();

  HttpClient _client() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = 'AriCove/0.9.6 (weather)';

  @override
  Future<LocationPermissionStatus> checkLocationPermission() async {
    if (!Platform.isAndroid) return LocationPermissionStatus.unsupported;
    final granted = await SystemCapability.has('location');
    return granted
        ? LocationPermissionStatus.granted
        : LocationPermissionStatus.notDetermined;
  }

  @override
  Future<LocationPermissionStatus> requestLocationPermission() async {
    if (!Platform.isAndroid) return LocationPermissionStatus.unsupported;
    final granted = await SystemCapability.requestLocation();
    return granted
        ? LocationPermissionStatus.granted
        : LocationPermissionStatus.denied;
  }

  @override
  Future<WeatherSnapshot> fetchByLocation() async {
    final fix = await SystemCapability.currentLocation();
    if (fix == null) {
      throw WeatherException(
        t('拿不到定位：请打开手机定位开关，或改用手动填城市'),
        isPermissionDenied: true,
      );
    }
    return _fetch(lat: fix.$1, lon: fix.$2, source: WeatherSource.deviceLocation);
  }

  @override
  Future<WeatherSnapshot> fetchByCity(String cityName) async {
    final name = cityName.trim();
    if (name.isEmpty) {
      throw WeatherException(t('请先填一个城市名'));
    }
    final client = _client();
    try {
      final uri = Uri.https('geocoding-api.open-meteo.com', '/v1/search', {
        'name': name,
        'count': '1',
        'language': 'zh',
        'format': 'json',
      });
      // v0.12 批次修复：geocoding 这一步之前没有兜底——SocketException /
      // TimeoutException 会裸抛成"取天气失败：SocketException: ...",
      // 用户看到的就是一句"没联网"的天书。现在与 _fetch 同样翻译成人话。
      final json = await _getJsonGuarded(client, uri);
      final results = json['results'];
      if (results is! List || results.isEmpty) {
        throw WeatherException(
            t('找不到城市「{0}」，换个名字试试').replaceAll('{0}', name));
      }
      final first = results.first as Map;
      final lat = (first['latitude'] as num).toDouble();
      final lon = (first['longitude'] as num).toDouble();
      final resolved = first['name']?.toString() ?? name;
      // 必须 await：否则 finally 会先关掉 client，请求在飞行中被掐断。
      return await _fetch(
        lat: lat,
        lon: lon,
        source: WeatherSource.manualCity,
        cityName: resolved,
        client: client,
      );
    } finally {
      client.close(force: true);
    }
  }

  /// 带一次重试与可读文案的 GET：网络层失败统一翻译，不再裸抛英文异常。
  Future<Map<String, Object?>> _getJsonGuarded(
      HttpClient client, Uri uri) async {
    try {
      return await _getJson(client, uri);
    } on SocketException {
      // 换个连接再试一次（DNS 抽风/路由切换常导致第一次失败）。
      try {
        return await _getJson(_client(), uri);
      } on SocketException {
        throw WeatherException(
            t('网络连不上：请确认设备已联网，或当前网络无法访问天气服务'));
      } on TimeoutException {
        throw WeatherException(t('天气服务响应超时：请检查网络后重试'));
      }
    } on TimeoutException {
      throw WeatherException(t('天气服务响应超时：请检查网络后重试'));
    }
  }

  Future<WeatherSnapshot> _fetch({
    required double lat,
    required double lon,
    required WeatherSource source,
    String? cityName,
    HttpClient? client,
  }) async {
    final ownClient = client ?? _client();
    try {
      final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
        'latitude': lat.toStringAsFixed(4),
        'longitude': lon.toStringAsFixed(4),
        'current': 'temperature_2m,weather_code',
        'timezone': 'auto',
      });
      final json = await _getJson(ownClient, uri);
      final current = json['current'];
      if (current is! Map) {
        throw WeatherException(t('天气返回格式不对，请稍后再试'));
      }
      final temp = (current['temperature_2m'] as num?)?.toDouble();
      final code = (current['weather_code'] as num?)?.toInt() ?? -1;
      if (temp == null) {
        throw WeatherException(t('天气里没有温度数据，请稍后再试'));
      }
      return WeatherSnapshot(
        condition: _conditionOf(code),
        temperatureC: temp,
        source: source,
        fetchedAt: DateTime.now(),
        cityName: cityName,
      );
    } on SocketException {
      throw WeatherException(t('网络连不上：请检查网络后重试'));
    } finally {
      if (client == null) ownClient.close(force: true);
    }
  }

  Future<Map<String, Object?>> _getJson(HttpClient client, Uri uri) async {
    final request = await client.getUrl(uri).timeout(const Duration(seconds: 10));
    final response = await request.close().timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw WeatherException(
          t('天气服务返回 {0}').replaceAll('{0}', '${response.statusCode}'));
    }
    final text = await response.transform(utf8.decoder).join();
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, Object?>) return decoded;
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v));
      }
      throw WeatherException(t('天气返回不是 JSON 对象'));
    } on FormatException {
      throw WeatherException(t('天气返回无法解析'));
    }
  }

  /// WMO 天气代码 → 粗分类（够拼问候语与图标）。
  WeatherCondition _conditionOf(int code) {
    if (code == 0) return WeatherCondition.clear;
    if (code == 1 || code == 2) return WeatherCondition.cloudy;
    if (code == 3) return WeatherCondition.overcast;
    if (code == 45 || code == 48) return WeatherCondition.fog;
    if (code >= 51 && code <= 67) return WeatherCondition.rain;
    if (code >= 71 && code <= 77) return WeatherCondition.snow;
    if (code >= 80 && code <= 82) return WeatherCondition.rain;
    if (code >= 85 && code <= 86) return WeatherCondition.snow;
    if (code >= 95) return WeatherCondition.rain;
    AppLog.w('weather', '未知天气代码', detail: '$code');
    return WeatherCondition.unknown;
  }
}

/// 全局天气服务实例（UI 直接取这里，避免每处 new 一个）。
WeatherService get weatherService => OpenMeteoWeatherService.instance;
