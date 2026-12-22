// 状态层：音效状态（EQ + 音效链，全 App 唯一数据存放处）。
//
// 规格要求（第十一节）：
//   - 参数由设置状态层统一管理并持久化，UI 只经状态层调用 → 本 Provider 即"音效参数的唯一真源"；
//   - EQ 总开关、总增益、各段读写、预设应用，全部走抽象接口；
//   - 平台不支持某节点时置灰提示，不报错、不影响其他节点；
//   - 本阶段不连真实音频：所有方法只更新内存状态，持久化与引擎下发标 TODO。
//
// 分层纪律：
//   页面只能 watch 本 Provider 并调用其方法；禁止页面自己保存一份 EQ 参数。
//   真正改音频要经 取数仓库层（EqEngine），不得在页面直接调平台通道。

import 'dart:async';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mpv_audio_kit/mpv_audio_kit.dart' show AudioEffect, Gapless;

import '../../核心层/工具/平台判定.dart';
import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/工具/应用日志.dart';
import '../../数据层/数据模型/均衡器模型.dart';
import '../../数据层/数据模型/播放增强模型.dart';
import '../../数据层/取数仓库/音效/均衡器引擎.dart';
import '../../数据层/取数仓库/音效/autoeq.dart';
import '../../数据层/取数仓库/音效链/音效节点接口.dart';
import '../../数据层/取数仓库/音效链/音效链.dart';
import '../../数据层/取数仓库/播放内核.dart';
import '../播放器状态/播放器状态.dart';
import '../歌曲列表状态/歌单状态.dart' show playlistStateProvider;
import '../../核心层/多语言/多语言服务.dart';

/// 音效状态数据（EffectStateData）。
class EffectStateData {
  const EffectStateData({
    required this.eq,
    required this.chain,
    required this.builtInPresets,
    required this.platformKey,
    this.enhancement = const PlaybackEnhancementConfig(),
    this.pitch = 1.0,
    this.autoEqModel,
  });

  /// EQ 设置（开关/预增益/12 段/当前预设/用户预设）。
  final EqSettings eq;

  /// 整条音效链配置（节点顺序、开关、参数；默认旁路）。
  final EffectChainSettings chain;

  /// 内置预设（启动时由 EqBuiltInPresets.build() 生成一次，避免每帧重建）。
  final List<EqPreset> builtInPresets;

  /// 当前平台标识（用于节点支持判断与 UI 置灰）。
  final String platformKey;

  /// 发烧播放增强（gapless / crossfade / ReplayGain；v0.13.0 全部实装）。
  final PlaybackEnhancementConfig enhancement;

  /// 独立音调（变调不变速；0.5–2.0，默认 1.0 = 原调）。
  final double pitch;

  /// AutoEq 耳机校正型号（assets/autoeq 里的名字；null = 关闭）。
  final String? autoEqModel;

  /// 全部可用预设（内置在前、用户在后）。
  List<EqPreset> get allPresets => <EqPreset>[
    ...builtInPresets,
    ...eq.userPresets,
  ];

  /// 当前选中的预设（无匹配返回 null）。
  EqPreset? get activePreset {
    final id = eq.activePresetId;
    if (id == null) return null;
    for (final preset in allPresets) {
      if (preset.presetId == id) return preset;
    }
    return null;
  }

  /// 某音效节点在当前平台是否可用（UI 据此置灰）。
  bool isNodeSupported(EffectNodeType type) =>
      EffectNodePlatformSupport.isSupported(platformKey, type);

  EffectStateData copyWith({
    EqSettings? eq,
    EffectChainSettings? chain,
    String? platformKey,
    PlaybackEnhancementConfig? enhancement,
    double? pitch,
    String? autoEqModel,
    bool clearAutoEqModel = false,
  }) {
    return EffectStateData(
      eq: eq ?? this.eq,
      chain: chain ?? this.chain,
      builtInPresets: builtInPresets,
      platformKey: platformKey ?? this.platformKey,
      enhancement: enhancement ?? this.enhancement,
      pitch: pitch ?? this.pitch,
      autoEqModel: clearAutoEqModel ? null : (autoEqModel ?? this.autoEqModel),
    );
  }
}

/// 音效控制器（EffectController）。
///
/// 本轮整改：EQ 参数真正落到音频引擎（AndroidEqualizer）+ 落盘持久化。
/// 之前这一层只改内存、标 TODO，UI 拖滑杆没有任何声音变化——就是"假开关"。
class EffectController extends Notifier<EffectStateData> {
  /// 滑杆连续拖动时的下发节流（120ms 一次，避免每秒几十次平台调用）。
  Timer? _pushDebounce;

  /// 读盘恢复只做一次（v0.17.1）：否则每次状态重建都会重新读盘，
  /// 把用户刚改还没落盘的设置又盖回旧值。
  bool _restoreScheduled = false;

  /// 是否启用"按歌曲绑定预设"（默认关闭：不擅自改用户的 EQ）。
  bool perSongPresetEnabled = false;

  /// songId → presetId（只存用户主动绑定过的歌）。
  Map<String, String> songPresetBindings = <String, String>{};

  /// playlistId → presetId（用户把某个预设绑定到整个歌单）。
  Map<String, String> playlistPresetBindings = <String, String>{};

  /// songId → 绑定时打开的音效节点（EffectNodeType.name）。
  ///
  /// v0.17.0+54：绑定不再只记预设，而是"预设 + 当时打开的音效节点"这一整套；
  /// 用枚举名存盘，跨版本改了中文名也不会失效。
  Map<String, List<String>> songBoundNodes = <String, List<String>>{};

  /// playlistId → 绑定时打开的音效节点。
  Map<String, List<String>> playlistBoundNodes = <String, List<String>>{};

  @override
  EffectStateData build() {
    ref.onDispose(() => _pushDebounce?.cancel());
    // 20261215：内核把某个滤镜判成"建不起来"时，引擎会跳过它（或整链降级）
    // 并回调这里重发一次整链——否则滤镜链一直是 fatal，本地歌就一律无声。
    MpvFxEngine.instance.onReapply = _pushEngine;
    // v0.17.1：这里以前是 ref.watch(currentSong)。
    // watch 会让 build() 在**每次换歌**时重跑，而 build() 的返回值就是默认状态
    // （EQ 关闭、链上三个节点全关）——于是用户刚打开的音效，一换歌就被重置，
    // 看起来就是"音效自己关了"。改成 ref.listen：只订阅换歌事件，不重建状态。
    ref.listen<String?>(
      playerStateProvider.select((s) => s.currentSong?.songId),
      (previous, next) {
        if (next == null || next == previous) return;
        // 按曲绑定预设（默认关闭，用户显式开了才生效）。
        unawaited(_applyBoundPreset(next));
        // 换歌后把整条链重新下发一次：新文件装载后滤镜可能被丢掉，
        // 重发是幂等的，只保证"上一首调好的音效这一首还在"。
        _pushDebounce?.cancel();
        _pushDebounce = Timer(const Duration(milliseconds: 350), () {
          unawaited(_pushEngine());
        });
      },
    );
    // 启动恢复：读盘 → 更新状态 → 下发引擎（只做一次，避免覆盖用户刚改的设置）。
    if (!_restoreScheduled) {
      _restoreScheduled = true;
      Future.microtask(restoreEq);
    }
    return EffectStateData(
      // 默认：EQ 关闭 + 平坦曲线（不改原声）。
      eq: const EqSettings(),
      // 默认：节点链里预置三个"真能生效"的节点，但全部**关闭**（旁路）。
      // v0.11.0：之前链是空的、也没有"添加节点"的入口，用户根本找不到音效；
      // 现在给三个默认位（低音/高音/增幅），打开即生效，不需要先点"添加"。
      chain: EffectChainSettings(
        // 节点全关 = 不改原声；但整链不旁路，否则用户打开单个节点也没反应。
        bypassed: false,
        nodes: [
          for (final type in const [
            EffectNodeType.bassBoost,
            EffectNodeType.trebleBoost,
            EffectNodeType.loudnessEnhancer,
          ])
            EffectNodeConfig(
              nodeId: 'node.default.${type.name}',
              type: type,
              parameters: _defaultParametersOfStatic(type),
            ),
        ],
      ),
      builtInPresets: EqBuiltInPresets.build(),
      platformKey: PlatformKeys.current,
    );
  }

  /// 静态版默认参数（build 里不能用实例方法）。
  static Map<String, double> _defaultParametersOfStatic(EffectNodeType type) {
    final spec = EffectNodeSpecs.specFor(type);
    if (spec == null) return const <String, double>{};
    return <String, double>{
      for (final p in spec.parameters) p.key: p.defaultValue,
    };
  }

  /// 读盘恢复 EQ（坏数据静默回落默认值，不抛异常）。
  Future<void> restoreEq() async {
    // 冷启动早期 SettingsStore 可能还没 attach：直接 return 会让音效设置
    // 永远恢复不出来（表现就是"重开软件音效又关了"）。这里最多等 2 秒。
    if (!SettingsStore.instance.isAttached) {
      for (var i = 0; i < 20 && !SettingsStore.instance.isAttached; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    final store = SettingsStore.instance;
    if (!store.isAttached) {
      AppLog.w('eq', '设置存储未就绪，本轮跳过音效恢复');
      return;
    }
    // 按曲绑定的预设（与 EQ 一起恢复）。
    try {
      final raw = await store.readJson(SettingsKeys.eqSongPresets);
      if (raw is Map) {
        perSongPresetEnabled = raw['enabled'] == true;
        final map = raw['map'];
        if (map is Map) {
          songPresetBindings = <String, String>{
            for (final e in map.entries)
              if (e.value is String) e.key.toString(): e.value as String,
          };
        }
        final plMap = raw['playlists'];
        if (plMap is Map) {
          playlistPresetBindings = <String, String>{
            for (final e in plMap.entries)
              if (e.value is String) e.key.toString(): e.value as String,
          };
        }
        final songNodes = raw['mapNodes'];
        if (songNodes is Map) {
          songBoundNodes = <String, List<String>>{
            for (final e in songNodes.entries)
              if (e.value is List)
                e.key.toString(): <String>[
                  for (final v in (e.value as List))
                    if (v is String) v,
                ],
          };
        }
        final plNodes = raw['playlistNodes'];
        if (plNodes is Map) {
          playlistBoundNodes = <String, List<String>>{
            for (final e in plNodes.entries)
              if (e.value is List)
                e.key.toString(): <String>[
                  for (final v in (e.value as List))
                    if (v is String) v,
                ],
          };
        }
      }
    } catch (e) {
      AppLog.w('eq', '按曲绑定预设读取失败', detail: '$e');
    }
    try {
      final raw = await store.readJson(SettingsKeys.eqSettings);
      if (raw is Map) {
        final gains = <double>[];
        final rawGains = raw['gains'];
        if (rawGains is List) {
          for (final g in rawGains) {
            if (g is num) gains.add(g.toDouble());
          }
        }
        if (gains.length == EqBands.count) {
          final restoredPresets = <EqPreset>[];
          final rawPresets = raw['userPresets'];
          if (rawPresets is List) {
            for (final item in rawPresets) {
              final preset = EqPreset.fromJson(item);
              if (preset != null) restoredPresets.add(preset);
            }
          }
          state = state.copyWith(
            eq: state.eq.copyWith(
              enabled: raw['enabled'] as bool? ?? false,
              preampDb: (raw['preamp'] as num?)?.toDouble() ?? 0,
              bandGains: gains,
              activePresetId: raw['presetId'] as String?,
              userPresets: restoredPresets,
            ),
          );
        }
        // 节点链恢复（v0.11.0）：坏数据整段忽略，保留默认三节点。
        final rawNodes = raw['nodes'];
        if (rawNodes is List) {
          final restored = <EffectNodeConfig>[];
          for (final item in rawNodes) {
            if (item is! Map) continue;
            final typeName = item['type']?.toString();
            EffectNodeType? type;
            for (final t in EffectNodeType.values) {
              if (t.name == typeName) type = t;
            }
            if (type == null) continue;
            final params = <String, double>{};
            final rawParams = item['params'];
            if (rawParams is Map) {
              for (final e in rawParams.entries) {
                if (e.value is num) {
                  params[e.key.toString()] = (e.value as num).toDouble();
                }
              }
            }
            restored.add(
              EffectNodeConfig(
                nodeId:
                    item['id']?.toString() ??
                    'node.${type.name}.${restored.length}',
                type: type,
                enabled: item['enabled'] == true,
                parameters: params,
              ),
            );
          }
          // v0.16.2 迁移：旧版本把"低音/高音增强"的强度默认存成 0，
          // 打开节点也没声音（用户以为是假开关）。已启用但强度为 0 的，
          // 恢复到有听感的默认值；用户主动调到 0 且关闭的节点不动。
          for (var i = 0; i < restored.length; i++) {
            final n = restored[i];
            final strength = n.parameters['strength'] ?? 0;
            if (n.enabled &&
                (n.type == EffectNodeType.bassBoost ||
                    n.type == EffectNodeType.trebleBoost) &&
                strength <= 0.01) {
              restored[i] = n.copyWith(
                parameters: <String, double>{
                  ...n.parameters,
                  'strength': n.type == EffectNodeType.bassBoost ? 40.0 : 30.0,
                },
              );
            }
          }
          if (restored.isNotEmpty) {
            state = state.copyWith(
              chain: state.chain.copyWith(
                bypassed: raw['chainBypassed'] as bool? ?? false,
                nodes: restored,
              ),
            );
          }
        }
      }
    } catch (e) {
      AppLog.w('eq', 'EQ 设置读取失败，使用默认', detail: '$e');
    }
    await restoreEnhancement();
    await _pushEngine();
  }

  /// 落盘 + 下发（所有 EQ 改动都走这里，保证"改了就算数"）。
  Future<void> _commit() async {
    final eq = state.eq;
    final store = SettingsStore.instance;
    if (store.isAttached) {
      unawaited(
        store.writeJson(SettingsKeys.eqSettings, {
          'enabled': eq.enabled,
          'preamp': eq.effectivePreampDb,
          'gains': eq.effectiveGains,
          'presetId': eq.activePresetId,
          // v0.16.1：用户预设必须落盘（此前只存内存，重启就丢）。
          'userPresets': [for (final p in eq.userPresets) p.toJson()],
          // v0.11.0：节点链也要存，否则每次启动都回到默认（用户配的音效全丢）。
          'chainBypassed': state.chain.bypassed,
          'nodes': [
            for (final n in state.chain.nodes)
              {
                'id': n.nodeId,
                'type': n.type.name,
                'enabled': n.enabled,
                'params': n.parameters,
              },
          ],
        }),
      );
    }
    _pushDebounce?.cancel();
    _pushDebounce = Timer(const Duration(milliseconds: 120), () {
      unawaited(_pushEngine());
    });
    await _persistEnhancement();
  }

  // ── 引擎下发（v0.13.0：mpv 全链真滤镜） ──

  /// 把 EQ + 音效链 + 发烧增强一次性下发到 mpv 滤镜链。
  ///
  /// mpv 后端下每个节点都是真滤镜（不再做"EQ 偏移近似"）：
  /// 输出增益/响度增强落在 volume-gain；ReplayGain 走 mpv 全局属性；
  /// 淡入淡出（afade）按当前曲目时长动态计算淡出起点。
  ///
  /// v0.16.3：加代际令牌 [_pushEngineGeneration]。_pushEngine 内部有多处
  /// await（加载 AutoEq 曲线等），若用户快速"选模型 → 关闭"，旧的下发可能
  /// 在新的之后才完成，把已关闭的校正滤镜又挂回去 → 音效"卡住变怪"。
  /// 只让最后一次（gen 最大）下发真正写引擎。
  int _pushEngineGeneration = 0;

  Future<void> _pushEngine() async {
    final gen = ++_pushEngineGeneration;
    final eq = state.eq;
    final chain = state.chain;
    final en = state.enhancement;

    // 响度增强（0–15 dB；真增益）。
    var boostDb = 0.0;
    if (!chain.bypassed) {
      for (final node in chain.nodes) {
        if (node.type != EffectNodeType.loudnessEnhancer || !node.enabled) {
          continue;
        }
        boostDb = (node.parameters['targetGainDb'] ?? 0).clamp(0.0, 15.0);
      }
    }

    // 淡入淡出（fadeInOut 节点参数；ms → s）。
    var fadeInSec = 0.0;
    var fadeOutSec = 0.0;
    if (!chain.bypassed) {
      for (final node in chain.nodes) {
        if (node.type != EffectNodeType.fadeInOut || !node.enabled) continue;
        fadeInSec = ((node.parameters['fadeInMs'] ?? 0) / 1000)
            .clamp(0.0, 5.0)
            .toDouble();
        fadeOutSec = ((node.parameters['fadeOutMs'] ?? 0) / 1000)
            .clamp(0.0, 5.0)
            .toDouble();
      }
    }
    // 交叉淡变开启时：下一曲起播带淡入（淡出由播放器状态层在临近曲尾时单独下发）。
    if (en.crossfade.enabled) {
      final cf = (en.crossfade.durationMs / 1000).clamp(0.2, 8.0).toDouble();
      fadeInSec = fadeInSec > cf ? fadeInSec : cf;
    }

    final autoEqEffects = await _autoEqEffects();
    // 若等待期间又触发了更新的下发，则放弃本次，避免旧状态覆盖新状态。
    if (gen != _pushEngineGeneration) return;

    await MpvFxEngine.instance.applyAll(
      mergedGains: eq.effectiveGains,
      preampDb: eq.effectivePreampDb,
      eqActive: eq.enabled,
      chain: chain,
      boostDb: boostDb,
      fadeInSec: fadeInSec,
      fadeOutSec: fadeOutSec,
      trackDuration: _playerDuration,
      autoEqEffects: autoEqEffects,
      autoEqPreampDb: _autoEqPreamp,
    );
    if (gen != _pushEngineGeneration) return;

    // ReplayGain（mpv 全局属性；标签缺失时按 fallback 轻抬，不强算）。
    await AudioEngine.instance.applyReplayGain(
      enabled: en.replayGain.enabled,
      albumMode: en.replayGain.mode == ReplayGainMode.album,
      preampDb: 0,
      fallbackDb: -3,
    );

    // Gapless：crossfade 开启时关 gapless（二选一），否则 weak（推荐档）。
    final gaplessOn = en.gapless.enabled && !en.crossfade.enabled;
    await AudioEngine.instance.setGaplessMode(
      gaplessOn ? Gapless.yes : Gapless.weak,
    );

    // 独立音调（变调不变速）。
    if ((state.pitch - 1.0).abs() > 0.001) {
      await AudioEngine.instance.setPitch(state.pitch);
    }
  }

  /// 当前曲目时长（淡出起点要用；未知为 0 = 不挂淡出）。
  Duration get _playerDuration => AudioEngine.isTestEnv
      ? Duration.zero
      : AudioEngine.instance.player.state.playback.duration;

  // ── AutoEq 耳机校正（v0.13.0；曲线来自 AutoEq 项目，MIT） ──

  /// 已解析曲线缓存（型号 → 曲线；进程内复用，几 KB 级）。
  final Map<String, AutoEqCurve?> _autoEqCache = <String, AutoEqCurve?>{};

  double _autoEqPreamp = 0;

  /// 当前选中型号的 mpv 滤镜（未选/解析失败返回空 = 不挂）。
  Future<List<AudioEffect>> _autoEqEffects() async {
    final model = state.autoEqModel;
    if (model == null || AudioEngine.isTestEnv) {
      // 关闭校正：必须把残留预增益归零，否则 volume-gain 仍带着旧曲线的
      // 预增益（通常是负值）→ 关闭后音量偏小/音色怪，像"有东西卡着"。
      _autoEqPreamp = 0;
      return const <AudioEffect>[];
    }
    final curve = await _loadAutoEqCurve(model);
    _autoEqPreamp = curve?.preampDb ?? 0;
    return curve?.toEffects() ?? const <AudioEffect>[];
  }

  Future<AutoEqCurve?> _loadAutoEqCurve(String model) async {
    if (_autoEqCache.containsKey(model)) return _autoEqCache[model];
    AutoEqCurve? curve;
    try {
      final text = await rootBundle.loadString('assets/autoeq/$model.txt');
      curve = AutoEqCurve.parse(model, text);
    } catch (e) {
      AppLog.w('autoeq', '曲线读取失败', detail: '$model: $e');
    }
    _autoEqCache[model] = curve;
    return curve;
  }

  /// 选择 AutoEq 型号（null = 关闭；立即下发）。
  Future<void> setAutoEqModel(String? model) async {
    state = state.copyWith(autoEqModel: model, clearAutoEqModel: model == null);
    await _commit();
  }

  // ── EQ ──

  /// 打开/关闭 EQ（关闭 = 完全旁路，不改原声）。
  Future<void> setEqEnabled(bool enabled) async {
    state = state.copyWith(eq: state.eq.copyWith(enabled: enabled));
    await _commit();
  }

  /// 设置某一频段增益。
  ///
  /// 参数 [bandIndex]：0–11（见 EqBands）；越界忽略。
  /// 参数 [gainDb]：目标增益，内部自动夹紧到该频段范围。
  /// 说明：改动会同时清空"当前预设选中态"（自定义曲线不再属于任何预设）。
  Future<void> setBandGain(int bandIndex, double gainDb) async {
    final updated = state.eq.withBandGain(bandIndex, gainDb);
    state = state.copyWith(eq: updated);
    await _commit();
  }

  /// 设置总增益（预增益，-12…+12 dB）。
  Future<void> setPreampDb(double preampDb) async {
    final clamped = preampDb < -12 ? -12.0 : (preampDb > 12 ? 12.0 : preampDb);
    state = state.copyWith(eq: state.eq.copyWith(preampDb: clamped));
    await _commit();
  }

  /// 应用预设（内置或用户预设）。
  ///
  /// 说明：不兼容的旧预设（增益长度不符）会被 EqSettings.applyPreset 忽略。
  Future<void> applyPreset(EqPreset preset) async {
    state = state.copyWith(eq: state.eq.applyPreset(preset));
    // 新版预设同时带音效链快照：应用时一并恢复（节点 ID 重新生成，避免与现有链冲突）。
    if (preset.chainNodes != null || preset.chainBypassed != null) {
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final nodes = <EffectNodeConfig>[
        for (final n in preset.chainNodes ?? const <EffectNodeConfig>[])
          EffectNodeConfig(
            nodeId: 'node.${n.type.name}.$stamp.${n.type.index}',
            type: n.type,
            enabled: n.enabled,
            parameters: Map<String, double>.of(n.parameters),
          ),
      ];
      state = state.copyWith(
        chain: state.chain.copyWith(
          bypassed: preset.chainBypassed ?? state.chain.bypassed,
          nodes: preset.chainNodes != null ? nodes : state.chain.nodes,
        ),
      );
    }
    await _commit();
  }

  /// 把当前曲线保存为新的用户预设。
  ///
  /// 参数 [name]：预设名称（用户输入；空白名由 UI 拦截，本方法不做文案校验）。
  /// 返回：新建的预设（便于 UI 直接选中）。
  Future<EqPreset> saveCurrentAsPreset(String name) async {
    final preset = EqPreset(
      presetId: 'user.${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      gains: state.eq.effectiveGains,
      preampDb: state.eq.effectivePreampDb,
      // v0.16.1：预设同时保存音效链，导入/导出才能完整还原"调好的声音"。
      chainBypassed: state.chain.bypassed,
      chainNodes: List<EffectNodeConfig>.of(state.chain.nodes),
    );
    state = state.copyWith(
      eq: state.eq.copyWith(
        userPresets: <EqPreset>[...state.eq.userPresets, preset],
        activePresetId: preset.presetId,
      ),
    );
    await _commit();
    return preset;
  }

  /// 导入外部预设（.aricoveeq）：重名自动加序号，导入后立即应用。
  Future<EqPreset> importPreset(EqPreset preset) async {
    final baseName = preset.name.trim().isEmpty
        ? t('导入的预设')
        : preset.name.trim();
    var name = baseName;
    var suffix = 2;
    while (state.eq.userPresets.any((p) => p.name == name)) {
      name = '$baseName ($suffix)';
      suffix++;
    }
    final imported = EqPreset(
      presetId: 'user.${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      gains: preset.gains,
      preampDb: preset.preampDb,
      chainBypassed: preset.chainBypassed,
      chainNodes: preset.chainNodes,
    );
    state = state.copyWith(
      eq: state.eq.copyWith(
        userPresets: <EqPreset>[...state.eq.userPresets, imported],
      ),
    );
    await applyPreset(imported);
    AppLog.i('eq', '已导入音效预设', detail: imported.name);
    return imported;
  }

  /// 删除用户预设（内置预设拒绝删除：只从 userPresets 里找）。
  Future<void> deleteUserPreset(String presetId) async {
    final remaining = state.eq.userPresets
        .where((p) => p.presetId != presetId)
        .toList();
    final wasActive = state.eq.activePresetId == presetId;
    state = state.copyWith(
      eq: state.eq.copyWith(
        userPresets: remaining,
        clearActivePreset: wasActive,
      ),
    );
    await _commit();
  }

  /// 恢复平坦曲线（EQ 关闭 + 全 0 + 清空选中预设）。
  Future<void> resetEq() async {
    state = state.copyWith(
      eq: EqSettings(
        enabled: false,
        bandGains: EqBands.flatGains(),
        userPresets: state.eq.userPresets,
      ),
    );
    await _commit();
  }

  /// 恢复"当前预设的原值"（v0.11.0 用户要求）。
  ///
  /// 场景：在 12 段面板上误碰了滑动条，忘了原来预设是多少，也懒得再点一遍预设。
  /// 行为：
  ///   · 有选中的预设 → 重新套用它的曲线（覆盖被误拖的值，选中态不变）；
  ///   · 没有选中预设（纯手调）→ 归零成平坦，但**保持 EQ 开关状态**，
  ///     不像 [resetEq] 那样顺手把 EQ 关掉。
  Future<void> restorePresetValues() async {
    final preset = state.activePreset;
    if (preset != null) {
      state = state.copyWith(eq: state.eq.applyPreset(preset));
    } else {
      state = state.copyWith(
        eq: state.eq.copyWith(
          bandGains: EqBands.flatGains(),
          preampDb: 0,
          clearActivePreset: true,
        ),
      );
    }
    await _commit();
  }

  // ── 按歌曲绑定预设（v0.9.5） ──

  /// 打开/关闭"按歌曲绑定预设"。
  ///
  /// 关闭后不再自动切换，但绑定关系保留（下次打开继续生效）。
  Future<void> setPerSongPresetEnabled(bool enabled) async {
    perSongPresetEnabled = enabled;
    state = state.copyWith(); // 触发 UI 重新读开关状态
    await _persistSongBindings();
  }

  /// 当前打开（启用）的音效节点名列表——绑定时一并存下来。
  List<String> currentActiveNodeNames() {
    if (state.chain.bypassed) return const <String>[];
    return <String>[
      for (final n in state.chain.nodes)
        if (n.enabled) n.type.name,
    ];
  }

  /// 把当前预设绑定到某首歌（也用于"改绑"）。
  ///
  /// v0.17.0+54：默认把"此刻打开的音效节点"一起快照进去，播到这首歌时
  /// 预设与节点链一起还原；显式传 nodeNames 可覆盖（用于原样恢复旧绑定）。
  Future<void> bindPresetToSong(
    String songId,
    String presetId, {
    List<String>? nodeNames,
  }) async {
    songPresetBindings = <String, String>{
      ...songPresetBindings,
      songId: presetId,
    };
    songBoundNodes = <String, List<String>>{
      ...songBoundNodes,
      songId: nodeNames ?? currentActiveNodeNames(),
    };
    perSongPresetEnabled = true;
    state = state.copyWith();
    await _persistSongBindings();
  }

  /// 解除某首歌的绑定。
  Future<void> unbindSong(String songId) async {
    final next = <String, String>{...songPresetBindings}..remove(songId);
    songPresetBindings = next;
    songBoundNodes = <String, List<String>>{...songBoundNodes}..remove(songId);
    state = state.copyWith();
    await _persistSongBindings();
  }

  /// 把预设绑定到某个歌单（歌单里每首歌播放时自动应用）。
  ///
  /// 优先级：单曲绑定 > 歌单绑定（单曲更具体，用户显式指定过就以它为准）。
  Future<void> bindPresetToPlaylist(
    String playlistId,
    String presetId, {
    List<String>? nodeNames,
  }) async {
    playlistPresetBindings = <String, String>{
      ...playlistPresetBindings,
      playlistId: presetId,
    };
    playlistBoundNodes = <String, List<String>>{
      ...playlistBoundNodes,
      playlistId: nodeNames ?? currentActiveNodeNames(),
    };
    perSongPresetEnabled = true;
    state = state.copyWith();
    await _persistSongBindings();
    AppLog.i('eq', '预设已绑定到歌单', detail: '$playlistId → $presetId');
  }

  /// 解除某个歌单的绑定。
  Future<void> unbindPlaylist(String playlistId) async {
    final next = <String, String>{...playlistPresetBindings}
      ..remove(playlistId);
    playlistPresetBindings = next;
    playlistBoundNodes = <String, List<String>>{...playlistBoundNodes}
      ..remove(playlistId);
    state = state.copyWith();
    await _persistSongBindings();
  }

  /// 某首歌所在的歌单（用于"绑定到歌单"的默认候选与自动应用）。
  String? playlistOfSong(String? songId) {
    if (songId == null) return null;
    for (final playlist in ref.read(playlistStateProvider).playlists) {
      if (playlist.songIds.contains(songId)) return playlist.playlistId;
    }
    return null;
  }

  /// 取某首歌绑定的预设（没有返回 null）。
  EqPreset? boundPresetFor(String? songId) {
    if (songId == null) return null;
    final id = songPresetBindings[songId];
    if (id == null) return null;
    for (final p in state.allPresets) {
      if (p.presetId == id) return p;
    }
    return null;
  }

  Future<void> _persistSongBindings() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      await store.writeJson(SettingsKeys.eqSongPresets, {
        'enabled': perSongPresetEnabled,
        'map': songPresetBindings,
        'playlists': playlistPresetBindings,
        'mapNodes': songBoundNodes,
        'playlistNodes': playlistBoundNodes,
      });
    } catch (e) {
      AppLog.w('eq', '按曲绑定预设保存失败', detail: '$e');
    }
  }

  /// 某首歌（或它所属歌单）绑定时记下的音效节点名（没有返回 null）。
  List<String>? boundNodeNamesFor(String? songId) {
    if (songId == null) return null;
    final own = songBoundNodes[songId];
    if (own != null) return own;
    final pid = playlistOfSong(songId);
    return pid == null ? null : playlistBoundNodes[pid];
  }

  /// 某歌单绑定时记下的音效节点名。
  List<String>? boundNodeNamesOfPlaylist(String playlistId) =>
      playlistBoundNodes[playlistId];

  /// 播到某首歌时还原"绑定的整条设定"：预设曲线 + 当时打开的音效节点。
  Future<void> _applyBoundPreset(String? songId) async {
    if (!perSongPresetEnabled || songId == null) return;
    EqPreset? preset = boundPresetFor(songId);
    List<String>? nodes = songBoundNodes[songId];
    // 单曲没绑：看它所属歌单有没有绑（单曲绑定优先）。
    if (preset == null && nodes == null) {
      final playlistId = playlistOfSong(songId);
      final id = playlistId == null ? null : playlistPresetBindings[playlistId];
      if (id != null) {
        nodes = playlistBoundNodes[playlistId];
        for (final p in state.allPresets) {
          if (p.presetId == id) {
            preset = p;
            break;
          }
        }
      }
    }
    if (preset == null && nodes == null) return;

    var eq = state.eq;
    var chain = state.chain;
    var changed = false;
    if (preset != null && state.eq.activePresetId != preset.presetId) {
      eq = eq.applyPreset(preset);
      changed = true;
    }
    if (nodes != null) {
      final want = nodes.toSet();
      final rebuilt = <EffectNodeConfig>[
        for (final n in state.chain.nodes)
          EffectNodeConfig(
            nodeId: n.nodeId,
            type: n.type,
            enabled: want.contains(n.type.name),
            parameters: Map<String, double>.of(n.parameters),
          ),
      ];
      chain = state.chain.copyWith(
        nodes: rebuilt,
        // 绑定里带节点 → 解除旁路，否则还原了节点也听不到。
        bypassed: want.isEmpty,
      );
      changed = true;
    }
    if (!changed) return;
    state = state.copyWith(eq: eq, chain: chain);
    await _commit();
    AppLog.i('eq', '已自动应用该歌曲绑定的设定',
        detail: '${preset?.name ?? '-'} / nodes=${nodes?.join(',') ?? '-'}');
  }

  // ── 音效链结构与节点 ──

  /// 添加一个节点到链尾（同类型默认只允许一个：EQ/限幅/输出增益这类通常单例）。
  ///
  /// 参数 [type]：节点类型；平台不支持时**不添加**，返回 false 由 UI 提示。
  /// 互斥规则（mpv 后端）：crossfeed 与 stereo3D/stereoWiden 二选一——
  /// 添加其一自动关闭另一个（不删除配置，方便切回来）。
  Future<bool> addNode(EffectNodeType type) async {
    if (!state.isNodeSupported(type)) return false;
    if (state.chain.nodes.any((n) => n.type == type)) return false;
    final config = EffectNodeConfig(
      nodeId: 'node.${type.name}.${DateTime.now().microsecondsSinceEpoch}',
      type: type,
      parameters: _defaultParametersOf(type),
    );
    final mutualExclusive = <EffectNodeType, Set<EffectNodeType>>{
      EffectNodeType.crossfeed: {
        EffectNodeType.stereo3D,
        EffectNodeType.stereoWiden,
      },
      EffectNodeType.stereo3D: {
        EffectNodeType.crossfeed,
        EffectNodeType.stereoWiden,
      },
      EffectNodeType.stereoWiden: {
        EffectNodeType.crossfeed,
        EffectNodeType.stereo3D,
      },
    };
    final conflicts = mutualExclusive[type] ?? const <EffectNodeType>{};
    final nodes = <EffectNodeConfig>[
      for (final n in state.chain.nodes)
        conflicts.contains(n.type)
            ? n.copyWith(enabled: false) // 自动旁路冲突节点
            : n,
      config,
    ];
    state = state.copyWith(chain: state.chain.copyWith(nodes: nodes));
    await _commit();
    return true;
  }

  /// 删除节点（按 nodeId）。
  Future<void> removeNode(String nodeId) async {
    state = state.copyWith(
      chain: state.chain.copyWith(
        nodes: state.chain.nodes.where((n) => n.nodeId != nodeId).toList(),
      ),
    );
  }

  /// 启用/旁路单个节点（整链旁路优先，见 EffectChainSettings.bypassed）。
  Future<void> setNodeEnabled(String nodeId, bool enabled) async {
    state = state.copyWith(
      chain: state.chain.copyWith(
        nodes: [
          for (final node in state.chain.nodes)
            node.nodeId == nodeId ? node.copyWith(enabled: enabled) : node,
        ],
      ),
    );
    await _commit();
  }

  /// 写入节点参数（自动夹紧到参数规格范围）。
  Future<void> setNodeParameter(
    String nodeId,
    String paramKey,
    double value,
  ) async {
    final node = state.chain.nodes.firstWhere(
      (n) => n.nodeId == nodeId,
      orElse: () => const EffectNodeConfig(
        nodeId: '',
        type: EffectNodeType.multiBandEqualizer,
      ),
    );
    if (node.nodeId.isEmpty) return;
    final spec = EffectNodeSpecs.specFor(node.type)?.parameterOf(paramKey);
    if (spec == null) return;
    final clamped = spec.clamp(value);
    state = state.copyWith(
      chain: state.chain.copyWith(
        nodes: [
          for (final n in state.chain.nodes)
            n.nodeId == nodeId
                ? n.copyWith(
                    parameters: <String, double>{
                      ...n.parameters,
                      paramKey: clamped,
                    },
                  )
                : n,
        ],
      ),
    );
    await _commit();
  }

  /// 调整节点顺序（把 nodeId 移到 newIndex；越界自动夹紧）。
  Future<void> moveNode(String nodeId, int newIndex) async {
    final nodes = <EffectNodeConfig>[...state.chain.nodes];
    final current = nodes.indexWhere((n) => n.nodeId == nodeId);
    if (current < 0) return;
    final target = newIndex.clamp(0, nodes.length - 1);
    if (target == current) return;
    final moved = nodes.removeAt(current);
    nodes.insert(target, moved);
    state = state.copyWith(chain: state.chain.copyWith(nodes: nodes));
  }

  /// 整链旁路开关（最常用的"一键关音效"）。
  Future<void> setChainBypassed(bool bypassed) async {
    state = state.copyWith(chain: state.chain.copyWith(bypassed: bypassed));
    await _commit();
  }

  /// 取某节点类型的默认参数（键 → 默认值）。
  Map<String, double> _defaultParametersOf(EffectNodeType type) {
    final spec = EffectNodeSpecs.specFor(type);
    if (spec == null) return const <String, double>{};
    return <String, double>{
      for (final p in spec.parameters) p.key: p.defaultValue,
    };
  }

  /// 交叉淡变：给"当前这首"挂 afade 淡出（播放器状态层在临近曲尾时调用）。
  ///
  /// 与 [_pushEngine] 的区别：淡出要按"当时这首"的时长算 startTime，
  /// 切到下一曲后整链会被重推（不带 afade-out），不会串到新曲上。
  Future<void> applyCrossfadeFadeOut(Duration trackDuration, int fadeMs) async {
    final fadeSec = (fadeMs / 1000).clamp(0.2, 8.0).toDouble();
    final eq = state.eq;
    var boostDb = 0.0;
    if (!state.chain.bypassed) {
      for (final node in state.chain.nodes) {
        if (node.type != EffectNodeType.loudnessEnhancer || !node.enabled) {
          continue;
        }
        boostDb = (node.parameters['targetGainDb'] ?? 0).clamp(0.0, 15.0);
      }
    }
    await MpvFxEngine.instance.applyAll(
      mergedGains: eq.effectiveGains,
      preampDb: eq.effectivePreampDb,
      eqActive: eq.enabled,
      chain: state.chain,
      boostDb: boostDb,
      fadeOutSec: fadeSec,
      trackDuration: trackDuration,
      autoEqEffects: await _autoEqEffects(),
      autoEqPreampDb: _autoEqPreamp,
    );
  }

  // ── 发烧播放增强（gapless / crossfade / ReplayGain / 音调；v0.13.0） ──

  /// 无缝播放开关（与 crossfade 二选一：开 crossfade 时 gapless 自动让位）。
  Future<void> setGaplessEnabled(bool enabled) async {
    var en = state.enhancement.copyWith(
      gapless: state.enhancement.gapless.copyWith(enabled: enabled),
    );
    if (enabled) {
      en = en.copyWith(crossfade: en.crossfade.copyWith(enabled: false));
    }
    state = state.copyWith(enhancement: en);
    await _commit();
  }

  /// 交叉淡入淡出开关（开启时自动关 gapless）。
  Future<void> setCrossfadeEnabled(bool enabled) async {
    var en = state.enhancement.copyWith(
      crossfade: state.enhancement.crossfade.copyWith(enabled: enabled),
    );
    if (enabled) {
      en = en.copyWith(gapless: en.gapless.copyWith(enabled: false));
    }
    state = state.copyWith(enhancement: en);
    await _commit();
  }

  /// 交叉淡入淡出时长（500–8000ms）。
  Future<void> setCrossfadeDuration(int durationMs) async {
    final clamped = durationMs.clamp(500, 8000);
    state = state.copyWith(
      enhancement: state.enhancement.copyWith(
        crossfade: state.enhancement.crossfade.copyWith(durationMs: clamped),
      ),
    );
    await _commit();
  }

  /// ReplayGain 开关。
  Future<void> setReplayGainEnabled(bool enabled) async {
    state = state.copyWith(
      enhancement: state.enhancement.copyWith(
        replayGain: state.enhancement.replayGain.copyWith(enabled: enabled),
      ),
    );
    await _commit();
  }

  /// ReplayGain 模式（曲目/专辑）。
  Future<void> setReplayGainMode(ReplayGainMode mode) async {
    state = state.copyWith(
      enhancement: state.enhancement.copyWith(
        replayGain: state.enhancement.replayGain.copyWith(mode: mode),
      ),
    );
    await _commit();
  }

  /// 独立音调（变调不变速；0.5–2.0）。
  Future<void> setPitch(double pitch) async {
    state = state.copyWith(pitch: pitch.clamp(0.5, 2.0));
    await _commit();
  }

  /// 发烧增强落盘（独立键，与 EQ 分开存）。
  Future<void> _persistEnhancement() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    final en = state.enhancement;
    try {
      await store.writeJson(SettingsKeys.playbackEnhance, {
        'gapless': en.gapless.enabled,
        'crossfade': en.crossfade.enabled,
        'crossfadeMs': en.crossfade.durationMs,
        'rgEnabled': en.replayGain.enabled,
        'rgAlbum': en.replayGain.mode == ReplayGainMode.album,
        'pitch': state.pitch,
        'autoEq': state.autoEqModel,
      });
    } catch (e) {
      AppLog.w('fx', '播放增强持久化失败', detail: '$e');
    }
  }

  /// 启动恢复发烧增强（坏数据静默回落默认）。
  Future<void> restoreEnhancement() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      final raw = await store.readJson(SettingsKeys.playbackEnhance);
      if (raw is Map) {
        final en = PlaybackEnhancementConfig(
          gapless: GaplessConfig(enabled: raw['gapless'] == true),
          crossfade: CrossfadeConfig(
            enabled: raw['crossfade'] == true,
            durationMs: (raw['crossfadeMs'] as num?)?.toInt() ?? 3000,
          ),
          replayGain: ReplayGainConfig(
            enabled: raw['rgEnabled'] == true,
            mode: raw['rgAlbum'] == true
                ? ReplayGainMode.album
                : ReplayGainMode.track,
          ),
        );
        state = state.copyWith(
          enhancement: en,
          pitch: ((raw['pitch'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 2.0),
          autoEqModel: raw['autoEq'] is String ? raw['autoEq'] as String : null,
          clearAutoEqModel: raw['autoEq'] is! String,
        );
      }
    } catch (e) {
      AppLog.w('fx', '播放增强恢复失败，使用默认', detail: '$e');
    }
  }
}

/// 音效状态 Provider（全 App 唯一）。
final effectStateProvider = NotifierProvider<EffectController, EffectStateData>(
  EffectController.new,
);

