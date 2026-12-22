// 数据层/格式分流：格式分流器（FormatRouter）。
//
// 职责（规格文档第十节第 4 条）：
//   播放前按"当前平台 + 该平台静态表"判断能否解码；
//   不支持则返回明确提示，绝不因未知格式崩溃；
//   需要软解码的格式走到"软解码注册表"这个**唯一插入点**，
//   后期接入 FFmpeg 等模块只改这里，播放链路与页面都不用动。
//
// 本阶段范围：只做判断与提示文案，不实现任何解码；软解码注册表为空。

import '平台音频格式表.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 单个文件的格式判定结果（FormatSupport）。
///
/// 调参影响：
/// - [native]：交给播放内核直接播放；
/// - [needsSoftDecoder]：当前先提示"暂不支持"，后期软解码器注册后可播；
/// - [unsupported]：连软解码器也不认识，直接提示"格式不受支持"。
enum FormatSupport {
  /// 当前平台原生可解。
  native,

  /// 需软解码；当前阶段一律按"暂不支持"提示（软解码模块未引入）。
  needsSoftDecoder,

  /// 完全不支持（未知扩展名或平台/软解码都不覆盖）。
  unsupported,
}

/// 格式判定结果 + 可读说明（FormatDecision）。
///
/// 为什么要打包说明：
///   页面（曲库/播放条）只拿这一份结果就能决定"播 / 提示什么"，
///   不需要自己拼字符串，也不会出现各页面提示不一致。
class FormatDecision {
  const FormatDecision({
    required this.format,
    required this.support,
    required this.message,
  });

  /// 识别出的格式（未知时为 null）。
  final AudioFormat? format;

  /// 判定结论。
  final FormatSupport support;

  /// 面向用户的中文说明（可直接展示；native 时为空串）。
  final String message;

  /// 是否可直接播放。
  bool get playable => support == FormatSupport.native;
}

/// 格式分流器（FormatRouter）。
///
/// 使用方式：
/// ```dart
/// const router = FormatRouter();
/// final decision = router.decideByPath('/music/a.flac');
/// if (!decision.playable) showSnackBar(decision.message);
/// ```
class FormatRouter {
  /// 构造参数 [platformKey] 仅用于测试时注入平台名；
  /// 生产代码不传，默认取当前运行平台（[PlatformAudioFormatTable.currentPlatformKey]）。
  /// 调参影响：注入不同平台名即可在单测中验证各平台判断分支，无需真机。
  const FormatRouter({this.platformKey});

  /// 指定平台标识；null 表示当前运行平台。
  final String? platformKey;

  /// 生效的平台标识。
  String get effectivePlatform =>
      platformKey ?? PlatformAudioFormatTable.currentPlatformKey;

  /// 从文件路径的扩展名识别格式；无法识别返回 null（不猜、不硬编码白名单）。
  ///
  /// 说明：只取最后一个点之后的部分并转小写；
  /// 隐藏文件（如 ".flac" 无主名）按未知处理，避免把配置/隐藏文件误当音频。
  AudioFormat? detectFormatByPath(String filePath) {
    final lastDot = filePath.lastIndexOf('.');
    if (lastDot <= 0 || lastDot == filePath.length - 1) return null;
    final ext = filePath.substring(lastDot + 1).toLowerCase();
    for (final format in AudioFormat.values) {
      if (format.extensions.contains(ext)) return format;
    }
    return null;
  }

  /// 判断某格式在当前平台能否播放（核心分流逻辑）。
  ///
  /// 判断顺序（顺序即语义，勿随意调换）：
  /// 1. 属于"任何平台都需软解码"的格式 → needsSoftDecoder；
  /// 2. 在当前平台原生表内 → native；
  /// 3. 其余 → unsupported（Android 的 WMA 属此类：非全平台软解码格式，
  ///    但 Android 原生不支持，故落到 unsupported 并提示）。
  FormatSupport decide(AudioFormat format) {
    if (format.requiresSoftDecoderAlways) {
      return SoftDecoderRegistry.instance.canDecode(format)
          ? FormatSupport.native
          : FormatSupport.needsSoftDecoder;
    }
    if (PlatformAudioFormatTable.nativeFormatsFor(effectivePlatform)
        .contains(format)) {
      return FormatSupport.native;
    }
    return FormatSupport.unsupported;
  }

  /// 判断 + 生成用户可读说明（页面直接展示，不需要自己拼文案）。
  ///
  /// [filePath] 待播放文件路径或文件名；扩展名缺失/未知时返回 unsupported 说明。
  FormatDecision decideByPath(String filePath) {
    final format = detectFormatByPath(filePath);

    // 未知扩展名：明确告知"无法识别"，而不是尝试播放后崩溃。
    if (format == null) {
      return FormatDecision(
        format: null,
        support: FormatSupport.unsupported,
        message: t('无法识别该文件的音频格式，请确认文件扩展名是否正确。'),
      );
    }

    final support = decide(format);
    final platformName =
        PlatformAudioFormatTable.displayNameFor(effectivePlatform);

    switch (support) {
      case FormatSupport.native:
        return FormatDecision(
          format: format,
          support: support,
          message: '',
        );
      case FormatSupport.needsSoftDecoder:
        return FormatDecision(
          format: format,
          support: support,
          message: t('{0} 需要软解码支持，当前版本暂不能播放（后期将以独立模块提供）。').replaceAll('{0}', '${format.displayName}'),
        );
      case FormatSupport.unsupported:
        return FormatDecision(
          format: format,
          support: support,
          message: t('当前平台（{0}）不支持 {1} 格式，已跳过该文件。').replaceAll('{0}', '${platformName}').replaceAll('{1}', '${format.displayName}'),
        );
    }
  }

  /// 便捷判断：某路径是否可直接播放（曲库列表置灰、播放前拦截都可用）。
  bool canPlayPath(String filePath) => decideByPath(filePath).playable;
}

/// 软解码注册表（SoftDecoderRegistry）：软解码器的**唯一插入点**。
///
/// 为什么单独抽出来：
///   规格要求"软解码器以后只插这里"。播放链路只问注册表"这个格式有人能解吗"，
///   不关心具体是 FFmpeg 还是别的引擎；引入软解码模块时只需在此注册，
///   格式分流器、播放器状态层、页面均无需改动。
///
/// 本阶段为空表：所有 requiresSoftDecoderAlways 的格式都会返回 false，
/// 于是分流结果统一为 needsSoftDecoder（提示"暂不支持"），不会误导用户。
class SoftDecoderRegistry {
  SoftDecoderRegistry._();

  /// 全局唯一实例（无状态；后期注册在初始化阶段完成）。
  static final SoftDecoderRegistry instance = SoftDecoderRegistry._();

  /// 已注册的软解码能力（格式 → 是否可解）。本阶段为空。
  final Map<AudioFormat, bool> _decoders = <AudioFormat, bool>{};

  /// 注册某格式的软解码能力（后期由软解码模块调用）。
  ///
  /// 参数 [format] 目标格式；注册后 FormatRouter 会把它判为可播。
  /// 注意：注册前必须确认该模块 LICENSE 允许商用闭源（禁 GPL/AGPL）。
  void register(AudioFormat format) {
    _decoders[format] = true;
  }

  /// 某格式当前是否有软解码器可用。
  bool canDecode(AudioFormat format) => _decoders[format] ?? false;
}
