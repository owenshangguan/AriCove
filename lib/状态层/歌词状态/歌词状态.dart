// 状态层：歌词状态（第二次修正·整改8）。
//
// 职责：
//   · 监听当前曲目变化 → 用 LocalLyricsResolver 找本地 .lrc / 内嵌歌词；
//   · 把 flutter_lyric 的 LyricProgressSource 适配到播放内核（唯一进度真源，
//     歌词组件不再自建时钟）；手动浏览后的"短暂锁定再跟回"由 flutter_lyric
//     内部处理（浏览态优先、松手后跟回播放进度）；
//   · 歌词缺失/纯文本两种兜底由界面层根据本状态渲染。
//
// 四态：loading（正在查找）/ success（有时间轴或纯文本）/ empty（无歌词）。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_lyric/flutter_lyric.dart';

import '../../数据层/取数仓库/歌词查找器.dart';
import '../../数据层/取数仓库/在线歌词补全.dart';
import '../../数据层/取数仓库/播放内核.dart';
import '../../数据层/数据模型/歌曲模型.dart';
import '../播放器状态/播放器状态.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 歌词加载四态。
enum LyricsLoadStatus { loading, success, empty }

/// 歌词状态数据。
class LyricsStateData {
  const LyricsStateData({
    this.status = LyricsLoadStatus.empty,
    this.rawText,
    this.songId,
    this.hasTimeline = false,
    this.fromOnline = false,
    this.onlineHint,
  });

  final LyricsLoadStatus status;

  /// 原始歌词文本（含时间轴或纯文本；兜底显示用）。
  final String? rawText;

  /// 所属歌曲（切歌后重查）。
  final String? songId;

  /// 是否含同步时间轴（决定是否启用卡拉 OK/自动滚动）。
  final bool hasTimeline;

  /// 是否来自在线歌词补全（界面据此标注来源，避免用户以为"本地本来就有"）。
  final bool fromOnline;

  /// 在线补全失败时的可读原因（空歌词状态下显示，别让用户猜是没网还是没这首歌）。
  final String? onlineHint;

  LyricsStateData copyWith({
    LyricsLoadStatus? status,
    String? rawText,
    String? songId,
    bool? hasTimeline,
    bool? fromOnline,
    String? onlineHint,
  }) {
    return LyricsStateData(
      status: status ?? this.status,
      rawText: rawText ?? this.rawText,
      songId: songId ?? this.songId,
      hasTimeline: hasTimeline ?? this.hasTimeline,
      fromOnline: fromOnline ?? this.fromOnline,
      onlineHint: onlineHint ?? this.onlineHint,
    );
  }
}

/// 播放内核 → flutter_lyric 进度源适配器（唯一进度真源，不自建时钟）。
class PlayerProgressSource implements LyricProgressSource {
  PlayerProgressSource(this._engine)
      : changes = _engine.playbackChangeStream;

  final AudioEngine _engine;

  @override
  Duration get position => _engine.position;

  @override
  bool get isAdvancing => _engine.isPlaying;

  @override
  final Stream<void> changes;
}

/// 歌词控制器 Provider（App 级单例；播放页/沉浸层可共用同一控制器）。
final lyricControllerProvider = Provider<LyricController>((ref) {
  final controller = LyricController(
    progressSource: PlayerProgressSource(AudioEngine.instance),
  );
  ref.onDispose(controller.dispose);
  return controller;
});

/// 歌词状态控制器。
class LyricsController extends Notifier<LyricsStateData> {
  String? _loadedForSongId;

  @override
  LyricsStateData build() {
    // 以"当前曲目 ID"作为响应式依赖：切歌自动重查。
    // 注意（riverpod 踩坑，同 v0.7 教训）：build 期间禁止 ref.read 其它
    // Notifier 的状态；异步解析统一放微任务，build 本身保持同步返回四态。
    final song = ref.watch(playerStateProvider.select((s) => s.currentSong));
    final songId = song?.songId;
    if (song == null || songId == null) {
      _loadedForSongId = null;
      return const LyricsStateData(status: LyricsLoadStatus.empty);
    }
    if (_loadedForSongId == songId) {
      // 已装载（或正在装载）本曲：保留现有状态。
      return state.songId == songId
          ? state
          : LyricsStateData(status: LyricsLoadStatus.loading, songId: songId);
    }
    _loadedForSongId = songId;
    Future.microtask(() => _resolve(song));
    return LyricsStateData(status: LyricsLoadStatus.loading, songId: songId);
  }

  /// 查找并装载歌词（本地 .lrc → 内嵌 → 在线补全）。
  Future<void> _resolve(Song song) async {
    try {
      // 本地 .lrc 优先 → 内嵌歌词兜底（模块9 已把内嵌歌词读入 Song）。
      var text = await LocalLyricsResolver.resolveForSong(
        song,
        embeddedLyrics: song.embeddedLyrics,
      );
      var fromOnline = false;
      String? onlineHint;

      // 本地都没有、且用户开了"在线歌词补全"时，真的去开放歌词库拉一次。
      if (text == null) {
        final result = await OnlineLyricsService.fetch(
          songId: song.songId,
          title: song.title,
          artist: song.artist,
          album: song.album,
          duration: song.duration,
        );
        if (result.ok) {
          text = result.text;
          fromOnline = true;
        } else {
          // 记住"为什么没有"，界面直接显示（没网 / 库里没有 / 开关没开）。
          onlineHint = result.message;
        }
      }

      if (_loadedForSongId != song.songId) return; // 期间又切歌了
      if (text == null) {
        state = LyricsStateData(
          status: LyricsLoadStatus.empty,
          songId: song.songId,
          onlineHint: onlineHint,
        );
        return;
      }
      final controller = ref.read(lyricControllerProvider);
      // 翻译/罗马音同屏：跟随后续 D6 扩展位（当前先原文）；解析失败时
      // LyricView 自身按纯文本渲染兜底，不会整块消失。
      controller.load(text);
      final hasTimeline =
          RegExp(r'^\s*\[\d{1,2}:\d{2}', multiLine: true).hasMatch(text);
      state = LyricsStateData(
        status: LyricsLoadStatus.success,
        rawText: text,
        songId: song.songId,
        hasTimeline: hasTimeline,
        fromOnline: fromOnline,
      );
    } catch (e) {
      if (_loadedForSongId == song.songId) {
        state = LyricsStateData(
          status: LyricsLoadStatus.empty,
          songId: song.songId,
        );
      }
    }
  }

  /// 手动"联网找歌词"（界面按钮）：强制绕过缓存冷却，并把结果如实回给界面。
  Future<OnlineLyricResult> refreshOnline() async {
    final song = ref.read(playerStateProvider).currentSong;
    if (song == null) {
      return OnlineLyricResult(OnlineLyricStatus.notFound,
          detail: t('当前没有在放歌'));
    }
    final result = await OnlineLyricsService.fetch(
      songId: song.songId,
      title: song.title,
      artist: song.artist,
      album: song.album,
      duration: song.duration,
      force: true,
    );
    if (!result.ok) {
      // 只有"还是当前这首"才改状态，避免把已经切走的歌的提示写进来。
      if (ref.read(playerStateProvider).currentSong?.songId != song.songId) {
        return result;
      }
      state = LyricsStateData(
        status: LyricsLoadStatus.empty,
        songId: song.songId,
        onlineHint: result.message,
      );
      return result;
    }
    final text = result.text!;
    ref.read(lyricControllerProvider).load(text);
    state = LyricsStateData(
      status: LyricsLoadStatus.success,
      rawText: text,
      songId: song.songId,
      hasTimeline: RegExp(r'^\s*\[\d{1,2}:\d{2}', multiLine: true).hasMatch(text),
      fromOnline: true,
    );
    return result;
  }
}

/// 歌词状态 Provider。
final lyricsStateProvider =
    NotifierProvider<LyricsController, LyricsStateData>(
        LyricsController.new);
