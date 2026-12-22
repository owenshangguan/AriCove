// 取数仓库层：mpv 音效引擎（MpvFxEngine）。
//
// v0.13.0 起播放内核是 libmpv（FFmpeg lavfi 滤镜链），此前 just_audio 时代
// "只能挂 AndroidEqualizer" 的限制不复存在——本文件把 EQ 与全部音效节点
// 翻译成 mpv_audio_kit 的 AudioEffect 列表，经 AudioEngine.applyAudioEffects
// 整链下发（参数含义与落盘结构不变，只换执行端）。
//
// 信号流向：音源 → [EQ×12] → [低音/高音] → [高通/低通] → [压缩] → [限幅]
//          → [crossfeed / 立体声扩展（互斥提示）] → [混响 / 卷积 IR] → [淡入淡出] → 输出
// 输出增益与响度增强（0–15 dB）落在 mpv 的 volume-gain（解码后真增益，不占滤镜）。
//
// 如实边界（不吹）：
//   · 卷积混响（afir）走 RawAudioEffect；IR 文件内置 3 个自研合成脉冲（自研，免版税），
//     支持用户自导入 WAV。afir 需要设备上的 FFmpeg 支持单输入 irfile 模式，
//     若机型不支持，关闭该节点即可（其余节点不受影响）。
//   · 与 just_audio 时代不同，这里不再是"EQ 偏移近似"——每个节点都是真滤镜。

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;
import 'package:mpv_audio_kit/mpv_audio_kit.dart';

import '../../../核心层/工具/应用日志.dart';
import '../../数据模型/均衡器模型.dart';
import '../音效链/音效节点接口.dart';
import '../音效链/音效链.dart';
import '../播放内核.dart';
import '../../../核心层/多语言/多语言服务.dart';

/// 卷积混响内置 IR（自研合成，royalty-free；与 assets/ir/ 一一对应）。
class ConvReverbIr {
  const ConvReverbIr(this.label, this.asset);
  final String label;
  final String asset;
}

class MpvFxEngine {
  MpvFxEngine._();

  static final MpvFxEngine instance = MpvFxEngine._();

  /// 最近一次“整链下发”完成的时间。
  ///
  /// 播放器用它识别一种内核误报：重挂 mpv 滤镜链（af）时会顺带发一次
  /// completed 事件，表现为“点一下音效节点开关就自动切歌”。
  static DateTime lastApplyAt = DateTime(0);

  /// 内置 IR 清单（irIndex 0..n-1；≥1000 表示用户自导入，见 userIrs）。
  static final List<ConvReverbIr> builtInIrs = <ConvReverbIr>[
    ConvReverbIr(t('小房间 0.3s'), 'assets/ir/room_0.3s.wav'),
    ConvReverbIr(t('音乐厅 1.2s'), 'assets/ir/hall_1.2s.wav'),
    ConvReverbIr(t('金属板 0.8s'), 'assets/ir/plate_0.8s.wav'),
  ];

  /// 用户自导入的 IR 绝对路径（由设置层持久化并回填）。
  List<String> userIrs = const <String>[];

  /// 最近一次失败原因（UI 展示用；成功时为 null）。
  String? lastError;

  // ── 滤镜链自愈（20261215）──
  //
  // 用户真机反馈：整条滤镜链里只要有一个节点建不起来，mpv 就把整条 af
  // 判成 fatal（"Audio filter initialized failed" → "No video or audio
  // streams selected"），结果是**一律无声**。这里的策略是三层：
  //   1) 参数在源头夹到 FFmpeg 的合法区间（见 _effectFor 各分支的 clamp）；
  //   2) 单个节点构造/下发失败 → 只跳过这个节点并记日志，链照常下发；
  //   3) 内核仍报"建链失败" → 跳过报错的那个滤镜重发，仍不行就整链降级
  //      成"不启用任何音效"，先保证有声音。

  /// 本会话内被内核拒绝过的滤镜名（FFmpeg 滤镜名，如 stereowiden）。
  final Set<String> _skippedFilters = <String>{};

  /// 整链降级：不再下发任何 EQ/音效（只留 volume-gain）。
  bool _bypassAll = false;

  /// 最近一次内核建链失败原文（诊断用）。
  String? lastChainFailure;

  /// 状态层注入：降级后重新下发一次整链（由 音效状态._pushEngine 实现）。
  Future<void> Function()? onReapply;

  /// 已被跳过的滤镜名（只读）。
  Set<String> get skippedFilters => Set.unmodifiable(_skippedFilters);

  /// 是否已整链降级。
  bool get bypassed => _bypassAll;

  /// 节点类型 → mpv/FFmpeg 滤镜名（日志与跳过判定用）。
  static String _filterNameOf(EffectNodeType type) {
    switch (type) {
      case EffectNodeType.multiBandEqualizer:
        return 'anequalizer';
      case EffectNodeType.bassBoost:
        return 'bass';
      case EffectNodeType.trebleBoost:
        return 'treble';
      case EffectNodeType.stereo3D:
        return 'extrastereo';
      case EffectNodeType.reverb:
      case EffectNodeType.echo:
        return 'aecho';
      case EffectNodeType.loudnessCompressor:
        return 'acompressor';
      case EffectNodeType.limiter:
        return 'alimiter';
      case EffectNodeType.convReverb:
        return 'afir';
      case EffectNodeType.crossfeed:
        return 'crossfeed';
      case EffectNodeType.stereoWiden:
        return 'stereowiden';
      case EffectNodeType.highPass:
        return 'highpass';
      case EffectNodeType.lowPass:
        return 'lowpass';
      case EffectNodeType.fadeInOut:
        return 'afade';
      case EffectNodeType.outputGain:
      case EffectNodeType.loudnessEnhancer:
      case EffectNodeType.replayGain:
        return ''; // 不在滤镜链里（走 mpv 全局属性）
    }
  }

  /// 内核报"滤镜链建不起来"时的降级入口。
  ///
  /// 能认出报错的滤镜名且是第一次 → 只跳过该滤镜，其余节点保留；
  /// 认不出/同一滤镜反复失败 → 整链降级（不启用音效，先保证出声）。
  /// 返回被跳过的滤镜名；整链降级时返回 null。
  Future<String?> degradeFromKernelFailure(String message) async {
    lastChainFailure = message;
    String? name;
    final m = RegExp(r"Creating filter '([^']+)' failed").firstMatch(message);
    if (m != null) name = m.group(1);
    if (name == null) {
      for (final candidate in const [
        'stereowiden', 'crossfeed', 'extrastereo', 'aecho', 'anequalizer',
        'highpass', 'lowpass', 'acompressor', 'alimiter', 'afir', 'bass',
        'treble', 'afade',
      ]) {
        if (message.contains(candidate)) {
          name = candidate;
          break;
        }
      }
    }
    String? skipped;
    if (name != null && !_skippedFilters.contains(name)) {
      _skippedFilters.add(name);
      skipped = name;
      AppLog.w('fx', '内核建链失败，跳过滤镜 $name 后重发（其余节点保留）',
          detail: message);
    } else {
      _bypassAll = true;
      AppLog.w('fx', '音效链整链降级：不再下发任何音效，保证能出声', detail: message);
    }
    try {
      await onReapply?.call();
    } catch (e) {
      AppLog.w('fx', '降级后重发滤镜链失败', detail: '$e');
    }
    return skipped;
  }

  /// 当前平台支持（mpv 全平台同链路，恒 true）。
  static bool get platformSupported => true;

  /// mpv 的 EQ 是参数级 12 段直挂：设备段数即 12（不再依赖系统 4–5 段）。
  int get deviceBandCount => EqBands.count;

  /// 引擎当前是否已附着（mpv 滤镜链随时可下发，恒 true）。
  bool get attached => true;

  /// 确保就绪（幂等；mpv 无需等待音频管线激活，恒成功）。
  Future<String?> ensureReady() async {
    if (AudioEngine.isTestEnv) return null;
    AudioEngine.instance.player; // 触发播放器创建
    return null;
  }

  /// 队列装载后的重试钩子（mpv 全局属性，无需重挂；保留空实现以兼容旧调用点）。
  Future<void> onSourceLoaded() async {}

  // ── 整链下发 ──

  /// 把 EQ + 音效链一次性翻译成 mpv 滤镜链并下发。
  ///
  /// 参数 [mergedGains]：EQ 曲线（状态层已合并各节点贡献后的 12 段增益）；
  /// [preampDb]：EQ 预增益；[eqActive]：EQ 是否生效；
  /// [chain]：音效链配置；[boostDb]：响度增强 dB（≥0.05 才生效）；
  /// [fadeOutSec]：淡出时长（淡出需按曲目时长动态计算 startTime）。
  Future<void> applyAll({
    required List<double> mergedGains,
    required double preampDb,
    required bool eqActive,
    required EffectChainSettings chain,
    required double boostDb,
    double fadeInSec = 0,
    double fadeOutSec = 0,
    Duration trackDuration = Duration.zero,
    List<AudioEffect> autoEqEffects = const <AudioEffect>[],
    double autoEqPreampDb = 0,
  }) async {
    // 先打时间戳再动引擎：内核可能在 applyAudioEffects 里就抛出事件，
    // 等到方法末尾再记时间，播放器那头的时间窗就永远对不上。
    lastApplyAt = DateTime.now();
    final effects = <AudioEffect>[];
    if (AudioEngine.isTestEnv) {
      // 测试环境不碰内核（无 mpv 实例）；状态层照常更新，这里直接返回。
      return;
    }
    try {
      if (_bypassAll) {
        // 整链降级：不下发任何过滤器，只保留输出增益（不占滤镜）。
        AppLog.w('fx', '音效已整体降级（本次不下发滤镜）');
      }
      // 0) AutoEq 耳机校正（挂在链最前面：先校正频响，再进用户 EQ/音效）。
      if (!_bypassAll) effects.addAll(autoEqEffects);
      // 1) EQ：12 段 EqualizerEffect 直挂（每段 = 一个真参数均衡器节点）。
      if (eqActive && !_bypassAll) {
        for (var i = 0; i < EqBands.all.length; i++) {
          final band = EqBands.all[i];
          final gain = i < mergedGains.length
              ? mergedGains[i].clamp(band.minGainDb, band.maxGainDb)
              : 0.0;
          if (gain.abs() < 0.01) continue; // 平坦段不进链（省 CPU）
          effects.add(EqualizerEffect(
            frequency: band.centerHz.toDouble(),
            width: band.q,
            gain: gain + preampDb,
          ));
        }
        // 全平坦但开了预增益：单独挂一个 1kHz 段来承载预增益。
        if (effects.isEmpty && preampDb.abs() >= 0.01) {
          effects.add(EqualizerEffect(
            frequency: 1000,
            width: 1.0,
            gain: preampDb,
          ));
        }
      }

      // 2) 逐节点翻译（只收 enabled 的；顺序即链序）。
      if (!chain.bypassed && !_bypassAll) {
        for (final node in chain.nodes) {
          if (!node.enabled) continue;
          final name = _filterNameOf(node.type);
          // 内核拒绝过的滤镜直接跳过（本次会话内），不再拖垮整条链。
          if (name.isNotEmpty && _skippedFilters.contains(name)) continue;
          try {
            final fx = await _effectFor(node);
            if (fx != null) effects.add(fx);
          } catch (e) {
            // 单节点参数非法/构造失败：只跳过这一个节点，链照常下发。
            if (name.isNotEmpty) _skippedFilters.add(name);
            AppLog.w('fx', '音效节点 ${node.type.name} 构造失败，已跳过（不影响出声）',
                detail: '$e');
          }
        }
      }

      // 3) 淡入淡出（afade；淡出按当前曲目时长定 startTime）。
      if (fadeInSec > 0.05 && !_bypassAll) {
        effects.add(AfadeEffect(
          type: AfadeType.in_,
          duration: Duration(milliseconds: (fadeInSec * 1000).round()),
        ));
      }
      if (fadeOutSec > 0.05 && trackDuration > Duration.zero && !_bypassAll) {
        final startMs = ((trackDuration.inMilliseconds - fadeOutSec * 1000)
                .clamp(0, trackDuration.inMilliseconds))
            .round();
        effects.add(AfadeEffect(
          type: AfadeType.out,
          startTime: Duration(milliseconds: startMs),
          duration: Duration(milliseconds: (fadeOutSec * 1000).round()),
        ));
      }

      await AudioEngine.instance.applyAudioEffects(effects);
      lastError = null;
    } catch (e) {
      lastError = t('滤镜链下发失败：{0}').replaceAll('{0}', '${e}');
      AppLog.w('fx', lastError!);
    }

    // 4) 输出增益（chain 的 outputGain 节点）+ 响度增强 + AutoEq 预增益，
    //    落在 mpv volume-gain。
    var gainDb = boostDb > 0.05 ? boostDb : 0.0;
    gainDb += autoEqPreampDb;
    if (!chain.bypassed) {
      for (final node in chain.nodes) {
        if (node.type == EffectNodeType.outputGain && node.enabled) {
          gainDb += (node.parameters['gainDb'] ?? 0).clamp(-24.0, 12.0);
        }
      }
    }
    await AudioEngine.instance.setVolumeGainDb(gainDb);
    lastApplyAt = DateTime.now();
  }

  /// 单节点 → mpv 滤镜（不支持/配置无效返回 null，节点被跳过不崩）。
  Future<AudioEffect?> _effectFor(EffectNodeConfig node) async {
    switch (node.type) {
      case EffectNodeType.multiBandEqualizer:
        // EQ 单独走上面第 1 步（由 EqSettings 统一调度），链里的 EQ 配置位不重复挂。
        return null;
      case EffectNodeType.bassBoost:
        final strength = (node.parameters['strength'] ?? 0).clamp(0.0, 100.0);
        if (strength <= 0.01) return null;
        // 百分比 → dB：0–100% 映射 0–9 dB（100Hz 低架滤波）。
        return BassEffect(frequency: 100, gain: strength / 100 * 9, width: 0.8);
      case EffectNodeType.trebleBoost:
        final strength = (node.parameters['strength'] ?? 0).clamp(0.0, 100.0);
        if (strength <= 0.01) return null;
        return TrebleEffect(
            frequency: 6000, gain: strength / 100 * 9, width: 0.8);
      case EffectNodeType.outputGain:
        // 输出增益落在 volume-gain（见 applyAll 第 4 步），不进滤镜链。
        return null;
      case EffectNodeType.loudnessEnhancer:
        // 响度增强同样落在 volume-gain（applyAll 第 4 步）。
        return null;
      case EffectNodeType.loudnessCompressor:
        return AcompressorEffect(
          threshold: (node.parameters['threshold'] ?? -20).clamp(-40.0, 0.0),
          ratio: (node.parameters['ratio'] ?? 4).clamp(1.0, 20.0),
          attack: (node.parameters['attackMs'] ?? 10).clamp(1.0, 200.0),
          release: (node.parameters['releaseMs'] ?? 150).clamp(20.0, 1000.0),
        );
      case EffectNodeType.limiter:
        // alimiter 的 limit 以 0..1 线性刻度表示：-0.3dB ≈ 0.966。
        final ceilingDb = (node.parameters['ceilingDb'] ?? -0.3).clamp(-6.0, 0.0);
        return AlimiterEffect(limit: _dbToLinear(ceilingDb));
      case EffectNodeType.crossfeed:
        final strength = (node.parameters['strength'] ?? 30).clamp(0.0, 100.0);
        return CrossfeedEffect(
          strength: strength / 100 * 0.9, // 0–0.9
          range: 0.06,
          slope: 0.5,
        );
      case EffectNodeType.stereo3D:
        final width = (node.parameters['width'] ?? 0).clamp(0.0, 100.0);
        if (width <= 0.01) return null;
        // extrastereo 的 margin：0=无效果，2.5=默认扩展；100%→3。
        return ExtrastereoEffect(m: width / 100 * 3.0);
      case EffectNodeType.stereoWiden:
        final strength = (node.parameters['strength'] ?? 40).clamp(0.0, 100.0);
        if (strength <= 0.01) return null;
        // stereowiden：延时 20ms + 反馈 0.3 基准，强度控制 crossfeed 混入量。
        //
        // 20261215 修（用户真机"本地歌全部无声"的根因）：
        // delay 的单位是**毫秒**（FFmpeg 取值 1–100，默认 20），这里以前
        // 写成 0.020（当成秒用了）→ lavfi 报
        //   Value 0.020000 for parameter 'delay' out of range [1 - 100]
        // → Creating filter 'stereowiden' failed → Audio filter initialized
        //   failed → cplayer fatal: No video or audio streams selected，
        // 整条滤镜链一起 fatal，于是每首歌都没声且没有任何提示。
        return StereowidenEffect(
          delay: 20, // 毫秒！不是秒（1–100）
          feedback: 0.30,
          crossfeed: strength / 100 * 0.8,
          drymix: 0.8,
        );
      case EffectNodeType.reverb:
        // 无真卷积时的多抽头回声近似（房间感）；真卷积见 convReverb。
        final roomSize = (node.parameters['roomSize'] ?? 30).clamp(0.0, 100.0);
        final wet = (node.parameters['wet'] ?? 25).clamp(0.0, 100.0) / 100;
        if (wet <= 0.01) return null;
        final damping = (node.parameters['damping'] ?? 50).clamp(0.0, 100.0);
        // 房间越大：抽头越远、衰减越长（映射到 60–260ms 与 0.15–0.55）。
        final base = 60.0 + roomSize / 100 * 200.0;
        final decay = 0.15 + (1 - damping / 100) * 0.4;
        // aecho 的 decays 必须 >0（写成 0.00 会被 mpv 侧校验拒绝，整链又建不起来）。
        final d1 = (decay * wet).clamp(0.01, 0.9);
        final d2 = (decay * wet * 0.7).clamp(0.01, 0.9);
        return AechoEffect(
          inGain: 0.8,
          outGain: 0.9,
          delays: '${base.round()}|${(base * 1.7).round()}',
          decays: '${d1.toStringAsFixed(2)}|${d2.toStringAsFixed(2)}',
        );
      case EffectNodeType.echo:
        final delayMs = (node.parameters['delayMs'] ?? 200).clamp(20.0, 1000.0);
        final feedback = (node.parameters['feedback'] ?? 30).clamp(0.0, 90.0);
        final level = (node.parameters['level'] ?? 40).clamp(0.0, 100.0) / 100;
        return AechoEffect(
          inGain: 0.8,
          outGain: 0.9,
          delays: delayMs.round().toString(),
          decays: (feedback / 100 * level).clamp(0.01, 0.9).toStringAsFixed(2),
        );
      case EffectNodeType.highPass:
        final hz = (node.parameters['frequency'] ?? 0).clamp(10.0, 20000.0);
        if (hz <= 10.01) return null;
        return HighpassEffect(frequency: hz);
      case EffectNodeType.lowPass:
        final hz = (node.parameters['frequency'] ?? 20000).clamp(10.0, 20000.0);
        if (hz >= 19999.9) return null;
        return LowpassEffect(frequency: hz);
      case EffectNodeType.convReverb:
        return await _convReverbEffect(node);
      case EffectNodeType.fadeInOut:
        // 淡入淡出由 applyAll 的 fadeIn/Out 参数统一处理（需要曲目时长）。
        return null;
      case EffectNodeType.replayGain:
        // ReplayGain 是 mpv 全局属性（setReplayGain），不进滤镜链；
        // 由状态层经 AudioEngine.applyReplayGain 下发。
        return null;
    }
  }

  /// 卷积混响：afir + irfile（单输入模式）。
  Future<AudioEffect?> _convReverbEffect(EffectNodeConfig node) async {
    final irIndex = (node.parameters['irIndex'] ?? 0).round();
    var irPath = '';
    if (irIndex >= 0 && irIndex < builtInIrs.length) {
      irPath = await _ensureBuiltInIrFile(builtInIrs[irIndex]);
    } else if (irIndex >= 1000 && irIndex - 1000 < userIrs.length) {
      irPath = userIrs[irIndex - 1000];
    }
    if (irPath.isEmpty || !File(irPath).existsSync()) {
      // IR 没准备好就跳过（不崩）；其余节点不受影响。
      AppLog.w('fx', '卷积混响 IR 不可用（index=$irIndex），节点跳过');
      return null;
    }
    final wet = (node.parameters['wet'] ?? 30).clamp(0.0, 100.0) / 100;
    final dry = 1.0 - wet * 0.5;
    // afir 单输入模式：irload=1 时从 irfile 读脉冲。
    return RawAudioEffect(
      'lavfi-afir=irfile=${_escapeLavfi(irPath)}:irload=1'
      ':dry=${dry.toStringAsFixed(2)}:wet=${wet.toStringAsFixed(2)}',
    );
  }

  /// 内置 IR 是 APK 资产（不是真实文件路径）：首次使用时解到应用目录再交给 mpv。
  Future<String> _ensureBuiltInIrFile(ConvReverbIr ir) async {
    final base = _irCacheDir();
    if (base == null) return '';
    final target = File('${base.path}/${ir.asset.split('/').last}');
    if (!target.existsSync()) {
      try {
        final data = await rootBundle.load(ir.asset);
        await target.writeAsBytes(data.buffer.asUint8List(), flush: true);
      } catch (e) {
        AppLog.w('fx', '内置 IR 解包失败：${ir.asset}', detail: '$e');
        return '';
      }
    }
    return target.path;
  }

  /// IR 解包目录（由主入口注入应用支持目录；未注入/测试环境返回 null）。
  static String? _irDirOverride;
  static set irCacheDir(String? path) => _irDirOverride = path;

  static Directory? _irCacheDir() {
    final path = _irDirOverride;
    if (path == null || AudioEngine.isTestEnv) return null;
    try {
      final d = Directory(path);
      if (!d.existsSync()) d.createSync(recursive: true);
      return d;
    } catch (_) {
      return null;
    }
  }

  static String _escapeLavfi(String path) =>
      path.replaceAll('\\', '\\\\').replaceAll(':', '\\:').replaceAll("'", "\\'");

  /// dB → 线性刻度（限幅阈值换算用）：0dB→1.0，-6dB→约 0.501。
  static double _dbToLinear(double db) {
    final clamped = db.clamp(-6.0, 0.0);
    return math.pow(10.0, clamped / 20).toDouble().clamp(0.01, 1.0);
  }
}

