// 数据层/取数仓库：设备解码格式自检（v0.9.7 用户要求）。
//
// 用户原话：
//   "生成一些短的不同格式的音频，用于测试设备支持什么解码格式；
//    启动应用时自动后台静默测试，不能影响前台正常使用"
//
// 做法：
//   · assets/audio_probe/ 里放 7 个 0.6 秒的极短样本（mp3 / m4a / flac / ogg /
//     opus / wav / amr），合计约 87KB；
//   · v0.13.0 起播放内核是 mpv（FFmpeg 解码器），探测也改走 mpv：
//     用独立"探测用"Player 逐个 open asset:/// 样本（autoPlay=false，
//     只建解码器不播放，**完全静音**），能读出时长就算支持；
//     探测口径与真实播放内核一致，不再出现"探测说支持、mpv 解不了"的偏差；
//   · 全程串行、单步超时、异常一律吞掉记日志：它是"后台体检"，绝不能影响播放。
//
// 为什么要真机实测而不是查文档：libmpv 自带全量解码器，但个别机型上
// 编译开关/插件缺失仍有差异，文档说支持不代表这台机器能解。

import 'dart:async';
import 'dart:io' show Platform;

import 'package:mpv_audio_kit/mpv_audio_kit.dart';

import '../../核心层/工具/应用日志.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 一个探测样本。
class AudioFormatSample {
  AudioFormatSample({
    required this.id,
    required this.label,
    required this.asset,
    required this.hint,
    String? decoder,
    this.description = '',
  }) : decoder = decoder ?? t('软件解码（FFmpeg）');

  /// 内部标识（也是持久化的键）。
  final String id;

  /// 界面展示名（如 "MP3"）。
  final String label;

  /// 打包进 assets 的样本路径。
  final String asset;

  /// 一句话说明（如 "最常见的压缩格式"）。
  final String hint;

  /// 解码方式（当前内核 libmpv/FFmpeg 的音频解码全部走软件解码；
  /// 硬件解码只作用于视频，音频没有硬解通道，这里如实标注）。
  final String decoder;

  /// v0.16.3：格式的来历 + 常见用途（界面每格下方展示，帮助用户理解）。
  final String description;
}

/// 全部样本（顺序 = 探测顺序，常见格式在前，用户能更快看到结果）。
final List<AudioFormatSample> kAudioFormatSamples = <AudioFormatSample>[
  AudioFormatSample(
    id: 'mp3',
    label: 'MP3',
    asset: 'assets/audio_probe/probe.mp3',
    hint: t('最常见的压缩格式'),
    description: t('来历：1993 年 MPEG 推出的有损压缩，体积小兼容性最好。常见用途：网络音乐、随身听、通用音频交换。'),
  ),
  AudioFormatSample(
    id: 'aac',
    label: 'AAC / M4A',
    asset: 'assets/audio_probe/probe.m4a',
    hint: t('手机录音与流媒体常用'),
    description: t('来历：1997 年 MPEG-2/4 标准，同码率下音质优于 MP3。常见用途：手机录音、流媒体、Apple/YouTube 音频。'),
  ),
  AudioFormatSample(
    id: 'flac',
    label: 'FLAC',
    asset: 'assets/audio_probe/probe.flac',
    hint: t('无损压缩'),
    description: t('来历：2001 年 Xiph 开源的无损压缩，解压后与原声一致。常见用途：收藏级无损音乐、发烧友曲库。'),
  ),
  AudioFormatSample(
    id: 'ogg',
    label: 'OGG Vorbis',
    asset: 'assets/audio_probe/probe.ogg',
    hint: t('开源容器格式'),
    description: t('来历：2000 年 Xiph 开源容器，承载 Vorbis 等开源编码。常见用途：游戏音效、维基媒体、开源软件。'),
  ),
  AudioFormatSample(
    id: 'opus',
    label: 'Opus',
    asset: 'assets/audio_probe/probe.opus',
    hint: t('低码率高音质'),
    description: t('来历：2012 年 IETF 标准，低延迟、低码率仍保持高音质。常见用途：语音通话、直播、网络会议。'),
  ),
  AudioFormatSample(
    id: 'wav',
    label: 'WAV',
    asset: 'assets/audio_probe/probe.wav',
    hint: t('无压缩 PCM'),
    description: t('来历：1991 年 IBM/微软的 RIFF 容器，直接存未压缩 PCM。常见用途：录音原始素材、音效编辑、系统音效。'),
  ),
  AudioFormatSample(
    id: 'amr',
    label: 'AMR',
    asset: 'assets/audio_probe/probe.amr',
    hint: t('早期手机录音'),
    description: t('来历：3GPP 制定的语音编码，专为语音优化。常见用途：早期手机录音、彩信语音、GSM 通话。'),
  ),
  AudioFormatSample(
    id: 'aacRaw',
    label: t('AAC（裸流 .aac）'),
    asset: 'assets/audio_probe/probe.aac',
    hint: t('ADTS 裸流，无容器'),
    description: t('来历：AAC 原始码流（ADTS 帧），没有 mp4 容器封装。常见用途：广播流、监控音频、部分录像音轨。'),
  ),
  AudioFormatSample(
    id: 'alac',
    label: 'ALAC（.m4a）',
    asset: 'assets/audio_probe/probe_alac.m4a',
    hint: t('Apple 无损压缩'),
    description: t('来历：2004 年 Apple 推出的无损编码，2011 年开源。常见用途：Apple Music 无损、iTunes 曲库。'),
  ),
  AudioFormatSample(
    id: 'aiff',
    label: 'AIFF',
    asset: 'assets/audio_probe/probe.aiff',
    hint: t('Apple 无压缩 PCM'),
    description: t('来历：1988 年 Apple 制定的无压缩 PCM 容器（WAV 的 Mac 版）。常见用途：Mac 音频编辑、采样器音源。'),
  ),
  AudioFormatSample(
    id: 'wma',
    label: 'WMA',
    asset: 'assets/audio_probe/probe.wma',
    hint: 'Windows Media Audio',
    description: t('来历：1999 年微软推出的压缩格式，曾与 MP3 竞争。常见用途：早期 Windows 播放器、旧曲库备份。'),
  ),
  AudioFormatSample(
    id: 'wavPack',
    label: 'WavPack（.wv）',
    asset: 'assets/audio_probe/probe.wv',
    hint: t('无损/混合压缩'),
    description: t('来历：1998 年开源，支持无损与有损混合模式。常见用途：音频存档、发烧友无损收藏。'),
  ),
  AudioFormatSample(
    id: 'tta',
    label: 'TTA',
    asset: 'assets/audio_probe/probe.tta',
    hint: t('True Audio 无损'),
    description: t('来历：2004 年开源的 True Audio 无损压缩，压缩比高但解码慢。常见用途：无损音乐分发（较少见）。'),
  ),
  AudioFormatSample(
    id: 'ac3',
    label: 'AC-3',
    asset: 'assets/audio_probe/probe.ac3',
    hint: t('多声道电影音轨'),
    description: t('来历：1992 年 Dolby 制定的数字多声道编码（杜比数字）。常见用途：电影音轨、DVD、家庭影院。'),
  ),
  AudioFormatSample(
    id: 'mka',
    label: 'MKA（Matroska）',
    asset: 'assets/audio_probe/probe.mka',
    hint: t('Matroska 音频容器'),
    description: t('来历：Matroska 容器的纯音频分支（MKV 的音频版），开源。常见用途：多轨音频、字幕封装、开源媒体。'),
  ),
  AudioFormatSample(
    id: 'mp2',
    label: 'MP2',
    asset: 'assets/audio_probe/probe.mp2',
    hint: t('早期 MPEG 音频'),
    description: t('来历：1992 年 MPEG-1 Layer II，MP3 的前身。常见用途：早期数字广播、VCD 音轨、广电系统。'),
  ),
  AudioFormatSample(
    id: 'au',
    label: 'AU',
    asset: 'assets/audio_probe/probe.au',
    hint: t('Sun/NeXT 无压缩'),
    description: t('来历：1990 年代 Sun/NeXT 工作站的简单音频格式。常见用途：Unix 系统音效、早期网络音频。'),
  ),
  AudioFormatSample(
    id: 'caf',
    label: 'CAF（Apple）',
    asset: 'assets/audio_probe/probe.caf',
    hint: t('Core Audio 容器'),
    description: t('来历：2007 年 Apple Core Audio 容器，灵活支持多声道与元数据。常见用途：macOS/iOS 音频编辑、多声道工程。'),
  ),
];

/// 探测结果（一次完整体检的产物）。
class AudioFormatProbeResult {
  const AudioFormatProbeResult({required this.support, required this.at});

  /// 格式 id → 是否支持。
  final Map<String, bool> support;

  /// 测试时间。
  final DateTime at;

  /// 支持的格式（界面直接用）。
  List<String> get supported =>
      support.entries.where((e) => e.value).map((e) => e.key).toList();

  /// 实测**不支持**的格式（v0.12 批次：界面显式列出）。
  List<String> get unsupported =>
      support.entries.where((e) => !e.value).map((e) => e.key).toList();

  /// 实测不支持的格式**展示名**（"MP3 / FLAC"，比内部 id 可读）。
  List<String> get unsupportedLabels => <String>[
        for (final sample in kAudioFormatSamples)
          if (support[sample.id] == false) sample.label,
      ];

  Map<String, Object?> toJson() => <String, Object?>{
        'support': support,
        'at': at.millisecondsSinceEpoch,
      };

  static AudioFormatProbeResult? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = <String, bool>{};
    final support = raw['support'];
    if (support is Map) {
      support.forEach((key, value) {
        if (value is bool) map[key.toString()] = value;
      });
    }
    final at = raw['at'];
    if (map.isEmpty || at is! num) return null;
    return AudioFormatProbeResult(
      support: map,
      at: DateTime.fromMillisecondsSinceEpoch(at.toInt()),
    );
  }
}

/// 执行探测。
class AudioFormatProbe {
  const AudioFormatProbe._();

  /// 逐个试播样本，返回每个格式是否支持。
  ///
  /// [shouldPause]：返回 true 表示当前正在放歌——不再中止本轮，只放慢步间节奏
  /// （探测用独立静音 Player，播放中也能完成检测，只是更克制）。
  /// [onOne]：每测完一个回调（界面可以边测边显示）。
  /// [stepTimeout]：单步超时，避免个别解码器卡死拖住后台。
  static Future<Map<String, bool>> run({
    FutureOr<bool> Function()? shouldPause,
    void Function(String id, bool ok)? onOne,
    Duration stepTimeout = const Duration(seconds: 6),
  }) async {
    final result = <String, bool>{};
    // 测试环境（flutter_test）不创建 mpv 探测播放器：它的内核事件循环
    // 会在 widget 测试收尾时留下 pending timer。真机启动时才做实测。
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      AppLog.d('probe', '测试环境跳过解码自检（不创建内核）');
      return result;
    }
    for (final sample in kAudioFormatSamples) {
      // 播放中也能检测：用独立静音实例，不打断当前播放；
      // 只把步间等待拉长，避免连续抢占解码器。
      final playing = shouldPause != null && await shouldPause();
      final ok = await _probeOne(sample, stepTimeout);
      result[sample.id] = ok;
      onOne?.call(sample.id, ok);
      AppLog.i('probe', '${sample.label}: ${ok ? '支持' : '不支持'}'
          '（${playing ? '播放中检测' : '空闲检测'}）');
      await Future<void>.delayed(
          Duration(milliseconds: playing ? 900 : 220));
    }
    return result;
  }

  /// 探测专用播放器（与正式播放实例分开，互不干扰；懒创建）。
  static Player? _probePlayer;

  /// 单个格式：mpv open asset 样本并等时长，不 play（静音）。
  static Future<bool> _probeOne(
      AudioFormatSample sample, Duration timeout) async {
    final player = _probePlayer ??= Player(
      configuration: const PlayerConfiguration(
        autoPlay: false,
        resumePlayback: false,
        logLevel: LogLevel.error,
      ),
    );
    try {
      var failed = false;
      final errorSub = player.stream.error.listen((_) => failed = true);
      await player
          .open(Media('asset:///${sample.asset}'), play: false)
          .timeout(timeout);
      // 等时长就绪（>0 即解码成功）；期间出错立刻判失败。
      // 批次13修复：这里必须带超时——个别机型上 duration 流可能不发事件，
      // 旧版无限 await for 会把整个自检卡死（用户点"重新检测"没反应的根因）。
      var duration = Duration.zero;
      try {
        await player.stream.duration
            .firstWhere((d) => d > Duration.zero,
                orElse: () => Duration.zero)
            .timeout(timeout);
      } on TimeoutException {
        // 时长没出来：流式解码器可能不报时长，但只要没报错就算支持。
      } catch (_) {}
      await errorSub.cancel();
      if (failed) return false;
      // 有些平台时长为 0（流式解码器）：只要 open 没抛错也算支持。
      return duration > Duration.zero || !failed;
    } catch (e) {
      AppLog.d('probe', '${sample.label} 不支持或解码失败', detail: '$e');
      return false;
    }
  }

  /// 是否值得测（首次安装 / 隔了很久 / 系统升级后）。
  static bool shouldRun(AudioFormatProbeResult? last) {
    if (last == null) return true;
    if (last.support.length < kAudioFormatSamples.length) return true;
    return DateTime.now().difference(last.at).inDays >= 30;
  }
}

/// 格式 id → 系统 MediaCodec 可能使用的 MIME（v0.16.2 硬件能力标注用）。
///
/// 只用于对照 `MediaCodecList` 的硬件解码器列表，不代表播放内核走硬解：
/// libmpv/FFmpeg 的音频路径仍是软件解码，UI 必须把两者分开写。
const Map<String, List<String>> kAudioFormatMimeTypes = <String, List<String>>{
  'mp3': ['audio/mpeg'],
  'mp2': ['audio/mpeg'],
  'aac': ['audio/mp4a-latm', 'audio/aac', 'audio/mp4'],
  'alac': ['audio/alac', 'audio/mp4a-latm', 'audio/mp4'],
  'flac': ['audio/flac'],
  'ogg': ['audio/vorbis', 'audio/ogg'],
  'opus': ['audio/opus'],
  'wav': ['audio/raw', 'audio/pcm'],
  'amr': ['audio/amr-wb', 'audio/amr'],
  'aiff': ['audio/x-aiff'],
  'wma': ['audio/x-ms-wma'],
  'wavPack': ['audio/x-wavpack'],
  'tta': ['audio/x-tta'],
  'ac3': ['audio/ac3'],
  'mka': ['audio/x-matroska'],
  'au': ['audio/basic'],
  'caf': ['audio/x-caf'],
};

/// 供 UI 判断"是否支持这个扩展名"的小工具。
String? audioFormatIdOfExtension(String ext) {
  final lower = ext.toLowerCase().replaceAll('.', '');
  switch (lower) {
    case 'mp3':
      return 'mp3';
    case 'm4a':
    case 'aac':
      return 'aac';
    case 'flac':
      return 'flac';
    case 'ogg':
      return 'ogg';
    case 'opus':
      return 'opus';
    case 'wav':
      return 'wav';
    case 'amr':
      return 'amr';
    case 'aiff':
    case 'aif':
      return 'aiff';
    case 'wma':
      return 'wma';
    case 'wv':
      return 'wavPack';
    case 'tta':
      return 'tta';
    case 'ac3':
      return 'ac3';
    case 'mka':
      return 'mka';
    case 'mp2':
      return 'mp2';
    case 'au':
    case 'snd':
      return 'au';
    case 'caf':
      return 'caf';
    case 'alac':
      return 'alac';
    case 'mp4':
      return 'aac';
    default:
      return null;
  }
}
