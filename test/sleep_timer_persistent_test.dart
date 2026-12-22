// v0.18.12 定时关闭页整改的回归测试。
//
// 用户反馈（OPPO 真机截图）：必须先在空白处点一下，底部「开始/取消」才出现，
// 因此完全看不出定时到底开没开。这里直接验证渲染结果：
//   1. 不点任何地方，按钮就在屏幕上，控件层 opacity 恒为 1；
//   2. 未开始 → 「未开始」+「开始」+「取消」；
//   3. 点开始 → 「运行中 · 剩余 mm:ss」+「暂停」+「取消」，且剩余每秒真的在减；
//   4. 点取消 → 回到「未开始」，运行中文案消失；
//   5. 320x480 / 360x640 / 412x732 / 900x600 / 1240x820 五种尺寸都不溢出，
//      按钮区完整落在屏幕内、位于圆盘下方（不被圆盘和手指挡住）。

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:local_music_player/功能模块/沉浸式歌词/沉浸式歌词页占位.dart';
import 'package:local_music_player/核心层/常量/应用常量.dart';
import 'package:local_music_player/核心层/多语言/多语言服务.dart';
import 'package:local_music_player/核心层/多语言/多语言状态.dart';
import 'package:local_music_player/状态层/定时关闭状态/定时关闭状态.dart';

/// 可手动推进的时钟：Timer 由 tester.pump 推进，剩余时间由它推进。
class _MovableClock extends Clock {
  _MovableClock(this.current);

  DateTime current;

  void advance(Duration d) => current = current.add(d);

  @override
  DateTime now() => current;
}

class _ZhHans extends LanguageController {
  @override
  Future<void> restore() async {
    state = const LanguageSetting(
        followSystem: false, manual: AppLanguage.zhHans);
    await I18n.load(AppLanguage.zhHans);
  }
}

Future<ProviderContainer> _pumpSleepTimer(
    WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(overrides: [
    languageSettingProvider.overrideWith(_ZhHans.new),
  ]);

  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: const MaterialApp(
      home: ImmersiveLyricsPageStub(initialMode: ImmersiveMode.sleepTimer),
    ),
  ));
  await tester.pump();
  // 播放器状态在 build 里挂了一个 1.5 秒的「空闲预装载」延时（不 cancel），
  // 先让它在测试内跑完，否则收尾时框架会报 "A Timer is still pending"。
  await tester.pump(const Duration(milliseconds: 1600));
  await tester.pump(const Duration(milliseconds: 400));
  return container;
}

/// 收尾：先把树换掉，再 dispose 容器。
/// 播放器状态里有一个 5 秒周期落盘 Timer，它挂在 ref.onDispose 上；
/// 容器不在 test 体内 dispose 的话，测试框架会报 "A Timer is still pending"。
Future<void> _dispose(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(const SizedBox.shrink());
  container.dispose();
  await tester.pump(const Duration(milliseconds: 100));
}

/// 状态胶囊里的文案（唯一一个，避免和圆盘提示文字撞车）。
Finder _statusText(String fragment) => find.descendant(
      of: find.byKey(const Key('sleep-timer-status')),
      matching: find.textContaining(fragment),
    );

void main() {
  testWidgets('未开始：不点空白处，开始/取消与状态胶囊也常驻可见', (tester) async {
    final container = await _pumpSleepTimer(tester, const Size(360, 640));

    // 控件层不能是透明隐藏的（旧 bug 的根因）。
    final controls = tester.widget<AnimatedOpacity>(
        find.byKey(const Key('immersive-controls')));
    expect(controls.opacity, 1.0);

    expect(find.byKey(const Key('sleep-timer-actions')), findsOneWidget);
    expect(find.byKey(const Key('sleep-timer-status')), findsOneWidget);
    expect(find.text('开始'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    expect(_statusText('未开始'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 点一下空白（标题区）不应该把按钮藏起来。
    await tester.tapAt(const Offset(180, 40));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('sleep-timer-actions')), findsOneWidget);
    expect(find.text('开始'), findsOneWidget);
    final after = tester.widget<AnimatedOpacity>(
        find.byKey(const Key('immersive-controls')));
    expect(after.opacity, 1.0);
    expect(tester.takeException(), isNull);

    await _dispose(tester, container);
  });

  testWidgets('运行中：显示「运行中·剩余 mm:ss」且每秒递减；取消后回到未开始',
      (tester) async {
    final fake = _MovableClock(DateTime(2026, 12, 18, 15, 0, 0));
    await withClock(fake, () async {
      final container = await _pumpSleepTimer(tester, const Size(360, 640));

      await tester.tap(find.text('开始'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // 主按钮切成「暂停」，取消仍在，状态胶囊写明运行中与剩余时间。
      expect(find.text('暂停'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);
      expect(_statusText('运行中'), findsOneWidget);
      expect(_statusText('剩余 30:00'), findsOneWidget);
      expect(container.read(sleepTimerProvider).running, isTrue);

      // 推进 5 秒：剩余时间必须跟着走（旧版数字是停住的）。
      fake.advance(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
      expect(_statusText('剩余 29:55'), findsOneWidget);
      expect(_statusText('剩余 30:00'), findsNothing);
      expect(tester.takeException(), isNull);

      // 取消：回到未开始，运行中文案消失，状态真的清空。
      await tester.tap(find.text('取消'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(_statusText('未开始'), findsOneWidget);
      expect(find.text('开始'), findsOneWidget);
      expect(_statusText('运行中'), findsNothing);
      expect(container.read(sleepTimerProvider).running, isFalse);
      expect(container.read(sleepTimerProvider).pausedRemaining, isNull);
      expect(tester.takeException(), isNull);

      await _dispose(tester, container);
    });
  });

  testWidgets('暂停后显示「已暂停·剩余」，继续能接上', (tester) async {
    final fake = _MovableClock(DateTime(2026, 12, 18, 15, 0, 0));
    await withClock(fake, () async {
      final container = await _pumpSleepTimer(tester, const Size(360, 640));

      await tester.tap(find.text('开始'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.text('暂停'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(_statusText('已暂停'), findsOneWidget);
      expect(find.text('继续'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);
      expect(container.read(sleepTimerProvider).pausedRemaining, isNotNull);

      await tester.tap(find.text('继续'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(_statusText('运行中'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _dispose(tester, container);
    });
  });

  // 小屏（手机 720p 及以下）+ 桌面小窗：按钮常驻、不溢出、不被圆盘压住。
  for (final size in const [
    Size(320, 480),
    Size(360, 640),
    Size(412, 732),
    Size(900, 600),
    Size(1240, 820),
  ]) {
    testWidgets(
        '布局 ${size.width.toInt()}x${size.height.toInt()}：按钮常驻且位于圆盘下方',
        (tester) async {
      final container = await _pumpSleepTimer(tester, size);

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('sleep-timer-actions')), findsOneWidget);
      expect(find.text('开始'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);

      final dial = tester.getRect(find.byKey(const Key('sleep-timer-dial')));
      final actions =
          tester.getRect(find.byKey(const Key('sleep-timer-actions')));
      final status = tester.getRect(find.byKey(const Key('sleep-timer-status')));

      // 按钮区在屏幕内（底部安全区不吃掉）。
      expect(actions.bottom, lessThanOrEqualTo(size.height));
      expect(actions.top, greaterThanOrEqualTo(0));
      // 状态胶囊与按钮区都在圆盘下方，拖动圆盘时手指不会挡住它们。
      expect(status.top, greaterThanOrEqualTo(dial.bottom - 0.5));
      expect(actions.top, greaterThanOrEqualTo(status.bottom - 0.5));
      // 圆盘不能缩没。
      expect(dial.width, greaterThanOrEqualTo(128));

      await _dispose(tester, container);
    });
  }
}
