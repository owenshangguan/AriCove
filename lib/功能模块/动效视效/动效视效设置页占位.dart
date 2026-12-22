// 功能模块/动效视效：动效与视效设置页（本轮整改：真实控件）。
//
// 之前这一页只有一段说明文字，无法交互。现在全部是可用控件：
//   · 动效级别（完整/减弱/关闭）——关闭后进度条退回静态；
//   · 进度条形态（12 种，分基础组/夸张炫酷组）+ 实时预览；
//   · 页面转场（跟随平台/滑动/淡入/缩放）；
//   · 视觉反馈开关（按压/爱心/列表交错/删除位移/骨架屏/封面呼吸）；
//   · 中间层光斑开关；防烧屏微漂开关（独立于动效总开关）。
// 所有选择写入设置层并持久化（重启保留），播放页进度条按所选形态渲染。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/设计令牌.dart';
import '../../共用组件/动效进度条.dart';
import '../../共用组件/页面空壳.dart';
import '../../核心层/常量/应用常量.dart';
import '../../数据层/数据模型/动效视效模型.dart';
import '../../数据层/数据模型/外观自定义模型.dart';

import '../../状态层/外观状态/外观状态.dart';
import '../../状态层/设置状态/设置状态.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 动效与视效设置页。
class MotionSettingsPageStub extends ConsumerWidget {
  const MotionSettingsPageStub({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final motion = settings.motion;
    final appearance = ref.watch(appearanceStateProvider);
    final scheme = Theme.of(context).colorScheme;

    void update(MotionSettings next) =>
        ref.read(settingsProvider.notifier).updateMotion(next);

    return PageShell(
      title: t('动效与视效'),
      showBackButton: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.page, 8, AppSpacing.page, 28),
        children: [
          Text(
            t('动效只是视觉修饰，关掉不影响播放、切页与任何功能。'),
            style: TextStyle(
              fontSize: 11.5,
              height: 1.5,
              color: scheme.onSurface.withValues(alpha: 0.5),
            ),
          ),
          const SizedBox(height: 12),

          // ── 动效级别 ──
          _SectionLabel(t('动效级别')),
          SoftCard(
            padding: const EdgeInsets.all(10),
            child: Column(
              children: [
                for (final level in MotionLevel.values) ...[
                  _LevelTile(
                    level: level,
                    selected: motion.level == level,
                    onTap: () => update(motion.copyWith(level: level)),
                  ),
                  if (level != MotionLevel.values.last)
                    const SizedBox(height: 8),
                ],
              ],
            ),
          ),

          // ── 进度条形态 ──
          _SectionLabel(t('进度条形态')),
          SoftCard(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 实时预览：用真实播放页同款组件，选什么就看到什么。
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                  decoration: BoxDecoration(
                    color: scheme.onSurface.withValues(alpha: 0.035),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t('预览'),
                          style: TextStyle(
                              fontSize: 10,
                              color: scheme.onSurface.withValues(alpha: 0.4))),
                      const SizedBox(height: 2),
                      StyledProgressBar(
                        value: 0.42,
                        style: motion.effectiveProgressStyle,
                        animate: motion.level != MotionLevel.off,
                        lineWidth: motion.progressParams.lineWidth,
                        amplitude: motion.progressParams.amplitude,
                        height: 34,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: [
                    for (final style in ProgressBarStyle.values)
                      _ChoiceChip(
                        label: _styleLabel(style),
                        selected: motion.progressStyle == style,
                        dimmed: motion.level != MotionLevel.full &&
                            ProgressStyleParams.groupFor(style) ==
                                ProgressBarGroup.fancy,
                        onTap: () =>
                            update(motion.copyWith(progressStyle: style)),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  motion.effectiveProgressStyle == motion.progressStyle
                      ? t('动效做在线条本身：波浪/海浪的起伏、K 线的跳动都随播放走动；非直线形态背后不再压一条直线进度条。')
                      : t('当前动效级别下已自动退回「平滑滑块」（原选择仍保留，恢复"完整"后生效）。'),
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.5,
                    color: scheme.onSurface.withValues(alpha: 0.42),
                  ),
                ),
              ],
            ),
          ),

          // ── 页面转场 ──
          _SectionLabel(t('页面转场')),
          SoftCard(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: [
                    for (final kind in PageTransitionKind.values)
                      _ChoiceChip(
                        label: _transitionLabel(kind),
                        selected: motion.pageTransition == kind,
                        onTap: () =>
                            update(motion.copyWith(pageTransition: kind)),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  motion.pageTransition == PageTransitionKind.sharedElementCover
                      ? t('共享元素封面转场需播放页封面联动，当前按"缩放"执行，播放页动效接入后生效。')
                      : t('对之后打开的页面生效（已在页面上的不受影响）。'),
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.5,
                    color: scheme.onSurface.withValues(alpha: 0.42),
                  ),
                ),
              ],
            ),
          ),

          // ── 视觉反馈 ──
          _SectionLabel(t('视觉反馈')),
          SoftCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _SwitchRow(
                  title: t('按钮按压反馈'),
                  subtitle: t('点按时轻微缩放，确认"点到了"'),
                  value: motion.buttonFeedback,
                  onChanged: (v) => update(motion.copyWith(buttonFeedback: v)),
                ),
                _SwitchRow(
                  title: t('封面呼吸'),
                  subtitle: t('播放中封面轻微起伏（暂停即静止）'),
                  value: motion.coverBreathing,
                  onChanged: (v) => update(motion.copyWith(coverBreathing: v)),
                ),
                _SwitchRow(
                  title: t('列表交错进入'),
                  subtitle: t('列表逐条淡入，减少"瞬间刷出"的生硬感'),
                  value: motion.listStagger,
                  onChanged: (v) => update(motion.copyWith(listStagger: v)),
                ),
                _SwitchRow(
                  title: t('爱心弹出'),
                  subtitle: t('收藏时的爱心回弹（随曲库页改造接入）'),
                  value: motion.heartPop,
                  onChanged: (v) => update(motion.copyWith(heartPop: v)),
                ),
                _SwitchRow(
                  title: t('删除位移'),
                  subtitle: t('删除条目时下滑让位（随曲库页改造接入）'),
                  value: motion.deleteSlide,
                  onChanged: (v) => update(motion.copyWith(deleteSlide: v)),
                ),
                _SwitchRow(
                  title: t('骨架屏微光'),
                  subtitle: t('内容加载时的微光扫过动效'),
                  value: motion.skeletonShimmer,
                  onChanged: (v) => update(motion.copyWith(skeletonShimmer: v)),
                ),
              ],
            ),
          ),

          // ── 氛围粒子（v1.0.5 第五轮）──
          _SectionLabel(t('氛围粒子')),
          SoftCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _SwitchRow(
                  title: t('氛围粒子'),
                  subtitle: t('常驻的慢速光点与尘埃，偶尔飘过一颗巨型光球。关掉后不再绘制，也不跑动画。'),
                  value: appearance.settings.particlesEnabled,
                  onChanged: (v) => ref
                      .read(appearanceStateProvider.notifier)
                      .setParticlesEnabled(v),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        t('粒子风格'),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: scheme.onSurface.withValues(
                            alpha: appearance.settings.particlesEnabled
                                ? 0.72
                                : 0.30,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: [
                          for (final d in ParticleDensity.values)
                            _ChoiceChip(
                              label: _densityLabel(d),
                              selected:
                                  appearance.settings.particleDensity == d,
                              dimmed: !appearance.settings.particlesEnabled,
                              onTap: () => ref
                                  .read(appearanceStateProvider.notifier)
                                  .setParticleDensity(d),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // ── 光斑与防烧屏 ──
          _SectionLabel(t('背景与护屏')),
          SoftCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _SwitchRow(
                  title: t('中间层光斑'),
                  subtitle: t('中间层不透明度 > 30% 时才显示（当前 {0}').replaceAll('{0}', '${(settings.frostedGlassOpacity * 100).round()}%）'),
                  value: appearance.settings.ambientSpotsEnabled,
                  onChanged: (v) => ref
                      .read(appearanceStateProvider.notifier)
                      .setAmbientSpotsEnabled(v),
                ),
                _SwitchRow(
                  title: t('防烧屏微漂'),
                  subtitle: settings.burnInGuard.enabled
                      ? t('已开启 · 静置 {0} 秒后微漂').replaceAll('{0}', '${settings.burnInGuard.idleTriggerSeconds}')
                      : t('已关闭（长时间静态画面可能留残影）'),
                  value: settings.burnInGuard.enabled,
                  onChanged: (v) => ref
                      .read(settingsProvider.notifier)
                      .setBurnInGuardEnabled(v),
                ),
                ListTile(
                  dense: true,
                  title: Text(t('防烧屏详细参数'),
                      style: TextStyle(fontSize: 13)),
                  subtitle: Text(t('静置阈值 / 漂移幅度 / 周期'),
                      style: TextStyle(fontSize: 10.5)),
                  trailing: const Icon(AppIcons.chevronRight, size: 16),
                  onTap: () => context
                      .push('${RoutePaths.settings}/${RoutePaths.burnInGuardSub}'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _densityLabel(ParticleDensity density) {
    switch (density) {
      case ParticleDensity.light:
        return t('轻盈');
      case ParticleDensity.standard:
        return t('标准');
      case ParticleDensity.rich:
        return t('丰富');
    }
  }

  static String _styleLabel(ProgressBarStyle style) {
    switch (style) {
      case ProgressBarStyle.smoothSlider:
        return t('平滑');
      case ProgressBarStyle.glowFlow:
        return t('流光');
      case ProgressBarStyle.wave:
        return t('波浪');
      case ProgressBarStyle.spectrumBars:
        return t('频谱柱');
      case ProgressBarStyle.oceanWave:
        return t('海浪');
      case ProgressBarStyle.candlestick:
        return t('K 线图');
      case ProgressBarStyle.heartPulse:
        return t('心跳波');
      case ProgressBarStyle.mountainRange:
        return t('山峦');
      case ProgressBarStyle.ribbonFlow:
        return t('丝带');
    }
  }

  static String _transitionLabel(PageTransitionKind kind) {
    switch (kind) {
      case PageTransitionKind.platform:
        return t('跟随平台');
      case PageTransitionKind.slide:
        return t('滑动');
      case PageTransitionKind.fade:
        return t('淡入');
      case PageTransitionKind.scale:
        return t('缩放');
      case PageTransitionKind.sharedElementCover:
        return t('共享元素封面');
    }
  }
}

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
          letterSpacing: 0.6,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface.withValues(alpha: 0.45),
        ),
      ),
    );
  }
}

class _LevelTile extends StatelessWidget {
  const _LevelTile({
    required this.level,
    required this.selected,
    required this.onTap,
  });

  final MotionLevel level;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (title, desc, icon) = switch (level) {
      MotionLevel.full => (t('完整'), t('全部过渡与装饰动画都播放'), Icons.auto_awesome_rounded),
      MotionLevel.reduced => (t('减弱'), t('保留必要过渡，去掉花哨动画'), Icons.remove_circle_outline_rounded),
      MotionLevel.off => (t('关闭'), t('直接切换；进度条静止（防烧屏微漂仍可用）'), Icons.block_rounded),
    };
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.10)
              : scheme.onSurface.withValues(alpha: 0.035),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? scheme.primary.withValues(alpha: 0.35)
                : Colors.transparent,
          ),
        ),
        child: Row(
          children: [
            Icon(icon,
                size: 19,
                color: selected
                    ? scheme.primary
                    : scheme.onSurface.withValues(alpha: 0.6)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: selected
                              ? scheme.primary
                              : scheme.onSurface)),
                  Text(desc,
                      style: TextStyle(
                          fontSize: 10.5,
                          color: scheme.onSurface.withValues(alpha: 0.45))),
                ],
              ),
            ),
            if (selected)
              Icon(Icons.check_circle_rounded, size: 18, color: scheme.primary),
          ],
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
    this.dimmed = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.15)
              : scheme.onSurface.withValues(alpha: 0.045),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: selected
                ? scheme.primary.withValues(alpha: 0.4)
                : Colors.transparent,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            color: selected
                ? scheme.primary
                : scheme.onSurface.withValues(alpha: dimmed ? 0.3 : 0.66),
          ),
        ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SwitchListTile(
      dense: true,
      title: Text(title, style: const TextStyle(fontSize: 13)),
      subtitle: Text(subtitle,
          style: TextStyle(
              fontSize: 10.3,
              height: 1.4,
              color: scheme.onSurface.withValues(alpha: 0.45))),
      value: value,
      onChanged: onChanged,
    );
  }
}
