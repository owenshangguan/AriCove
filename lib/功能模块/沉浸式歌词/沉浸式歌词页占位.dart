// 功能模块/沉浸式歌词：全屏悬浮沉浸层（歌词 + 番茄钟同窗切换）。
//
// 对照 页面与导航规划 第四节：
//   · 进入即隐藏系统状态栏/导航栏与全部控件，只留内容；点任意位置切换控件显隐；
//   · 背景取当前封面强调色（无封面用中性底），中间层光斑+雾化视觉留后续增强；
//   · 歌词模式：当前行大字号展示（本地 .lrc 解析接入前显示结构化占位），
//     底部动效进度条 + 悬浮播控；纯音乐曲目隐藏歌词区（标记接入后生效）；
//   · 番茄钟模式：大圆倒计时（默认 25 分钟、最长 300）、工作/休息切换、
//     结束提示音/震动/常亮为接口位（本阶段不假实现系统级能力）。

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../共用组件/设计令牌.dart';
import '../../共用组件/动效进度条.dart';
import '../../状态层/设置状态/设置状态.dart';
import '../../数据层/数据模型/动效视效模型.dart';
import '../../核心层/常量/应用常量.dart';
import '../../共用组件/音效快捷面板.dart';
import '../../数据层/数据模型/番茄钟模型.dart';
import '../../数据层/数据模型/歌曲模型.dart';
import '../../数据层/格式分流/平台音频格式表.dart' show AudioFormat;
import '../../数据层/数据模型/播放日常模型.dart' show PlayMode;
import '../../数据层/数据模型/音乐闹钟模型.dart';
import '../../状态层/歌曲列表状态/歌单状态.dart';
import '../../状态层/定时关闭状态/定时关闭状态.dart';
import '../../状态层/录音状态/录音状态.dart';
import '../../状态层/歌词状态/歌词状态.dart';
import '../../状态层/闹钟番茄状态/闹钟番茄状态.dart';
import '../../状态层/播放日常状态/播放日常状态.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../状态层/取色状态/取色状态.dart';
import '../../状态层/取色状态/封面氛围取色状态.dart';
import 'package:flutter_lyric/flutter_lyric.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 沉浸式界面承载的功能（v0.9.6：不再只属于歌词和番茄钟）。
///
/// 用户规划：录音、定时关闭、闹钟设置都自动跳进沉浸式界面；
/// 界面显示什么由"正在使用的功能"决定；什么都没用且没播放时就是纯背景。
enum ImmersiveMode {
  /// 没有使用任何功能：正在播放 → 歌词；未播放 → 纯背景。
  none,

  /// 只看歌词。
  lyrics,

  /// 番茄钟（圆形进度 + 时间）。
  pomodoro,

  /// 定时关闭（60 分钟圆盘）。
  sleepTimer,

  /// 录音机（麦克风）。
  recorder,

  /// 音乐闹钟（闹钟图标 + 已设闹钟）。
  alarm,
}

/// 从其他页面进入沉浸界面时指定要展示的功能（进入时读一次，之后由页内切换）。
final immersiveEntryModeProvider =
    StateProvider<ImmersiveMode>((ref) => ImmersiveMode.none);

/// 沉浸层页面（ImmersiveLyricsPageStub：保留原类名以兼容路由）。
class ImmersiveLyricsPageStub extends ConsumerStatefulWidget {
  const ImmersiveLyricsPageStub({
    super.key,
    this.initialPomodoro = false,
    this.initialMode,
  });

  /// 兼容旧入口：true 等价于 initialMode = pomodoro。
  final bool initialPomodoro;

  /// 进入时展示的功能（录音/定时/闹钟等新入口用）。
  final ImmersiveMode? initialMode;

  @override
  ConsumerState<ImmersiveLyricsPageStub> createState() =>
      _ImmersiveLyricsPageStubState();
}

class _ImmersiveLyricsPageStubState
    extends ConsumerState<ImmersiveLyricsPageStub> {
  /// 控件是否可见（默认隐藏 = 真沉浸）。
  bool _controlsVisible = false;

  /// 当前承载的功能。
  late ImmersiveMode _mode = widget.initialMode ??
      (widget.initialPomodoro ? ImmersiveMode.pomodoro : ImmersiveMode.none);

  // 番茄钟运行态已接全局 pomodoroStateProvider（模块8）：
  // 计时走 clock.now() 校正、常亮按配置申请、阶段完成回调统一由应用层接线处理
  // （提示音/震动/打断播放，见 功能模块/闹钟/响铃浮层.dart 的 AlarmPomodoroWiring）。

  @override
  void initState() {
    super.initState();
    _enterImmersive();
  }

  /// 真沉浸（本轮二次整改）：改用 edgeToEdge + 全透明系统栏。
  ///
  /// 上一版用 immersiveSticky 隐藏状态栏，但在部分机型（尤其系统深色主题）
  /// 隐藏后状态栏原位会露出**黑色窗口底**，形成一条黑框——比不隐藏更难看。
  /// 现在改为：系统栏透明 + 内容铺到状态栏/导航栏之下，顶部显示的就是页面
  /// 自己的背景渐变（与下方完全一致），同时原生侧已把 windowBackground 设为
  /// 透明、刘海区允许延伸，因此不会再出现任何黑条。
  void _enterImmersive() {
    // v0.9.4（用户反馈）：状态栏里的时间/信号/电量必须消失——上一版只是把
    // 系统栏"透明化"铺在内容上，图标文字还在，看着还是不沉浸。
    // 现在直接隐藏系统栏（immersiveSticky：用户从边缘滑动可临时唤出，
    // 2 秒后自动收回）。上一版担心的"隐藏后露出黑条"根因是窗口底色不透明，
    // 已在 NormalTheme 改成 @android:color/transparent，不会再黑。
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.dark,
    ));
  }

  @override
  void dispose() {
    // 离开沉浸页必须把系统栏还回去，否则返回首页后状态栏还是隐藏的。
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
      overlays: SystemUiOverlay.values,
    );
    super.dispose();
  }

  /// 点任意位置切换控件显隐；每次切换后重申 immersive，
  /// 手势误呼出的系统栏立即收回，保持"真隐藏"。
  void _toggleControls() {
    // 定时关闭页控件常驻：点空白不再切换显隐（否则按钮会闪一下消失），
    // 也不再把系统栏重设一遍。
    if (_mode == ImmersiveMode.sleepTimer) return;
    setState(() => _controlsVisible = !_controlsVisible);
    _enterImmersive();
  }

  @override
  Widget build(BuildContext context) {
    final player = ref.watch(playerStateProvider);
    final accent = ref.watch(accentColorProvider).valueOrNull;
    final pomodoro = ref.watch(pomodoroStateProvider);
    final pomodoroNotifier = ref.read(pomodoroStateProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final base = accent ?? scheme.primary;
    // 氛围取色：只用于背景与歌词字色，不动控件强调色。
    final atmosphere = coverSchemeOf(context, ref);

    // none 模式下由"是否在播放"决定显示歌词还是纯背景。
    final effectiveMode = _mode == ImmersiveMode.none
        ? (player.currentSong != null ? ImmersiveMode.lyrics : ImmersiveMode.none)
        : _mode;

    // 定时关闭页（v0.18.12 用户反馈整改）：控件常驻，不再"点空白处才出现"。
    // 其他模式维持原样（点屏幕切换显隐）。
    final controlsPinned = effectiveMode == ImmersiveMode.sleepTimer;
    final controlsShown = _controlsVisible || controlsPinned;

    return Scaffold(
      backgroundColor: scheme.surface,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggleControls,
        // 右滑回控制台（用户反馈：进入沉浸式后滑不回去，只能按返回）。
        // 与播放页"左滑进沉浸"对称：这边向右甩 → pop 回播放页。
        onHorizontalDragEnd: (details) {
          final v = details.primaryVelocity ?? 0;
          if (v > 260 && Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          }
        },
        child: Container(
          decoration: BoxDecoration(
            gradient: atmosphere == null
                ? RadialGradient(
                    center: const Alignment(0, -0.35),
                    radius: 1.4,
                    colors: [
                      base.withValues(
                          alpha: _mode == ImmersiveMode.none ? 0.16 : 0.22),
                      scheme.surface,
                    ],
                  )
                : LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      atmosphere.surfaceTop,
                      atmosphere.surfaceBottom,
                      atmosphere.lyricScrim,
                    ],
                    stops: const [0.0, 0.52, 1.0],
                  ),
          ),
          child: Stack(
            children: [
              // 内容区：按当前承载的功能显示（纯背景时什么都不画）。
              Positioned.fill(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 280),
                  child: _buildContent(
                    context,
                    effectiveMode,
                    player,
                    scheme,
                    base,
                    pomodoro,
                    pomodoroNotifier,
                  ),
                ),
              ),

              // 控件层（显隐切换）。带 Key：页内还有别的 AnimatedOpacity
              // （歌名/底部提示），测试与维护都靠这个 Key 精确定位控件层。
              AnimatedOpacity(
                key: const Key('immersive-controls'),
                opacity: controlsShown ? 1 : 0,
                duration: const Duration(milliseconds: 220),
                child: IgnorePointer(
                  ignoring: !controlsShown,
                  child: _buildControls(
                    context,
                    effectiveMode,
                    player,
                    scheme,
                    base,
                    pomodoro,
                    pomodoroNotifier,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 内容区分派。
  Widget _buildContent(
    BuildContext context,
    ImmersiveMode mode,
    PlayerStateData player,
    ColorScheme scheme,
    Color base,
    PomodoroStateData pomodoro,
    PomodoroController pomodoroNotifier,
  ) {
    switch (mode) {
      case ImmersiveMode.none:
        // 纯背景：没有任何内容（用户明确要求）。
        return const SizedBox.shrink(key: ValueKey('immersive-blank'));
      case ImmersiveMode.lyrics:
        return KeyedSubtree(
          key: const ValueKey('immersive-lyrics'),
          child: _buildLyrics(context, player, scheme),
        );
      case ImmersiveMode.pomodoro:
        return KeyedSubtree(
          key: const ValueKey('immersive-pomodoro'),
          child: _buildPomodoro(
              context, scheme, base, pomodoro, pomodoroNotifier),
        );
      case ImmersiveMode.sleepTimer:
        return KeyedSubtree(
          key: const ValueKey('immersive-sleep'),
          child: _buildSleepTimer(context, scheme, base),
        );
      case ImmersiveMode.recorder:
        return KeyedSubtree(
          key: const ValueKey('immersive-recorder'),
          child: _buildRecorder(context, scheme, base),
        );
      case ImmersiveMode.alarm:
        return KeyedSubtree(
          key: const ValueKey('immersive-alarm'),
          child: _buildAlarm(context, scheme, base),
        );
    }
  }

  /// 手动联网找歌词：结果（成功/没网/库里没有/开关没开）原样告诉用户。
  Future<void> _searchLyricsOnline() async {
    final result = await ref.read(lyricsStateProvider.notifier).refreshOnline();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(result.message)));
  }

  // ── 歌词模式 ──
  Widget _buildLyrics(BuildContext context, PlayerStateData player,
      ColorScheme scheme) {    final song = player.currentSong;
    final pureMusic = song == null
        ? false
        : ref.watch(playDailyStateProvider).markOf(song.songId).pureMusic;
    final lyrics = ref.watch(lyricsStateProvider);
    final controller = ref.watch(lyricControllerProvider);

    // 歌词配色（用户反馈："颜色有点杂乱、对比度不强，看不清"）：
    //   · 不再用彩虹/渐变/彩色高亮，全篇只用一种前景色；
    //   · 已唱过的字 = onSurface 不透明，未唱的字 = 30% 透明度，
    //     当前行加粗放大——靠"明度差"而不是"颜色差"区分，任何壁纸上都清楚。
    // v0.9.7：自适应字色是否作用于歌词由用户决定（开启反色时会询问）。
    // 选了"只作用于界面"时，歌词仍用主题中性字色，避免歌词跟背景糊住。
    final fontCfg = ref.watch(settingsProvider.select((s) => s.fontConfig));
    final lyricsInverted =
        fontCfg.invertToLyrics && (fontCfg.invertHue || fontCfg.invertLightness);
    // 跟随封面时，选中行用 accentText（已保证对底色 ≥ 4.5:1）；关闭时回原字色。
    final coverInk = coverSchemeOf(context, ref);
    final lyricInk = lyricsInverted
        ? scheme.onSurface
        : (coverInk?.accentText ??
            (Theme.of(context).brightness == Brightness.dark
                ? AppColors.darkOnSurface
                : AppColors.lightOnSurface));
    final preset = LyricPreset(
      textStyle: TextStyle(
        fontSize: 23,
        fontWeight: FontWeight.w600,
        height: 1.36,
        color: lyricInk.withValues(alpha: 0.30),
      ),
      activeTextStyle: TextStyle(
        fontSize: 23,
        fontWeight: FontWeight.w800,
        height: 1.36,
        color: lyricInk,
      ),
      highlight: LyricHighlight.solid(lyricInk, tailFadeWidth: 8),
      textAlign: TextAlign.center,
      contentAlignment: LyricContentAlignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 2),
      lineSpacing: 22,
      activeAnchor: const LyricAnchor.fraction(0.42),
      selectionAnchor: const LyricAnchor.fraction(0.42),
      edgeFade: const LyricEdgeFade.fraction(top: 0.12, bottom: 0.16),
      scrollAnimation:
          const LyricScrollAnimation.fixed(duration: Duration(milliseconds: 420)),
    );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 26),
        child: Column(
          children: [
            // 顶部歌名：属于"控件"，默认隐藏；点屏幕才出现。
            AnimatedOpacity(
              opacity: _controlsVisible ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: Padding(
                padding: const EdgeInsets.only(top: 54),
                child: Text(
                  song?.title ?? t('未在播放'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    letterSpacing: 1.2,
                    color: scheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
              ),
            ),
            // 第十一批反馈："把歌词抬起来一点，歌词与控件不要相互遮挡"。
            // 控件呼出时歌词整体上移，给顶部歌名与底部播控让出空间。
            Expanded(
              child: AnimatedPadding(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                padding: EdgeInsets.only(
                  top: _controlsVisible ? 46 : 0,
                  bottom: _controlsVisible ? 150 : 0,
                ),
                child: switch (lyrics.status) {
                LyricsLoadStatus.empty => Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          song == null
                              ? t('点任意位置显示控件')
                              : (pureMusic
                                  ? t('纯音乐 · 歌词已隐藏')
                                  : t('未找到歌词')),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 17,
                            height: 1.7,
                            color: scheme.onSurface.withValues(alpha: 0.5),
                          ),
                        ),
                        if (song != null && !pureMusic) ...[
                          const SizedBox(height: 6),
                          // 第九批反馈：开关打开了却"没效果"，用户没法判断是没网还是
                          // 库里没有。这里把原因写出来，并给一个真的会联网重试的按钮。
                          Text(
                            lyrics.onlineHint ?? t('可以联网到开放歌词库找一次（只取歌词文本）'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.6,
                              color: scheme.onSurface.withValues(alpha: 0.38),
                            ),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: () => _searchLyricsOnline(),
                            icon: const Icon(Icons.cloud_download_outlined,
                                size: 16),
                            label: Text(t('联网找歌词'),
                                style: TextStyle(fontSize: 12.5)),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: scheme.onSurface.withValues(alpha: 0.75),
                              side: BorderSide(
                                  color: scheme.onSurface.withValues(alpha: 0.18)),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 9),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                LyricsLoadStatus.loading => const SizedBox.shrink(),
                LyricsLoadStatus.success when lyrics.hasTimeline => LyricView(
                    controller: controller,
                    preset: preset,
                    onLineTap: (details) {
                      // 第十一批反馈："单击还是没有控件出来"。根因是整屏都被
                      // LyricView 盖住，它自己的手势把点击吃掉了，外层的
                      // GestureDetector 永远收不到 onTap——之前这里还是空实现，
                      // 等于点歌词完全没反应。现在点歌词 = 点屏幕，切换控件。
                      _toggleControls();
                    },
                  ),
                _ => SingleChildScrollView(
                    child: Text(
                      lyrics.rawText ?? '',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 17,
                        height: 1.8,
                        color: scheme.onSurface.withValues(alpha: 0.85),
                      ),
                    ),
                  ),
              },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── 番茄钟模式 ──
  Widget _buildPomodoro(
      BuildContext context,
      ColorScheme scheme,
      Color base,
      PomodoroStateData pomodoro,
      PomodoroController notifier) {
    final isBreak = pomodoro.runtime.phase != PomodoroPhase.work;
    final total = pomodoro.config.durationOf(pomodoro.runtime.phase).inSeconds;
    final remaining = pomodoro.runtime.remaining.inSeconds;
    final progress = total == 0 ? 0.0 : 1 - remaining / total;
    final minutes = (remaining ~/ 60).toString().padLeft(2, '0');
    final seconds = (remaining % 60).toString().padLeft(2, '0');
    final rounds = pomodoro.runtime.completedWorkCycles;

    return SafeArea(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            isBreak ? t('休息') : t('专注'),
            style: TextStyle(
              fontSize: 13,
              letterSpacing: 3,
              color: scheme.onSurface.withValues(alpha: 0.45),
            ),
          ),
          const SizedBox(height: 26),
          SizedBox(
            width: 260,
            height: 260,
            child: CustomPaint(
              painter: _RingPainter(
                progress: progress,
                color: base,
                trackColor: scheme.onSurface.withValues(alpha: 0.08),
              ),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$minutes:$seconds',
                      style: TextStyle(
                        fontSize: 52,
                        fontWeight: FontWeight.w300,
                        letterSpacing: 1,
                        color: scheme.onSurface,
                      ),
                    ),
                    Text(
                      isBreak ? t('第 {0} 轮休息').replaceAll('{0}', '${rounds + 1}') : t('第 {0} 轮').replaceAll('{0}', '${rounds + 1}'),
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.onSurface.withValues(alpha: 0.4),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 26),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                onPressed: () => _adjustWork(context, pomodoro, notifier, -5),
                icon: Icon(Icons.remove_rounded,
                    color: scheme.onSurface.withValues(alpha: 0.6)),
                tooltip: t('工作时长 -5 分钟'),
              ),
              Text(t('工作时长 {0} 分钟（最长 300）').replaceAll('{0}', '${pomodoro.config.workMinutes}'),
                  style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurface.withValues(alpha: 0.55))),
              IconButton(
                onPressed: () => _adjustWork(context, pomodoro, notifier, 5),
                icon: Icon(Icons.add_rounded,
                    color: scheme.onSurface.withValues(alpha: 0.6)),
                tooltip: t('工作时长 +5 分钟'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            t('长休息默认开启（每 4 轮 15 分钟）· 阶段结束提示音/震动/打断播放已接真'),
            style: TextStyle(
              fontSize: 10,
              color: scheme.onSurface.withValues(alpha: 0.35),
            ),
          ),
        ],
      ),
    );
  }

  // ── 定时关闭：60 分钟圆盘（指针可拖/可点） ──
  //
  // v0.18.12 用户反馈整改：
  //   · 进度条/圆盘外的一切控件（含底部开始·取消）在这一页常驻；
  //   · 圆盘按可用高度自适应缩放，底部操作区固定预留 132px，
  //     短屏（720p 及以下）也不会被按钮压住，按钮也不会被底部安全区吃掉；
  //   · 剩余时间走 sleepTimerTickProvider 每秒刷新，不再"放着不动"。
  Widget _buildSleepTimer(
      BuildContext context, ColorScheme scheme, Color base) {
    final timer = ref.watch(sleepTimerProvider);
    // 秒级心跳：定时状态不变也要重画，否则倒计时数字是停的。
    ref.watch(sleepTimerTickProvider);
    final notifier = ref.read(sleepTimerProvider.notifier);
    final remaining = timer.remaining;
    final counting = timer.running || timer.pausedRemaining != null;
    final timeText = counting
        ? '${remaining.inMinutes}:${(remaining.inSeconds % 60).toString().padLeft(2, '0')}'
        : '${timer.selectedMinutes}';
    final caption = timer.running
        ? t('正在倒计时 · 到点自动暂停播放')
        : (timer.pausedRemaining != null
            ? t('已暂停 · 点「继续」接着倒计时')
            : (timer.finished ? t('已到点，播放已暂停') : t('拖动指针或点圆盘设定分钟数')));

    return SafeArea(
      child: Padding(
        // 底部常驻操作区（状态胶囊 + 开始/取消）固定占位：
        // 圆盘只在这块空间里居中，拖动时手指和按钮互不遮挡。
        padding: const EdgeInsets.only(bottom: 132),
        child: LayoutBuilder(
          builder: (context, c) {
            final double dialSize = math
                .min(c.maxWidth - 80, c.maxHeight - 92)
                .clamp(128.0, 290.0)
                .toDouble();
            return Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  t('定时关闭'),
                  style: TextStyle(
                    fontSize: 13,
                    letterSpacing: 3,
                    color: scheme.onSurface.withValues(alpha: 0.45),
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  key: const Key('sleep-timer-dial'),
                  width: dialSize,
                  height: dialSize,
                  child: _SleepDial(
                    minutes: timer.selectedMinutes,
                    remainingFraction: counting ? timer.fraction : null,
                    color: base,
                    trackColor: scheme.onSurface.withValues(alpha: 0.08),
                    tickColor: scheme.onSurface,
                    enabled: !timer.running,
                    onPick: notifier.setMinutes,
                    centerLabel: timeText,
                    centerCaption: timer.running ? t('剩余') : t('分钟'),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  caption,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurface.withValues(alpha: 0.4),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  // ── 录音机：大麦克风（第十二批改规则：点麦克风开始，录音中再点一次结束）──
  Widget _buildRecorder(BuildContext context, ColorScheme scheme, Color base) {
    final rec = ref.watch(recorderProvider);
    final elapsed = rec.elapsed;
    return SafeArea(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // 大麦克风本身就是按钮：未录音点击=开始；录制中点击=结束保存。
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _toggleRecording(context),
            child: Container(
              width: 190,
              height: 190,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: rec.recording
                    ? Colors.redAccent.withValues(alpha: 0.10)
                    : base.withValues(alpha: 0.07),
                border: Border.all(
                  color: rec.recording
                      ? Colors.redAccent.withValues(alpha: 0.55)
                      : scheme.onSurface.withValues(alpha: 0.10),
                  width: rec.recording ? 2 : 1,
                ),
              ),
              child: Icon(
                AppIcons.recorder,
                size: 84,
                color: rec.recording
                    ? Colors.redAccent.withValues(alpha: 0.9)
                    : scheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
          const SizedBox(height: 22),
          Text(
            rec.recording
                ? '${elapsed.inMinutes.toString().padLeft(2, '0')}:'
                    '${(elapsed.inSeconds % 60).toString().padLeft(2, '0')}'
                : t('录音机'),
            style: TextStyle(
              fontSize: rec.recording ? 40 : 15,
              fontWeight: rec.recording ? FontWeight.w300 : FontWeight.w500,
              letterSpacing: rec.recording ? 2 : 0.5,
              color: scheme.onSurface.withValues(alpha: rec.recording ? 1 : 0.55),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            rec.recording ? t('录制中 · 再点一次麦克风结束录音') : t('点麦克风开始录音；录音只存在本机'),
            style: TextStyle(
              fontSize: 11,
              color: scheme.onSurface.withValues(alpha: 0.4),
            ),
          ),
          if (!rec.recording && rec.files.isNotEmpty) ...[
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Text(
                t('已录 {0} 段 · 最近一段 {1}').replaceAll('{0}', '${rec.files.length}').replaceAll('{1}', '${rec.files.first.createdAt.toString().substring(0, 16)}'),
                style: TextStyle(
                  fontSize: 10.5,
                  color: scheme.onSurface.withValues(alpha: 0.38),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 点麦克风：开始 / 结束（保存结果提示与原底部按钮一致）。
  Future<void> _toggleRecording(BuildContext context) async {
    final rec = ref.read(recorderProvider);
    final notifier = ref.read(recorderProvider.notifier);
    if (!rec.recording) {
      final ok = await notifier.start();
      if (!ok && context.mounted) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(
              content: Text(t('没有麦克风权限或录音启动失败：请到 设置 → 应用权限 里允许'))));
      }
      return;
    }
    final saved = await notifier.stop();
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    if (saved == null) {
      messenger.showSnackBar(SnackBar(
          content: Text(t('录音太短或保存失败，这一段没有存下来'))));
    } else {
      messenger.showSnackBar(SnackBar(
        duration: const Duration(seconds: 6),
        content: Text(
          saved.savedPath == null
              ? t('已保存到 {0}\n（应用私有目录；导出到 Music/AriCove 失败）').replaceAll('{0}', '${saved.friendlyLocation}')
              : t('已保存到 {0}\n文件管理器「音乐」里也能看到').replaceAll('{0}', '${saved.friendlyLocation}'),
        ),
      ));
    }
  }

  // ── 音乐闹钟：大闹钟图标 + 最多 3 个已设闹钟 ──
  Widget _buildAlarm(BuildContext context, ColorScheme scheme, Color base) {
    final alarmState = ref.watch(alarmStateProvider);
    final alarms = alarmState.enabledAlarms.take(3).toList();
    final now = DateTime.now();
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 60, 28, 24),
        child: Column(
          children: [
            Icon(
              AppIcons.alarm,
              size: 150,
              color: scheme.onSurface.withValues(alpha: 0.18),
            ),
            const SizedBox(height: 10),
            if (alarms.isEmpty)
              Text(
                t('还没有设置闹钟\n点屏幕呼出「管理闹钟」'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.6,
                  color: scheme.onSurface.withValues(alpha: 0.42),
                ),
              )
            else
              Column(
                children: [
                  for (final alarm in alarms)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: _AlarmLine(
                        alarm: alarm,
                        nextAt: _nextAlarmTime(alarm, now),
                        base: base,
                        scheme: scheme,
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  /// 按重复规则算"下一次响铃"（最多往后找 8 天）。
  DateTime _nextAlarmTime(MusicAlarm alarm, DateTime now) {
    bool matches(DateTime d) => switch (alarm.repeat.kind) {
          AlarmRepeatKind.once => true,
          AlarmRepeatKind.daily => true,
          AlarmRepeatKind.workdays => d.weekday >= 1 && d.weekday <= 5,
          AlarmRepeatKind.custom => alarm.repeat.customDays.contains(d.weekday),
        };
    for (var i = 0; i < 8; i++) {
      final candidate = DateTime(
          now.year, now.month, now.day + i, alarm.hour, alarm.minute);
      if (candidate.isAfter(now) && matches(candidate)) return candidate;
    }
    return DateTime(
            now.year, now.month, now.day + 1, alarm.hour, alarm.minute);
  }

  /// 工作时长调整（未计时才可调；计时中提示先暂停）。
  void _adjustWork(BuildContext context, PomodoroStateData pomodoro,
      PomodoroController notifier, int delta) {
    if (pomodoro.runtime.isRunning) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(
            content: Text(t('计时进行中：先暂停再调整工作时长'))));
      return;
    }
    final next = (pomodoro.config.workMinutes + delta).clamp(5, 300);
    notifier.setConfig(pomodoro.config.copyWith(workMinutes: next));
  }

  // ── 控件层（显隐后出现） ──
  Widget _buildControls(
      BuildContext context,
      ImmersiveMode mode,
      PlayerStateData player,
      ColorScheme scheme,
      Color base,
      PomodoroStateData pomodoro,
      PomodoroController pomodoroNotifier) {
    return Stack(
      children: [
        // 顶部：关闭 + 功能条（右上角五个功能图标 + 名称）
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  IconButton(
                    icon: Icon(AppIcons.close,
                        size: 20, color: scheme.onSurface.withValues(alpha: 0.7)),
                    onPressed: () => context.pop(),
                    tooltip: t('返回主页'),
                  ),
                  const Spacer(),
                  _ModeBar(
                    current: mode,
                    base: base,
                    scheme: scheme,
                    onSelect: (m) => setState(() => _mode = m),
                  ),
                ],
              ),
            ),
          ),
        ),
        // 底部：按当前功能显示对应操作
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
              child: _buildBottomControls(context, mode, player, scheme, base,
                  pomodoro, pomodoroNotifier),
            ),
          ),
        ),
      ],
    );
  }

  /// 底部操作区：不同功能只显示自己的按钮（不混排）。
  Widget _buildBottomControls(
    BuildContext context,
    ImmersiveMode mode,
    PlayerStateData player,
    ColorScheme scheme,
    Color base,
    PomodoroStateData pomodoro,
    PomodoroController pomodoroNotifier,
  ) {
    switch (mode) {
      case ImmersiveMode.pomodoro:
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: () => pomodoro.runtime.isRunning
                  ? pomodoroNotifier.pause()
                  : pomodoroNotifier.start(),
              icon: Icon(
                pomodoro.runtime.isRunning ? AppIcons.pause : AppIcons.play,
                size: 18,
              ),
              label: Text(pomodoro.runtime.isRunning ? t('暂停') : t('开始'),
                  style: const TextStyle(fontSize: 13)),
              style: FilledButton.styleFrom(
                backgroundColor: base,
                foregroundColor: Theme.of(context).colorScheme.onPrimary,
                padding:
                    const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton(
              onPressed: () => pomodoroNotifier.reset(),
              style: OutlinedButton.styleFrom(
                foregroundColor: scheme.onSurface.withValues(alpha: 0.7),
                side: BorderSide(color: scheme.onSurface.withValues(alpha: 0.2)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              ),
              child: Text(t('重置'), style: TextStyle(fontSize: 13)),
            ),
          ],
        );
      case ImmersiveMode.sleepTimer:
        return _SleepTimerControls(scheme: scheme, base: base);
      case ImmersiveMode.recorder:
        return _RecorderControls(scheme: scheme, base: base);
      case ImmersiveMode.alarm:
        return Align(
          alignment: Alignment.center,
          child: FilledButton.icon(
            onPressed: () => context.push(
                '${RoutePaths.settings}/${RoutePaths.alarmSub}'),
            icon: const Icon(Icons.edit_calendar_rounded, size: 18),
            label: Text(t('管理闹钟'), style: TextStyle(fontSize: 13)),
            style: FilledButton.styleFrom(
              backgroundColor: base,
              foregroundColor: Theme.of(context).colorScheme.onPrimary,
              padding:
                  const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
            ),
          ),
        );
      case ImmersiveMode.none:
      case ImmersiveMode.lyrics:
        return _lyricsControls(context, player, scheme, base);
    }
  }

  /// 沉浸页歌词模式的控制条（用户点屏幕后出现）。
  ///
  /// 用户反馈要的控件全在这里：上一曲 / 暂停播放 / 下一曲 / 播放模式 /
  /// 喜欢收藏 / EQ 调节 / 音效调节（后两个弹窗里直接调，不跳页面）。
  Widget _lyricsControls(
      BuildContext context, PlayerStateData player, ColorScheme scheme, Color base) {
    final notifier = ref.read(playerStateProvider.notifier);
    final song = player.currentSong;
    final marks = ref.watch(playlistStateProvider);
    final liked = song != null && marks.likes.contains(song.songId);
    final total = player.totalDuration ??
        player.currentSong?.duration ??
        Duration.zero;
    final maxMs = total.inMilliseconds.toDouble();
    final value =
        player.position.inMilliseconds.clamp(0, maxMs <= 0 ? 0 : maxMs.toInt()).toDouble();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 进度条 + 时间
        Row(
          children: [
            Text(_fmt(player.position),
                style: TextStyle(
                    fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.5))),
            Expanded(
              // 和播放页/播放条统一：形态跟随 设置 → 动效与视效。
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: StyledProgressBar(
                  value: maxMs <= 0 ? 0 : (value / maxMs),
                  style: ref
                      .watch(settingsProvider.select((s) => s.motion))
                      .effectiveProgressStyle,
                  color: scheme.primary,
                  animate: ref
                              .watch(settingsProvider.select((s) => s.motion))
                              .level !=
                          MotionLevel.off &&
                      player.isPlaying,
                  height: 26,
                  onChanged: maxMs <= 0
                      ? null
                      : (v) => notifier
                          .seek(Duration(milliseconds: (v * maxMs).round())),
                ),
              ),
            ),
            Text(_fmt(total),
                style: TextStyle(
                    fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.5))),
          ],
        ),
        const SizedBox(height: 2),
        // 主行：模式 / 上一曲 / 播放暂停 / 下一曲 / 喜欢
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _ImmersiveButton(
              icon: AppIcons.modeIcon(_modeIndex(player.mode)),
              onTap: () => notifier.cyclePlayMode(),
              tooltip: t('播放模式：{0}').replaceAll('{0}', '${_modeLabel(player.mode)}'),
            ),
            _ImmersiveButton(
              icon: AppIcons.previous,
              size: 28,
              onTap: song == null ? null : () => notifier.previous(),
              tooltip: t('上一曲'),
            ),
            Material(
              color: base,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: song == null ? null : () => notifier.togglePlay(),
                child: SizedBox(
                  width: 56,
                  height: 56,
                  child: Icon(
                    player.isPlaying ? AppIcons.pause : AppIcons.play,
                    size: 30,
                    color: Theme.of(context).colorScheme.onPrimary,
                  ),
                ),
              ),
            ),
            _ImmersiveButton(
              icon: AppIcons.next,
              size: 28,
              onTap: song == null ? null : () => notifier.next(),
              tooltip: t('下一曲'),
            ),
            _ImmersiveButton(
              icon: liked ? AppIcons.heartFilled : AppIcons.heart,
              color: liked ? base : null,
              onTap: song == null
                  ? null
                  : () => ref
                      .read(playlistStateProvider.notifier)
                      .toggleLike(song.songId),
              tooltip: liked ? t('取消喜欢') : t('喜欢'),
            ),
          ],
        ),
        const SizedBox(height: 2),
        // 次行：加入歌单 / EQ / 音效（弹窗里就地调节）
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _ImmersiveTextButton(
              icon: AppIcons.playlistAdd,
              label: t('加入歌单'),
              onTap: song == null
                  ? () {}
                  : () => _showAddToPlaylist(context, song.songId),
            ),
            const SizedBox(width: 10),
            _ImmersiveTextButton(
              icon: AppIcons.equalizer,
              label: t('均衡器'),
              onTap: () => _showEqSheet(context),
            ),
            const SizedBox(width: 10),
            _ImmersiveTextButton(
              icon: AppIcons.speed,
              label: t('音效'),
              onTap: () => _showEffectSheet(context),
            ),
          ],
        ),
      ],
    );
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString();
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  int _modeIndex(PlayMode mode) {
    switch (mode) {
      case PlayMode.sequential:
        return 0;
      case PlayMode.singleLoop:
        return 1;
      case PlayMode.listLoop:
        return 2;
      case PlayMode.shuffle:
        return 3;
    }
  }

  String _modeLabel(PlayMode mode) => switch (mode) {
        PlayMode.sequential => t('顺序播放'),
        PlayMode.singleLoop => t('单曲循环'),
        PlayMode.listLoop => t('列表循环'),
        PlayMode.shuffle => t('随机播放'),
      };

  /// 加入歌单（沉浸界面内弹窗，不跳页面）。
  Future<void> _showAddToPlaylist(BuildContext context, String songId) {
    final marks = ref.read(playlistStateProvider);
    final scheme = Theme.of(context).colorScheme;
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.only(bottom: 8, left: 4),
                child: Text(t('加入歌单'),
                    style: TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600)),
              ),
              if (marks.playlists.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text(
                    t('还没有自建歌单：去左一屏歌单库新建一个，再回来加入'),
                    style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: scheme.onSurface.withValues(alpha: 0.5)),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final playlist in marks.playlists)
                        ListTile(
                          dense: true,
                          leading: const Icon(AppIcons.playlist, size: 20),
                          title: Text(playlist.name,
                              style: const TextStyle(fontSize: 13)),
                          subtitle: Text(t('{0} 首').replaceAll('{0}', '${playlist.songIds.length}'),
                              style: TextStyle(
                                  fontSize: 10.5,
                                  color:
                                      scheme.onSurface.withValues(alpha: 0.45))),
                          onTap: () async {
                            await ref
                                .read(playlistStateProvider.notifier)
                                .addSongToPlaylist(
                                    playlist.playlistId, songId);
                            if (sheetContext.mounted) {
                              Navigator.pop(sheetContext);
                            }
                            if (context.mounted) {
                              ScaffoldMessenger.of(context)
                                ..clearSnackBars()
                                ..showSnackBar(SnackBar(
                                    content: Text(t('已加入「{0}」').replaceAll('{0}', '${playlist.name}')),
                                    duration: const Duration(seconds: 2)));
                            }
                          },
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showEqSheet(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              16, 0, 16, 12 + MediaQuery.of(context).viewInsets.bottom),
          child: const SingleChildScrollView(
            // EQ 操作台 + 按曲绑定（与播放页调音面板保持一致的能力）。
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                EqQuickPanel(),
                SizedBox(height: 4),
                EqSongBindingTile(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showEffectSheet(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => const SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: SingleChildScrollView(child: EffectChainPanel()),
        ),
      ),
    );
  }
}

/// 沉浸页圆形图标按钮（无底色，靠留白，避免在歌词上压出一堆圆圈）。
class _ImmersiveButton extends StatelessWidget {
  const _ImmersiveButton({
    required this.icon,
    required this.onTap,
    required this.tooltip,
    this.size = 22,
    this.color,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final String tooltip;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      icon: Icon(
        icon,
        size: size,
        color: onTap == null
            ? scheme.onSurface.withValues(alpha: 0.22)
            : (color ?? scheme.onSurface.withValues(alpha: 0.78)),
      ),
    );
  }
}

/// 沉浸页文字+图标小按钮（均衡器 / 音效）。
class _ImmersiveTextButton extends StatelessWidget {
  const _ImmersiveTextButton({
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
    return TextButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 16, color: scheme.onSurface.withValues(alpha: 0.7)),
      label: Text(label,
          style: TextStyle(
              fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.7))),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        minimumSize: const Size(0, 30),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }
}

/// 番茄钟环形进度。
class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.progress,
    required this.color,
    required this.trackColor,
  });

  final double progress;
  final Color color;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 6;
    final track = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    final arc = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, track);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      math.pi * 2 * progress.clamp(0.0, 1.0),
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.progress != progress || old.color != color;
}

/// 右上角功能条：五个功能图标 + 名称（呼出控件时一起出现）。
class _ModeBar extends StatelessWidget {
  const _ModeBar({
    required this.current,
    required this.base,
    required this.scheme,
    required this.onSelect,
  });

  final ImmersiveMode current;
  final Color base;
  final ColorScheme scheme;
  final ValueChanged<ImmersiveMode> onSelect;

  @override
  Widget build(BuildContext context) {
    final items = <(ImmersiveMode, IconData, String)>[
      (ImmersiveMode.lyrics, AppIcons.lyrics, t('歌词')),
      (ImmersiveMode.pomodoro, AppIcons.pomodoro, t('番茄钟')),
      (ImmersiveMode.sleepTimer, AppIcons.sleep, t('定时')),
      (ImmersiveMode.recorder, AppIcons.recorder, t('录音')),
      (ImmersiveMode.alarm, AppIcons.alarm, t('闹钟')),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final (mode, icon, label) in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => onSelect(mode),
              child: Container(
                width: 62,
                padding:
                    const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
                decoration: BoxDecoration(
                  color: current == mode
                      ? base.withValues(alpha: 0.16)
                      : scheme.onSurface.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: current == mode
                        ? base.withValues(alpha: 0.5)
                        : Colors.transparent,
                  ),
                ),
                child: Column(
                  children: [
                    Icon(icon,
                        size: 17,
                        color: current == mode
                            ? base
                            : scheme.onSurface.withValues(alpha: 0.55)),
                    const SizedBox(height: 2),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 9,
                        height: 1.1,
                        color: current == mode
                            ? base
                            : scheme.onSurface.withValues(alpha: 0.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 定时关闭圆盘：一圈 60 分钟、15/30/45/60 四个刻度，指针可拖、圆盘可点。
///
/// 2026-12-15 手感修复：旧版是默认 deferToChild 的 GestureDetector，290×290 里
/// 只有中间数字能命中，指针和圆环按下去会穿透给外层「点一下显隐控件 / 右滑返回」，
/// 所以时灵时不灵、拖到一半还会被外层抢走。现改为 RawGestureDetector（opaque，
/// 整块圆盘都是命中区）+ 按下即认领的拖动识别器，按下取数、拖动连续更新。
class _SleepDial extends StatefulWidget {
  const _SleepDial({
    required this.minutes,
    required this.remainingFraction,
    required this.color,
    required this.trackColor,
    required this.tickColor,
    required this.enabled,
    required this.onPick,
    required this.centerLabel,
    required this.centerCaption,
  });

  final int minutes;
  final double? remainingFraction;
  final Color color;
  final Color trackColor;
  final Color tickColor;
  final bool enabled;
  final ValueChanged<int> onPick;
  final String centerLabel;
  final String centerCaption;

  @override
  State<_SleepDial> createState() => _SleepDialState();
}

class _SleepDialState extends State<_SleepDial> {
  /// 上一次已下发的分钟数：只有分钟真的变了才震一下，拖动过程中不会连震。
  int? _lastEmitted;

  /// 手指位置 → 分钟数（顶部 = 60，顺时针递增）。
  void _handle(Offset local, Size size) {
    if (!widget.enabled) return;
    final center = Offset(size.width / 2, size.height / 2);
    final dx = local.dx - center.dx;
    final dy = local.dy - center.dy;
    final dist = math.sqrt(dx * dx + dy * dy);
    final radius = size.width / 2 - 22;
    // 圆心数字区不取数（免得一按就乱跳），离圆盘太远的四角也不取数。
    if (dist < radius * 0.3 || dist > radius + 60) return;
    var angle = math.atan2(dy, dx) + math.pi / 2; // 顶部 = 0
    if (angle < 0) angle += math.pi * 2;
    var value = (angle / (math.pi * 2) * 60).round();
    if (value <= 0) value = 60;
    value = value.clamp(1, 60);
    if (_lastEmitted == value) return;
    _lastEmitted = value;
    HapticFeedback.selectionClick();
    widget.onPick(value);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        return RawGestureDetector(
          // opaque：整块圆盘都算命中区，不再只有中间数字能点。
          behavior: HitTestBehavior.opaque,
          gestures: <Type, GestureRecognizerFactory>{
            _DialDragRecognizer:
                GestureRecognizerFactoryWithHandlers<_DialDragRecognizer>(
              _DialDragRecognizer.new,
              (r) {
                r.canUse = () => widget.enabled;
                r.onStart = (d) => _handle(d.localPosition, size);
                r.onUpdate = (d) => _handle(d.localPosition, size);
              },
            ),
          },
          child: CustomPaint(
            painter: _SleepDialPainter(
              minutes: widget.minutes,
              remainingFraction: widget.remainingFraction,
              color: widget.color,
              trackColor: widget.trackColor,
              tickColor: widget.tickColor,
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.centerLabel,
                    style: TextStyle(
                      fontSize: 52,
                      fontWeight: FontWeight.w300,
                      letterSpacing: 1,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                  Text(
                    widget.centerCaption,
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context)
                          .colorScheme
                          .onSurface
                          .withValues(alpha: 0.4),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 按下就认领指针的拖动识别器：在竞技场里立刻接受，
/// 外层「点一下显隐控件」「右滑返回」抢不走，抬手才结束。
class _DialDragRecognizer extends PanGestureRecognizer {
  /// 倒计时中返回 false：不认领，点按仍交给外层。
  bool Function()? canUse;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (canUse != null && !canUse!()) return;
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

class _SleepDialPainter extends CustomPainter {
  const _SleepDialPainter({
    required this.minutes,
    required this.remainingFraction,
    required this.color,
    required this.trackColor,
    required this.tickColor,
  });

  final int minutes;
  final double? remainingFraction;
  final Color color;
  final Color trackColor;
  final Color tickColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 22;

    // 底环
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = trackColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8,
    );

    // 剩余弧（倒计时中）
    if (remainingFraction != null) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        math.pi * 2 * remainingFraction!.clamp(0.0, 1.0),
        false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 8
          ..strokeCap = StrokeCap.round,
      );
    }

    // 刻度：每 5 分钟一小格，15/30/45/60 一大格并带文字
    for (var m = 0; m < 60; m += 5) {
      final angle = -math.pi / 2 + (m / 60) * math.pi * 2;
      final major = m % 15 == 0;
      final inner = radius + (major ? 8 : 12);
      final outer = radius + 16;
      canvas.drawLine(
        center + Offset(math.cos(angle), math.sin(angle)) * inner,
        center + Offset(math.cos(angle), math.sin(angle)) * outer,
        Paint()
          ..color = tickColor.withValues(alpha: major ? 0.55 : 0.22)
          ..strokeWidth = major ? 2 : 1
          ..strokeCap = StrokeCap.round,
      );
      if (m == 0) continue; // 0 与 60 重合，只标 60
    }
    for (final m in const [15, 30, 45, 60]) {
      final angle = -math.pi / 2 + (m / 60) * math.pi * 2;
      final pos = center + Offset(math.cos(angle), math.sin(angle)) * (radius + 30);
      final tp = TextPainter(
        text: TextSpan(
          text: '$m',
          style: TextStyle(
            fontSize: 11,
            color: tickColor.withValues(alpha: 0.5),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, pos - Offset(tp.width / 2, tp.height / 2));
    }

    // 指针：顶部起顺时针指向已选分钟数
    final pointerAngle =
        -math.pi / 2 + (minutes.clamp(1, 60) / 60) * math.pi * 2;
    final tip = center +
        Offset(math.cos(pointerAngle), math.sin(pointerAngle)) * (radius - 10);
    final tail = center -
        Offset(math.cos(pointerAngle), math.sin(pointerAngle)) * 18;
    canvas.drawLine(
      tail,
      tip,
      Paint()
        ..color = color
        ..strokeWidth = 3.6
        ..strokeCap = StrokeCap.round,
    );
    // 指针端头：外圈光晕 + 实心圆点，看着更粗，手指也好对准。
    canvas.drawCircle(tip, 15, Paint()..color = color.withValues(alpha: 0.15));
    canvas.drawCircle(tip, 9, Paint()..color = color);
    canvas.drawCircle(center, 4, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _SleepDialPainter old) =>
      old.minutes != minutes ||
      old.remainingFraction != remainingFraction ||
      old.color != color;
}

/// 定时关闭底部操作（v0.18.12 整改）。
///
/// 用户反馈：之前这一页的按钮挂在"点屏幕才出现的控件层"里，进来只有圆盘，
/// 看不出定时到底开没开。现在：
///   · 按钮区常驻，不随控件显隐（进出页面、拖动圆盘、点刻度全程可见）；
///   · 未开始 → 「未开始」+「开始」+「取消」；
///   · 运行中 → 「运行中 · 剩余 mm:ss」+「暂停」+「取消」，剩余每秒刷新；
///   · 已暂停 → 「已暂停 · 剩余 mm:ss」+「继续」+「取消」；
///   · 到点后 → 「已到点 · 播放已暂停」+「开始」+「取消」。
class _SleepTimerControls extends ConsumerWidget {
  const _SleepTimerControls({required this.scheme, required this.base});

  final ColorScheme scheme;
  final Color base;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(sleepTimerProvider);
    // 秒级心跳：剩余时间每秒变一次。
    ref.watch(sleepTimerTickProvider);
    final notifier = ref.read(sleepTimerProvider.notifier);

    final running = state.running;
    final paused = state.pausedRemaining != null;
    final remain = state.remaining;
    final remainText =
        '${remain.inMinutes.toString().padLeft(2, '0')}:${(remain.inSeconds % 60).toString().padLeft(2, '0')}';
    final statusText = running
        ? t('运行中 · 剩余 {0}').replaceAll('{0}', remainText)
        : (paused
            ? t('已暂停 · 剩余 {0}').replaceAll('{0}', remainText)
            : (state.finished ? t('已到点 · 播放已暂停') : t('未开始')));
    final active = running || paused;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 状态胶囊：未开始也显示（灰），运行中高亮并带剩余时间，
        // 一眼就能看出定时开没开，不用点、不用猜。
        Container(
          key: const Key('sleep-timer-status'),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: active
                ? base.withValues(alpha: 0.16)
                : scheme.onSurface.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(AppRadii.chip),
            border: Border.all(
              color: active
                  ? base.withValues(alpha: 0.45)
                  : scheme.onSurface.withValues(alpha: 0.10),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active ? base : scheme.onSurface.withValues(alpha: 0.28),
                ),
              ),
              const SizedBox(width: 7),
              Text(
                statusText,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: active
                      ? base
                      : scheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          key: const Key('sleep-timer-actions'),
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: running
                  ? notifier.pause
                  : (paused ? notifier.start : notifier.start),
              icon: Icon(running ? AppIcons.pause : AppIcons.play, size: 18),
              label: Text(
                  running ? t('暂停') : (paused ? t('继续') : t('开始')),
                  style: const TextStyle(fontSize: 13)),
              style: FilledButton.styleFrom(
                backgroundColor: base,
                foregroundColor: scheme.onPrimary,
                padding:
                    const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton(
              onPressed: notifier.cancel,
              style: OutlinedButton.styleFrom(
                foregroundColor: scheme.onSurface.withValues(alpha: 0.7),
                side: BorderSide(color: scheme.onSurface.withValues(alpha: 0.2)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              ),
              child: Text(t('取消'), style: TextStyle(fontSize: 13)),
            ),
          ],
        ),
      ],
    );
  }
}

/// 录音底部操作（第十二批新规则）：不再放"开始/结束"（那归大麦克风），
/// 呼出控件时只给一个「录音列表」按钮，点开弹录音列表
/// （两个标签：AriCove 录制 / 其他渠道的录音）。
class _RecorderControls extends ConsumerWidget {
  const _RecorderControls({required this.scheme, required this.base});

  final ColorScheme scheme;
  final Color base;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(recorderProvider);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        FilledButton.icon(
          onPressed: () => _showRecordingListSheet(context, ref),
          icon: const Icon(Icons.list_rounded, size: 18),
          label: Text(
            state.recording
                ? t('录音列表（录制中 {0}）').replaceAll('{0}', '${state.files.length + 1}')
                : t('录音列表{0}').replaceAll('{0}', '${state.files.isEmpty ? '' : '（${state.files.length}）'}'),
            style: const TextStyle(fontSize: 13),
          ),
          style: FilledButton.styleFrom(
            backgroundColor: state.recording ? Colors.redAccent : base,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
          ),
        ),
      ],
    );
  }

  /// 录音列表弹层：两个标签页。
  void _showRecordingListSheet(BuildContext context, WidgetRef ref) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => DefaultTabController(
        length: 2,
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.62,
          maxChildSize: 0.9,
          builder: (sheetContext, controller) => Column(
            children: [
              TabBar(
                labelStyle: TextStyle(fontSize: 13),
                tabs: [
                  Tab(text: t('AriCove 录制')),
                  Tab(text: t('其他渠道的录音')),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _AriCoveRecordingTab(controller: controller),
                    _OtherRecordingTab(controller: controller),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 「AriCove 录制」标签：应用私有目录里的录音（recorderProvider.files）。
class _AriCoveRecordingTab extends ConsumerWidget {
  const _AriCoveRecordingTab({required this.controller});

  final ScrollController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final state = ref.watch(recorderProvider);
    final notifier = ref.read(recorderProvider.notifier);
    if (state.loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (state.files.isEmpty) {
      return ListView(
        controller: controller,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 28),
            child: Text(
              t('还没有录音。\n回到录音页，点麦克风就能录第一段。'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                height: 1.7,
                color: scheme.onSurface.withValues(alpha: 0.45),
              ),
            ),
          ),
        ],
      );
    }
    return ListView.builder(
      controller: controller,
      itemCount: state.files.length,
      itemBuilder: (context, index) => _RecordingListTile(
        file: state.files[index],
        subtitle: t('AriCove · 应用私有目录'),
        onPlay: () => _playRecording(context, ref, state.files, index),
        onDelete: () async {
          await notifier.delete(state.files[index].path,
              name: state.files[index].name);
        },
      ),
    );
  }
}

/// 「其他渠道的录音」标签：导出目录（Music/AriCove）与常见系统录音目录。
class _OtherRecordingTab extends ConsumerStatefulWidget {
  const _OtherRecordingTab({required this.controller});

  final ScrollController controller;

  @override
  ConsumerState<_OtherRecordingTab> createState() => _OtherRecordingTabState();
}

class _OtherRecordingTabState extends ConsumerState<_OtherRecordingTab> {
  List<RecordingFile> _files = const <RecordingFile>[];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    setState(() => _loading = true);
    try {
      final files = await ref.read(recorderProvider.notifier).scanOtherChannelFiles();
      if (!mounted) return;
      setState(() {
        _files = files;
        _loading = false;
        _error = files.isEmpty ? t('没扫到其他渠道的录音（常见录音目录都没有音频文件，或存储权限没给）') : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = t('扫描失败：{0}').replaceAll('{0}', '${e}');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_files.isEmpty) {
      return ListView(
        controller: widget.controller,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 28),
            child: Column(
              children: [
                Text(
                  _error ?? t('没有找到其他渠道的录音'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.7,
                    color: scheme.onSurface.withValues(alpha: 0.45),
                  ),
                ),
                const SizedBox(height: 12),
                TextButton(onPressed: _scan, child: Text(t('重新扫描'))),
              ],
            ),
          ),
        ],
      );
    }
    return ListView.builder(
      controller: widget.controller,
      itemCount: _files.length,
      itemBuilder: (context, index) => _RecordingListTile(
        file: _files[index],
        subtitle: t('其他应用录制'),
        onPlay: () => _playRecording(context, ref, _files, index),
        onDelete: null, // 其他渠道的文件不在应用里删，避免误删系统录音
      ),
    );
  }
}

/// 录音列表行（弹层里共用）。
class _RecordingListTile extends StatelessWidget {
  const _RecordingListTile({
    required this.file,
    required this.subtitle,
    required this.onPlay,
    this.onDelete,
  });

  final RecordingFile file;
  final String subtitle;
  final VoidCallback onPlay;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sizeKb = (file.sizeBytes / 1024).round();
    final sizeText =
        sizeKb >= 1024 ? '${(sizeKb / 1024).toStringAsFixed(1)} MB' : '$sizeKb KB';
    final time = file.createdAt;
    final timeText = '${time.year}-${time.month.toString().padLeft(2, '0')}-'
        '${time.day.toString().padLeft(2, '0')} '
        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    return ListTile(
      dense: true,
      leading: Icon(Icons.mic_none_rounded,
          size: 20, color: scheme.primary.withValues(alpha: 0.8)),
      title: Text(
        file.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 13),
      ),
      subtitle: Text(
        '$subtitle · $timeText · $sizeText',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
            fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.45)),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(AppIcons.play, size: 19),
            onPressed: onPlay,
            tooltip: t('播放'),
          ),
          if (onDelete != null)
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(AppIcons.delete,
                  size: 18, color: scheme.onSurface.withValues(alpha: 0.45)),
              onPressed: onDelete,
              tooltip: t('删除'),
            ),
        ],
      ),
      onTap: onPlay,
    );
  }
}

/// 播放一段录音（临时构造成本地歌交给播放器，不进正式曲库）。
Future<void> _playRecording(
  BuildContext context,
  WidgetRef ref,
  List<RecordingFile> files,
  int index,
) async {
  final target = files[index];
  final songs = [
    for (final f in files)
      Song(
        songId: 'local:${f.path}',
        title: f.name.replaceAll(RegExp(r'\.(m4a|mp3|aac|wav|amr|3gp|ogg)$'), ''),
        artist: t('录音'),
        playableUri: PlayableUri(
          uri: f.path,
          sourceType: PlaySourceType.localFile,
        ),
        sourceTag: t('录音'),
        audioFormat: AudioFormat.m4a,
        localFilePath: f.path,
      ),
  ];
  await ref
      .read(playerStateProvider.notifier)
      .playQueue(songs, startIndex: index);
  if (!context.mounted) return;
  Navigator.of(context).pop(); // 播放即收起列表（播放停在沉浸页继续看）
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(t('正在播放 {0}').replaceAll('{0}', '${target.name}'))));
}

/// 一行已设闹钟：时间 + "将在 X 后响铃"。
class _AlarmLine extends StatelessWidget {
  const _AlarmLine({
    required this.alarm,
    required this.nextAt,
    required this.base,
    required this.scheme,
  });

  final MusicAlarm alarm;
  final DateTime nextAt;
  final Color base;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final left = nextAt.difference(DateTime.now());
    final hours = left.inHours;
    final minutes = left.inMinutes % 60;
    final when = hours > 0 ? t('{0} 小时 {1} 分后').replaceAll('{0}', '${hours}').replaceAll('{1}', '${minutes}') : t('{0} 分后').replaceAll('{0}', '${minutes}');
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          '${alarm.hour.toString().padLeft(2, '0')}:'
          '${alarm.minute.toString().padLeft(2, '0')}',
          style: TextStyle(
            fontSize: 40,
            fontWeight: FontWeight.w300,
            letterSpacing: 2,
            color: scheme.onSurface.withValues(alpha: 0.85),
          ),
        ),
        const SizedBox(width: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.notifications_active_rounded,
                    size: 11, color: base.withValues(alpha: 0.8)),
                const SizedBox(width: 3),
                Text(
                  t('将在 {0}响铃').replaceAll('{0}', '${when}'),
                  style: TextStyle(
                    fontSize: 10.5,
                    color: scheme.onSurface.withValues(alpha: 0.45),
                  ),
                ),
              ],
            ),
            Text(
              alarm.label.isEmpty ? t('闹钟') : alarm.label,
              style: TextStyle(
                fontSize: 10.5,
                color: scheme.onSurface.withValues(alpha: 0.3),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
