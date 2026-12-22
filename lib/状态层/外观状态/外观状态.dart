// 状态层：外观状态（质感 / 配色方案 / 背景图 / 动态取色 / 光斑，全 App 唯一）。
//
// 规格十二·补 B、F2：
//   - 质感皮肤与参数、色轮取色结果、命名配色方案、背景图、动态取色共享数据源；
//   - 中间层光斑：不透明度 > 30% 时才显示（条件判断在模型里，状态层只算布局）。
//
// 本阶段：所有"文件/取色/持久化"动作标 TODO（经取数仓库层），
// 内存态可改，保证 UI 适配阶段能先把界面接上。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/工具/动态取色.dart';
import '../../核心层/本地存储/设置存储.dart';
import '../../数据层/数据模型/外观自定义模型.dart';
import '../../数据层/数据模型/动效视效模型.dart';
import '../../数据层/取数仓库/外观动效持久化.dart';
import '../../数据层/取数仓库/外观资源仓库.dart';
import '../取色状态/取色状态.dart';
import '../../共用组件/毛玻璃控制.dart';
import '../播放器状态/播放器状态.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 外观状态数据（AppearanceStateData）。
class AppearanceStateData {
  const AppearanceStateData({
    required this.settings,
    required this.spotConfig,
    required this.spots,
    required this.frostedGlassOpacity,
    this.colorWheelDraft = const ColorWheelDraft(),
  });

  /// 外观设置（质感、方案、背景图、动态取色）。
  final AppearanceSettings settings;

  /// 光斑参数。
  final AmbientSpotConfig spotConfig;

  /// 已生成的光斑布局（随参数/取色变化重算，不在渲染层随机）。
  final List<AmbientSpot> spots;

  /// 中间层当前不透明度（来自设置状态；光斑是否显示由它决定）。
  final double frostedGlassOpacity;

  /// 色轮选色草稿（预览态；规格 B2。**不落盘**，确认后走正式保存路径）。
  final ColorWheelDraft colorWheelDraft;

  /// 当前是否应该渲染光斑（同时满足：用户开启 && 不透明度 > 阈值）。
  bool get shouldRenderSpots => spotConfig.shouldRender(frostedGlassOpacity);

  /// 内置方案 + 用户方案。
  List<SkinPreset> get allPresets =>
      <SkinPreset>[...SkinPresetBuiltIns.all, ...settings.userPresets];

  /// 当前生效方案（无匹配返回 null，表示用主题默认）。
  SkinPreset? get activePreset {
    final id = settings.activePresetId;
    if (id == null) return null;
    for (final preset in allPresets) {
      if (preset.presetId == id) return preset;
    }
    return null;
  }

  AppearanceStateData copyWith({
    AppearanceSettings? settings,
    AmbientSpotConfig? spotConfig,
    List<AmbientSpot>? spots,
    double? frostedGlassOpacity,
    ColorWheelDraft? colorWheelDraft,
    bool clearColorWheelDraft = false,
  }) {
    return AppearanceStateData(
      settings: settings ?? this.settings,
      spotConfig: spotConfig ?? this.spotConfig,
      spots: spots ?? this.spots,
      frostedGlassOpacity: frostedGlassOpacity ?? this.frostedGlassOpacity,
      colorWheelDraft:
          clearColorWheelDraft ? const ColorWheelDraft() : (colorWheelDraft ?? this.colorWheelDraft),
    );
  }
}

/// 外观控制器（AppearanceController；空壳）。
class AppearanceController extends Notifier<AppearanceStateData> {
  @override
  AppearanceStateData build() {
    // ── 动态取色：每首歌都要用自己封面的颜色 ──
    // 之前 refreshPalette/rebuildSpots 没有任何调用点，dynamicPalette 永远是 null，
    // 于是光斑/背景色调停在初始化那一次（用户看到的"只生效一次、换歌不再取色"）。
    // 现在直接监听全局强调色：换歌 → accentColorProvider 重算 → 这里同步重建调色板与光斑。
    ref.listen<AsyncValue<Color?>>(accentColorProvider, (previous, next) {
      final color = next.valueOrNull;
      if (color == null) return;
      if (previous?.valueOrNull == color) return;
      _syncAccent(color);
    });

    const settings = AppearanceSettings();
    const spotConfig = AmbientSpotConfig();
    // build 返回后再同步一次已算好的强调色（首次进入时 accent 可能已在缓存里）。
    Future.microtask(() {
      final color = ref.read(accentColorProvider).valueOrNull;
      if (color != null) _syncAccent(color);
    });
    return AppearanceStateData(
      settings: settings,
      spotConfig: spotConfig,
      // 初始无动态取色 → 用中性色占位生成布局（保证结构完整、可测试）。
      spots: AmbientSpotLayout.build(spotConfig, null),
      // 中间层透明度：与 settings.ambientOpacity 同源（默认 0.5）。
      frostedGlassOpacity: settings.ambientOpacity,
    );
  }

  /// 把封面强调色灌进调色板并重算光斑（不写盘：调色板是歌曲级临时态）。
  void _syncAccent(Color color) {
    final currentArgb = state.settings.dynamicPalette?.primaryColor;
    if (currentArgb == color.toARGB32()) return;
    final isDark = WidgetsBinding.instance.platformDispatcher.platformBrightness ==
        Brightness.dark;
    final hsl = HSLColor.fromColor(color);
    final secondary = hsl
        .withHue((hsl.hue + 28) % 360)
        .withLightness(
            (hsl.lightness + (isDark ? 0.08 : -0.06)).clamp(0.2, 0.85))
        .toColor();
    final palette = DynamicPalette(
      primaryColor: color.toARGB32(),
      secondaryColor: secondary.toARGB32(),
      surfaceTint: color.toARGB32(),
      brightnessModeIsDark: isDark,
      extractedAt: DateTime.now(),
      sourceSongId: ref.read(playerStateProvider).currentSong?.songId,
    );
    state = state.copyWith(
      settings: state.settings.copyWith(dynamicPalette: palette),
      spots: AmbientSpotLayout.build(state.spotConfig, palette),
    );
  }

  /// 启动时读回外观设置（应用根首帧后调用；坏数据回落默认值）。
  Future<void> restore() async {
    final settings = await AppearanceMotionStore.loadAppearance();
    state = state.copyWith(
      settings: settings,
      spotConfig: state.spotConfig.copyWith(enabled: settings.ambientSpotsEnabled),
      spots: AmbientSpotLayout.build(state.spotConfig, settings.dynamicPalette),
      frostedGlassOpacity: settings.ambientOpacity,
    );
  }

  Future<void> _persist() => AppearanceMotionStore.saveAppearance(state.settings);

  /// 切换质感类型。
  ///
  /// 参数 [kind]：目标质感；切换后会把"当前质感用不到的参数"归零（避免残留影响）。
  Future<void> setTexture(TextureKind kind) async {
    final normalized = state.settings.textureParams.normalizedFor(kind);
    state = state.copyWith(
      settings: state.settings.copyWith(
        texture: kind,
        textureParams: normalized,
      ),
    );
    await _persist();
  }

  /// 修改质感参数（模糊度/颗粒/折射等）。
  Future<void> setTextureParams(TextureParams params) async {
    state = state.copyWith(
      settings: state.settings.copyWith(textureParams: params),
    );
    await _persist();
  }

  /// 背景图总开关（关掉后回到中性底 + 取色渐变，图片仍保留）。
  Future<void> setBackgroundImageEnabled(bool enabled) async {
    state = state.copyWith(
      settings: state.settings.copyWith(backgroundImageEnabled: enabled),
    );
    await _persist();
  }

  /// 中间层透明度（0–1）。同时同步给光斑层判断（>0.3 才显示光斑）。
  Future<void> setAmbientOpacity(double value) async {
    final v = value.clamp(0.0, 1.0).toDouble();
    state = state.copyWith(
      settings: state.settings.copyWith(ambientOpacity: v),
      frostedGlassOpacity: v,
    );
    await _persist();
  }

  /// 卡片 / 按钮 / 弹窗层透明度（0.30–1）。
  ///
  /// v0.16.3：下限从 0.55 下调到 0.30（与滑块 玻璃质感 的 clamp 保持一致），
  /// 否则拖到 30% 会被这里弹回 55%，表现为"最低只能调到 55%"。
  Future<void> setCardOpacity(double value) async {
    final v = value.clamp(0.30, 1.0).toDouble();
    state = state.copyWith(
      settings: state.settings.copyWith(cardOpacity: v),
    );
    await _persist();
  }

  /// 卡片层自选底色（传 null 恢复"跟随主题"）。
  Future<void> setCardColor(int? argb) async {
    state = state.copyWith(
      settings: argb == null
          ? state.settings.copyWith(clearCardColor: true)
          : state.settings.copyWith(cardColorArgb: argb),
    );
    await _persist();
  }

  /// 左上角染色强度（0–1）。
  ///
  /// v0.16.5：拖动时每次 onChanged 都等一次磁盘写入，滑条会周期性"卡一下"。
  /// 这里改为立即更新内存、落盘做 220ms 防抖，手感连续。
  Timer? _tintPersistTimer;

  Future<void> setTintCornerStrength(double value) async {
    final v = value.clamp(0.0, 1.0).toDouble();
    state = state.copyWith(
      settings: state.settings.copyWith(tintCornerStrength: v),
    );
    _tintPersistTimer?.cancel();
    _tintPersistTimer = Timer(const Duration(milliseconds: 220), () {
      unawaited(_persist());
    });
  }

  /// 中间层光斑风格（柔和光斑 / 极光 / 光环 / 聚光 / 散景）。
  Future<void> setAmbientSpotStyle(AmbientSpotStyle style) async {
    state = state.copyWith(
      settings: state.settings.copyWith(ambientSpotStyle: style),
    );
    await _persist();
  }

  /// 背景底色来源（跟随封面 / 中性 / 自定义）。
  /// 底部标签卡真模糊开关（关掉 = 纯色卡）。
  Future<void> setGlassBlurEnabled(bool value) async {
    state = state.copyWith(
      settings: state.settings.copyWith(glassBlurEnabled: value),
    );
    // 手动开/关之后重新试一次真模糊（把自动降档清零，否则降完就回不去了）。
    GlassBlurController.instance.resetLevel();
    await _persist();
  }

  /// 氛围粒子总开关（关闭 = 不渲染 + 不跑 Ticker，省电）。
  Future<void> setParticlesEnabled(bool value) async {
    state = state.copyWith(
      settings: state.settings.copyWith(particlesEnabled: value),
    );
    await _persist();
  }

  /// 粒子密度档位（轻盈 / 标准 / 丰富）。
  Future<void> setParticleDensity(ParticleDensity density) async {
    state = state.copyWith(
      settings: state.settings.copyWith(particleDensity: density),
    );
    await _persist();
  }

  /// 封面氛围取色强度（关闭 / 50% / 100%）。
  ///
  /// 只管氛围层；不动导航/按钮强调色/EQ 状态色。
  Future<void> setCoverPaletteMode(CoverPaletteMode mode) async {
    state = state.copyWith(
      settings: state.settings.copyWith(coverPaletteMode: mode),
    );
    await _persist();
  }

  Future<void> setBackgroundColorMode(BackgroundColorMode mode) async {
    state = state.copyWith(
      settings: state.settings.copyWith(backgroundColorMode: mode),
    );
    await _persist();
  }

  /// 自定义背景底色。
  Future<void> setBackgroundColor(int argb) async {
    state = state.copyWith(
      settings: state.settings.copyWith(
        backgroundColorMode: BackgroundColorMode.custom,
        backgroundColorArgb: argb,
      ),
    );
    await _persist();
  }

  /// 应用一个配色方案（内置或用户方案）。
  Future<void> applyPreset(SkinPreset preset) async {
    state = state.copyWith(
      settings: state.settings.copyWith(activePresetId: preset.presetId),
    );
    await _persist();
  }

  /// 保存当前配色为新的命名方案。
  ///
  /// 参数 [name]：方案名；参数 [colors]：从色轮/取色结果得到的 6 个颜色。
  /// 上限 **10 套**（规格 B3）：超出时抛 StateError，UI 捕获后提示用户先删除旧方案
  /// （不静默丢弃，也不挤掉最早的一套——用户数据不能被悄悄覆盖）。
  Future<SkinPreset> savePreset({
    required String name,
    required int primaryColor,
    required int backgroundColor,
    required int textColor,
    required int accentColor,
    required int cardColor,
    required int dividerColor,
  }) async {
    if (state.settings.userPresets.length >= AppearanceLimits.maxUserSkinPresets) {
      throw StateError(
        t('配色方案最多保存 {0} 套，请先删除旧方案')
            .replaceAll('{0}', '${AppearanceLimits.maxUserSkinPresets}'),
      );
    }
    final preset = SkinPreset(
      presetId: 'user.${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      primaryColor: primaryColor,
      backgroundColor: backgroundColor,
      textColor: textColor,
      accentColor: accentColor,
      cardColor: cardColor,
      dividerColor: dividerColor,
      createdAt: DateTime.now(),
    );
    state = state.copyWith(
      settings: state.settings.copyWith(
        userPresets: <SkinPreset>[...state.settings.userPresets, preset],
        activePresetId: preset.presetId,
      ),
    );
    await _persist();
    return preset;
  }

  /// 删除用户方案（内置方案不在 userPresets 中，天然不可删）。
  Future<void> deletePreset(String presetId) async {
    final remaining = state.settings.userPresets
        .where((p) => p.presetId != presetId)
        .toList();
    final wasActive = state.settings.activePresetId == presetId;
    state = state.copyWith(
      settings: state.settings.copyWith(
        userPresets: remaining,
        clearActivePreset: wasActive,
      ),
    );
    await _persist();
  }

  /// 添加一张背景图（文件已由系统选择器复制到应用私有目录）。
  ///
  /// 参数 [sourcePath]：本机图片路径。
  /// 上限 **8 张**（规格 B4）：超出时抛 StateError，UI 提示先删除旧图。
  Future<BackgroundImageItem> addBackgroundImage(String sourcePath) async {
    if (state.settings.backgroundImages.length >=
        AppearanceLimits.maxBackgroundImages) {
      throw StateError(
        t('背景图最多保存 {0} 张，请先删除旧图')
            .replaceAll('{0}', '${AppearanceLimits.maxBackgroundImages}'),
      );
    }
    final item = BackgroundImageItem(
      imageId: 'bg.${DateTime.now().microsecondsSinceEpoch}',
      filePath: sourcePath,
      addedAt: DateTime.now(),
    );
    state = state.copyWith(
      settings: state.settings.copyWith(
        backgroundImages: <BackgroundImageItem>[
          ...state.settings.backgroundImages,
          item,
        ],
        activeBackgroundImageId: item.imageId,
      ),
    );
    await _persist();
    return item;
  }

  /// 设置背景图自动轮换（规格 B4：用户自己设置是否轮换及轮换间隔）。
  Future<void> setBackgroundRotation({
    bool? enabled,
    int? intervalHours,
  }) async {
    state = state.copyWith(
      settings: state.settings.copyWith(
        backgroundRotation: state.settings.backgroundRotation
            .copyWith(enabled: enabled, intervalHours: intervalHours),
      ),
    );
  }

  /// 色轮预览草稿（规格 B2：选色后可先预览再保存；预览态不落盘）。
  Future<void> previewColorWheelDraft(int colorArgb) async {
    state = state.copyWith(
      colorWheelDraft: ColorWheelDraft(
        selectedColorArgb: colorArgb,
        previewing: true,
      ),
    );
    // TODO(UI适配阶段)：渲染层读取 colorWheelDraft 试挂颜色（仅显示）。
  }

  /// 确认/取消预览（取消即清空草稿，不产生任何写入）。
  Future<void> clearColorWheelDraft() async {
    state = state.copyWith(clearColorWheelDraft: true);
  }

  /// 删除背景图（同时删文件，经取数仓库）。
  ///
  /// 内置图（v0.11.0）**拒绝删除**：它随包发布、不在用户列表里，
  /// 删了下次启动又会回来，不如明确拒绝并提示，避免"删了又出现"的诡异感。
  Future<void> removeBackgroundImage(String imageId) async {
    if (BuiltInBackgrounds.byId(imageId) != null) {
      throw StateError(t('内置背景图不能删除（它不占你的 8 个位置）'));
    }
    final remaining = state.settings.backgroundImages
        .where((i) => i.imageId != imageId)
        .toList();
    final wasActive = state.settings.activeBackgroundImageId == imageId;
    state = state.copyWith(
      settings: state.settings.copyWith(
        backgroundImages: remaining,
        clearActiveImage: wasActive,
      ),
    );
    await _persist();
  }

  /// 选择作为背景的图片。
  Future<void> setActiveBackgroundImage(String imageId) async {
    state = state.copyWith(
      settings: state.settings.copyWith(activeBackgroundImageId: imageId),
    );
    await _persist();
  }

  /// 重新为当前歌曲取色（换歌/切明暗模式时调用）。
  ///
  /// 参数 [songId]/[coverUri]/[isDark]：见 AppearanceRepository.extractPalette。
  Future<void> refreshPalette({
    required String? songId,
    required String? coverUri,
    required bool isDark,
  }) async {
    // 取色走 核心层/工具/动态取色.dart（纯 Dart 解码 + 对比度夹紧），
    // 结果同时喂给卡片左上角染色与中间层光斑——全 App 共用这一份。
    final primary = await DominantColor.fromFile(coverUri);
    if (primary == null) return;
    _syncAccent(primary);
  }

  /// 是否把动态取色用于卡片染色。
  Future<void> setUseDynamicTint(bool value) async {
    state = state.copyWith(
      settings: state.settings.copyWith(useDynamicTintOnCard: value),
    );
    await _persist();
  }

  /// 中间层光斑总开关（还受毛玻璃透明度 >30% 条件约束）。
  Future<void> setAmbientSpotsEnabled(bool enabled) async {
    state = state.copyWith(
      settings: state.settings.copyWith(ambientSpotsEnabled: enabled),
      spotConfig: state.spotConfig.copyWith(enabled: enabled),
      spots: AmbientSpotLayout.build(
        state.spotConfig.copyWith(enabled: enabled),
        state.settings.dynamicPalette,
      ),
    );
    await _persist();
  }

  /// 光斑强弱（0.04–0.5）：直接改光斑层的最大不透明度。
  Future<void> setAmbientSpotStrength(double value) async {
    state = state.copyWith(
      settings: state.settings
          .copyWith(ambientSpotStrength: value.clamp(0.04, 0.5)),
    );
    await _persist();
  }

  /// 光斑一轮漂移时长（秒）：用户说的"刷新时间"。
  Future<void> setAmbientSpotPeriod(int seconds) async {
    state = state.copyWith(
      settings: state.settings
          .copyWith(ambientSpotPeriodSeconds: seconds.clamp(8, 120)),
    );
    await _persist();
  }

  /// 光斑覆盖范围倍率（0.5–1.8）。
  Future<void> setAmbientSpotScale(double scale) async {
    state = state.copyWith(
      settings:
          state.settings.copyWith(ambientSpotScale: scale.clamp(0.5, 1.8)),
    );
    await _persist();
  }

  /// 手动指定全局主色（色轮选色/应用配色方案）：立即全 App 生效并持久化。
  ///
  /// 同时把"主色来源"切成固定主色——否则下次启动又被"跟随封面"覆盖，
  /// 用户会觉得"选了也没记住"。
  Future<void> applyManualAccent(Color color) async {
    ref.read(manualAccentProvider.notifier).state = color;
    final store = SettingsStore.instance;
    if (store.isAttached) {
      await store.write(SettingsKeys.manualAccent, color.toARGB32().toString());
      await store.write(SettingsKeys.accentFollowCover, '0');
    }
  }

  /// 取消手动主色，回到"跟随封面取色"。
  Future<void> clearManualAccent() async {
    ref.read(manualAccentProvider.notifier).state = null;
    final store = SettingsStore.instance;
    if (store.isAttached) {
      await store.write(SettingsKeys.manualAccent, '');
      await store.write(SettingsKeys.accentFollowCover, '1');
    }
  }

  /// 当前主色是否跟随封面（外观页分段控件用）。
  bool get followCoverAccent =>
      ref.read(manualAccentProvider) == null;

  /// 更新光斑参数（并重算布局）。
  Future<void> setSpotConfig(AmbientSpotConfig config) async {
    state = state.copyWith(
      spotConfig: config,
      spots: AmbientSpotLayout.build(config, state.settings.dynamicPalette),
    );
  }

  /// 重算光斑布局（取色变化后调用，保证颜色跟着封面走）。
  void rebuildSpots() {
    state = state.copyWith(
      spots: AmbientSpotLayout.build(
        state.spotConfig,
        state.settings.dynamicPalette,
      ),
    );
  }

  /// 同步中间层当前不透明度（设置状态变更时由页面/应用根调用）。
  ///
  /// 用途：光斑是否显示取决于该值（> 30% 才显示），
  /// 不把"是否显示"的判断散落到各个页面。
  void syncFrostedOpacity(double opacity) {
    if ((state.frostedGlassOpacity - opacity).abs() < 0.0001) return;
    state = state.copyWith(frostedGlassOpacity: opacity);
  }
}

/// 外观状态 Provider（全 App 唯一）。
final appearanceStateProvider =
    NotifierProvider<AppearanceController, AppearanceStateData>(
        AppearanceController.new);
