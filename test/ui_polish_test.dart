// 本轮 UI 整改的单元/组件测试：
//   · 首页四屏返回只回上一层（历史栈），根层才退出；
//   · 动效设置 JSON 往返 + 坏数据回落；
//   · 外观设置 JSON 坏数据回落（不抛出）；
//   · 扫描默认全盘；
//   · 9 种进度条形态都能构建（不崩，含第七批心跳波/山峦/丝带）。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_music_player/共用组件/动效进度条.dart';
import 'package:local_music_player/数据层/数据模型/动效视效模型.dart';
import 'package:local_music_player/数据层/取数仓库/外观动效持久化.dart';
import 'package:local_music_player/数据层/取数仓库/本地扫描服务.dart';
import 'package:local_music_player/功能模块/首页/首页界面状态.dart';

void main() {
  group('首页四屏返回层级', () {
    test('首页 → 歌单库 → 设置，返回逐层：设置→歌单库→首页→（首页返回 false）', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final nav = container.read(homeUiProvider.notifier);

      nav.goPage(HomeUiState.libraryIndex);
      nav.goPage(HomeUiState.settingsIndex);
      expect(container.read(homeUiProvider).pageIndex, HomeUiState.settingsIndex);

      expect(nav.backOneLayer(), isTrue);
      expect(container.read(homeUiProvider).pageIndex, HomeUiState.libraryIndex);

      expect(nav.backOneLayer(), isTrue);
      expect(container.read(homeUiProvider).pageIndex, HomeUiState.homeIndex);

      // 已在首页：返回层不消费，交给退出确认。
      expect(nav.backOneLayer(), isFalse);
    });

    test('首页 → 冷门浏览，返回回首页而不是退出', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final nav = container.read(homeUiProvider.notifier);

      nav.goPage(HomeUiState.deepBrowseIndex);
      expect(nav.backOneLayer(), isTrue);
      expect(container.read(homeUiProvider).pageIndex, HomeUiState.homeIndex);
      expect(nav.backOneLayer(), isFalse);
    });

    test('手势逐屏滑动也记录历史：首页→歌单库→设置，返回回歌单库', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final nav = container.read(homeUiProvider.notifier);

      nav.syncPageFromGesture(HomeUiState.libraryIndex);
      nav.syncPageFromGesture(HomeUiState.settingsIndex);
      nav.backOneLayer();
      expect(container.read(homeUiProvider).pageIndex, HomeUiState.libraryIndex);
    });

    test('程序化滑动（跳页动画）不把中间页写进历史', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final nav = container.read(homeUiProvider.notifier);

      nav.markProgrammaticScroll(true);
      nav.syncPageFromGesture(HomeUiState.libraryIndex);
      nav.syncPageFromGesture(HomeUiState.settingsIndex);
      nav.markProgrammaticScroll(false);
      expect(container.read(homeUiProvider).pageHistory, isEmpty);
    });
  });

  group('动效设置持久化映射', () {
    test('完整字段 JSON 往返', () {
      const original = MotionSettings(
        level: MotionLevel.reduced,
        progressStyle: ProgressBarStyle.oceanWave,
        pageTransition: PageTransitionKind.fade,
        buttonFeedback: false,
        heartPop: false,
        progressParams: ProgressStyleParams(
          speed: 1.5,
          amplitude: 2.0,
          density: 0.75,
          lineWidth: 5,
        ),
      );
      final restored = AppearanceMotionStore.motionFromJson(
          AppearanceMotionStore.motionToJson(original));
      expect(restored.level, MotionLevel.reduced);
      expect(restored.progressStyle, ProgressBarStyle.oceanWave);
      expect(restored.pageTransition, PageTransitionKind.fade);
      expect(restored.buttonFeedback, isFalse);
      expect(restored.heartPop, isFalse);
      expect(restored.progressParams.speed, 1.5);
      expect(restored.progressParams.lineWidth, 5);
    });

    test('坏数据回落默认值，不抛出', () {
      final restored = AppearanceMotionStore.motionFromJson({
        'level': '不存在的级别',
        'progressStyle': 42,
        'speed': '快',
      });
      expect(restored.level, MotionLevel.full);
      expect(restored.progressStyle, ProgressBarStyle.smoothSlider);
      expect(restored.progressParams.speed, 1.0);
    });

    test('动效关闭时进度条退回平滑滑块（选择仍保留）', () {
      const settings = MotionSettings(
        level: MotionLevel.off,
        progressStyle: ProgressBarStyle.candlestick,
      );
      expect(settings.effectiveProgressStyle, ProgressBarStyle.smoothSlider);
      expect(settings.progressStyle, ProgressBarStyle.candlestick);
    });
  });

  group('外观设置坏数据', () {
    test('空 JSON 回落默认外观（毛玻璃 + 无方案）', () {
      final settings = AppearanceMotionStore.appearanceFromJson(
        const {},
        presets: const [],
        images: const [],
      );
      expect(settings.texture.name, 'frostedGlass');
      expect(settings.userPresets, isEmpty);
      expect(settings.useDynamicTintOnCard, isTrue);
    });

    test('非法方案/图片条目被跳过，合法条目保留', () {
      final settings = AppearanceMotionStore.appearanceFromJson(
        const {'texture': 'matte'},
        presets: [
          {'id': 'u1', 'name': '夜蓝', 'primary': 0xFF223344},
          '这不是 map',
        ],
        images: [
          {'id': 'i1', 'path': '/tmp/a.jpg'},
          {'id': 'i2'}, // 缺 path → 跳过
        ],
      );
      // v0.9.7 材质收敛为 6 种：旧值 matte（磨砂）迁到观感最接近的陶瓷哑光。
      expect(settings.texture.name, 'ceramicMatte');
      expect(settings.userPresets.length, 1);
      expect(settings.userPresets.first.name, '夜蓝');
      expect(settings.backgroundImages.length, 1);
    });
  });

  group('本地扫描默认目录', () {
    test('默认扫全盘（内部存储根目录）', () {
      final dirs = LocalScanService.defaultDirectories();
      expect(dirs, contains('/storage/emulated/0'));
    });
  });

  group('进度条 12 种形态', () {
    testWidgets('全部形态都能构建并显示', (tester) async {
      for (final style in ProgressBarStyle.values) {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: StyledProgressBar(value: 0.4, style: style),
              ),
            ),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 60));
        expect(find.byType(StyledProgressBar), findsOneWidget,
            reason: '形态 $style 构建失败');
      }
    });
  });
}
