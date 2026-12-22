// 第四批功能测试：媒体库扫描、EQ 曲线、悬浮歌词配置、字体解析。
//
// 文件名保持 ASCII：中文文件名会被 `flutter test` 的全量扫描漏掉
// （单跑能过、全量不执行——之前踩过这个坑）。

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';

import 'package:local_music_player/数据层/取数仓库/媒体库查询.dart';
import 'package:local_music_player/数据层/取数仓库/本地扫描服务.dart';
import 'package:local_music_player/数据层/数据模型/均衡器模型.dart';
import 'package:local_music_player/数据层/数据模型/悬浮歌词模型.dart';
import 'package:local_music_player/核心层/主题/字体配置.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('aricove/mediastore');

  setUp(() {
    MediaStoreQuery.debugForceSupported = true;
  });

  tearDown(() {
    MediaStoreQuery.debugForceSupported = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('媒体库扫描', () {
    test('MediaStore 条目归一为可播放歌曲（MP3 + FLAC 都能扫到）', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'queryAudio') {
          return <Map<String, Object?>>[
            {
              'id': 11,
              'uri': 'content://media/external/audio/media/11',
              'displayName': '晴天.mp3',
              'title': '晴天',
              'artist': '周杰伦',
              'album': '叶惠美',
              'durationMs': 269000,
              'size': 4300000,
              'mimeType': 'audio/mpeg',
              'data': '/storage/emulated/0/Music/晴天.mp3',
              'track': 3,
              'year': 2003,
            },
            {
              'id': 12,
              'uri': 'content://media/external/audio/media/12',
              'displayName': 'Blue.flac',
              'title': 'Blue',
              'artist': '<unknown>',
              'album': null,
              'durationMs': 180000,
              'size': 25000000,
              'mimeType': 'audio/flac',
              'data': '/storage/emulated/0/Music/Blue.flac',
              'track': 0,
              'year': 0,
            },
          ];
        }
        if (call.method == 'hasAllFilesAccess') return false;
        return null;
      });

      final result = await LocalScanService.instance.scan();
      expect(result.libraryCount, 2, reason: '两首音频都应进曲库');

      final first = result.librarySongs
          .firstWhere((e) => e.song.title == '晴天')
          .song;
      // 播放走 content://（分区存储最稳），文件路径单独保留给歌词查找/写标签。
      expect(first.playableUri.uri.startsWith('content://'), isTrue);
      expect(first.localFilePath, '/storage/emulated/0/Music/晴天.mp3');
      expect(first.artist, '周杰伦');
      expect(first.album, '叶惠美');
      expect(first.duration?.inSeconds, 269);
      expect(first.year, 2003);

      // "<unknown>" 不能原样进 UI。
      final second =
          result.librarySongs.firstWhere((e) => e.song.title == 'Blue').song;
      expect(second.artist, isNull);
      expect(second.album, isNull);
    });

    test('时长过短的条目归入"录音及其他"，不进正式曲库', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'queryAudio') {
          return <Map<String, Object?>>[
            {
              'id': 21,
              'uri': 'content://media/external/audio/media/21',
              'displayName': '录音 001.m4a',
              'title': '录音 001',
              'durationMs': 3000,
              'size': 60000,
              'data': '/storage/emulated/0/Recordings/录音 001.m4a',
            },
          ];
        }
        if (call.method == 'hasAllFilesAccess') return false;
        return null;
      });

      final result = await LocalScanService.instance.scan();
      expect(result.libraryCount, 0);
      expect(result.archivedSongs.length, 1);
    });
  });

  group('均衡器预设', () {
    test('内置预设是真实曲线（不是全 0 的假数据）', () {
      final presets = EqBuiltInPresets.build();
      expect(presets.length, greaterThan(0));
      for (final preset in presets) {
        expect(preset.gains.length, EqBands.count);
        expect(preset.gains.any((g) => g.abs() > 0.1), isTrue,
            reason: '${preset.name} 的曲线不应全为 0');
      }
    });

    test('应用预设后生效增益随之变化，且长度始终为 12', () {
      final preset = EqBuiltInPresets.build().firstWhere(
        (p) => p.name == '低音增强',
      );
      const initial = EqSettings();
      final applied = initial.applyPreset(preset);
      expect(applied.effectiveGains.length, EqBands.count);
      expect(applied.effectiveGains.first, greaterThan(0));
    });
  });

  group('悬浮歌词配置', () {
    test('越界参数被夹紧（字号/透明度/宽度/速度）', () {
      const raw = FloatingLyricsConfig(
        fontSize: 999,
        opacity: 3,
        maxWidthRatio: 5,
        scrollSpeed: 9,
        positionX: -2,
      );
      final safe = raw.sanitized();
      expect(safe.fontSize, lessThanOrEqualTo(48));
      expect(safe.opacity, lessThanOrEqualTo(1.0));
      expect(safe.maxWidthRatio, lessThanOrEqualTo(1.0));
      expect(safe.scrollSpeed, lessThanOrEqualTo(2.0));
      expect(safe.positionX, 0.0);
    });

    test('未启用时解析为关闭；安卓启用时为桌面形态', () {
      const off = FloatingLyricsConfig();
      expect(
        off.resolveMode(FloatingLyricsCapability.byPlatform['android']!).name,
        FloatingLyricsMode.off.name,
      );
      const on = FloatingLyricsConfig(enabled: true);
      expect(
        on.resolveMode(FloatingLyricsCapability.byPlatform['android']!).name,
        FloatingLyricsMode.desktopOverlay.name,
      );
      expect(
        on.resolveMode(FloatingLyricsCapability.byPlatform['windows']!).name,
        FloatingLyricsMode.inAppOverlay.name,
      );
    });
  });

  group('字体导入解析', () {
    test('去掉原生导入加的时间戳前缀，派生出唯一字体族名', () {
      final font = ImportedFont.fromPath(
        '/data/user/0/app/files/fonts/1732512345678_霞鹜文楷.ttf',
      );
      expect(font.displayName, '霞鹜文楷');
      expect(font.family, contains('霞鹜文楷'));
      expect(font.path.endsWith('.ttf'), isTrue);
    });
  });
}
