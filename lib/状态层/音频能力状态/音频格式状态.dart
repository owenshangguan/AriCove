// 状态层：设备解码格式自检状态（v0.9.7）。
//
// 职责：
//   · 启动后**静默**跑一次（首次安装 / 隔 30 天 / 上次没测完）；
//   · 正在听歌时也能测：探测用独立静音 Player，只放慢节奏，不打断播放；
//   · 结果落盘，设置页可查看，也可手动"重新检测"。
//
// 为什么要状态层而不是在启动代码里直接跑：
//   ① 结果要跨页面共享（设置页展示、扫描时提示"这种格式本机可能不支持"）；
//   ② 需要可恢复的"进行中/待测/已完成"三态，界面才能显示进度而不是一句"在测"。

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/工具/应用日志.dart';
import '../../数据层/取数仓库/音频格式探测.dart';
import '../../数据层/取数仓库/系统权限.dart';
import '../播放器状态/播放器状态.dart';

/// 持久化键（独立于设置项：它更像"设备信息"而不是用户偏好）。
const String kAudioFormatSupportKey = 'audioFormatSupport';

/// 自检状态。
class AudioFormatState {
  const AudioFormatState({
    this.result,
    this.testing = false,
    this.currentId,
  });

  /// 最近一次完整体检结果（null = 还没测过）。
  final AudioFormatProbeResult? result;

  /// 是否正在检测。
  final bool testing;

  /// 正在测的格式 id（界面显示"正在检测 FLAC…"）。
  final String? currentId;

  /// 是否支持某格式（null = 未知）。
  bool? supports(String id) => result?.support[id];

  AudioFormatState copyWith({
    AudioFormatProbeResult? result,
    bool? testing,
    String? currentId,
    bool clearCurrent = false,
  }) {
    return AudioFormatState(
      result: result ?? this.result,
      testing: testing ?? this.testing,
      currentId: clearCurrent ? null : (currentId ?? this.currentId),
    );
  }
}

/// 控制器。
class AudioFormatController extends Notifier<AudioFormatState> {
  @override
  AudioFormatState build() {
    // 首帧就把磁盘结果读回来（同步读不了，交给 restore 在启动流程里调）。
    return const AudioFormatState();
  }

  /// 读回上次结果。
  Future<void> restore() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      final raw = await store.readJson(kAudioFormatSupportKey);
      final parsed = AudioFormatProbeResult.fromJson(raw);
      if (parsed != null) state = state.copyWith(result: parsed);
    } catch (e) {
      AppLog.w('probe', '读取格式自检结果失败', detail: '$e');
    }
  }

  /// 需要时静默跑一次（启动调用；force = 用户在设置页点"重新检测"）。
  Future<void> runIfNeeded({bool force = false}) async {
    if (state.testing) return;
    if (!force && !AudioFormatProbe.shouldRun(state.result)) return;
    await _run();
  }

  Future<void> _run() async {
    if (state.testing) return;
    state = state.copyWith(testing: true);
    final partial = <String, bool>{};
    final support = await AudioFormatProbe.run(
      shouldPause: () => ref.read(playerStateProvider).isPlaying,
      onOne: (id, ok) {
        partial[id] = ok;
        if (ref.read(playerStateProvider).isPlaying) return;
        state = AudioFormatState(
          result: AudioFormatProbeResult(
            support: Map<String, bool>.from(partial),
            at: DateTime.now(),
          ),
          testing: true,
          currentId: id,
        );
      },
    );
    if (support.isEmpty) {
      // 没有拿到任何结果（异常/环境不支持）：保留原结果，不当成"全部不支持"。
      state = state.copyWith(testing: false, clearCurrent: true);
      return;
    }
    final result = AudioFormatProbeResult(
      support: support,
      at: DateTime.now(),
    );
    state = AudioFormatState(result: result);
    final store = SettingsStore.instance;
    if (store.isAttached) {
      try {
        await store.writeJson(kAudioFormatSupportKey, result.toJson());
      } catch (e) {
        AppLog.w('probe', '保存格式自检结果失败', detail: '$e');
      }
    }
  }
}

/// 本机硬件音频解码器 MIME 集合（格式页标注"硬件/软件"用；每次进程读一次）。
final audioHardwareMimesProvider = FutureProvider<Set<String>>(
  (ref) => SystemCapability.audioHardwareMimeTypes(),
);

/// 全局唯一。
final audioFormatSupportProvider =
    NotifierProvider<AudioFormatController, AudioFormatState>(
        AudioFormatController.new);
