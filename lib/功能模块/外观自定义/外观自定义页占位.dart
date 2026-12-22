// 功能模块/外观自定义：外观自定义主页（v0.9.5 重组）。
//
// 用户反馈（本批）：
//   · "取封面颜色全局染色"要放宽在最前面、默认开启，并且只从卡片**左上角**染色，
//     明度与饱和度向外渐弱，不是把颜色整片铺在卡片上；
//   · 背景图要有"启用/关闭"按钮（之前设了图就再也关不掉）；
//   · 中间层与卡片层的透明度都要能调；中间层光斑要能做几种光效选；
//   · 下面按顺序集成：背景颜色 → 背景图 → 中间层 → 卡片/按钮/弹窗层材质 → 字体。
//
// 本页顺序刻意与用户列的清单一致（从上到下就是"从底到顶"的图层顺序），
// 每一块都是真实生效 + 落盘，不做假控件。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/玻璃质感.dart' show TextureArtPainter;
import '../../共用组件/设计令牌.dart';
import '../../共用组件/页面空壳.dart';
import '../../核心层/常量/应用常量.dart';
import '../../数据层/数据模型/外观自定义模型.dart';
import '../../数据层/取数仓库/系统选择器.dart';
import '../../状态层/外观状态/外观状态.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../状态层/取色状态/取色状态.dart';
import '../../状态层/设置状态/设置状态.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 取色诊断行：把"当前到底取到的是什么颜色"直接摆给用户看。
///
/// 为什么要有它：动态取色是"看不见的成功"——取色失败和取色成功但颜色淡，
/// 用户感觉一模一样，只能反复反馈"没成功"。有了色块 + 十六进制 + 来源曲目，
/// 一眼就能分清是"没取到"还是"取到了但不明显"。
class _AccentProbeRow extends StatelessWidget {
  const _AccentProbeRow({
    required this.color,
    required this.loading,
    required this.songTitle,
    required this.followCover,
    required this.onFollowChanged,
  });

  final Color? color;
  final bool loading;
  final String? songTitle;

  /// 主色是否跟随封面（否则为用户固定的主色）。
  final bool followCover;
  final ValueChanged<bool> onFollowChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final value = color;
    final hex = value == null
        ? '—'
        : '#${value.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';
    final caption = loading
        ? t('正在从封面取色…')
        : value != null
            ? t('来自《{0}》的封面主色').replaceAll('{0}', '${songTitle ?? t('当前歌曲')}')
            : (songTitle == null
                ? t('还没开始播放：播放一首歌后这里会显示它封面的主色')
                : t('这首没取到颜色（没有内嵌封面）→ 用中性色兜底'));

    return SoftCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: value ?? scheme.onSurface.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: scheme.onSurface.withValues(alpha: 0.10), width: 1),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(t('当前取色'),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface.withValues(alpha: 0.75),
                        )),
                    const SizedBox(width: 8),
                    Text(hex,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: scheme.onSurface.withValues(alpha: 0.45),
                        )),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  caption,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.4,
                    color: scheme.onSurface.withValues(alpha: 0.45),
                  ),
                ),
                const SizedBox(height: 6),
                // 主色来源：默认"跟随封面"，换歌就换色；用户也可以固定一个主色。
                // 这一行同时解决"取色永远是 #3D5AFE"——那是上一版把固定色当默认了。
                Row(
                  children: [
                    _SourceChip(
                      label: t('跟随封面'),
                      selected: followCover,
                      onTap: () => onFollowChanged(true),
                    ),
                    const SizedBox(width: 6),
                    _SourceChip(
                      label: t('固定主色'),
                      selected: !followCover,
                      onTap: () => onFollowChanged(false),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 主色来源小标签。
class _SourceChip extends StatelessWidget {
  const _SourceChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.16)
              : scheme.onSurface.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? scheme.primary.withValues(alpha: 0.45)
                : scheme.onSurface.withValues(alpha: 0.10),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected
                ? scheme.primary
                : scheme.onSurface.withValues(alpha: 0.55),
          ),
        ),
      ),
    );
  }
}

/// 哪些材质有"纹理强度"旋钮（有颗粒/雾丝/经纬纹的都算）。
bool _usesGrain(TextureKind kind) => switch (kind) {
      TextureKind.frostedGlass ||
      TextureKind.leather ||
      TextureKind.silk ||
      TextureKind.ceramicMatte => true,
      _ => false,
    };

/// 哪些材质有"高光浓度"旋钮（釉面 / 丝绸 / 毛玻璃）。
bool _usesSpecular(TextureKind kind) => switch (kind) {
      TextureKind.frostedGlass ||
      TextureKind.silk ||
      TextureKind.ceramicGlaze => true,
      _ => false,
    };

/// 哪些材质有"纹理走向"旋钮（第 5 旋钮）。
bool _usesDirection(TextureKind kind) => switch (kind) {
      TextureKind.frostedGlass ||
      TextureKind.silk ||
      TextureKind.ceramicGlaze => true,
      _ => false,
    };

class AppearanceSettingsPageStub extends ConsumerStatefulWidget {
  const AppearanceSettingsPageStub({super.key});

  @override
  ConsumerState<AppearanceSettingsPageStub> createState() =>
      _AppearanceSettingsPageStubState();
}

class _AppearanceSettingsPageStubState
    extends ConsumerState<AppearanceSettingsPageStub> {
  /// 自定义背景底色的草稿（改色时先预览，松手即保存）。
  late HSVColor _bgDraft;

  /// 卡片层自选底色的草稿（初始取当前主题 surface，避免一上来是黑块）。
  late HSVColor _cardDraft;

  @override
  void initState() {
    super.initState();
    _bgDraft = HSVColor.fromColor(const Color(0xFF3B4A5A));
    final savedCard = ref.read(appearanceStateProvider).settings.cardColorArgb;
    _cardDraft = HSVColor.fromColor(
        savedCard == null ? const Color(0xFFF3EEF6) : Color(savedCard));
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appearanceStateProvider);
    final settings = state.settings;
    final scheme = Theme.of(context).colorScheme;
    final notifier = ref.read(appearanceStateProvider.notifier);
    final params = settings.textureParams;
    final accent = ref.watch(accentColorProvider).valueOrNull ?? scheme.primary;
    final accentAsync = ref.watch(accentColorProvider);
    final currentSong = ref.watch(playerStateProvider.select((s) => s.currentSong));
    final display = ref.watch(settingsProvider);

    return PageShell(
      title: t('外观自定义'),
      showBackButton: true,
      body: ListView(
        padding:
            const EdgeInsets.fromLTRB(AppSpacing.page, 8, AppSpacing.page, 28),
        children: [
          Text(
            t('从上到下就是图层顺序：先定底色，再定背景图与中间层，最后是卡片与字体。改动立即生效并自动保存。'),
            style: TextStyle(
              fontSize: 11.5,
              height: 1.6,
              color: scheme.onSurface.withValues(alpha: 0.5),
            ),
          ),

          // ── 取色诊断（v0.9.8）──
          // 用户反复反馈"动态取色没成功"，但界面上没有任何地方能看出
          // "到底取到色没有"。这里把结果直接摆出来：色块 + 十六进制 + 来源曲目。
          _AccentProbeRow(
            color: accentAsync.valueOrNull,
            loading: accentAsync.isLoading,
            songTitle: currentSong?.title,
            followCover: ref.read(manualAccentProvider) == null,
            onFollowChanged: (follow) {
              if (follow) {
                ref.read(appearanceStateProvider.notifier).clearManualAccent();
              } else {
                // 固定主色 = 固定当前这一首/当前的色，用户随后可用色轮改。
                ref
                    .read(appearanceStateProvider.notifier)
                    .applyManualAccent(accent);
              }
            },
          ),
          const SizedBox(height: 10),

          // ── ① 取封面颜色全局染色 ──
          _SectionLabel(t('① 取封面颜色全局染色')),
          SoftCard(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(t('取封面颜色全局染色'),
                              style: TextStyle(
                                  fontSize: 13.5, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 2),
                          Text(
                            settings.useDynamicTintOnCard
                                ? t('开启：每张卡片左上角有一小片封面主色的光，往外明度与饱和度一起渐弱')
                                : t('关闭：卡片回到中性底色（取色仍在用，只是不再染卡片）'),
                            style: TextStyle(
                              fontSize: 10.5,
                              height: 1.45,
                              color: scheme.onSurface.withValues(alpha: 0.45),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: settings.useDynamicTintOnCard,
                      onChanged: (v) => notifier.setUseDynamicTint(v),
                    ),
                  ],
                ),
                if (settings.useDynamicTintOnCard)
                  _ParamSlider(
                    label: t('染色范围'),
                    value: settings.tintCornerStrength,
                    min: 0,
                    max: 1,
                    onChanged: (v) => notifier.setTintCornerStrength(v),
                  ),
                _TintPreview(accent: accent, strength: settings.tintCornerStrength),
              ],
            ),
          ),

          // ── ①-2 封面氛围取色（v1.0.5） ──
          _SectionLabel(t('①-2 封面氛围取色')),
          SoftCard(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t('跟随封面'),
                    style: const TextStyle(
                        fontSize: 13.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(
                  switch (settings.coverPaletteMode) {
                    CoverPaletteMode.off =>
                      t('关闭：氛围层回到默认中性配色（导航与按钮强调色不受影响）。'),
                    CoverPaletteMode.half =>
                      t('50%：封面颜色只染一点点，安静但看得出变化。'),
                    CoverPaletteMode.full =>
                      t('100%：播放页背景、首页氛围与歌词底色完整跟随当前封面。'),
                  },
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.45,
                    color: scheme.onSurface.withValues(alpha: 0.45),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final mode in CoverPaletteMode.values)
                      _ChoiceChip(
                        label: switch (mode) {
                          CoverPaletteMode.off => t('关闭'),
                          CoverPaletteMode.half => t('50%'),
                          CoverPaletteMode.full => t('100%'),
                        },
                        selected: settings.coverPaletteMode == mode,
                        onTap: () => notifier.setCoverPaletteMode(mode),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  t('只改氛围层：播放页背景、首页卡片背后的氛围底、歌词遮罩。导航栏 / 按钮强调色 / EQ 状态色不变。'),
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.45,
                    color: scheme.onSurface.withValues(alpha: 0.45),
                  ),
                ),
              ],
            ),
          ),

          // ── ①-3 卡片毛玻璃（原「底部毛玻璃标签卡」，标签卡已被用户否掉）──
          _SectionLabel(t('①-3 卡片毛玻璃')),
          SoftCard(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        t('卡片真模糊玻璃'),
                        style: const TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        t('关闭后卡片回到不透明表面；滚动中暂停模糊、掉帧自动降级。'),
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.45,
                          color: scheme.onSurface.withValues(alpha: 0.45),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Switch.adaptive(
                  value: settings.glassBlurEnabled,
                  onChanged: (v) => notifier.setGlassBlurEnabled(v),
                ),
              ],
            ),
          ),

          // ── ② 背景颜色 ──
          _SectionLabel(t('② 背景颜色')),
          SoftCard(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final mode in BackgroundColorMode.values)
                      _ChoiceChip(
                        label: backgroundColorModeLabel(mode),
                        selected: settings.backgroundColorMode == mode,
                        onTap: () => notifier.setBackgroundColorMode(mode),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  switch (settings.backgroundColorMode) {
                    BackgroundColorMode.followCover =>
                      t('底色跟着当前歌曲的封面主色走（无封面时用主题中性色）。'),
                    BackgroundColorMode.neutral => t('纯中性底：干净、不抢内容。'),
                    BackgroundColorMode.custom => t('用你挑的颜色作底，下面可随时改。'),
                  },
                  style: TextStyle(
                      fontSize: 10.5,
                      color: scheme.onSurface.withValues(alpha: 0.45)),
                ),
                if (settings.backgroundColorMode ==
                    BackgroundColorMode.custom) ...[
                  const SizedBox(height: 10),
                  _HueBar(
                    hsv: _bgDraft,
                    onChanged: (h) {
                      setState(() => _bgDraft = _bgDraft.withHue(h));
                      notifier.setBackgroundColor(_bgDraft.toColor().toARGB32());
                    },
                  ),
                  const SizedBox(height: 8),
                  _ParamSlider(
                    label: t('明度'),
                    value: _bgDraft.value,
                    min: 0.1,
                    max: 0.95,
                    onChanged: (v) {
                      setState(() => _bgDraft = _bgDraft.withValue(v));
                      notifier.setBackgroundColor(_bgDraft.toColor().toARGB32());
                    },
                  ),
                  _ParamSlider(
                    label: t('饱和度'),
                    value: _bgDraft.saturation,
                    min: 0,
                    max: 0.7,
                    onChanged: (v) {
                      setState(() => _bgDraft = _bgDraft.withSaturation(v));
                      notifier.setBackgroundColor(_bgDraft.toColor().toARGB32());
                    },
                  ),
                ],
              ],
            ),
          ),

          // ── ③ 背景图片 ──
          _SectionLabel(t('③ 背景图片')),
          SoftCard(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(t('启用背景图片'),
                              style: TextStyle(
                                  fontSize: 13.5, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 2),
                          Text(
                            settings.backgroundImageEnabled
                                ? t('当前显示：{0}').replaceAll('{0}', '${settings.selectedBackgroundImage?.label ?? t('未选择（点下面任一张）')}')
                                : t('已关闭：图片与选择都保留，随时可以再打开'),
                            style: TextStyle(
                              fontSize: 10.5,
                              color: scheme.onSurface.withValues(alpha: 0.45),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: settings.backgroundImageEnabled,
                      onChanged: (v) => notifier.setBackgroundImageEnabled(v),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    // 内置图（v0.11.0）：随包发布，不可删除，不占 8 个位置。
                    for (final image in BuiltInBackgrounds.forPlatform)
                      _BackgroundTile(
                        image: image,
                        active: settings.activeBackgroundImageId ==
                            image.imageId,
                        dimmed: !settings.backgroundImageEnabled,
                        onTap: () async {
                          await notifier.setActiveBackgroundImage(image.imageId);
                          if (!settings.backgroundImageEnabled) {
                            await notifier.setBackgroundImageEnabled(true);
                          }
                        },
                      ),
                    _AddBackgroundTile(onTap: _addBackground),
                    for (final image in settings.backgroundImages)
                      _BackgroundTile(
                        image: image,
                        active: settings.activeBackgroundImageId ==
                            image.imageId,
                        dimmed: !settings.backgroundImageEnabled,
                        onTap: () async {
                          await notifier.setActiveBackgroundImage(image.imageId);
                          if (!settings.backgroundImageEnabled) {
                            await notifier.setBackgroundImageEnabled(true);
                          }
                        },
                        onLongPress: () => _confirmDeleteImage(image),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  t('那张演示用图不占你的 8 个位置，也不能删；后面是你自己添加的，最多 {0} 张，长按删除。仅存本机路径，不上传。').replaceAll('{0}', '${AppearanceLimits.maxBackgroundImages}'),
                  style: TextStyle(
                      fontSize: 10, height: 1.5,
                      color: scheme.onSurface.withValues(alpha: 0.4)),
                ),
              ],
            ),
          ),

          // ── ④ 中间层 ──
          _SectionLabel(t('④ 中间层（背景与卡片之间那层）')),
          SoftCard(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ParamSlider(
                  label: t('中间层不透明度'),
                  value: settings.ambientOpacity,
                  min: 0,
                  max: 1,
                  onChanged: (v) => notifier.setAmbientOpacity(v),
                ),
                // 调不透明度时的实时预览窗（v0.11.0 用户要求）：
                // 以前只有一个数字在变，用户不知道 40% 与 80% 到底差多少。
                _AmbientPreview(opacity: settings.ambientOpacity),
                Text(
                  t('不透明度越高，雾面越厚、背景图越淡、卡片越干净；越低则背景越显眼。（低于 {0}% 时光斑自动隐藏，避免露馅）').replaceAll('{0}', '${(0.3 * 100).round()}'),
                  style: TextStyle(
                      fontSize: 10,
                      height: 1.5,
                      color: scheme.onSurface.withValues(alpha: 0.42)),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(t('光效'),
                          style: TextStyle(
                              fontSize: 12.5, fontWeight: FontWeight.w600)),
                    ),
                    Switch(
                      value: settings.ambientSpotsEnabled,
                      onChanged: (v) => notifier.setAmbientSpotsEnabled(v),
                    ),
                  ],
                ),
                if (settings.ambientSpotsEnabled)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final style in AmbientSpotStyle.values)
                        _ChoiceChip(
                          label: ambientSpotStyleLabel(style),
                          selected: settings.ambientSpotStyle == style,
                          onTap: () => notifier.setAmbientSpotStyle(style),
                        ),
                    ],
                  ),
                // 光斑三参数（用户要求：强弱档位 / 刷新时间 / 覆盖范围都可调）。
                if (settings.ambientSpotsEnabled) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      SizedBox(
                        width: 104,
                        child: Text(t('强弱'),
                            style: TextStyle(
                                fontSize: 11.5,
                                color: scheme.onSurface.withValues(alpha: 0.7))),
                      ),
                      for (final entry in <(String, double)>[
                        (t('轻'), 0.10),
                        (t('中'), 0.20),
                        (t('强'), 0.34),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: _ChoiceChip(
                            label: entry.$1,
                            selected:
                                (settings.ambientSpotStrength - entry.$2).abs() <
                                    0.03,
                            onTap: () =>
                                notifier.setAmbientSpotStrength(entry.$2),
                          ),
                        ),
                    ],
                  ),
                  _ParamSlider(
                    label: t('刷新时间'),
                    value: settings.ambientSpotPeriodSeconds.toDouble(),
                    min: 8,
                    max: 90,
                    unit: 's',
                    onChanged: (v) =>
                        notifier.setAmbientSpotPeriod(v.round()),
                  ),
                  _ParamSlider(
                    label: t('覆盖范围'),
                    value: (settings.ambientSpotScale * 100).clamp(60, 160),
                    min: 60,
                    max: 160,
                    unit: '%',
                    onChanged: (v) => notifier.setAmbientSpotScale(v / 100),
                  ),
                  Text(
                    t('刷新时间 = 光斑走完一轮回到起点要多久，调长后变化更慢更安静；覆盖范围控制光斑铺开的面积。'),
                    style: TextStyle(
                        fontSize: 10,
                        height: 1.5,
                        color: scheme.onSurface.withValues(alpha: 0.42)),
                  ),
                ],
              ],
            ),
          ),

          // ── ⑤ 卡片 / 按钮 / 弹窗层 ──
          _SectionLabel(t('⑤ 卡片 / 按钮 / 弹窗层')),
          SoftCard(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final kind in TextureKind.values)
                      _TextureTile(
                        kind: kind,
                        selected: settings.texture == kind,
                        onTap: () => notifier.setTexture(kind),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                // 卡片层颜色（用户要求：卡片层增加颜色选项，由用户自己选色）。
                Row(
                  children: [
                    Text(t('卡片底色'),
                        style: TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    _ChoiceChip(
                      label: t('跟随主题'),
                      selected: settings.cardColorArgb == null,
                      onTap: () => notifier.setCardColor(null),
                    ),
                    const SizedBox(width: 6),
                    _ChoiceChip(
                      label: t('自选颜色'),
                      selected: settings.cardColorArgb != null,
                      onTap: () => notifier.setCardColor(
                          _cardDraft.toColor().toARGB32()),
                    ),
                  ],
                ),
                if (settings.cardColorArgb != null) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: Color(settings.cardColorArgb!),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                              color: scheme.onSurface.withValues(alpha: 0.15)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        t('所有卡片 / 按钮 / 弹窗都用这个颜色打底'),
                        style: TextStyle(
                            fontSize: 10,
                            color: scheme.onSurface.withValues(alpha: 0.45)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  _HueBar(
                    hsv: _cardDraft,
                    onChanged: (h) {
                      setState(() => _cardDraft = _cardDraft.withHue(h));
                      notifier.setCardColor(_cardDraft.toColor().toARGB32());
                    },
                  ),
                  _ParamSlider(
                    label: t('明度'),
                    value: _cardDraft.value,
                    min: 0.05,
                    max: 0.98,
                    onChanged: (v) {
                      setState(() => _cardDraft = _cardDraft.withValue(v));
                      notifier.setCardColor(_cardDraft.toColor().toARGB32());
                    },
                  ),
                  _ParamSlider(
                    label: t('饱和度'),
                    value: _cardDraft.saturation,
                    min: 0,
                    max: 1,
                    onChanged: (v) {
                      setState(
                          () => _cardDraft = _cardDraft.withSaturation(v));
                      notifier.setCardColor(_cardDraft.toColor().toARGB32());
                    },
                  ),
                ],
                if (settings.texture == TextureKind.frostedGlass)
                  _ParamSlider(
                    label: t('模糊度'),
                    value: params.blurSigma,
                    min: 0,
                    max: 30,
                    unit: 'px',
                    onChanged: (v) =>
                        notifier.setTextureParams(params.copyWith(blurSigma: v)),
                  ),
                // 颗粒强度：毛玻璃雾丝 / 皮革荔枝纹 / 丝绸经纬纹 / 陶瓷哑光噪点。
                if (_usesGrain(settings.texture))
                  _ParamSlider(
                    label: t('纹理强度'),
                    value: params.grainIntensity,
                    min: 0,
                    max: 0.6,
                    onChanged: (v) => notifier.setTextureParams(
                        params.copyWith(grainIntensity: v)),
                  ),
                // 高光浓度：亮光釉 / 丝绸 / 毛玻璃。
                if (_usesSpecular(settings.texture))
                  _ParamSlider(
                    label: t('高光浓度'),
                    value: params.specularOpacity,
                    min: 0,
                    max: 0.5,
                    onChanged: (v) => notifier.setTextureParams(
                        params.copyWith(specularOpacity: v)),
                  ),
                // v0.9.7 新增第 5 个旋钮：纹理走向（0–1 → 0–360°）。
                // 控制大理石脉络 / 拉丝金属丝纹 / 丝绸光带 / 冰纹裂纹 /
                // 毛玻璃雾纹的方向。
                if (_usesDirection(settings.texture))
                  _ParamSlider(
                    label:
                        t('纹理走向 {0}°').replaceAll('{0}', '${((params.grainDirection.clamp(0, 1)) * 360).round()}'),
                    value: params.grainDirection,
                    min: 0,
                    max: 1,
                    onChanged: (v) => notifier.setTextureParams(
                        params.copyWith(grainDirection: v)),
                  ),
                _ParamSlider(
                  label: t('卡片层不透明度'),
                  value: settings.cardOpacity,
                  min: 0.30,
                  max: 1,
                  onChanged: (v) => notifier.setCardOpacity(v),
                ),
                _CardPreview(
                  opacity: settings.cardOpacity,
                  cardColor: settings.cardColorArgb == null
                      ? null
                      : Color(settings.cardColorArgb!),
                ),
                _ParamSlider(
                  label: t('表面染色'),
                  value: params.tintOpacity,
                  min: 0,
                  max: 0.4,
                  onChanged: (v) =>
                      notifier.setTextureParams(params.copyWith(tintOpacity: v)),
                ),
                Text(
                  t('材质本身只决定"表面质感"；颜色来自上面的封面染色与背景，所有材质都是整卡同色铺满（不再有半张卡有色的问题）。'),
                  style: TextStyle(
                      fontSize: 10,
                      height: 1.5,
                      color: scheme.onSurface.withValues(alpha: 0.42)),
                ),
              ],
            ),
          ),

          // ── ⑥ 字体 ──
          _SectionLabel(t('⑥ 字体')),
          SoftCard(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(t('字体选择 / 导入'),
                              style: TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 2),
                          Text(
                            display.fontConfig.useCustomFont
                                ? t('当前：{0}').replaceAll('{0}', '${display.fontConfig.customFontName ?? t('自定义字体')}')
                                : t('当前：系统默认（可导入本机 TTF/OTF，或自动扫描）'),
                            style: TextStyle(
                                fontSize: 10.5,
                                color: scheme.onSurface.withValues(alpha: 0.45)),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () => context.push(
                          '${RoutePaths.settings}/${RoutePaths.fontManageSub}'),
                      child: Text(t('字体管理'), style: TextStyle(fontSize: 12.5)),
                    ),
                  ],
                ),
                _ParamSlider(
                  label: t('字号'),
                  value: display.fontScale,
                  min: 0.85,
                  max: 1.3,
                  onChanged: (v) =>
                      ref.read(settingsProvider.notifier).setFontScale(v),
                ),
                const SizedBox(height: 4),
                // ── 文字颜色（v0.14 重做）──
                // · **深色 / 浅色模式各存一份字色**：之前只有一个全局字色，
                //   深色选的颜色切到浅色后经反明度变得完全不像所选颜色
                //   （用户观感"字没颜色了"），浅色模式选色也看不出效果。
                //   现在按当前生效模式设置，两种模式互不干扰。
                // · 自由选色合并成**一根渐变色条**：直接在色条上按下/拖动即选色
                //   （之前滑条和色条是两个东西，用户不知道拖哪根）。
                Builder(builder: (context) {
                  final currentDark =
                      Theme.of(context).brightness == Brightness.dark;
                  final currentColorArgb = currentDark
                      ? display.fontColorDarkArgb
                      : display.fontColorLightArgb;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          SizedBox(
                            width: 104,
                            child: Text(
                                currentDark ? t('文字颜色·深色') : t('文字颜色·浅色'),
                                style: TextStyle(
                                    fontSize: 11.5,
                                    color: scheme.onSurface
                                        .withValues(alpha: 0.7))),
                          ),
                          Expanded(
                            child: Text(
                              currentDark
                                  ? t('当前正在设置深色模式（切到浅色可单独设置）')
                                  : t('当前正在设置浅色模式（切到深色可单独设置）'),
                              style: TextStyle(
                                  fontSize: 10,
                                  color: scheme.onSurface
                                      .withValues(alpha: 0.45)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          // 彩色字体（自适应反明度反色相，未固定颜色时激活）。
                          _ColorDot(
                            color: accent,
                            label: t('彩色字体'),
                            selected: currentColorArgb == null,
                            onTap: () async {
                              // 彩色字体 = 清空两种模式的固定色，
                              // 反明度 + 反色相全开。
                              await ref
                                  .read(settingsProvider.notifier)
                                  .clearFontColors();
                              await ref
                                  .read(settingsProvider.notifier)
                                  .setFontConfig(
                                    display.fontConfig.copyWith(
                                        invertHue: true,
                                        invertLightness: true),
                                  );
                            },
                          ),
                          _ColorDot(
                            color: const Color(0xFF14161A),
                            label: t('墨黑'),
                            selected: currentColorArgb == 0xFF14161A,
                            onTap: () => ref
                                .read(settingsProvider.notifier)
                                .setFontColor(0xFF14161A, dark: currentDark),
                          ),
                          _ColorDot(
                            color: const Color(0xFFF2EDE6),
                            label: t('暖白'),
                            selected: currentColorArgb == 0xFFF2EDE6,
                            onTap: () => ref
                                .read(settingsProvider.notifier)
                                .setFontColor(0xFFF2EDE6, dark: currentDark),
                          ),
                          _ColorDot(
                            color: accent,
                            label: t('主题色固定'),
                            selected: currentColorArgb == accent.toARGB32(),
                            onTap: () => ref
                                .read(settingsProvider.notifier)
                                .setFontColor(accent.toARGB32(),
                                    dark: currentDark),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      // 自由选色条：直接在渐变色条上按下/拖动选色。
                      // 显示明度会按"反明度"规则随背景自动适配（保留所选色相）。
                      _FontHueSlider(
                        currentHue: currentColorArgb == null
                            ? null
                            : (HSLColor.fromColor(Color(currentColorArgb))
                                .hue),
                        onPicked: (hue) {
                          final c =
                              HSLColor.fromAHSL(1, hue, 0.62, 0.45).toColor();
                          ref
                              .read(settingsProvider.notifier)
                              .setFontColor(c.toARGB32(), dark: currentDark);
                        },
                      ),
                      // 固定颜色时：反色相开关（反明度固定启用，不设开关）。
                      if (currentColorArgb != null)
                        SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(t('反色相（字色取所选颜色的补色）'),
                              style: TextStyle(fontSize: 12)),
                          subtitle: Text(
                            display.fontConfig.invertHue
                                ? t('开：色相 +180°')
                                : t('关：保留所选色相（反明度始终生效）'),
                            style: TextStyle(
                                fontSize: 10,
                                color: scheme.onSurface
                                    .withValues(alpha: 0.45)),
                          ),
                          value: display.fontConfig.invertHue,
                          onChanged: (v) => ref
                              .read(settingsProvider.notifier)
                              .setFontConfig(
                                  display.fontConfig.copyWith(invertHue: v)),
                        ),
                      if (currentColorArgb == null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            t('彩色字体已开：字色实时与背景反明度 + 反色相；想固定某个颜色就点上面的色块或直接在色条上拖动。'),
                            style: TextStyle(
                                fontSize: 10,
                                height: 1.5,
                                color: scheme.onSurface
                                    .withValues(alpha: 0.42)),
                          ),
                        ),
                    ],
                  );
                }),
              ],
            ),
          ),

          // ── ⑦ 配色方案 ──
          _SectionLabel(t('⑦ 配色方案')),
          SoftCard(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final preset in state.allPresets)
                      _PresetTile(
                        preset: preset,
                        active: settings.activePresetId == preset.presetId,
                        onTap: () async {
                          await notifier.applyPreset(preset);
                          await notifier
                              .applyManualAccent(Color(preset.primaryColor));
                        },
                        onLongPress: preset.isBuiltIn
                            ? null
                            : () => _confirmDeletePreset(preset),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  t('长按删除用户方案；内置方案只读。最多 {0} 套。').replaceAll('{0}', '${AppearanceLimits.maxUserSkinPresets}'),
                  style: TextStyle(
                      fontSize: 10, color: scheme.onSurface.withValues(alpha: 0.4)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _addBackground() async {
    final picked = await SystemPicker.pickImage();
    if (!mounted) return;
    if (!picked.ok) {
      _toast(picked.error ?? t('未选择图片'));
      return;
    }
    try {
      await ref
          .read(appearanceStateProvider.notifier)
          .addBackgroundImage(picked.path!);
      await ref
          .read(appearanceStateProvider.notifier)
          .setBackgroundImageEnabled(true);
    } on StateError catch (e) {
      if (!mounted) return;
      _toast(e.message);
    }
  }

  Future<void> _confirmDeleteImage(BackgroundImageItem image) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('删除这张背景图？'), style: TextStyle(fontSize: 16)),
        content: Text(t('仅从应用列表移除，不会删你手机里的原图。'),
            style: TextStyle(fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('删除')),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref
          .read(appearanceStateProvider.notifier)
          .removeBackgroundImage(image.imageId);
    }
  }

  Future<void> _confirmDeletePreset(SkinPreset preset) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('删除这个配色方案？'), style: TextStyle(fontSize: 16)),
        content: Text(t('「{0}」删除后不可恢复。').replaceAll('{0}', '${preset.name}'),
            style: const TextStyle(fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('删除')),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref
          .read(appearanceStateProvider.notifier)
          .deletePreset(preset.presetId);
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
  }
}

// ───────────────────────────── 小组件 ─────────────────────────────

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          letterSpacing: 0.4,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface.withValues(alpha: 0.45),
        ),
      ),
    );
  }
}

/// 染色效果预览：一张小卡，左上角一片主色的光（和真实卡片同一套算法）。
class _TintPreview extends StatelessWidget {
  const _TintPreview({required this.accent, required this.strength});

  final Color accent;
  final double strength;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final alpha = (0.26 * strength).clamp(0.02, 0.32).toDouble();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Container(
        height: 58,
        decoration: BoxDecoration(
          color: scheme.surface.withValues(alpha: dark ? 0.74 : 0.68),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: scheme.onSurface.withValues(alpha: 0.06)),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-1.05, -1.05),
                radius: 1.25,
                colors: [
                  accent.withValues(alpha: alpha),
                  accent.withValues(alpha: alpha * 0.38),
                  accent.withValues(alpha: 0),
                ],
                stops: const [0.0, 0.46, 1.0],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChoiceChip extends StatelessWidget {
  const _ChoiceChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.16)
              : scheme.onSurface.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? scheme.primary.withValues(alpha: 0.45)
                : scheme.onSurface.withValues(alpha: 0.07),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? scheme.primary : scheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
      ),
    );
  }
}

/// 自由选色条（v0.12 批次新增；v0.14 重做为"直接在色条上拖动选色"）。
///
/// 用户反馈："滑动条跟色条是分开的，应该直接在色调上面拖动选择颜色"——
/// 之前是 Slider + 一小段渐变预览两个控件；现在合并成**一根渐变色条**：
/// 在色条上按下/拖动即选色，指示圈停在当前色相位置。
/// 显示明度会按"反明度"规则随背景自动适配，
/// 所以这里统一用中间明度生成，避免用户拖出来的颜色直接看不见。
class _FontHueSlider extends StatelessWidget {
  const _FontHueSlider({
    required this.currentHue,
    required this.onPicked,
  });

  /// 当前固定颜色的色相（null = 彩色字体模式，未固定）。
  final double? currentHue;
  final ValueChanged<double> onPicked;

  /// 色条渐变与"实际写入的字体色"用同一套 S/L，保证指到哪儿就是哪个颜色。
  static List<Color> get _hueStops => <Color>[
        for (var i = 0; i <= 12; i++)
          HSLColor.fromAHSL(1, (i * 30.0) % 360, 0.62, 0.45).toColor(),
      ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ratio =
        currentHue == null ? null : (currentHue! / 360).clamp(0.0, 1.0);
    return Row(
      children: [
        SizedBox(
          width: 104,
          child: Text(t('自由选色'),
              style: TextStyle(
                  fontSize: 11.5,
                  color: scheme.onSurface.withValues(alpha: 0.7))),
        ),
        Expanded(
          child: LayoutBuilder(builder: (context, constraints) {
            const barHeight = 26.0;
            // 由色条上的横向位置反推色相（0–360）。
            void pickFromLocalX(double dx) {
              final w = constraints.maxWidth;
              if (w <= 0) return;
              final t = (dx / w).clamp(0.0, 1.0);
              onPicked(t * 360);
            }

            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => pickFromLocalX(d.localPosition.dx),
              onPanDown: (d) => pickFromLocalX(d.localPosition.dx),
              onPanUpdate: (d) => pickFromLocalX(d.localPosition.dx),
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  // 渐变色条本体（就是拖动目标，不再有分离的滑条）。
                  Container(
                    height: barHeight,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: _hueStops),
                      borderRadius: BorderRadius.circular(barHeight / 2),
                      border: Border.all(
                          color: scheme.onSurface.withValues(alpha: 0.12)),
                    ),
                  ),
                  // 指示圈：停在当前所选色相的位置（未固定时不显示）。
                  if (ratio != null)
                    Positioned(
                      left: (constraints.maxWidth - 20) * ratio,
                      child: Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: HSLColor.fromAHSL(
                                  1,
                                  ((currentHue! % 360) + 360) % 360,
                                  0.62,
                                  0.45)
                              .toColor(),
                          border: Border.all(
                            color: Colors.white,
                            width: 2.5,
                          ),
                          boxShadow: const [
                            BoxShadow(color: Colors.black26, blurRadius: 3),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            );
          }),
        ),
      ],
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({    required this.color,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected
                    ? scheme.primary
                    : scheme.onSurface.withValues(alpha: 0.12),
                width: selected ? 2 : 1,
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(label,
              style: TextStyle(
                  fontSize: 9.5, color: scheme.onSurface.withValues(alpha: 0.5))),
        ],
      ),
    );
  }
}

class _TextureTile extends StatelessWidget {
  const _TextureTile({
    required this.kind,
    required this.selected,
    required this.onTap,
  });

  final TextureKind kind;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: 99,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? scheme.primary.withValues(alpha: 0.55)
                : scheme.onSurface.withValues(alpha: 0.06),
            width: selected ? 1.4 : 1,
          ),
        ),
        child: Column(
          children: [
            _TextureSwatch(kind: kind),
            const SizedBox(height: 6),
            Text(
              textureKindLabel(kind),
              style: TextStyle(
                fontSize: 11,
                color:
                    selected ? scheme.primary : scheme.onSurface.withValues(alpha: 0.7),
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 质感小样：和真实渲染同源（单色表面 + 各自的边/颗粒），不采样背景。
class _TextureSwatch extends StatelessWidget {
  const _TextureSwatch({required this.kind});

  final TextureKind kind;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = switch (kind) {
      TextureKind.plain => scheme.surfaceContainerHighest,
      TextureKind.frostedGlass =>
        scheme.surface.withValues(alpha: dark ? 0.74 : 0.68),
      TextureKind.leather => scheme.surface.withValues(alpha: dark ? 0.96 : 0.95),
      TextureKind.silk => scheme.surface.withValues(alpha: dark ? 0.94 : 0.92),
      TextureKind.ceramicMatte =>
        scheme.surface.withValues(alpha: dark ? 0.95 : 0.95),
      TextureKind.ceramicGlaze =>
        scheme.surface.withValues(alpha: dark ? 0.96 : 0.96),
    };
    final borderColor = switch (kind) {
      TextureKind.ceramicGlaze => (dark ? Colors.white : Colors.white)
          .withValues(alpha: dark ? 0.10 : 0.75),
      TextureKind.leather => (dark ? Colors.white : Colors.black)
          .withValues(alpha: dark ? 0.16 : 0.13),
      _ => scheme.onSurface.withValues(alpha: 0.07),
    };
    return Container(
      height: 40,
      width: double.infinity,
      decoration: BoxDecoration(
        color: base,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: borderColor, width: 1),
      ),
      // 小样里也铺上真实纹理（与卡片渲染同源的 TextureArtPainter，
      // 默认参数：走向 30°、颗粒中等），让用户点选前就能看出材质区别。
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: TextureArtPainter.handles(kind)
            ? CustomPaint(
                painter: TextureArtPainter(
                  kind: kind,
                  params: const TextureParams(
                    grainIntensity: 0.35,
                    specularOpacity: 0.12,
                    grainDirection: 0.08,
                  ),
                  dark: dark,
                  accent: scheme.primary,
                ),
              )
            : null,
      ),
    );
  }
}

class _ParamSlider extends StatelessWidget {
  const _ParamSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.unit = '',
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String unit;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final display =
        max <= 1 ? (value * 100).round().toString() : value.toStringAsFixed(0);
    return Row(
      children: [
        SizedBox(
          width: 104,
          child: Text(label,
              style: TextStyle(
                  fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.7))),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 42,
          child: Text(
            max <= 1 ? '$display%' : '$display$unit',
            textAlign: TextAlign.right,
            style: TextStyle(
                fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.5)),
          ),
        ),
      ],
    );
  }
}

/// 不透明度预览窗（中间层）：直接把"雾面有多厚"画给用户看。
///
/// v0.11.0 用户反馈："所有透明度调整文案改成不透明度调整，用户在调整不透明度的时候，
/// 给他一个预览窗口。" 以前只有一个百分比数字在变，40% 和 80% 观感差多少全靠猜。
class _AmbientPreview extends StatelessWidget {
  const _AmbientPreview({required this.opacity});

  final double opacity;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 与首页真实公式一致：有背景图时 0.30 + o*0.55。
    final mist = (0.30 + opacity.clamp(0.0, 1.0) * 0.55).clamp(0.30, 0.92);
    return _PreviewFrame(
      caption: t('预览 · 中间层不透明度 {0}%').replaceAll('{0}', '${(opacity * 100).round()}'),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            'assets/backgrounds/builtin_vertical.jpg',
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) =>
                ColoredBox(color: scheme.onSurface.withValues(alpha: 0.08)),
          ),
          ColoredBox(color: scheme.surface.withValues(alpha: mist)),
        ],
      ),
    );
  }
}

/// 不透明度预览窗（卡片层）：雾面固定、只变卡片本身的透明度。
class _CardPreview extends StatelessWidget {
  const _CardPreview({this.opacity, this.cardColor});

  final double? opacity;
  final Color? cardColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final o = (opacity ?? 1).clamp(0.55, 1.0);
    final surface = cardColor ?? scheme.surface;
    return _PreviewFrame(
      caption: t('预览 · 卡片层不透明度 {0}%').replaceAll('{0}', '${(o * 100).round()}'),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            'assets/backgrounds/builtin_vertical.jpg',
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) =>
                ColoredBox(color: scheme.onSurface.withValues(alpha: 0.08)),
          ),
          ColoredBox(color: scheme.surface.withValues(alpha: 0.62)),
          Center(
            child: Container(
              width: 148,
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: surface.withValues(alpha: o),
                borderRadius: BorderRadius.circular(10),
                border:
                    Border.all(color: scheme.onSurface.withValues(alpha: 0.10)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    height: 6,
                    width: 70,
                    decoration: BoxDecoration(
                      color: scheme.onSurface.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    height: 5,
                    width: 108,
                    decoration: BoxDecoration(
                      color: scheme.onSurface.withValues(alpha: 0.28),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 预览窗的统一外框（标题 + 圆角画布）。
class _PreviewFrame extends StatelessWidget {
  const _PreviewFrame({required this.caption, required this.child});

  final String caption;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.visibility_outlined,
                  size: 12, color: scheme.onSurface.withValues(alpha: 0.45)),
              const SizedBox(width: 5),
              Text(
                caption,
                style: TextStyle(
                    fontSize: 10, color: scheme.onSurface.withValues(alpha: 0.45)),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(height: 86, width: double.infinity, child: child),
          ),
        ],
      ),
    );
  }
}

class _HueBar extends StatelessWidget {
  const _HueBar({required this.hsv, required this.onChanged});

  final HSVColor hsv;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        void pick(Offset local) =>
            onChanged((local.dx / width).clamp(0.0, 1.0) * 360);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => pick(d.localPosition),
          onHorizontalDragUpdate: (d) => pick(d.localPosition),
          child: SizedBox(
            height: 28,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 12,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    gradient: const LinearGradient(colors: [
                      Color(0xFFFF0000),
                      Color(0xFFFFFF00),
                      Color(0xFF00FF00),
                      Color(0xFF00FFFF),
                      Color(0xFF0000FF),
                      Color(0xFFFF00FF),
                      Color(0xFFFF0000),
                    ]),
                  ),
                ),
                Positioned(
                  left: (hsv.hue / 360) * (width - 20),
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: hsv.toColor(),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.2),
                          blurRadius: 3,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PresetTile extends StatelessWidget {
  const _PresetTile({
    required this.preset,
    required this.active,
    required this.onTap,
    this.onLongPress,
  });

  final SkinPreset preset;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        width: 96,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: scheme.onSurface.withValues(alpha: 0.03),
          border: Border.all(
            color: active
                ? scheme.primary.withValues(alpha: 0.5)
                : scheme.onSurface.withValues(alpha: 0.06),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                for (final c in [
                  preset.primaryColor,
                  preset.accentColor,
                  preset.backgroundColor,
                  preset.cardColor,
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 3),
                    child: Container(
                      width: 13,
                      height: 13,
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                        border: Border.all(
                            color: scheme.onSurface.withValues(alpha: 0.12),
                            width: 0.5),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              preset.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                color: active ? scheme.primary : scheme.onSurface,
              ),
            ),
            Text(
              preset.isBuiltIn ? t('内置') : t('自定义'),
              style:
                  TextStyle(fontSize: 9, color: scheme.onSurface.withValues(alpha: 0.4)),
            ),
          ],
        ),
      ),
    );
  }
}

class _AddBackgroundTile extends StatelessWidget {
  const _AddBackgroundTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 66,
        height: 66,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: scheme.onSurface.withValues(alpha: 0.12)),
        ),
        child: Icon(AppIcons.add,
            size: 20, color: scheme.onSurface.withValues(alpha: 0.5)),
      ),
    );
  }
}

class _BackgroundTile extends StatelessWidget {
  const _BackgroundTile({
    required this.image,
    required this.active,
    required this.dimmed,
    required this.onTap,
    this.onLongPress,
  });

  final BackgroundImageItem image;
  final bool active;
  final bool dimmed;
  final VoidCallback onTap;

  /// 内置图为 null（不可删除，长按不弹删除框）。
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Opacity(
        opacity: dimmed ? 0.45 : 1,
        child: Container(
          width: 66,
          height: 66,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color:
                  active ? scheme.primary : scheme.onSurface.withValues(alpha: 0.1),
              width: active ? 2 : 1,
            ),
            image: DecorationImage(
              image: image.isAsset
                  ? AssetImage(image.assetPath!) as ImageProvider
                  : FileImage(File(image.filePath)),
              fit: BoxFit.cover,
              onError: (_, __) {},
            ),
          ),
          child: Stack(
            children: [
              if (active)
                Align(
                  alignment: Alignment.topRight,
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Icon(Icons.check_circle_rounded,
                        size: 15, color: scheme.primary),
                  ),
                ),
              // 内置图打标：让"不可删除、不占位置"在界面上说得清楚。
              if (image.isBuiltIn)
                Align(
                  alignment: Alignment.bottomLeft,
                  child: Container(
                    margin: const EdgeInsets.all(3),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(t('演示用图'),
                        style: TextStyle(fontSize: 8, color: Colors.white)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
