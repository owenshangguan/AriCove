// 状态层：设置状态（全 App 唯一数据存放处）。
// 开关、背景偏好、明暗模式、字体配置、音源列表的读取与保存。
//
// 改设置固定顺序：先存到本地（经取数仓库层）→ 再更新状态 → 最后刷新页面。
// 本阶段为空壳：内存态可切（保证明暗模式链路可验证），本地持久化第四阶段接入。

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/常量/应用常量.dart';
import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/主题/字体配置.dart';
import '../../核心层/主题/明暗模式.dart';
import '../../核心层/工具/应用日志.dart';
import '../../数据层/数据模型/动效视效模型.dart';
import '../../数据层/数据模型/播放增强模型.dart';
import '../../数据层/数据模型/音源配置模型.dart';
import '../../数据层/取数仓库/音效链/音效链.dart';
import '../../数据层/取数仓库/外观动效持久化.dart';

/// 全局设置数据（SettingsData）。
class SettingsData {
  const SettingsData({
    // v0.14.0（第十四批）：首次发行版**预设置深色模式**，用户可自行更换
    // （浅色/深色/跟随系统）。
    this.brightnessMode = BrightnessMode.dark,
    this.backgroundSource = BackgroundSourceType.solidColor,
    this.backgroundSolidColor,
    this.frostedGlassOpacity = HomeVisualDefaults.frostedGlassOpacityDefault,
    this.cardOpacity = HomeVisualDefaults.cardOpacityDefault,
    this.fontConfig = const UserFontConfig(),
    this.sourceConfigs = const [],
    this.jsSourceAuthorized = false,
    this.jsSandboxEnabled = true,
    this.effectChain = const EffectChainSettings(),
    this.playbackEnhancement = const PlaybackEnhancementConfig(),
    this.burnInGuard = const BurnInGuardConfig(),
    this.motion = const MotionSettings(),
    this.fontScale = 1.0,
    this.fontColorDarkArgb,
    this.fontColorLightArgb,
  });

  /// 明暗模式：浅色/深色/跟随系统。v0.14.0 起**默认深色**（首次发行版预设置，
  /// 用户可自行更换）；存本地，重启保留。
  final BrightnessMode brightnessMode;

  /// 首页背景来源三选一（与明暗模式相互独立，可分别选择）。
  final BackgroundSourceType backgroundSource;

  /// 背景纯色值（背景来源为纯色时使用）。
  final int? backgroundSolidColor;

  /// 中间毛玻璃层透明度（默认 0.5，范围 0–1）。
  final double frostedGlassOpacity;

  /// 信息卡片透明度（范围 0.3–1）。
  final double cardOpacity;

  /// 用户字体配置（自定义导入字体；仅本机显示，不上传）。
  final UserFontConfig fontConfig;

  /// 用户导入的音源配置列表（含启用状态与排序）。
  final List<AudioSourceConfig> sourceConfigs;

  /// JS 源开关（是否允许运行你导入的 .js 音源）。
  ///
  /// v0.11.0 按用户原话改回**默认关闭**："js源是否开启的开关 保持默认关闭，
  /// 要开启 JS 源需要手动打开，我说默认开启的是 JS沙箱"。开的时候会先弹一次
  /// 风险提示（脚本会在沙箱里执行并替你发网络请求）。
  final bool jsSourceAuthorized;

  /// JS 沙箱（执行环境）开关，**默认开启**。
  ///
  /// 与上面的"JS 源开关"是两件事：
  ///   · 沙箱 = 这台设备上有没有一个受控的脚本运行环境；
  ///   · JS 源 = 要不要真的跑你导入的那些脚本。
  /// 关沙箱等于把运行环境整个拆掉（三次确认才允许），关 JS 源只是不跑脚本。
  final bool jsSandboxEnabled;

  /// 音效链配置（节点顺序、开关、参数）。
  ///
  /// 为什么放在设置状态层：规格要求"参数由设置状态层统一管理并持久化，
  /// UI 只经状态层调用"——音效页面不自己存参数，避免关掉页面就丢设置。
  /// 默认值为空链 + 整链旁路（不改原声）。
  final EffectChainSettings effectChain;

  /// 播放增强配置（无缝播放 / 交叉淡变 / ReplayGain）。
  /// 默认全部关闭 = 保持原始播放行为。
  final PlaybackEnhancementConfig playbackEnhancement;

  /// 防烧屏微漂配置（静置防残影；规格十二·补 D11）。
  ///
  /// 默认 **开启**（`enabled = true`）：这是保护屏幕的行为，不是装饰动画，
  /// 因此不跟随动效总开关默认关闭；关掉动效时是否仍漂由
  /// `keepWhenMotionOff` 单独决定（默认仍保留）。
  /// 独立成一块而不是并进 `MotionSettings`：两者的"关闭语义"不同，
  /// 混在一起会导致用户关了动效后要么失去护屏、要么关不干净。
  final BurnInGuardConfig burnInGuard;

  /// 动效与视效设置（级别 / 进度条形态 / 转场 / 反馈开关）。
  /// 持久化在 SettingsKeys.motion；关闭动效不影响播放与页面功能。
  final MotionSettings motion;

  /// 全局字号倍率（0.85–1.3，默认 1.0）。
  ///
  /// 实现方式：应用根把 textScaler 乘上这个倍率（不是改每个 TextStyle），
  /// 所以所有页面/弹窗/列表一起缩放，行为与系统"字体大小"一致。
  final double fontScale;

  /// 全局文字颜色（ARGB；null = 跟随主题 onSurface）。
  ///
  /// v0.14.0（第十四批）：**深色 / 浅色两种模式各存一份字色**——
  /// 之前只有一个全局字色：深色模式选的颜色切到浅色模式后经"反明度"
  /// 变得完全不像所选颜色（用户观感"字没颜色了"），浅色模式下选色
  /// 也看不出效果。现在两种模式互不干扰，各自选择、各自生效。
  final int? fontColorDarkArgb;

  /// 浅色模式下的自定义字色（与深色模式互不影响）。
  final int? fontColorLightArgb;

  SettingsData copyWith({
    BrightnessMode? brightnessMode,
    BackgroundSourceType? backgroundSource,
    int? backgroundSolidColor,
    double? frostedGlassOpacity,
    double? cardOpacity,
    UserFontConfig? fontConfig,
    List<AudioSourceConfig>? sourceConfigs,
    bool? jsSourceAuthorized,
    bool? jsSandboxEnabled,
    EffectChainSettings? effectChain,
    PlaybackEnhancementConfig? playbackEnhancement,
    BurnInGuardConfig? burnInGuard,
    MotionSettings? motion,
    double? fontScale,
    int? fontColorDarkArgb,
    bool clearFontColorDark = false,
    int? fontColorLightArgb,
    bool clearFontColorLight = false,
  }) {
    return SettingsData(
      brightnessMode: brightnessMode ?? this.brightnessMode,
      backgroundSource: backgroundSource ?? this.backgroundSource,
      backgroundSolidColor: backgroundSolidColor ?? this.backgroundSolidColor,
      frostedGlassOpacity: frostedGlassOpacity ?? this.frostedGlassOpacity,
      cardOpacity: cardOpacity ?? this.cardOpacity,
      fontConfig: fontConfig ?? this.fontConfig,
      sourceConfigs: sourceConfigs ?? this.sourceConfigs,
      jsSourceAuthorized: jsSourceAuthorized ?? this.jsSourceAuthorized,
      jsSandboxEnabled: jsSandboxEnabled ?? this.jsSandboxEnabled,
      effectChain: effectChain ?? this.effectChain,
      playbackEnhancement: playbackEnhancement ?? this.playbackEnhancement,
      burnInGuard: burnInGuard ?? this.burnInGuard,
      motion: motion ?? this.motion,
      fontScale: fontScale ?? this.fontScale,
      fontColorDarkArgb: clearFontColorDark
          ? null
          : (fontColorDarkArgb ?? this.fontColorDarkArgb),
      fontColorLightArgb: clearFontColorLight
          ? null
          : (fontColorLightArgb ?? this.fontColorLightArgb),
    );
  }
}

/// 设置控制器（SettingsController；空壳：持久化第四阶段接入，
/// 经取数仓库层读写，禁止页面直查本地存储）。
class SettingsController extends Notifier<SettingsData> {
  @override
  SettingsData build() {
    // TODO(第四阶段)：启动时经取数仓库层从本地读回设置项。
    return const SettingsData();
  }

  /// 改明暗模式（固定顺序：先存本地 → 再更新状态 → 页面随状态刷新）。
  ///
  /// 1.0.6：这个选择以前只活在内存里，重启就回到默认深色 —— 用户反馈
  /// 「选了浅色，重开又是黑的」。现在和 JS 开关一样按字符串落盘，
  /// 键名沿用 `SettingsKeys.brightnessMode`（早已定义，只是没人用）。
  Future<void> changeBrightnessMode(BrightnessMode mode) async {
    if (state.brightnessMode == mode) return;
    final store = SettingsStore.instance;
    if (store.isAttached) {
      try {
        await store.write(SettingsKeys.brightnessMode, mode.name);
      } catch (e) {
        AppLog.w('settings', '明暗模式写入失败（本次仍生效）', detail: '$e');
      }
    }
    state = state.copyWith(brightnessMode: mode);
    AppLog.i('settings', '明暗模式', detail: mode.name);
  }

  /// 启动恢复明暗模式（应用根首帧后调用）。
  ///
  /// 老版本没存过这个键时保持默认（深色），不会把用户的默认偏好改掉；
  /// 存了但解析不出来（例如手改过文件）也回落默认，不崩。
  Future<void> restoreBrightnessMode() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      final raw = await store.read(SettingsKeys.brightnessMode);
      if (raw == null || raw.isEmpty) return;
      final mode = BrightnessMode.values.firstWhere(
        (m) => m.name == raw,
        orElse: () => state.brightnessMode,
      );
      if (mode != state.brightnessMode) {
        state = state.copyWith(brightnessMode: mode);
      }
    } catch (e) {
      AppLog.w('settings', '明暗模式读取失败（回落默认）', detail: '$e');
    }
  }

  /// 改背景来源。
  Future<void> changeBackgroundSource(BackgroundSourceType source) async {
    // TODO(第四阶段)：持久化。
    state = state.copyWith(backgroundSource: source);
  }

  /// 改毛玻璃透明度。
  Future<void> changeFrostedGlassOpacity(double value) async {
    // TODO(第四阶段)：持久化。
    state = state.copyWith(frostedGlassOpacity: value);
  }

  /// 改卡片透明度。
  Future<void> changeCardOpacity(double value) async {
    // TODO(第四阶段)：持久化。
    state = state.copyWith(cardOpacity: value);
  }

  // ── 用户字体（字体管理） ──

  /// 启用/停用一个已导入字体（停用即回到系统默认 + 回退链）。
  Future<void> setFontConfig(UserFontConfig config) async {
    state = state.copyWith(fontConfig: config);
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      await store.writeJson(SettingsKeys.userFontConfig, {
        'use': config.useCustomFont,
        'path': config.customFontFilePath,
        'name': config.customFontName,
        'builtin': config.builtinFamily,
        'invertLightness': config.invertLightness,
        'invertHue': config.invertHue,
        'invertToLyrics': config.invertToLyrics,
      });
    } catch (e) {
      AppLog.w('font', '字体设置保存失败', detail: '$e');
    }
  }

  /// 启动恢复字体设置。
  Future<void> restoreFontConfig() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      final raw = await store.readJson(SettingsKeys.userFontConfig);
      if (raw is! Map) return;
      final path = raw['path'] as String?;
      final builtin = raw['builtin'] as String?;
      state = state.copyWith(
        fontConfig: UserFontConfig(
          useCustomFont: raw['use'] as bool? ?? false,
          customFontFilePath: (path == null || path.isEmpty) ? null : path,
          customFontName: raw['name'] as String?,
          builtinFamily: (builtin == null || builtin.isEmpty) ? null : builtin,
          invertLightness: raw['invertLightness'] as bool? ?? true,
          invertHue: raw['invertHue'] as bool? ?? true,
          invertToLyrics: raw['invertToLyrics'] as bool? ?? true,
        ),
      );
    } catch (e) {
      AppLog.w('font', '字体设置读取失败', detail: '$e');
    }
  }

  // ── 字体显示（全局字号 / 字色；v0.9.5） ──

  /// 全局字号倍率（0.85–1.3）。
  Future<void> setFontScale(double scale) async {
    final v = scale.clamp(0.85, 1.3).toDouble();
    state = state.copyWith(fontScale: v);
    await _persistFontDisplay();
  }

  /// 全局文字颜色（v0.14.0：**按当前明暗模式分别设置**）。
  ///
  /// [dark] = true 写深色模式的字色，false 写浅色模式的字色；
  /// 传 null 回到跟随主题（只清当前模式那一份）。
  Future<void> setFontColor(int? argb, {required bool dark}) async {
    state = state.copyWith(
      fontColorDarkArgb: dark ? argb : null,
      clearFontColorDark: dark && argb == null,
      fontColorLightArgb: dark ? null : argb,
      clearFontColorLight: !dark && argb == null,
    );
    await _persistFontDisplay();
  }

  /// "彩色字体"模式（清空两种模式的固定字色，回到自适应反明度反色相）。
  Future<void> clearFontColors() async {
    state = state.copyWith(
      fontColorDarkArgb: null,
      clearFontColorDark: true,
      fontColorLightArgb: null,
      clearFontColorLight: true,
    );
    await _persistFontDisplay();
  }

  /// 启动恢复字号/字色（v0.14.0：深浅两份 + 兼容旧版单字段）。
  Future<void> restoreFontDisplay() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      final raw = await store.readJson(SettingsKeys.fontDisplay);
      if (raw is! Map) return;
      final scale = raw['scale'];
      // 旧版只有一个全局 'color'：迁移成两种模式各一份（老用户的已有
      // 选择不至于丢）。
      final legacyColor =
          raw['color'] is num ? (raw['color'] as num).toInt() : null;
      final darkColor = raw['colorDark'] is num
          ? (raw['colorDark'] as num).toInt()
          : legacyColor;
      final lightColor = raw['colorLight'] is num
          ? (raw['colorLight'] as num).toInt()
          : legacyColor;
      state = state.copyWith(
        fontScale: scale is num ? scale.toDouble().clamp(0.85, 1.3) : 1.0,
        fontColorDarkArgb: darkColor,
        clearFontColorDark: darkColor == null,
        fontColorLightArgb: lightColor,
        clearFontColorLight: lightColor == null,
      );
    } catch (e) {
      AppLog.w('font', '字体显示设置读取失败', detail: '$e');
    }
  }

  Future<void> _persistFontDisplay() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      await store.writeJson(SettingsKeys.fontDisplay, {
        'scale': state.fontScale,
        'colorDark': state.fontColorDarkArgb,
        'colorLight': state.fontColorLightArgb,
      });
    } catch (e) {
      AppLog.w('font', '字体显示设置保存失败', detail: '$e');
    }
  }

  // ── 动效与视效（本轮整改：真实控件 + 持久化） ──

  /// 启动时读回动效设置（应用根首帧后调用）。
  Future<void> restoreMotion() async {
    final motion = await AppearanceMotionStore.loadMotion();
    state = state.copyWith(motion: motion);
  }

  /// 保存动效设置（整块替换；UI 立即生效，同时异步落盘）。
  Future<void> updateMotion(MotionSettings motion) async {
    state = state.copyWith(motion: motion);
    await AppearanceMotionStore.saveMotion(motion);
  }

  // ── 音源管理（本轮整改：真实导入 / 启停 / 删除 / 排序 + 持久化） ──

  /// 导入音源（由音源管理页构造契约）。
  ///
  /// 说明：这里只做"配置入列 + 落盘"，不做联网校验——不同源的配置结构不同，
  /// 真正的解析与取流在音源解析模块接入后生效；UI 会如实标注这一点。
  Future<AudioSourceConfig> importSource(SourceAccessContract contract) async {
    final config = AudioSourceConfig(
      sourceId: 'src.${DateTime.now().microsecondsSinceEpoch}',
      name: contract.sourceName,
      sourceUrl: contract.sourceUrl,
      kind: contract.kind,
      format: contract.format,
      origin: contract.origin,
      status: SourceStatus.disabled,
      order: state.sourceConfigs.length,
      sandboxAuthorized: contract.kind == SourceKind.jsSandbox,
      contractVersion: contract.contractVersion,
      scriptBody: contract.scriptBody,
      configJson: contract.configJson,
    );
    state = state.copyWith(
      sourceConfigs: <AudioSourceConfig>[...state.sourceConfigs, config],
    );
    await _persistSources();
    return config;
  }

  /// 启用/停用音源。
  Future<void> toggleSource(String sourceId, bool enable) async {
    state = state.copyWith(
      sourceConfigs: [
        for (final s in state.sourceConfigs)
          s.sourceId == sourceId
              ? s.copyWith(
                  status: enable ? SourceStatus.enabled : SourceStatus.disabled)
              : s,
      ],
    );
    await _persistSources();
  }

  /// 删除音源。
  Future<void> removeSource(String sourceId) async {
    state = state.copyWith(
      sourceConfigs:
          state.sourceConfigs.where((s) => s.sourceId != sourceId).toList(),
    );
    await _persistSources();
  }

  /// 音源排序（把某个源移到指定位置）。
  Future<void> reorderSource(String sourceId, int newOrder) async {
    final list = <AudioSourceConfig>[...state.sourceConfigs];
    final current = list.indexWhere((s) => s.sourceId == sourceId);
    if (current < 0) return;
    final target = newOrder.clamp(0, list.length - 1);
    if (target == current) return;
    final moved = list.removeAt(current);
    list.insert(target, moved);
    state = state.copyWith(
      sourceConfigs: [
        for (var i = 0; i < list.length; i++) list[i].copyWith(order: i),
      ],
    );
    await _persistSources();
  }

  Future<void> _persistSources() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      await store.writeJson(SettingsKeys.sourceList, [
        for (final s in state.sourceConfigs)
          {
            'id': s.sourceId,
            'name': s.name,
            'url': s.sourceUrl,
            'kind': s.kind.name,
            'format': s.format.name,
            'origin': s.origin.name,
            'status': s.status.name,
            'order': s.order,
            'sandbox': s.sandboxAuthorized,
            'version': s.contractVersion,
            'script': s.scriptBody,
            'config': s.configJson,
          },
      ]);
    } catch (e) {
      AppLog.w('source', '音源列表保存失败', detail: '$e');
    }
  }

  /// 启动恢复音源列表（坏数据跳过，不整表丢弃）。
  Future<void> restoreSources() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      final raw = await store.readJson(SettingsKeys.sourceList);
      if (raw is! List) return;
      final out = <AudioSourceConfig>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final id = item['id'] as String?;
        final name = item['name'] as String?;
        final url = item['url'] as String?;
        if (id == null || name == null || url == null) continue;
        out.add(AudioSourceConfig(
          sourceId: id,
          name: name,
          sourceUrl: url,
          kind: _enumByName(SourceKind.values, item['kind']) ??
              SourceKind.staticConfig,
          format: _enumByName(SourceFormat.values, item['format']) ??
              SourceFormat.json,
          origin: _enumByName(ImportOrigin.values, item['origin']) ??
              ImportOrigin.remoteUrl,
          status: _enumByName(SourceStatus.values, item['status']) ??
              SourceStatus.disabled,
          order: (item['order'] as num?)?.toInt() ?? out.length,
          sandboxAuthorized: item['sandbox'] as bool? ?? false,
          contractVersion: item['version'] as String?,
          scriptBody: item['script'] as String?,
          configJson: item['config'] is Map
              ? Map<String, Object?>.from(
                  (item['config'] as Map).map((k, v) => MapEntry('$k', v)))
              : null,
        ));
      }
      out.sort((a, b) => a.order.compareTo(b.order));
      state = state.copyWith(sourceConfigs: out);
      await restoreJsAuthorization();
    } catch (e) {
      AppLog.w('source', '音源列表读取失败', detail: '$e');
    }
  }

  static T? _enumByName<T extends Enum>(List<T> values, Object? name) {
    if (name is! String) return null;
    for (final v in values) {
      if (v.name == name) return v;
    }
    return null;
  }

  /// JS 源源级授权：导入/管理 JS 源时单独勾选"已确认该脚本来源可信"。
  /// 仅对 kind == jsSandbox 的源有意义（双重授权之二）。
  Future<void> authorizeSandboxSource(String sourceId, bool authorized) async {
    // TODO(第四阶段)：实现（经取数仓库更新对应 AudioSourceConfig.sandboxAuthorized）。
    throw UnimplementedError('SettingsController.authorizeSandboxSource 尚未实现');
  }

  /// JS 源全局授权开关（默认关闭——安全默认值）。
  ///
  /// 固定顺序：先存本地（SettingsKeys.jsSourceAuthorized）→ 再更新状态。
  /// **二次确认由页面层负责**：设置页在用户"打开"开关时先弹风险提示对话框
  /// （见 功能模块/设置/JS源授权对话框.dart），确认后才调用本方法；
  /// 本方法只做"持久化 + 更新状态"，不再重复弹窗，避免多处实现文案不一致。
  ///
  /// 关闭动作即时生效：实现后须同时通知取数仓库层 unload 全部运行中的 JS 沙箱，
  /// 保证"关掉开关 = 立刻停止执行任何用户脚本"。
  Future<void> setJsSourceAuthorized(bool authorized) async {
    state = state.copyWith(jsSourceAuthorized: authorized);
    final store = SettingsStore.instance;
    if (store.isAttached) {
      await store.write(SettingsKeys.jsSourceAuthorized, authorized ? '1' : '0');
    }
    AppLog.i('source', 'JS 源全局开关', detail: authorized ? '开启' : '关闭');
  }

  /// 启动恢复 JS 开关。
  ///
  /// v0.11.0：
  ///   · **JS 源**没有历史值时按"关闭"处理（用户要求默认关，要手动开）；
  ///   · **JS 沙箱**没有历史值时按"开启"处理（用户要求默认开）。
  Future<void> restoreJsAuthorization() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      final raw = await store.read(SettingsKeys.jsSourceAuthorized);
      final enabled = raw == '1';
      final rawSandbox = await store.read(SettingsKeys.jsSandbox);
      final sandbox = rawSandbox == null ? true : rawSandbox == '1';
      if (state.jsSourceAuthorized != enabled ||
          state.jsSandboxEnabled != sandbox) {
        state = state.copyWith(
          jsSourceAuthorized: enabled,
          jsSandboxEnabled: sandbox,
        );
      }
    } catch (e) {
      AppLog.w('source', 'JS 开关读取失败', detail: '$e');
    }
  }

  /// JS 沙箱（运行环境）开关。关闭前由页面层做三次确认。
  Future<void> setJsSandboxEnabled(bool enabled) async {
    state = state.copyWith(jsSandboxEnabled: enabled);
    final store = SettingsStore.instance;
    if (store.isAttached) {
      await store.write(SettingsKeys.jsSandbox, enabled ? '1' : '0');
    }
    AppLog.i('source', 'JS 沙箱开关', detail: enabled ? '开启' : '关闭');
  }

  // ── 音效链（结构先定；DSP 算法本阶段不实现） ──

  /// 保存整条音效链配置（节点顺序/开关/参数）。
  ///
  /// 固定顺序：先存本地（音效参数键）→ 再更新状态 → 页面随刷。
  /// 调参影响：写这里会直接改变播放时的音效链（实装后），且重启保留。
  Future<void> updateEffectChain(EffectChainSettings chain) async {
    // TODO(第四阶段)：实现持久化；节点实例重建在播放器状态层接内核时完成。
    state = state.copyWith(effectChain: chain);
  }

  /// 整链旁路开关（最常用的"一键关音效"）。
  Future<void> setEffectChainBypassed(bool bypassed) async {
    // TODO(第四阶段)：持久化（复用 updateEffectChain 的写入路径）。
    state = state.copyWith(
      effectChain: state.effectChain.copyWith(bypassed: bypassed),
    );
  }

  // ── 播放增强（无缝/交叉淡变/ReplayGain；结构先定） ──

  /// 保存播放增强配置（整块替换；调用方用 copyWith 只改需要的字段）。
  Future<void> updatePlaybackEnhancement(
    PlaybackEnhancementConfig config,
  ) async {
    // TODO(第四阶段)：实现持久化。
    state = state.copyWith(playbackEnhancement: config);
  }

  // ── 防烧屏（静置微漂；结构先定，动画在 UI 适配阶段实现） ──

  /// 保存防烧屏配置（整块替换；写入前自动 [BurnInGuardConfig.sanitized] 夹紧）。
  ///
  /// 固定顺序：先存本地（SettingsKeys.burnInGuard）→ 再更新状态 → 页面随刷。
  /// 调参影响：写这里会直接影响首页/播放页/歌词页常驻元素的微漂（实装后），
  /// 且重启保留；**不会**影响列表滚动内容（滚动内容不参与漂移）。
  Future<void> updateBurnInGuard(BurnInGuardConfig config) async {
    // TODO(第四阶段)：先经 取数仓库.设置 写入本地，成功后再更新状态。
    state = state.copyWith(burnInGuard: config.sanitized());
  }

  /// 防烧屏总开关（默认开启）。
  ///
  /// 关闭即"完全不漂"：实现时须同时通知渲染层停止微漂计时器，
  /// 避免"关掉开关仍在后台跑动画"（多耗电且难排查）。
  Future<void> setBurnInGuardEnabled(bool enabled) async {
    await updateBurnInGuard(state.burnInGuard.copyWith(enabled: enabled));
  }

  /// 动效总开关关闭时，是否仍保留防烧屏微漂（默认保留）。
  Future<void> setBurnInKeepWhenMotionOff(bool keep) async {
    await updateBurnInGuard(
      state.burnInGuard.copyWith(keepWhenMotionOff: keep),
    );
  }

  // ── 字体管理（入口位置先定；导入功能后续阶段） ──

  /// 启用用户导入字体。
  Future<void> enableCustomFont(String fontFilePath, String name) async {
    // TODO(后续阶段)：实现。
    throw UnimplementedError('SettingsController.enableCustomFont 尚未实现');
  }

  /// 停用自定义字体，回到默认回退链。
  Future<void> disableCustomFont() async {
    // TODO(后续阶段)：实现。
    throw UnimplementedError('SettingsController.disableCustomFont 尚未实现');
  }
}

/// 明暗模式 Provider（应用根唯一读取点）。
final brightnessModeProvider = Provider<BrightnessMode>((ref) {
  return ref.watch(settingsProvider).brightnessMode;
});

/// 设置状态 Provider（全 App 唯一）。
final settingsProvider =
    NotifierProvider<SettingsController, SettingsData>(SettingsController.new);

// 说明：第四阶段接入持久化时，在本文件经 DataRepository（数据层/取数仓库/取数仓库.dart）
// 读写设置项与音源配置；当前 import 留待届时加入，避免阶段一出现未使用导入。
