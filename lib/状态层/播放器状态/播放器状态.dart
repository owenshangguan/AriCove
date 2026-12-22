// 状态层：播放器全局状态（全 App 唯一数据存放处）。
//
// 第二阶段（真实播放）已实装：底层为 数据层/取数仓库/播放内核.dart（just_audio 封装）。
// 页面只读本状态 + 调本层方法，禁止直接摸 AudioEngine / just_audio。
//
// 已实现（对照 功能逻辑说明书 §1）：
//   1.1 基础控制（播放/暂停/上一首/下一首/跳转/倍速/音量）
//   1.2 逐歌进度记忆（暂停/切歌/定期落盘；续播默认从记忆位置，接近曲尾从头播）
//   1.3 四种播放模式（顺序/单曲循环/列表循环/随机=不重复随机避开最近 10 首）
//   1.4 队列（加歌/移除/清空/下一首播放插队；无硬上限；播完默认停止并保留）
//   说明：线控映射与后台/锁屏（audio_service）留接口位，接入在后续阶段。
//
// 改状态纪律：引擎先动作 → 成功后更新 state → 页面随状态刷新；失败记日志并上抛提示。

import 'package:flutter/foundation.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audio_session/audio_session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/工具/应用日志.dart';
import '../../核心层/工具/应用提示.dart';
import '../../数据层/取数仓库/封面仓库.dart';
import '../../数据层/取数仓库/播放内核.dart';
import '../../数据层/取数仓库/音效/均衡器引擎.dart';
import '../../数据层/取数仓库/播放记忆仓库.dart';
import '../../数据层/取数仓库/媒体会话服务.dart';
import '../../数据层/取数仓库/原生媒体通知.dart';
import '../../数据层/取数仓库/系统权限.dart';
import '../../数据层/数据模型/播放日常模型.dart'
    show PlayMode, PlaybackSpeedConfig, ShufflePolicy, SongProgressMemo, QueueOps;
import '../../数据层/数据模型/歌曲模型.dart';
import '../歌曲列表状态/歌曲列表状态.dart' show songListProvider;
import '../歌曲列表状态/歌单状态.dart'
    show playlistStateProvider;
import '../音效状态/音效状态.dart' show effectStateProvider;
import '../../核心层/多语言/多语言服务.dart';

/// 播放器全局状态数据（PlayerStateData）。
class PlayerStateData {
  const PlayerStateData({
    this.currentSong,
    this.isPlaying = false,
    this.position = Duration.zero,
    this.totalDuration,
    this.volume = 1.0,
    this.mode = PlayMode.sequential,
    this.queue = const [],
    this.currentIndex = 0,
    this.speedConfig = const PlaybackSpeedConfig(),
    this.songProgressMemos = const <String, SongProgressMemo>{},
    this.recentlyPlayedIds = const <String>[],
    this.errorText,
  });

  /// 当前歌曲（全局唯一真源）。
  final Song? currentSong;
  final bool isPlaying;
  final Duration position;
  final Duration? totalDuration;
  final double volume;
  final PlayMode mode;

  /// 播放队列。
  final List<Song> queue;

  /// 当前曲目在队列中的下标。
  final int currentIndex;

  /// 倍速播放配置（0.5–2.0；持久化键 SettingsKeys.playbackDetails）。
  final PlaybackSpeedConfig speedConfig;

  /// 逐歌进度记忆（键 = songId；内存缓存，落盘随暂停/切歌写入）。
  final Map<String, SongProgressMemo> songProgressMemos;

  /// 最近已播曲目 ID（新的在前；随机模式避开最近 10 首）。
  final List<String> recentlyPlayedIds;

  /// 最近一次错误的可读提示（页面展示；null = 无错）。
  final String? errorText;

  /// 随机模式的候选队列（避开最近已播；候选不足时放行重复）。
  List<int> shuffleCandidateIndexes() {
    final avoid =
        recentlyPlayedIds.take(ShufflePolicy.avoidRecentCount).toSet();
    final candidates = <int>[];
    for (var i = 0; i < queue.length; i++) {
      if (!avoid.contains(queue[i].songId)) candidates.add(i);
    }
    // 候选不足（小队列/快播完一轮）→ 放行重复，返回全队列下标。
    if (candidates.isEmpty) {
      return [for (var i = 0; i < queue.length; i++) i];
    }
    return candidates;
  }

  /// 模式中文名（播放页"长按显名"与通用提示用）。
  String get modeLabel => switch (mode) {
        PlayMode.sequential => t('顺序播放'),
        PlayMode.singleLoop => t('单曲循环'),
        PlayMode.listLoop => t('列表循环'),
        PlayMode.shuffle => t('随机播放（避开最近 {0} 首）').replaceAll('{0}', '${ShufflePolicy.avoidRecentCount}'),
      };

  PlayerStateData copyWith({
    Song? currentSong,
    bool clearCurrentSong = false,
    bool? isPlaying,
    Duration? position,
    Duration? totalDuration,
    double? volume,
    PlayMode? mode,
    List<Song>? queue,
    int? currentIndex,
    PlaybackSpeedConfig? speedConfig,
    Map<String, SongProgressMemo>? songProgressMemos,
    List<String>? recentlyPlayedIds,
    String? errorText,
    bool clearError = false,
  }) {
    return PlayerStateData(
      currentSong: clearCurrentSong ? null : (currentSong ?? this.currentSong),
      isPlaying: isPlaying ?? this.isPlaying,
      position: position ?? this.position,
      totalDuration: totalDuration ?? this.totalDuration,
      volume: volume ?? this.volume,
      mode: mode ?? this.mode,
      queue: queue ?? this.queue,
      currentIndex: currentIndex ?? this.currentIndex,
      speedConfig: speedConfig ?? this.speedConfig,
      songProgressMemos: songProgressMemos ?? this.songProgressMemos,
      recentlyPlayedIds: recentlyPlayedIds ?? this.recentlyPlayedIds,
      errorText: clearError ? null : (errorText ?? this.errorText),
    );
  }
}

/// 播放器控制器（PlayerController；真实实现，底层 just_audio）。
class PlayerController extends Notifier<PlayerStateData> {
  /// 内核引擎（全 App 单实例）。
  final AudioEngine _engine = AudioEngine.instance;

  StreamSubscription<bool>? _playingSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<int?>? _indexSub;
  StreamSubscription<Object>? _playbackErrorSub;

  /// 滤镜链建链失败流（降级音效、重放当前曲，不跳歌）。
  StreamSubscription<String>? _fxChainSub;

  /// 自动跳歌计数（连续出错保护：达到上限暂停并提示，防死循环跳完整队）。
  int _autoSkipCount = 0;
  DateTime _lastAutoSkipAt = DateTime(0);

  /// 最近一次"换曲"的时间（手动切歌/自动跳歌都算）。
  ///
  /// 20261215：错误事件属于**上一首**时（切歌后 0.8s 内到达）必须忽略，
  /// 否则"点一次下一首"会被上一首的失败拖着连跳好几首。
  DateTime _lastJumpAt = DateTime(0);

  /// 自动跳歌是否正在执行（防重入：连点/错误风暴时不再叠加）。
  bool _skipInFlight = false;

  /// 状态层"打算播的那一首"（内核自己往后挪过也不跟着变）。
  int _intendedIndex = -1;

  /// 音效链降级重试次数（超过上限就不再拦错误，交给普通错误流程）。
  int _fxChainFailures = 0;

  /// 远端放不出来时，内核队列被收窄过；下次手动切歌要按完整队列重装。
  bool _engineQueueNarrowed = false;

  /// 最近一次\"用户手动切歌\"的时间（出错时不要自动跳回去）。
  DateTime _lastManualJumpAt = DateTime(0);

  /// 本轮错误里是否已尝试过"按曲库刷新地址"（每次成功出声/换歌后复位）。
  bool _uriRefreshTried = false;

  /// 定期落盘计时器（进度记忆；规格 1.2）。
  Timer? _memoTimer;

  /// 随机源（LCG 固定种子：同一队列同一已播序列的抽取可复现，便于排查反馈）。
  final math.Random _random = math.Random(20261125);

  bool _subscribed = false;

  /// 启动空闲预装载是否已排程（v0.17.0+50）。
  bool _preloadScheduled = false;

  /// 恢复会话/补装载期间抑制内核索引事件：
  /// 否则"预装载上次歌曲"会被当成一次切歌，清掉进度并误记一次播放历史。
  bool _suppressIndexEvent = false;

  /// 本进程是否已把上次会话回填到全局状态（避免重复装载）。
  bool _sessionRestored = false;

  /// 通知权限是否已申请过（v0.16.2：从启动时挪到第一次真正起播）。
  bool _notificationAsked = false;

  // ── 音频焦点（v0.16.7） ──
  /// 音频会话：用于占用焦点、接收来电/其他音频的打断事件。
  AudioSession? _audioSession;
  StreamSubscription<AudioInterruptionEvent>? _interruptSub;
  StreamSubscription<void>? _noisySub;

  /// 是否因焦点被打断而自动暂停（结束后自动恢复）。
  bool _autoPausedByFocus = false;

  /// 被 duck（压低音量）前的音量，打断结束后恢复。
  double? _volumeBeforeDuck;

  /// 初始化音频焦点监听（幂等）。
  Future<void> _setupFocusHandling() async {
    if (_interruptSub != null) return;
    try {
      final session = await AudioSession.instance;
      _audioSession = session;
      await session.configure(const AudioSessionConfiguration.music());
      _interruptSub = session.interruptionEventStream.listen(_onInterruption);
      // 拔耳机/断开蓝牙：系统要求立即暂停（业界标准行为）。
      _noisySub = session.becomingNoisyEventStream.listen((_) {
        if (state.isPlaying) unawaited(pause());
      });
      AppLog.i('media', '音频焦点监听已就绪');
    } catch (e) {
      AppLog.w('media', '音频焦点监听初始化失败', detail: '$e');
    }
  }

  /// 当前用户的焦点策略：'pause' 暂停 / 'duck' 压低音量。
  Future<String> _focusPolicy() async {
    try {
      final raw =
          await SettingsStore.instance.readJson(SettingsKeys.audioFocusPolicy);
      return (raw is Map && raw['policy'] == 'duck') ? 'duck' : 'pause';
    } catch (_) {
      return 'pause';
    }
  }

  Future<void> _onInterruption(AudioInterruptionEvent event) async {
    if (event.begin) {
      // 来电/导航播报等不可 duck 的打断：一律暂停（用户要求）。
      final canDuck = event.type == AudioInterruptionType.duck &&
          await _focusPolicy() == 'duck';
      if (canDuck) {
        if (state.isPlaying) {
          _volumeBeforeDuck ??= state.volume;
          await setVolume((state.volume * 0.25).clamp(0.0, 1.0));
          AppLog.i('media', '其他音频打断：已压低音量继续播放');
        }
      } else {
        _autoPausedByFocus = state.isPlaying;
        if (state.isPlaying) await pause();
        AppLog.i('media', '其他音频打断：已暂停',
            detail: event.type.name);
      }
    } else {
      // 打断结束：恢复音量 → 恢复播放。
      if (_volumeBeforeDuck != null) {
        await setVolume(_volumeBeforeDuck!);
        _volumeBeforeDuck = null;
      }
      if (_autoPausedByFocus) {
        _autoPausedByFocus = false;
        AppLog.i('media', '打断结束：自动恢复播放');
        await play();
      }
    }
  }

  /// 第一次起播时申请通知权限：此时用户才有"锁屏/通知栏控制"的上下文。
  /// 拒绝不影响前台播放，只影响通知栏/锁屏操作台是否显示。
  Future<void> _ensureNotificationPermission() async {
    if (_notificationAsked || !Platform.isAndroid) return;
    _notificationAsked = true;
    // v0.17.0+51（真机复现）：首次起播时同步弹系统通知权限框，框会盖在界面上，
    // 表现就是"点播放卡住、没反应"。改为起播 8 秒后（音乐已经在响）再申请；
    // 拒绝不影响前台播放，只影响通知栏/锁屏控件。
    Timer(const Duration(seconds: 8), () {
      unawaited(() async {
        try {
          final granted = await SystemCapability.requestNotificationNative();
          AppLog.i('media', '通知权限申请完成（起播后异步）',
              detail: 'granted=$granted');
        } catch (e) {
          AppLog.w('media', '通知权限申请失败（不影响播放）', detail: '$e');
        }
      }());
    });
  }

  /// 两个队列是否"同一批可播地址"（同长度 + 同 songId + 同 uri）。
  ///
  /// v0.16.4：旧版只比 songId，媒体库重建后 content:// 里的数字 id 会变
  /// （例如 .../media/40 变成 .../media/43），而 songId 是基于文件路径的、
  /// 不变 → 误判"队列没变"走快路径 jump，内核里其实还是失效的旧地址，
  /// mpv 报 unrecognized file format，所有歌都点不动。
  bool _sameMediaOrder(List<Song> a, List<Song> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].songId != b[i].songId) return false;
      if (a[i].playableUri.uri != b[i].playableUri.uri) return false;
    }
    return true;
  }

  /// 按曲库把队列里各曲换成"同 id 的最新版本"（地址可能已更新）。
  /// 返回是否发生了替换。
  bool _syncQueueSongsFromLibrary() {
    final library = ref.read(songListProvider).songs;
    if (library.isEmpty || state.queue.isEmpty) return false;
    final byId = {for (final s in library) s.songId: s};
    var changed = false;
    final updated = <Song>[];
    for (final old in state.queue) {
      final fresh = byId[old.songId];
      if (fresh != null && fresh.playableUri.uri != old.playableUri.uri) {
        changed = true;
        updated.add(fresh);
      } else {
        updated.add(old);
      }
    }
    if (changed) state = state.copyWith(queue: updated);
    return changed;
  }

  /// 用当前 state.queue 重载内核队列并跳到 [index]（地址失效后的自愈路径）。
  Future<bool> _reloadQueueAt(int index) async {
    final queue = state.queue;
    if (queue.isEmpty) return false;
    final i = index.clamp(0, queue.length - 1);
    try {
      await _engine.setQueue(queue, startIndex: i);
      state = state.copyWith(currentIndex: i, clearError: true);
      _onSongSwitched(i);
      if (!state.isPlaying) await _engine.play();
      return true;
    } catch (e) {
      AppLog.w('player', '队列重载失败', detail: '$e');
      return false;
    }
  }

  /// "本曲放完"事件订阅（内核已去重，不会连跳好几首）。
  StreamSubscription<bool>? _processingSub;

  @override
  PlayerStateData build() {
    unawaited(_diagSelfTestIfRequested());
    _registerMediaKeyRouter();
    unawaited(_setupFocusHandling());
    ref.onDispose(() {
      _interruptSub?.cancel();
      _noisySub?.cancel();
      _playingSub?.cancel();
      _positionSub?.cancel();
      _durationSub?.cancel();
      _indexSub?.cancel();
      _playbackErrorSub?.cancel();
      _fxChainSub?.cancel();
      _processingSub?.cancel();
      _memoTimer?.cancel();
      _crossfadeTimer?.cancel();
    });
    _subscribeEngine();
    // v0.17.0+50：启动空闲时静默预装载队列（play:false，不自动起播），
    // 把首次点播放要等的内核装载时间挪到用户还停在首页的时候。
    if (!_preloadScheduled) {
      _preloadScheduled = true;
      unawaited(_preloadQueueInIdle());
    }
    return const PlayerStateData();
  }

  /// 订阅引擎四条流（幂等：只在首次 build 订阅一次）。
  void _subscribeEngine() {
    if (_subscribed) return;
    _subscribed = true;

    _playingSub = _engine.playingStream.listen((playing) {
      if (state.isPlaying != playing) {
        state = state.copyWith(isPlaying: playing, clearError: true);
        // v0.16.7：播放/暂停立即反映到锁屏与状态栏。
        _syncNativePlaybackState();
        if (!playing) _saveMemoNow();
      }
    });
    _positionSub = _engine.positionStream.listen((pos) {
      // 性能：位置流约 4Hz，原来每来一个 tick 就 copyWith 一次，等于整页
      // （首页列表 / 播放页波形 / 播放条）每秒重建 4 次，弱机上点一下要等
      // 好几百毫秒才看到反应。这里抽稀到 400ms 一跳；seek、切歌、暂停这些
      // 离散变化走的是别的通知路径，不受影响。
      if ((pos - state.position).abs() < const Duration(milliseconds: 400)) {
        return;
      }
      state = state.copyWith(position: pos);
      // 正常出声（位置在推进）→ 连续出错计数清零。
      if (pos > const Duration(seconds: 1)) {
        _autoSkipCount = 0;
        _uriRefreshTried = false;
      }
      // 交叉淡入淡出（近似）：临近曲尾先挂淡出滤镜，到点提前切下一曲。
      unawaited(_maybeCrossfade(pos));
    });
    _durationSub = _engine.durationStream.listen((dur) {
      state = state.copyWith(totalDuration: dur);
    });
    _indexSub = _engine.currentIndexStream.listen((index) {
      if (_suppressIndexEvent) return;
      if (index == null || index < 0 || index >= _engine.queue.length) return;
      _onSongSwitched(index);
    });

    // 一首放完 → 按播放模式接着放（第十批用户反馈"播完就直接停了"）。
    // 真机日志里长期有"内核上报 completed，交由播放器状态处理"，但此前
    // 状态层根本没有订阅这个信号，于是顺序/随机模式播到队列末尾就静止。
    _processingSub = _engine.trackCompletedStream.listen((done) {
      if (done) unawaited(_onTrackCompleted());
    });

    // 播放中途出错（损坏文件/被系统断开）：自动跳下一首，带防风暴与上限保护。
    _playbackErrorSub = _engine.playbackErrorStream.listen((error) {
      unawaited(_onPlaybackError(error));
    });

    // 滤镜链在内核里建不起来（节点参数非法/滤镜初始化失败）：
    // 这不是"这首歌放不了"，先跳过出错滤镜再重发，仍不行就整链降级成
    // "不启用音效"——总之要有声，且绝不顺着自动跳歌一路跳过去。
    _fxChainSub = _engine.fxChainFailureStream.listen((message) {
      unawaited(_onFxChainFailure(message));
    });

    // 进度记忆定期落盘：5 秒一次（规格 1.2"进度定期落盘"）。
    _memoTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (state.isPlaying) _saveMemoNow();
    });
  }

  /// 上次会话快照（SQLite 播放记忆；启动时读回，"继续收听"数据源）。
  PlaybackMemorySnapshot _lastSession = const PlaybackMemorySnapshot();

  /// 交叉淡变触发标记（每曲一次；切歌后复位）。
  bool _crossfadeTriggered = false;
  Timer? _crossfadeTimer;

  /// 交叉淡入淡出（近似实现，如实说明）：
  ///
  /// 单实例播放器做不了"两首重叠"，这里是工程上最接近的近似：
  ///   1) 临近曲尾（剩余时长 ≤ crossfade 时长）给当前曲挂 afade 淡出；
  ///   2) 淡出结束时提前切下一曲，下一曲链上带 afade 淡入。
  /// 听感 = 前一首软落 + 后一首软起；真正的重叠交叉需要双播放器，
  /// 与"单实例、切换不销毁播放器"的硬指标冲突，本版不做重叠交叉。
  Future<void> _maybeCrossfade(Duration pos) async {
    bool cfEnabled = false;
    int cfMs = 0;
    try {
      final fx = ref.read(effectStateProvider);
      cfEnabled = fx.enhancement.crossfade.enabled;
      cfMs = fx.enhancement.crossfade.durationMs;
    } catch (_) {
      return;
    }
    if (!cfEnabled) {
      _crossfadeTriggered = false;
      return;
    }
    final dur = state.totalDuration;
    if (dur == null || dur < const Duration(seconds: 10)) return;
    final fade = Duration(milliseconds: cfMs.clamp(500, 8000));
    if (dur - pos > fade || _crossfadeTriggered) return;
    _crossfadeTriggered = true;
    final songAtTrigger = state.currentSong?.songId;
    AppLog.i('player', '交叉淡变触发（近似）：${fade.inMilliseconds}ms');
    try {
      // 淡出滤镜只对"当前这一首"生效：传当时的曲目时长。
      await ref
          .read(effectStateProvider.notifier)
          .applyCrossfadeFadeOut(dur, fade.inMilliseconds);
    } catch (e) {
      AppLog.w('player', '交叉淡变淡出下发失败（不影响播放）', detail: '$e');
    }
    _crossfadeTimer?.cancel();
    _crossfadeTimer = Timer(fade, () {
      // 期间用户手动切歌/暂停 → 放弃自动切换。
      if (state.currentSong?.songId != songAtTrigger || !state.isPlaying) {
        _crossfadeTriggered = false;
        return;
      }
      unawaited(next());
    });
  }

  /// 一首播完：单曲循环重播；否则下一首；到队列末尾则"接着随机播历史"。
  ///
  /// 用户需求（第十批）：搜索结果/歌手页放完不该停，应继续随机播上一批
  /// 听过的歌。这里在队列末尾自动续一批"最近播放 + 曲库随机"，不改用户
  /// 选的播放模式，也不清空当前队列里已有的歌。
  Future<void> _onTrackCompleted() async {
    if (state.queue.isEmpty) return;
    // 远端流（导入源）打不开时，内核常直接报 completed；没真出声就别顺势跳下一首。
    final curSong = state.queue[state.currentIndex];
    final curUri = curSong.playableUri.uri;
    final curRemote = curUri.startsWith('http') ||
        curUri.startsWith('source://') ||
        curSong.songId.startsWith('online:');
    if (curRemote && state.totalDuration == Duration.zero) {  // 时长一直没出来 = 流根本没打开
      debugPrint('ARICOVE_PLAYERR|completed-empty|' + curUri + '|' + curSong.songId);
      await _engine.pause();
      state = state.copyWith(
        errorText: t('这首歌取不到可播放地址（源可能需要登录或防盗链），已停在这里'),
      );
      _autoSkipCount = 0;
      return;
    }
    // 内核在重挂滤镜链（af）/重建音频输出时会误报一次 completed，
    // 表现是“点一下音效/选个预设就切歌”“按上一首又弹回原曲”。
    // 判定：离滤镜下发很近、或刚手动切过歌、或本曲明明还有剩余时长 → 都算误报。
    final sinceFx = DateTime.now().difference(MpvFxEngine.lastApplyAt);
    final sinceJump = DateTime.now().difference(_lastManualJumpAt);
    final durNow = state.totalDuration;
    final midTrack = durNow != null &&
        durNow > const Duration(seconds: 5) &&
        state.position < durNow - const Duration(seconds: 2);
    if (sinceFx < const Duration(seconds: 5) ||
        sinceJump < const Duration(seconds: 4) ||
        (!curRemote && midTrack)) {
      debugPrint('ARICOVE_PLAYERR|completed-spurious|'
          '${state.position.inMilliseconds}|fx${sinceFx.inMilliseconds}ms'
          '|jump${sinceJump.inMilliseconds}ms');
      if (!state.isPlaying) await _engine.play();
      return;
    }
    AppLog.i('player', '本曲播放完成 → 续播（模式 ${state.mode.name}）');
    if (state.mode == PlayMode.singleLoop) {
      await _engine.seek(Duration.zero);
      await _engine.play();
      return;
    }
    if (state.currentIndex < state.queue.length - 1) {
      await next();
      return;
    }
    await _continueWithHistory();
  }

  /// 队列放完：把"最近播放 + 曲库随机"接在当前队列后面继续播。
  ///
  /// 不重建队列（重建会让用户在队列面板里看到列表瞬间被换掉）：
  /// 只在末尾补 8 首不重复的歌，然后跳过去。
  Future<void> _continueWithHistory() async {
    final library = ref.read(songListProvider).songs;
    if (library.isEmpty) return;
    final inQueue = {for (final s in state.queue) s.songId};
    final recentIds = ref.read(playlistStateProvider).recentlyPlayedIds;
    final byId = {for (final s in library) s.songId: s};

    final picked = <Song>[];
    // 优先"最近听过的、当前队列里没有的"（用户明确要这个顺序）。
    for (final id in recentIds) {
      final song = byId[id];
      if (song == null || inQueue.contains(id)) continue;
      if (AudioEngine.unplayableReason(song) != null) continue;
      picked.add(song);
      if (picked.length >= 8) break;
    }
    // 不够就用曲库随机补（同样避开已在队列里的）。
    if (picked.length < 8) {
      final pool = library
          .where((s) =>
              !inQueue.contains(s.songId) &&
              AudioEngine.unplayableReason(s) == null)
          .toList()
        ..shuffle(_random);
      picked.addAll(pool.take(8 - picked.length));
    }
    if (picked.isEmpty) {
      // 曲库只有队列里这几首：从头再放一遍，不要静音停住。
      if (state.queue.length > 1) {
        await _jumpTo(0);
        await _engine.play();
      }
      return;
    }
    final extended = <Song>[...state.queue, ...picked];
    final nextIndex = state.queue.length;
    AppLog.i('player', '队列已放完，续播历史/随机 ${picked.length} 首');
    await playQueue(extended, startIndex: nextIndex);
  }

  /// 播放错误自动跳歌（状态层决策，不改内核）：
  /// 同一次只处理一条；连续 12 次仍失败则暂停并给提示，防死循环跳完整队。
  ///
  /// 20261215 修（用户反馈"连跳好几首、还没提示"）：
  ///   · 连续失败必须给一次**看得见**的提示（歌名 + 原因）。以前只写进
  ///     state.errorText，而全应用没有任何界面读它 → 用户只看到静音跳歌；
  ///   · 一次"下一首"只前进一步：[_intendedIndex] 记住用户真正要的那首，
  ///     内核自己往后挪过也不叠加；切歌后 0.8s 内到的错误属于上一首，忽略；
  ///   · 自动跳歌加了重入闸 [_skipInFlight]，不会边跳边被新错误再顶一次。
  Future<void> _onPlaybackError(Object error) async {
    if (state.queue.isEmpty) return;
    if (_skipInFlight) return;
    final now = DateTime.now();
    if (now.difference(_lastAutoSkipAt) < const Duration(milliseconds: 800)) {
      return;
    }
    _lastAutoSkipAt = now;
    // 刚换过曲：这条错误属于上一首，不能算到新一首头上（否则连跳）。
    if (now.difference(_lastJumpAt) < const Duration(milliseconds: 800)) {
      debugPrint('ARICOVE_PLAYERR|stale-error|'
          '${now.difference(_lastJumpAt).inMilliseconds}ms');
      return;
    }
    // v0.17：远端流（在线音源 http/https）取不到地址时不要沿队列连跳——
    // 搜索结果往往整批同一个源，一跳就是一长串弹窗（用户 16:44 反馈）。
    final currentSong = state.queue[state.currentIndex];
    final uriNow = currentSong.playableUri.uri;
    final remoteNow = uriNow.startsWith('http') ||
        uriNow.startsWith('source://') ||
        currentSong.songId.startsWith('online:');
    if (remoteNow) {
      debugPrint('ARICOVE_PLAYERR|error|' + uriNow + '|' + currentSong.songId);
      // 同一批搜索结果来自同一个源，后面多半也放不出来：把引擎队列收窄到当前这一首，
      // 内核就不会自己往后跳（用户 18:48 反馈仍会遍历整列）。
      try {
        for (var i = _engine.queue.length - 1; i > state.currentIndex; i--) {
          await _engine.removeQueueItem(i);
        }
        // 不再把 state.queue 砍短：砍了之后“上一首/下一首”就没有可切的目标。
        // 只收窄内核队列止住自动连跳，并记一笔，等用户手动切歌时按完整队列重装。
        _engineQueueNarrowed = true;
      } catch (_) {}
      await _engine.stop();
      final reason = _engine.sourceIssueFor(uriNow) ?? _readableError(error);
      // 用户看得见的失败原因（以前这句只写进没人读的 state.errorText）。
      AppToast.show(
        t('《{0}》无法播放：{1}')
            .replaceAll('{0}', currentSong.title)
            .replaceAll('{1}', reason),
        dedupeMs: 0,
      );
      state = state.copyWith(
        errorText: t('这首歌取不到可播放地址（源可能需要登录或防盗链），已停在这里'),
      );
      _autoSkipCount = 0;
      return;
    }
    // 音效链下发（任何节点开关）会让内核报一次错，这不是真的放不出来：
    // 顺势跳歌就成了"点一下音效就切歌""按上一首又弹回原曲"。
    final sinceFxErr = DateTime.now().difference(MpvFxEngine.lastApplyAt);
    if (sinceFxErr < const Duration(seconds: 5)) {
      debugPrint('ARICOVE_PLAYERR|fx-error|${sinceFxErr.inMilliseconds}ms');
      // 回到本曲原位置继续播（重挂滤镜后内核需要一次 seek 才能带新链出声）。
      try {
        await _engine.seek(state.position);
        await _engine.play();
      } catch (_) {}
      return;
    }
    // 刚手动切过的歌即便出错也不自动跳走。
    if (DateTime.now().difference(_lastManualJumpAt) <
        const Duration(seconds: 4)) {
      debugPrint('ARICOVE_PLAYERR|jump-error|');
      return;
    }
    // v0.16.4：先判断是不是"地址过期"（媒体库重建后 content:// 数字 id 变了）。
    // 这种情况下一路跳歌毫无意义（整队都是旧地址）——按曲库刷新地址重载一次即可。
    if (!_uriRefreshTried) {
      _uriRefreshTried = true;
      if (_syncQueueSongsFromLibrary()) {
        AppLog.i('player', '检测到歌曲地址过期，按曲库刷新后重试当前曲');
        if (await _reloadQueueAt(state.currentIndex)) return;
      }
    }
    _autoSkipCount++;
    final reason = _readableError(error);
    if (_autoSkipCount > 12) {
      await _engine.pause();
      state = state.copyWith(
        errorText: t('多首连续无法播放，已暂停；请检查文件是否损坏或重新扫描'),
      );
      AppToast.show(
        t('连续 {0} 首无法播放，已暂停（最后一次：{1}）')
            .replaceAll('{0}', '${_autoSkipCount - 1}')
            .replaceAll('{1}', reason),
        dedupeMs: 0,
      );
      return;
    }
    // 只前进一步：从"用户/状态层打算播的那首"往下走一首，不跟着内核的
    // 自动前进叠加（这正是"点一次下一首连跳好几首"的来源）。
    final from = (_intendedIndex >= 0 && _intendedIndex < state.queue.length)
        ? _intendedIndex
        : state.currentIndex;
    final target = from + 1;
    if (target >= state.queue.length) {
      await _engine.pause();
      state = state.copyWith(
        errorText: t('队列里已经没有下一首了（这一首放不出来）'),
      );
      AppToast.show(
        t('《{0}》无法播放（{1}），队列已到最后一首')
            .replaceAll('{0}', currentSong.title)
            .replaceAll('{1}', reason),
        dedupeMs: 0,
      );
      return;
    }
    AppLog.w('player', '播放出错，自动跳到下一首',
        detail: '第 $_autoSkipCount 次：$from → $target（$reason）');
    if (_autoSkipCount == 1) {
      // 连续失败只在第一次给提示，后面的换文案但不刷屏。
      AppToast.show(
        t('《{0}》无法播放（{1}），已跳到下一首')
            .replaceAll('{0}', currentSong.title)
            .replaceAll('{1}', reason),
        dedupeMs: 0,
      );
    } else {
      state = state.copyWith(
        errorText: t('《{0}》无法播放（{1}），已跳到下一首')
            .replaceAll('{0}', currentSong.title)
            .replaceAll('{1}', reason),
      );
    }
    _skipInFlight = true;
    try {
      await _jumpTo(target);
    } finally {
      _skipInFlight = false;
    }
  }

  /// 内核把滤镜链判成 fatal 时的自愈：跳过报错滤镜 / 整链降级，然后
  /// 重放当前这一首（不算失败、不跳歌）。重试有上限，超过就交回普通错误流程。
  Future<void> _onFxChainFailure(String message) async {
    if (_fxChainFailures >= 3) {
      AppLog.w('fx', '滤镜链降级重试已达上限，本条不再处理', detail: message);
      return;
    }
    _fxChainFailures++;
    final skipped = await MpvFxEngine.instance.degradeFromKernelFailure(message);
    AppToast.show(
      skipped == null
          ? t('音效链在当前内核建不起来，已整体关闭音效（保证能出声）')
          : t('音效「{0}」在当前内核不可用，已跳过这个滤镜（其余音效保留）')
              .replaceAll('{0}', skipped),
      dedupeMs: 2000,
    );
    final index = state.currentIndex;
    if (index < 0 || index >= state.queue.length) return;
    final pos = state.position;
    _lastJumpAt = DateTime.now();
    try {
      await _engine.seekToIndex(index, position: pos);
      if (!state.isPlaying) await _engine.play();
    } catch (e) {
      AppLog.w('player', '降级后重放当前曲失败', detail: '$e');
    }
  }

  /// 内核错误 → 用户能看懂的短原因（认不出就不编细节）。
  String _readableError(Object error) {
    final raw = _errorTextOf(error).toLowerCase();
    if (raw.contains('no audio or video streams')) {
      return t('音频轨没建立起来（音效链初始化失败）');
    }
    if (raw.contains('403')) return t('服务器拒绝访问（403，防盗链或地址过期）');
    if (raw.contains('404')) return t('地址不存在（404）');
    if (raw.contains('end of file')) return t('服务器提前断开，取不到音频数据');
    if (raw.contains('failed to open') || raw.contains('cannot open')) {
      return t('打不开这个地址');
    }
    if (raw.contains('drm')) return t('DRM 加密流，内核解不开');
    return t('内核报错');
  }

  /// 取错误对象里的原始文案（不 import mpv 类型，保持分层）。
  String _errorTextOf(Object error) {
    try {
      final dynamic e = error;
      final msg = e.message;
      if (msg is String && msg.isNotEmpty) return msg;
    } catch (_) {}
    return '$error';
  }

  // ── 队列装载 ──

  /// 用整组歌曲开播（列表页"全部播放"/歌单播放入口）。
  ///
  /// 续播规则（规格 1.2）：起始曲若有进度记忆且未接近曲尾 → 从记忆位置续播。
  Future<void> playQueue(List<Song> songs, {int startIndex = 0}) async {
    if (songs.isEmpty) return;
    try {
      // 播放前格式分流检查：不支持格式跳过并提示，不崩溃（规格 11.2）。
      final playable = <Song>[];
      var skipped = 0;
      var targetIndex = startIndex;
      for (var i = 0; i < songs.length; i++) {
        final reason = AudioEngine.unplayableReason(songs[i]);
        if (reason != null) {
          skipped++;
          if (i <= startIndex && i != startIndex) targetIndex--;
          continue;
        }
        if (i == startIndex) targetIndex = playable.length;
        playable.add(songs[i]);
      }
      if (playable.isEmpty) {
        state = state.copyWith(errorText: t('所选歌曲格式当前平台均不支持'));
        return;
      }
      // v0.16.2 性能修复：在**同一份队列**里点另一首时，不再把整队
      // （真机 612 首）重新 openAll 一遍——那正是"点歌后要等两秒"的主因。
      // 队列未变就直接 jump 到目标下标，只换解码源。
      if (_engine.isLoaded &&
          _engine.queue.length == playable.length &&
          _sameMediaOrder(_engine.queue, playable)) {
        unawaited(_ensureNotificationPermission());
        await _jumpTo(targetIndex.clamp(0, playable.length - 1));
        if (!state.isPlaying) await _engine.play();
        return;
      }
      final startSong = playable[targetIndex.clamp(0, playable.length - 1)];
      final memo = state.songProgressMemos[startSong.songId];
      final resume = memo != null &&
          !memo.isNearEnd(state.totalDuration) &&
          memo.positionMs > 0;
      // 开播失败自动跳下一首（真机日志教训：个别损坏/不支持文件会让
      // setQueue 抛 Source error，用户点播放没反应）。最多连跳 5 首，
      // 全部失败才提示；本逻辑在状态层，不改播放内核（AudioEngine）。
      var loadIndex = targetIndex;
      Duration? loaded;
      var autoSkipped = 0;
      while (loadIndex < playable.length && autoSkipped <= 5) {
        try {
          loaded = await _engine.setQueue(
            playable,
            startIndex: loadIndex,
            initialPosition: loadIndex == targetIndex && resume
                ? memo.position
                : null,
          );
          break;
        } catch (e) {
          autoSkipped++;
          debugPrint('ARICOVE_PLAYERR|setqueue-fail|' + loadIndex.toString() + '|' + playable[loadIndex.clamp(0, playable.length - 1)].playableUri.uri + '|' + e.toString());
          
          AppLog.w('player', '第 $loadIndex 首装载失败，自动跳下一首',
              detail: '$e');
          loadIndex++;
        }
      }
      if (loaded == null) {
        state = state.copyWith(
          errorText: autoSkipped > 0
              ? t('连续 {0} 首无法读取，已停止播放（文件可能损坏或被移动）').replaceAll('{0}', '${autoSkipped - 1}')
              : t('播放失败：文件可能已被移动或删除'),
        );
        return;
      }
      if (autoSkipped > 0) {
        skipped += autoSkipped;
      }
      final finalIndex = loadIndex;
      // 这一次开播"打算播的就是它"：后续自动跳歌从这里往下走一首，
      // 不会被内核自己的前进叠加成"连跳好几首"。
      _intendedIndex = finalIndex;
      _lastJumpAt = DateTime.now();
      state = state.copyWith(
        queue: playable,
        currentIndex: finalIndex,
        currentSong: playable[finalIndex],
        totalDuration: null,
        clearError: true,
      );
      _onSongSwitched(finalIndex, resumePosition: resume && finalIndex == targetIndex);
      unawaited(_ensureNotificationPermission());
      await _engine.play();
      if (skipped > 0) {
        state = state.copyWith(errorText: t('已跳过 {0} 首当前平台不支持的格式').replaceAll('{0}', '${skipped}'));
      }
    } catch (e, s) {
      AppLog.e('player', '开播失败', detail: '$e\n$s');
      state = state.copyWith(errorText: t('播放失败：文件可能已被移动或删除'));
    }
  }

  // ── 基础控制 ──

  /// 确保内核已装载当前队列（冷启动恢复后可能只回填了状态、尚未装载）。
  /// 静默装载到当前下标与进度，不自动起播。
  Future<void> _ensureQueueLoaded() async {
    if (_engine.isLoaded || state.queue.isEmpty) return;
    final index = state.currentIndex.clamp(0, state.queue.length - 1);
    _suppressIndexEvent = true;
    try {
      await _engine.setQueue(
        state.queue,
        startIndex: index,
        initialPosition: state.position > Duration.zero ? state.position : null,
      );
    } finally {
      _suppressIndexEvent = false;
    }
  }

  /// 播放 / 继续播放。
  Future<void> play() async {
    if (state.queue.isEmpty) return;
    final _sw = Stopwatch()..start();
    try {
      // 起播前先按曲库对齐一次地址（旧的 content:// id 可能已失效）。
      _syncQueueSongsFromLibrary();
      await _ensureQueueLoaded();
      unawaited(_ensureNotificationPermission());
      // v0.16.7：起播时占用音频焦点，之后才能收到来电/其他音频的打断事件。
      try {
        await _audioSession?.setActive(true);
      } catch (_) {}
      await _engine.play();
      AppLog.i('player', '起播完成（首次出声）',
          detail: '${_sw.elapsedMilliseconds}ms');
    } catch (e) {
      // 自愈：地址过期导致装载/起播失败时，用曲库里的最新地址整队重载一次。
      AppLog.w('player', '播放失败，尝试按曲库刷新地址后重试', detail: '$e');
      if (_syncQueueSongsFromLibrary() && await _reloadQueueAt(state.currentIndex)) {
        return;
      }
      AppLog.e('player', '播放失败', detail: '$e');
      state = state.copyWith(errorText: t('播放失败，请重试'));
    }
  }

  /// 暂停（暂停时落盘进度记忆）。
  Future<void> pause() async {
    await _engine.pause();
    _saveMemoNow();
  }

  /// 播放/暂停切换（迷你条与大播控共用）。
  ///
  /// 队列为空时（首次进入、冷启动后直接点播放键）不再"点了没反应"：
  /// 有上次播放记忆就从那首的原位置续播，没有就随机起播一首。
  /// 应用内临时自检入口（验完即可弃用）：存在标记文件时自动起播并写日志。
  ///
  /// Android 标记：/sdcard/aricove_selftest；Windows 上同一路径会解析到
  /// <当前盘符>:\sdcard\aricove_selftest。桌面 release 用 AppLog 落盘取证，
  /// 因为 debugPrint 在脱管启动时接不到控制台。
  Future<void> _diagSelfTestIfRequested() async {
    try {
      if (!File('/sdcard/aricove_selftest').existsSync()) return;
      await Future<void>.delayed(const Duration(seconds: 8));
      final songs = ref.read(songListProvider).songs;
      AppLog.i('selftest', 'ARICOVE_SELFTEST|songs=${songs.length}');
      if (songs.isEmpty) return;
      AppLog.i('selftest', 'ARICOVE_SELFTEST|first-uri=${songs.first.playableUri.uri}');
      await playQueue(songs, startIndex: 0);
      AppLog.i(
          'selftest',
          'ARICOVE_SELFTEST|after|queue=${state.queue.length}'
          '|playing=${state.isPlaying}|err=${state.errorText ?? ''}');
      await Future<void>.delayed(const Duration(seconds: 6));
      AppLog.i(
          'selftest',
          'ARICOVE_SELFTEST|pos=${state.position.inMilliseconds}'
          '|playing=${state.isPlaying}|err=${state.errorText ?? ''}');
    } catch (e, s) {
      AppLog.w('selftest', 'ARICOVE_SELFTEST|crash|$e|$s');
    }
  }

  Future<void> togglePlay() async {
    if (state.isPlaying) {
      await pause();
      return;
    }
    if (state.queue.isEmpty) {
      // v0.16.2：首次进入直接点播放也把"权限 → 扫描"整条链路走完，
      // 不再只弹一句"曲库是空的"（用户反馈点播放/上下一首没反应）。
      if (ref.read(songListProvider).songs.isEmpty) {
        await ref.read(songListProvider.notifier).scanAndRefresh();
      }
      await _startWithResume();
      return;
    }
    await play();
  }

  /// 无队列时起播（"继续收听"统一入口）：
  /// 有 SQLite 播放记忆 → 恢复上次队列与毫秒进度；没有 → 曲库随机一首。
  Future<void> _startWithResume() async {
    var songs = ref.read(songListProvider).songs;
    // 用户反馈"退出重进直接点播放，啥也放不了，非得找一首歌点进去"：
    // 启动时扫描是异步的，点得快时曲库还空。这里等一小会儿扫描结果，
    // 而不是立刻报"曲库是空的"。
    if (songs.isEmpty) {
      final listState = ref.read(songListProvider);
      if (listState.scanning ||
          (listState.scanProgressText ?? '').isNotEmpty) {
        state = state.copyWith(errorText: t('正在扫描曲库，稍等一下就开始播放…'));
        for (var i = 0; i < 20; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          songs = ref.read(songListProvider).songs;
          if (songs.isNotEmpty) break;
        }
        state = state.copyWith(clearError: true);
      }
    }
    if (songs.isEmpty) {
      state = state.copyWith(errorText: t('曲库还是空的：先去「本地音乐」扫描一遍'));
      return;
    }
    // ① 优先 SQLite 播放记忆（队列 + 曲目 + 毫秒进度；专项指令第五/六节）。
    final snap = _lastSession;
    if (!snap.isEmpty) {
      final byId = {for (final s in songs) s.songId: s};
      final target = byId[snap.songId];
      if (target != null) {
        // 队列里被删/离线的歌优雅剔除，至少保住目标这一首。
        final q = [
          for (final id in snap.queueSongIds)
            if (byId[id] != null) byId[id]!,
        ];
        final restoredQueue = q.isNotEmpty ? q : <Song>[target];
        var idx = restoredQueue.indexWhere((s) => s.songId == target.songId);
        if (idx < 0) idx = 0;
        // 习惯记忆：恢复上次播放模式与音量。
        if (snap.playModeIndex >= 0 &&
            snap.playModeIndex < PlayMode.values.length) {
          state = state.copyWith(mode: PlayMode.values[snap.playModeIndex]);
          await _applyEngineLoop();
        }
        if (snap.volume > 0 && snap.volume <= 1.0) {
          await _engine.setVolume(snap.volume);
        }
        // 把毫秒进度写进进度记忆 → playQueue 的续播逻辑自动从该位置起播。
        if (snap.positionMs > 0) {
          final memo = SongProgressMemo(
            songId: target.songId,
            positionMs: snap.positionMs,
            updatedAt: DateTime.now(),
          );
          state = state.copyWith(
            songProgressMemos: {...state.songProgressMemos, target.songId: memo},
          );
        }
        AppLog.i('player', '按播放记忆续播：${target.title}'
            '（${snap.positionMs}ms，队列 ${restoredQueue.length} 首）');
        await playQueue(restoredQueue, startIndex: idx);
        return;
      }
      // 上次曲目已被删除/离线：清失效记录，优雅回退到随机起播（不崩）。
      unawaited(PlaybackMemoryStore.instance.clearSnapshot());
      _lastSession = const PlaybackMemorySnapshot();
      AppLog.w('player', '上次播放的曲目已不在曲库，清除失效记忆');
    }
    // ② 没有播放记忆：JSON 进度记忆 → 随机一首（旧逻辑兜底）。
    SongProgressMemo? latest;
    for (final memo in state.songProgressMemos.values) {
      if (latest == null || memo.updatedAt.isAfter(latest.updatedAt)) {
        latest = memo;
      }
    }
    var index = -1;
    if (latest != null && latest.positionMs > 0) {
      index = songs.indexWhere((s) => s.songId == latest!.songId);
    }
    final isRandom = index < 0;
    if (isRandom) index = math.Random().nextInt(songs.length);
    AppLog.i(
      'player',
      isRandom
          ? '无播放记忆，随机起播：${songs[index].title}'
          : '按上次进度续播：${songs[index].title}（${latest!.positionMs}ms）',
    );
    await playQueue(songs, startIndex: index);
  }

  /// 跳到队列指定下标（队列面板点选用）。
  Future<void> playAt(int index) => _jumpTo(index);

  /// 下一首。
  Future<void> next() => _skipTo(1);

  /// 上一首。
  Future<void> previous() => _skipTo(-1);

  /// 相对跳转（+1 / -1）；随机模式按候选抽取，单曲循环重新播当前曲。
  Future<void> _skipTo(int delta) async {
    // 用户自己按了上一首/下一首：连续失败计数从头算（别拿上一首的失败
    // 攒着的次数继续跳）。
    _autoSkipCount = 0;
    final q = state.queue;
    // 还没起播时点上一首/下一首：与播放键同一规则（续播上次 / 随机）。
    // v0.16.2：曲库为空时先把"权限 → 扫描"走完，避免首次进入点了没反应。
    if (q.isEmpty) {
      if (ref.read(songListProvider).songs.isEmpty) {
        await ref.read(songListProvider.notifier).scanAndRefresh();
      }
      await _startWithResume();
      return;
    }
    if (state.mode == PlayMode.shuffle) {
      await _playRandom();
      return;
    }
    if (state.mode == PlayMode.singleLoop) {
      await _engine.seek(Duration.zero);
      if (!state.isPlaying) await _engine.play();
      return;
    }
    var i = state.currentIndex + delta;
    if (i < 0) {
      // 顺序播放开头按"上一首"回到列表末尾还是原地，取列表循环语义：回末尾。
      i = state.mode == PlayMode.listLoop ? q.length - 1 : 0;
    } else if (i >= q.length) {
      // 列表循环回开头；顺序播放停在最后一首。
      if (state.mode == PlayMode.listLoop) {
        i = 0;
      } else {
        i = q.length - 1;
        if (!state.isPlaying) {
          state = state.copyWith(errorText: null);
        }
      }
    }
    // 内核队列可能因为“远端放不出来”被收窄过：先按完整队列重装，
    // 否则上一首/下一首会找不到目标、点了没反应。
    if (_engineQueueNarrowed) {
      _engineQueueNarrowed = false;
      try {
        await _engine.setQueue(state.queue, startIndex: i);
        state = state.copyWith(currentIndex: i, clearError: true);
        _onSongSwitched(i);
        await _engine.play();
        return;
      } catch (e) {
        AppLog.w('player', '按完整队列重装失败，退回单曲跳转', detail: '$e');
      }
    }
    await _jumpTo(i);
  }

  /// 随机模式：从"避开最近 10 首"的候选里随机选一首。
  Future<void> _playRandom() async {
    final candidates = state.shuffleCandidateIndexes();
    if (candidates.isEmpty) return;
    final pick = candidates[_random.nextInt(candidates.length)];
    await _jumpTo(pick);
  }

  /// 跳到队列指定下标（切歌统一入口：先结算上一首进度）。
  Future<void> _jumpTo(int index) async {
    if (index < 0 || index >= state.queue.length) return;
    _lastManualJumpAt = DateTime.now();
    _lastJumpAt = _lastManualJumpAt;
    _intendedIndex = index;
    _saveMemoNow();
    try {
      await _ensureQueueLoaded();
      await _engine.seekToIndex(index);
      state = state.copyWith(currentIndex: index, clearError: true);
      _onSongSwitched(index);
      if (!state.isPlaying) await _engine.play();
    } catch (e) {
      // 自愈：地址过期（媒体库 id 变化）时，按曲库刷新地址并整队重载。
      AppLog.w('player', '切歌失败，尝试按曲库刷新地址后重载',
          detail: 'index=$index, $e');
      _syncQueueSongsFromLibrary();
      if (await _reloadQueueAt(index)) return;
      AppLog.e('player', '切歌失败', detail: 'index=$index, $e');
      state = state.copyWith(errorText: t('切歌失败，请重试'));
    }
  }

  /// 切歌后的统一处理：更新当前曲、记历史、恢复进度记忆。
  void _onSongSwitched(int index, {bool resumePosition = false}) {
    _crossfadeTimer?.cancel();
    _crossfadeTriggered = false;
    _uriRefreshTried = false;
    final song = index >= 0 && index < _engine.queue.length
        ? _engine.queue[index]
        : null;
    if (song == null) return;
    final recent = [song.songId, ...state.recentlyPlayedIds];
    // 去重保留顺序，最近列表最多留 100 条（内存友好；随机避开只取前 10）。
    final dedup = <String>[];
    for (final id in recent) {
      if (!dedup.contains(id)) dedup.add(id);
      if (dedup.length >= 100) break;
    }
    state = state.copyWith(
      currentSong: song,
      currentIndex: index,
      recentlyPlayedIds: dedup,
      position: resumePosition
          ? (state.songProgressMemos[song.songId]?.position ?? Duration.zero)
          : Duration.zero,
      totalDuration: null,
    );
    if (!resumePosition) {
      // 新开播的曲子：若有旧记忆但接近曲尾，从头播（规格 1.2）。
      final memo = state.songProgressMemos[song.songId];
      if (memo != null && memo.isNearEnd(null)) {
        state = state.copyWith(position: Duration.zero);
      }
    }
    _updateMediaSession(song);
    // v0.9.8（第九批反馈"收听统计一直没动静"）：真正把播放写进流水。
    // 老代码里 markPlayed 从头到尾**没有任何调用点**，所以统计永远是 0——
    // 切歌的统一出口就在本方法（索引流与手动切歌都收敛到这里），在这里记最准。
    // 同一首 30 秒内重复上报由 markPlayed 内部去重，不会把次数刷虚。
    try {
      ref.read(playlistStateProvider.notifier).markPlayed(song.songId);
    } catch (e) {
      AppLog.w('stats', '记录播放流水失败（不影响播放）', detail: '$e');
    }
  }

  /// 切歌后更新锁屏/通知栏（v0.16.7：改走原生 MediaSession + MediaStyle 通知）。
  void _updateMediaSession(Song song) {
    unawaited(_pushNativeMedia(song));
  }

  bool _isLiked(String songId) {
    try {
      return ref.read(playlistStateProvider).likes.contains(songId);
    } catch (_) {
      return false;
    }
  }

  /// 推一次「当前曲目 + 播放状态」给原生通知。
  Future<void> _pushNativeMedia(Song song, {String? artPath}) async {
    try {
      var path = artPath ?? song.coverUri;
      if (path == null || path.isEmpty) {
        path = await CoverStore.instance.coverFor(song);
      }
      // 期间可能又切歌了：只允许"当前这首"更新。
      if (state.currentSong?.songId != song.songId) return;
      final exists = path != null && path.isNotEmpty && File(path).existsSync();
      await NativeMediaSession.update(
        title: song.title,
        artist: song.artist,
        album: song.album,
        artPath: exists ? path : null,
        duration: song.duration,
        position: state.position,
        playing: state.isPlaying,
      );
    } catch (e) {
      AppLog.w('media', '原生媒体通知更新失败（不影响播放）', detail: '$e');
    }
  }

  /// 播放/暂停变化时刷新锁屏控件状态。
  void _syncNativePlaybackState() {
    final song = state.currentSong;
    if (song == null) return;
    unawaited(NativeMediaSession.update(
      title: song.title,
      artist: song.artist,
      album: song.album,
      artPath: song.coverUri,
      duration: song.duration,
      position: state.position,
      playing: state.isPlaying,
    ));
  }

  /// 跳转进度。
  Future<void> seek(Duration position) async {
    await _engine.seek(position);
    state = state.copyWith(position: position);
    _syncNativePlaybackState();
  }

  /// 音量（0.0–1.0；与系统音量解耦——只作用于本 App 内核输出）。
  Future<void> setVolume(double volume) async {
    await _engine.setVolume(volume);
    state = state.copyWith(volume: volume.clamp(0.0, 1.0));
  }

  /// 设置倍速（0.5–2.0，步进由 UI 控制；配置持久化）。
  Future<void> setSpeed(double speed) async {
    final config = state.speedConfig.withSpeed(speed);
    await _engine.setSpeed(config.safeSpeed);
    state = state.copyWith(speedConfig: config);
    _persistPlaybackDetails();
  }

  /// 设置播放模式并按模式调整内核循环行为。
  Future<void> setPlayMode(PlayMode mode) async {
    state = state.copyWith(mode: mode);
    await _applyEngineLoop();
    _persistPlaybackDetails();
    AppLog.i('player', '播放模式切换', detail: mode.name);
  }

  /// 播放逻辑循环切换按钮（规格 §5.1 必做）：
  /// 顺序播放 → 单曲循环 → 列表循环 → 随机 → 顺序。
  Future<void> cyclePlayMode() async {
    const order = [
      PlayMode.sequential,
      PlayMode.singleLoop,
      PlayMode.listLoop,
      PlayMode.shuffle,
    ];
    final nextMode = order[(order.indexOf(state.mode) + 1) % order.length];
    await setPlayMode(nextMode);
  }

  /// 把模式翻译成内核循环设置：
  ///   单曲循环 → LoopMode.one；列表循环 → LoopMode.all；顺序/随机 → off（自行接管）。
  Future<void> _applyEngineLoop() async {
    switch (state.mode) {
      case PlayMode.singleLoop:
        await _engine.setLoopOne(true);
        break;
      case PlayMode.listLoop:
        await _engine.setLoopOne(false);
        await _engine.setLoopAll(true);
        break;
      case PlayMode.sequential:
      case PlayMode.shuffle:
        await _engine.setLoopOne(false);
        await _engine.setLoopAll(false);
        break;
    }
  }

  // ── 队列操作 ──

  /// 添加到队列末尾（若未在播放则直接开播）。
  Future<void> addToQueue(Song song) async {
    if (state.queue.isEmpty) {
      await playQueue([song]);
      return;
    }
    await _engine.insertQueueItem(state.queue.length, song);
    state = state.copyWith(queue: [...state.queue, song]);
  }

  /// "下一首播放"：插到当前曲目之后（规格 1.4 插队语义）。
  Future<void> playNext(Song song) async {
    if (state.queue.isEmpty) {
      await playQueue([song]);
      return;
    }
    final index = QueueOps.playNextIndex(
      currentIndex: state.currentIndex,
      queueLength: state.queue.length,
    );
    await _engine.insertQueueItem(index, song);
    final q = [...state.queue]..insert(index, song);
    state = state.copyWith(queue: q);
    AppLog.i('player', '下一首播放插队', detail: song.title);
  }

  /// 移除队列中指定下标的歌（当前正在播的这首歌不允许从队列移除）。
  Future<void> removeAt(int index) async {
    if (index < 0 ||
        index >= state.queue.length ||
        index == state.currentIndex) {
      return;
    }
    await _engine.removeQueueItem(index);
    final q = [...state.queue]..removeAt(index);
    final newCur = index < state.currentIndex
        ? state.currentIndex - 1
        : state.currentIndex;
    state = state.copyWith(queue: q, currentIndex: newCur);
  }

  /// 清空队列（停止播放，保留设置）。
  Future<void> clearQueue() async {
    await _engine.clearQueue();
    state = PlayerStateData(
      speedConfig: state.speedConfig,
      mode: state.mode,
      songProgressMemos: state.songProgressMemos,
      recentlyPlayedIds: state.recentlyPlayedIds,
    );
  }

  // ── 进度记忆与持久化 ──

  /// 立即落盘当前曲目进度（暂停/切歌/定期触发）。
  void _saveMemoNow() {
    final song = state.currentSong;
    if (song == null || state.position <= Duration.zero) return;
    final memo = SongProgressMemo(
      songId: song.songId,
      positionMs: state.position.inMilliseconds,
      updatedAt: DateTime.now(),
    );
    final memos = {...state.songProgressMemos, song.songId: memo};
    // 只保留最近 500 条（超出淘汰最旧）。
    if (memos.length > 500) {
      final sorted = memos.values.toList()
        ..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
      for (final old in sorted.take(memos.length - 500)) {
        memos.remove(old.songId);
      }
    }
    state = state.copyWith(songProgressMemos: memos);
    _persistPlaybackDetails();
    // SQLite 播放记忆快照（v0.13.0）：曲目/进度/队列/模式/音量即时落盘。
    _saveSnapshot();
  }

  /// 当前播放会话快照 → SQLite（播放记忆仓库；失败静默，不影响播放）。
  void _saveSnapshot() {
    final song = state.currentSong;
    if (song == null) return;
    final snapshot = PlaybackMemorySnapshot(
      songId: song.songId,
      positionMs: state.position.inMilliseconds,
      queueSongIds: [for (final s in state.queue) s.songId],
      queueIndex: state.currentIndex.clamp(0, state.queue.length - 1),
      playModeIndex: state.mode.index,
      volume: state.volume,
      updatedAt: DateTime.now(),
    );
    unawaited(PlaybackMemoryStore.instance.saveSnapshot(snapshot));
    unawaited(PlaybackMemoryStore.instance.recordPlayed(song.songId));
  }

  /// 播放细节持久化（倍速/模式/进度记忆/最近已播；键 SettingsKeys.playbackDetails）。
  Future<void> _persistPlaybackDetails() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return; // 测试环境/未初始化时跳过。
    try {
      await store.writeJson(SettingsKeys.playbackDetails, {
        'speed': state.speedConfig.safeSpeed,
        'mode': state.mode.index,
        'recent': state.recentlyPlayedIds,
        'memos': {
          for (final m in state.songProgressMemos.values)
            m.songId: m.positionMs,
        },
      });
    } catch (e) {
      AppLog.w('player', '播放细节持久化失败', detail: '$e');
    }
  }

  /// 启动时恢复持久化的播放细节（main 装配时调用一次）。
  Future<void> restorePlaybackDetails() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      final raw = await store.readJson(SettingsKeys.playbackDetails);
      if (raw is! Map) return;
      final speed = (raw['speed'] as num?)?.toDouble() ?? 1.0;
      final modeIndex = (raw['mode'] as num?)?.toInt() ?? 0;
      final mode = modeIndex >= 0 && modeIndex < PlayMode.values.length
          ? PlayMode.values[modeIndex]
          : PlayMode.sequential;
      final memosRaw = raw['memos'];
      final memos = <String, SongProgressMemo>{};
      if (memosRaw is Map) {
        memosRaw.forEach((k, v) {
          if (k is String && v is num) {
            memos[k] = SongProgressMemo(
              songId: k,
              positionMs: v.toInt(),
              updatedAt: DateTime.now(),
            );
          }
        });
      }
      final recent = <String>[
        if (raw['recent'] is List)
          for (final id in (raw['recent'] as List))
            if (id is String) id,
      ];
      state = state.copyWith(
        speedConfig: state.speedConfig.withSpeed(speed),
        mode: mode,
        songProgressMemos: memos,
        recentlyPlayedIds: recent,
      );
      AppLog.i('player', '播放细节已恢复',
          detail: 'speed=$speed mode=${mode.name} memos=${memos.length}');
    } catch (e) {
      AppLog.w('player', '播放细节恢复失败', detail: '$e');
    }
    // SQLite 播放记忆（v0.13.0）：上次曲目/毫秒进度/队列顺序（"继续收听"数据源）。
    try {
      final snapshot = await PlaybackMemoryStore.instance.loadSnapshot();
      _lastSession = snapshot;
      if (!snapshot.isEmpty) {
        final recent = await PlaybackMemoryStore.instance.recentSongIds();
        AppLog.i('player', '播放记忆已恢复',
            detail: 'song=${snapshot.songId} pos=${snapshot.positionMs}ms'
                ' queue=${snapshot.queueSongIds.length}');
        // 最近播放历史以 SQLite 为准（比 JSON 细，带去重顺序）。
        if (recent.isNotEmpty) {
          state = state.copyWith(recentlyPlayedIds: recent);
        }
      }
    } catch (e) {
      AppLog.w('player', '播放记忆恢复失败（视为无记忆）', detail: '$e');
    }
  }

  /// 冷启动：把上次会话回填到全局状态（**不自动起播**）。
  ///
  /// 与旧逻辑的区别：旧版只在"点播放且队列为空"时才临时读记忆，冷启动后
  /// 迷你条/播放页没有任何当前曲目，上一首/下一首也拿不到队列。现在启动即
  /// 恢复：当前曲、队列、毫秒进度、模式、音量全部回到状态，内核静默预装载
  /// 到上次位置；点播放从原位继续，点上一首/下一首直接在恢复的队列上切换。
  ///
  /// 曲库还没恢复（为空）时直接返回，等扫描/缓存就绪后再调用一次。
  Future<void> restoreSessionFromMemory() async {
    if (_sessionRestored) return;
    final snap = _lastSession;
    if (snap.isEmpty) return;
    final songs = ref.read(songListProvider).songs;
    if (songs.isEmpty) return;
    final byId = {for (final s in songs) s.songId: s};
    final target = byId[snap.songId];
    if (target == null) {
      // 上次曲目已被删除/移出曲库：清失效记录，不阻塞启动。
      unawaited(PlaybackMemoryStore.instance.clearSnapshot());
      _lastSession = const PlaybackMemorySnapshot();
      AppLog.w('player', '上次播放的曲目已不在曲库，跳过会话恢复');
      return;
    }
    final queue = <Song>[
      for (final id in snap.queueSongIds)
        if (byId[id] != null) byId[id]!,
    ];
    final restoredQueue = queue.isEmpty ? <Song>[target] : queue;
    var index = restoredQueue.indexWhere((s) => s.songId == target.songId);
    if (index < 0) index = 0;
    final posMs = snap.positionMs < 0 ? 0 : snap.positionMs;
    final position = Duration(milliseconds: posMs);

    if (snap.playModeIndex >= 0 &&
        snap.playModeIndex < PlayMode.values.length) {
      state = state.copyWith(mode: PlayMode.values[snap.playModeIndex]);
      await _applyEngineLoop();
    }
    if (snap.volume > 0 && snap.volume <= 1.0) {
      await _engine.setVolume(snap.volume);
    }
    state = state.copyWith(
      queue: restoredQueue,
      currentIndex: index,
      currentSong: target,
      position: position,
      totalDuration: target.duration,
      volume: snap.volume.clamp(0.0, 1.0).toDouble(),
      isPlaying: false,
      clearError: true,
    );
    _sessionRestored = true;

    // v0.16.4：不再在启动时把整队（可能是几百首）预装载进内核。
    // 原因：① 用户打开 App 就看到"自动遍历所有歌曲"，启动很重；
    // ② 缓存/历史里的 content:// 地址可能已随媒体库重建失效，预装载会把
    //    旧地址灌进内核，之后点歌全走"仅 jump"快路径 → 全部播放失败。
    // 现在改为真正起播时（play / playQueue）才按需装载，地址也是最新的。
  }

  /// 冷启动空闲预装载（v0.17.0+50）。
  ///
  /// 根因：首次起播时才现场做 ① libmpv 装载 ② 打开解码源/音频输出
  /// ③ 整队 playlist 装载，三者叠加就是"点播放卡好几秒"。
  /// 这里在启动后空闲时静默做完（play:false，不自动起播），
  /// 首次点播放只剩一次 play()。失败静默，起播时仍走原自愈重载。
  Future<void> _preloadQueueInIdle() async {
    if (_engine.isLoaded) return;
    // 让首帧、曲库缓存恢复与启动期 I/O 先落定。
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (_engine.isLoaded || state.isPlaying || state.queue.isEmpty) return;
    final sw = Stopwatch()..start();
    try {
      await _engine.warmUp();
      await _ensureQueueLoaded();
      AppLog.i('player', '空闲预装载完成', detail: '${sw.elapsedMilliseconds}ms');
    } catch (e) {
      AppLog.w('player', '空闲预装载失败（起播时会重试）', detail: '$e');
    }
  }
  /// 清除错误提示（页面展示后调用）。
  void clearError() {
    if (state.errorText != null) state = state.copyWith(clearError: true);
  }

  /// 注册系统媒体按键路由（耳机/锁屏/通知栏控件；四模式切歌逻辑留在本层）。
  /// 幂等：重复 build 覆盖旧回调即可。
  void _registerMediaKeyRouter() {
    MediaKeyRouter.next = () => next();
    MediaKeyRouter.previous = () => previous();
    MediaKeyRouter.play = () async {
      if (!state.isPlaying) await togglePlay();
    };
    MediaKeyRouter.pause = () async {
      if (state.isPlaying) await togglePlay();
    };
    // 锁屏/通知栏拖动进度条。
    MediaKeyRouter.seek = (position) => seek(position);
    // 锁屏爱心：把当前这首加进/移出「我喜欢的」。
    MediaKeyRouter.like = () async {
      final song = state.currentSong;
      if (song == null) return;
      await ref.read(playlistStateProvider.notifier).toggleLike(song.songId);
      AppLog.i('media', '锁屏爱心切换',
          detail: '${song.title} → ${_isLiked(song.songId) ? '喜欢' : '取消'}');
    };
  }
}

/// 播放器全局状态 Provider（全 App 唯一；页面 watch 只读）。
final playerStateProvider =
    NotifierProvider<PlayerController, PlayerStateData>(PlayerController.new);


