// 功能模块/首页：桌面外壳部件（左侧导航栏 + 底部常驻播放条）。
//
// 只在宽屏（≥ AppLayout.wideBreakpoint）挂载，由 首页四层结构.dart 组装：
//   Row( 桌面导航栏 | Column( 各屏内容, 桌面播放条 ) )
//
// 为什么单独拆出来：手机端的横向四屏 PageView 与顶部/底部卡片流在桌面不成立
// （鼠标没有"横滑"习惯，宽屏下卡片被拉满整窗）。桌面改为左侧导航直达各屏，
// 播放条横跨内容区常驻，任何页面都能直接控制播放。

import 'dart:ui' show FontFeature, ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/桌面适配.dart';
import '../../共用组件/设计令牌.dart';
import '../../共用组件/动效进度条.dart';
import '../../核心层/工具/应用日志.dart';
import '../../核心层/常量/应用常量.dart';
import '../../核心层/多语言/多语言服务.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../状态层/设置状态/设置状态.dart';
import '../../数据层/数据模型/动效视效模型.dart';
import '../../状态层/取色状态/取色状态.dart';
import '../../状态层/外观状态/外观状态.dart';
import '../../共用组件/毛玻璃控制.dart';
import '首页界面状态.dart';

/// 桌面左侧导航栏。
class DesktopNavRail extends ConsumerWidget {
  const DesktopNavRail({
    super.key,
    required this.currentIndex,
    required this.onSelect,
  });

  /// 当前屏（与 FourLayerHomeSpec 的四屏索引一致）。
  final int currentIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // 单行标签：成熟桌面播放器（MoeKoe / YesPlayMusic / Cinder）的侧栏都是
    // 图标 + 一行文字；第二行小字只在手机上成立，桌面上读起来碎。
    final entries = <(int, IconData, String)>[
      (2, AppIcons.home, t('首页')),
      (1, AppIcons.library, t('曲库')),
      (3, Icons.explore_outlined, t('浏览')),
      (0, AppIcons.settings, t('设置')),
    ];
    return Container(
      width: AppLayout.navRailWidth,
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          right: BorderSide(
            color: scheme.onSurface.withValues(alpha: 0.07),
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 品牌标识
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
            child: Image.asset(
              dark
                  ? 'assets/branding/logo_lockup_dark.png'
                  : 'assets/branding/logo_lockup_light.png',
              height: 30,
              alignment: Alignment.centerLeft,
              filterQuality: FilterQuality.high,
            ),
          ),
          // 小窗（高度不足 600 左右）时，导航项自己可滚：
          // 原来这一列靠 Spacer 撑开，窗口一矮就 RenderFlex 溢出（1.0.6 修）。
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final entry in entries)
                    _RailItem(
                      icon: entry.$2,
                      label: entry.$3,
                      selected: currentIndex == entry.$1,
                      onTap: () => onSelect(entry.$1),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _RailAction(
                  icon: AppIcons.search,
                  label: t('搜索'),
                  onTap: () => ref
                      .read(homeUiProvider.notifier)
                      .toggleOverlay(HomeOverlayCard.search),
                ),
                _RailAction(
                  icon: AppIcons.note,
                  label: t('正在播放'),
                  onTap: () => context.push(RoutePaths.playPage),
                ),
              ],
            ),
          ),
          // 矮窗连版本号那行一起收掉，把高度留给导航项。
          if (MediaQuery.sizeOf(context).height >= 520)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
              child: Text(
                'AriCove ${AppVersionInfo.display}',
                style: TextStyle(
                  fontSize: 10.5,
                  color: scheme.onSurface.withValues(alpha: 0.35),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: HoverRegion(
        radius: 10,
        onSecondaryTap: null,
        child: Material(
          color: selected
              ? scheme.onSurface.withValues(alpha: 0.08)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 19,
                    color: selected
                        ? scheme.onSurface
                        : scheme.onSurface.withValues(alpha: 0.55),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        letterSpacing: 0.2,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w500,
                        color: selected
                            ? scheme.onSurface
                            : scheme.onSurface.withValues(alpha: 0.72),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RailAction extends StatelessWidget {
  const _RailAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return HoverRegion(
      radius: 12,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            children: [
              Icon(icon, size: 18,
                  color: scheme.onSurface.withValues(alpha: 0.6)),
              const SizedBox(width: 10),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  color: scheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 桌面底部常驻播放条（横跨内容区，任何页面都能控制播放）。
class DesktopPlayerBar extends ConsumerWidget {
  const DesktopPlayerBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(playerStateProvider);
    final scheme = Theme.of(context).colorScheme;
    final accent = ref.watch(accentColorProvider).valueOrNull ?? scheme.primary;
    final song = player.currentSong;
    final notifier = ref.read(playerStateProvider.notifier);
    final total = player.totalDuration ?? song?.duration ?? Duration.zero;
    final totalMs = total.inMilliseconds;
    final positionMs =
        player.position.inMilliseconds.clamp(0, totalMs <= 0 ? 0 : totalMs);
    final remaining = totalMs <= 0 ? Duration.zero : total - player.position;
    // 进度条形态跟随 设置 → 动效与视效（原来这里是普通 Slider，永远一条直线）。
    final motion = ref.watch(settingsProvider.select((s) => s.motion));

    String fmt(Duration d) {
      final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
      final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
      return d.inHours > 0 ? '${d.inHours}:$m:$s' : '$m:$s';
    }

    // v1.0.5 第三轮：常驻播放条做成真玻璃条。
    //
    // 它上面没有内容滑过，但**下面**就是首页第 1 层（封面氛围渐变 + 氛围粒子层）；
    // 粒子从条底下经过时会被 BackdropFilter 糊成横向流动的纹理，玻璃感才成立。
    // 关闭交换机 / 降级到 solid 时完全回到上一版的不透明条。
    final glassOn = ref.watch(
      appearanceStateProvider.select((s) => s.settings.glassBlurEnabled),
    );
    final glassDepth = ref.watch(glassDepthProvider);
    final wantGlass = glassOn && glassDepth != GlassDepth.solid;
    final wantBlur = glassOn && glassDepth == GlassDepth.blur;

    Widget bar = Container(
      height: AppLayout.playerBarHeight,
      decoration: BoxDecoration(
        // 必须保留 alpha：Color.alphaBlend 返回的是不透明色，直接当底色
        // 整条播放条就是实心的，BackdropFilter 糊了也看不见（本轮实测踩到）。
        color: wantGlass
            ? scheme.surface.withValues(
                alpha: GlassBlurController.barFillAlpha,
              )
            : scheme.surface,
        border: Border(
          top: BorderSide(color: scheme.onSurface.withValues(alpha: 0.07)),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Row(
        children: [
          // 左侧「封面 + 歌名/歌手」整块可点 → 播放页（用户要求：下面这张
          // 播放卡片点了也要进播放页，不能只有侧栏“正在播放”能点）。
          _OpenPlayer(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
          CoverThumb(song: song, size: 46, accent: accent),
          const SizedBox(width: 12),
          SizedBox(
            width: 190,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  song?.title ?? t('还没有播放'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  song?.artist ?? t('从曲库选一首开始'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: scheme.onSurface.withValues(alpha: 0.5),
                  ),
                ),
              ],
            ),
          ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          _BarIcon(
            icon: AppIcons.previous,
            onTap: song == null ? null : () => notifier.previous(),
          ),
          _BarIcon(
            icon: player.isPlaying ? AppIcons.pause : AppIcons.play,
            big: true,
            onTap: song == null ? null : () => notifier.togglePlay(),
          ),
          _BarIcon(
            icon: AppIcons.next,
            onTap: song == null ? null : () => notifier.next(),
          ),
          const SizedBox(width: 14),
          Text(
            fmt(Duration(milliseconds: positionMs)),
            style: TextStyle(
              fontSize: 10.5,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: scheme.onSurface.withValues(alpha: 0.5),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: StyledProgressBar(
                value: totalMs <= 0 ? 0 : positionMs / totalMs,
                style: motion.effectiveProgressStyle,
                color: accent,
                animate: motion.level != MotionLevel.off && player.isPlaying,
                lineWidth: motion.progressParams.lineWidth,
                amplitude: motion.progressParams.amplitude,
                height: 24,
                onChanged: song == null || totalMs <= 0
                    ? null
                    : (v) => notifier.seek(
                        Duration(milliseconds: (v * totalMs).round())),
              ),
            ),
          ),
          Text(
            '-${fmt(remaining)}',
            style: TextStyle(
              fontSize: 10.5,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: scheme.onSurface.withValues(alpha: 0.42),
            ),
          ),
          const SizedBox(width: 14),
          Icon(AppIcons.volume,
              size: 17, color: scheme.onSurface.withValues(alpha: 0.5)),
          SizedBox(
            width: 96,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
              ),
              child: Slider(
                value: player.volume.clamp(0.0, 1.0),
                activeColor: accent,
                inactiveColor: scheme.onSurface.withValues(alpha: 0.12),
                onChanged: (v) => notifier.setVolume(v),
              ),
            ),
          ),
        ],
      ),
    );

    if (!wantGlass) return bar;
    return RepaintBoundary(
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: wantBlur ? GlassBlurController.sigma : 0.01,
            sigmaY: wantBlur ? GlassBlurController.sigma : 0.01,
          ),
          child: bar,
        ),
      ),
    );
  }
}

class _BarIcon extends StatelessWidget {
  const _BarIcon({required this.icon, this.onTap, this.big = false});

  final IconData icon;
  final VoidCallback? onTap;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onTap != null;
    return HoverRegion(
      enabled: enabled,
      radius: 999,
      onSecondaryTap: null,
      child: Material(
        color: big
            ? (enabled
                ? scheme.onSurface.withValues(alpha: 0.86)
                : scheme.onSurface.withValues(alpha: 0.2))
            : Colors.transparent,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: big ? 38 : 34,
            height: big ? 38 : 34,
            child: Icon(
              icon,
              size: big ? 22 : 18,
              color: big
                  ? scheme.surface
                  : scheme.onSurface.withValues(
                      alpha: enabled ? 0.66 : 0.25),
            ),
          ),
        ),
      ),
    );
  }
}

/// 让一块区域点了就进播放页（含鼠标小手 + 悬停高亮）。
class _OpenPlayer extends StatelessWidget {
  const _OpenPlayer({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return HoverRegion(
      radius: 8,
      onTap: () {
        AppLog.i('ui', 'bar-open-player');
        context.push(RoutePaths.playPage);
      },
      child: child,
    );
  }
}
