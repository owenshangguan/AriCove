// 取数仓库层：播放内核封装（AudioEngine）。
//
// v0.13.0 起底层从 just_audio 换成 **mpv_audio_kit（libmpv 后端）**：
//   · 单实例 mpv Player，不做双播放器；
//   · EQ 与各音效走 mpv（FFmpeg lavfi）滤镜链，经 updateAudioEffects 整链下发；
//   · 队列 = mpv 原生 playlist（setPrefetchPlaylist 开预取 → 无缝切换）；
//   · just_audio 已从依赖中移除（解码自检也改走 mpv，实测口径与真实内核一致）。
//
// 职责不变：把 mpv 的能力包成"与 UI 无关"的引擎接口，
// 播放器状态层（状态层/播放器状态）只跟本类对话，不直接摸 mpv_audio_kit。
// 本类不做业务决策（播哪首、模式切换逻辑），只做"执行 + 上报"。
//
// 失败策略：装载/播放失败抛出并记日志，由状态层转成可读提示（禁止静默吞错）。

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:mpv_audio_kit/mpv_audio_kit.dart';

import '../数据模型/歌曲模型.dart';
import '../../核心层/工具/应用日志.dart';
import 'hls预处理.dart';
import '系统权限.dart';

/// 播放内核封装（AudioEngine；libmpv 后端）。
class AudioEngine {
  AudioEngine._();

  static final AudioEngine instance = AudioEngine._();

  /// mpv 播放器实例（懒创建；全程单实例）。
  Player? _player;

  /// 播放错误事件广播（状态层订阅后做"自动跳下一首"决策）。
  ///
  /// 只上报"真失败"：EndFileError(reason=error) 或 error/fatal 日志；
  /// 自然播完（eof）不算错——它走 completed 流。
  final StreamController<Object> _playbackErrors =
      StreamController<Object>.broadcast();

  /// 滤镜链在内核里建不起来的广播（**不算**"这首歌放不了"）。
  ///
  /// 20261215：以前这类错误混在 [_playbackErrors] 里，状态层只能当播放
  /// 失败处理 → 一路自动跳歌，用户看到的就是"每首都没声、还连着跳"。
  /// 现在单独一路，状态层收到后降级音效链并重放当前曲，不跳歌。
  final StreamController<String> _fxChainErrors =
      StreamController<String>.broadcast();

  /// 音源侧的"放不了"原因（HLS 预处理判定，key = 原始地址）。
  final Map<String, String> _sourceIssues = <String, String>{};

  /// 逻辑队列（完整列表；songId 由状态层维护，这里只存 Song）。
  ///
  /// v0.18.2：内核不再把整队一次性塞进 mpv。真机 390 首全部为
  /// content:// 地址时，openAll 会为每条地址各解析一个 fd 并逐条
  /// loadfile，规模一大就整队装载失败（表现为「连点任何一首都是
  /// 连续 N 首无法读取」）。现在 mpv 里只放当前曲前后各
  /// [_windowRadius] 首的窗口，索引对外仍按逻辑队列换算。
  List<Song> queue = const [];

  /// mpv 里实际装载的那一段（queue 的子列表）。
  List<Song> _window = const [];

  /// [_window] 第一首在逻辑队列里的下标。
  int _windowStart = 0;

  /// 窗口半径：当前曲前后各放几首（总装载量 ≤ 2r+1）。
  static const int _windowRadius = 6;

  /// 已装载过队列（mpv 的 playlist 非空即视为已装载）。
  bool _loaded = false;

  /// 窗口内某条在逻辑队列中的下标。
  int _logicalOf(int engineIndex) => _windowStart + engineIndex;

  /// 测试环境判定（flutter_test 会注入 FLUTTER_TEST）。
  ///
  /// mpv Player 构造会起事件 isolate 与轮询循环（widget 测试里是
  /// "Timer still pending" 的来源），测试环境**绝不创建内核**：
  /// 所有引擎方法降级为空转，状态层照常更新（可测纯逻辑）。
  static final bool isTestEnv =
      Platform.environment.containsKey('FLUTTER_TEST');

  /// 播放器实例（首次访问时创建并挂监听；测试环境抛出，调用方须先判 [isTestEnv]）。
  Player get player {
    if (isTestEnv) {
      throw UnsupportedError('测试环境不创建 mpv 播放内核');
    }
    final p = _player;
    if (p != null) return p;
    final created = Player(
      configuration: const PlayerConfiguration(
        // 不自动起播：由状态层决定何时 play（与 just_audio 时代行为一致）。
        autoPlay: false,
        // 我们自己做毫秒级进度记忆，不用 mpv 的 watch-later（避免两套记忆打架）。
        resumePlayback: false,
        logLevel: LogLevel.warn,
      ),
    );
    created.stream.playing.listen((_) {});
    created.stream.error.listen((error) {
      // 只把"真失败"当播放错误上报：
      //   · EndFileError 且 reason == error（解码/装载失败）；
      //   · LogError（mpv error/fatal 日志）。
      // eof / stop / quit / redirect 都是正常流转，不上报（否则会连跳）。
      var isRealError = false;
      if (error is EndFileError) {
        isRealError = error.reason == MpvEndFileReason.error;
      } else if (error is LogError) {
        isRealError = true;
      }
      if (isRealError) {
        final message = error.message;
        if (_looksLikeFxChainFailure(message)) {
          // 音效链建不起来 → 走"降级音效"，绝不放进自动跳歌。
          AppLog.w('player', '滤镜链在内核里建不起来（改走降级，不跳歌）',
              detail: message);
          debugPrint('ARICOVE_FX|kernel-chain-fail|' +
              message.replaceAll('\r', ' ').replaceAll('\n', ' '));
          if (!_fxChainErrors.isClosed) _fxChainErrors.add(message);
        } else {
          AppLog.e('player', 'mpv 播放错误', detail: message);
          if (!_playbackErrors.isClosed) _playbackErrors.add(error);
        }
      } else if (error is EndFileError) {
        AppLog.i('player', '本曲结束（${error.reason.name}），不算错误');
      }
    });
    _player = created;
    return created;
  }

  /// 播放错误事件流（状态层订阅；不触发时无事件）。
  /// 冷启动预热（v0.17.0+50）：提前把 libmpv 加载、平台通道建立、
  /// 音频管线拉起，避免"进软件后第一次点播放要等好几秒"。
  ///
  /// 幂等；测试环境空转；失败不抛（真正播放时 engine 会给出可读错误）。
  bool _warmedUp = false;
  Future<void> warmUp() async {
    if (isTestEnv || _warmedUp) return;
    _warmedUp = true;
    final sw = Stopwatch()..start();
    try {
      final p = player; // 触发 libmpv 加载与平台通道建立
      await p.setPrefetchPlaylist(true);
      // media_kit resolved a newer version whose PlayerState has no volume getter;
      // warmup only needs an engine touch, volume is applied by AudioEngine.
      AppLog.i('player', '播放内核预热完成',
          detail: '${sw.elapsedMilliseconds}ms');
    } catch (e) {
      AppLog.w('player', '播放内核预热失败（不影响播放）', detail: '$e');
    }
  }
  Stream<Object> get playbackErrorStream => _playbackErrors.stream;

  /// 滤镜链建链失败流（状态层降级音效链、重放当前曲，不跳歌）。
  Stream<String> get fxChainFailureStream => _fxChainErrors.stream;

  /// 音源侧不可播放的原因（HLS 预处理判定；没有就返回 null）。
  String? sourceIssueFor(String uri) => _sourceIssues[uri];

  /// 判断一条内核错误是不是"滤镜链建不起来"（参数非法/滤镜初始化失败）。
  static bool _looksLikeFxChainFailure(String message) {
    final m = message.toLowerCase();
    return m.contains('audio filter initialized failed') ||
        m.contains("creating filter '") ||
        m.contains('error reinit filter') ||
        m.contains('error while reinit') ||
        m.contains('filter: value') ||
        m.contains("for parameter '") ||
        (m.contains('lavfi-') && (m.contains('failed') || m.contains('out of range')));
  }

  /// 通用播放事件流（歌词进度源等订阅；seek/暂停/切歌/变速都会发）。
  Stream<void> get playbackChangeStream =>
      isTestEnv ? const Stream<void>.empty() : player.stream.position.map((_) {});

  /// 当前播放位置（歌词进度源等直接读取；不自建时钟）。
  Duration get position => isTestEnv ? Duration.zero : player.state.playback.position;

  /// 是否正在播放。
  bool get isPlaying => !isTestEnv && player.state.playback.playing;

  /// 是否已装载队列。
  bool get isLoaded => _loaded;

  // ── 对外流（状态层订阅后写全局状态） ──

  /// 播放状态流。
  Stream<bool> get playingStream =>
      isTestEnv ? const Stream<bool>.empty() : player.stream.playing;

  /// 当前播放位置流（内核驱动，含 seek 跳变；状态层节流后上屏）。
  Stream<Duration> get positionStream =>
      isTestEnv ? const Stream<Duration>.empty() : player.stream.position;

  /// 缓冲位置流（mpv 无独立缓冲进度，用当前位置代替，行为兼容）。
  Stream<Duration> get bufferedPositionStream =>
      isTestEnv ? const Stream<Duration>.empty() : player.stream.buffer;

  /// 当前曲目总时长流。
  Stream<Duration?> get durationStream => isTestEnv
      ? const Stream<Duration?>.empty()
      : player.stream.duration.map<Duration?>((d) => d);

  /// 当前曲目在队列中的下标流。
  Stream<int?> get currentIndexStream => isTestEnv
      ? const Stream<int?>.empty()
      : player.stream.playlist.map<int?>((p) {
          final i = p.index;
          if (i == null || i < 0 || i >= _window.length) return null;
          return _logicalOf(i);
        });

  /// "本曲是否刚放完"事件流（true = 放完；去重后只在状态翻转时发一次）。
  ///
  /// 状态层不直接依赖 mpv 类型（分层纪律），这里翻译成布尔事件。
  Stream<bool> get trackCompletedStream =>
      isTestEnv ? const Stream<bool>.empty() : player.stream.completed.distinct();

  // ── 队列装载与队列操作 ──

  /// 装载队列并定位到 [startIndex]，可指定起始位置。
  Future<Duration?> setQueue(
    List<Song> songs, {
    int startIndex = 0,
    Duration? initialPosition,
  }) async {
    if (songs.isEmpty) {
      throw ArgumentError('播放队列不能为空');
    }
    if (isTestEnv) {
      // 测试环境：只维护队列结构，不碰内核。
      queue = List.unmodifiable(songs);
      _loaded = true;
      return null;
    }
    queue = List.unmodifiable(songs);
    return _loadWindow(startIndex, initialPosition: initialPosition);
  }

  /// 只把 [logicalIndex] 前后各 [_windowRadius] 首装进 mpv。
  ///
  /// 装载失败会抛给状态层（那里负责"跳下一首/给提示"），但失败时
  /// 不动 [queue]：逻辑队列还在，调用方换下标重试即可。
  Future<Duration?> _loadWindow(int logicalIndex,
      {Duration? initialPosition}) async {
    if (isTestEnv) {
      _window = queue;
      _windowStart = 0;
      _loaded = true;
      return null;
    }
    if (queue.isEmpty) throw ArgumentError('播放队列不能为空');
    final total = queue.length;
    final target = logicalIndex.clamp(0, total - 1);
    var start = target - _windowRadius;
    if (start < 0) start = 0;
    var end = target + _windowRadius + 1;
    if (end > total) end = total;
    final slice = queue.sublist(start, end);
    // v0.12 批次：WebDAV 等需要鉴权的远端直链，把 Basic 头透传给 mpv。
    // v0.18.6：HLS（.m3u8）先做本地预处理（内联密钥落文件、相对分段补绝对
    // 地址、按音源补 Referer/UA），否则 bilibili 这类源必然失败。
    final medias = <Media>[];
    for (final song in slice) {
      medias.add(await _mediaFor(song));
    }
    final p = player;
    AppLog.i('player', '装载窗口',
        detail: '逻辑队列 $total 首，窗口 [$start,$end) 共 ${slice.length} 首，'
            '起始下标 ${target - start}');
    _loaded = false;
    try {
      // 预取下一首（本地/网络都开）：gapless 的基础。
      await p.setPrefetchPlaylist(true);
      await p.openAll(medias, play: false, index: target - start);
      if (initialPosition != null && initialPosition > Duration.zero) {
        // 恢复进度只是"锦上添花"：刚 openAll 时文件可能还没就绪，
        // seek 会返回 MPV_ERROR_COMMAND(-12)。不能因此判定装载失败。
        try {
          await p.seek(initialPosition);
        } catch (e) {
          AppLog.w('player', '恢复进度失败（已忽略）', detail: '$e');
        }
      }
      _window = List.unmodifiable(slice);
      _windowStart = start;
      _loaded = true;
      return p.state.playback.duration;
    } catch (e, s) {
      _loaded = false;
      _window = const [];
      _windowStart = 0;
      debugPrint('ARICOVE_PLAYERR|window-fail|' + (queue.isEmpty ? '' : queue[logicalIndex.clamp(0, queue.length - 1)].playableUri.uri) + '|' + e.toString());
      AppLog.e('player', '窗口装载失败', detail: '$e\n$s');
      rethrow;
    }
  }

  /// 单曲 → mpv 的 [Media]。
  ///
  /// HLS 地址先过 [HlsPreprocessor]：能接管就用本地播放列表；接管不了
  /// （不是 HLS / 下载失败 / DRM 流）就原样交回 mpv，并把原因记下来给
  /// 状态层展示——不再"静默失败"。
  Future<Media> _mediaFor(Song song) async {
    final raw = song.playableUri.uri;
    if (isTestEnv || !HlsPreprocessor.looksLikeHls(raw)) {
      return Media(raw, httpHeaders: song.httpHeaders);
    }
    final prep = await HlsPreprocessor.prepare(raw, song.httpHeaders);
    if (prep.media != null) {
      _sourceIssues.remove(raw);
      AppLog.i('player', 'HLS 预处理完成',
          detail: '密钥 ${prep.keyCount} 个，分段 ${prep.segmentCount} 条，'
              '本地播放列表 ${prep.localPath}');
      return prep.media!;
    }
    final reason = prep.reason;
    if (reason != null) {
      _sourceIssues[raw] = reason;
      AppLog.w('player', 'HLS 预处理未能接管', detail: '$reason（$raw）');
    }
    return Media(raw, httpHeaders: prep.headers ?? song.httpHeaders);
  }

  /// 插入单曲到指定位置（"下一首播放"= 当前下标 + 1）。
  /// 插入单曲（"下一首播放"）：先改逻辑队列，落在窗口内才同步给 mpv。
  Future<void> insertQueueItem(int index, Song song) async {
    if (isTestEnv) {
      queue = [...queue]..insert(index.clamp(0, queue.length), song);
      _window = queue;
      return;
    }
    if (!_loaded) {
      queue = [...queue]..insert(index.clamp(0, queue.length), song);
      return;
    }
    final at = index.clamp(0, queue.length);
    final local = at - _windowStart;
    if (local >= 0 && local <= _window.length) {
      await player.insert(
        local.clamp(0, player.state.playback.playlist.items.length),
        Media(song.playableUri.uri, httpHeaders: song.httpHeaders),
      );
      final w = [..._window]..insert(local.clamp(0, _window.length), song);
      _window = List.unmodifiable(w);
    }
    queue = [...queue]..insert(at, song);
  }

  /// 移除指定位置的单曲（下标按逻辑队列）。
  Future<void> removeQueueItem(int index) async {
    if (isTestEnv) {
      final q = [...queue];
      if (index >= 0 && index < q.length) q.removeAt(index);
      queue = q;
      _window = queue;
      return;
    }
    if (index < 0 || index >= queue.length) return;
    if (_loaded) {
      final local = index - _windowStart;
      if (local >= 0 && local < _window.length) {
        await player.remove(local);
        final w = [..._window]..removeAt(local);
        _window = List.unmodifiable(w);
        if (local < _windowStart) _windowStart--;
      } else if (index < _windowStart) {
        _windowStart--;
      }
    }
    final q = [...queue];
    q.removeAt(index);
    queue = q;
  }

  /// 清空队列（停止播放）。
  Future<void> clearQueue() async {
    final p = isTestEnv ? null : _player;
    if (p != null) {
      await p.stop();
      await p.clearPlaylist();
    }
    _loaded = false;
    queue = const [];
    _window = const [];
    _windowStart = 0;
  }

  // ── 基础控制（测试环境一律空转） ──

  Future<void> play() async {
    if (isTestEnv) return;
    await player.play();
    // 保活：播放开始持有 CPU 唤醒锁（v0.16.5）。
    unawaited(SystemCapability.setWakeLock(true));
  }

  Future<void> pause() async {
    if (isTestEnv) return;
    await player.pause();
    unawaited(SystemCapability.setWakeLock(false));
  }

  Future<void> stop() async {
    if (isTestEnv) return;
    await player.stop();
  }

  Future<void> seek(Duration position) async {
    if (isTestEnv) return;
    await player.seek(position);
  }

  /// 跳转到队列中指定下标的曲目；[position] 可空（默认从头）。
  ///
  /// 目标在窗口内就只换解码源（快路径）；不在窗口内就把窗口整体
  /// 移到目标附近再定位——绝不把整队塞进 mpv。
  Future<void> seekToIndex(int index, {Duration? position}) async {
    if (isTestEnv) return;
    if (index < 0 || index >= queue.length) return;
    final local = index - _windowStart;
    if (!_loaded || local < 0 || local >= _window.length) {
      await _loadWindow(index);
    } else {
      await player.jump(local);
    }
    if (position != null && position > Duration.zero) {
      await player.seek(position);
    }
  }

  Future<void> setSpeed(double speed) async {
    if (isTestEnv) return;
    await player.setRate(speed.clamp(0.5, 2.0));
  }

  Future<void> setVolume(double volume) async {
    if (isTestEnv) return;
    await player.setVolume((volume.clamp(0.0, 1.0)) * 100.0);
  }

  /// 单曲循环开关交给内核（mpv Loop.file），避免状态层手动倒带。
  Future<void> setLoopOne(bool one) async {
    if (isTestEnv) return;
    await player.setLoop(one ? Loop.file : Loop.off);
  }

  /// 列表循环开关（顺序播放的"播完回到第一首"）。
  Future<void> setLoopAll(bool all) async {
    if (isTestEnv) return;
    await player.setLoop(all ? Loop.playlist : Loop.off);
  }

  // ── mpv 专属：音效链 / 响度 / gapless / 变调 ──

  /// 整链下发（滤镜链由音效引擎构建，见 音效/均衡器引擎.dart）。
  Future<void> applyAudioEffects(List<AudioEffect> effects) async {
    if (isTestEnv) return;
    try {
      await player.setAudioEffects(effects);
    } catch (e) {
      AppLog.w('player', '滤镜链下发失败', detail: '$e');
    }
  }

  /// 局部更新滤镜链（保持其余节点不动）。
  Future<void> updateAudioEffects(
    List<AudioEffect> Function(List<AudioEffect>) mapper,
  ) async {
    if (isTestEnv) return;
    try {
      await player.updateAudioEffects(mapper);
    } catch (e) {
      AppLog.w('player', '滤镜链更新失败', detail: '$e');
    }
  }

  /// 音量增益（dB，独立于 UI 音量滑杆；响度增强/输出增益落点）。
  Future<void> setVolumeGainDb(double db) async {
    if (isTestEnv) return;
    try {
      // mpv 默认增益上限 0dB：要抬电平得先放宽上限。
      await player.setVolumeGainMax(db > 0 ? 20.0 : 0.0);
      await player.setVolumeGain(db);
    } catch (e) {
      AppLog.w('player', '音量增益下发失败', detail: '$e');
    }
  }

  /// ReplayGain 响度归一（曲目/专辑/关）。
  Future<void> applyReplayGain({
    required bool enabled,
    required bool albumMode,
    required double preampDb,
    required double fallbackDb,
  }) async {
    if (isTestEnv) return;
    try {
      await player.setReplayGain(ReplayGainSettings(
        mode: !enabled
            ? ReplayGain.no
            : (albumMode ? ReplayGain.album : ReplayGain.track),
        preamp: preampDb,
        clip: true,
        fallback: fallbackDb,
      ));
    } catch (e) {
      AppLog.w('player', 'ReplayGain 下发失败', detail: '$e');
    }
  }

  /// Gapless 模式（yes=严格无缝，weak=弱无缝允许格式切换，no=关）。
  Future<void> setGaplessMode(Gapless gapless) async {
    if (isTestEnv) return;
    await player.setGapless(gapless);
  }

  /// 独立音调（变调不变速，0.5–2.0）。
  Future<void> setPitch(double pitch) async {
    if (isTestEnv) return;
    await player.setPitch(pitch.clamp(0.5, 2.0));
  }

  /// 信号链诊断（只读；不伪造规格）。
  AudioParams get audioParams =>
      isTestEnv ? const AudioParams() : player.state.output.audioOutParams;

  /// 当前曲目实际码率（kbps；未知为 null）。
  double? get audioBitrate => isTestEnv ? null : player.state.file.audioBitrate;

  /// 释放资源（App 退出/测试收尾用）。
  Future<void> dispose() async {
    await _player?.dispose();
    _player = null;
    _loaded = false;
  }

  // ── 播放前可播性判断 ──

  /// v0.13.0 起播放内核是 mpv（FFmpeg 全量解码器），本地格式分流表不再
  /// 拦截常见音频格式——未知/罕见格式交给内核试播，失败走自动跳歌。
  static String? unplayableReason(Song song) => null;
}

