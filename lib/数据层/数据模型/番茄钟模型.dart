// 数据层/数据模型：番茄钟（规格十二·补 C2）。
import '../../核心层/多语言/多语言服务.dart';
//
// 本文件只定义**时长配置、运行态、平台能力位**：
//   - 工作/休息时长可自定义（工作默认 25、最长 300）；到时提示
//     （声音/震动/同时，可自定义提示音）；结束提示短暂打断当前音乐且不自动恢复；
//   - 背景取所选歌曲的鲜艳动态取色，颜色随曲目缓慢变化；
//   - 防息屏常亮（全平台，wakelock 接口位）；
//   - 安卓真·屏幕钉住（lock task）留后期位，iOS/桌面不支持。
//
// 不实现：计时器逻辑、通知提示、取色算法、屏幕常亮调用。

/// 结束提示方式（CompletionPromptStyle）：规格 C2"声音 / 震动 / 同时"。
enum CompletionPromptStyle {
  /// 仅提示音
  sound,

  /// 仅震动
  vibration,

  /// 同时（默认）
  both,
}

/// 番茄钟阶段（PomodoroPhase）。
enum PomodoroPhase {
  /// 专注工作
  work,

  /// 短休息
  shortBreak,

  /// 长休息（每完成若干个工作周期后进入）
  longBreak,
}

/// 番茄钟配置（PomodoroConfig）：挂在设置状态层持久化。
class PomodoroConfig {
  const PomodoroConfig({
    this.workMinutes = 25,
    this.shortBreakMinutes = 5,
    this.longBreakMinutes = 15,
    this.longBreakEnabled = true,
    this.longBreakEvery = 4,
    this.autoStartNext = false,
    this.keepScreenOn = true,
    this.promptStyle = CompletionPromptStyle.both,
    this.customPromptSoundPath,
    this.interruptPlayback = true,
    this.autoResumeAfterPrompt = false,
    this.playAudioOnFinish = false,
    this.useSongPalette = true,
    this.fallbackColorArgb = 0xFF3D5AFE,
    this.paletteDriftSeconds = 20,
  });

  /// 工作时长的硬上限（分钟）：**300**（规格 C2：默认 25，最长 300）。
  static const int maxWorkMinutes = 300;

  /// 工作时长（分钟）。默认 25。
  /// 调参影响：常见 15/25/45/50；改动只影响新周期，进行中的周期不受影响。
  final int workMinutes;

  /// 短休息时长（分钟）。默认 5。
  final int shortBreakMinutes;

  /// 长休息时长（分钟）。默认 15。
  final int longBreakMinutes;

  /// 是否启用长休息。默认 **true**（规格 C2：是否长休息由用户选择）。
  final bool longBreakEnabled;

  /// 每完成几个工作周期进入一次长休息。默认 4。
  /// 调参影响：经典番茄法为 4；设为 0 或 [longBreakEnabled] == false 时不进长休息。
  final int longBreakEvery;

  /// 阶段结束后是否自动开始下一阶段（默认 false：等用户点开始）。
  final bool autoStartNext;

  /// 是否保持屏幕常亮（默认 true——番茄钟盯时间时息屏很影响体验）。
  /// 实现位：见 取数仓库/常亮与屏幕固定接口.dart。
  final bool keepScreenOn;

  /// 结束提示方式（规格 C2：声音 / 震动 / 同时，用户可选）。
  final CompletionPromptStyle promptStyle;

  /// 自定义提示音路径（null = 用系统默认提示音；文件须在本机，不上传）。
  final String? customPromptSoundPath;

  /// 结束提示是否**短暂打断**当前音乐（默认 true，规格 C2）。
  /// 打开时：暂停/压低当前播放 → 播提示 → 停止；是否续播看 [autoResumeAfterPrompt]。
  final bool interruptPlayback;

  /// 提示结束后是否自动恢复原播放。默认 **false**（规格 C2：由用户决定，不自动续播）。
  final bool autoResumeAfterPrompt;

  /// 阶段结束时是否播放音乐/白噪音（默认 false，避免突然出声）。
  final bool playAudioOnFinish;

  /// 背景是否使用所选歌曲的鲜艳动态取色（默认 true）。
  /// 数据来源：外观状态里的 DynamicPalette（全 App 共享取色结果）。
  final bool useSongPalette;

  /// 取色兜底色（ARGB）：**无播放时**用最近一次取色；连最近取色也没有则用此默认底色
  /// （规格 C2）。默认与主题占位主色一致（0xFF3D5AFE）。
  final int fallbackColorArgb;

  /// 工作时长是否越过硬上限（300 分钟）。
  bool get isWorkMinutesOverLimit => workMinutes > maxWorkMinutes;

  /// 夹紧后的工作时长（1–300 分钟；UI/状态层写入前都应过这里）。
  int get safeWorkMinutes =>
      workMinutes < 1 ? 1 : (workMinutes > maxWorkMinutes ? maxWorkMinutes : workMinutes);

  /// 颜色随曲目缓慢变化的周期（秒）。默认 20s。
  /// 调参影响：过短会显得闪烁、分散注意力；建议 15–60s。
  final int paletteDriftSeconds;

  /// 单个阶段的总时长。
  ///
  /// 参数 [phase]：要查询的阶段；返回对应分钟数的 Duration。
  Duration durationOf(PomodoroPhase phase) {
    switch (phase) {
      case PomodoroPhase.work:
        return Duration(minutes: workMinutes);
      case PomodoroPhase.shortBreak:
        return Duration(minutes: shortBreakMinutes);
      case PomodoroPhase.longBreak:
        return Duration(minutes: longBreakMinutes);
    }
  }

  /// 判断某个已完成的周期数是否该进入长休息。
  ///
  /// 参数 [completedWorkCycles]：已完成的工作周期数（从 1 开始计）。
  bool shouldTakeLongBreak(int completedWorkCycles) {
    if (!longBreakEnabled) return false; // 规格 C2：是否长休息由用户选择（默认开）
    if (longBreakEvery <= 0) return false;
    return completedWorkCycles % longBreakEvery == 0;
  }

  /// 序列化（番茄钟配置持久化用）。
  Map<String, Object?> toJson() => <String, Object?>{
        'workMinutes': workMinutes,
        'shortBreakMinutes': shortBreakMinutes,
        'longBreakMinutes': longBreakMinutes,
        'longBreakEnabled': longBreakEnabled,
        'longBreakEvery': longBreakEvery,
        'autoStartNext': autoStartNext,
        'keepScreenOn': keepScreenOn,
        'promptStyle': promptStyle.name,
        'customPromptSoundPath': customPromptSoundPath,
        'interruptPlayback': interruptPlayback,
        'autoResumeAfterPrompt': autoResumeAfterPrompt,
        'playAudioOnFinish': playAudioOnFinish,
        'useSongPalette': useSongPalette,
        'fallbackColorArgb': fallbackColorArgb,
        'paletteDriftSeconds': paletteDriftSeconds,
      };

  /// 反序列化（坏数据回落默认值，不抛出）。
  static PomodoroConfig fromJson(Object? raw) {
    if (raw is! Map) return const PomodoroConfig();
    int intOf(Object? v, int fallback) => v is int ? v : fallback;
    bool boolOf(Object? v, bool fallback) => v is bool ? v : fallback;
    final style = CompletionPromptStyle.values.firstWhere(
      (s) => s.name == raw['promptStyle'],
      orElse: () => CompletionPromptStyle.both,
    );
    return PomodoroConfig(
      workMinutes: intOf(raw['workMinutes'], 25).clamp(1, maxWorkMinutes),
      shortBreakMinutes: intOf(raw['shortBreakMinutes'], 5).clamp(1, 60),
      longBreakMinutes: intOf(raw['longBreakMinutes'], 15).clamp(1, 120),
      longBreakEnabled: boolOf(raw['longBreakEnabled'], true),
      longBreakEvery: intOf(raw['longBreakEvery'], 4).clamp(0, 12),
      autoStartNext: boolOf(raw['autoStartNext'], false),
      keepScreenOn: boolOf(raw['keepScreenOn'], true),
      promptStyle: style,
      customPromptSoundPath: raw['customPromptSoundPath'] as String?,
      interruptPlayback: boolOf(raw['interruptPlayback'], true),
      autoResumeAfterPrompt: boolOf(raw['autoResumeAfterPrompt'], false),
      playAudioOnFinish: boolOf(raw['playAudioOnFinish'], false),
      useSongPalette: boolOf(raw['useSongPalette'], true),
      fallbackColorArgb: intOf(raw['fallbackColorArgb'], 0xFF3D5AFE),
      paletteDriftSeconds: intOf(raw['paletteDriftSeconds'], 20).clamp(5, 120),
    );
  }

  PomodoroConfig copyWith({
    int? workMinutes,
    int? shortBreakMinutes,
    int? longBreakMinutes,
    bool? longBreakEnabled,
    int? longBreakEvery,
    bool? autoStartNext,
    bool? keepScreenOn,
    CompletionPromptStyle? promptStyle,
    String? customPromptSoundPath,
    bool? interruptPlayback,
    bool? autoResumeAfterPrompt,
    bool? playAudioOnFinish,
    bool? useSongPalette,
    int? fallbackColorArgb,
    int? paletteDriftSeconds,
  }) {
    return PomodoroConfig(
      workMinutes: workMinutes ?? this.workMinutes,
      shortBreakMinutes: shortBreakMinutes ?? this.shortBreakMinutes,
      longBreakMinutes: longBreakMinutes ?? this.longBreakMinutes,
      longBreakEnabled: longBreakEnabled ?? this.longBreakEnabled,
      longBreakEvery: longBreakEvery ?? this.longBreakEvery,
      autoStartNext: autoStartNext ?? this.autoStartNext,
      keepScreenOn: keepScreenOn ?? this.keepScreenOn,
      promptStyle: promptStyle ?? this.promptStyle,
      customPromptSoundPath: customPromptSoundPath ?? this.customPromptSoundPath,
      interruptPlayback: interruptPlayback ?? this.interruptPlayback,
      autoResumeAfterPrompt:
          autoResumeAfterPrompt ?? this.autoResumeAfterPrompt,
      playAudioOnFinish: playAudioOnFinish ?? this.playAudioOnFinish,
      useSongPalette: useSongPalette ?? this.useSongPalette,
      fallbackColorArgb: fallbackColorArgb ?? this.fallbackColorArgb,
      paletteDriftSeconds: paletteDriftSeconds ?? this.paletteDriftSeconds,
    );
  }
}

/// 番茄钟运行态（PomodoroRuntimeState）：**瞬时状态**，不持久化。
class PomodoroRuntimeState {
  const PomodoroRuntimeState({
    this.phase = PomodoroPhase.work,
    this.isRunning = false,
    this.remaining = const Duration(minutes: 25),
    this.completedWorkCycles = 0,
    this.startedAt,
  });

  /// 当前阶段。
  final PomodoroPhase phase;

  /// 是否正在计时。
  final bool isRunning;

  /// 当前阶段剩余时间（UI 每秒刷新用，由状态层下发）。
  final Duration remaining;

  /// 已完成的工作周期数（用于判断长休息）。
  final int completedWorkCycles;

  /// 当前阶段开始时间（null = 未开始）。
  final DateTime? startedAt;

  /// 进度（0–1，1 表示已走完）。剩余时长未知时返回 0，避免除零。
  double progressFor(PomodoroConfig config) {
    final total = config.durationOf(phase).inSeconds;
    if (total <= 0) return 0;
    final left = remaining.inSeconds.clamp(0, total);
    return 1 - (left / total);
  }

  PomodoroRuntimeState copyWith({
    PomodoroPhase? phase,
    bool? isRunning,
    Duration? remaining,
    int? completedWorkCycles,
    DateTime? startedAt,
  }) {
    return PomodoroRuntimeState(
      phase: phase ?? this.phase,
      isRunning: isRunning ?? this.isRunning,
      remaining: remaining ?? this.remaining,
      completedWorkCycles: completedWorkCycles ?? this.completedWorkCycles,
      startedAt: startedAt ?? this.startedAt,
    );
  }
}

/// 番茄钟平台能力位（PomodoroPlatformCapability）。
///
/// 规格：常亮全平台（wakelock）；安卓真·屏幕钉住（lock task）留后期位，
/// iOS/桌面不支持——不支持时 UI 必须置灰并说明，不能假装生效。
class PomodoroPlatformCapability {
  const PomodoroPlatformCapability({
    required this.platformKey,
    required this.keepAwakeSupported,
    required this.lockTaskSupported,
    required this.noteForUi,
  });

  /// 平台标识。
  final String platformKey;

  /// 是否支持"保持屏幕常亮"（本项目要求全平台可做，实现位在取数仓库）。
  final bool keepAwakeSupported;

  /// 是否支持真·屏幕钉住（Android lock task 模式）。
  final bool lockTaskSupported;

  /// 平台限制提示文案。
  final String noteForUi;

  /// 各平台能力占位。
  static final Map<String, PomodoroPlatformCapability> byPlatform =
      <String, PomodoroPlatformCapability>{
    'android': PomodoroPlatformCapability(
      platformKey: 'android',
      keepAwakeSupported: true,
      lockTaskSupported: true,
      noteForUi: t('支持屏幕常亮；"屏幕钉住"需系统授权（后期接入）。'),
    ),
    'ios': PomodoroPlatformCapability(
      platformKey: 'ios',
      keepAwakeSupported: true,
      lockTaskSupported: false,
      noteForUi: t('支持屏幕常亮；iOS 不支持屏幕钉住。'),
    ),
    'macos': PomodoroPlatformCapability(
      platformKey: 'macos',
      keepAwakeSupported: true,
      lockTaskSupported: false,
      noteForUi: t('支持防休眠；不支持屏幕钉住。'),
    ),
    'windows': PomodoroPlatformCapability(
      platformKey: 'windows',
      keepAwakeSupported: true,
      lockTaskSupported: false,
      noteForUi: t('支持防休眠；不支持屏幕钉住。'),
    ),
    'linux': PomodoroPlatformCapability(
      platformKey: 'linux',
      keepAwakeSupported: true,
      lockTaskSupported: false,
      noteForUi: t('支持防休眠（依赖桌面环境）；不支持屏幕钉住。'),
    ),
  };
}
