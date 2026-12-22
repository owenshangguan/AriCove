import 'dart:io';
// 框架结构测试（第二阶段补充）：
//   1. 音源配置解析：JSON 可用、YAML/TOML 显式不支持、扩展名推断正确；
//   2. 多平台格式分流：各平台判定符合静态表、软解码格式不会误判为可播；
//   3. JS 源开关二次确认：取消不启用、确认才启用（安全红线）。
//
// 说明：这些测试只验证"结构正确"，不涉及任何功能实现（播放/扫描/联网均未实现）。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:local_music_player/应用根.dart';
import 'package:local_music_player/共用组件/设计令牌.dart';
import 'package:local_music_player/功能模块/设置/设置壳.dart';
import 'package:local_music_player/数据层/格式分流/平台音频格式表.dart';
import 'package:local_music_player/数据层/格式分流/格式分流器.dart';
import 'package:local_music_player/数据层/数据模型/动效视效模型.dart';
import 'package:local_music_player/数据层/数据模型/均衡器模型.dart';
import 'package:local_music_player/数据层/数据模型/播放日常模型.dart';
import 'package:local_music_player/数据层/数据模型/歌曲模型.dart';
import 'package:local_music_player/数据层/数据模型/播放增强模型.dart';
import 'package:local_music_player/数据层/数据模型/番茄钟模型.dart';
import 'package:local_music_player/数据层/数据模型/问候与天气模型.dart';
import 'package:local_music_player/数据层/数据模型/音乐闹钟模型.dart';
import 'package:local_music_player/数据层/数据模型/音源配置模型.dart';
import 'package:local_music_player/核心层/工具/应用日志.dart';
import 'package:local_music_player/核心层/工具/更新检查接口.dart';
import 'package:local_music_player/核心层/工具/错误上报接口.dart';
import 'package:local_music_player/数据层/取数仓库/输出设备与远期模块占位.dart';
import 'package:local_music_player/数据层/取数仓库/外观资源仓库.dart';
import 'package:local_music_player/数据层/取数仓库/问候与天气服务.dart';
import 'package:local_music_player/状态层/播放器状态/播放器状态.dart';
import 'package:local_music_player/状态层/歌曲列表状态/歌单状态.dart';
import 'package:local_music_player/核心层/工具/动态取色.dart';
import 'package:local_music_player/数据层/取数仓库/本地扫描服务.dart';
import 'package:local_music_player/核心层/本地存储/本地文件存储.dart';
import 'package:local_music_player/核心层/多语言/多语言服务.dart';
import 'package:local_music_player/核心层/多语言/多语言状态.dart';
import 'package:local_music_player/共用组件/光斑层.dart';
import 'package:local_music_player/核心层/工具/对比色工具.dart' show contrastRatio;
import 'package:local_music_player/数据层/取数仓库/音效链/音效节点接口.dart';
import 'package:local_music_player/数据层/取数仓库/源配置解析器.dart';
import 'package:local_music_player/状态层/闹钟番茄状态/闹钟番茄状态.dart';

/// 测试语言钉死为简体中文：测试环境系统 locale 是 en_US，
/// "跟随系统"默认模式会把界面解析成英语，中文断言会失败。
class ZhHansLanguageController extends LanguageController {
  @override
  Future<void> restore() async {
    state = const LanguageSetting(followSystem: false, manual: AppLanguage.zhHans);
    await I18n.load(AppLanguage.zhHans);
  }
}


/// 设置页内部的滚动区域（Listview 懒构建，视口外条目不在树中）。
Finder _settingsScrollable() => find.descendant(
      of: find.byType(SettingsPageShell),
      matching: find.byType(Scrollable),
    );

/// 打开设置页（新导航：点顶栏三点 → 竖条菜单 → 设置）。
Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(find.byIcon(AppIcons.more).first);
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('设置'));
  await tester.pumpAndSettle();
}

void main() {
  group('音源配置解析（JSON / YAML / TOML）', () {
    test('JSON 配置能解析为统一契约，字段映射正确', () {
      const raw = '''
      {
        "contractVersion": "1.0",
        "sourceName": "我的静态源",
        "sourceUrl": "https://example.invalid/config",
        "kind": "staticConfig",
        "format": "json",
        "origin": "remoteUrl"
      }
      ''';

      final contract = SourceConfigParserRegistry.instance
          .parse(raw, SourceFormat.json);

      expect(contract.contractVersion, '1.0');
      expect(contract.sourceName, '我的静态源');
      expect(contract.sourceUrl, 'https://example.invalid/config');
      expect(contract.kind, SourceKind.staticConfig);
      expect(contract.format, SourceFormat.json);
      expect(contract.origin, ImportOrigin.remoteUrl);
    });

    test('JSON 缺必需字段时抛出明确错误，不返回空配置', () {
      const raw = '{"contractVersion": "1.0"}';
      expect(
        () => SourceConfigParserRegistry.instance
            .parse(raw, SourceFormat.json),
        throwsA(isA<SourceConfigParseException>()),
      );
    });

    test('YAML / TOML 第六批起支持真解析（合法输入不再抛 UnsupportedFormatError）', () {
      // YAML：合法配置解析为统一契约，不抛 UnsupportedFormatError。
      final yaml = SourceConfigParserRegistry.instance
          .parse('name: 测试源\nurl: https://a.com', SourceFormat.yaml);
      expect(yaml.sourceName, '测试源');
      expect(yaml.sourceUrl, 'https://a.com');
      // TOML：同上。
      final toml = SourceConfigParserRegistry.instance
          .parse('name = "TOML源"\nurl = "https://t.com"', SourceFormat.toml);
      expect(toml.sourceName, 'TOML源');
      expect(toml.sourceUrl, 'https://t.com');
    });

    test('按扩展名推断格式，未知扩展名返回 null', () {
      final registry = SourceConfigParserRegistry.instance;
      expect(registry.formatFromExtension('a/b/c.json'), SourceFormat.json);
      expect(registry.formatFromExtension('a/b/c.YAML'), SourceFormat.yaml);
      expect(registry.formatFromExtension('a/b/c.yml'), SourceFormat.yaml);
      expect(registry.formatFromExtension('a/b/c.toml'), SourceFormat.toml);
      expect(registry.formatFromExtension('a/b/c.txt'), isNull);
      expect(registry.formatFromExtension('noext'), isNull);
    });
  });

  group('多平台格式分流', () {
    test('Android：FLAC 原生可播，WMA 不支持（不误判）', () {
      const router = FormatRouter(platformKey: PlatformKeys.android);
      expect(router.canPlayPath('/m/a.flac'), isTrue);
      expect(router.decideByPath('/m/a.wma').support, FormatSupport.unsupported);
    });

    test('iOS：WAV 可播，OGG 不支持', () {
      const router = FormatRouter(platformKey: PlatformKeys.ios);
      expect(router.canPlayPath('/m/a.wav'), isTrue);
      expect(router.decideByPath('/m/a.ogg').support, FormatSupport.unsupported);
    });

    test('Windows：WMA 原生可播；Linux：OGG 可播', () {
      const windows = FormatRouter(platformKey: PlatformKeys.windows);
      const linux = FormatRouter(platformKey: PlatformKeys.linux);
      expect(windows.canPlayPath('/m/a.wma'), isTrue);
      expect(linux.canPlayPath('/m/a.ogg'), isTrue);
    });

    test('APE / DSD 等需软解码格式：本阶段一律不可播', () {
      const router = FormatRouter(platformKey: PlatformKeys.android);
      expect(
        router.decideByPath('/m/a.ape').support,
        FormatSupport.needsSoftDecoder,
      );
      expect(
        router.decideByPath('/m/a.dsf').support,
        FormatSupport.needsSoftDecoder,
      );
      // 未注册软解码器时不可播，且给出可读提示。
      expect(router.canPlayPath('/m/a.ape'), isFalse);
      expect(router.decideByPath('/m/a.ape').message, isNotEmpty);
    });

    test('未知扩展名：返回不可播并提示，不抛异常', () {
      const router = FormatRouter(platformKey: PlatformKeys.android);
      final decision = router.decideByPath('/m/readme.txt');
      expect(decision.support, FormatSupport.unsupported);
      expect(decision.format, isNull);
      expect(decision.message, isNotEmpty);
    });
  });

  group('JS 双开关（第十一批：JS 源默认关，沙箱默认开，关沙箱需三次确认）', () {
    testWidgets('JS 源默认关；打开走一次确认；关沙箱要连点三次，取消即保持开启',
        (tester) async {
      DriftingLightSpots.debugStaticMode = true; // 光斑层测试静态模式
      await tester.pumpWidget(ProviderScope(
    overrides: [languageSettingProvider.overrideWith(ZhHansLanguageController.new)],
    child: const MusicAppRoot(),
  ));
      await tester.pumpAndSettle();

      await _openSettings(tester);
      // 第十一批用户原话："js源是否开启的开关 保持默认关闭……
      // 我说默认开启的是 JS沙箱，JS 沙箱单独做一个开关 关闭只能三次确认"。
      final jsSourceFinder = find.descendant(
        of: find.widgetWithText(
            SwitchListTile, 'JS 音源（运行你导入的 .js 脚本）'),
        matching: find.byType(Switch),
      );
      final sandboxFinder = find.descendant(
        of: find.widgetWithText(
            SwitchListTile, 'JS 沙箱（脚本运行环境）'),
        matching: find.byType(Switch),
      );
      await tester.scrollUntilVisible(
        find.text('JS 音源（运行你导入的 .js 脚本）'),
        300,
        scrollable: _settingsScrollable().first,
      );
      await tester.pumpAndSettle();

      expect(tester.widget<Switch>(jsSourceFinder).value, isFalse);
      expect(tester.widget<Switch>(sandboxFinder).value, isTrue);

      // ① 打开 JS 源：一次风险确认即可（三次确认是关沙箱的专属）。
      await tester.tap(jsSourceFinder);
      await tester.pumpAndSettle();
      await tester.tap(find.text('先不开'));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(jsSourceFinder).value, isFalse);

      await tester.tap(jsSourceFinder);
      await tester.pumpAndSettle();
      await tester.tap(find.text('我了解，打开'));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(jsSourceFinder).value, isTrue);

      // ② 关沙箱 → 第 1/3 步确认；这步点"保持开启"：开关必须还是开的。
      await tester.scrollUntilVisible(
        find.text('JS 沙箱（脚本运行环境）'),
        200,
        scrollable: _settingsScrollable().first,
      );
      await tester.pumpAndSettle();
      await tester.tap(sandboxFinder);
      await tester.pumpAndSettle();
      expect(find.textContaining('1/3'), findsOneWidget);
      await tester.tap(find.text('保持开启'));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(sandboxFinder).value, isTrue);

      // ③ 再来一次，连过三步才真正关闭。
      await tester.tap(sandboxFinder);
      await tester.pumpAndSettle();
      await tester.tap(find.text('我知道了，继续'));
      await tester.pumpAndSettle();
      expect(find.textContaining('2/3'), findsOneWidget);
      await tester.tap(find.text('仍然要关闭'));
      await tester.pumpAndSettle();
      expect(find.textContaining('3/3'), findsOneWidget);
      await tester.tap(find.text('确认关闭'));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(sandboxFinder).value, isFalse);

      // ④ 沙箱关了之后，重新打开 JS 源会先弹"去打开沙箱"，随后仍要一次确认。
      // （JS 源此刻是开着的，先点一下关掉，回到"打开"路径。）
      await tester.scrollUntilVisible(
        find.text('JS 音源（运行你导入的 .js 脚本）'),
        200,
        scrollable: _settingsScrollable().first,
      );
      await tester.pumpAndSettle();
      await tester.tap(jsSourceFinder); // 关
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(jsSourceFinder).value, isFalse);
      await tester.tap(jsSourceFinder); // 再开 → 应先弹沙箱提示
      await tester.pumpAndSettle();
      expect(find.text('JS 沙箱当前是关闭的'), findsOneWidget);
      await tester.tap(find.text('去打开沙箱'));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(sandboxFinder).value, isTrue);

      // 收尾：把 fake time 推过应用根的 6 秒延迟自检 Timer，
      // 否则 teardown 会报"A Timer is still pending"。
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    });
  });

  group('十二段均衡器（数据模型）', () {
    test('固定 12 段，ISO 倍频程频段与 ±15dB 范围（规格十一）', () {
      expect(EqBands.count, 12);
      expect(EqBands.all.length, 12);
      // ISO 标准中心频率：31/62/125/250/500/1k/2k/4k/8k/16k + 1/3 倍频程补足（25、20k）
      final centers = EqBands.all.map((b) => b.centerHz).toList();
      expect(centers, <double>[25, 31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000, 20000]);
      // 每段增益范围 ±15dB（规格），默认 0
      expect(EqBands.all.every((b) => b.minGainDb == -15.0), isTrue);
      expect(EqBands.all.every((b) => b.maxGainDb == 15.0), isTrue);
      expect(EqBands.all.every((b) => b.defaultGainDb == 0.0), isTrue);
      // 频段调整必须升布局版本（旧配置迁移）
      expect(EqBands.layoutVersion, '1.1');
      // 12 个频段参数 + 1 个预增益
      final spec =
          EffectNodeSpecs.specFor(EffectNodeType.multiBandEqualizer)!;
      expect(spec.parameters.length, 13);
      expect(
        spec.parameters.where((p) => p.key.startsWith('band')).length,
        12,
      );
      // 参数范围必须与频段定义一致（避免 UI 与引擎用两套数字）
      expect(spec.parameters[1].min, EqBands.all.first.minGainDb);
      expect(spec.parameters[1].max, EqBands.all.first.maxGainDb);
    });

    test('增益写入会被夹紧，越界索引被忽略', () {
      const flat = EqSettings();
      expect(flat.effectiveGains.length, 12);
      expect(flat.effectiveGains.every((g) => g == 0), isTrue);

      final boosted = flat.withBandGain(0, 99);
      expect(boosted.effectiveGains.first, EqBands.all.first.maxGainDb);

      // 越界索引返回原设置（不崩溃、不越界）
      expect(flat.withBandGain(-1, 5).effectiveGains.first, 0);
      expect(flat.withBandGain(12, 5).effectiveGains.first, 0);
    });

    test('内置预设清单可生成，应用后写入曲线与选中态', () {
      final presets = EqBuiltInPresets.build();
      expect(presets.length, EqBuiltInPresets.names.length);
      expect(presets.every((p) => p.isBuiltIn), isTrue);

      final applied = const EqSettings().applyPreset(presets.first);
      expect(applied.activePresetId, presets.first.presetId);
      expect(applied.effectiveGains.length, 12);
    });
  });

  group('音效节点平台能力', () {
    test('mpv 后端：全部节点全平台可用（真滤镜，无假开关）', () {
      // v0.13.0：播放内核换成 libmpv（FFmpeg lavfi 滤镜链），just_audio 时代
      // "只有 Android 能挂 EQ" 的限制消失——每个节点都是真滤镜，
      // 任何平台不再有"标着支持却打不开"的假开关，也不再置灰。
      for (final platform in const ['android', 'ios', 'macos', 'windows', 'linux']) {
        for (final type in EffectNodeType.values) {
          expect(
            EffectNodePlatformSupport.isSupported(platform, type),
            isTrue,
            reason: '$platform 应支持 ${type.name}',
          );
        }
      }
      // 兜底提示仍然可用（未知平台走置灰分支）。
      expect(
        EffectNodePlatformSupport.unsupportedNote(EffectNodeType.stereo3D),
        isNotEmpty,
      );
    });

    test('新增节点类型都有参数规格（无遗漏分支）', () {
      for (final type in EffectNodeType.values) {
        expect(EffectNodeSpecs.specFor(type), isNotNull);
        expect(EffectNodeSpecs.specFor(type)!.parameters, isNotEmpty);
      }
    });
  });

  group('音乐闹钟（下次触发计算）', () {
    test('一次性闹钟：当天时刻已过则不再触发', () {
      final alarm = MusicAlarm(
        alarmId: 'a1',
        hour: 7,
        minute: 0,
        repeat: AlarmRepeat(kind: AlarmRepeatKind.once),
      );
      final result = nextTriggerFor(alarm, DateTime(2026, 11, 24, 8, 0));
      expect(result, isNull);
    });

    test('工作日闹钟：周五晚上之后的下一次是周一早上', () {
      final alarm = MusicAlarm(
        alarmId: 'a2',
        hour: 8,
        minute: 0,
        repeat: AlarmRepeat(kind: AlarmRepeatKind.workdays),
      );
      // 2026-11-27 是周五
      final result = nextTriggerFor(alarm, DateTime(2026, 11, 27, 20, 0));
      expect(result, isNotNull);
      expect(result!.weekday, DateTime.monday);
      expect(result.day, 30);
      expect(result.hour, 8);
    });

    test('自定义周几：只命中选中的星期', () {
      final alarm = MusicAlarm(
        alarmId: 'a3',
        hour: 9,
        minute: 30,
        repeat: AlarmRepeat(
          kind: AlarmRepeatKind.custom,
          customDays: <int>{3, 6},
        ),
      );
      // 2026-11-24 是周二；下一次应为周三 9:30
      final result = nextTriggerFor(alarm, DateTime(2026, 11, 24, 10, 0));
      expect(result, isNotNull);
      expect(result!.weekday, DateTime.wednesday);
      expect(result.hour, 9);
      expect(result.minute, 30);
    });
  });

  group('问候、时段与表情', () {
    test('时段划分覆盖全天（规格 A1 固定划分），跨零点正确', () {
      // 6-8 清晨 / 8-10 早上 / 10-14 中午 / 14-17 下午 / 17-20 傍晚 / 20-24 晚上 / 0-6 夜深
      expect(TimeSlot.fromHour(6), TimeSlot.earlyMorning);
      expect(TimeSlot.fromHour(7), TimeSlot.earlyMorning);
      expect(TimeSlot.fromHour(8), TimeSlot.morning);
      expect(TimeSlot.fromHour(9), TimeSlot.morning);
      expect(TimeSlot.fromHour(10), TimeSlot.noon);
      expect(TimeSlot.fromHour(13), TimeSlot.noon);
      expect(TimeSlot.fromHour(14), TimeSlot.afternoon);
      expect(TimeSlot.fromHour(16), TimeSlot.afternoon);
      expect(TimeSlot.fromHour(17), TimeSlot.evening);
      expect(TimeSlot.fromHour(19), TimeSlot.evening);
      expect(TimeSlot.fromHour(20), TimeSlot.night);
      expect(TimeSlot.fromHour(23), TimeSlot.night);
      expect(TimeSlot.fromHour(0), TimeSlot.lateNight);
      expect(TimeSlot.fromHour(4), TimeSlot.lateNight);
      expect(TimeSlot.fromHour(5), TimeSlot.lateNight);
      // 全天 24 小时都必须命中某个时段
      for (var h = 0; h < 24; h++) {
        expect(() => TimeSlot.fromHour(h), returnsNormally);
      }
    });

    test('天气拼进问候语；关闭问候时返回空串', () {
      final now = DateTime(2026, 11, 24, 8, 0);
      final weather = WeatherSnapshot(
        condition: WeatherCondition.clear,
        temperatureC: 22,
        source: WeatherSource.manualCity,
        fetchedAt: now,
        cityName: '示例城市',
      );

      final text = GreetingComposer.compose(
        now: now,
        weather: weather,
        settings: const GreetingSettings(consent: WeatherConsent.manualCity),
      );
      expect(text, contains('晴'));
      expect(text, contains('22°C'));

      final empty = GreetingComposer.compose(
        now: now,
        weather: weather,
        settings: const GreetingSettings(greetingEnabled: false),
      );
      expect(empty, isEmpty);
    });

    test('天气缓存 1 小时内新鲜，超过后过期（规格 A2：每小时自动刷新）', () {
      final weather = WeatherSnapshot(
        condition: WeatherCondition.rain,
        temperatureC: 18,
        source: WeatherSource.deviceLocation,
        fetchedAt: DateTime(2026, 11, 24, 8, 0),
      );
      expect(
        weather.isFresh(now: DateTime(2026, 11, 24, 8, 10)),
        isTrue,
      );
      // 整 1 小时（isFresh 用 <= 判定）：仍算新鲜，下一次自动刷新紧随其后
      expect(
        weather.isFresh(now: DateTime(2026, 11, 24, 9, 0)),
        isTrue,
      );
      expect(
        weather.isFresh(now: DateTime(2026, 11, 24, 9, 1)),
        isFalse,
      );
    });

    test('表情插槽按时段/状态可选，且为手绘资源标识（非 Emoji）', () {
      final face = FaceExpressionSlots.pick(TimeSlot.lateNight, MoodKind.calm);
      expect(face.assetId, isNotEmpty);
      expect(face.assetId.startsWith('face_'), isTrue);
    });

    test('表情按小时轮换：同小时结果一致、跨小时可换、不与上一个相同', () {
      // 同一小时内重复调用 → 同一结果（不在一小时内频繁跳变）
      final a = FaceExpressionSlots.nextForHour(100);
      final b = FaceExpressionSlots.nextForHour(100);
      expect(a.assetId, b.assetId);

      // 与"上一个"不同的保证：清单 > 1 条时，绝不返回 lastUsedAssetId
      final last = FaceExpressionSlots.all.first;
      for (var hour = 0; hour < 48; hour++) {
        final next = FaceExpressionSlots.nextForHour(
          hour,
          lastUsedAssetId: last.assetId,
        );
        expect(next.assetId, isNot(last.assetId));
      }

      // 首次使用（无记录）→ 直接给一个有效素材
      final first = FaceExpressionSlots.nextForHour(7);
      expect(first.assetId, isNotEmpty);
    });
  });

  group('光斑与动效（结构参数）', () {
    test('光斑布局：数量正确、坐标在屏内、同种子结果一致', () {
      const config = AmbientSpotConfig(spotCount: 5);
      final first = AmbientSpotLayout.build(config, null);
      final second = AmbientSpotLayout.build(config, null);

      expect(first.length, 5);
      for (var i = 0; i < first.length; i++) {
        expect(first[i].centerXRatio, inInclusiveRange(0.0, 1.0));
        expect(first[i].centerYRatio, inInclusiveRange(0.0, 1.0));
        expect(first[i].radiusRatio,
            inInclusiveRange(config.minRadiusRatio, config.maxRadiusRatio));
        // 固定种子 → 布局稳定（不会每次重建都乱跳）
        expect(first[i].centerXRatio, second[i].centerXRatio);
        expect(first[i].centerYRatio, second[i].centerYRatio);
      }
    });

    test('毛玻璃不透明度 >30% 才显示光斑', () {
      const config = AmbientSpotConfig();
      expect(config.shouldRender(0.30), isFalse);
      expect(config.shouldRender(0.31), isTrue);
      expect(config.shouldRender(0.0), isFalse);
    });

    test('动效级别：关闭时不播任何动画，减弱时只播必要动画', () {
      const off = MotionSettings(level: MotionLevel.off);
      expect(off.shouldAnimate(true), isFalse);
      expect(off.shouldAnimate(true, essential: true), isFalse);

      const reduced = MotionSettings(level: MotionLevel.reduced);
      expect(reduced.shouldAnimate(true), isFalse);
      expect(reduced.shouldAnimate(true, essential: true), isTrue);

      const full = MotionSettings(level: MotionLevel.full);
      expect(full.shouldAnimate(true), isTrue);
    });

    test('沉浸式歌词：默认隐藏控件，点按往返切换', () {
      var state = const ImmersiveLyricsState();
      expect(state.isControlsVisible, isFalse);
      state = state.toggled();
      expect(state.isControlsVisible, isTrue);
      state = state.toggled();
      expect(state.isControlsVisible, isFalse);
    });
  });

  group('防烧屏（静置微漂 + 反色轮换，十二·补 D17）', () {
    test('默认开启：静置 10 分钟、幅度 ±2px、周期 45 秒、反色默认开', () {
      const config = BurnInGuardConfig();
      expect(config.enabled, isTrue);
      expect(config.keepWhenMotionOff, isTrue);
      expect(config.idleTriggerSeconds, 600); // 规格 D17：静置 10 分钟触发
      expect(config.driftAmplitudePx, 2.0);
      expect(config.driftPeriodSeconds, 45);
      expect(config.invertRotationEnabled, isTrue);
      expect(config.invertRotationMinutes, 30);
      expect(config.invertSafeContrastRatio, 4.5); // WCAG AA
    });

    test('反色安全对比度判断：低于下限不通过', () {
      const config = BurnInGuardConfig();
      expect(config.isInvertContrastSafe(4.5), isTrue);
      expect(config.isInvertContrastSafe(4.6), isTrue);
      expect(config.isInvertContrastSafe(4.4), isFalse);
      expect(config.isInvertContrastSafe(2.0), isFalse);
      // 参数本身不允许低于硬下限 3.0
      expect(
        const BurnInGuardConfig(invertSafeContrastRatio: 2.0)
            .sanitized()
            .invertSafeContrastRatio,
        BurnInGuardConfig.minSafeContrastRatio,
      );
    });

    test('未达静置阈值不偏移；达到阈值后偏移落在 ±幅度内', () {
      const config = BurnInGuardConfig();

      // 差 1 毫秒 → 仍算"用户在场"，必须零偏移（否则阅读时会觉得界面在飘）
      expect(config.driftFor(const Duration(seconds: 599)).isZero, isTrue);
      expect(
        config.driftFor(const Duration(milliseconds: 599999)).isZero,
        isTrue,
      );

      // 到达阈值：相位从 0 开始（dx=0，dy 由相位差决定，不为零）
      final atThreshold = config.driftFor(const Duration(seconds: 600));
      expect(atThreshold.dx, closeTo(0, 1e-9));
      expect(atThreshold.dy, closeTo(2.0 * 0.8660254037844386, 1e-6));

      // 长时间采样：两轴都不得超过幅度（不越界、不抖动）
      for (var sec = 600; sec <= 2400; sec += 7) {
        final drift = config.driftFor(Duration(seconds: sec));
        expect(drift.dx.abs(), lessThanOrEqualTo(config.driftAmplitudePx + 1e-9));
        expect(drift.dy.abs(), lessThanOrEqualTo(config.driftAmplitudePx + 1e-9));
      }
    });

    test('轨迹不重复：不同时刻位置不同，同输入必得同输出', () {
      const config = BurnInGuardConfig();
      // 默认阈值 600s：必须取静置之后的时刻才有位移
      final a = config.driftFor(const Duration(seconds: 660));
      final b = config.driftFor(const Duration(seconds: 670));
      final c = config.driftFor(const Duration(seconds: 660));

      expect(a.dx == b.dx && a.dy == b.dy, isFalse);
      expect(a.dx, c.dx);
      expect(a.dy, c.dy);
    });

    test('动效总开关关闭时：默认仍保留微漂，显式关掉才停', () {
      const keep = BurnInGuardConfig();
      expect(keep.shouldRun(MotionLevel.off), isTrue);
      expect(keep.shouldRun(MotionLevel.reduced), isTrue);

      const noKeep =
          BurnInGuardConfig(keepWhenMotionOff: false);
      expect(noKeep.shouldRun(MotionLevel.off), isFalse);

      const disabled = BurnInGuardConfig(enabled: false);
      expect(disabled.shouldRun(MotionLevel.full), isFalse);
      expect(disabled.driftFor(const Duration(hours: 1)).isZero, isTrue);
    });

    test('越界参数被夹紧到合法范围（不出现负数幅度/0 周期/过频反色）', () {
      const wild = BurnInGuardConfig(
        idleTriggerSeconds: 1,
        driftAmplitudePx: 99,
        driftPeriodSeconds: 1,
        invertRotationMinutes: 1,
      );
      final fixed = wild.sanitized();
      expect(fixed.idleTriggerSeconds, BurnInGuardConfig.minIdleSeconds);
      expect(fixed.driftAmplitudePx, BurnInGuardConfig.maxAmplitudePx);
      expect(fixed.driftPeriodSeconds, BurnInGuardConfig.minPeriodSeconds);
      expect(fixed.invertRotationMinutes,
          BurnInGuardConfig.minInvertRotationMinutes);

      const tiny = BurnInGuardConfig(driftAmplitudePx: -5);
      expect(tiny.sanitized().driftAmplitudePx,
          BurnInGuardConfig.minAmplitudePx);
    });
  });

  group('日常播放与曲库结构', () {
    test('播放模式为规格要求的四种（随机=不重复随机）', () {
      expect(PlayMode.values.length, 4);
      expect(PlayMode.values, containsAll(<PlayMode>[
        PlayMode.sequential,
        PlayMode.singleLoop,
        PlayMode.listLoop,
        PlayMode.shuffle,
      ]));
      // 不再单列"随机不重复"模式：随机本身即不重复（避开最近 10 首）
      expect(ShufflePolicy.avoidRecentCount, 10);
    });

    test('队列：下一首播放插到当前曲目之后；播完默认停止保留', () {
      expect(QueueOps.playNextIndex(currentIndex: 2, queueLength: 10), 3);
      expect(QueueOps.playNextIndex(currentIndex: 0, queueLength: 1), 1);
      expect(QueueOps.playNextIndex(currentIndex: 9, queueLength: 10), 10);
      expect(QueueOps.playNextIndex(currentIndex: 0, queueLength: 0), 0);
      // 快照默认策略：停止并保留
      final snapshot = QueueSnapshot(
        songIds: const <String>['a'],
        currentIndex: 0,
        positionMs: 0,
        savedAt: DateTime(2026, 11, 24),
      );
      expect(snapshot.endPolicy, QueueEndPolicy.stopAndKeep);
    });

    test('倍速与逐歌记忆：越界夹紧、接近曲尾判定', () {
      const speed = PlaybackSpeedConfig();
      expect(speed.safeSpeed, 1.0);
      expect(speed.withSpeed(0.3).safeSpeed, 0.5);
      expect(speed.withSpeed(2.5).safeSpeed, 2.0);

      final memo = SongProgressMemo(
        songId: 's1',
        positionMs: 100000,
        updatedAt: DateTime(2026, 11, 24),
      );
      expect(memo.isNearEnd(null), isFalse);
      expect(
        memo.isNearEnd(const Duration(milliseconds: 100000 + 9000)),
        isTrue,
      );
      expect(
        memo.isNearEnd(const Duration(milliseconds: 100000 + 60000)),
        isFalse,
      );
    });

    test('歌曲标记：收藏与喜欢独立；不再播放/纯音乐可标记', () {
      const mark = SongMark(songId: 's1');
      expect(mark.favorited, isFalse);
      expect(mark.liked, isFalse);
      final liked = mark.copyWith(liked: true);
      expect(liked.liked, isTrue);
      expect(liked.favorited, isFalse); // 独立状态，不联动
      final skipped = mark.copyWith(skipForever: true, pureMusic: true);
      expect(skipped.skipForever, isTrue);
      expect(skipped.pureMusic, isTrue);
    });

    test('扫描归类：按格式扫描不跳过格式；过大/过小进录音归档区', () {
      const settings = ScanSettings();
      // 按格式扫描：收一切格式（跳过开关不生效）
      expect(settings.scanByFormat, isFalse);
      expect(settings.skipUnsupportedFormats, isTrue);
      expect(settings.backgroundScan, isTrue);

      // 过大 → 归档区；正常 → 曲库
      expect(
        settings.classifyBySizeBytes(101 * 1024 * 1024),
        ScanBucket.recordingsAndOthers,
      );
      expect(
        settings.classifyBySizeBytes(50 * 1024 * 1024),
        ScanBucket.normalLibrary,
      );
      // 过小（低于最短时长）→ 归档区
      expect(
        settings.classifyByDuration(const Duration(seconds: 2)),
        ScanBucket.recordingsAndOthers,
      );
      expect(
        settings.classifyByDuration(const Duration(minutes: 3)),
        ScanBucket.normalLibrary,
      );
    });

    test('扫描设置会跳过排除目录与隐藏目录', () {
      const settings = ScanSettings(
        excludeDirectories: <String>['/storage/music/cache'],
      );
      expect(settings.shouldSkipPath('/storage/music/cache/a.mp3'), isTrue);
      expect(settings.shouldSkipPath('/storage/music/.thumbnails/a.mp3'), isTrue);
      expect(settings.shouldSkipPath('/storage/music/song.mp3'), isFalse);
    });

    test('队列快照：空队列不可恢复，位置换算正确', () {
      final snapshot = QueueSnapshot(
        songIds: const <String>['s1', 's2'],
        currentIndex: 1,
        positionMs: 90000,
        savedAt: DateTime(2026, 11, 24),
      );
      expect(snapshot.isRestorable, isTrue);
      expect(snapshot.position, const Duration(milliseconds: 90000));

      final empty = QueueSnapshot(
        songIds: const <String>[],
        currentIndex: 0,
        positionMs: 0,
        savedAt: DateTime(2026, 11, 24),
      );
      expect(empty.isRestorable, isFalse);
    });
  });

  group('闹钟与番茄钟（最终修整参数）', () {
    test('闹钟：贪睡 2 次 / 独立音量 / 响铃 1 分钟停 / 3 分钟后再响一次', () {
      final alarm = MusicAlarm(alarmId: 'a', hour: 7, minute: 0);
      expect(alarm.snoozeTimes, 2);
      expect(alarm.volumePercent, 70);
      expect(alarm.safeVolumePercent, 70);
      expect(alarm.interruptsPlayback, isTrue);
      expect(alarm.ringStopSeconds, 60);
      expect(alarm.reRingAfterSeconds, 180);

      // 音量越界夹紧
      expect(MusicAlarm(alarmId: 'a', hour: 7, minute: 0, volumePercent: 150)
          .safeVolumePercent, 100);
    });

    test('番茄钟：工作最长 300 分钟；长休息默认开；提示方式默认同时', () {
      const config = PomodoroConfig();
      expect(config.workMinutes, 25);
      expect(PomodoroConfig.maxWorkMinutes, 300);
      expect(config.longBreakEnabled, isTrue);
      expect(config.promptStyle, CompletionPromptStyle.both);
      expect(config.interruptPlayback, isTrue);
      expect(config.autoResumeAfterPrompt, isFalse); // 提示后不自动恢复
      expect(config.fallbackColorArgb, isNotNull); // 无播放兜底色

      // 越上限夹紧
      const long_ = PomodoroConfig(workMinutes: 500);
      expect(long_.safeWorkMinutes, 300);
      expect(long_.isWorkMinutesOverLimit, isTrue);

      // 长休息开关生效：关掉后永不进长休息
      const noLong = PomodoroConfig(longBreakEnabled: false, longBreakEvery: 1);
      expect(noLong.shouldTakeLongBreak(1), isFalse);
      expect(noLong.shouldTakeLongBreak(4), isFalse);
      const withLong = PomodoroConfig(longBreakEnabled: true, longBreakEvery: 4);
      expect(withLong.shouldTakeLongBreak(4), isTrue);
      expect(withLong.shouldTakeLongBreak(3), isFalse);
    });
  });

  group('歌词增强（逐词/翻译/罗马音/偏移，规格 D6）', () {
    test('KRC/YRC 支持逐词；LRC 不支持；逐字填充进度夹在 0–1', () {
      const word = LyricWord(
        text: 'hello',
        start: Duration(seconds: 10),
        end: Duration(seconds: 12),
      );
      expect(word.fillRatioAt(const Duration(seconds: 9)), 0.0);
      expect(word.fillRatioAt(const Duration(seconds: 11)), closeTo(0.5, 1e-9));
      expect(word.fillRatioAt(const Duration(seconds: 13)), 1.0);

      const krc = LyricsTimeline(
        lines: <LyricLine>[],
        format: LyricsFormatKind.krc,
      );
      expect(krc.supportsWordByWord, isTrue);
      const lrc = LyricsTimeline(lines: <LyricLine>[]);
      expect(lrc.supportsWordByWord, isFalse);
    });

    test('整体时间偏移：正值推后、负值提前、单行不为负', () {
      const base = LyricsTimeline(
        lines: <LyricLine>[
          LyricLine(
            start: Duration(milliseconds: 500),
            end: Duration(milliseconds: 1500),
            text: '行',
            translation: 'line',
            romaji: 'gyou',
          ),
        ],
      );
      final shifted = base.withOffsetMs(300);
      expect(shifted.offsetMs, 300);
      expect(shifted.lines.first.start, const Duration(milliseconds: 800));
      expect(shifted.lines.first.translation, 'line');
      expect(shifted.lines.first.romaji, 'gyou');

      final earlier = base.withOffsetMs(-800);
      // 单行不为负：钳到零
      expect(
        earlier.lines.first.start.inMilliseconds,
        greaterThanOrEqualTo(0),
      );
    });
  });

  group('本地日志 / 崩溃上报 / 更新检查（规格十七·补）', () {
    test('日志分级过滤与导出；缓冲有上限', () {
      AppLog.clearBuffer();
      AppLog.minLevel = AppLogLevel.info;
      AppLog.d('t', '调试不应记录');
      AppLog.i('t', '信息');
      AppLog.w('t', '警告', detail: '详情');
      AppLog.e('t', '错误');

      final text = AppLog.exportText();
      expect(text.contains('信息'), isTrue);
      expect(text.contains('警告'), isTrue);
      expect(text.contains('详情'), isTrue);
      expect(text.contains('错误'), isTrue);
      expect(text.contains('调试不应记录'), isFalse);

      // 缓冲上限：写入超限后不超过 maxBufferEntries
      for (var i = 0; i < 600; i++) {
        AppLog.i('bulk', 'n\$i');
      }
      expect(AppLog.snapshot().length, AppLog.maxBufferEntries);
      AppLog.clearBuffer();
    });

    test('远程崩溃上报默认关；更新检查默认不联网', () {
      const reporter = LocalOnlyCrashReporter();
      expect(reporter.enabled, isFalse);

      const checker = NoopUpdateChecker();
      expect(checker.enabled, isFalse);
      expect(checker.localVersion().versionName, isNotEmpty);
      expect(checker.checkForUpdate(), completion(isNull));
    });

    test('音频输出/私有存储/BPM 为默认关的占位接口', () {
      // 枚举覆盖规格 D11 的四类设备 + 系统默认
      expect(AudioOutputKind.values.length, 5);
      expect(AudioOutputKind.values, contains(AudioOutputKind.externalDac));
    });
  });

  group('播放状态（真实播放版）', () {
    Song makeSong(String id) => Song(
          songId: id,
          title: '歌曲 $id',
          playableUri: PlayableUri(
            uri: '/music/$id.mp3',
            sourceType: PlaySourceType.localFile,
          ),
          sourceTag: '本地',
        );

    test('播放模式四态名称完整（顺序/单曲/列表/随机）', () {
      for (final mode in PlayMode.values) {
        final data = PlayerStateData(mode: mode);
        expect(data.modeLabel, isNotEmpty);
      }
      expect(const PlayerStateData(mode: PlayMode.shuffle).modeLabel,
          contains('避开最近 10 首'));
    });

    test('随机候选避开最近 10 首；候选不足时放行重复（小队列不卡死）', () {
      final songs = [for (var i = 0; i < 15; i++) makeSong('$i')];
      final recent = [for (var i = 0; i < 10; i++) '$i'];
      final data = PlayerStateData(queue: songs, recentlyPlayedIds: recent);
      final candidates = data.shuffleCandidateIndexes();
      expect(candidates.length, 5);
      expect(candidates.every((i) => i >= 10), isTrue);

      // 全部已播过 → 候选为空 → 放行全队列
      final all = PlayerStateData(
        queue: songs.take(3).toList(),
        recentlyPlayedIds: ['0', '1', '2'],
      );
      expect(all.shuffleCandidateIndexes().length, 3);
    });
  });

  group('歌单状态（收藏与喜欢独立）', () {
    test('新建/重命名/加歌去重/删除/收藏喜欢互不联动', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(playlistStateProvider.notifier);
      final playlist = await notifier.createPlaylist('通勤');
      expect(playlist, isNotNull);

      await notifier.addSongToPlaylist(playlist!.playlistId, 's1');
      await notifier.addSongToPlaylist(playlist.playlistId, 's1');
      expect(container.read(playlistStateProvider).playlists.single.songCount, 1);

      await notifier.renamePlaylist(playlist.playlistId, '通勤歌单');
      expect(container.read(playlistStateProvider).playlists.single.name, '通勤歌单');

      await notifier.toggleFavorite('s1');
      expect(container.read(playlistStateProvider).favorites, contains('s1'));
      expect(container.read(playlistStateProvider).likes, isEmpty);

      await notifier.toggleLike('s1');
      expect(container.read(playlistStateProvider).likes, contains('s1'));
      expect(container.read(playlistStateProvider).favorites, contains('s1'));

      await notifier.removeSongFromPlaylist(playlist.playlistId, 's1');
      expect(container.read(playlistStateProvider).playlists.single.songCount, 0);

      await notifier.deletePlaylist(playlist.playlistId);
      expect(container.read(playlistStateProvider).playlists, isEmpty);
    });
  });

  group('动态取色与可读性', () {
    test('取色结果饱和度/亮度夹紧，且与深浅底对比度均 >= 3', () {
      final sanitized = DominantColor.sanitize(const Color(0xFFFF00FF));
      final hsl = HSLColor.fromColor(sanitized);
      expect(hsl.saturation, lessThanOrEqualTo(0.78));
      expect(hsl.lightness, inInclusiveRange(0.30, 0.80));
      expect(contrastRatio(sanitized, const Color(0xFF16181A)),
          greaterThanOrEqualTo(3.0));
      expect(contrastRatio(sanitized, const Color(0xFFF7F5F2)),
          greaterThanOrEqualTo(3.0));
    });
  });

  group('录音识别规则（返工整改7）', () {
    test('目录命中直接归档，不限时长', () {
      expect(
        LocalScanService.shouldArchiveAsRecording(
          path: '/storage/emulated/0/Recordings/rec001.m4a',
          fileName: 'rec001.m4a',
          sizeBytes: 10 * 1024 * 1024,
          recordingMaxDurationSeconds: 30,
        ),
        isTrue,
      );
      expect(
        LocalScanService.shouldArchiveAsRecording(
          path: '/storage/emulated/0/Android/data/Voice Recorder/a.amr',
          fileName: 'a.amr',
          sizeBytes: 1024,
          recordingMaxDurationSeconds: 30,
        ),
        isTrue,
      );
    });

    test('短时长 + 时间戳命名归档；长时长普通名不归档（存疑按音乐）', () {
      // 20250101_123456 命名 + 约 15 秒（240KB）→ 归档
      expect(
        LocalScanService.shouldArchiveAsRecording(
          path: '/storage/emulated/0/Download/20250101_123456.mp3',
          fileName: '20250101_123456.mp3',
          sizeBytes: 240 * 1024,
          recordingMaxDurationSeconds: 30,
        ),
        isTrue,
      );
      // 30MB 普通命名 mp3（估算 >30 秒）→ 音乐
      expect(
        LocalScanService.shouldArchiveAsRecording(
          path: '/storage/emulated/0/Music/1234.mp3',
          fileName: '1234.mp3',
          sizeBytes: 30 * 1024 * 1024,
          recordingMaxDurationSeconds: 30,
        ),
        isFalse,
      );
    });

    test('AMR/3GP 短文件归档；阈值可调', () {
      expect(
        LocalScanService.shouldArchiveAsRecording(
          path: '/storage/emulated/0/Memo/note.amr',
          fileName: 'note.amr',
          sizeBytes: 200 * 1024,
          recordingMaxDurationSeconds: 30,
        ),
        isTrue,
      );
      // 阈值调小到 10s 后同一文件（估算约 12 秒）不再归档
      expect(
        LocalScanService.shouldArchiveAsRecording(
          path: '/storage/emulated/0/Memo/note.amr',
          fileName: 'note.amr',
          sizeBytes: 200 * 1024,
          recordingMaxDurationSeconds: 10,
        ),
        isFalse,
      );
    });
  });

  group('键值落盘串行防竞态（真机日志教训）', () {
    test('高并发写入不丢键、不抛 tmp rename 异常', () async {
      final dir = await Directory.systemTemp.createTemp('aricove_kv_test');
      addTearDown(() => dir.delete(recursive: true));
      final store = KeyValueFileStore(
        filePath: '${dir.path}/settings.json',
      );
      // 模拟真机场景：20 路并发写（含播放细节定期落盘 + 设置保存）。
      await Future.wait([
        for (var i = 0; i < 20; i++)
          store.writeString('key_$i', 'value_$i'),
      ]);
      // 最后读回：20 个键全在（串行队列保证每次 flush 都完整落盘）。
      for (var i = 0; i < 20; i++) {
        expect(await store.readString('key_$i'), 'value_$i');
      }
    });
  });
}
