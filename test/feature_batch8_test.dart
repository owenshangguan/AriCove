// 第八批整改的回归测试：材质收敛 / 光斑三参数 / 卡片底色 /
// 自适应字色可读性 / JS 音源解析 / 问候语顺序 / 解码格式样本。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_music_player/核心层/工具/对比色工具.dart';
import 'package:local_music_player/核心层/主题/自适应字色.dart';
import 'package:local_music_player/共用组件/设计令牌.dart';
import 'package:local_music_player/数据层/数据模型/外观自定义模型.dart';
import 'package:local_music_player/数据层/数据模型/问候与天气模型.dart';
import 'package:local_music_player/数据层/取数仓库/源配置文本解析.dart';
import 'package:local_music_player/数据层/取数仓库/音频格式探测.dart';

void main() {
  group('材质收敛为 6 种', () {
    test('只剩纯色 / 毛玻璃 / 亮光釉 / 皮革 / 丝绸 / 陶瓷哑光', () {
      expect(TextureKind.values.length, 6);
      expect(
        TextureKind.values.map(textureKindLabel).toList(),
        ['纯色', '毛玻璃', '亮光釉', '皮革', '丝绸', '陶瓷哑光'],
      );
    });

    test('被裁掉的旧材质名仍能解析（老设置文件不炸）', () {
      expect(textureKindFromName('marble'), TextureKind.ceramicGlaze);
      expect(textureKindFromName('terrazzo'), TextureKind.ceramicMatte);
      expect(textureKindFromName('brushedMetal'), TextureKind.plain);
      expect(textureKindFromName('neonEdge'), TextureKind.plain);
      expect(textureKindFromName('leather'), TextureKind.leather);
    });
  });

  group('中间层光斑三参数与卡片底色', () {
    test('光斑强弱 / 刷新时间 / 覆盖范围有安全默认值', () {
      const settings = AppearanceSettings();
      expect(settings.ambientSpotStrength, greaterThan(0));
      expect(settings.ambientSpotPeriodSeconds, inInclusiveRange(8, 120));
      expect(settings.ambientSpotScale, 1.0);
      expect(settings.cardColorArgb, isNull);
    });

    test('copyWith 能写入并清除卡片底色', () {
      const settings = AppearanceSettings();
      final colored = settings.copyWith(cardColorArgb: 0xFF223344);
      expect(colored.cardColorArgb, 0xFF223344);
      final cleared = colored.copyWith(clearCardColor: true);
      expect(cleared.cardColorArgb, isNull);
    });
  });

  group('自适应字色（取主题色反明度 / 反色）', () {
    test('反色结果与背景对比度不低于 3.0（任何主题色都不能看不见字）', () {
      const accents = [
        Color(0xFFE8C547), // 亮黄
        Color(0xFF4A6FE3), // 蓝
        Color(0xFF1D1D1D), // 近黑
        Color(0xFFF2F2F2), // 近白
        Color(0xFFB23A48), // 酒红
      ];
      for (final accent in accents) {
        for (final dark in [true, false]) {
          final color = adaptiveTextColor(
            accent: accent,
            dark: dark,
            invertHue: true,
            invertLightness: true,
          );
          final bg =
              dark ? AppColors.darkBackground : AppColors.lightBackground;
          expect(contrastRatio(color, bg), greaterThanOrEqualTo(3.0),
              reason: 'accent=$accent dark=$dark 结果不可读');
        }
      }
    });

    test('两个开关都关时原样返回基础字色', () {
      const base = Color(0xFF123456);
      final color = adaptiveTextColor(
        accent: const Color(0xFFFF0000),
        dark: false,
        invertHue: false,
        invertLightness: false,
        baseColor: base,
      );
      expect(color, base);
    });
  });

  group('音源导入：JS 源不再被当成 YAML', () {
    test('块注释开头的 .js 文件按 JS 解析', () {
      const js = '''/**
 * 念心音源 原生平台接口
 */
module.exports = {
  name: '念心音源',
  version: '1.0',
  url: 'https://api.example.com/music',
};''';
      final format = detectSourceFormat(js, fileName: '念心音源.js');
      expect(format, 'js');
      final map = parseSourceText(js, format);
      final draft = buildSourceDraft(map, format: format);
      expect(draft.name, '念心音源');
      expect(draft.url, 'https://api.example.com/music');
    });

    test('单引号 + 裸键 + 尾逗号也能读出来', () {
      const js = "const cfg = { name: '某某音源', baseUrl: 'https://a.b.com', };";
      final format = detectSourceFormat(js, fileName: 'cfg.js');
      final map = parseSourceText(js, format);
      final draft = buildSourceDraft(map, format: format);
      expect(draft.name, '某某音源');
      expect(draft.url, 'https://a.b.com');
    });

    test('在线地址带 query 时扩展名仍能识别', () {
      expect(
        detectSourceFormat('module.exports = {}',
            fileName: 'https://a.com/s.js?token=9'),
        'js',
      );
    });
  });

  group('问候语', () {
    test('天气在前、问候在后（用户要求"问候语写在天气后面"）', () {
      expect(GreetingTexts.weatherTemplate, '{weather} · {greeting}');
    });

    test('每个时段至少 3 条轮换文案，且首条是用户指定文案', () {
      expect(
        GreetingTexts.bySlot[TimeSlot.earlyMorning]!.first,
        '早呀，你像日出一样耀眼',
      );
      expect(
        GreetingTexts.bySlot[TimeSlot.night]!.first,
        '晚上好，这一刻我在你的眼睛里',
      );
      for (final slot in TimeSlot.values) {
        expect(GreetingTexts.bySlot[slot], isNotNull);
        expect(GreetingTexts.bySlot[slot]!.length, greaterThanOrEqualTo(3),
            reason: '$slot 文案太少');
      }
    });
  });

  group('解码格式自检', () {
    test('样本表覆盖常见格式且资源路径在 audio_probe 下', () {
      expect(kAudioFormatSamples.length, greaterThanOrEqualTo(7));
      for (final sample in kAudioFormatSamples) {
        expect(sample.asset, startsWith('assets/audio_probe/'));
      }
    });

    test('扩展名 → 格式 id 映射', () {
      expect(audioFormatIdOfExtension('.mp3'), 'mp3');
      expect(audioFormatIdOfExtension('M4A'), 'aac');
      expect(audioFormatIdOfExtension('aac'), 'aac');
      expect(audioFormatIdOfExtension('opus'), 'opus');
      expect(audioFormatIdOfExtension('wma'), 'wma');
      expect(audioFormatIdOfExtension('wv'), 'wavPack');
      expect(audioFormatIdOfExtension('tta'), 'tta');
      expect(audioFormatIdOfExtension('aiff'), 'aiff');
      expect(audioFormatIdOfExtension('mka'), 'mka');
      expect(audioFormatIdOfExtension('caf'), 'caf');
      expect(audioFormatIdOfExtension('rmvb'), isNull);
    });

    test('没有结果 / 结果不全 / 超 30 天时才需要重测', () {
      expect(AudioFormatProbe.shouldRun(null), isTrue);
      final full = AudioFormatProbeResult(
        support: {for (final s in kAudioFormatSamples) s.id: true},
        at: DateTime.now(),
      );
      expect(AudioFormatProbe.shouldRun(full), isFalse);
      final stale = AudioFormatProbeResult(
        support: {for (final s in kAudioFormatSamples) s.id: true},
        at: DateTime.now().subtract(const Duration(days: 31)),
      );
      expect(AudioFormatProbe.shouldRun(stale), isTrue);
      final partial = AudioFormatProbeResult(
        support: const {'mp3': true},
        at: DateTime.now(),
      );
      expect(AudioFormatProbe.shouldRun(partial), isTrue);
    });
  });
}
