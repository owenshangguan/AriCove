// 功能模块/播放器控制：迷你播放条（常驻底部，有歌时出现）。
//
// 显示：封面 + 歌名/歌手 + 上一首 / 播放暂停 / 下一首；点整条进播放页。
// 数据只读播放器状态层；不缓存副本。
//
// v0.10 调整（用户反馈）：
//   · "把首页底部那个小播放器里面的 上一首下一首 播放/暂停的控件再做大一点"
//     → 封面 34→44，播放键 24→32 并给了实心圆底，上一首/下一首 22→28，
//       触控区统一 44×44（不再靠 visualDensity 挤成小点）；
//   · 控件颜色统一走"与背景反明度反色相"（见 共用组件/传输控件色.dart）。

import 'package:flutter/material.dart';

import '../../核心层/多语言/多语言服务.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/设计令牌.dart';
import '../../共用组件/传输控件色.dart';
import '../../核心层/常量/应用常量.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../状态层/取色状态/取色状态.dart';

/// 迷你播放条（MiniPlayerBarStub：沿用原类名以兼容既有路由/测试引用）。
class MiniPlayerBarStub extends ConsumerWidget {
  const MiniPlayerBarStub({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(playerStateProvider);
    final song = player.currentSong;
    if (song == null) return const SizedBox.shrink();
    final accent = ref.watch(accentColorProvider).valueOrNull;
    final scheme = Theme.of(context).colorScheme;
    final control = transportControlColor(context, accent);

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: Material(
          color: Theme.of(context).brightness == Brightness.dark
              ? AppColors.darkSurface
              : AppColors.lightSurface,
          borderRadius: BorderRadius.circular(999),
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: () => context.push(RoutePaths.playPage),
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: scheme.onSurface.withValues(alpha: 0.07),
                ),
              ),
              child: Row(
                children: [
                  CoverThumb(song: song, size: 44, radius: 999, accent: accent),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: scheme.onSurface)),
                        const SizedBox(height: 1),
                        Text(song.artist ?? t('未知歌手'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 11,
                                color: scheme.onSurface.withValues(alpha: 0.5))),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  _TransportButton(
                    icon: AppIcons.previous,
                    size: 28,
                    color: control,
                    onTap: () =>
                        ref.read(playerStateProvider.notifier).previous(),
                  ),
                  const SizedBox(width: 2),
                  // 播放/暂停：实心圆底，一眼能找到，也符合"做大一点"。
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: Material(
                      color: control.withValues(alpha: 0.14),
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () =>
                            ref.read(playerStateProvider.notifier).togglePlay(),
                        child: Icon(
                          player.isPlaying ? AppIcons.pause : AppIcons.play,
                          size: 30,
                          color: control,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  _TransportButton(
                    icon: AppIcons.next,
                    size: 28,
                    color: control,
                    onTap: () => ref.read(playerStateProvider.notifier).next(),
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

/// 统一的传输控件触控区（44×44，图标大小可调）。
class _TransportButton extends StatelessWidget {
  const _TransportButton({
    required this.icon,
    required this.color,
    required this.onTap,
    this.size = 26,
  });

  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 44,
      height: 44,
      child: InkResponse(
        radius: 22,
        onTap: onTap,
        child: Icon(icon, size: size, color: color),
      ),
    );
  }
}
