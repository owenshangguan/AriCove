// 核心层/工具：收听统计聚合（本周 / 本月）。
//
// 上一版这一页只有一句"暂无完整统计"，因为只存了去重后的"最近播放 id"，
// 没有时间维度就永远算不出周/月。现在按播放流水（PlayEvent）聚合：
//   播放次数 / 不同曲目数 / 累计时长 / 最常听的歌。
// 累计时长用曲库里的真实时长求和；没有时长的曲目按 0 计（不瞎估）。

import '../多语言/多语言服务.dart';
import '../../数据层/数据模型/播放日常模型.dart';
import '../../数据层/数据模型/歌曲模型.dart';

/// 周期起点（本周 = 本周一 00:00；本月 = 本月 1 日 00:00）。
DateTime periodStart(ListenStatsPeriod period, DateTime now) {
  switch (period) {
    case ListenStatsPeriod.week:
      // DateTime.weekday: 周一=1 … 周日=7。
      final monday = now.subtract(Duration(days: now.weekday - 1));
      return DateTime(monday.year, monday.month, monday.day);
    case ListenStatsPeriod.month:
      return DateTime(now.year, now.month);
  }
}

/// 聚合统计。
ListenStatsSummary summarizeListenStats({
  required List<PlayEvent> events,
  required Map<String, Song> songsById,
  required ListenStatsPeriod period,
  DateTime? now,
}) {
  final current = now ?? DateTime.now();
  final start = periodStart(period, current);

  var plays = 0;
  var seconds = 0;
  final perSong = <String, int>{};
  for (final event in events) {
    if (event.at.isBefore(start)) continue;
    plays++;
    perSong.update(event.songId, (v) => v + 1, ifAbsent: () => 1);
    final duration = songsById[event.songId]?.duration;
    if (duration != null) seconds += duration.inSeconds;
  }

  final ranked = perSong.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));

  return ListenStatsSummary(
    plays: plays,
    uniqueSongs: perSong.length,
    totalDuration: Duration(seconds: seconds),
    topSongIds: [for (final e in ranked.take(3)) e.key],
  );
}

/// 时长展示："2 小时 13 分" / "13 分" / "不足 1 分"。
String formatListenDuration(Duration d) {
  if (d.inMinutes <= 0) {
    return d.inSeconds > 0 ? t('不足 1 分') : t('0 分');
  }
  final hours = d.inHours;
  final minutes = d.inMinutes.remainder(60);
  if (hours <= 0) {
    return t('{0} 分').replaceAll('{0}', '$minutes');
  }
  return minutes == 0
      ? t('{0} 小时').replaceAll('{0}', '$hours')
      : t('{0} 小时 {1} 分')
          .replaceAll('{0}', '$hours')
          .replaceAll('{1}', '$minutes');
}
