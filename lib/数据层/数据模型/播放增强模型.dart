// 数据模型：多端专业方向预留位（第十二节）。
//
// 本文件只定义**结构与参数位**，不实现任何功能：
//   1. 无缝播放 / 交叉淡变（gapless / crossfade）
//   2. ReplayGain 响度归一
//   3. CUE 整轨分轨（索引功能，不是解码格式）
//   4. 歌词同步（本地 / 内嵌歌词）
//
// 为什么集中在一个文件：
//   这四项都属于"播放行为的附加配置"，由设置状态层统一持有、统一持久化；
//   集中定义避免每个功能各自发明一套字段名，后期接平台实现时也不必改状态层结构。

/// 无缝播放配置（GaplessConfig）。
///
/// 说明：无缝播放依赖解码器/播放内核的 gapless 能力（just_audio 侧需按官方文档配置，
/// 不同平台支持度不同）。本阶段只留开关，默认关闭 = 保持原始行为。
class GaplessConfig {
  const GaplessConfig({this.enabled = false});

  /// 是否启用 gapless 衔接。
  /// 调参影响：true 时相邻曲目之间不插入静音；平台不支持时应自动回落，而不是报错。
  final bool enabled;

  GaplessConfig copyWith({bool? enabled}) =>
      GaplessConfig(enabled: enabled ?? this.enabled);
}

/// 交叉淡变配置（CrossfadeConfig）。
///
/// 说明：crossfade 由播放内核按"淡出当前曲 + 淡入下一曲"实现；
/// 时长是唯一参数，过大会明显改变听感（尤其古典/现场专辑），默认关闭。
class CrossfadeConfig {
  const CrossfadeConfig({
    this.enabled = false,
    this.durationMs = 3000,
  });

  /// 是否启用交叉淡变（默认关闭 = 保持原始行为）。
  final bool enabled;

  /// 淡变时长（毫秒），默认 3000ms。
  /// 调参影响：0–12000ms 合理区间；小于 500ms 基本听不出，大于 8000ms 会影响连续曲目。
  final int durationMs;

  CrossfadeConfig copyWith({bool? enabled, int? durationMs}) {
    return CrossfadeConfig(
      enabled: enabled ?? this.enabled,
      durationMs: durationMs ?? this.durationMs,
    );
  }
}

/// ReplayGain 响度归一配置（ReplayGainConfig）。
///
/// 说明：读取曲目/专辑增益标签（或分析值）后统一拉平音量；
/// 本阶段只留结构，不读取任何标签、不做任何分析。
class ReplayGainConfig {
  const ReplayGainConfig({
    this.enabled = false,
    this.mode = ReplayGainMode.track,
    this.preventClipping = true,
  });

  /// 是否启用响度归一（默认关闭）。
  final bool enabled;

  /// 归一模式：按曲目 / 按专辑。
  /// 调参影响：按曲目适合随机播放；按专辑保留专辑内的相对动态（听整张专辑更自然）。
  final ReplayGainMode mode;

  /// 是否启用防削波（峰值限制）。
  /// 调参影响：true 时提升音量后不会超过 0dBFS，避免爆音；建议保持开启。
  final bool preventClipping;

  ReplayGainConfig copyWith({
    bool? enabled,
    ReplayGainMode? mode,
    bool? preventClipping,
  }) {
    return ReplayGainConfig(
      enabled: enabled ?? this.enabled,
      mode: mode ?? this.mode,
      preventClipping: preventClipping ?? this.preventClipping,
    );
  }
}

/// ReplayGain 模式。
enum ReplayGainMode {
  /// 按曲目：每首独立拉平（随机播放体验一致）。
  track,

  /// 按专辑：整张专辑用同一增益（保留专辑内部动态）。
  album,
}

/// 播放增强总配置（PlaybackEnhancementConfig）：挂在设置状态层，统一持久化。
///
/// 调参影响：整块默认全部关闭 —— "不加任何处理"是默认行为，
/// 用户不打开这些开关时，播放表现与最朴素的播放器完全一致。
class PlaybackEnhancementConfig {
  const PlaybackEnhancementConfig({
    this.gapless = const GaplessConfig(),
    this.crossfade = const CrossfadeConfig(),
    this.replayGain = const ReplayGainConfig(),
  });

  final GaplessConfig gapless;
  final CrossfadeConfig crossfade;
  final ReplayGainConfig replayGain;

  PlaybackEnhancementConfig copyWith({
    GaplessConfig? gapless,
    CrossfadeConfig? crossfade,
    ReplayGainConfig? replayGain,
  }) {
    return PlaybackEnhancementConfig(
      gapless: gapless ?? this.gapless,
      crossfade: crossfade ?? this.crossfade,
      replayGain: replayGain ?? this.replayGain,
    );
  }
}

/// CUE 分轨中的单轨（CueTrack）。
///
/// 说明：CUE 是"索引文件"——描述一张整轨音频里每首歌的起止时间，
/// 不涉及解码新格式；播放时对同一文件做 seek 区间播放。
class CueTrack {
  const CueTrack({
    required this.index,
    required this.title,
    this.performer,
    required this.start,
    this.end,
  });

  /// 轨号（CUE 文件里的 TRACK 编号，从 1 开始）。
  final int index;

  /// 曲目标题。
  final String title;

  /// 表演者（可选）。
  final String? performer;

  /// 起始时间（相对整轨文件开头）。
  final Duration start;

  /// 结束时间（由下一轨起点推导；最后一轨为整轨结尾，可能为 null 表示到文件末尾）。
  final Duration? end;
}

/// CUE 分轨表（CueSheet）。
class CueSheet {
  const CueSheet({
    required this.audioFilePath,
    required this.tracks,
  });

  /// 对应的整轨音频文件路径。
  final String audioFilePath;

  /// 分轨列表（按 index 升序）。
  final List<CueTrack> tracks;
}

/// 歌词中的一行（LyricLine）。
class LyricLine {
  const LyricLine({
    required this.start,
    required this.text,
    this.end,
    this.words,
    this.translation,
    this.romaji,
  });

  /// 该行开始时间（用于滚动高亮）。
  final Duration start;

  /// 该行结束时间（可由下一行起点推导；null 表示未知）。
  final Duration? end;

  /// 歌词文本（原文行）。
  final String text;

  /// 逐词（卡拉 OK）填充数据（规格 D6：KRC/YRC 逐字高亮）。
  /// null = 该行无逐词数据（此时若整首是仅按行的 LRC，可按字符数**估算分词**填充）。
  final List<LyricWord>? words;

  /// 本行翻译（外文歌同屏显示 原文+翻译；null = 无翻译）。
  final String? translation;

  /// 本行罗马音（同屏显示；null = 无罗马音）。
  final String? romaji;
}

/// 逐词单元（LyricWord）：卡拉 OK 逐字填充的最小单位。
class LyricWord {
  const LyricWord({
    required this.text,
    required this.start,
    required this.end,
  });

  /// 该词文本。
  final String text;

  /// 该词开始时间。
  final Duration start;

  /// 该词结束时间（填充进度 = (now - start) / (end - start)，夹在 0–1）。
  final Duration end;

  /// 填充进度（0–1；用于逐字染色渲染，纯计算不涉及播放）。
  double fillRatioAt(Duration position) {
    final totalMs = end.inMilliseconds - start.inMilliseconds;
    if (totalMs <= 0) return position >= start ? 1.0 : 0.0;
    final ratio = (position.inMilliseconds - start.inMilliseconds) / totalMs;
    if (ratio < 0) return 0.0;
    if (ratio > 1) return 1.0;
    return ratio;
  }
}

/// 歌词格式（LyricsFormatKind）：规格 D6 的逐词/行级来源区分。
enum LyricsFormatKind {
  /// 标准 LRC（仅按行时间轴；逐词可估算分词）
  lrc,

  /// KRC（逐词，卡拉 OK）
  krc,

  /// YRC（逐词）
  yrc,

  /// 音频内嵌歌词
  embedded,

  /// 纯文本（无时间轴）
  plain,
}

/// 歌词时间轴（LyricsTimeline）。
class LyricsTimeline {
  const LyricsTimeline({
    required this.lines,
    this.isSynced = true,
    this.format = LyricsFormatKind.lrc,
    this.offsetMs = 0,
  });

  /// 歌词行（按 start 升序）。
  final List<LyricLine> lines;

  /// 是否带时间轴；false 表示纯文本歌词（只能整段展示，不做逐行同步）。
  final bool isSynced;

  /// 歌词格式（决定能否逐词高亮：krc/yrc 支持；lrc 可估算分词）。
  final LyricsFormatKind format;

  /// 整体时间偏移（毫秒，规格 D6：支持前后挪秒数微调）。
  /// 正值 = 整体推后；UI/取数层用它校正"歌词比歌声快/慢"的主观感受。
  final int offsetMs;

  /// 是否支持逐词（卡拉 OK）高亮。
  bool get supportsWordByWord =>
      format == LyricsFormatKind.krc || format == LyricsFormatKind.yrc;

  /// 应用整体偏移后的副本（正值推后、负值提前）。
  ///
  /// 约束：单行时间**不为负**——提前量过大时把行钳到 0（避免出现负时间轴
  /// 导致高亮计算错乱）；offsetMs 字段本身保留真实累计值供 UI 显示。
  LyricsTimeline withOffsetMs(int delta) {
    Duration clampNonNegative(Duration d) =>
        d < Duration.zero ? Duration.zero : d;
    final shift = Duration(milliseconds: offsetMs + delta);
    return LyricsTimeline(
      lines: <LyricLine>[
        for (final line in lines)
          LyricLine(
            start: clampNonNegative(line.start + shift),
            text: line.text,
            end: line.end == null ? null : clampNonNegative(line.end! + shift),
            words: line.words,
            translation: line.translation,
            romaji: line.romaji,
          ),
      ],
      isSynced: isSynced,
      format: format,
      offsetMs: offsetMs + delta,
    );
  }
}
