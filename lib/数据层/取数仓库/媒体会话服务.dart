// 数据层：媒体会话服务（第二次修正·整改3b"后台保活"）。
//
// 目标：退桌面/锁屏音乐必须继续放，进程不能一退桌面就被杀。
// 做法（audio_service 正规媒体前台服务）：
//   · AriCoveAudioHandler 继承 BaseAudioHandler：承载媒体会话与通知栏/
//     锁屏控件（播放/暂停/切歌），并把耳机/蓝牙媒体键回调转给播放器状态；
//   · AndroidManifest 配 FOREGROUND_SERVICE + FOREGROUND_SERVICE_MEDIA_PLAYBACK
//     + media 类型前台服务 + 通知渠道；Android 13+ 另需运行时通知权限
//     （POST_NOTIFICATIONS，已加 manifest 与权限申请）；
//   · 不调用 androidStopForegroundOnPause（暂停时服务保留，避免恢复延迟）；
//   · 耳机拔出/蓝牙断连（becomingNoisy）自动暂停——系统规范行为，
//     防止突然外放扰民；监听 audio_session 的 becomingNoisyStream。
//
// 职责边界：本服务只做"会话 + 通知 + 按键转发"，播放逻辑全部留在
// AudioEngine 与播放器状态层（勿改播放内核的播放行为）。

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';

import '../../核心层/工具/应用日志.dart';
import '播放内核.dart';
import '../../核心层/多语言/多语言服务.dart';
import '系统权限.dart';

/// AriCove 媒体会话处理器（AriCoveAudioHandler）。
class AriCoveAudioHandler extends BaseAudioHandler with SeekHandler {
  AriCoveAudioHandler(this._engine) {
    _engineRef = _engine;
    // 初始状态就把三个按钮摆好：上一首 / 播放暂停 / 下一首。
    // 老代码只声明了 systemActions（拖动进度），controls 一直是默认的单个播放键，
    // 所以锁屏卡片上"只有播放/暂停，没有上一曲下一曲"（第九批反馈）。
    playbackState.add(playbackState.value.copyWith(
      controls: _controlsFor(playing: false, liked: false),
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices: const [1, 2, 3],
    ));
    // mpv 后端没有统一的 playerStateStream：由 playing + completed 两条流
    // 推导 audio_service 的处理状态（ready / completed；无队列时 idle）。
    void push({bool? playing, bool completed = false}) {
      final effective = playing ?? playbackState.value.playing;
      final processing = _deriveProcessing(completed: completed, playing: effective);
      playbackState.add(playbackState.value.copyWith(
        playing: effective,
        processingState: processing,
        controls: _controlsFor(playing: effective, liked: _liked),
        // 播放中把服务保持为前台（通知栏常驻）；暂停不摘除
        // （androidStopForegroundOnPause 默认 false，即不摘除）。
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [1, 2, 3],
      ));
    }

    _engine.player.stream.playing.listen((playing) {
      push(playing: playing);
      if (!playing) {
        AppLog.i('media', 'mpv 暂停，通知栏保留');
      }
    });
    _engine.player.stream.completed.listen((completed) {
      if (completed) {
        // 单曲播完由播放器状态层决定下一首（四模式逻辑），这里只上报。
        AppLog.i('media', '内核上报 completed，交由播放器状态处理');
        push(completed: true);
      }
    });
    _engine.player.stream.position.listen((pos) {
      if (playbackState.value.updatePosition != pos) {
        playbackState.add(playbackState.value.copyWith(
          updatePosition: pos,
        ));
      }
    });
  }

  final AudioEngine _engine;

  /// 当前曲目是否已"喜欢"（决定锁屏爱心是空心还是实心）。
  bool _liked = false;

  /// 锁屏/通知栏按钮组：喜欢 / 上一首 / 播放暂停 / 下一首。
  ///
  /// 爱心用自定义控件（MediaControl.custom，action 走 customAction），
  /// 图标资源见 android/app/src/main/res/drawable/aricove_heart*.xml。
  List<MediaControl> _controlsFor({
    required bool playing,
    required bool liked,
  }) =>
      [
        MediaControl.custom(
          androidIcon: liked
              ? 'drawable/aricove_heart_filled'
              : 'drawable/aricove_heart',
          label: liked ? t('取消喜欢') : t('喜欢'),
          name: 'like',
        ),
        MediaControl.skipToPrevious,
        if (playing) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
      ];

  /// 切换爱心状态并刷新通知栏（由播放器状态层在喜欢状态变化时调用）。
  void setLiked(bool liked) {
    if (_liked == liked) return;
    _liked = liked;
    playbackState.add(playbackState.value.copyWith(
      controls: _controlsFor(playing: playbackState.value.playing, liked: liked),
      androidCompactActionIndices: const [1, 2, 3],
    ));
  }

  /// 系统自定义按钮回调（爱心）。
  @override
  Future<void> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (name == 'like') {
      await MediaKeyRouter.like?.call();
      return;
    }
    await super.customAction(name, extras);
  }

  /// mpv 状态 → audio_service 处理状态。
  ///
  /// mpv 没有"装载中/缓冲中"的单一状态位，按以下口径推导：
  ///   · 刚放完 → completed（交给状态层决定续播）；
  ///   · 从没推过曲目（无队列且无 MediaItem）→ idle；
  ///   · 其余 → ready（可播/播放中/暂停都算就绪）。
  ///
  /// v0.16.0（锁屏控制台修复）：audio_service 在 idle 状态**不会显示
  /// 通知/锁屏控制台**。旧判定只看 mpv playlist 是否为空——部分路径
  /// （如单曲起播、恢复播放记忆）播放列表短暂为空，会话被打回 idle，
  /// 锁屏操作台就不见了。现在只要状态层推过 MediaItem（updateNowPlaying），
  /// 就视为 ready，通知栏/锁屏控件不再消失。
  AudioProcessingState _deriveProcessing({
    required bool completed,
    required bool playing,
  }) {
    if (completed) return AudioProcessingState.completed;
    final p = _engineRef?.player;
    final noPlaylist = p == null || p.state.playback.playlist.items.isEmpty;
    if (noPlaylist && mediaItem.value == null) {
      return AudioProcessingState.idle;
    }
    return AudioProcessingState.ready;
  }

  /// 推导状态时访问引擎（构造后回填；测试环境可能为 null）。
  static AudioEngine? _engineRef;

  /// 耳机拔出/蓝牙断连自动暂停（防外放扰民；系统规范行为）。
  void listenBecomingNoisy() {
    final session = AudioSession.instance;
    session.then((s) {
      s.becomingNoisyEventStream.listen((_) {
        if (_engine.isPlaying) {
          AppLog.i('media', '耳机拔出/断连，自动暂停');
          _engine.pause();
        }
      });
    });
  }

  /// 因音频焦点被抢占而暂停（结束后自动恢复用）。
  bool _pausedByInterruption = false;

  /// 其他 App 抢占音频焦点时自动暂停；焦点归还时自动恢复。
  ///
  /// v0.16.3：此前只监听 becomingNoisy（耳机拔出），没有处理音频焦点丢失，
  /// 导致放视频/其他音乐时本 App 不会被打断，声音交杂在一起听不清。
  /// audio_session 把 Android 的 AudioFocus loss/lossTransient 统一转成
  /// interruptionEventStream 的 begin=true，这里据此暂停；begin=false 时恢复。
  void listenAudioInterruption() {
    AudioSession.instance.then((s) {
      s.interruptionEventStream.listen((event) {
        if (event.begin) {
          if (_engine.isPlaying) {
            _pausedByInterruption = true;
            AppLog.i('media', '音频焦点被抢占，自动暂停');
            MediaKeyRouter.pause?.call() ?? _engine.pause();
          }
        } else if (_pausedByInterruption) {
          _pausedByInterruption = false;
          AppLog.i('media', '音频焦点归还，恢复播放');
          MediaKeyRouter.play?.call() ?? _engine.play();
        }
      });
    });
  }

  /// 锁屏/通知栏显示当前曲目（切歌时由状态层调用）。
  ///
  /// [artUri]：封面图地址。**这是锁屏"染色"的关键**——Android 13+ 的媒体通知
  /// 直接用封面做背景取色，不提供封面就只能是系统默认灰底；
  /// 同时补 [songId]/[duration] 让进度条与"跳回本曲"能对上。
  void updateNowPlaying({
    required String title,
    String? artist,
    String? album,
    Duration? duration,
    String? songId,
    Uri? artUri,
    bool liked = false,
  }) {
    _liked = liked;
    mediaItem.add(MediaItem(
      id: songId ?? title,
      title: title,
      artist: artist ?? t('未知歌手'),
      album: album,
      duration: duration,
      artUri: artUri,
    ));
    playbackState.add(playbackState.value.copyWith(
      controls: _controlsFor(playing: playbackState.value.playing, liked: liked),
      androidCompactActionIndices: const [1, 2, 3],
    ));
  }

  // ── 系统媒体按键回调（锁屏/通知栏/耳机线控）→ 播放内核 ──

  @override
  Future<void> play() => MediaKeyRouter.play?.call() ?? _engine.play();

  @override
  Future<void> pause() => MediaKeyRouter.pause?.call() ?? _engine.pause();

  @override
  Future<void> stop() async {
    await _engine.stop();
    await super.stop();
  }

  @override
  Future<void> skipToNext() => MediaKeyRouter.next?.call() ?? Future.value();

  @override
  Future<void> skipToPrevious() =>
      MediaKeyRouter.previous?.call() ?? Future.value();

  @override
  Future<void> seek(Duration position) => _engine.seek(position);
}

/// 媒体按键路由（MediaKeyRouter）：数据层不反向依赖状态层，
/// 播放器状态启动时把"下一首/上一首/播放/暂停"动作注册到这里，
/// handler 收到系统/耳机按键后经此分发（切歌逻辑含四模式，留在状态层）。
class MediaKeyRouter {
  const MediaKeyRouter._();

  static Future<void> Function()? next;
  static Future<void> Function()? previous;
  static Future<void> Function()? play;
  static Future<void> Function()? pause;

  /// 原生命中通知/MediaSession 的进度拖动（v0.16.7）。
  static Future<void> Function(Duration position)? seek;

  /// 锁屏爱心（"加入我喜欢的"）：由播放器状态层注册。
  static Future<void> Function()? like;
}

/// 媒体会话初始化入口（MediaSessionBootstrapper）。
///
/// 在主入口首帧后调用一次；configure 的 androidStopForegroundOnPause=false
/// 保证暂停时前台服务不关闭（整改3b 明确要求）。
class MediaSessionBootstrapper {
  const MediaSessionBootstrapper._();

  static AriCoveAudioHandler? _handler;

  /// 初始化媒体会话（幂等；返回 handler 供状态层转发按键/更新通知）。
  static Future<AriCoveAudioHandler> ensure() async {
    final existing = _handler;
    if (existing != null) return existing;
    // v0.16.6：audio_service 硬编码 IMPORTANCE_LOW 渠道——锁屏上不会显示。
    // 提前用 HIGH importance 建好渠道；audio_service 发现渠道已存在
    // 就跳过自己的 LOW importance 创建。
    await SystemCapability.fixNotificationChannel();
    final handler = await AudioService.init(
      builder: () => AriCoveAudioHandler(AudioEngine.instance),
      config: AudioServiceConfig(
        androidNotificationChannelId: 'com.aricove.player.playback',
        androidNotificationChannelName: t('AriCove 播放'),
        // v0.16.4：androidNotificationOngoing 与 androidStopForegroundOnPause=false
        // 不能同时开——audio_service 会直接断言失败（debug 下媒体会话初始化
        // 直接抛异常 → 锁屏/通知栏控件不出现）。常驻由前台服务保证，这里关掉。
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: false, // 暂停不关前台服务
        androidNotificationIcon: 'drawable/ic_stat_aricove',
      ),
    );
    _handler = handler;
    handler.listenBecomingNoisy();
    handler.listenAudioInterruption();
    AppLog.i('media', '媒体会话已初始化（后台保活就绪）');
    return handler;
  }

  /// 取当前 handler（未初始化返回 null；测试环境无平台通道时不抛错）。
  static AriCoveAudioHandler? get current => _handler;
}
