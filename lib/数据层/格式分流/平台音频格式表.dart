// 数据层/格式分流：各平台原生音频格式静态表。
//
// 设计原则（规格文档第十节）：
//   1. 一套界面与逻辑代码多端部署，解码能力按平台底层分别落地；
//   2. **不写死"全平台总清单"**：同一格式在不同平台支持与否不同，
//      能力判断一律走"当前平台 + 该平台静态表"；
//   3. 扫描时只记录扩展名/格式，不把白名单当过滤条件（避免漏扫未知格式），
//      播放前再判断是否可解，不支持就友好提示而不崩溃。
//
// 本阶段范围：只建静态表与映射，不引入任何解码器；
// 表中数据来自各平台官方文档的容器/编解码能力（见文件内注释来源说明）。

import 'dart:io' show Platform;

/// 音频格式（AudioFormat）：按"编码 + 容器"归类的可识别格式。
///
/// 为什么用枚举而不是字符串白名单：
/// - 枚举让"平台能力表"可被编译期检查（拼错名字直接编译失败）；
/// - 扩展名到格式的映射集中在 [AudioFormat.extensions]，扫描端只认这一份；
/// - 新增格式只需扩枚举 + 补映射，分流器与 UI 不用改判断逻辑。
///
/// 注意：本枚举描述的是"格式种类"，不代表任何平台一定能解码。
enum AudioFormat {
  /// MP3（MPEG-1/2 Layer III）：全平台原生支持，最低风险格式。
  mp3,

  /// AAC（裸流 .aac）：Android / Apple / Windows 原生支持。
  aac,

  /// M4A（MPEG-4 Audio 容器，常用于 AAC/ALAC）：Android / Apple / Windows。
  m4a,

  /// MP4（音视频容器，只取音轨）：Android 原生；桌面按平台能力。
  mp4,

  /// OGG Vorbis：Android / Linux 原生；Apple 平台不原生。
  oggVorbis,

  /// OPUS：Android / Linux 原生；Apple/Windows 需容器封装支持。
  opus,

  /// FLAC（无损）：Android / Apple(≥iOS 11) / Windows(≥10) / Linux。
  flac,

  /// WAV（PCM 未压缩）：全平台原生。
  wav,

  /// ALAC（Apple Lossless，通常在 m4a 容器内）：Apple / Android。
  alac,

  /// AIFF（Apple 未压缩）：Android / Apple。
  aiff,

  /// WMA（Windows Media Audio）：Windows 原生；Android 多数设备不原生。
  wma,

  /// APE（Monkey's Audio）：全平台均需软解码（后期模块）。
  ape,

  /// WavPack（.wv）：全平台均需软解码（后期模块）。
  wavPack,

  /// Musepack（.mpc）：全平台均需软解码（后期模块）。
  musepack,

  /// TTA（True Audio）：全平台均需软解码（后期模块）。
  tta,

  /// DSD（.dsf / .dff）：全平台均需专用软解码（后期模块）。
  dsd,
}

/// [AudioFormat] 的扩展名、显示名与"是否必须软解码"的映射工具。
extension AudioFormatInfo on AudioFormat {
  /// 该格式常见的文件扩展名（小写，不含点）。
  /// 扫描端用此映射把文件扩展名归一为格式；不在表内的扩展名视为"未知格式"。
  List<String> get extensions {
    switch (this) {
      case AudioFormat.mp3:
        return const ['mp3'];
      case AudioFormat.aac:
        return const ['aac'];
      case AudioFormat.m4a:
        return const ['m4a', 'm4b'];
      case AudioFormat.mp4:
        return const ['mp4'];
      case AudioFormat.oggVorbis:
        return const ['ogg', 'oga'];
      case AudioFormat.opus:
        return const ['opus'];
      case AudioFormat.flac:
        return const ['flac'];
      case AudioFormat.wav:
        return const ['wav', 'wave'];
      case AudioFormat.alac:
        return const ['alac'];
      case AudioFormat.aiff:
        return const ['aif', 'aiff'];
      case AudioFormat.wma:
        return const ['wma'];
      case AudioFormat.ape:
        return const ['ape'];
      case AudioFormat.wavPack:
        return const ['wv'];
      case AudioFormat.musepack:
        return const ['mpc'];
      case AudioFormat.tta:
        return const ['tta'];
      case AudioFormat.dsd:
        return const ['dsf', 'dff'];
    }
  }

  /// 展示名称（设置页"本机支持格式"与错误提示中使用）。
  String get displayName {
    switch (this) {
      case AudioFormat.mp3:
        return 'MP3';
      case AudioFormat.aac:
        return 'AAC';
      case AudioFormat.m4a:
        return 'M4A';
      case AudioFormat.mp4:
        return 'MP4';
      case AudioFormat.oggVorbis:
        return 'OGG (Vorbis)';
      case AudioFormat.opus:
        return 'OPUS';
      case AudioFormat.flac:
        return 'FLAC';
      case AudioFormat.wav:
        return 'WAV';
      case AudioFormat.alac:
        return 'ALAC';
      case AudioFormat.aiff:
        return 'AIFF';
      case AudioFormat.wma:
        return 'WMA';
      case AudioFormat.ape:
        return 'APE';
      case AudioFormat.wavPack:
        return 'WavPack (WV)';
      case AudioFormat.musepack:
        return 'Musepack (MPC)';
      case AudioFormat.tta:
        return 'TTA';
      case AudioFormat.dsd:
        return 'DSD (DSF/DFF)';
    }
  }

  /// 是否属于"任何平台都需软解码"的格式（后期独立模块，单独评估 LGPL 与体积）。
  ///
  /// 调参影响：为 true 时，格式分流器一律判定为"需软解码"，
  /// 即使某个平台碰巧能解也不依赖它（避免行为随系统版本漂移）。
  bool get requiresSoftDecoderAlways {
    switch (this) {
      case AudioFormat.ape:
      case AudioFormat.wavPack:
      case AudioFormat.musepack:
      case AudioFormat.tta:
      case AudioFormat.dsd:
        return true;
      default:
        return false;
    }
  }
}

/// 平台标识常量（与 dart:io Platform.operatingSystem 的取值一致）。
class PlatformKeys {
  static const android = 'android';
  static const ios = 'ios';
  static const macOS = 'macos';
  static const windows = 'windows';
  static const linux = 'linux';
}

/// 各平台原生解码能力静态表（PlatformAudioFormatTable）。
///
/// 数据口径：按平台官方媒体框架的**默认**支持能力整理（不含厂商定制与后期软解码）：
/// - Android：ExoPlayer / MediaCodec —— MP3、AAC、M4A/MP4、OGG(Vorbis)、OPUS、
///   FLAC、WAV、ALAC、AIFF（WMA/APE/WV/MPC/TTA/DSD 不原生）；
/// - iOS / macOS：AVFoundation —— MP3、AAC、M4A、ALAC、FLAC(≥iOS 11)、WAV
///   （AIFF 亦属 Apple 原生容器，表中按 AVFoundation 能力纳入）；
/// - Windows：Media Foundation —— MP3、WAV、WMA、AAC、M4A、FLAC；
///   注意 WASAPI / waveOut 只是**输出通道**，不是解码器，不能算作格式能力；
/// - Linux：系统/GStreamer（随发行版差异）—— 表中按常见发行版给出
///   MP3、FLAC、OGG、OPUS、WAV；缺失的编解码插件由发行版自行安装。
///
/// 调参影响：本表是"格式分流"的唯一事实来源；修改这里会直接改变
/// 播放前的可播判断与设置页"本机支持格式"的展示内容。
class PlatformAudioFormatTable {
  const PlatformAudioFormatTable._();

  /// 按平台取原生支持的格式集合；未知平台返回空集合（宁可提示不支持，也不误判可播）。
  static Set<AudioFormat> nativeFormatsFor(String platformKey) {
    switch (platformKey) {
      case PlatformKeys.android:
        return const {
          AudioFormat.mp3,
          AudioFormat.aac,
          AudioFormat.m4a,
          AudioFormat.mp4,
          AudioFormat.oggVorbis,
          AudioFormat.opus,
          AudioFormat.flac,
          AudioFormat.wav,
          AudioFormat.alac,
          AudioFormat.aiff,
        };
      case PlatformKeys.ios:
      case PlatformKeys.macOS:
        return const {
          AudioFormat.mp3,
          AudioFormat.aac,
          AudioFormat.m4a,
          AudioFormat.alac,
          AudioFormat.flac,
          AudioFormat.wav,
          AudioFormat.aiff,
        };
      case PlatformKeys.windows:
        return const {
          AudioFormat.mp3,
          AudioFormat.wav,
          AudioFormat.wma,
          AudioFormat.aac,
          AudioFormat.m4a,
          AudioFormat.flac,
        };
      case PlatformKeys.linux:
        return const {
          AudioFormat.mp3,
          AudioFormat.flac,
          AudioFormat.oggVorbis,
          AudioFormat.opus,
          AudioFormat.wav,
        };
      default:
        return const <AudioFormat>{};
    }
  }

  /// 当前运行平台的原生支持格式（只读展示与播放前判断都用它）。
  static Set<AudioFormat> get currentPlatformFormats =>
      nativeFormatsFor(Platform.operatingSystem);

  /// 当前平台标识（部分平台名与常量不一致时统一映射，如 macOS 在 io 里即为 'macos'）。
  static String get currentPlatformKey => Platform.operatingSystem;

  /// 平台的可读名称（设置页展示用）。
  static String displayNameFor(String platformKey) {
    switch (platformKey) {
      case PlatformKeys.android:
        return 'Android';
      case PlatformKeys.ios:
        return 'iOS';
      case PlatformKeys.macOS:
        return 'macOS';
      case PlatformKeys.windows:
        return 'Windows';
      case PlatformKeys.linux:
        return 'Linux';
      default:
        return platformKey;
    }
  }

  /// 后期软解码模块（FFmpeg 等）预计可补充的格式集合。
  /// 仅用于设置页提示"当前不支持、后期可扩展"，不等于已实现。
  static Set<AudioFormat> get softDecoderCandidates => AudioFormat.values
      .where((format) => format.requiresSoftDecoderAlways)
      .toSet();
}
