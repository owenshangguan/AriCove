// v0.18.12 回归测试：中间层光效随机性 + 天气自动更新（判断/心跳/补拉）。
//
// 为什么要这几条：
//   · 用户反馈光效"原位刷新、同方向重复"——必须有用例证明每次生成的
//     起点/方向/半径/种子确实不同，而不是只改了注释；
//   · 用户反馈"授权天气后不自动更新"——必须有用例证明"过期会被拉"、
//     "没过期不乱拉"、"心跳到点会拉"，不能只写代码不验证。

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:local_music_player/共用组件/光斑层.dart';
import 'package:local_music_player/数据层/数据模型/外观自定义模型.dart';
import 'package:local_music_player/数据层/数据模型/问候与天气模型.dart';
import 'package:local_music_player/数据层/取数仓库/外观动效持久化.dart';
import 'package:local_music_player/数据层/取数仓库/问候与天气服务.dart';
import 'package:local_music_player/状态层/问候状态/问候状态.dart';

/// 假天气服务：不联网，只记账（调用次数 + 每次调用时间）。
class _FakeWeatherService implements WeatherService {
  int calls = 0;
  final List<DateTime> callTimes = <DateTime>[];

  @override
  Future<LocationPermissionStatus> checkLocationPermission() async =>
      LocationPermissionStatus.unsupported;

  @override
  Future<LocationPermissionStatus> requestLocationPermission() async =>
      LocationPermissionStatus.unsupported;

  @override
  Future<WeatherSnapshot> fetchByLocation() async =>
      throw StateError('本组测试只用手动城市');

  @override
  Future<WeatherSnapshot> fetchByCity(String cityName) async {
    calls++;
    callTimes.add(clock.now());
    return WeatherSnapshot(
      condition: WeatherCondition.clear,
      temperatureC: 21,
      source: WeatherSource.manualCity,
      fetchedAt: clock.now(),
      cityName: cityName,
    );
  }
}

WeatherSnapshot _snapshotAgo(Duration age, {DateTime? base}) => WeatherSnapshot(
      condition: WeatherCondition.rain,
      temperatureC: 18,
      source: WeatherSource.manualCity,
      fetchedAt: (base ?? DateTime.now()).subtract(age),
      cityName: '杭州',
    );

void main() {
  group('中间层光效：每场随机', () {
    test('同一光效连续生成 6 场，描述全不相同（起点/方向/半径/种子）', () {
      final seen = <String>{};
      for (var i = 0; i < 6; i++) {
        seen.add(DriftingLightSpots.describeScene(AmbientSpotStyle.softBlobs));
      }
      expect(seen.length, 6, reason: '同一风格连续 6 场不该出现重复场景');
    });

    test('8 种风格都可生成场景，且极光已移除', () {
      expect(AmbientSpotStyle.values.length, 8);
      for (final style in AmbientSpotStyle.values) {
        final desc = DriftingLightSpots.describeScene(style);
        expect(desc.contains(style.name), isTrue, reason: desc);
        expect(desc.length, greaterThan(12), reason: desc);
      }
      final names = AmbientSpotStyle.values.map((e) => e.name).toList();
      expect(names.contains('aurora'), isFalse);
      // 新增的四种风格必须在列表里（用户要求"至少 3 种、可切换"）。
      expect(names, containsAll(<String>['mist', 'breathe', 'stardust', 'sweep']));
    });

    test('同一风格两次生成的方向不可能都一样（6 组两两对比）', () {
      final dirs = <String>[];
      for (var i = 0; i < 6; i++) {
        final desc = DriftingLightSpots.describeScene(AmbientSpotStyle.stardust);
        final m = RegExp(r'方向=(\d+)°').firstMatch(desc);
        dirs.add(m?.group(1) ?? '');
      }
      expect(dirs.any((d) => d != dirs.first), isTrue, reason: dirs.join(','));
    });

    test('给定种子时可复现（取证对比用）', () {
      final a = DriftingLightSpots.describeScene(AmbientSpotStyle.mist, seed: 7);
      final b = DriftingLightSpots.describeScene(AmbientSpotStyle.mist, seed: 7);
      expect(a, b);
    });
  });

  group('外观持久化：极光老配置回落', () {
    test('存了 aurora → 读出来是柔和光斑（不崩、不白屏）', () {
      final settings = AppearanceMotionStore.appearanceFromJson(
        const <String, Object?>{'ambientSpotStyle': 'aurora'},
        presets: const [],
        images: const [],
      );
      expect(settings.ambientSpotStyle, AmbientSpotStyle.softBlobs);
    });
  });

  group('天气自动更新：是否需要拉（纯函数）', () {
    final now = DateTime(2026, 12, 18, 12);

    test('从未取过 → 需要', () {
      expect(
        shouldAutoRefreshWeather(
            cached: null, interval: WeatherRefreshInterval.hour1, now: now),
        isTrue,
      );
    });

    test('10 分钟前取过（每小时）→ 不需要（避免来回切前台狂发请求）', () {
      expect(
        shouldAutoRefreshWeather(
          cached: _snapshotAgo(const Duration(minutes: 10), base: now),
          interval: WeatherRefreshInterval.hour1,
          now: now,
        ),
        isFalse,
      );
    });

    test('2 小时前取过（每小时）→ 需要', () {
      expect(
        shouldAutoRefreshWeather(
          cached: _snapshotAgo(const Duration(hours: 2), base: now),
          interval: WeatherRefreshInterval.hour1,
          now: now,
        ),
        isTrue,
      );
    });

    test('改成每 30 分钟：45 分钟前算过期 → 需要', () {
      expect(
        shouldAutoRefreshWeather(
          cached: _snapshotAgo(const Duration(minutes: 45), base: now),
          interval: WeatherRefreshInterval.min30,
          now: now,
        ),
        isTrue,
      );
    });

    test('关闭自动更新 → 再旧也不定时拉', () {
      expect(
        shouldAutoRefreshWeather(
          cached: _snapshotAgo(const Duration(hours: 9), base: now),
          interval: WeatherRefreshInterval.off,
          now: now,
        ),
        isFalse,
      );
    });
  });

  group('天气自动更新：控制器真的会去拉', () {
    tearDown(() {
      GreetingTestHooks.weatherServiceOverride = null;
    });

    testWidgets('上次更新 3 小时前 → ensureFreshWeather 主动拉一次，时间戳前移',
        (tester) async {
      final fake = _FakeWeatherService();
      GreetingTestHooks.weatherServiceOverride = fake;
      final container = ProviderContainer();
      final notifier = container.read(greetingStateProvider.notifier);
      await notifier.setManualCity('杭州');
      // 等 setManualCity 里那次"首次补拉"落定，避免它把后面的过期快照覆盖掉。
      await tester.pump(const Duration(milliseconds: 20));
      await notifier.applyWeather(_snapshotAgo(const Duration(hours: 3)));
      final before = fake.calls;

      await notifier.ensureFreshWeather();

      expect(fake.calls, before + 1, reason: '过期数据应该被自动拉一次');
      final fresh = notifier.state.settings.cachedWeather!;
      expect(
        DateTime.now().difference(fresh.fetchedAt).inSeconds,
        lessThan(60),
        reason: '拉完时间戳应该更新到现在',
      );
      container.dispose();
    });

    testWidgets('数据还新鲜 → 不主动拉（不会一小时里反复请求）', (tester) async {
      final fake = _FakeWeatherService();
      GreetingTestHooks.weatherServiceOverride = fake;
      final container = ProviderContainer();
      final notifier = container.read(greetingStateProvider.notifier);
      await notifier.setManualCity('杭州');
      await tester.pump(const Duration(milliseconds: 20));
      await notifier.applyWeather(_snapshotAgo(const Duration(minutes: 5)));
      final before = fake.calls;

      await notifier.ensureFreshWeather();

      expect(fake.calls, before);
      container.dispose();
    });

    testWidgets('心跳：数据过期后 60 秒节拍把它拉起来（日志会打时间戳）',
        (tester) async {
      final fake = _FakeWeatherService();
      GreetingTestHooks.weatherServiceOverride = fake;
      final container = ProviderContainer();
      final notifier = container.read(greetingStateProvider.notifier);
      await notifier.setManualCity('杭州');
      await tester.pump(const Duration(milliseconds: 20));
      // 人为把"上次更新时间"置为 3 小时前，模拟用户遇到的那种"好久没更新"。
      await notifier.applyWeather(_snapshotAgo(const Duration(hours: 3)));
      final before = fake.calls;

      await tester.pump(const Duration(seconds: 61));

      expect(fake.calls, before + 1, reason: '心跳节拍应该触发补拉');
      expect(fake.callTimes.isNotEmpty, isTrue);
      container.dispose();
    });

    testWidgets('把周期改成"关闭"后，心跳不再触发', (tester) async {
      final fake = _FakeWeatherService();
      GreetingTestHooks.weatherServiceOverride = fake;
      final container = ProviderContainer();
      final notifier = container.read(greetingStateProvider.notifier);
      await notifier.setManualCity('杭州');
      await tester.pump(const Duration(milliseconds: 20));
      await notifier.setWeatherRefreshInterval(WeatherRefreshInterval.off);
      await notifier.applyWeather(_snapshotAgo(const Duration(hours: 5)));
      final before = fake.calls;

      await tester.pump(const Duration(seconds: 130));

      expect(fake.calls, before);
      container.dispose();
    });
  });
}
