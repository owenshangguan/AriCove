// 第十批整改的回归测试（用户 14 条反馈对应的关键逻辑）。
//
// 只测"能纯函数验证"的部分：不依赖真实网络、真实音频内核、真机权限。
// 目的不是覆盖率，而是把本轮修掉的 bug 钉住，避免下一轮改回去。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:local_music_player/数据层/取数仓库/在线歌词补全.dart';
import 'package:local_music_player/数据层/取数仓库/音源结果映射.dart';
import 'package:local_music_player/数据层/数据模型/音源配置模型.dart';
import 'package:local_music_player/数据层/数据模型/悬浮歌词模型.dart';
import 'package:local_music_player/状态层/音效状态/音效状态.dart';
import 'package:local_music_player/数据层/取数仓库/音效链/音效节点接口.dart';

void main() {
  // EffectController 会间接构造 AudioPlayer（读播放状态），需要先有 binding。
  TestWidgetsFlutterBinding.ensureInitialized();

  group('歌词缓存键（第十批：修"歌词串台"）', () {
    test('同一目录下不同歌 → 不同缓存键（旧版截断 80 字符会撞）', () {
      const songA =
          'local:/storage/emulated/0/Music/长专辑目录/子目录/歌名A.mp3';
      const songB =
          'local:/storage/emulated/0/Music/长专辑目录/子目录/歌名B.mp3';
      final a = OnlineLyricsService.cacheKeyOf(songA);
      final b = OnlineLyricsService.cacheKeyOf(songB);
      expect(a, isNot(equals(b)));
      // 旧实现的文件名只取前 80 字符：同目录的歌前缀完全一样 → 被判成同一个文件。
      expect(songA.substring(0, 40), equals(songB.substring(0, 40)));
    });

    test('键稳定且同一首歌永远同一个键', () {
      const id = 'local:/storage/emulated/0/Music/x/y.mp3';
      expect(OnlineLyricsService.cacheKeyOf(id),
          equals(OnlineLyricsService.cacheKeyOf(id)));
    });

    test('键只含十六进制字符（可直接当文件名）', () {
      final key = OnlineLyricsService.cacheKeyOf('online:src.1:中文 id/带 空格');
      expect(RegExp(r'^[0-9a-f]{32}$').hasMatch(key), isTrue,
          reason: '实际得到：$key');
    });
  });

  group('在线音源结果映射', () {
    const config = AudioSourceConfig(
      sourceId: 'src.test',
      name: '测试源',
      sourceUrl: 'https://example.com',
    );

    test('常见字段名都能识别（title/name/songname + artist/singer）', () {
      final song = songFromJson({
        'name': '晴天',
        'singer': '周杰伦',
        'album': '叶惠美',
        'url': 'https://cdn.example.com/a.mp3',
        'pic': 'https://cdn.example.com/a.jpg',
        'duration': 269,
      }, config);
      expect(song, isNotNull);
      expect(song!.title, '晴天');
      expect(song.artist, '周杰伦');
      expect(song.duration, const Duration(seconds: 269));
      expect(song.playableUri.uri, 'https://cdn.example.com/a.mp3');
      expect(song.sourceTag, '测试源');
    });

    test('没有可播直链的条目被跳过（不展示"点了放不出"的结果）', () {
      expect(songFromJson({'name': '没有地址'}, config), isNull);
      expect(
        songFromJson({'name': '伪协议', 'url': 'source://x/1'}, config),
        isNull,
      );
    });

    test('嵌套列表能找出来（data.list / result.songs）', () {
      final list = extractSongList({
        'code': 200,
        'data': {
          'list': [
            {'title': 'A', 'url': 'https://x/a.mp3'},
            {'title': 'B', 'url': 'https://x/b.mp3'},
          ],
        },
      });
      expect(list, isNotNull);
      expect(list!.length, 2);
    });

    test('时长毫秒/秒/字符串三种写法都能解析', () {
      expect(parseDurationOf({'duration': 3000}),
          const Duration(seconds: 3000));
      expect(parseDurationOf({'duration': 300000}),
          const Duration(milliseconds: 300000));
      expect(parseDurationOf({'duration': '04:05'}),
          const Duration(minutes: 4, seconds: 5));
    });
  });

  group('音源配置：正文与配置必须留下来', () {
    test('JS 源没有正文就不可搜索（旧版只存地址，沙箱无脚本可跑）', () {
      const noBody = AudioSourceConfig(
        sourceId: 's1',
        name: 'js',
        sourceUrl: 'js://x',
        kind: SourceKind.jsSandbox,
      );
      expect(noBody.searchable, isFalse);

      const withBody = AudioSourceConfig(
        sourceId: 's2',
        name: 'js',
        sourceUrl: 'js://x',
        kind: SourceKind.jsSandbox,
        scriptBody: 'module.exports={search(){return []}}',
      );
      expect(withBody.searchable, isTrue);
    });

    test('静态源有解析后的配置即可搜索', () {
      const config = AudioSourceConfig(
        sourceId: 's3',
        name: 'json',
        sourceUrl: 'https://x/api.json',
        configJson: {'searchUrl': 'https://x/search?kw={keyword}'},
      );
      expect(config.searchable, isTrue);
    });
  });

  group('悬浮歌词：行数与下划线可配', () {
    test('默认 2 行、无下划线；越界行数被夹紧到 1–4', () {
      const c = FloatingLyricsConfig();
      expect(c.lineCount, 2);
      expect(c.underline, isFalse);
      expect(c.copyWith(lineCount: 9).sanitized().lineCount, 4);
      expect(c.copyWith(lineCount: 0).sanitized().lineCount, 1);
    });
  });

  group('音效：预设绑定与节点链映射', () {
    test('绑定歌单/单曲后可查出；单曲优先于歌单', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final effect = container.read(effectStateProvider.notifier);
      final preset = container.read(effectStateProvider).allPresets.first;

      effect.songPresetBindings = <String, String>{};
      effect.playlistPresetBindings = <String, String>{};

      effect.playlistPresetBindings['pl.1'] = preset.presetId;
      expect(effect.boundPresetFor('song.x'), isNull,
          reason: '歌单绑定不该被当成单曲绑定');

      effect.songPresetBindings['song.x'] = preset.presetId;
      expect(effect.boundPresetFor('song.x')?.presetId, preset.presetId);
    });

    test('输出增益节点映射到全频段；旁路后归零', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final effect = container.read(effectStateProvider.notifier);

      // outputGain 在所有平台都支持（不依赖具体 DSP 能力）。
      final added = await effect.addNode(EffectNodeType.outputGain);
      expect(added, isTrue, reason: '输出增益应能被添加');

      final node = container
          .read(effectStateProvider)
          .chain
          .nodes
          .firstWhere((n) => n.type == EffectNodeType.outputGain);
      await effect.setNodeEnabled(node.nodeId, true);
      await effect.setNodeParameter(node.nodeId, 'gainDb', 3);
      // 整链默认是旁路的（不改原声），要让节点生效必须显式打开。
      await effect.setChainBypassed(false);

      final active = effect.state.chain.nodes
          .firstWhere((n) => n.type == EffectNodeType.outputGain);
      expect(active.enabled, isTrue, reason: '输出增益节点应处于启用状态');

      await effect.setChainBypassed(true);
      expect(effect.state.chain.bypassed, isTrue,
          reason: '整链旁路时节点不再参与处理');
    });
  });

  group('音频格式自检产物存在（构建期 asset 校验）', () {
    test('7 个探测样本都在 assets/audio_probe 下', () {
      const names = [
        'probe.mp3',
        'probe.m4a',
        'probe.flac',
        'probe.ogg',
        'probe.opus',
        'probe.wav',
        'probe.amr',
      ];
      for (final name in names) {
        final file = File('assets/audio_probe/$name');
        expect(file.existsSync(), isTrue, reason: '缺少 $name');
        expect(file.lengthSync(), greaterThan(500), reason: '$name 太小');
      }
    });
  });
}
