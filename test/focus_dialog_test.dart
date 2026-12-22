// v0.17.0+50：验证「其他音频打断时」弹窗的底色与选中态（不依赖真机截图）。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:local_music_player/应用根.dart';
import 'package:local_music_player/功能模块/设置/设置壳.dart';
import 'package:local_music_player/共用组件/设计令牌.dart';
import 'package:local_music_player/共用组件/光斑层.dart';
import 'package:local_music_player/核心层/路由/应用路由.dart';
import 'package:local_music_player/核心层/多语言/多语言服务.dart';
import 'package:local_music_player/核心层/多语言/多语言状态.dart';
import 'package:local_music_player/核心层/常量/应用常量.dart';

class ZhHansController2 extends LanguageController {
  @override
  Future<void> restore() async {
    state = const LanguageSetting(
        followSystem: false, manual: AppLanguage.zhHans);
    await I18n.load(AppLanguage.zhHans);
  }
}

Finder _settingsScrollable() => find.descendant(
      of: find.byType(SettingsPageShell),
      matching: find.byType(Scrollable),
    );

Future<void> _pumpApp(WidgetTester tester) async {
  DriftingLightSpots.debugStaticMode = true;
  await tester.pumpWidget(ProviderScope(
    overrides: [languageSettingProvider.overrideWith(ZhHansController2.new)],
    child: const MusicAppRoot(),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  appRouter.go(RoutePaths.home);
  await tester.pumpAndSettle();
  await tester.pumpAndSettle();
}

Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(find.byIcon(AppIcons.more).first);
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('设置'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('focus_dialog_follows_theme_with_selected_state', (tester) async {
    await _pumpApp(tester);
    await _openSettings(tester);

    final tile = find.widgetWithText(ListTile, '其他音频打断时');
    await tester.scrollUntilVisible(tile, 260,
        scrollable: _settingsScrollable().first);
    await tester.pumpAndSettle();
    await tester.tap(tile.last);
    await tester.pumpAndSettle();

    // 两个选项都在
    expect(find.text('暂停播放（推荐）'), findsOneWidget);
    expect(find.text('压低音量，继续播放'), findsOneWidget);

    // 底色/描边取当前主题，而不是 Material 默认色
    final dialogFinder = find.byType(Dialog);
    expect(dialogFinder, findsOneWidget);
    final ctx = tester.element(dialogFinder);
    final isDark = Theme.of(ctx).brightness == Brightness.dark;
    final dialog = tester.widget<Dialog>(dialogFinder);
    expect(
      dialog.backgroundColor,
      isDark ? AppColors.darkSurface : AppColors.lightSurface,
    );
    expect(dialog.surfaceTintColor, Colors.transparent);

    // 当前生效（默认 pause）带实心勾，另一项是空心圆
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(find.byIcon(Icons.radio_button_unchecked_rounded), findsOneWidget);

    // 点另一项：关闭弹窗并回显当前策略
    await tester.tap(find.text('压低音量，继续播放'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.textContaining('压低音量继续播放'), findsWidgets);
  });
}
