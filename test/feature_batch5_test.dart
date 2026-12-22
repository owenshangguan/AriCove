// 第五批功能测试：歌词行定位、收听统计聚合、下载偏好持久化、播放流水。
//
// 文件名保持 ASCII（中文名会被 `flutter test` 全量扫描漏掉）。

import 'package:flutter_test/flutter_test.dart';

import 'package:local_music_player/核心层/工具/歌词行.dart';
import 'package:local_music_player/核心层/工具/收听统计.dart';
import 'package:local_music_player/数据层/数据模型/播放日常模型.dart';
import 'package:local_music_player/数据层/数据模型/歌曲模型.dart';
import 'package:local_music_player/功能模块/设置/下载设置页.dart';

Song _song(String id, {int seconds = 200}) => Song(
      songId: id,
      title: id,
      playableUri: const PlayableUri(
        uri: '/tmp/a.mp3',
        sourceType: PlaySourceType.localFile,
      ),
      duration: Duration(seconds: seconds),
    );

void main() {
  group('歌词行定位', () {
    const lrc = '[ti:测试]\n[00:00.00]第一句\n[00:05.50]第二句\n[00:12.00]第三句';

    test('按播放位置取当前行', () {
      expect(lyricLineAt(lrc, Duration.zero), '第一句');
      expect(lyricLineAt(lrc, const Duration(seconds: 6)), '第二句');
      expect(lyricLineAt(lrc, const Duration(seconds: 20)), '第三句');
    });

    test('还没唱到第一句时显示第一句（首页卡片不空着）', () {
      // 负值位置（seek 前的边界）不应返回 null。
      expect(lyricLineAt(lrc, const Duration(seconds: -1)), '第一句');
    });

    test('无时间轴的纯文本返回首句；空歌词返回 null', () {
      expect(lyricLineAt('只有一句清唱\n第二句', Duration.zero), '只有一句清唱');
      expect(lyricLineAt(null, Duration.zero), isNull);
      expect(lyricLineAt('   ', Duration.zero), isNull);
    });

    test('一行挂多个时间标签会展开成多行', () {
      final lines = parseLrcLines('[00:01.00][00:03.00]重复句');
      expect(lines.length, 2);
      expect(lines.first.time, const Duration(seconds: 1));
      expect(lines.last.time, const Duration(seconds: 3));
    });
  });

  group('收听统计', () {
    final byId = {
      'a': _song('a', seconds: 180),
      'b': _song('b', seconds: 240),
    };

    test('本周只统计本周一的零点之后', () {
      // 2026-11-25 是周三；本周一为 2026-11-23。
      final now = DateTime(2026, 11, 25, 12);
      final events = [
        PlayEvent(songId: 'a', at: DateTime(2026, 11, 25, 9)),
        PlayEvent(songId: 'a', at: DateTime(2026, 11, 24, 9)),
        // 上周日 → 不计入本周
        PlayEvent(songId: 'b', at: DateTime(2026, 11, 22, 9)),
      ];
      final week = summarizeListenStats(
        events: events,
        songsById: byId,
        period: ListenStatsPeriod.week,
        now: now,
      );
      expect(week.plays, 2);
      expect(week.uniqueSongs, 1);
      expect(week.totalDuration, const Duration(seconds: 360));
      expect(week.topSongIds, ['a']);
    });

    test('本月从 1 日零点起算，并给出最常听前三', () {
      final now = DateTime(2026, 11, 25, 12);
      final events = [
        PlayEvent(songId: 'b', at: DateTime(2026, 11, 2)),
        PlayEvent(songId: 'b', at: DateTime(2026, 11, 3)),
        PlayEvent(songId: 'a', at: DateTime(2026, 11, 4)),
        // 上个月 → 不计入
        PlayEvent(songId: 'a', at: DateTime(2026, 10, 31, 23, 59)),
      ];
      final month = summarizeListenStats(
        events: events,
        songsById: byId,
        period: ListenStatsPeriod.month,
        now: now,
      );
      expect(month.plays, 3);
      expect(month.uniqueSongs, 2);
      expect(month.totalDuration, const Duration(seconds: 240 * 2 + 180));
      expect(month.topSongIds.first, 'b');
      expect(month.topSongIds.length, 2);
    });

    test('没有记录时 isEmpty 为真（页面据此显示空态而不是 0 小时）', () {
      final empty = summarizeListenStats(
        events: const [],
        songsById: byId,
        period: ListenStatsPeriod.week,
      );
      expect(empty.isEmpty, isTrue);
      expect(empty.plays, 0);
    });

    test('时长文案：分/小时/不足一分', () {
      expect(formatListenDuration(Duration.zero), '0 分');
      expect(formatListenDuration(const Duration(seconds: 20)), '不足 1 分');
      expect(formatListenDuration(const Duration(minutes: 13)), '13 分');
      expect(formatListenDuration(const Duration(hours: 2, minutes: 5)),
          '2 小时 5 分');
      expect(formatListenDuration(const Duration(hours: 2)), '2 小时');
    });
  });

  group('下载偏好', () {
    test('JSON 往返不丢字段，并发数被夹紧到 1–3', () {
      const data = DownloadSettingsData(
        bitrate: 320,
        wifiOnly: false,
        concurrency: 2,
        directory: '/storage/emulated/0/Download',
        pattern: DownloadNamePattern.titleArtist,
      );
      final restored = DownloadSettingsData.fromJson(data.toJson());
      expect(restored.bitrate, 320);
      expect(restored.wifiOnly, isFalse);
      expect(restored.pattern, DownloadNamePattern.titleArtist);
      expect(restored.directory, data.directory);

      final clamped = DownloadSettingsData.fromJson(
          const {'concurrency': 9, 'pattern': 'unknown'});
      expect(clamped.concurrency, 3);
      // 未知命名规则回落默认，不崩。
      expect(clamped.pattern, DownloadNamePattern.artistTitle);
      // 缺省字段用默认值。
      expect(clamped.bitrate, 0);
      expect(clamped.wifiOnly, isTrue);
    });
  });

  group('播放流水', () {
    test('PlayEvent 序列化往返', () {
      final event =
          PlayEvent(songId: 'a', at: DateTime(2026, 11, 25, 10, 30));
      final restored = PlayEvent.fromJson(event.toJson());
      expect(restored, isNotNull);
      expect(restored!.songId, 'a');
      expect(restored.at, event.at);
    });

    test('坏数据返回 null 而不是抛异常', () {
      expect(PlayEvent.fromJson(null), isNull);
      expect(PlayEvent.fromJson({'id': 1}), isNull);
      expect(PlayEvent.fromJson({'id': 'a', 'at': 'x'}), isNull);
    });
  });
}
