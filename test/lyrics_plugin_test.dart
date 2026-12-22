// v0.18.5「歌词补全支持导入第三方歌词插件」的纯函数回归测试。
//
// 只测能不联网、不碰真机就能钉住的部分：
//   插件歌词 → 现有歌词结构（时间轴 / offset / 纯文本降级）、插件配置持久化。
// 目的不是覆盖率，而是把这次新加的归一化规则钉住，避免下一轮改回去。

import 'package:flutter_test/flutter_test.dart';

import 'package:local_music_player/数据层/取数仓库/歌词插件补全.dart';
import 'package:local_music_player/数据层/数据模型/歌词插件模型.dart';

void main() {
  group('插件歌词归一化（v0.18.5）', () {
    test('BOM、CRLF、零宽字符都清掉，时间标签能被识别', () {
      const raw = '\uFEFF[00:01.00]第一行\r\n[00:02.50]第二行\r\n';
      final text = normalizePluginLyricText(raw);
      expect(text.startsWith('['), isTrue,
          reason: 'BOM 没清掉的话第一行时间标签永远匹配不上');
      expect(text.contains('\r'), isFalse);
      expect(text, '[00:01.00]第一行\n[00:02.50]第二行');
      expect(pluginLyricHasTimeline(text), isTrue);
    });

    test('没有时间轴的纯文本原样保留（界面按纯文本降级）', () {
      const raw = '这两句歌词没有时间轴\n第二行';
      final text = normalizePluginLyricText(raw);
      expect(text, raw);
      expect(pluginLyricHasTimeline(text), isFalse);
    });

    test('offset 读得出来（带正负号与不带号都认）', () {
      expect(readLrcOffsetMs('[offset:+500]\n[00:01.00]x'), 500);
      expect(readLrcOffsetMs('[offset:-320]\n[00:01.00]x'), -320);
      expect(readLrcOffsetMs('[00:01.00]x'), 0);
    });

    test('[offset:+500] 折算到每一行：时间戳提前 0.5 秒', () {
      final out = applyLrcOffset('[00:10.000]词', 500);
      expect(out, '[00:09.500]词');
    });

    test('[offset:-300] 折算到每一行：时间戳往后 0.3 秒', () {
      final out = applyLrcOffset('[00:10.000]词', -300);
      expect(out, '[00:10.300]词');
    });

    test('偏移不会把时间戳压成负数', () {
      expect(applyLrcOffset('[00:00.200]词', 500), '[00:00.000]词');
    });

    test('整段流程：payload 带 offset 时，落地文本已经没有 offset 行', () {
      const payload = PluginLyricPayload(
        lyric: '[offset:+500]\n[00:10.000]词\n[00:20.000]第二句',
      );
      final text = lyricTextFromPayload(payload)!;
      expect(text.contains('offset'), isFalse);
      expect(text.split('\n').first, '[00:09.500]词');
      expect(text.split('\n').last, '[00:19.500]第二句');
    });

    test('洛雪逐字歌词（lxlyric）能降级成逐行 LRC', () {
      const enhanced = '[00:00.000]<0,36>测<36,36>试<50,60>歌<80,75>词';
      expect(lrcFromLxEnhanced(enhanced), '[00:00.000]测试歌词');
    });

    test('只给逐字歌词时也能取到文本', () {
      const payload = PluginLyricPayload(enhanced: '[00:01.000]<0,20>啊<20,20>呀');
      expect(lyricTextFromPayload(payload), '[00:01.000]啊呀');
    });

    test('只有翻译歌词时用翻译兜底', () {
      const payload = PluginLyricPayload(translation: '[00:01.00]translated');
      expect(lyricTextFromPayload(payload), '[00:01.00]translated');
    });

    test('什么都没有就是 null（不能造出空歌词去顶掉别的来源）', () {
      expect(lyricTextFromPayload(const PluginLyricPayload()), isNull);
      expect(lyricTextFromPayload(const PluginLyricPayload(lyric: '   ')), isNull);
    });
  });

  group('歌词插件配置（v0.18.5）', () {
    test('JSON 往返不丢脚本正文', () {
      const plugin = LyricsPluginConfig(
        pluginId: 'lyric.1',
        name: '测试歌词插件',
        sourceUrl: 'https://example.com/lyric.js',
        scriptBody: 'lx.send("inited", {})',
        version: '1.2.3',
      );
      final back = LyricsPluginConfig.fromJson(plugin.toJson())!;
      expect(back.pluginId, plugin.pluginId);
      expect(back.name, plugin.name);
      expect(back.scriptBody, plugin.scriptBody,
          reason: '脚本正文丢了就等于"导入了却跑不了"');
      expect(back.version, '1.2.3');
      expect(back.enabled, isTrue);
    });

    test('缺 id / 缺脚本的坏数据返回 null（跳过而不是整表丢）', () {
      expect(LyricsPluginConfig.fromJson(<String, Object?>{'name': 'x'}), isNull);
      expect(
        LyricsPluginConfig.fromJson(
            <String, Object?>{'id': 'a', 'name': 'b', 'script': '  '}),
        isNull,
      );
    });

    test('从脚本头部读 @version，读不到就是 null', () {
      const script = '/**\n * @name 某歌词插件\n * @version 0.3.1\n */\n';
      expect(pluginVersionOf(script), '0.3.1');
      expect(pluginVersionOf('var a = 1;'), isNull);
    });
  });
}
