// 状态层：封面 / 歌词补齐队列（v0.11.0）。
//
// 用户反馈原文：
//   "用户点击补齐封面与歌词时 要保持下载状态 不能被打断 即使用户退出这个页面依然在后台下载，
//    我刚才点击下载 然后返回了一下桌面 再进来之后又变成0了 又得重新下载，
//    已经下载了封面和歌词的 把它们记住 跟歌曲绑定在一起 播放的时候直接调用，
//    检测到下载过的并且已经有本地可用的文件了 就不要再继续下载……"
//
// 根因：上一版把进度写在**页面**的 setState 里，`MediaEnrichService.run` 也用页面
// 的闭包回调更新进度。一离开页面，State 被销毁 → 进度归零、循环里每帧都
// `if (!mounted) return` → 等于**下载直接停了**。
//
// 现在：
//   · 任务跑在全局 Provider 里，页面只是"看进度"，退出/重进不影响；
//   · 每首先查本地是否已有（封面索引 / 歌词缓存）→ 有就跳过，不重复下载；
//   · 结果落盘（已补齐清单），下次启动也知道哪些不用再补。

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../数据层/数据模型/歌曲模型.dart';
import '../../数据层/取数仓库/封面仓库.dart';
import '../../数据层/取数仓库/在线歌词补全.dart';
import '../../核心层/工具/应用日志.dart';

/// 补齐进度（不可变；页面 watch 这一个对象）。
class EnrichProgress {
  const EnrichProgress({
    this.running = false,
    this.total = 0,
    this.done = 0,
    this.coverOk = 0,
    this.lyricOk = 0,
    this.skipped = 0,
    this.current = '',
    this.cancelled = false,
    this.finishedAt,
  });

  /// 是否正在跑。
  final bool running;

  /// 本次任务总曲数。
  final int total;

  /// 已处理曲数（含跳过）。
  final int done;

  /// 有封面的曲数（含"本来就有"）。
  final int coverOk;

  /// 有歌词的曲数（含"本来就有"）。
  final int lyricOk;

  /// 两样都没有的曲数。
  final int skipped;

  /// 当前正在处理的歌名（进度条下方显示）。
  final String current;

  /// 是否被用户取消（区分"跑完了"与"中途停了"）。
  final bool cancelled;

  /// 本次结束时间（null = 从没跑过）。
  final DateTime? finishedAt;

  double get ratio => total == 0 ? 0 : (done / total).clamp(0.0, 1.0);

  EnrichProgress copyWith({
    bool? running,
    int? total,
    int? done,
    int? coverOk,
    int? lyricOk,
    int? skipped,
    String? current,
    bool? cancelled,
    DateTime? finishedAt,
  }) {
    return EnrichProgress(
      running: running ?? this.running,
      total: total ?? this.total,
      done: done ?? this.done,
      coverOk: coverOk ?? this.coverOk,
      lyricOk: lyricOk ?? this.lyricOk,
      skipped: skipped ?? this.skipped,
      current: current ?? this.current,
      cancelled: cancelled ?? this.cancelled,
      finishedAt: finishedAt ?? this.finishedAt,
    );
  }
}

class EnrichController extends Notifier<EnrichProgress> {
  bool _cancelRequested = false;

  @override
  EnrichProgress build() => const EnrichProgress();

  /// 开始（或继续）补齐。已在跑时直接返回，不会开第二个任务。
  Future<void> start(
    List<Song> songs, {
    bool withCover = true,
    bool withLyrics = true,
  }) async {
    if (state.running || songs.isEmpty) return;
    _cancelRequested = false;
    var coverOk = 0;
    var lyricOk = 0;
    var skipped = 0;
    state = EnrichProgress(running: true, total: songs.length);
    AppLog.i('enrich', '开始补齐', detail: '共 ${songs.length} 首');

    for (var i = 0; i < songs.length; i++) {
      if (_cancelRequested) break;
      final song = songs[i];
      state = state.copyWith(current: song.title);
      var gotCover = false;
      var gotLyric = false;

      if (withCover) {
        // 已在索引里 / 文件还在 → 直接用，不重复提取。
        final known = await CoverStore.instance.cachedPathFor(song);
        if (known != null) {
          gotCover = true;
        } else {
          try {
            final path = await CoverStore.instance.coverFor(song);
            gotCover = path != null && path.isNotEmpty;
          } catch (e) {
            AppLog.w('enrich', '封面补齐失败', detail: '${song.title}: $e');
          }
        }
        if (gotCover) coverOk++;
      }

      if (withLyrics) {
        // 本地已有歌词缓存 → 跳过；否则才联网。
        if (await OnlineLyricsService.hasCache(song.songId)) {
          gotLyric = true;
        } else {
          try {
            final text = await OnlineLyricsService.fetchForSong(
              songId: song.songId,
              title: song.title,
              artist: song.artist,
              album: song.album,
              duration: song.duration,
            );
            gotLyric = text != null && text.trim().isNotEmpty;
          } catch (e) {
            AppLog.w('enrich', '歌词补齐失败', detail: '${song.title}: $e');
          }
        }
        if (gotLyric) lyricOk++;
      }

      if (!gotCover && !gotLyric) skipped++;
      state = state.copyWith(
        done: i + 1,
        coverOk: coverOk,
        lyricOk: lyricOk,
        skipped: skipped,
      );
    }

    final cancelled = _cancelRequested;
    state = state.copyWith(
      running: false,
      cancelled: cancelled,
      current: '',
      finishedAt: DateTime.now(),
    );
    AppLog.i(
      'enrich',
      cancelled ? '补齐已取消' : '补齐完成',
      detail: '共 ${state.total} 首，封面 $coverOk，歌词 $lyricOk，都没有 $skipped',
    );
  }

  /// 请求停止（当前这首处理完就停，已完成的不会丢）。
  void cancel() {
    if (!state.running) return;
    _cancelRequested = true;
  }
}

final enrichProgressProvider =
    NotifierProvider<EnrichController, EnrichProgress>(EnrichController.new);
