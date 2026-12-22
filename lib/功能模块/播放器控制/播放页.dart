// 功能模块/播放器控制：播放页（点击直达，独立路由，不可滑动到达）。
//
// 对照 页面与导航规划 第五节：
//   5.1 简洁主区：大封面（呼吸光圈）+ 歌名歌手 + **播放逻辑循环切换按钮**（必做）
//       + 可拖进度条 + 上一首/播放暂停/下一首 + 队列/倍速/歌词入口；
//   5.2 专业音频面板（默认收起）：12 段 EQ / 音效节点链 / 输出设备——本阶段为
//       参数展示与接口位，DSP 与设备切换按规格"只建接口不硬做"；
//   5.3 队列：当前队列、点播、移除、清空（拖拽排序见队列面板说明）。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/音效快捷面板.dart';
import '../../共用组件/预设绑定面板.dart';
import '../../共用组件/歌曲操作菜单.dart';
import '../../共用组件/设计令牌.dart';
import '../../共用组件/桌面适配.dart';
import '../../共用组件/传输控件色.dart';
import '../../共用组件/动效进度条.dart';
import '../../核心层/常量/应用常量.dart';
import '../../数据层/数据模型/播放日常模型.dart' show PlayMode;
import '../../数据层/数据模型/动效视效模型.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../状态层/歌曲列表状态/歌单状态.dart';
import '../../状态层/音效状态/音效状态.dart';
import '../../状态层/取色状态/取色状态.dart';
import '../../状态层/取色状态/封面氛围取色状态.dart';
import '../../状态层/设置状态/设置状态.dart';
import '../../核心层/多语言/多语言服务.dart';
import '../../核心层/工具/应用日志.dart';

/// 播放页（PlayPage）。
class PlayPage extends ConsumerStatefulWidget {
  const PlayPage({super.key});

  @override
  ConsumerState<PlayPage> createState() => _PlayPageState();
}

class _PlayPageState extends ConsumerState<PlayPage>
    with SingleTickerProviderStateMixin {
  /// 封面呼吸/光圈（播放时缓慢起伏；暂停时停在低幅）。
  int _lastPctBand = -1;

  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 5),
    lowerBound: 0.96,
    upperBound: 1.04,
  );

  @override
  void initState() {
    super.initState();
    AppLog.i('ui', 'play-page-mount');
    // 桌面端封面不做呼吸缩放，但控制器一旦 repeat 就会 60fps 触发
    // AnimatedBuilder → 整页重建，白白吃掉帧预算（用户反馈"点着卡"）。
    if (!AppLayout.isDesktopPlatform) _breath.repeat(reverse: true);
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = ref.watch(playerStateProvider);
    final accent = ref.watch(accentColorProvider).valueOrNull;
    final scheme = Theme.of(context).colorScheme;
    final song = player.currentSong;
    final base = accent ?? scheme.primary;
    // 氛围取色：只作用于本页背景（导航/按钮/EQ 不碰）。关闭时 atmosphere 为 null。
    final atmosphere = coverSchemeOf(context, ref);
    final duration = player.totalDuration ?? song?.duration;
    final maxMs = (duration?.inMilliseconds ?? 0).toDouble();
    final valueMs = player.position.inMilliseconds
        .clamp(0, maxMs <= 0 ? 0 : maxMs.toInt())
        .toDouble();
    // 桌面：封面与控件整体限宽约 760 并居中，不再横跨整窗。
    final double sidePad = AppLayout.isDesktopPlatform
        ? 24 + ((MediaQuery.sizeOf(context).width - 760) / 2).clamp(0.0, 3000.0)
        : 24;

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          // 跟随封面：左上高光 → surfaceTop → surfaceBottom（primary→secondary 渐变）。
          // 关闭时回到原来的"强调色 16% 盖在表面色上"。
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: atmosphere == null
                ? [
                    base.withValues(alpha: 0.16),
                    scheme.surface,
                    scheme.surface,
                  ]
                : [
                    atmosphere.glow.withValues(alpha: 0.45),
                    atmosphere.surfaceTop,
                    atmosphere.surfaceBottom,
                  ],
            stops: const [0.0, 0.35, 1.0],
          ),
        ),
        // 底部压暗：播放控件/进度条压在上面也有对比。
        foregroundDecoration: atmosphere == null
            ? null
            : BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    atmosphere.lyricScrim.withValues(alpha: 0.0),
                    atmosphere.lyricScrim.withValues(alpha: 0.50),
                  ],
                  stops: const [0.58, 1.0],
                ),
              ),
        child: SafeArea(
          child: Column(
            children: [
              // 顶栏：返回 + 标题 + 更多
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 0),
                child: Row(
                  children: [
                    // 返回键做成看得见的圆形按钮（原来只有一个细箭头，
                    // 桌面上既难点也不像可点，用户以为"返回键没了"）。
                    Material(
                      color: scheme.onSurface.withValues(alpha: 0.06),
                      shape: const CircleBorder(),
                      child: IconButton(
                        icon: Icon(AppIcons.back,
                            size: 20,
                            color: scheme.onSurface.withValues(alpha: 0.85)),
                        onPressed: () => context.pop(),
                        tooltip: t('返回'),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        t('正在播放'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12.5,
                          letterSpacing: 1.2,
                          color: scheme.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                    ),
                    // 2026-12-17：歌词入口按用户要求移到底部
                    // 「更多」与「EQ 与音效」之间，顶栏只留倍速。
                    // 第十一批反馈："倍速按钮放到右上角，右上角三个点放下来"。
                    // 顶栏右侧现在是倍速入口（不再占据右上角的三个点）。
                    _TextAction(
                      icon: AppIcons.speed,
                      label:
                          '${player.speedConfig.safeSpeed.toStringAsFixed(1)}×',
                      onTap: () => _showSpeed(context, ref),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: GestureDetector(
                  // 用户要求：本页向左滑直接进入沉浸式界面看歌词（原"歌词"按钮已删）。
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragEnd: (details) {
                    final v = details.primaryVelocity ?? 0;
                    if (v < -260) {
                      context.push(RoutePaths.immersiveLyrics);
                    }
                  },
                  child: ListView(
                  // v0.9.7（用户截图标注）：封面整体上移——顶部留白压掉，
                  // 控件区往下挪并拉开间距，不再全挤在中间。
                  padding: EdgeInsets.fromLTRB(sidePad, 0, sidePad, 16),
                  children: [
                    const SizedBox(height: 2),
                    // 大封面 + 呼吸光圈
                    Center(
                      child: AnimatedBuilder(
                        animation: _breath,
                        builder: (context, child) => Transform.scale(
                          // 桌面端不做呼吸缩放：每帧 Transform 会让整个封面
                          // 子树重绘，弱机直接掉帧。
                          scale: (player.isPlaying &&
                                  !AppLayout.isDesktopPlatform)
                              ? _breath.value
                              : 1.0,
                          child: child,
                        ),
                        child: Container(
                          width: 248,
                          height: 248,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(28),
                            // 桌面端去掉封面的 42px 大阴影（软件光栅很贵）。
                            boxShadow: AppLayout.isDesktopPlatform
                                ? const []
                                : [
                                    BoxShadow(
                                      color: base.withValues(alpha: 0.22),
                                      blurRadius: 42,
                                      spreadRadius: 6,
                                    ),
                                  ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(28),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                CoverThumb(
                                  song: song,
                                  size: 248,
                                  radius: 28,
                                  accent: base,
                                ),
                                if (song == null)
                                  Center(
                                    child: Icon(AppIcons.note,
                                        size: 64,
                                        color: base.withValues(alpha: 0.5)),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 26),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                song?.title ?? t('未在播放'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.onSurface,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                song?.artist ?? '—',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: scheme.onSurface.withValues(alpha: 0.55),
                                ),
                              ),
                            ],
                          ),
                        ),
                        // 收藏/喜欢 两个独立状态（书签=收藏，红心=喜欢）
                        _StatefulIcon(
                          songId: song?.songId,
                          kind: _MarkKind.favorite,
                        ),
                        _StatefulIcon(
                          songId: song?.songId,
                          kind: _MarkKind.like,
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    // 进度条（可拖；形态跟随 设置 → 动效与视效 的选择）。
                    Builder(builder: (context) {
                      final motion = ref.watch(
                          settingsProvider.select((s) => s.motion));
                      // 诊断钩子：进度条所处的形态与推进值（排查“一直是直线”
                      // “不跟设置走”时看这条日志，10% 一跳，不刷屏）。
                      final pct = maxMs <= 0
                          ? 0
                          : ((valueMs / maxMs) * 100).floor();
                      if (pct ~/ 10 != _lastPctBand) {
                        _lastPctBand = pct ~/ 10;
                        AppLog.i('ui', 'progress-style',
                            detail:
                                '${valueMs.round()}ms/$maxMs ms pct=$pct '
                                'style=${motion.effectiveProgressStyle.name} '
                                'playing=${player.isPlaying}');
                      }
                      return StyledProgressBar(
                        value: maxMs <= 0 ? 0 : (valueMs / maxMs),
                        style: motion.effectiveProgressStyle,
                        animate: motion.level != MotionLevel.off &&
                            player.isPlaying,
                        lineWidth: motion.progressParams.lineWidth,
                        amplitude: motion.progressParams.amplitude,
                        height: 34,
                        onChanged: maxMs <= 0
                            ? null
                            : (v) => ref
                                .read(playerStateProvider.notifier)
                                .seek(Duration(
                                    milliseconds: (v * maxMs).round())),
                      );
                    }),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(_fmt(player.position),
                              style: TextStyle(
                                  fontSize: 10.5,
                                  color: scheme.onSurface.withValues(alpha: 0.45))),
                          Text(_fmt(duration),
                              style: TextStyle(
                                  fontSize: 10.5,
                                  color: scheme.onSurface.withValues(alpha: 0.45))),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    // 核心播控 + 播放逻辑按钮
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _ModeCycleButton(mode: player.mode),
                        _BigControl(
                          icon: AppIcons.previous,
                          size: 34,
                          color: transportControlColor(context, accent),
                          onTap: song == null
                              ? null
                              : () => ref
                                  .read(playerStateProvider.notifier)
                                  .previous(),
                        ),
                        _PlayCircle(
                          playing: player.isPlaying,
                          enabled: song != null,
                          onTap: () => ref
                              .read(playerStateProvider.notifier)
                              .togglePlay(),
                          color: base,
                        ),
                        _BigControl(
                          icon: AppIcons.next,
                          size: 34,
                          color: transportControlColor(context, accent),
                          onTap: song == null
                              ? null
                              : () =>
                                  ref.read(playerStateProvider.notifier).next(),
                        ),
                        _BigControl(
                          icon: AppIcons.queue,
                          size: 24,
                          onTap: () => _showQueue(context, ref),
                        ),
                      ],
                    ),
                    const SizedBox(height: 28),
                    // 次级入口：更多（三点，从右上角挪下来） / 音效调节
                    // （"歌词"入口已按用户要求移除：本页向左滑即进入沉浸式界面看歌词；
                    //   倍速已上移到右上角，底部不再重复出现）
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _TextAction(
                          icon: AppIcons.more,
                          label: t('更多'),
                          onTap: song == null
                              ? () {}
                              : () => showSongActions(context, ref, song),
                        ),
                        // 歌词入口：用户要求放在「更多」与「EQ 与音效」中间，
                        // 点一下直接进沉浸式歌词页（桌面不再靠横滑）。
                        _TextAction(
                          icon: AppIcons.lyrics,
                          label: t('歌词'),
                          onTap: () {
                            AppLog.i('ui', 'open-lyrics-arrow');
                            context.push(RoutePaths.immersiveLyrics);
                          },
                        ),
                        // 均衡器 + 音效已合并为单一入口（进入后按 总开关 → 绑定 → EQ → 音效链 排列）。
                        _TextAction(
                          icon: AppIcons.equalizer,
                          label: t('EQ 与音效'),
                          onTap: () => _showProPanel(context, ref),
                        ),
                      ],
                    ),
                  ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _fmt(Duration? d) {
    if (d == null) return '--:--';
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  // ── 队列面板 ──
  Future<void> _showQueue(BuildContext context, WidgetRef ref) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => Consumer(
        builder: (context, ref, _) {
          final p = ref.watch(playerStateProvider);
          final scheme = Theme.of(context).colorScheme;
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.6,
            maxChildSize: 0.92,
            builder: (context, controller) => Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 10, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          t('播放队列 · {0} 首').replaceAll('{0}', '${p.queue.length}'),
                          style: const TextStyle(fontSize: 14),
                        ),
                      ),
                      TextButton(
                        onPressed: p.queue.isEmpty
                            ? null
                            : () async {
                                await ref
                                    .read(playerStateProvider.notifier)
                                    .clearQueue();
                                if (sheetContext.mounted) {
                                  Navigator.pop(sheetContext);
                                }
                              },
                        child: Text(t('清空'),
                            style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: p.queue.isEmpty
                      ? EmptyHint(
                          icon: AppIcons.queue,
                          message: t('队列为空\n去曲库播放几首歌'),
                        )
                      : ListView.builder(
                          controller: controller,
                          itemCount: p.queue.length,
                          itemBuilder: (context, index) {
                            final song = p.queue[index];
                            final isCurrent = index == p.currentIndex;
                            return ListTile(
                              dense: true,
                              leading: Icon(
                                isCurrent
                                    ? Icons.play_arrow_rounded
                                    : AppIcons.note,
                                size: 18,
                                color: isCurrent
                                    ? scheme.primary
                                    : scheme.onSurface.withValues(alpha: 0.4),
                              ),
                              title: Text(
                                song.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: isCurrent
                                      ? scheme.primary
                                      : scheme.onSurface,
                                ),
                              ),
                              subtitle: Text(
                                song.artist ?? t('未知歌手'),
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color:
                                      scheme.onSurface.withValues(alpha: 0.45),
                                ),
                              ),
                              trailing: isCurrent
                                  ? null
                                  : IconButton(
                                      icon: Icon(AppIcons.close,
                                          size: 16,
                                          color: scheme.onSurface
                                              .withValues(alpha: 0.4)),
                                      onPressed: () => ref
                                          .read(playerStateProvider.notifier)
                                          .removeAt(index),
                                    ),
                              onTap: () {
                                ref
                                    .read(playerStateProvider.notifier)
                                    .playAt(index);
                                Navigator.pop(sheetContext);
                              },
                            );
                          },
                        ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    t('拖拽排序将在队列交互层接入（当前支持点播/移除/清空）'),
                    style: TextStyle(
                      fontSize: 10,
                      color: scheme.onSurface.withValues(alpha: 0.35),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    // 显式引用，避免未使用告警（初始快照仅用于将来埋点）。
  }

  // ── 倍速面板 ──
  Future<void> _showSpeed(BuildContext context, WidgetRef ref) async {
    double value = ref.read(playerStateProvider).speedConfig.safeSpeed;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) {
          final scheme = Theme.of(context).colorScheme;
          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(t('播放速度  {0}×').replaceAll('{0}', '${value.toStringAsFixed(1)}'),
                      style: TextStyle(fontSize: 14, color: scheme.onSurface)),
                  Slider(
                    value: value,
                    min: 0.5,
                    max: 2.0,
                    divisions: 15,
                    label: '${value.toStringAsFixed(1)}×',
                    onChanged: (v) {
                      setSheetState(() => value = v);
                      ref.read(playerStateProvider.notifier).setSpeed(v);
                    },
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final preset in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
                        ActionChip(
                          label: Text('$preset×',
                              style: const TextStyle(fontSize: 11.5)),
                          onPressed: () {
                            setSheetState(() => value = preset);
                            ref
                                .read(playerStateProvider.notifier)
                                .setSpeed(preset);
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // ── EQ 与音效（合并入口） ──
  //
  // 用户要求：播放页里原本分开的「均衡器」「音效」两个入口合并成一个；
  // 进入后自上而下依次是：① EQ 与音效总开关 → ② 绑定歌曲/曲库 →
  // ③ EQ 调节 → ④ 音效节点链。四段共用同一个 effectStateProvider，
  // 和沉浸页弹窗、设置页改哪边都同步。
  Future<void> _showProPanel(BuildContext context, WidgetRef ref) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.78,
        maxChildSize: 0.95,
        builder: (sheetContext, controller) {
          final scheme = Theme.of(sheetContext).colorScheme;
          return Consumer(
            builder: (sheetContext, ref, _) {
              final data = ref.watch(effectStateProvider);
              final fx = ref.read(effectStateProvider.notifier);
              // 总开关 = EQ 开着 且 音效链没被旁路；拨一下两边一起改。
              final masterOn = data.eq.enabled && !data.chain.bypassed;
              final sectionStyle = TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface.withValues(alpha: 0.62),
              );
              return ListView(
                controller: controller,
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 26),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(t('EQ 与音效'),
                            style: const TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w600)),
                      ),
                      Text(t('改动立即生效'),
                          style: TextStyle(
                              fontSize: 10,
                              color:
                                  scheme.onSurface.withValues(alpha: 0.4))),
                    ],
                  ),
                  const SizedBox(height: 12),
                  // ① 总开关：一条控住 EQ 与整条音效链。
                  SoftCard(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(t('EQ 与音效总开关'),
                                  style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500)),
                              Text(
                                masterOn
                                    ? t('已开启：EQ 与音效链同时生效')
                                    : t('已关闭：EQ 与整条音效链一起旁路'),
                                style: TextStyle(
                                    fontSize: 10.5,
                                    color: scheme.onSurface
                                        .withValues(alpha: 0.45)),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: masterOn,
                          onChanged: (v) async {
                            await fx.setEqEnabled(v);
                            await fx.setChainBypassed(!v);
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  // ② 绑定歌曲 / 曲库（绑定的是整条 EQ + 音效链）。
                  Text(t('绑定歌曲 / 曲库'), style: sectionStyle),
                  const PresetBindingBar(dense: true),
                  const SizedBox(height: 16),
                  // ③ EQ 调节（12 段 + 预设 + 预增益）。
                  Text(t('EQ 调节'), style: sectionStyle),
                  const SizedBox(height: 6),
                  const SoftCard(
                    padding: EdgeInsets.fromLTRB(12, 6, 12, 10),
                    child: EqQuickPanel(compact: false, showBindingBar: false),
                  ),
                  const SizedBox(height: 16),
                  // ④ 音效节点链（真实滤镜节点，逐个开关与加链）。
                  Text(t('音效节点链'), style: sectionStyle),
                  const SizedBox(height: 6),
                  const SoftCard(
                    padding: EdgeInsets.fromLTRB(12, 6, 12, 10),
                    child: EffectChainPanel(),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    t('音频输出：本机扬声器 / 耳机（跟随系统音频路由与蓝牙切换）。'),
                    style: TextStyle(
                        fontSize: 10.5,
                        height: 1.5,
                        color: scheme.onSurface.withValues(alpha: 0.4)),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

// ───────────────────────────── 局部控件 ─────────────────────────────

/// 播放逻辑循环切换按钮（单按钮四态：顺序→单曲→列表→随机→顺序）。
///
/// 长按显示当前模式名称说明（规格明确要求，不是独立"回放"按钮）。
class _ModeCycleButton extends ConsumerWidget {
  const _ModeCycleButton({required this.mode});

  final PlayMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final icon = switch (mode) {
      PlayMode.sequential => AppIcons.modeSequential,
      PlayMode.singleLoop => AppIcons.modeSingleLoop,
      PlayMode.listLoop => AppIcons.modeListLoop,
      PlayMode.shuffle => AppIcons.modeShuffle,
    };
    final label = ref.read(playerStateProvider).modeLabel;
    return Tooltip(
      message: label,
      child: InkResponse(
        onTap: () => ref.read(playerStateProvider.notifier).cyclePlayMode(),
        onLongPress: () {
          ScaffoldMessenger.of(context)
            ..clearSnackBars()
            ..showSnackBar(SnackBar(
              content: Text(t('当前播放逻辑：{0}').replaceAll('{0}', '${label}')),
              duration: const Duration(seconds: 2),
            ));
        },
        radius: 24,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(
            icon,
            size: 22,
            color: mode == PlayMode.sequential
                ? scheme.onSurface.withValues(alpha: 0.55)
                : scheme.primary,
          ),
        ),
      ),
    );
  }
}

class _BigControl extends StatelessWidget {
  const _BigControl({
    required this.icon,
    required this.size,
    this.onTap,
    this.color,
  });

  final IconData icon;
  final double size;
  final VoidCallback? onTap;

  /// 前景色（传输控件统一"与背景反明度反色相"）；null 时用中性字色。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkResponse(
      onTap: onTap,
      radius: 30,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Icon(
          icon,
          size: size,
          color: onTap == null
              ? scheme.onSurface.withValues(alpha: 0.25)
              : (color ?? scheme.onSurface.withValues(alpha: 0.8)),
        ),
      ),
    );
  }
}

class _PlayCircle extends StatelessWidget {
  const _PlayCircle({
    required this.playing,
    required this.onTap,
    required this.color,
    this.enabled = true,
  });

  final bool playing;
  final VoidCallback onTap;
  final Color color;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color.withValues(alpha: enabled ? 0.9 : 0.2),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: enabled ? onTap : null,
        child: SizedBox(
          width: 66,
          height: 66,
          child: Icon(
            playing ? AppIcons.pause : AppIcons.play,
            size: 36,
            color: enabled
                ? Theme.of(context).colorScheme.onPrimary
                : Colors.white70,
          ),
        ),
      ),
    );
  }
}

class _TextAction extends StatelessWidget {
  const _TextAction({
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
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadii.chip),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            Icon(icon, size: 16, color: scheme.onSurface.withValues(alpha: 0.55)),
            const SizedBox(width: 5),
            Text(label,
                style: TextStyle(
                    fontSize: 11, color: scheme.onSurface.withValues(alpha: 0.6))),
          ],
        ),
      ),
    );
  }
}

enum _MarkKind { favorite, like }

/// 收藏/喜欢 图标（两个独立状态，互不联动）。
class _StatefulIcon extends ConsumerWidget {
  const _StatefulIcon({required this.songId, required this.kind});

  final String? songId;
  final _MarkKind kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final marks = ref.watch(playlistStateProvider);
    final id = songId;
    final active = id != null &&
        (kind == _MarkKind.favorite
            ? marks.favorites.contains(id)
            : marks.likes.contains(id));
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      visualDensity: VisualDensity.compact,
      icon: Icon(
        kind == _MarkKind.favorite
            ? (active ? AppIcons.bookmarkFilled : AppIcons.bookmark)
            : (active ? AppIcons.heartFilled : AppIcons.heart),
        size: 20,
        color: active
            ? (kind == _MarkKind.favorite
                ? AppColors.bookmarkGold
                : AppColors.heartRed)
            : scheme.onSurface.withValues(alpha: 0.55),
      ),
      onPressed: id == null
          ? null
          : () async {
              final notifier = ref.read(playlistStateProvider.notifier);
              if (kind == _MarkKind.favorite) {
                await notifier.toggleFavorite(id);
              } else {
                await notifier.toggleLike(id);
              }
            },
    );
  }
}
