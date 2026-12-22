import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:local_music_player/数据层/数据模型/动效视效模型.dart';
import 'package:local_music_player/数据层/数据模型/外观自定义模型.dart';
import 'package:local_music_player/数据层/取数仓库/外观动效持久化.dart';
import 'package:local_music_player/数据层/取数仓库/源配置文本解析.dart';
import 'package:local_music_player/功能模块/首页/首页弹窗卡片.dart';
import 'package:local_music_player/功能模块/首页/首页界面状态.dart';
import 'package:local_music_player/数据层/数据模型/歌曲模型.dart';
import 'package:local_music_player/状态层/歌曲列表状态/歌曲列表状态.dart';

class _FakeSongList extends SongListController {
  @override
  SongListStateData build() => const SongListStateData(
        status: ListLoadStatus.success,
        songs: [
          Song(
            songId: 'a',
            title: '晴天',
            artist: '周杰伦',
            playableUri: PlayableUri(
                uri: '/tmp/a.mp3', sourceType: PlaySourceType.localFile),
          ),
          Song(
            songId: 'b',
            title: '稻香',
            artist: '周杰伦',
            playableUri: PlayableUri(
                uri: '/tmp/b.mp3', sourceType: PlaySourceType.localFile),
          ),
        ],
      );
}

void main() {
  testWidgets('搜索卡能搜出本地歌', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [songListProvider.overrideWith(_FakeSongList.new)],
        child: const MaterialApp(
          home: Scaffold(body: Stack(children: [HomeOverlayHost()])),
        ),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeOverlayHost)),
    );
    container.read(homeUiProvider.notifier).toggleOverlay(HomeOverlayCard.search);
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), '晴');
    await tester.pumpAndSettle();

    expect(find.textContaining('晴天'), findsWidgets);
  });

  group('第六批：材质迁移与外观新字段', () {
    test('旧材质名显式迁移：被裁掉的旧值映射到观感最接近的保留材质', () {
      // v0.9.7 材质收敛为 6 种（纯色/毛玻璃/亮光釉/皮革/丝绸/陶瓷哑光），
      // 老设置文件里的旧值必须还能解析，且落到观感接近的新材质上。
      expect(textureKindFromName('liquidGlass'), TextureKind.frostedGlass);
      expect(textureKindFromName('ice'), TextureKind.frostedGlass);
      expect(textureKindFromName('paper'), TextureKind.ceramicMatte);
      expect(textureKindFromName('matte'), TextureKind.ceramicMatte);
      expect(textureKindFromName('ceramic'), TextureKind.ceramicGlaze);
      expect(textureKindFromName('marble'), TextureKind.ceramicGlaze);
      expect(textureKindFromName('graphite'), TextureKind.plain);
      expect(textureKindFromName('不存在的材质'), TextureKind.frostedGlass);
      expect(textureKindFromName(null), TextureKind.frostedGlass);
      // 恰好只有 6 种，用户明确要求收敛。
      expect(TextureKind.values.length, 6);
    });

    test('外观 JSON：背景图开关 / 左上角染色强度 / 中间层与卡片透明度 / 背景色模式往返', () {
      final settings = AppearanceMotionStore.appearanceFromJson(
        const {
          'texture': 'leather',
          'backgroundImageEnabled': false,
          'tintCornerStrength': 0.6,
          'ambientSpotStyle': 'stardust',
          'ambientOpacity': 0.7,
          'cardOpacity': 0.8,
          'backgroundColorMode': 'custom',
          'backgroundColorArgb': 0xFF223344,
        },
        presets: const [],
        images: const [],
      );
      expect(settings.texture, TextureKind.leather);
      expect(settings.backgroundImageEnabled, isFalse);
      expect(settings.tintCornerStrength, 0.6);
      expect(settings.ambientSpotStyle, AmbientSpotStyle.stardust);
      expect(settings.ambientOpacity, 0.7);
      expect(settings.cardOpacity, 0.8);
      expect(settings.backgroundColorMode, BackgroundColorMode.custom);
      expect(settings.backgroundColorArgb, 0xFF223344);
    });

    test('外观 JSON：缺省时新字段全部回落安全默认值', () {
      final settings = AppearanceMotionStore.appearanceFromJson(
        const {},
        presets: const [],
        images: const [],
      );
      // 取封面颜色全局染色默认开启，染色强度非零。
      expect(settings.useDynamicTintOnCard, isTrue);
      expect(settings.tintCornerStrength, greaterThan(0));
      // 背景图开关默认开启（有设置图就显示），透明度在合法区间。
      expect(settings.backgroundImageEnabled, isTrue);
      expect(settings.ambientSpotStyle, AmbientSpotStyle.softBlobs);
      expect(settings.cardOpacity, inInclusiveRange(0.55, 1.0));
      expect(settings.backgroundColorMode, BackgroundColorMode.followCover);
    });

    test('外观 JSON：旧配置选了已移除的极光 → 平滑回落到柔和光斑（不崩不白屏）', () {
      final settings = AppearanceMotionStore.appearanceFromJson(
        const {'ambientSpotStyle': 'aurora'},
        presets: const [],
        images: const [],
      );
      expect(settings.ambientSpotStyle, AmbientSpotStyle.softBlobs);
    });
  });

  group('第六批：进度条形态裁剪', () {
    test('形态集合为 9 种（第七批新增心跳波/山峦/丝带）', () {
      expect(ProgressBarStyle.values.length, 9);
      expect(
        ProgressBarStyle.values,
        containsAll([
          ProgressBarStyle.smoothSlider,
          ProgressBarStyle.glowFlow,
          ProgressBarStyle.wave,
          ProgressBarStyle.spectrumBars,
          ProgressBarStyle.oceanWave,
          ProgressBarStyle.candlestick,
          ProgressBarStyle.heartPulse,
          ProgressBarStyle.mountainRange,
          ProgressBarStyle.ribbonFlow,
        ]),
      );
    });

    test('分组：前四个为基础形态，其余（含第七批三种）为花式形态', () {
      expect(ProgressStyleParams.groupFor(ProgressBarStyle.smoothSlider),
          ProgressBarGroup.basic);
      expect(ProgressStyleParams.groupFor(ProgressBarStyle.spectrumBars),
          ProgressBarGroup.basic);
      expect(ProgressStyleParams.groupFor(ProgressBarStyle.oceanWave),
          ProgressBarGroup.fancy);
      expect(ProgressStyleParams.groupFor(ProgressBarStyle.candlestick),
          ProgressBarGroup.fancy);
      expect(ProgressStyleParams.groupFor(ProgressBarStyle.heartPulse),
          ProgressBarGroup.fancy);
      expect(ProgressStyleParams.groupFor(ProgressBarStyle.mountainRange),
          ProgressBarGroup.fancy);
      expect(ProgressStyleParams.groupFor(ProgressBarStyle.ribbonFlow),
          ProgressBarGroup.fancy);
    });

    test('只有频谱柱需要实时节奏数据', () {
      for (final style in ProgressBarStyle.values) {
        expect(ProgressStyleParams.styleNeedsRhythmData(style), style == ProgressBarStyle.spectrumBars,
            reason: '$style 不应需要节奏数据');
      }
    });
  });

  group('第六批：音源三格式解析', () {
    test('格式嗅探：扩展名优先，内容特征兜底', () {
      expect(detectSourceFormat('{}', fileName: 'a.toml'), 'toml');
      expect(detectSourceFormat('name: x'), 'yaml');
      expect(detectSourceFormat('[section]\nkey = 1'), 'toml');
      expect(detectSourceFormat('{"name": "x"}'), 'json');
    });

    test('JSON：严格对象解析', () {
      final map = parseSourceText('{"name":"测试源","url":"https://a.com"}', 'json');
      expect(map['name'], '测试源');
      expect(map['url'], 'https://a.com');
    });

    test('YAML 子集：缩进块 + 列表 + 注释', () {
      const yaml = '''
# 顶部注释
name: "示例源"   # 行尾注释
url: https://api.example.com
api:
  - /song/list
  - /song/search
''';
      final map = parseSourceText(yaml, 'yaml');
      expect(map['name'], '示例源');
      expect(map['url'], 'https://api.example.com');
      expect(map['api'], isA<List<Object?>>());
      expect((map['api'] as List<Object?>).length, 2);
    });

    test('TOML 子集：分节 + 点分键', () {
      const toml = '''
name = "TOML源"
version = 2

[api]
base_url = "https://t.com"
search.path = "/find"
''';
      final map = parseSourceText(toml, 'toml');
      expect(map['name'], 'TOML源');
      final api = map['api'];
      expect(api, isA<Map>());
      expect((api as Map)['base_url'], 'https://t.com');
    });

    test('解析失败抛中文原因，不静默返回空', () {
      expect(
        () => parseSourceText('name: x\n  bad', 'yaml'),
        throwsA(isA<SourceTextParseException>()),
      );
      expect(
        () => parseSourceText('{bad json', 'json'),
        throwsA(isA<SourceTextParseException>()),
      );
    });

    test('宽松别名深搜：嵌套里也能找到 name/baseUrl', () {
      final draft = buildSourceDraft(
        {
          'meta': {
            'display_name': '嵌套源',
          },
          'server': {
            'base_url': 'https://deep.com',
          },
        },
        format: 'json',
        fallbackName: '我填的名字',
      );
      expect(draft.name, '嵌套源');
      expect(draft.url, 'https://deep.com');
      expect(draft.summary, contains('2 个顶层配置项'));
    });
  });
}
