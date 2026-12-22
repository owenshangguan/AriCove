// 功能模块/首页：主页横向四屏容器（返工指令第二节落地）。
//
// 结构：
//   第1层 背景：中性底 + 封面取色极淡光晕（固定，不滚动）；
//   第2层 内容：PageView 四屏（左二 设置 / 左一 歌单库 / 中 首页 / 右 冷门浏览），
//              默认停中间首页；每屏内部独立纵向滚动（切页位置保留）；
//   第3层 顶栏：首页专属（音符 + AriCove + 三点菜单），固定悬浮；
//   第4层 弹窗：搜索卡 / 竖条菜单 / 扫描设置卡（点空白收回）。
//
// 导航模型（返工指令）：
//   · 设置页 = 左二屏：向左滑两屏可到，也可点三点菜单「设置」滑过去（两种都行）；
//   · 首页快捷方块（我喜欢的/最近播放/本地音乐）点击 → 直接 push 到对应歌单的
//     歌曲列表页（v1.0.1 起不再先跳曲库目录屏）；
//   · 页面跳转统一走 homeUiProvider.pageIndex，本组件监听后做平滑滑动动画，
//     保证"所有卡片/按钮点击都真正绑定"，不允许点了没反应。
//
// 手势：横向滑切四屏（PageView 负责）；纵向滚动交给各屏 ListView，两者天然分离。

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/设计令牌.dart';
import '../../共用组件/桌面适配.dart';
import '../../共用组件/扫描状态条.dart';
import '../../数据层/数据模型/外观自定义模型.dart' show BackgroundColorMode;
import '../../共用组件/光斑层.dart';
import '../../核心层/多语言/多语言服务.dart';
import '首页桌面屏.dart';
import '../设置/设置壳.dart' as settings_page;
import '../../状态层/外观状态/外观状态.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../状态层/取色状态/取色状态.dart';
import '../../状态层/取色状态/封面氛围取色状态.dart';
import '冷门浏览屏.dart';
import '歌单库屏.dart';
import '首页卡片组件.dart';
import '首页弹窗卡片.dart';
import '首页界面状态.dart';
import '首页桌面壳.dart';

/// 首页四层结构（FourLayerHome）。
class FourLayerHome extends ConsumerStatefulWidget {
  const FourLayerHome({super.key});

  @override
  ConsumerState<FourLayerHome> createState() => _FourLayerHomeState();
}

class _FourLayerHomeState extends ConsumerState<FourLayerHome> {
  late final PageController _pageController = PageController(
    initialPage: FourLayerHomeSpec.initialPage,
  );

  /// 各屏独立的纵向滚动控制器（位置各自保存；首页屏用第 3 个）。
  late final List<ScrollController> _scrollControllers =
      List<ScrollController>.generate(
        FourLayerHomeSpec.pageCount,
        (_) => ScrollController(),
      );

  /// 手指正在横向拖动 PageView（v0.17.1）。
  ///
  /// 说明：光斑层/雾层是全屏 ImageFilter.blur，只有 `onPageChanged` 才知道
  /// "离开中间屏"——而它要等滑动**结束**才触发。也就是说整个拖动过程中，
  /// 一层全屏模糊还在逐帧重算，跟手指抢 GPU，这就是"切屏不跟手"的直观来源。
  /// 现在从 ScrollStart（有手指）到 ScrollEnd 之间直接暂停这两层动画。
  bool _userScrolling = false;

  void _setUserScrolling(bool value) {
    if (_userScrolling == value) return;
    setState(() => _userScrolling = value);
  }

  @override
  void initState() {
    super.initState();
    // 状态驱动的跳页（快捷方块/三点菜单「设置」）：目标页与当前页不一致时平滑滑动。
    // 手势滑动本身会同步回写 pageIndex（onPageChanged），不会形成循环。
    ref.listenManual(homeUiProvider.select((s) => s.pageIndex), (prev, next) {
      if (!mounted) return;
      // 宽屏（桌面）下没有 PageView，PageController 没有 attached position，
      // 此时访问 `page` 会抛 `Bad state: No element`（实测每次点导航都会记一条
      // E [main] 异常）。此时直接跳过平滑滑动，交给 IndexedStack 切换。
      if (!_pageController.hasClients) return;
      final current = _pageController.page?.round() ?? -1;
      if (current != next) {
        // 程序化滑动期间不记录历史（只有用户手势/按钮才记一层）。
        ref.read(homeUiProvider.notifier).markProgrammaticScroll(true);
        _pageController
            .animateToPage(
              next,
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() {
              if (mounted) {
                ref.read(homeUiProvider.notifier).markProgrammaticScroll(false);
              }
            });
      }
    });
  }

  @override
  void dispose() {
    _pageController.dispose();
    for (final c in _scrollControllers) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = ref.watch(accentColorProvider).valueOrNull;
    final scheme = Theme.of(context).colorScheme;
    final ui = ref.watch(homeUiProvider);
    // 桌面宽屏：左侧导航 + 多列内容 + 常驻播放条（见 首页桌面壳.dart）。
    final wide = AppLayout.isWide(context);
    // 背景图（外观自定义）：选了图就铺满首页背景，未选则用取色渐变。
    final appearance = ref.watch(appearanceStateProvider).settings;
    // 背景图（外观自定义）：开关打开且选了图才铺；关掉立刻回到中性底 + 取色渐变，
    // 图片本身与选择都保留（用户反馈：设了图没办法关，只能换一张）。
    final background = appearance.activeBackgroundImage;
    final ambientOpacity = appearance.ambientOpacity;
    // 背景底色（外观 → 背景颜色）：跟随封面 / 中性 / 自定义纯色。
    final rawBase = switch (appearance.backgroundColorMode) {
      BackgroundColorMode.followCover => scheme.surface,
      BackgroundColorMode.neutral => scheme.surface,
      BackgroundColorMode.custom => Color(
        appearance.backgroundColorArgb ?? scheme.surface.toARGB32(),
      ),
    };
    final baseColor =
        appearance.backgroundColorMode == BackgroundColorMode.custom
        ? rawBase
        : scheme.surface;
    final glowColor =
        appearance.backgroundColorMode == BackgroundColorMode.neutral
        ? scheme.surface
        : (appearance.backgroundColorMode == BackgroundColorMode.custom
              ? rawBase
              : (accent ?? scheme.primary));

    // 播放错误/提示：一次性 SnackBar（错误必须有可读提示，禁止静默）。
    ref.listen<String?>(playerStateProvider.select((s) => s.errorText), (
      previous,
      next,
    ) {
      if (next != null && next != previous) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(next)));
        ref.read(playerStateProvider.notifier).clearError();
      }
    });

    // v1.0.5 封面氛围取色：只用作氛围底，不动导航/按钮/EQ。
    // 关闭（mode=off）时 atmosphere 为 null，下面各层都不画。
    final atmosphere = coverSchemeOf(context, ref);

    return Stack(
      fit: StackFit.expand,
      children: [
        // ── 第1层：背景（背景图 或 中性底 + 取色渐变 + 漂移光斑；固定不随滑动重建） ──
        IgnorePointer(
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 宽屏：成熟桌面播放器（MoeKoeMusic / YesPlayMusic）是纯色底 +
              // 实心卡片，不铺壁纸、不做整屏模糊。壁纸+玻璃在 1920 宽下既糊又贵，
              // 卡片压在照片上可读性也差。这里直接给一层稳定底色。
              if (wide)
                ColoredBox(
                  color: Theme.of(context).brightness == Brightness.dark
                      ? const Color(0xFF0E0F12)
                      : const Color(0xFFF6F6F8),
                ),
              if (!wide)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: baseColor,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      glowColor.withValues(
                        alpha:
                            appearance.backgroundColorMode ==
                                BackgroundColorMode.neutral
                            ? 0.0
                            : 0.22,
                      ),
                      baseColor,
                    ],
                    stops: const [0.0, 0.5],
                  ),
                ),
              ),
              // 封面氛围底：极淡的封面色叠在中性底上（有背景图时也会被图中的雾面压住）。
              // 颜色只从 palette token 取（glow / surfaceTop / surfaceBottom）。
              // v1.0.5：宽屏（桌面）也画氛围底——否则常驻播放条 / 设置卡片 / 歌单卡片
              // 背后是纯平底色，BackdropFilter 糊不出任何东西（上一轮的教训）。
              if (atmosphere != null)
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        atmosphere.glow.withValues(alpha: 0.20),
                        atmosphere.surfaceTop.withValues(alpha: 0.10),
                        atmosphere.surfaceBottom.withValues(alpha: 0.0),
                      ],
                      stops: const [0.0, 0.42, 0.9],
                    ),
                  ),
                ),              if (background != null)
                // 内置图走 asset（随包发布），用户图走 file。
                // 之前只认 file，选内置图会画不出来 → 首页退回纯色底。
                background.isAsset
                    ? Image.asset(
                        background.assetPath!,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                      )
                    : Image.file(
                        File(background.filePath),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                      ),
              // 封面取色"洗"在背景图上（v0.9.8）：有背景图时，上面那层取色渐变
              // 会被图整个盖住，用户就会觉得"取色没生效"。这里在图之上再叠一层
              // 很淡的主色（顶部浓、往下淡），换歌时整页色调会跟着封面变。
              if (!wide && background != null && accent != null)
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        accent.withValues(alpha: 0.20),
                        accent.withValues(alpha: 0.07),
                        accent.withValues(alpha: 0.0),
                      ],
                      stops: const [0.0, 0.45, 0.85],
                    ),
                  ),
                ),
              // 中间层雾面：不透明度由"外观 → 中间层透明度"控制。
              // 有背景图时必须压住图（否则白字看不清），没有图时只做很轻的一层，
              // 让取色渐变仍然是主角。
              if (!wide)
                ColoredBox(
                  color: scheme.surface.withValues(
                    alpha: background != null
                        ? (0.30 + ambientOpacity * 0.55).clamp(0.30, 0.92)
                        : (ambientOpacity * 0.22).clamp(0.0, 0.22),
                  ),
                ),
              // v0.16.3：用内置演示图片时，上半屏飘少量薄雾。
              // 慢速长循环 + 多团异相位，循环用 ping-pong 倒放，不会突兀跳回原位。
              if (!wide &&
                  background != null &&
                  background.isAsset &&
                  !DriftingLightSpots.debugStaticMode)
                _DriftingMist(
                  paused:
                      _userScrolling ||
                      ui.pageIndex != FourLayerHomeSpec.centerPage ||
                      ui.overlay != HomeOverlayCard.none,
                ),
              // 光斑层：整层单次模糊 + 整层 RepaintBoundary；
              // 非中间屏或弹窗打开时暂停动画（切屏手势期间不重算）。
              // 宽屏不画光斑层：整层 ImageFilter.blur 在 1920 宽下逐帧重算，
              // 是桌面"点一下卡一下"的主要来源；桌面要的是稳定帧率。
              if (!wide)
                DriftingLightSpots(
                paused:
                    _userScrolling ||
                    ui.pageIndex != FourLayerHomeSpec.centerPage ||
                    ui.overlay != HomeOverlayCard.none,
              ),
            ],
          ),
        ),

        // ── 第2层（宽屏）：桌面外壳 = 左侧导航 + 当前屏内容 + 常驻播放条 ──
        if (wide)
          Row(
            children: [
              DesktopNavRail(
                currentIndex: ui.pageIndex,
                onSelect: (index) =>
                    ref.read(homeUiProvider.notifier).goPage(index),
              ),
              Expanded(
                child: Column(
                  children: [
                    // 扫描状态条（v1.0.2）：挂在内容区顶部，首页/曲库/设置都看得到。
                    // 平时高度 0 不占版面；扫描超过 350ms 才上屏，扫完自动收起。
                    const ScanStatusBar(),
                    Expanded(
                      child: _DesktopStage(
                        pageIndex: ui.pageIndex,
                        scrollController: _scrollControllers[2],
                      ),
                    ),
                    // 播放条横跨内容区，任何一屏都能直接控制播放。
                    // 播放中每 400ms 刷新一次，用 RepaintBoundary 把它和上方的
                // 长列表隔开，避免整屏重绘。
                const RepaintBoundary(child: DesktopPlayerBar()),
                  ],
                ),
              ),
            ],
          ),

        // ── 第2层（窄屏）：四屏内容 ──
        if (!wide)
          NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.depth != 0) return false;
            if (n is ScrollStartNotification && n.dragDetails != null) {
              _setUserScrolling(true);
            } else if (n is ScrollEndNotification) {
              _setUserScrolling(false);
            }
            return false;
          },
          child: PageView(
            controller: _pageController,
            onPageChanged: (index) =>
                ref.read(homeUiProvider.notifier).syncPageFromGesture(index),
            children: [
              RepaintBoundary(
                child: settings_page.SettingsPageShell(
                  key: const PageStorageKey('settings-embedded'),
                  // 返回只回上一层（走历史栈），最多回到首页。
                  embeddedBack: () {
                    ref.read(homeUiProvider.notifier).backOneLayer();
                  },
                ),
              ),
              const RepaintBoundary(
                child: LibraryScreen(key: PageStorageKey('library')),
              ),
              // 中屏：首页信息流。
              RepaintBoundary(
                child: _HomeCenterPage(scrollController: _scrollControllers[2]),
              ),
              const RepaintBoundary(
                child: DeepBrowseScreen(key: PageStorageKey('deep-browse')),
              ),
            ],
          ),
        ),

        // ── 第3层：首页顶栏（仅中间页显示，其余屏各有自己的头部） ──
        if (!wide && ui.pageIndex == FourLayerHomeSpec.centerPage)
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.page,
                  8,
                  AppSpacing.page,
                  4,
                ),
                child: HomeTopBar(),
              ),
            ),
          ),

        // ── 第3.4层：扫描状态条（手机端；顶栏下方浮一条，不遮底部播放条） ──
        if (!wide)
          Positioned(
            top: MediaQuery.of(context).padding.top + 52,
            left: 0,
            right: 0,
            child: const ScanStatusBar(floating: true),
          ),

        // ── 第3.5层：底部四屏指示点（v1.0.5：不做悬浮标签卡，沿用原样式） ──
        // 用户反馈：布局不合他的，不要额外标签卡，只借鉴取色与毛玻璃材质。
        // 交互沿用 v1.0.4（一条不少）：点即跳转、hover 手型、tooltip 走 i18n、
        // 热区 28×28；索引仍由 homeUiProvider.pageIndex 单一驱动，
        // 顺序 = 设置/曲库/首页/浏览（与左侧导航栏同一套键）。
        if (!wide)
          Positioned(
            left: 0,
            right: 0,
            bottom: 4 + MediaQuery.of(context).padding.bottom,
            child: _PageDots(
              count: FourLayerHomeSpec.pageCount,
              current: ui.pageIndex,
              onSelect: (index) =>
                  ref.read(homeUiProvider.notifier).goPage(index),
            ),
          ),
        // ── 第4层：弹窗卡片层（最顶，含遮罩） ──
        const HomeOverlayHost(),
      ],
    );
  }
}

/// 中屏（首页）：信息卡片流（对照首页草图的卡片层次，大小不一、不平均排布）。
class _HomeCenterPage extends ConsumerWidget {
  const _HomeCenterPage({
    required this.scrollController,
    this.wide = false,
    this.showBottomPlayer = true,
  });

  final ScrollController scrollController;

  /// 宽屏（桌面）：两列排布 + 内容限宽居中。
  final bool wide;

  /// 是否显示页面自带的底部播放卡（桌面上由常驻播放条取代）。
  final bool showBottomPlayer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // v0.9.4 布局（用户反馈）：
    //   · 上半部分是可滚动信息流（顶部对齐）；
    //   · 底部播放卡**常驻悬浮在页码点上方**，不随内容滚动、不被内容顶走。
    // 之前把播放卡放在 ScrollView 末尾，内容再多就滚出屏幕、内容再少就悬在半空，
    // 所以"下边缘"永远对不齐——这类常驻控件必须出滚动区。
    // ── 宽屏：左右两列（左：正在播放 + 问候；右：搜索 + 快捷方块） ──
    // 宽屏下不再把单列卡片拉满整窗（用户反馈"卡片被拉满整个窗口"）。
    if (wide) {
      return DesktopHomePage(
        onOpenLibrary: () => ref.read(homeUiProvider.notifier).goPage(1),
      );
    }
    final mq = MediaQuery.of(context);
    final topPad = mq.padding.top + 56;
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            controller: scrollController,
            padding: EdgeInsets.fromLTRB(
              AppSpacing.page,
              topPad,
              AppSpacing.page,
              12,
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 主卡（最大）：正在播放 + 当前歌词 + 表情圆。
                NowPlayingCard(),
                SizedBox(height: AppSpacing.gap),
                // 轻量条（无背板）：云朵 + 问候语。
                GreetingStrip(),
                SizedBox(height: AppSpacing.gap),
                // 搜索行 + 三点菜单。
                HomeSearchRow(),
                SizedBox(height: AppSpacing.gap),
                // 2×2 快捷方块。
                QuickGrid(),
              ],
            ),
          ),
        ),
        // 常驻底部播放卡（含进度条与播控）。
        if (showBottomPlayer) const BottomPlayerCard(),
      ],
    );
  }
}

/// 桌面内容区：四屏用 IndexedStack 承载（不横滑，各屏状态各自保留）。
class _DesktopStage extends ConsumerWidget {
  const _DesktopStage({
    required this.pageIndex,
    required this.scrollController,
  });

  final int pageIndex;
  final ScrollController scrollController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return IndexedStack(
      index: pageIndex,
      children: [
        RepaintBoundary(
          child: settings_page.SettingsPageShell(
            key: const PageStorageKey('settings-embedded'),
            embeddedBack: () {
              ref.read(homeUiProvider.notifier).backOneLayer();
            },
          ),
        ),
        const RepaintBoundary(
          child: LibraryScreen(key: PageStorageKey('library')),
        ),
        RepaintBoundary(
          child: _HomeCenterPage(
            scrollController: scrollController,
            wide: true,
            showBottomPlayer: false,
          ),
        ),
        const RepaintBoundary(
          child: DeepBrowseScreen(key: PageStorageKey('deep-browse')),
        ),
      ],
    );
  }
}

/// 首页结构常量（四页、默认中间首页）。
class FourLayerHomeSpec {
  const FourLayerHomeSpec._();

  static const int pageCount = 4;
  static const int initialPage = 2;
  static const int centerPage = 2;
}

/// 底部四屏指示点（v1.0.4 起可交互）：点哪个点就切到对应屏。
///
/// 为什么保留“点”而不是直接上侧边栏：小窗（宽 < 1080）下侧边栏会挤掉内容区，
/// 用户明确要求保持简洁小窗形态，只把点变成可点的页面选择器。
///
/// 可访问性：视觉 6px（选中 18×6），但点击热区 28×28；每个点带 i18n tooltip
/// （设置/曲库/首页/浏览），英文下用单行 + 省号，不会把行高撑开。
class _PageDots extends StatelessWidget {
  const _PageDots({
    required this.count,
    required this.current,
    required this.onSelect,
  });

  final int count;
  final int current;
  final ValueChanged<int> onSelect;

  /// 每屏对应的导航名，**顺序与 PageView 屏顺序一致**
  /// （0 设置 / 1 曲库 / 2 首页 / 3 浏览），与左侧导航栏同一套 i18n 键。
  static const List<String> _labels = <String>['设置', '曲库', '首页', '浏览'];

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < count; i++)
          _PageDot(
            key: ValueKey<int>(i),
            label: i < _labels.length ? _labels[i] : '',
            selected: i == current,
            onTap: () => onSelect(i),
          ),
      ],
    );
  }
}

/// 单个可点击的指示点（悬停提亮 + 手型光标 + i18n tooltip）。
class _PageDot extends StatefulWidget {
  const _PageDot({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_PageDot> createState() => _PageDotState();
}

class _PageDotState extends State<_PageDot> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dotColor = widget.selected
        ? scheme.primary.withValues(alpha: 0.85)
        : scheme.onSurface.withValues(alpha: _hovering ? 0.38 : 0.16);
    return Tooltip(
      message: t(widget.label),
      waitDuration: const Duration(milliseconds: 350),
      preferBelow: false,
      verticalOffset: 8,
      // 语义由下面显式的 Semantics 提供，避免 tooltip 再报一遍。
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        selected: widget.selected,
        label: t(widget.label),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() => _hovering = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: SizedBox(
              width: 28,
              height: 28,
              child: Center(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  width: widget.selected ? 18 : 6,
                  height: _hovering && !widget.selected ? 8 : 6,
                  decoration: BoxDecoration(
                    color: dotColor,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 内置演示图片背景：上半屏缓慢漂移的薄雾（v0.16.3）。
///
/// 设计要点：
///   · 只渲染上半屏（heightFactor 0.55），不挡中下部内容；
///   · 多团雾各自相位/速度不同，整体看不出规律循环；
///   · 单个动画用 repeat(reverse: true)（ping-pong 倒放），到边界平滑折返，
///     不会"跳回原位"造成突兀感；周期约 26 秒，足够慢。
///   · 非中间屏或弹窗打开时暂停，省帧预算（与光斑层一致）。
class _DriftingMist extends StatefulWidget {
  const _DriftingMist({this.paused = false});

  final bool paused;

  @override
  State<_DriftingMist> createState() => _DriftingMistState();
}

class _DriftingMistState extends State<_DriftingMist>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 26),
    );
    if (!widget.paused) _c.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant _DriftingMist oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.paused != oldWidget.paused) {
      if (widget.paused) {
        _c.stop();
      } else if (!_c.isAnimating) {
        _c.repeat(reverse: true);
      }
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: 0.55,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _c.value; // 0..1
            return Stack(
              fit: StackFit.expand,
              children: [
                _mistBlob(
                  t: t,
                  phase: 0.0,
                  speed: 1.0,
                  size: 240,
                  baseX: 0.2,
                  baseY: 0.15,
                  driftX: 0.5,
                  driftY: 0.25,
                  alpha: 0.10,
                ),
                _mistBlob(
                  t: t,
                  phase: 0.3,
                  speed: 0.7,
                  size: 300,
                  baseX: 0.6,
                  baseY: 0.05,
                  driftX: 0.45,
                  driftY: 0.3,
                  alpha: 0.08,
                ),
                _mistBlob(
                  t: t,
                  phase: 0.6,
                  speed: 1.3,
                  size: 180,
                  baseX: 0.85,
                  baseY: 0.35,
                  driftX: 0.4,
                  driftY: 0.2,
                  alpha: 0.07,
                ),
                _mistBlob(
                  t: t,
                  phase: 0.15,
                  speed: 0.9,
                  size: 260,
                  baseX: 0.05,
                  baseY: 0.4,
                  driftX: 0.55,
                  driftY: 0.22,
                  alpha: 0.06,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// 一团雾：正弦波让位置在 [base, base+drift] 间平滑往返（配合 ping-pong 折返）。
  Widget _mistBlob({
    required double t,
    required double phase,
    required double speed,
    required double size,
    required double baseX,
    required double baseY,
    required double driftX,
    required double driftY,
    required double alpha,
  }) {
    final wave = math.sin((t * speed + phase) * 2 * math.pi);
    final k = (wave + 1) / 2; // 0..1
    final ax = ((baseX + driftX * k) * 2 - 1).clamp(-1.0, 1.0);
    final ay = ((baseY + driftY * k) * 2 - 1).clamp(-1.0, 1.0);
    return Align(
      alignment: Alignment(ax, ay),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              Colors.white.withValues(alpha: alpha),
              Colors.white.withValues(alpha: 0.0),
            ],
          ),
        ),
      ),
    );
  }
}
