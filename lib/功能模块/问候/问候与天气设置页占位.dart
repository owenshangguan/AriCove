// 功能模块/问候：天气与问候设置页（v0.10 实装）。
//
// 用户反馈（第十批）："设置页的问候与天气 文案改成天气与问候，点开之后跟用户
// 要定位权限 或者让他输入城市 访问他当地的天气预报 然后把天气预报用 SVG 图标
// 和天气信息打印在这个界面里，而不是做一个白板界面 啥也操作不了。"
//
// 本页现在做的是真事：
//   · 取天气：定位（用户点"用定位"才申请权限）或手输城市，走 Open-Meteo；
//   · 展示：手绘矢量天气图标 + 城市 + 温度 + 天气词 + 更新时间 + 数据来源；
//   · 失败如实说明（没网 / 城市找不到 / 权限被拒），不假装有数据；
//   · 问候开关、把天气拼进问候、表情插槽开关，全部落盘。
//
// 图标为什么自己画：项目不引 SVG 渲染依赖（体积纪律），用 CustomPainter 画
// 等价的可缩放矢量图形，颜色跟随主题，深色/浅色都清楚。

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/页面空壳.dart';
import '../../共用组件/设计令牌.dart';
import '../../数据层/数据模型/问候与天气模型.dart';
import '../../数据层/取数仓库/系统权限.dart';
import '../../状态层/问候状态/问候状态.dart';
import '../../核心层/多语言/多语言服务.dart';

class GreetingSettingsPageStub extends ConsumerStatefulWidget {
  const GreetingSettingsPageStub({super.key});

  @override
  ConsumerState<GreetingSettingsPageStub> createState() =>
      _GreetingSettingsPageState();
}

class _GreetingSettingsPageState
    extends ConsumerState<GreetingSettingsPageStub> {
  final TextEditingController _cityController = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final city = ref.read(greetingStateProvider).settings.manualCity;
      if (city != null) _cityController.text = city;
    });
  }

  @override
  void dispose() {
    _cityController.dispose();
    super.dispose();
  }

  Future<void> _useLocation() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final notifier = ref.read(greetingStateProvider.notifier);
    // 只有用户点了这一下才申请定位权限（"点击才问"原则）。
    final granted = await SystemCapability.requestLocation();
    if (!mounted) return;
    if (!granted) {
      setState(() {
        _busy = false;
        _error = t('定位权限没给：可以改用下面的"手动输入城市"，效果一样');
      });
      return;
    }
    await notifier.setConsent(WeatherConsent.useLocation);
    final error = await notifier.refreshWeather();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  Future<void> _useCity() async {
    final city = _cityController.text.trim();
    if (city.isEmpty) {
      setState(() => _error = t('先输入城市名，例如：杭州'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final notifier = ref.read(greetingStateProvider.notifier);
    await notifier.setManualCity(city);
    final error = await notifier.refreshWeather();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  Future<void> _refresh() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await ref.read(greetingStateProvider.notifier).refreshWeather();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final settings = ref.watch(greetingStateProvider).settings;
    final weather = settings.cachedWeather;
    final now = DateTime.now();

    return PageShell(
      title: t('天气与问候'),
      showBackButton: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.page, 8, AppSpacing.page, 28),
        children: [
          // ── 天气主卡 ──
          SoftCard(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    WeatherGlyph(
                      condition: weather?.condition ?? WeatherCondition.unknown,
                      size: 56,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            weather == null
                                ? t('还没取天气')
                                : '${weather.temperatureC.round()}°C',
                            style: TextStyle(
                              fontSize: 30,
                              height: 1.05,
                              fontWeight: FontWeight.w300,
                              letterSpacing: -0.5,
                              color: scheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            weather == null
                                ? t('选一个方式开始（定位或手输城市）')
                                : t('{0}{1}').replaceAll('{0}', '${GreetingTexts.weatherWords[weather.condition] ?? t('天气')}').replaceAll('{1}', '${weather.cityName == null ? '' : ' · ${weather.cityName}'}'),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: scheme.onSurface.withValues(alpha: 0.6),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_busy)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      IconButton(
                        tooltip: t('刷新天气'),
                        onPressed: _refresh,
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                      ),
                  ],
                ),
                if (weather != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _Meta(
                        icon: Icons.access_time_rounded,
                        text: _relativeTime(weather.fetchedAt),
                      ),
                      const SizedBox(width: 14),
                      _Meta(
                        icon: weather.source == WeatherSource.deviceLocation
                            ? Icons.my_location_rounded
                            : Icons.edit_location_alt_outlined,
                        text: weather.source == WeatherSource.deviceLocation
                            ? t('定位获取')
                            : t('手动城市'),
                      ),
                      if (!weather.isFresh(
                          now: now,
                          maxAge: settings.weatherRefreshInterval ==
                                  WeatherRefreshInterval.off
                              ? const Duration(hours: 1)
                              : weatherRefreshDuration(
                                  settings.weatherRefreshInterval))) ...[
                        const SizedBox(width: 14),
                        _Meta(
                          icon: Icons.history_rounded,
                          text: t('已过自动更新周期'),
                        ),
                      ],
                    ],
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: scheme.error.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.info_outline_rounded,
                            size: 14, color: scheme.error),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _error!,
                            style: TextStyle(
                                fontSize: 11.5,
                                height: 1.5,
                                color: scheme.error),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),

          // ── 两种取天气方式 ──
          SectionHeader(title: t('天气来源')),
          SoftCard(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _useLocation,
                    icon: const Icon(Icons.my_location_rounded, size: 18),
                    label: Text(
                      settings.consent == WeatherConsent.useLocation
                          ? t('重新用定位获取')
                          : t('用定位获取（会申请定位权限）'),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _cityController,
                        style: const TextStyle(fontSize: 13.5),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: t('手动输入城市，如 杭州 / 上海'),
                          hintStyle: TextStyle(
                              fontSize: 12.5,
                              color: scheme.onSurface.withValues(alpha: 0.35)),
                          prefixIcon: Icon(Icons.location_city_rounded,
                              size: 18,
                              color: scheme.onSurface.withValues(alpha: 0.45)),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onSubmitted: (_) => _useCity(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _busy ? null : _useCity,
                      child: Text(t('确定')),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  t('天气来自 Open-Meteo 开放接口（无需账号，只发城市/坐标，不传任何本地数据）。只有你开着自动更新、或手动点刷新时才联网。'),
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.55,
                    color: scheme.onSurface.withValues(alpha: 0.45),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // ── 自动更新（v0.18.12：用户反馈"设了每小时却不自动更新"）──
          SectionHeader(title: t('自动更新天气')),
          SoftCard(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final v in WeatherRefreshInterval.values)
                      ChoiceChip(
                        label: Text(weatherRefreshIntervalLabel(v)),
                        selected: settings.weatherRefreshInterval == v,
                        onSelected: (_) => ref
                            .read(greetingStateProvider.notifier)
                            .setWeatherRefreshInterval(v),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  t('按"上次更新时间"判断：到点、或从后台回到前台时发现已过期，就自动补一次。系统省电限制下后台不保证精确到分钟，但不会长期停在旧数据。'),
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.55,
                    color: scheme.onSurface.withValues(alpha: 0.45),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // ── 出行建议（v0.11.0：问候语全部撤掉，只留能照着做的一句）──
          SectionHeader(title: t('出行建议')),
          SoftCard(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.directions_walk_rounded,
                    size: 20, color: scheme.primary.withValues(alpha: 0.85)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    travelAdviceOf(weather),
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.6,
                      color: scheme.onSurface.withValues(alpha: 0.85),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(
            t('只根据当前天气与温度给一句建议，不做健康或医疗判断。'),
            style: TextStyle(
                fontSize: 10.5,
                height: 1.5,
                color: scheme.onSurface.withValues(alpha: 0.4)),
          ),
        ],
      ),
    );
  }

  String _relativeTime(DateTime at) {
    final diff = DateTime.now().difference(at);
    if (diff.inMinutes < 1) return t('刚刚更新');
    if (diff.inMinutes < 60) return t('{0} 分钟前').replaceAll('{0}', '${diff.inMinutes}');
    if (diff.inHours < 24) return t('{0} 小时前').replaceAll('{0}', '${diff.inHours}');
    return t('{0} 天前').replaceAll('{0}', '${diff.inDays}');
  }
}

class _Meta extends StatelessWidget {
  const _Meta({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: scheme.onSurface.withValues(alpha: 0.4)),
        const SizedBox(width: 3),
        Text(text,
            style: TextStyle(
                fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.45))),
      ],
    );
  }
}

/// 手绘矢量天气图标（不用 SVG 依赖，按条件画太阳/云/雨/雪/雾/风）。
class WeatherGlyph extends StatelessWidget {
  const WeatherGlyph({
    super.key,
    required this.condition,
    this.size = 48,
    required this.color,
  });

  final WeatherCondition condition;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _WeatherPainter(condition: condition, color: color),
      ),
    );
  }
}

class _WeatherPainter extends CustomPainter {
  _WeatherPainter({required this.condition, required this.color});

  final WeatherCondition condition;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.055
      ..strokeCap = StrokeCap.round
      ..color = color;
    final fill = Paint()..color = color.withValues(alpha: 0.14);

    switch (condition) {
      case WeatherCondition.clear:
        _sun(canvas, size, stroke, fill);
      case WeatherCondition.cloudy:
        _sun(canvas, size, stroke, fill, scale: 0.62, dx: -0.16, dy: -0.16);
        _cloud(canvas, size, stroke, fill);
      case WeatherCondition.overcast:
        _cloud(canvas, size, stroke, fill, dy: -0.08);
        _cloud(canvas, size, stroke, fill, scale: 0.7, dx: 0.08, dy: 0.14);
      case WeatherCondition.rain:
        _cloud(canvas, size, stroke, fill, dy: -0.12);
        _drops(canvas, size, stroke);
      case WeatherCondition.snow:
        _cloud(canvas, size, stroke, fill, dy: -0.12);
        _flakes(canvas, size, stroke);
      case WeatherCondition.fog:
        _lines(canvas, size, stroke);
      case WeatherCondition.wind:
        _wind(canvas, size, stroke);
      case WeatherCondition.unknown:
        _question(canvas, size, stroke);
    }
  }

  void _sun(Canvas canvas, Size s, Paint stroke, Paint fill,
      {double scale = 1, double dx = 0, double dy = 0}) {
    final c = Offset(s.width * (0.5 + dx), s.height * (0.5 + dy));
    final r = s.width * 0.18 * scale;
    canvas.drawCircle(c, r, fill);
    canvas.drawCircle(c, r, stroke);
    for (var i = 0; i < 8; i++) {
      final angle = i * math.pi / 4;
      final from = c + Offset(math.cos(angle), math.sin(angle)) * (r * 1.45);
      final to = c + Offset(math.cos(angle), math.sin(angle)) * (r * 1.95);
      canvas.drawLine(from, to, stroke);
    }
  }

  void _cloud(Canvas canvas, Size s, Paint stroke, Paint fill,
      {double scale = 1, double dx = 0, double dy = 0}) {
    final baseY = s.height * (0.64 + dy);
    final w = s.width * 0.62 * scale;
    final h = s.height * 0.26 * scale;
    final left = s.width * (0.5 - 0.31 * scale + dx);
    final path = Path()
      ..moveTo(left, baseY)
      ..arcToPoint(Offset(left + w * 0.24, baseY - h * 1.05),
          radius: Radius.circular(h * 0.62))
      ..arcToPoint(Offset(left + w * 0.64, baseY - h * 1.12),
          radius: Radius.circular(h * 0.86))
      ..arcToPoint(Offset(left + w, baseY),
          radius: Radius.circular(h * 0.68))
      ..close();
    canvas.drawPath(path, fill);
    canvas.drawPath(path, stroke);
  }

  void _drops(Canvas canvas, Size s, Paint stroke) {
    for (var i = 0; i < 3; i++) {
      final x = s.width * (0.34 + i * 0.16);
      final y = s.height * 0.74;
      canvas.drawLine(
          Offset(x, y), Offset(x - s.width * 0.03, y + s.height * 0.14), stroke);
    }
  }

  void _flakes(Canvas canvas, Size s, Paint stroke) {
    for (var i = 0; i < 3; i++) {
      final c = Offset(s.width * (0.34 + i * 0.16), s.height * 0.8);
      final r = s.width * 0.045;
      for (var k = 0; k < 3; k++) {
        final a = k * math.pi / 3;
        canvas.drawLine(
          c - Offset(math.cos(a), math.sin(a)) * r,
          c + Offset(math.cos(a), math.sin(a)) * r,
          stroke,
        );
      }
    }
  }

  void _lines(Canvas canvas, Size s, Paint stroke) {
    for (var i = 0; i < 3; i++) {
      final y = s.height * (0.36 + i * 0.16);
      final w = s.width * (0.62 - i * 0.06);
      final x = s.width * 0.19;
      canvas.drawLine(Offset(x, y), Offset(x + w, y), stroke);
    }
  }

  void _wind(Canvas canvas, Size s, Paint stroke) {
    for (var i = 0; i < 3; i++) {
      final y = s.height * (0.34 + i * 0.17);
      final path = Path()
        ..moveTo(s.width * 0.2, y)
        ..cubicTo(s.width * 0.45, y - s.height * 0.06, s.width * 0.62, y,
            s.width * 0.72, y - s.height * 0.03);
      canvas.drawPath(path, stroke);
    }
  }

  void _question(Canvas canvas, Size s, Paint stroke) {
    final c = Offset(s.width * 0.5, s.height * 0.5);
    canvas.drawCircle(c, s.width * 0.28, stroke);
    final tp = TextPainter(
      text: TextSpan(
        text: '?',
        style: TextStyle(
          fontSize: s.width * 0.34,
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(_WeatherPainter old) =>
      old.condition != condition || old.color != color;
}
