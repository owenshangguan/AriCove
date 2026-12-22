// 数据层/取数仓库：媒体补齐服务（封面 + 歌词）。
//
// 用户反馈（第七批）：「下载设置里再给一个 同时下载封面与歌词的按钮，并且实现该功能」。
//
// 诚实边界：当前没有可用的在线音源，所以"下载音频文件"这条链路还不存在。
// 但"封面 + 歌词"两样是**现在就能真做**的：
//   · 封面：从音频文件内嵌图提取（CoverBridge），缓存到私有目录；
//   · 歌词：本地没有 .lrc/内嵌歌词时，从 LRCLIB 拉取并缓存（只取纯文本歌词）。
// 于是这个服务对"整个曲库"逐首补齐，进度与结果如实回传（成功/跳过/失败数量），
// 不做假进度条。将来音源接入后，下载单曲时复用同一套补齐逻辑。

import '../数据模型/歌曲模型.dart';
import '../../核心层/工具/应用日志.dart';
import '在线歌词补全.dart';
import '封面仓库.dart';

class MediaEnrichResult {
  const MediaEnrichResult({
    required this.total,
    required this.coverOk,
    required this.lyricOk,
    required this.skipped,
  });

  final int total;

  /// 成功拿到封面的数量（含已有缓存）。
  final int coverOk;

  /// 成功拿到歌词的数量（含已有缓存）。
  final int lyricOk;

  /// 两样都没有的数量（无内嵌封面 + 歌词库也没有）。
  final int skipped;

  bool get allGood => total > 0 && skipped == 0;
}

class MediaEnrichService {
  MediaEnrichService._();

  /// 逐首补齐；[onProgress] 每首回调一次（done, total, 当前歌名）。
  ///
  /// [withCover]/[withLyrics]：只补需要的部分（用户在设置里可以分别关掉）。
  static Future<MediaEnrichResult> run(
    List<Song> songs, {
    bool withCover = true,
    bool withLyrics = true,
    void Function(int done, int total, String title)? onProgress,
  }) async {
    var coverOk = 0;
    var lyricOk = 0;
    var skipped = 0;
    final total = songs.length;
    for (var i = 0; i < total; i++) {
      final song = songs[i];
      var gotCover = false;
      var gotLyric = false;
      if (withCover) {
        try {
          final path = await CoverStore.instance.coverFor(song);
          gotCover = path != null && path.isNotEmpty;
          if (gotCover) coverOk++;
        } catch (e) {
          AppLog.w('enrich', '封面补齐失败', detail: '${song.title}: $e');
        }
      }
      if (withLyrics) {
        try {
          final text = await OnlineLyricsService.fetchForSong(
            songId: song.songId,
            title: song.title,
            artist: song.artist,
            album: song.album,
            duration: song.duration,
          );
          gotLyric = text != null && text.trim().isNotEmpty;
          if (gotLyric) lyricOk++;
        } catch (e) {
          AppLog.w('enrich', '歌词补齐失败', detail: '${song.title}: $e');
        }
      }
      if (!gotCover && !gotLyric) skipped++;
      onProgress?.call(i + 1, total, song.title);
    }
    AppLog.i('enrich',
        '补齐完成：共 $total 首，封面 $coverOk，歌词 $lyricOk，都没有 $skipped');
    return MediaEnrichResult(
      total: total,
      coverOk: coverOk,
      lyricOk: lyricOk,
      skipped: skipped,
    );
  }
}
