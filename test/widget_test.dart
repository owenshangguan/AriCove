// 界面冒烟测试（第二阶段：真实播放版页面骨架）。
// 覆盖：启动三屏容器、三点菜单进设置、设置分组与二级页进返、
//       防烧屏页开关、沉浸层显隐与番茄钟切换、明暗模式映射。
//
// 注意：设置页条目多、ListView 懒构建，先滚动到目标再断言/点击。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:local_music_player/应用根.dart';
import 'package:local_music_player/功能模块/动效视效/防烧屏设置页.dart';
import 'package:local_music_player/功能模块/沉浸式歌词/沉浸式歌词页占位.dart';
import 'package:local_music_player/功能模块/设置/设置壳.dart';
import 'package:local_music_player/共用组件/设计令牌.dart';
import 'package:local_music_player/核心层/主题/明暗模式.dart';
import 'package:local_music_player/共用组件/光斑层.dart';
import 'package:local_music_player/核心层/路由/应用路由.dart';
import 'package:local_music_player/核心层/多语言/多语言服务.dart';
import 'package:local_music_player/核心层/多语言/多语言状态.dart';
import 'package:local_music_player/核心层/常量/应用常量.dart';

Finder _settingsScrollable() => find.descendant(
      of: find.byType(SettingsPageShell),
      matching: find.byType(Scrollable),
    );

Future<void> _scrollSettingsTo(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    300,
    scrollable: _settingsScrollable().first,
  );
  await tester.pumpAndSettle();
}


/// 测试语言钉死为简体中文：测试环境系统 locale 是 en_US，
/// "跟随系统"默认模式会把界面解析成英语，中文断言会失败。
class ZhHansLanguageController extends LanguageController {
  @override
  Future<void> restore() async {
    state = const LanguageSetting(followSystem: false, manual: AppLanguage.zhHans);
    await I18n.load(AppLanguage.zhHans);
  }
}
/// 启动 App 并复位到首页（go_router 为全局单例，跨用例会保留上次位置）。
Future<void> _pumpApp(WidgetTester tester) async {
  // 光斑层测试静态模式：循环动画不持续调度帧，pumpAndSettle 才能收敛。
  DriftingLightSpots.debugStaticMode = true;
  await tester.pumpWidget(ProviderScope(
    overrides: [languageSettingProvider.overrideWith(ZhHansLanguageController.new)],
    child: const MusicAppRoot(),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  appRouter.go(RoutePaths.home);
  await tester.pumpAndSettle();
  await tester.pumpAndSettle();
}

/// 滚动设置页并点击指定条目（避免命中 AppBar 或被折叠区遮挡）。
Future<void> _openSettingsItem(WidgetTester tester, String label) async {
  final tile = find.widgetWithText(ListTile, label);
  await tester.scrollUntilVisible(tile, 260, scrollable: _settingsScrollable().first);
  await tester.pumpAndSettle();
  await tester.tap(tile.last);
  await tester.pumpAndSettle();
}

/// 打开设置页（三点菜单 → 竖条菜单 → 设置）。
Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(find.byIcon(AppIcons.more).first);
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('设置'));
  await tester.pumpAndSettle();
}

void main() {

  testWidgets('启动显示 AriCove 首页（三屏容器中间页）', (tester) async {
    await _pumpApp(tester);

    // 顶栏与首页卡片（v0.15.0 顶栏换成 logo 图片，不再是文字）
    expect(find.byType(Image), findsWidgets);
    expect(find.text('还没有播放'), findsWidgets);
    expect(find.text('我喜欢的'), findsWidgets);
    expect(find.text('随机漫游'), findsOneWidget);
    expect(find.text('本地音乐'), findsWidgets);
    expect(find.textContaining('搜索本地音乐'), findsWidgets);

    // 左滑到歌单库：本地/在线双标签
    await tester.fling(find.byType(PageView), const Offset(420, 0), 1200);
    await tester.pumpAndSettle();
    expect(find.text('本地'), findsOneWidget);
    expect(find.text('在线'), findsOneWidget);
    expect(find.text('自建歌单'), findsWidgets);

    // 再左滑到冷门浏览
    await tester.fling(find.byType(PageView), const Offset(-420, 0), 1200);
    await tester.pumpAndSettle();
    await tester.fling(find.byType(PageView), const Offset(-420, 0), 1200);
    await tester.pumpAndSettle();
    expect(find.text('分组浏览'), findsOneWidget);
    expect(find.text('收听统计'), findsOneWidget);
  });

  testWidgets('三点菜单 → 设置：分组齐全，音源管理可进可返', (tester) async {
    await _pumpApp(tester);

    await _openSettings(tester);

    // 首屏可见分组（其余懒构建，滚动后可见）；
    // 第六批起分组按类型归纳：外观与字体 / 播放与音效 / 音源与联网 / …
    expect(find.text('外观与字体'), findsOneWidget);
    expect(find.text('播放与音效'), findsOneWidget);

    // 音源管理：进 → 版权提示 → 返回
    await _openSettingsItem(tester, '音源管理');
    expect(find.textContaining('仅导入已获授权音源'), findsWidgets);

    // flutter_test 的 pageBack 只认 tooltip 'Back'；挂 GlobalMaterialLocalizations
    // 且语言为中文后，返回键 tooltip 是"返回"。这里直接点 AppBar 返回键。
    await tester.tap(find.byType(BackButton).first);
    await tester.pumpAndSettle();
    // 设置页顶栏 v0.15.0 起是品牌行（图案 + 中文名），不再显示"设置"标题。
    expect(find.text('阿瑞湾音乐'), findsWidgets);
  });

  testWidgets('设置 → 防烧屏：三个开关默认开启，可关闭并恢复默认', (tester) async {
    await _pumpApp(tester);

    await _openSettings(tester);
    await _scrollSettingsTo(tester, find.text('防烧屏'));
    expect(find.textContaining('已开启'), findsWidgets);
    await _openSettingsItem(tester, '防烧屏');

    final switches = find.byType(Switch);
    expect(switches, findsNWidgets(3));
    expect(tester.widget<Switch>(switches.first).value, isTrue);
    expect(tester.widget<Switch>(switches.last).value, isTrue);

    await tester.tap(switches.first);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);

    final pageScrollable = find.descendant(
      of: find.byType(BurnInGuardPage),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('恢复默认参数'),
      300,
      scrollable: pageScrollable.first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认参数'));
    await tester.pumpAndSettle();
    // 滚回顶部再核对（开关在视口外时不在树中）
    await tester.scrollUntilVisible(
      find.text('防烧屏微漂'),
      -300,
      scrollable: pageScrollable.first,
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isTrue);
  });

  testWidgets('沉浸层：默认隐藏控件，点按显隐，可切番茄钟', (tester) async {
    await _pumpApp(tester);

    // 从设置 → 沉浸式界面进入（第七批起"沉浸式歌词"已更名），
    // 默认进歌词模式（入口稳定，不受首页滚动位置影响）
    await _openSettings(tester);
    await _openSettingsItem(tester, '沉浸式界面');

    // 进入即隐藏：控件层 opacity = 0（且不接收点击）
    double controlsOpacity() => tester
        .widget<AnimatedOpacity>(find.byKey(const Key('immersive-controls')))
        .opacity;
    expect(controlsOpacity(), 0);

    // 点页面空白处（手势层在页面根部）→ 控件出现。
    // （不依赖"点任意位置显示控件"提示文本：第七批重构后该提示
    //   只在"无歌 + 无歌词"状态下渲染，测试环境歌词状态未必为 empty。）
    await tester.tap(find.byType(ImmersiveLyricsPageStub));
    await tester.pumpAndSettle();
    expect(controlsOpacity(), 1);
    expect(find.text('番茄钟'), findsOneWidget);

    // 切番茄钟模式 → 显示"专注"
    await tester.tap(find.text('番茄钟').last);
    await tester.pumpAndSettle();
    expect(find.text('专注'), findsOneWidget);
    expect(find.text('开始'), findsOneWidget);
  });

  testWidgets('明暗模式预设暗色（用户可自行更换），且能映射到 ThemeMode', (tester) async {
    // 第十四批：预设置暗色模式（用户可自行更换）。
    const config = BrightnessModeConfig();
    expect(config.mode, BrightnessMode.dark);
    expect(config.toThemeMode(), ThemeMode.dark);
    expect(
      const BrightnessModeConfig(mode: BrightnessMode.light).toThemeMode(),
      ThemeMode.light,
    );
    expect(
      const BrightnessModeConfig(mode: BrightnessMode.dark).toThemeMode(),
      ThemeMode.dark,
    );
  });
}
