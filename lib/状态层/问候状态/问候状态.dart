// 状态层：问候状态（时间段问候 + 天气 + 表情插槽，全 App 唯一）。
//
// 规格十二·补 A：
//   - 按时段取问候语；
//   - 天气入口"点击才问"：默认只显示云朵占位，未获同意不申请定位；
//   - 表情插槽按时段/状态轮换（素材后期由设计提供，这里只选插槽）。
//
// 本阶段：问候文本与插槽选择是**纯计算**（可测试）；取天气、权限、缓存持久化标 TODO。

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/工具/应用日志.dart';
import '../../数据层/数据模型/问候与天气模型.dart';
import '../../数据层/取数仓库/问候与天气服务.dart';
import '../../数据层/取数仓库/天气服务实现.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 测试钩子：天气服务可替换（生产恒为 null，走真实 Open-Meteo 实现）。
class GreetingTestHooks {
  GreetingTestHooks._();

  /// 单测里替换成假服务，避免真的联网。
  static WeatherService? weatherServiceOverride;
}

/// 问候状态数据（GreetingStateData）。
class GreetingStateData {
  const GreetingStateData({
    required this.settings,
    required this.greetingText,
    required this.staleHint,
    required this.slot,
    required this.face,
    required this.mood,
  });

  /// 用户设置（问候开关、授权选择、城市、缓存天气）。
  final GreetingSettings settings;

  /// 当前应向用户展示的问候文本（可能为 ''，表示不显示）。
  final String greetingText;

  /// 天气缓存提示（如"天气为缓存数据"；空串表示不显示）。
  final String staleHint;

  /// 当前时段。
  final TimeSlot slot;

  /// 当前表情插槽（首页容器使用；素材未打包，仅作资源标识）。
  final FaceExpression face;

  /// 当前状态类别（决定表情轮换）。
  final MoodKind mood;

  /// 是否显示天气占位云朵（用户未授权/未获取天气时为 true）。
  bool get showCloudPlaceholder =>
      settings.cachedWeather == null || !settings.canFetchWeather;

  GreetingStateData copyWith({
    GreetingSettings? settings,
    String? greetingText,
    String? staleHint,
    TimeSlot? slot,
    FaceExpression? face,
    MoodKind? mood,
  }) {
    return GreetingStateData(
      settings: settings ?? this.settings,
      greetingText: greetingText ?? this.greetingText,
      staleHint: staleHint ?? this.staleHint,
      slot: slot ?? this.slot,
      face: face ?? this.face,
      mood: mood ?? this.mood,
    );
  }
}

/// 问候控制器（GreetingController）。
class GreetingController extends Notifier<GreetingStateData> {
  /// 自动更新心跳：每 60 秒检查一次"上次更新时间"，真过期了才拉。
  ///
  /// 为什么不用 Timer.periodic(一小时)：Android 会把后台定时器挂起/节流，
  /// 一小时那一下必然漂；用"短节拍 + 时间戳判断"，回前台也能立刻补拉。
  static const Duration _heartbeat = Duration(seconds: 60);

  Timer? _refreshTimer;
  bool _refreshing = false;
  int _autoRefreshCount = 0;

  /// 测试可替换的天气服务（生产就是全局 weatherService）。
  WeatherService get _service =>
      GreetingTestHooks.weatherServiceOverride ?? weatherService;

  @override
  GreetingStateData build() {
    ref.onDispose(() {
      _refreshTimer?.cancel();
      _refreshTimer = null;
    });
    Future.microtask(restore);
    return _compose(settings: const GreetingSettings(), now: DateTime.now());
  }

  /// 读盘恢复（开关 / 授权选择 / 城市 / 上次天气）。
  Future<void> restore() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      final raw = await store.readJson(SettingsKeys.greetingSettings);
      if (raw is! Map) return;
      WeatherSnapshot? weather;
      final w = raw['weather'];
      if (w is Map) {
        final condition = _conditionByName(w['condition']);
        final at = (w['at'] as num?)?.toInt();
        weather = WeatherSnapshot(
          condition: condition,
          temperatureC: (w['temp'] as num?)?.toDouble() ?? 0,
          source: _sourceByName(w['source']),
          fetchedAt: at == null
              ? DateTime.now()
              : DateTime.fromMillisecondsSinceEpoch(at),
          cityName: w['city'] as String?,
          isStale: true, // 从磁盘读出来的一律先当缓存，页面会按时间判断
        );
      }
      final settings = GreetingSettings(
        greetingEnabled: raw['greeting'] as bool? ?? true,
        consent: _consentByName(raw['consent']),
        manualCity: raw['city'] as String?,
        cachedWeather: weather,
        faceSlotEnabled: raw['face'] as bool? ?? true,
        showWeatherInline: raw['inline'] as bool? ?? true,
        weatherRefreshInterval: _intervalByName(raw['weatherInterval']),
      );
      state = _compose(settings: settings, now: DateTime.now());
    } catch (e) {
      AppLog.w('greeting', '问候与天气读取失败', detail: '$e');
    }
    // v0.18.12：读盘后按"上次更新时间"决定补不补拉，并挂上心跳。
    _armAutoRefresh();
    unawaited(ensureFreshWeather());
  }

  Future<void> _persist() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    final s = state.settings;
    try {
      await store.writeJson(SettingsKeys.greetingSettings, {
        'greeting': s.greetingEnabled,
        'consent': s.consent.name,
        'city': s.manualCity,
        'face': s.faceSlotEnabled,
        'inline': s.showWeatherInline,
        'weatherInterval': s.weatherRefreshInterval.name,
        'weather': s.cachedWeather == null
            ? null
            : {
                'condition': s.cachedWeather!.condition.name,
                'temp': s.cachedWeather!.temperatureC,
                'source': s.cachedWeather!.source.name,
                'at': s.cachedWeather!.fetchedAt.millisecondsSinceEpoch,
                'city': s.cachedWeather!.cityName,
              },
      });
    } catch (e) {
      AppLog.w('greeting', '问候与天气保存失败', detail: '$e');
    }
  }

  static WeatherCondition _conditionByName(Object? name) {
    for (final v in WeatherCondition.values) {
      if (v.name == name) return v;
    }
    return WeatherCondition.unknown;
  }

  static WeatherSource _sourceByName(Object? name) {
    for (final v in WeatherSource.values) {
      if (v.name == name) return v;
    }
    return WeatherSource.none;
  }

  static WeatherConsent _consentByName(Object? name) {
    for (final v in WeatherConsent.values) {
      if (v.name == name) return v;
    }
    return WeatherConsent.notAsked;
  }

  static WeatherRefreshInterval _intervalByName(Object? name) {
    for (final v in WeatherRefreshInterval.values) {
      if (v.name == name) return v;
    }
    // 老版本没存过 / 值不合法 → 默认每小时（用户记忆里的那一档）。
    return WeatherRefreshInterval.hour1;
  }

  /// 真的去取一次天气（页面按钮 / 用户选完城市后调用）。
  ///
  /// 返回 null 表示成功；返回字符串表示失败原因（界面直接展示，不吞错）。
  Future<String?> refreshWeather() async {
    final consent = state.settings.consent;
    try {
      WeatherSnapshot snapshot;
      if (consent == WeatherConsent.useLocation) {
        snapshot = await _service.fetchByLocation();
      } else if (consent == WeatherConsent.manualCity) {
        final city = state.settings.manualCity ?? '';
        if (city.trim().isEmpty) return t('还没有填城市');
        snapshot = await _service.fetchByCity(city.trim());
      } else {
        return t('还没选择用定位还是手动城市');
      }
      await applyWeather(snapshot);
      return null;
    } on WeatherException catch (e) {
      AppLog.w('greeting', '取天气失败', detail: e.message);
      return e.message;
    } catch (e) {
      AppLog.w('greeting', '取天气异常', detail: '$e');
      return t('取天气失败：{0}').replaceAll('{0}', '${e}');
    }
  }

  /// 自动更新的核心判断：只在"确实过期"时拉，避免来回切前台就狂发请求。
  ///
  /// 参数 [force]：true 表示不看时间戳（用户刚把周期从"关闭"改成"每小时"）。
  Future<void> ensureFreshWeather({bool force = false}) async {
    final settings = state.settings;
    if (!settings.canFetchWeather) return;
    final interval = settings.weatherRefreshInterval;
    final now = clock.now();
    if (!force &&
        !shouldAutoRefreshWeather(
          cached: settings.cachedWeather,
          interval: interval,
          now: now,
        )) {
      return;
    }
    if (_refreshing) return;
    _refreshing = true;
    final before = settings.cachedWeather?.fetchedAt;
    AppLog.i('weather', '自动更新触发',
        detail: 'now=${now.toIso8601String()} '
            "上次=${before?.toIso8601String() ?? '无'} "
            '周期=${weatherRefreshDuration(interval).inMinutes}分钟 '
            '强制=$force');
    final error = await refreshWeather();
    _refreshing = false;
    _autoRefreshCount++;
    if (error == null) {
      AppLog.i('weather', '自动更新成功',
          detail: '第$_autoRefreshCount次 '
              "新时间=${state.settings.cachedWeather?.fetchedAt.toIso8601String() ?? '无'}");
    } else {
      AppLog.w('weather', '自动更新失败（保留旧数据）', detail: error);
    }
  }

  /// 挂/重挂自动更新心跳（启动读盘后、设置变化、回前台都调它）。
  void _armAutoRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
    final interval = state.settings.weatherRefreshInterval;
    if (interval == WeatherRefreshInterval.off) {
      AppLog.i('weather', '自动更新已关闭（只能手动刷新）');
      return;
    }
    if (!state.settings.canFetchWeather) {
      AppLog.i('weather', '自动更新未启动：还没选定位或城市');
      return;
    }
    _refreshTimer = Timer.periodic(_heartbeat, (_) {
      unawaited(ensureFreshWeather());
    });
    AppLog.i('weather', '自动更新已启动',
        detail: '周期=${weatherRefreshDuration(interval).inMinutes}分钟 '
            '心跳=${_heartbeat.inSeconds}s '
            "上次=${state.settings.cachedWeather?.fetchedAt.toIso8601String() ?? '无'}");
  }

  /// App 回到前台：Android 后台定时器会被挂起，必须在这里补一次。
  Future<void> onAppResumed() async {
    AppLog.i('weather', '回到前台：检查天气是否需要补拉',
        detail:
            "上次=${state.settings.cachedWeather?.fetchedAt.toIso8601String() ?? '无'}");
    _armAutoRefresh();
    await ensureFreshWeather();
  }

  /// 设置自动更新周期（落盘 + 立刻重挂心跳 + 立刻补拉一次）。
  Future<void> setWeatherRefreshInterval(
      WeatherRefreshInterval interval) async {
    final settings = state.settings.copyWith(weatherRefreshInterval: interval);
    state = _compose(settings: settings, now: DateTime.now());
    await _persist();
    _armAutoRefresh();
    if (interval != WeatherRefreshInterval.off) {
      unawaited(ensureFreshWeather(force: true));
    }
  }

  /// 重新计算问候（页面每次进入/亮屏时调用；不需计时器）。
  ///
  /// 参数 [now]：可注入时间，便于测试跨时段行为。
  void refresh({DateTime? now}) {
    state = _compose(settings: state.settings, now: now ?? DateTime.now());
  }

  /// 设置天气授权选择。
  ///
  /// 参数 [consent]：用户选择（useLocation / manualCity / declined）。
  /// 说明：**本方法不弹权限**——若选 useLocation，页面应先调用天气服务请求权限，
  /// 得到结果后再调本方法记录，避免"记录已授权但系统未授权"的不一致。
  Future<void> setConsent(WeatherConsent consent) async {
    final settings = state.settings.copyWith(consent: consent);
    state = _compose(settings: settings, now: DateTime.now());
    await _persist();
    // 授权变化后重新挂心跳（之前没权限时是没挂上的）。
    _armAutoRefresh();
  }

  /// 设置手动城市名。
  Future<void> setManualCity(String city) async {
    final settings = state.settings.copyWith(
      consent: WeatherConsent.manualCity,
      manualCity: city,
    );
    state = _compose(settings: settings, now: DateTime.now());
    await _persist();
    // 首次拿到城市：立刻挂心跳，并按时间戳补拉（老版本这里什么都没做）。
    _armAutoRefresh();
    unawaited(ensureFreshWeather());
  }

  /// 写入一次天气结果（取数仓库/页面拿到快照后回调）。
  Future<void> applyWeather(WeatherSnapshot snapshot) async {
    final settings = state.settings.copyWith(cachedWeather: snapshot);
    state = _compose(settings: settings, now: DateTime.now());
    await _persist();
  }

  /// 打开/关闭问候显示。
  Future<void> setGreetingEnabled(bool enabled) async {
    final settings = state.settings.copyWith(greetingEnabled: enabled);
    state = _compose(settings: settings, now: DateTime.now());
    await _persist();
  }

  /// 打开/关闭表情插槽。
  Future<void> setFaceSlotEnabled(bool enabled) async {
    final settings = state.settings.copyWith(faceSlotEnabled: enabled);
    state = _compose(settings: settings, now: DateTime.now());
    await _persist();
  }

  /// 是否把天气拼进问候语。
  Future<void> setShowWeatherInline(bool show) async {
    final settings = state.settings.copyWith(showWeatherInline: show);
    state = _compose(settings: settings, now: DateTime.now());
    await _persist();
  }

  /// 根据播放状态更新表情（播放中/专注/安静等），不改变问候文本。
  ///
  /// 轮换规则（规格 A3）：以"时段/状态过滤（pick）+ 每小时轮换（nextForHour）"
  /// 两步取表情；lastUsedAssetId 记录上次展示，保证同一小时内不闪变。
  void syncMood(MoodKind mood, {DateTime? now}) {
    final current = now ?? DateTime.now();
    final slot = TimeSlot.fromHour(current.hour);
    state = state.copyWith(
      mood: mood,
      face: _pickFace(slot, mood, current, state.face.assetId),
    );
  }

  /// 统一的表情选择：先按时段/状态过滤候选，再按"每小时换一个"轮换。
  ///
  /// 注意：上一个素材 ID 必须**显式传入**，不得在这里读 `state`——
  /// 本方法会在 Provider build（首次组装状态）期间被调用，此时 state 尚未就绪，
  /// 读了会抛 "uninitialized provider"。
  /// TODO(第四阶段)：lastUsedAssetId 从 GreetingSettings 持久化读回
  /// （初次打开显示上一次用过的），当前内存态每次冷启动从 null 开始。
  FaceExpression _pickFace(
    TimeSlot slot,
    MoodKind mood,
    DateTime now,
    String? lastUsedAssetId,
  ) {
    final filtered = FaceExpressionSlots.pick(slot, mood);
    final rotated = FaceExpressionSlots.nextForHour(
      now.difference(DateTime(2026)).inHours,
      lastUsedAssetId: lastUsedAssetId,
    );
    // 轮换结果不满足当前时段/状态过滤时（如雨天才出伞表情），优先按过滤结果。
    final filteredMatchesContext = filtered.slots.isEmpty ||
        filtered.slots.contains(slot) ||
        filtered.moods.isEmpty ||
        filtered.moods.contains(mood);
    return filteredMatchesContext ? filtered : rotated;
  }

  /// 统一的计算入口：给定设置与时间，产出完整问候状态。
  GreetingStateData _compose({
    required GreetingSettings settings,
    required DateTime now,
  }) {
    final slot = TimeSlot.fromHour(now.hour);
    // 天气过期时仍展示旧数据（并在 UI 标注），但拼句时只按"有数据"处理。
    final weather = settings.cachedWeather;
    final text = GreetingComposer.compose(
      now: now,
      weather: weather,
      settings: settings,
    );
    return GreetingStateData(
      settings: settings,
      greetingText: text,
      staleHint: GreetingComposer.staleHint(weather, now: now),
      slot: slot,
      face: _pickFace(slot, MoodKind.idle, now, null),
      mood: MoodKind.idle,
    );
  }
}

/// 问候 Provider（全 App 唯一）。
final greetingStateProvider =
    NotifierProvider<GreetingController, GreetingStateData>(
        GreetingController.new);
