// 路由：页面跳转表（按页面与导航规划重排）。
//
// 导航模型（详见 页面与导航规划.md）：
//   · 主页横向三屏（左 歌单库 / 中 首页 / 右 冷门浏览）在同一个 '/' 路由内用 PageView 承载，
//     默认中间；不是三个路由，也不能用底部导航切；
//   · 播放页、设置页为**点击直达独立路由**：进入/返回不影响三屏停留位置；
//   · 沉浸层（歌词 + 番茄钟）为覆盖式全屏路由，进入即隐藏系统栏；
//   · 设置内二级页全部保留嵌套路由，能进能返；
//   · AI 助手只注册路由、不暴露入口。
//
// 注意：go_router 的 path 不支持非 ASCII，URL 一律 ASCII（中文语义在 RouteNames）。

import 'package:go_router/go_router.dart';

import '../../功能模块/AI助手/AI助手模块占位.dart';
import '../../功能模块/外观自定义/外观自定义页占位.dart';
import '../../功能模块/外观自定义/配色方案页占位.dart';
import '../../功能模块/外观自定义/背景图管理页占位.dart';
import '../../功能模块/曲库/歌单与分类页占位.dart';
import '../../功能模块/曲库/歌单歌曲列表页.dart';
import '../../功能模块/首页/首页壳.dart';
import '../../功能模块/首页/首页界面状态.dart' show LibrarySection;
import '../../功能模块/播放器控制/播放页.dart';
import '../../功能模块/播放器控制/录音机页.dart';
import '../../功能模块/播放器控制/定时停止页.dart';
import '../../功能模块/播放日常/播放日常设置页占位.dart';
import '../../功能模块/悬浮歌词/悬浮歌词设置页占位.dart';
import '../../功能模块/沉浸式歌词/沉浸式歌词页占位.dart';
import '../../功能模块/动效视效/动效视效设置页占位.dart';
import '../../功能模块/动效视效/防烧屏设置页.dart';
import '../../功能模块/设置/字体管理页占位.dart';
import '../../功能模块/设置/格式支持页占位.dart';
import '../../功能模块/设置/日志查看页.dart';
import '../../功能模块/设置/音效设置页占位.dart';
import '../../功能模块/设置/音源管理页占位.dart';
import '../../功能模块/设置/设置壳.dart';
import '../../功能模块/设置/多语言管理页.dart';
import '../../功能模块/番茄钟/番茄钟页占位.dart';
import '../../功能模块/问候/问候与天气设置页占位.dart';
import '../../功能模块/闹钟/音乐闹钟页占位.dart';
import '../常量/应用常量.dart';

/// 顶层路由跳转表（appRouter）。
final GoRouter appRouter = GoRouter(
  initialLocation: RoutePaths.home,
  routes: [
    // ── 主页（横向三屏容器） ──
    GoRoute(
      path: RoutePaths.home,
      name: RouteNames.home,
      builder: (context, state) => const HomePageShell(),
    ),

    // ── 歌单歌曲列表页（v0.17.0：左一屏点歌单/系统列表跳这里） ──
    // query: ?playlist=<歌单 id> 或 ?section=all|liked|favorites|recent
    GoRoute(
      path: RoutePaths.librarySongs,
      name: RouteNames.librarySongs,
      builder: (context, state) {
        final section = switch (state.uri.queryParameters['section']) {
          'all' => LibrarySection.all,
          'liked' => LibrarySection.liked,
          'favorites' => LibrarySection.favorites,
          'recent' => LibrarySection.recent,
          'recentAdded' => LibrarySection.recentAdded,
          'mostPlayed' => LibrarySection.mostPlayed,
          'history' => LibrarySection.history,
          _ => null,
        };
        return PlaylistSongsPage(
          playlistId: state.uri.queryParameters['playlist'],
          section: section,
        );
      },
    ),

    // ── 播放页（点击直达，独立路由） ──
    GoRoute(
      path: RoutePaths.playPage,
      name: RouteNames.playPage,
      builder: (context, state) => const PlayPage(),
    ),

    // ── 设置（独立上层，点击直达；含全部二级页） ──
    GoRoute(
      path: RoutePaths.settings,
      name: RouteNames.settings,
      builder: (context, state) => const SettingsPageShell(),
      routes: [
        GoRoute(
          path: RoutePaths.equalizerSub,
          name: RouteNames.equalizer,
          builder: (context, state) => const EqualizerPageStub(),
        ),
        GoRoute(
          path: RoutePaths.formatSupportSub,
          name: RouteNames.formatSupport,
          builder: (context, state) => const FormatSupportPageStub(),
        ),
        GoRoute(
          path: RoutePaths.sourceManageSub,
          name: RouteNames.sourceManage,
          builder: (context, state) => const SourceManagePageStub(),
        ),
        GoRoute(
          path: RoutePaths.fontManageSub,
          name: RouteNames.fontManage,
          builder: (context, state) => const FontManagePageStub(),
        ),
        // v0.14.0：多语言管理（设置页原"字体管理"入口换到这里）。
        GoRoute(
          path: RoutePaths.languageSub,
          name: RouteNames.language,
          builder: (context, state) => const LanguageManagePage(),
        ),
        GoRoute(
          path: RoutePaths.logsSub,
          name: RouteNames.logs,
          builder: (context, state) => const LogViewerPage(),
        ),
        GoRoute(
          path: RoutePaths.appearanceSub,
          name: RouteNames.appearance,
          builder: (context, state) => const AppearanceSettingsPageStub(),
          routes: [
            GoRoute(
              path: RoutePaths.skinPresetsSub,
              name: RouteNames.skinPresets,
              builder: (context, state) => const SkinPresetPageStub(),
            ),
            GoRoute(
              path: RoutePaths.backgroundImagesSub,
              name: RouteNames.backgroundImages,
              builder: (context, state) => const BackgroundImagePageStub(),
            ),
          ],
        ),
        GoRoute(
          path: RoutePaths.motionSub,
          name: RouteNames.motion,
          builder: (context, state) => const MotionSettingsPageStub(),
        ),
        GoRoute(
          path: RoutePaths.burnInGuardSub,
          name: RouteNames.burnInGuard,
          builder: (context, state) => const BurnInGuardPage(),
        ),
        GoRoute(
          path: RoutePaths.greetingSub,
          name: RouteNames.greeting,
          builder: (context, state) => const GreetingSettingsPageStub(),
        ),
        GoRoute(
          path: RoutePaths.alarmSub,
          name: RouteNames.alarm,
          builder: (context, state) => const MusicAlarmPageStub(),
        ),
        GoRoute(
          path: RoutePaths.pomodoroSub,
          name: RouteNames.pomodoro,
          builder: (context, state) => const PomodoroPageStub(),
        ),
        GoRoute(
          path: RoutePaths.floatingLyricsSub,
          name: RouteNames.floatingLyrics,
          builder: (context, state) => const FloatingLyricsPageStub(),
        ),
        GoRoute(
          path: RoutePaths.playDailySub,
          name: RouteNames.playDaily,
          builder: (context, state) => const PlayDailySettingsPageStub(),
        ),
        // 曲库二级页（由左一屏"全部/分组"进入的详细分类页）
        GoRoute(
          path: RoutePaths.libraryPlaylistsSub,
          name: RouteNames.libraryPlaylists,
          builder: (context, state) => const PlaylistAndGroupPageStub(),
        ),
      ],
    ),

    // ── 竖条菜单独立入口 ──
    GoRoute(
      path: RoutePaths.sleepTimerPage,
      name: RouteNames.sleepTimer,
      builder: (context, state) => const SleepTimerPage(),
    ),
    GoRoute(
      path: RoutePaths.recorderPage,
      name: RouteNames.recorder,
      builder: (context, state) => const RecorderPage(),
    ),

    // ── 沉浸式界面（歌词 / 番茄钟 / 定时关闭 / 录音 / 闹钟 统一容器） ──
    // ?mode=lyrics|pomodoro|sleep|recorder|alarm 直接进入对应功能。
    GoRoute(
      path: RoutePaths.immersiveLyrics,
      name: RouteNames.immersiveLyrics,
      builder: (context, state) {
        final mode = switch (state.uri.queryParameters['mode']) {
          'lyrics' => ImmersiveMode.lyrics,
          'pomodoro' => ImmersiveMode.pomodoro,
          'sleep' => ImmersiveMode.sleepTimer,
          'recorder' => ImmersiveMode.recorder,
          'alarm' => ImmersiveMode.alarm,
          _ => null,
        };
        return ImmersiveLyricsPageStub(
          initialPomodoro: mode == ImmersiveMode.pomodoro,
          initialMode: mode,
        );
      },
    ),

    // ── AI 助手：仅注册位，不暴露入口 ──
    GoRoute(
      path: RoutePaths.aiAssistant,
      name: RouteNames.aiAssistant,
      builder: (context, state) => const AiAssistantPageStub(),
    ),
  ],
);
