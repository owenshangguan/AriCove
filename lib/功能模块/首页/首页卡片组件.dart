// 首页信息卡片组件（对照首页草图 4 张的分区）。
//
// 布局顺序（草图）：
//   正在播放卡（小封面 + 歌名歌手 + 播控 + 大表情圆）
//   问候条（云朵 + 问候语 + 小表情）
//   歌词卡（歌名 + 装饰律动 + 歌词预览 + 播控）
//   搜索行（搜索框 + 扫描 + 三点）
//   2×2 快捷方块（我喜欢的 / 最近播放 / 随机漫游 / 本地音乐）
//
// 本文件只做展示与点击回调；数据全部来自状态层 Provider，不缓存副本。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../共用组件/手绘表情与律动.dart';
import '../../共用组件/动效进度条.dart';
import '../../共用组件/基础卡片.dart';
import '../../共用组件/动效反馈.dart';
import '../../共用组件/设计令牌.dart';
import '../../核心层/常量/应用常量.dart';
import '../../核心层/工具/对比色工具.dart';
import '../../核心层/工具/歌词行.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../状态层/取色状态/取色状态.dart';
import '../../状态层/歌词状态/歌词状态.dart';
import '../../数据层/数据模型/播放日常模型.dart' show PlayMode;
import '../../数据层/数据模型/歌曲模型.dart';
import '../../数据层/数据模型/动效视效模型.dart';
import '../../数据层/数据模型/问候与天气模型.dart';
import '../../数据层/取数仓库/天气服务实现.dart';
import '../../数据层/取数仓库/问候与天气服务.dart';
import '../../状态层/设置状态/设置状态.dart';
import '../../状态层/歌曲列表状态/歌曲列表状态.dart';
import '../../状态层/歌曲列表状态/歌单状态.dart';
import '../../状态层/问候状态/问候状态.dart';
import '首页界面状态.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 正在播放卡（NowPlayingCard）。
///
/// v0.9.4（用户反馈）：**去掉卡里的上一曲/播放/下一曲**——首页不是遥控器，
/// 顶卡只回答"现在听什么、唱到哪一句"。播控统一放在底部播放卡（贴底那条）。
class NowPlayingCard extends ConsumerWidget {
  const NowPlayingCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(playerStateProvider);
    final scheme = Theme.of(context).colorScheme;
    final accent = ref.watch(accentColorProvider).valueOrNull;
    final song = player.currentSong;

    return SoftCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 14, 16),
      onTap: () => context.push(RoutePaths.playPage),
      child: Row(
        children: [
          _BreathingCover(song: song, accent: accent),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  song?.title ?? t('还没有播放'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  song == null
                      ? t('从曲库选一首开始')
                      : (song.artist ?? t('未知歌手')),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
                const SizedBox(height: 6),
                // 这里显示歌词（原先是三个播控按钮的位置）。
                _NowPlayingLyric(
                  songId: song?.songId,
                  accent: accent ?? scheme.primary,
                  idleText: song == null ? t('歌词会显示在这里') : null,
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          // 大表情圆：第十一批反馈——随机轮换正向积极表情（含动物头像），
          // 缓慢转动如专辑；仍是全页唯一表情容器。
          GestureDetector(
            onTap: () => _showFaceHint(context),
            child: Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: (accent ?? scheme.primary).withValues(alpha: 0.10),
                border: Border.all(
                  color: (accent ?? scheme.primary).withValues(alpha: 0.22),
                ),
              ),
              child: Center(
                child: RotatingFaceWheel(
                  size: 52,
                  color: accent ?? scheme.primary,
                  // 播放时如专辑缓慢转动，暂停即停（不空转耗电）。
                  active: player.isPlaying,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showFaceHint(BuildContext context) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(t('表情容器：后续可替换为动画桌宠 / AI 助手入口')),
          duration: Duration(seconds: 2),
        ),
      );
  }
}

/// 顶卡里的"当前歌词行"：只在这块小区域订阅播放进度，
/// 避免整张卡每秒重建（首页是横滑手势最频繁的页面）。
class _NowPlayingLyric extends ConsumerWidget {
  const _NowPlayingLyric({
    required this.songId,
    required this.accent,
    this.idleText,
  });

  final String? songId;
  final Color accent;
  final String? idleText;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final lyrics = ref.watch(lyricsStateProvider);
    final position = ref.watch(playerStateProvider.select((s) => s.position));

    final String text;
    var muted = false;
    if (idleText != null) {
      text = idleText!;
      muted = true;
    } else if (lyrics.status == LyricsLoadStatus.loading) {
      text = t('歌词加载中…');
      muted = true;
    } else if (lyrics.status == LyricsLoadStatus.empty ||
        lyrics.rawText == null) {
      text = t('这首歌没有歌词');
      muted = true;
    } else {
      text = lyricLineAt(lyrics.rawText, position) ?? t('这首歌没有歌词');
      muted = text == t('这首歌没有歌词');
    }

    return Text(
      text,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 12.5,
        height: 1.45,
        fontWeight: muted ? FontWeight.w400 : FontWeight.w500,
        color: muted ? scheme.onSurface.withValues(alpha: 0.42) : accent,
      ),
    );
  }
}

/// 正在播放卡封面：播放中轻微"呼吸"（可在 设置 → 动效与视效 关闭）。
class _BreathingCover extends ConsumerStatefulWidget {
  const _BreathingCover({required this.song, required this.accent});

  final Song? song;
  final Color? accent;

  @override
  ConsumerState<_BreathingCover> createState() => _BreathingCoverState();
}

class _BreathingCoverState extends ConsumerState<_BreathingCover>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
    lowerBound: 0.985,
    upperBound: 1.03,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  void _sync() {
    if (!mounted) return;
    final motion = ref.read(settingsProvider).motion;
    final playing = ref.read(playerStateProvider).isPlaying;
    final enabled = motion.level == MotionLevel.full &&
        motion.coverBreathing &&
        playing &&
        widget.song != null;
    if (enabled) {
      if (!_controller.isAnimating) _controller.repeat(reverse: true);
    } else {
      _controller.stop();
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 播放/设置变化时重算是否呼吸（不重建封面本身）。
    ref.listen(playerStateProvider.select((s) => s.isPlaying), (_, __) => _sync());
    ref.listen(
        settingsProvider.select((s) => s.motion.coverBreathing), (_, __) => _sync());
    return ScaleTransition(
      scale: _controller,
      child: CoverThumb(song: widget.song, size: 64, accent: widget.accent),
    );
  }
}

/// 问候条（GreetingStrip）。
///
/// 返工指令整改1：
///   · 纯图形云朵（SVG 风 Icon），**不带卡片背板**，云在左、问候语在右侧横排；
///   · 不再放第二个表情——表情只在"正在播放卡"的圆形容器出现一次。
class GreetingStrip extends ConsumerWidget {
  const GreetingStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final greeting = ref.watch(greetingStateProvider);
    final scheme = Theme.of(context).colorScheme;
    final accent = ref.watch(accentColorProvider).valueOrNull;

    return GestureDetector(
      // 点问候条 = 直接取天气（首次会弹"定位 / 手动城市"选择并申请权限）；
      // 长按才进设置页调问候语与天气展示开关。
      onTap: () => _showWeatherSheet(context, ref),
      onLongPress: () => context.push(
        '${RoutePaths.settings}/${RoutePaths.greetingSub}',
      ),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          children: [
            // 纯图形云朵（无背板、无描边容器）。
            Icon(
              greeting.settings.cachedWeather == null
                  ? Icons.cloud_outlined
                  : Icons.cloud_queue_rounded,
              size: 30,
              color: (accent ?? scheme.primary).withValues(alpha: 0.85),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // v0.12 批次：主行仍是天气，副行恢复问候语
                  //（联网时结合天气扩充轮播池；离线只用时段基础问候语）。
                  Text(
                    greeting.settings.cachedWeather == null
                        ? t('点这里取当地天气')
                        : '${greeting.settings.cachedWeather!.shortText}'
                            '${greeting.settings.cachedWeather!.cityName == null ? '' : ' · ${greeting.settings.cachedWeather!.cityName}'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      fontWeight: FontWeight.w500,
                      color: scheme.onSurface.withValues(alpha: 0.88),
                    ),
                  ),
                  Text(
                    greetingOf(DateTime.now(), greeting.settings.cachedWeather),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.4,
                      color: scheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                  // 批次13反馈：桌面不显示"天气为缓存数据"提示（桌面追求美观）。
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 取天气：定位（自动申请权限）或手动填城市。
  Future<void> _showWeatherSheet(
      BuildContext context, WidgetRef ref) async {
    final notifier = ref.read(greetingStateProvider.notifier);
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.only(bottom: 6),
              child: Text(t('查看天气'),
                  style:
                      TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            ),
            ListTile(
              leading: const Icon(Icons.my_location_rounded, size: 20),
              title: Text(t('用当前定位'),
                  style: TextStyle(fontSize: 13.5)),
              subtitle: Text(t('会向系统申请定位权限（只取城市级位置，不后台定位）'),
                  style: TextStyle(fontSize: 11)),
              onTap: () => Navigator.pop(sheetContext, 'location'),
            ),
            ListTile(
              leading:
                  const Icon(Icons.edit_location_alt_outlined, size: 20),
              title: Text(t('手动填城市'),
                  style: TextStyle(fontSize: 13.5)),
              subtitle: Text(t('不需要任何权限'),
                  style: TextStyle(fontSize: 11)),
              onTap: () => Navigator.pop(sheetContext, 'city'),
            ),
            ListTile(
              leading: const Icon(Icons.close_rounded, size: 20),
              title: Text(t('暂不需要'),
                  style: TextStyle(fontSize: 13.5)),
              onTap: () => Navigator.pop(sheetContext),
            ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted) return;

    try {
      if (choice == 'location') {
        final status = await weatherService.requestLocationPermission();
        if (!context.mounted) return;
        if (status == LocationPermissionStatus.unsupported) {
          _toast(context, t('当前平台不支持定位，请改用手动填城市'));
          return;
        }
        if (status != LocationPermissionStatus.granted) {
          _toast(context, t('没有定位权限：可到系统设置开启，或改用手动填城市'));
          return;
        }
        await notifier.setConsent(WeatherConsent.useLocation);
        final snapshot = await weatherService.fetchByLocation();
        await notifier.applyWeather(snapshot);
        if (context.mounted) {
          _toast(context,
              '${snapshot.cityName ?? t('当前城市')}：${snapshot.shortText}');
        }
      } else {
        final city = await showDialog<String>(
          context: context,
          builder: (dialogContext) {
            final controller = TextEditingController(text: t('北京'));
            return AlertDialog(
              title: Text(t('填城市')),
              content: TextField(
                controller: controller,
                autofocus: true,
                decoration: InputDecoration(hintText: t('如：杭州')),
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: Text(t('取消'))),
                FilledButton(
                    onPressed: () =>
                        Navigator.pop(dialogContext, controller.text.trim()),
                    child: Text(t('查询'))),
              ],
            );
          },
        );
        if (city == null || city.isEmpty) return;
        final snapshot = await weatherService.fetchByCity(city);
        await notifier.setManualCity(city);
        await notifier.applyWeather(snapshot);
        if (context.mounted) {
          _toast(context,
              '${snapshot.cityName ?? city}：${snapshot.shortText}');
        }
      }
    } on WeatherException catch (e) {
      if (context.mounted) _toast(context, e.message);
    } catch (e) {
      if (context.mounted) _toast(context, t('取天气失败：{0}').replaceAll('{0}', '$e'));
    }
  }

  void _toast(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
          content: Text(message), duration: const Duration(seconds: 3)));
  }
}

/// 底部播放卡（BottomPlayerCard）：常驻播放条，悬浮在页码点上方。
///
/// v0.9.7（用户反馈）：不再贴屏幕最底（之前只圆上角、下圆角被屏幕边缘截断），
/// 现在整体上移、四角圆角完整显示，下边缘紧挨底部 4 个页码指示点的上方。
///   · 卡片下边缘贴到屏幕最底（下方只留系统手势条的安全区），不再是"悬在半空"；
///   · 去掉卡里的歌词文字、去掉右下角那个孤零零的播放图标；
///   · 播控改到**右上角**：上一曲 / 播放暂停 / 下一曲；
///   · 歌名过长不能顶到控件上：标题放在左侧 Expanded 内单行省略，
///     控件的宽度先被占住，标题只会在自己那一格里被截断；
///   · 卡里加了一条真实播放进度条（可拖动 seek）。
class BottomPlayerCard extends ConsumerWidget {
  const BottomPlayerCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(playerStateProvider);
    final scheme = Theme.of(context).colorScheme;
    final accent = ref.watch(accentColorProvider).valueOrNull;
    final song = player.currentSong;
    final mq = MediaQuery.of(context);
    final bottomInset = mq.padding.bottom;

    final notifier = ref.read(playerStateProvider.notifier);

    return Padding(
      // 底部上移：页码点在 bottom: 4 + safeArea 处、点击热区高 28（视觉 6），再留 4 间距，
      // 播放卡下边缘正好"紧挨"页码点上方，四角圆角都能完整显示不被截断。
      padding: EdgeInsets.fromLTRB(
        AppSpacing.page,
        0,
        AppSpacing.page,
        bottomInset + 32,
      ),
      child: SoftCard(
        // 上移后不再贴底，四角都圆，下圆角不会被屏幕边缘切掉。
        borderRadius: BorderRadius.circular(22),
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 14),
        color: (accent ?? scheme.primary).withValues(alpha: 0.06),
        onTap: () => context.push(RoutePaths.playPage),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                CoverThumb(song: song, size: 34, accent: accent),
                const SizedBox(width: 10),
                // 标题/歌手在控件左侧的独立格子里，超长自己省略，不侵占控件区域。
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        song?.title ?? t('还没有播放'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        song == null
                            ? t('从曲库选一首开始')
                            : (song.artist ?? t('未知歌手')),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: scheme.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                // 右上角播控：上一曲 / 播放暂停 / 下一曲。
                // v0.12 批次：按钮加大 + 恒定强反差（黑圆底压暗一小块背景，
                // 白色图标带阴影——白背景/黑背景/封面图上都看得清）；
                // 没歌可播时点击也给反馈（提示去选歌），不再"点了没反应"。
                _BarControl(
                  icon: AppIcons.previous,
                  size: 26,
                  onTap: song == null
                      ? () => _noSongToast(context)
                      : () => notifier.previous(),
                ),
                _PlayPauseButton(
                  playing: player.isPlaying,
                  enabled: song != null,
                  size: 40,
                  onTap: () => notifier.togglePlay(),
                ),
                _BarControl(
                  icon: AppIcons.next,
                  size: 26,
                  onTap: song == null
                      ? () => _noSongToast(context)
                      : () => notifier.next(),
                ),
              ],
            ),
            const SizedBox(height: 6),
            _BarProgress(
              position: player.position,
              total: player.totalDuration ??
                  player.currentSong?.duration ??
                  Duration.zero,
              accent: accent ?? scheme.primary,
              enabled: song != null,
              // 用用户在"动效视效"里选的那一种形态（之前恒为直线，选了也没用）。
              style: ref
                  .watch(settingsProvider.select((s) => s.motion))
                  .effectiveProgressStyle,
              animate: ref.watch(
                      settingsProvider.select((s) => s.motion.level)) !=
                  MotionLevel.off,
              onSeek: (d) => notifier.seek(d),
            ),
          ],
        ),
      ),
    );
  }
}

/// 进度条（跟随"动效视效"里选的形态；拖动/点击可定位）。
///
/// v0.9.6：之前这里写死 LinearProgressIndicator，设置里换什么都还是直线；
/// 现在直接交给 StyledProgressBar（与播放页同一个组件、同一份设置）。
class _BarProgress extends StatelessWidget {
  const _BarProgress({
    required this.position,
    required this.total,
    required this.accent,
    required this.enabled,
    required this.onSeek,
    required this.style,
    required this.animate,
  });

  final Duration position;
  final Duration total;
  final Color accent;
  final bool enabled;
  final ValueChanged<Duration> onSeek;
  final ProgressBarStyle style;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final totalMs = total.inMilliseconds;
    final value = totalMs <= 0
        ? 0.0
        : (position.inMilliseconds / totalMs).clamp(0.0, 1.0);
    return SizedBox(
      height: 20,
      child: StyledProgressBar(
        value: value,
        style: style,
        color: accent,
        animate: animate && enabled,
        height: 20,
        lineWidth: 3,
        onChanged: enabled && totalMs > 0
            ? (v) => onSeek(Duration(milliseconds: (totalMs * v).round()))
            : null,
      ),
    );
  }
}

/// 没歌可播时点播控的反馈（用户要求"任何情况点击都要给出反馈"）。
void _noSongToast(BuildContext context) {
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(
      content: Text(t('还没有在播的歌——去曲库选一首，或点播放键随机起播')),
      duration: Duration(seconds: 2),
    ));
}

/// 底部播放卡里的图标按钮（v0.12：黑圆底 + 白图标，恒定强反差）。
///
/// 之前的颜色跟着 `scheme.onSurface` 走，浅色主题 + 亮背景的卡上
/// 几乎看不见（用户反馈"有些背景下根本看不见"）。现在固定：
/// 圆形半透明黑底（把背后任何亮的东西压暗一档）+ 白色图标 + 轻阴影，
/// 无论首页背景是浅色、深色还是照片，图标都保持"黑底白字"的高对比。
class _BarControl extends StatelessWidget {
  const _BarControl({required this.icon, this.size = 26, this.onTap});

  final IconData icon;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Material(
        color: Colors.black.withValues(alpha: 0.32),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Icon(
              icon,
              size: size,
              color: Colors.white,
              shadows: const [
                Shadow(blurRadius: 3, color: Color(0x99000000)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 搜索行（SearchRow）：搜索框 + 三点菜单。
///
/// v0.9.4（用户反馈）：右边那个"搜本地/扫描"圆钮挪到左一屏歌单库去了，
/// 顶栏右上角的三点菜单搬到这里——搜索条和"更多"是同一层的东西，
/// 顶栏只留品牌标识，视觉更干净。
class HomeSearchRow extends ConsumerWidget {
  const HomeSearchRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: SoftCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
            radius: 999,
            onTap: () => ref
                .read(homeUiProvider.notifier)
                .toggleOverlay(HomeOverlayCard.search),
            child: Row(
              children: [
                Icon(AppIcons.search,
                    size: 21, color: scheme.onSurface.withValues(alpha: 0.45)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    t('搜索本地音乐 / 已导入音源'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: scheme.onSurface.withValues(alpha: 0.42),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        _CircleIconButton(
          icon: AppIcons.more,
          onTap: () => ref
              .read(homeUiProvider.notifier)
              .toggleOverlay(HomeOverlayCard.menu),
        ),
      ],
    );
  }
}

/// 2×2 快捷方块（QuickGrid）。
class QuickGrid extends ConsumerWidget {
  const QuickGrid({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(songListProvider);
    final marks = ref.watch(playlistStateProvider);
    final player = ref.read(playerStateProvider.notifier);

    // 固定行高 + stretch：卡片尺寸不随数字位数/文案长短变化，
    // 切歌、扫描、数字从 0 变 205 时不会“跳一下”（用户反馈点名要修）。
    return Column(
      children: [
        _QuickRow(
          children: [
            _QuickTile(
              icon: AppIcons.heart,
              label: t('我喜欢的'),
              subtitle: t('{0} 首').replaceAll('{0}', '${marks.likes.length}'),
              // v1.0.1（用户 2026-12-18 真机反馈）：点卡片**直进这份歌单的歌曲列表**，
              // 不再先落到曲库目录屏（一步变两步，还多一次无意义跳转）。
              // 桌面端 首页桌面屏 早已是 context.push 直进，这里补齐移动端，两端一致。
              onTap: () => context.push(
                  '${RoutePaths.librarySongs}?section=${LibrarySection.liked.name}'),
            ),
            _QuickTile(
              icon: AppIcons.shuffle,
              label: t('随机漫游'),
              subtitle: t('避开最近 10 首'),
              onTap: () => _randomRoam(context, ref, list.songs, player),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.gap),
        _QuickRow(
          children: [
            _QuickTile(
              icon: AppIcons.history,
              label: t('最近播放'),
              subtitle: t('{0} 条').replaceAll('{0}', '${marks.recentlyPlayedIds.length}'),
              onTap: () => context.push(
                  '${RoutePaths.librarySongs}?section=${LibrarySection.recent.name}'),
            ),
            _QuickTile(
              icon: AppIcons.folder,
              label: t('本地音乐'),
              subtitle: t('{0} 首').replaceAll('{0}', '${list.songs.length}'),
              // v0.16.2：点"本地音乐"若还没有曲库，就地申请读取权限并自动扫描，
              // 扫完把"多少首歌 / 多少录音"如实告诉用户（不再只跳到左一屏空列表）。
              onTap: () => _openLocalMusic(context, ref, list.songs),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _openLocalMusic(
    BuildContext context,
    WidgetRef ref,
    List<Song> songs,
  ) async {
    // v1.0.1：同样直进「全部歌曲」列表，不再先跳曲库目录。
    context.push('${RoutePaths.librarySongs}?section=${LibrarySection.all.name}');
    if (songs.isNotEmpty) return;
    // 没曲库：申请权限 → 自动扫描（权限弹窗在这一刻出现，符合用户预期）。
    await ref.read(songListProvider.notifier).scanAndRefresh();
    if (!context.mounted) return;
    final after = ref.read(songListProvider);
    final text = after.errorMessage ?? after.scanProgressText;
    if (text == null || text.isEmpty) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(text),
        duration: const Duration(seconds: 4),
      ));
  }

  Future<void> _randomRoam(
    BuildContext context,
    WidgetRef ref,
    List<Song> songs,
    PlayerController player,
  ) async {
    if (songs.isEmpty) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(t('曲库为空，先扫描本地音乐'))));
      return;
    }
    // 随机漫游：切随机模式，从当前曲目之外随机起播。
    await player.setPlayMode(PlayMode.shuffle);
    final start = DateTime.now().millisecondsSinceEpoch % songs.length;
    await player.playQueue(songs, startIndex: start);
  }
}

/// 一行两张等宽等高卡片（固定 84 高；只放两个，不做四列挤）。
class _QuickRow extends StatelessWidget {
  const _QuickRow({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 84,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(width: AppSpacing.gap),
            Expanded(child: children[i]),
          ],
        ],
      ),
    );
  }
}

class _QuickTile extends StatelessWidget {
  const _QuickTile({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PressableScale(
      onTap: onTap,
      child: SoftCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          // 图标靠上、文字靠下：与相邻卡片对齐，不因文案多少上下浮动。
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
          Icon(icon, size: 20, color: scheme.primary.withValues(alpha: 0.85)),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              color: scheme.onSurface.withValues(alpha: 0.45),
            ),
          ),
            ],
          ),
        ],
        ),
      ),
    );
  }
}

/// 小图标按钮（圆形，低对比底）。
class _CircleIconButton extends StatelessWidget {
  const _CircleIconButton({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.onSurface.withValues(alpha: 0.055),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Icon(
            icon,
            size: 20,
            color: scheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
      ),
    );
  }
}

/// 播放/暂停圆钮（主控）。
class _PlayPauseButton extends StatelessWidget {
  const _PlayPauseButton({
    required this.playing,
    required this.onTap,
    this.enabled = true,
    this.size = 34,
  });

  final bool playing;
  final VoidCallback onTap;
  final bool enabled;
  final double size;

  @override
  Widget build(BuildContext context) {
    // v0.12：与两侧切歌键统一——黑圆底 + 白图标，恒定强反差；
    // 底色比切歌键略深一点（主键视觉重量更重）。
    return Material(
      color: enabled
          ? Colors.black.withValues(alpha: 0.42)
          : Colors.black.withValues(alpha: 0.22),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: enabled ? onTap : null,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(
            playing ? AppIcons.pause : AppIcons.play,
            size: size * 0.62,
            color: Colors.white,
            shadows: const [
              Shadow(blurRadius: 3, color: Color(0x99000000)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 顶栏（HomeTopBar）：品牌标识（图案 + 字标）+ 三点菜单。
///
/// v0.15.0：用户提供正式 logo，替换原"音符图标 + AriCove 文字"。
/// 深色界面用白色字标版本，浅色界面用深色字标版本（保证可读性）。
class HomeTopBar extends ConsumerWidget {
  const HomeTopBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      children: [
        Image.asset(
          dark
              ? 'assets/branding/logo_lockup_dark.png'
              : 'assets/branding/logo_lockup_light.png',
          height: 26,
          filterQuality: FilterQuality.high,
        ),
        const Spacer(),
      ],
    );
  }
}

/// 让"对比色工具"的依赖显式存在（卡片染色时的可读性计算预留）。
Color homeTextColor(Color background) => contrastTextColor(background);
