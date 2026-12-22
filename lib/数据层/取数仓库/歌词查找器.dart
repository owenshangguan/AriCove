// 数据层：本地歌词查找器（第二次修正·整改8"歌词修复"）。
//
// 问题背景：本地明明有同名 .lrc 却不显示歌词。本查找器按成熟播放器的
// 匹配顺序穷举候选（找不到才算没有）：
//   1. 同目录 `歌名.lrc`
//   2. 同目录 `歌名 - 歌手.lrc`
//   3. 同目录 `文件名去扩展名.lrc`（文件名与标签标题不一致时兜底）
// 读取顺序优先级：本地 .lrc 文件 > 内嵌歌词（内嵌由扫描阶段读入）。
// 找到就必须显示，禁止有文件却空白；解析失败由界面层兜底显示纯文本。
//
// 编码：优先 UTF-8（allowMalformed，容错 GBK 乱码不抛异常）；
// 解析出来的纯文本即使无时间轴也能显示（无同步时间轴的兜底）。

import 'dart:convert';
import 'dart:io';

import '../../核心层/工具/应用日志.dart';
import '../数据模型/歌曲模型.dart';

/// 本地歌词查找器（LocalLyricsResolver）。
class LocalLyricsResolver {
  const LocalLyricsResolver._();

  /// 为歌曲查找本地 .lrc；返回原始文本，找不到返回 null。
  ///
  /// [embeddedLyrics]：扫描阶段已读到的内嵌歌词（本地文件优先于内嵌）。
  static Future<String?> resolveForSong(
    Song song, {
    String? embeddedLyrics,
  }) async {
    // 歌词只在"真实文件路径"上找：播放 URI 可能是 content://（媒体库授权），
    // 那种地址不能当目录用。优先 localFilePath，其次非 content 的播放地址。
    final localPath = song.localFilePath;
    final playUri = song.playableUri.uri;
    final path = (localPath != null &&
            localPath.isNotEmpty &&
            !localPath.startsWith('content://'))
        ? localPath
        : (playUri.isNotEmpty && !playUri.startsWith('content://')
            ? playUri
            : null);
    if (path == null) {
      // 拿不到真实路径（纯媒体库授权条目）→ 只能靠内嵌歌词。
      if (embeddedLyrics != null && embeddedLyrics.trim().isNotEmpty) {
        return embeddedLyrics;
      }
      return null;
    }
    final dir = path.contains('/') ? path.substring(0, path.lastIndexOf('/')) : '';
    final fileName =
        path.contains('/') ? path.substring(path.lastIndexOf('/') + 1) : path;
    final fileStem = fileName.contains('.')
        ? fileName.substring(0, fileName.lastIndexOf('.'))
        : fileName;
    final title = song.title.trim();
    final artist = song.artist?.trim();

    // 候选文件名（按优先级）：歌名 / 歌名 - 歌手 / 文件名去扩展名。
    final candidates = <String>[
      if (title.isNotEmpty) '$title.lrc',
      if (title.isNotEmpty && artist != null && artist.isNotEmpty)
        '$title - $artist.lrc',
      if (fileStem.isNotEmpty && fileStem != title) '$fileStem.lrc',
    ];

    for (final name in candidates) {
      final file = File('$dir/$name');
      if (!await file.exists()) continue;
      try {
        // 超 2MB 视为异常文件跳过。
        if (await file.length() > 2 * 1024 * 1024) continue;
        final text = utf8
            .decode(await file.readAsBytes(), allowMalformed: true)
            .trim();
        if (text.isEmpty) continue;
        AppLog.i('lyrics', '命中本地歌词', detail: name);
        return text;
      } catch (e) {
        AppLog.w('lyrics', '歌词文件读取失败', detail: '$name: $e');
      }
    }

    // 本地无文件 → 内嵌歌词兜底。
    if (embeddedLyrics != null && embeddedLyrics.trim().isNotEmpty) {
      return embeddedLyrics;
    }
    return null;
  }
}
