// 数据层/取数仓库：外观与动效设置持久化。
//
// 只被状态层调用（页面不直接读写设置文件）。存储键见 SettingsKeys.motion /
// SettingsKeys.appearance / SettingsKeys.skinPresets / SettingsKeys.backgroundImages。
//
// 坏数据一律回落默认值，不抛出：设置文件旧版本/手改出错时 App 仍能启动。

import '../../核心层/本地存储/设置存储.dart';
import '../数据模型/动效视效模型.dart';
import '../数据模型/外观自定义模型.dart';
import '../../核心层/多语言/多语言服务.dart';

class AppearanceMotionStore {
  const AppearanceMotionStore._();

  // ── 动效与视效 ──

  static Future<MotionSettings> loadMotion() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return const MotionSettings();
    try {
      final raw = await store.readJson(SettingsKeys.motion);
      if (raw is! Map) return const MotionSettings();
      return motionFromJson(raw.cast<String, Object?>());
    } catch (_) {
      return const MotionSettings();
    }
  }

  static Future<void> saveMotion(MotionSettings motion) async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    await store.writeJson(SettingsKeys.motion, motionToJson(motion));
  }

  static Map<String, Object?> motionToJson(MotionSettings m) => {
        'level': m.level.name,
        'progressStyle': m.progressStyle.name,
        'pageTransition': m.pageTransition.name,
        'buttonFeedback': m.buttonFeedback,
        'heartPop': m.heartPop,
        'listStagger': m.listStagger,
        'deleteSlide': m.deleteSlide,
        'skeletonShimmer': m.skeletonShimmer,
        'coverBreathing': m.coverBreathing,
        'sharedElementTransitions': m.sharedElementTransitions,
        'speed': m.progressParams.speed,
        'amplitude': m.progressParams.amplitude,
        'density': m.progressParams.density,
        'lineWidth': m.progressParams.lineWidth,
      };

  static MotionSettings motionFromJson(Map<String, Object?> json) {
    T byName<T extends Enum>(List<T> values, Object? raw, T fallback) {
      final name = raw?.toString();
      for (final v in values) {
        if (v.name == name) return v;
      }
      return fallback;
    }

    bool flag(String key, bool fallback) =>
        json[key] is bool ? json[key]! as bool : fallback;

    double num_(String key, double fallback) =>
        json[key] is num ? (json[key]! as num).toDouble() : fallback;

    return MotionSettings(
      level: byName(MotionLevel.values, json['level'], MotionLevel.full),
      progressStyle: byName(ProgressBarStyle.values, json['progressStyle'],
          ProgressBarStyle.smoothSlider),
      pageTransition: byName(PageTransitionKind.values, json['pageTransition'],
          PageTransitionKind.platform),
      buttonFeedback: flag('buttonFeedback', true),
      heartPop: flag('heartPop', true),
      listStagger: flag('listStagger', true),
      deleteSlide: flag('deleteSlide', true),
      skeletonShimmer: flag('skeletonShimmer', true),
      coverBreathing: flag('coverBreathing', true),
      sharedElementTransitions: flag('sharedElementTransitions', true),
      progressParams: ProgressStyleParams(
        speed: num_('speed', 1.0).clamp(0.25, 3.0),
        amplitude: num_('amplitude', 1.0).clamp(0.25, 3.0),
        density: num_('density', 1.0).clamp(0.25, 3.0),
        lineWidth: num_('lineWidth', 4.0).clamp(2, 6),
      ),
    );
  }

  // ── 外观自定义 ──

  static Future<AppearanceSettings> loadAppearance() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return const AppearanceSettings();
    try {
      final raw = await store.readJson(SettingsKeys.appearance);
      final presetsRaw = await store.readJson(SettingsKeys.skinPresets);
      final imagesRaw = await store.readJson(SettingsKeys.backgroundImages);
      final map = raw is Map ? raw.cast<String, Object?>() : const <String, Object?>{};
      return appearanceFromJson(
        map,
        presets: presetsRaw is List ? presetsRaw : const [],
        images: imagesRaw is List ? imagesRaw : const [],
      );
    } catch (_) {
      return const AppearanceSettings();
    }
  }

  static Future<void> saveAppearance(AppearanceSettings s) async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    await store.writeJson(SettingsKeys.appearance, {
      'texture': s.texture.name,
      'useDynamicTint': s.useDynamicTintOnCard,
      'ambientSpotsEnabled': s.ambientSpotsEnabled,
      'activePresetId': s.activePresetId,
      'activeBackgroundImageId': s.activeBackgroundImageId,
      'backgroundImageEnabled': s.backgroundImageEnabled,
      'tintCornerStrength': s.tintCornerStrength,
      'ambientSpotStyle': s.ambientSpotStyle.name,
      'ambientSpotStrength': s.ambientSpotStrength,
      'ambientSpotPeriodSeconds': s.ambientSpotPeriodSeconds,
      'ambientSpotScale': s.ambientSpotScale,
      'ambientOpacity': s.ambientOpacity,
      'cardOpacity': s.cardOpacity,
      'cardColorArgb': s.cardColorArgb,
      'glassBlurEnabled': s.glassBlurEnabled,
      'particlesEnabled': s.particlesEnabled,
      'particleDensity': s.particleDensity.name,
      'coverPaletteMode': s.coverPaletteMode.name,
      'backgroundColorMode': s.backgroundColorMode.name,
      'backgroundColorArgb': s.backgroundColorArgb,
      'blurSigma': s.textureParams.blurSigma,
      'grainIntensity': s.textureParams.grainIntensity,
      'refractionStrength': s.textureParams.refractionStrength,
      'specularOpacity': s.textureParams.specularOpacity,
      'tintOpacity': s.textureParams.tintOpacity,
      'grainDirection': s.textureParams.grainDirection,
    });
    await store.writeJson(SettingsKeys.skinPresets, [
      for (final p in s.userPresets)
        {
          'id': p.presetId,
          'name': p.name,
          'primary': p.primaryColor,
          'background': p.backgroundColor,
          'text': p.textColor,
          'accent': p.accentColor,
          'card': p.cardColor,
          'divider': p.dividerColor,
          'createdAt': p.createdAt?.toIso8601String(),
        },
    ]);
    await store.writeJson(SettingsKeys.backgroundImages, [
      for (final i in s.backgroundImages)
        {
          'id': i.imageId,
          'path': i.filePath,
          'addedAt': i.addedAt.toIso8601String(),
          'name': i.displayName,
          'blur': i.blurForText,
        },
    ]);
  }

  static CoverPaletteMode _coverPaletteMode(Object? raw) {
    return CoverPaletteMode.fromCode(raw?.toString());
  }

  static BackgroundColorMode _backgroundColorMode(Object? raw) {
    for (final v in BackgroundColorMode.values) {
      if (v.name == raw) return v;
    }
    return BackgroundColorMode.followCover;
  }

  static AppearanceSettings appearanceFromJson(
    Map<String, Object?> json, {
    required List<Object?> presets,
    required List<Object?> images,
  }) {
    // 旧材质名（liquidGlass / paper）在这里做显式迁移，不会静默回落默认值。
    final texture = textureKindFromName(json['texture']?.toString());
    AmbientSpotStyle spotStyle = AmbientSpotStyle.softBlobs;
    final rawSpotStyle = json['ambientSpotStyle']?.toString();
    for (final v in AmbientSpotStyle.values) {
      if (v.name == rawSpotStyle) spotStyle = v;
    }
    // v0.18.12：极光（aurora）已按用户要求移除——旧配置选过它的用户
    // 平滑回落到柔和光斑（默认可用光效），不白屏、不崩。
    if (rawSpotStyle == 'aurora') spotStyle = AmbientSpotStyle.softBlobs;
    double num_(String key, double fallback) =>
        json[key] is num ? (json[key]! as num).toDouble() : fallback;

    final userPresets = <SkinPreset>[];
    for (final raw in presets) {
      if (raw is! Map) continue;
      final m = raw.cast<String, Object?>();
      int color(String key, int fallback) =>
          m[key] is num ? (m[key]! as num).toInt() : fallback;
      userPresets.add(SkinPreset(
        presetId: m['id']?.toString() ?? 'user.${m.hashCode}',
        name: m['name']?.toString() ?? t('未命名方案'),
        primaryColor: color('primary', 0xFF5B7C99),
        backgroundColor: color('background', 0xFFF7F5F2),
        textColor: color('text', 0xFF1A1C1E),
        accentColor: color('accent', 0xFF5B7C99),
        cardColor: color('card', 0xFFFFFEFC),
        dividerColor: color('divider', 0x1F000000),
        createdAt: DateTime.tryParse(m['createdAt']?.toString() ?? ''),
      ));
    }

    final backgrounds = <BackgroundImageItem>[];
    for (final raw in images) {
      if (raw is! Map) continue;
      final m = raw.cast<String, Object?>();
      final path = m['path']?.toString();
      if (path == null || path.isEmpty) continue;
      backgrounds.add(BackgroundImageItem(
        imageId: m['id']?.toString() ?? path,
        filePath: path,
        addedAt: DateTime.tryParse(m['addedAt']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        displayName: m['name']?.toString(),
        blurForText: m['blur'] is num ? (m['blur']! as num).toDouble() : 0,
      ));
    }

    return AppearanceSettings(
      texture: texture,
      textureParams: TextureParams(
        blurSigma: num_('blurSigma', 18),
        grainIntensity: num_('grainIntensity', 0.25),
        refractionStrength: num_('refractionStrength', 0.35),
        specularOpacity: num_('specularOpacity', 0.12),
        // 缺省与模型默认一致（v0.14.0：表面染色默认 18%）。
        tintOpacity: num_('tintOpacity', 0.18),
        grainDirection: num_('grainDirection', 0),
      ),
      activePresetId: json['activePresetId']?.toString(),
      userPresets: userPresets,
      backgroundImages: backgrounds,
      activeBackgroundImageId: json['activeBackgroundImageId']?.toString(),
      backgroundImageEnabled: json['backgroundImageEnabled'] is bool
          ? json['backgroundImageEnabled']! as bool
          : false,
      useDynamicTintOnCard: json['useDynamicTint'] is bool
          ? json['useDynamicTint']! as bool
          : true,
      tintCornerStrength:
          num_('tintCornerStrength', 0.6).clamp(0.0, 1.0).toDouble(),
      ambientSpotsEnabled: json['ambientSpotsEnabled'] is bool
          ? json['ambientSpotsEnabled']! as bool
          : true,
      ambientSpotStyle: spotStyle,
      ambientSpotStrength:
          num_('ambientSpotStrength', 0.20).clamp(0.04, 0.5).toDouble(),
      ambientSpotPeriodSeconds: num_('ambientSpotPeriodSeconds', 36)
          .round()
          .clamp(8, 120)
          .toInt(),
      ambientSpotScale:
          num_('ambientSpotScale', 1.0).clamp(0.5, 1.8).toDouble(),
      ambientOpacity: num_('ambientOpacity', 0.5).clamp(0.0, 1.0).toDouble(),
      cardOpacity: num_('cardOpacity', 1.0).clamp(0.55, 1.0).toDouble(),
      cardColorArgb: json['cardColorArgb'] is num
          ? (json['cardColorArgb']! as num).toInt()
          : null,
      // v1.0.5 第二轮：键名从 dockGlassEnabled（悬浮标签卡）改为 glassBlurEnabled
      // （现有卡片的真模糊）；旧配置文件按旧键读，不丢用户的选择。
      glassBlurEnabled: json['glassBlurEnabled'] is bool
          ? json['glassBlurEnabled']! as bool
          : (json['dockGlassEnabled'] is bool
              ? json['dockGlassEnabled']! as bool
              : true),
      particlesEnabled: json['particlesEnabled'] is bool
          ? json['particlesEnabled']! as bool
          : true,
      particleDensity: ParticleDensity.values.firstWhere(
        (d) => d.name == json['particleDensity'],
        orElse: () => ParticleDensity.standard,
      ),
      coverPaletteMode: _coverPaletteMode(json['coverPaletteMode']),
      backgroundColorMode: _backgroundColorMode(json['backgroundColorMode']),
      backgroundColorArgb: json['backgroundColorArgb'] is num
          ? (json['backgroundColorArgb']! as num).toInt()
          : null,
    );
  }
}
