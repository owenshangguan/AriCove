// 核心层/工具：LRC 行定位（给首页卡片、悬浮歌词、沉浸页共用）。
//
// 只做一件事：给一段 LRC 原文 + 当前播放位置，返回"此刻应该显示的那一行"。
// 时间轴解析规则：
//   · 支持 [mm:ss]、[mm:ss.xx]、[mm:ss.xxx]，一行可挂多个时间标签；
//   · 忽略 [ti:]/[ar:]/[al:]/[by:]/[offset:] 等元信息行；
//   · 纯文本歌词（无时间轴）→ 返回第一行非空内容（宁可显示一句，也不空白）。

class LyricLine {
  const LyricLine(this.time, this.text);

  final Duration time;
  final String text;
}

/// 把 LRC 原文解析为按时间排序的行列表（纯文本歌词返回空列表）。
List<LyricLine> parseLrcLines(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const <LyricLine>[];
  final out = <LyricLine>[];
  final tagPattern = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
  for (final line in raw.split('\n')) {
    final matches = tagPattern.allMatches(line);
    if (matches.isEmpty) continue;
    final text = line.replaceAll(tagPattern, '').trim();
    if (text.isEmpty) continue;
    for (final m in matches) {
      final minutes = int.tryParse(m.group(1) ?? '') ?? 0;
      final seconds = int.tryParse(m.group(2) ?? '') ?? 0;
      final fracRaw = m.group(3);
      var millis = 0;
      if (fracRaw != null && fracRaw.isNotEmpty) {
        // 两位 = 百分秒，三位 = 毫秒。
        millis = fracRaw.length == 1
            ? int.parse(fracRaw) * 100
            : fracRaw.length == 2
                ? int.parse(fracRaw) * 10
                : int.parse(fracRaw);
      }
      out.add(LyricLine(
        Duration(minutes: minutes, seconds: seconds, milliseconds: millis),
        text,
      ));
    }
  }
  out.sort((a, b) => a.time.compareTo(b.time));
  return out;
}

/// 当前应显示的一行（无时间轴时返回首行；完全没歌词返回 null）。
String? lyricLineAt(String? raw, Duration position) {
  final lines = parseLrcLines(raw);
  if (lines.isEmpty) {
    if (raw == null) return null;
    for (final line in raw.split('\n')) {
      final t = line.replaceAll(RegExp(r'\[[^\]]*\]'), '').trim();
      if (t.isNotEmpty) return t;
    }
    return null;
  }
  String? current;
  for (final line in lines) {
    if (line.time <= position) {
      current = line.text;
    } else {
      break;
    }
  }
  // 还没到第一句：显示第一句，避免首页卡片空着。
  return current ?? lines.first.text;
}
