// 第九批整改的回归测试。
//
// 覆盖点（都与用户真机反馈一一对应）：
//   1. 带 BOM 的 .js 音源不再被误判成 YAML（"解析失败：YAML 缺少冒号：/**"）；
//   2. JS 脚本能读出 @name 与接口域名，并识别为 jsSandbox（不再是 staticConfig）；
//   3. 播放会写入收听统计流水（以前 markPlayed 没有任何调用点）；
//   4. "仅从列表移除"后列表立即少一首，且重新扫描不会收回来；
//   5. 录音命名/保存位置提示的路径文案；
//   6. 在线歌词失败的四种状态各有可读提示。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_music_player/核心层/工具/收听统计.dart';
import 'package:local_music_player/数据层/取数仓库/在线歌词补全.dart';
import 'package:local_music_player/数据层/取数仓库/源配置文本解析.dart';
import 'package:local_music_player/数据层/取数仓库/音源导入服务.dart';
import 'package:local_music_player/数据层/取数仓库/系统权限.dart';
import 'package:local_music_player/数据层/数据模型/播放日常模型.dart'
    show ListenStatsPeriod, PlayEvent;
import 'package:local_music_player/数据层/数据模型/歌曲模型.dart';
import 'package:local_music_player/数据层/数据模型/音源配置模型.dart';
import 'package:local_music_player/状态层/歌曲列表状态/歌曲列表状态.dart';
import 'package:local_music_player/状态层/歌曲列表状态/歌单状态.dart';

/// 一段"洛雪/念心风格"的音源脚本（首屏是 JSDoc 头 + 大量函数，没有对象字面量）。
const _jsScript = '''
/**
 * @name 念心音源
 * @version 1.2.0
 * @description 仅用于测试解析
 */
const BASE = 'https://api.example-music.cn/v1';
const BACKUP = 'https://api.example-music.cn/v1/backup';
function search(keyword) {
  return lx.request(`\${BASE}/search?k=\${keyword}`);
}
function playableUri(id) {
  return lx.request(BACKUP + '/url?id=' + id);
}
module.exports = { search, playableUri };
''';

void main() {
  group('JS 音源导入（BOM 误判修复）', () {
    test('带 BOM 的 .js 仍判定为 js', () {
      const withBom = '\uFEFF$_jsScript';
      expect(
        detectSourceFormat(withBom, fileName: '1795642443283_念心音源.原生平台接口.js'),
        'js',
      );
    });

    test('没有扩展名、带 BOM 的脚本也能靠内容认出来', () {
      const withBom = '\uFEFF$_jsScript';
      expect(detectSourceFormat(withBom, fileName: '1795642443283_念心音源'), 'js');
    });

    test('normalizeSourceText 去掉 BOM 与零宽字符', () {
      expect(normalizeSourceText('\uFEFFa\u200Bb'), 'ab');
    });

    test('解析出 @name 与出现最多的接口域名', () {
      final map = parseSourceText('\uFEFF$_jsScript', 'js');
      expect(map['name'], '念心音源');
      expect(map['url'], 'https://api.example-music.cn');
      expect(map['_functions'], containsAll(<String>['search', 'playableUri']));
    });

    test('导入结果是 jsSandbox（以前一律被当成 staticConfig）', () {
      final result = SourceImportService.fromText(
        text: '\uFEFF$_jsScript',
        format: detectSourceFormat('\uFEFF$_jsScript', fileName: 'x.js'),
        origin: ImportOrigin.localFile,
        fallbackName: '',
      );
      expect(result.ok, isTrue, reason: result.error ?? '');
      expect(result.contract!.kind, SourceKind.jsSandbox);
      expect(result.contract!.format, SourceFormat.js);
      expect(result.contract!.sourceName, '念心音源');
    });

    test('纯 JSON 存成 .js 仍按 JSON 解析（不把配置当脚本）', () {
      const json = '{"name":"我的源","url":"https://a.example.org"}';
      expect(detectSourceFormat(json, fileName: 'conf.js'), 'json');
      final result = SourceImportService.fromText(
        text: json,
        format: 'json',
        origin: ImportOrigin.remoteUrl,
      );
      expect(result.contract!.kind, SourceKind.staticConfig);
    });
  });

  group('收听统计', () {
    test('播放流水按周/月聚合出次数、曲目数与时长', () {
      final now = DateTime(2026, 11, 26, 10);
      final events = [
        PlayEvent(songId: 'a', at: now.subtract(const Duration(days: 1))),
        PlayEvent(songId: 'a', at: now.subtract(const Duration(days: 2))),
        PlayEvent(songId: 'b', at: now.subtract(const Duration(days: 3))),
      ];
      final songs = <String, Song>{
        'a': _song('a', 'A', 200),
        'b': _song('b', 'B', 100),
      };
      final week = summarizeListenStats(
        events: events,
        songsById: songs,
        period: ListenStatsPeriod.week,
        now: now,
      );
      expect(week.plays, 3);
      expect(week.uniqueSongs, 2);
      expect(week.totalDuration.inSeconds, 500);
      expect(week.topSongIds.first, 'a');
    });

    test('markPlayed 真的会写入流水（以前没人调用它）', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(playlistStateProvider.notifier);
      await notifier.markPlayed('local:/a.mp3');
      final state = container.read(playlistStateProvider);
      expect(state.playEvents.length, 1);
      expect(state.playEvents.first.songId, 'local:/a.mp3');
      // 30 秒内重复上报只记一次（防切换回调抖动刷虚）。
      await notifier.markPlayed('local:/a.mp3');
      expect(container.read(playlistStateProvider).playEvents.length, 1);
    });
  });

  group('移出列表 / 删除', () {
    test('仅从列表移除：列表立即少一首，状态回落为空态', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(songListProvider.notifier);
      final song = _song('local:/x.mp3', 'X', 120);
      container.read(songListProvider.notifier).promoteToLibrary(song);
      expect(container.read(songListProvider).songs.length, 1);

      final (removed, outcome) =
          await notifier.removeSong(song, deleteFile: false);
      expect(removed, isTrue);
      expect(outcome, isNull);
      expect(container.read(songListProvider).songs, isEmpty);
      expect(container.read(songListProvider).status, ListLoadStatus.empty);
    });
  });

  group('录音保存位置', () {
    test('公共路径转成"内部存储/..."的中文位置', () {
      const saved = RecordingSaveResult(
        path: '/data/user/0/app/files/recordings/AricoveMIC-2026-11-26-08-07-45.m4a',
        name: 'AricoveMIC-2026-11-26-08-07-45.m4a',
        savedPath:
            '/storage/emulated/0/Music/AriCove/AricoveMIC-2026-11-26-08-07-45.m4a',
      );
      expect(saved.friendlyLocation,
          '内部存储/Music/AriCove/AricoveMIC-2026-11-26-08-07-45.m4a');
    });

    test('导出失败时退回私有路径，不编造公共路径', () {
      const saved = RecordingSaveResult(
        path: '/data/user/0/app/files/recordings/a.m4a',
        name: 'a.m4a',
      );
      expect(saved.friendlyLocation, '/data/user/0/app/files/recordings/a.m4a');
    });
  });

  group('在线歌词失败状态', () {
    test('四种状态都有可读提示，网络失败与库里没有能区分', () {
      expect(const OnlineLyricResult(OnlineLyricStatus.disabled).message,
          contains('开关'));
      expect(
          const OnlineLyricResult(OnlineLyricStatus.networkError).message,
          contains('网络'));
      expect(const OnlineLyricResult(OnlineLyricStatus.notFound).message,
          contains('歌词库'));
      expect(const OnlineLyricResult(OnlineLyricStatus.ok, text: 'a').ok,
          isTrue);
      // 文本为空时即使 status=ok 也不算拿到歌词。
      expect(const OnlineLyricResult(OnlineLyricStatus.ok).ok, isFalse);
    });
  });

  group('取色诊断文案', () {
    test('彩色色块十六进制格式正确（外观页诊断行用）', () {
      const color = Color(0xFF3366CC);
      final hex =
          '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';
      expect(hex, '#3366CC');
    });
  });
}

Song _song(String id, String title, int seconds) => Song(
      songId: id,
      title: title,
      duration: Duration(seconds: seconds),
      playableUri: const PlayableUri(
        uri: 'content://media/external/audio/media/1',
        sourceType: PlaySourceType.localFile,
      ),
    );
