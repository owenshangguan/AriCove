// 应用根：整个 App 外壳、主题、路由挂载。
// 页面层最外层装配：读明暗模式与封面取色，挂载路由；启动时做一次性状态恢复。
//
// 启动恢复（在首帧后异步执行，不阻塞 UI）：
//   · 播放细节（倍速/模式/进度记忆/最近已播）
//   · 歌单/收藏/喜欢/最近播放
//   · "启动时扫描"（v1.0.2 起默认开）：缓存失效/盘上有变化才扫，
//     扫描期间顶部有"正在扫描音频，目录较大请稍候"状态条

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '共用组件/毛玻璃控制.dart';

import '核心层/本地存储/设置存储.dart';
import '核心层/多语言/多语言服务.dart';
import '核心层/多语言/多语言状态.dart';
import '核心层/路由/应用路由.dart';
import '核心层/主题/应用主题.dart';
import '核心层/主题/明暗模式.dart';
import '核心层/工具/应用日志.dart';
import '核心层/工具/应用提示.dart';
import '功能模块/闹钟/响铃浮层.dart';
import '共用组件/桌面快捷键.dart';
import '共用组件/窗口外观.dart';
import '共用组件/桌面适配.dart';
import '共用组件/悬浮歌词浮层.dart';
import '共用组件/氛围粒子层.dart';
import '状态层/外观状态/外观状态.dart';
import '状态层/歌曲列表状态/歌曲列表状态.dart';
import '状态层/歌曲列表状态/歌单状态.dart';
import '状态层/取色状态/取色状态.dart';
import '状态层/设置状态/设置状态.dart';
import '状态层/字体状态/字体状态.dart';
import '状态层/问候状态/问候状态.dart';
import '状态层/播放器状态/播放器状态.dart';
import '状态层/音频能力状态/音频格式状态.dart';
import '数据层/取数仓库/在线歌词补全.dart';

/// 应用根组件（MusicAppRoot）：主题 + 路由 + 启动恢复。
class MusicAppRoot extends ConsumerStatefulWidget {
  const MusicAppRoot({super.key});

  @override
  ConsumerState<MusicAppRoot> createState() => _MusicAppRootState();
}

class _MusicAppRootState extends ConsumerState<MusicAppRoot>
    with WidgetsBindingObserver {
  /// 格式自检的启动定时器（可取消：widget 树销毁后不留 pending timer）。
  Timer? _probeTimer;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _probeTimer?.cancel();
    super.dispose();
  }

  /// 回到前台：Android 会把后台定时器挂起，"每小时更新天气"必然漂。
  /// 这里补拉一次（按时间戳判断，没过期不会发请求）+ 重挂心跳。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      unawaited(ref.read(greetingStateProvider.notifier).onAppResumed());
    }
  }

  @override
  void initState() {
    super.initState();
    // v0.18.12：监听前后台切换（天气自动更新的补拉靠它）。
    WidgetsBinding.instance.addObserver(this);
    // 首帧后再恢复（避免在 build 期间改 Provider 状态）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 模块8：闹钟响铃播放 + 番茄钟阶段提示的应用层接线（幂等）。
      AlarmPomodoroWiring.register(ref);
      _restore();
    });
  }

  Future<void> _restore() async {
    try {
      // v0.14.0：多语言（跟随系统/手动选择）——先于其他恢复，
      // 语言生效后界面文案随重建切换。
      await ref.read(languageSettingProvider.notifier).restore();
      // 1.0.6：明暗模式（浅/深/跟随系统）以前只存内存，重启丢失。
      // 放在最前面：主题模式一变，整棵树首帧就是对的，不会先黑后白闪一下。
      await ref.read(settingsProvider.notifier).restoreBrightnessMode();
      // 外观与动效（本轮整改：真实控件后需要读回，否则重启就回到默认）。
      await ref.read(appearanceStateProvider.notifier).restore();
      await ref.read(settingsProvider.notifier).restoreMotion();
      // 手动主色（外观页选色 / 配色方案应用）持久化在主色键里。
      // 关键修正（第十批）：只有用户**显式选择"固定主色"**时才恢复，
      // 否则清掉残留值，保证默认永远跟随当前歌曲封面变色。
      final store = SettingsStore.instance;
      if (store.isAttached) {
        final followRaw = await store.read(SettingsKeys.accentFollowCover);
        final followCover = followRaw == null || followRaw == '1';
        final raw = await store.read(SettingsKeys.manualAccent);
        final value = int.tryParse(raw ?? '');
        if (followCover) {
          // 清理历史版本留下的固定主色（否则用户永远看不到换歌变色）。
          if (value != null) {
            await store.write(SettingsKeys.manualAccent, '');
          }
          ref.read(manualAccentProvider.notifier).state = null;
        } else if (value != null) {
          ref.read(manualAccentProvider.notifier).state = Color(value);
        }
      }
      await ref.read(settingsProvider.notifier).restoreFontConfig();
      await ref.read(settingsProvider.notifier).restoreFontDisplay();
      await ref.read(settingsProvider.notifier).restoreSources();
      await ref.read(playerStateProvider.notifier).restorePlaybackDetails();
      await ref.read(playlistStateProvider.notifier).restore();
      final scanSettings =
          await ref.read(songListProvider.notifier).loadScanSettings();
      ref.read(songListProvider.notifier).scanSettings = scanSettings;
      // 曲库缓存：冷启动先把上次扫描结果读回来，播放状态层才能恢复队列；
      // 没缓存/缓存失效时保持空，等用户扫描或下面按设置自动扫描。
      await ref.read(songListProvider.notifier).restoreCachedLibrary();
      // v0.16.5：每次进软件自动校验一次本地文件是否还在——
      // 本地已删除的歌从「全部歌曲」移除（自建歌单里置灰提示）。
      await ref.read(songListProvider.notifier).refreshPresence();
      // 上次会话 → 全局状态（当前曲/队列/进度/模式/音量，不自动起播）。
      await ref.read(playerStateProvider.notifier).restoreSessionFromMemory();
      if (scanSettings.scanOnStartup) {
        // v1.0.2：默认开启。autoScanOnStartup 先问缓存——缓存有效就跳过
        // 全量重扫（首启直接用上次曲库），只有第一次/盘上真变了才扫。
        AppLog.i('app', '启动时扫描已开启，检查是否需要扫描');
        await ref.read(songListProvider.notifier).autoScanOnStartup();
        // 扫描完成后曲库才就绪：再尝试一次会话恢复（有缓存时上面已恢复）。
        await ref.read(playerStateProvider.notifier).restoreSessionFromMemory();
      }
    } catch (e, s) {
      AppLog.e('app', '启动恢复失败', detail: '$e\n$s');
    }

    // 设备解码格式自检（v0.9.7）：等启动高峰过去再跑，全程静默、可被打断。
    // 用 Timer 而不是 Future.delayed：页面销毁时能取消，不留悬挂任务。
    _probeTimer?.cancel();
    _probeTimer = Timer(const Duration(seconds: 6), () {
      unawaited(_probeAudioFormats());
      // 歌词缓存维护：清掉旧版（文件名碰撞的）缓存目录，再按 LRU 裁剪。
      // 放在启动 6 秒后跑，不抢扫描/首帧的 IO。
      unawaited(OnlineLyricsService.maintainCache());
    });
  }

  Future<void> _probeAudioFormats() async {
    try {
      if (!mounted) return;
      final controller = ref.read(audioFormatSupportProvider.notifier);
      await controller.restore();
      await controller.runIfNeeded();
    } catch (e) {
      AppLog.w('probe', '格式自检失败（不影响使用）', detail: '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    // v0.14.0：语言设置——watch 它使语言切换时整个 MaterialApp 重建，
    // 全部页面文本随 build 重算 I18n.t()（即时切换，无需重启）。
    final languageSetting = ref.watch(languageSettingProvider);
    final currentMode = ref.watch(brightnessModeProvider);
    // 页面转场（动效设置）：主题重建即对之后打开的页面生效。
    final motion = ref.watch(settingsProvider.select((s) => s.motion));
    // 封面取色：加载中/失败时用最近一次结果，再退中性底（不闪烁）。
    final accentAsync = ref.watch(accentColorProvider);
    // 用户字体：已启用且加载成功时替换全局字体族（null = 系统默认）。
    final fontFamily = ref.watch(userFontFamilyProvider).valueOrNull;
    final lastAccent = ref.watch(lastAccentSeedProvider);
    final fontScale = ref.watch(settingsProvider.select((s) => s.fontScale));
    // v0.14.0：字色按明暗模式各存一份——深色主题用深色模式那套字色，
    // 浅色主题用浅色模式那套（互不干扰；此前只有一个全局字色，
    // 深色选的颜色切到浅色就"没了颜色"）。
    final fontColorDarkArgb =
        ref.watch(settingsProvider.select((s) => s.fontColorDarkArgb));
    final fontColorLightArgb =
        ref.watch(settingsProvider.select((s) => s.fontColorLightArgb));
    // 自适应字色（取主题色动态反明度 / 反色，默认为开）。
    final fontConfig = ref.watch(settingsProvider.select((s) => s.fontConfig));
    final accent = accentAsync.valueOrNull ?? lastAccent;
    // 记录最近一次成功取色（供番茄钟与下一首过渡兜底）。
    if (accentAsync.valueOrNull != null && accentAsync.valueOrNull != lastAccent) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.read(lastAccentSeedProvider.notifier).state =
              accentAsync.valueOrNull;
        }
      });
    }

    return MaterialApp.router(
      // 语言变化 → key 变化 → 全树重建：t() 重新取表，界面即时切换语言。
      key: ValueKey('i18n-${languageSetting.effective.code}'),
      title: 'AriCove',
      // 桌面：鼠标可拖动滚动 + 常显滚动条（手机端行为不变）。
      scrollBehavior: const DesktopScrollBehavior(),
      debugShowCheckedModeBanner: false,
      // 全局轻提示：状态层（播放失败/音效降级）拿不到 BuildContext，
      // 失败原因必须能上屏（20261215：本地歌全无声、一句提示都没有）。
      scaffoldMessengerKey: AppToast.messengerKey,
      routerConfig: appRouter,
      locale: languageSetting.effective.toLocale(),
      supportedLocales: [
        for (final lang in AppLanguage.values) lang.toLocale(),
      ],
      // 本地化委托：Material/Cupertino 内置文案随 locale 走（返回键、日期等）。
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: buildLightTheme(
          accent: accent,
          transition: motion.pageTransition,
          fontFamily: fontFamily,
          fontColor: fontColorLightArgb == null
              ? null
              : Color(fontColorLightArgb),
          invertLightness: fontConfig.invertLightness,
          invertHue: fontConfig.invertHue),
      darkTheme: buildDarkTheme(
          accent: accent,
          transition: motion.pageTransition,
          fontFamily: fontFamily,
          fontColor:
              fontColorDarkArgb == null ? null : Color(fontColorDarkArgb),
          invertLightness: fontConfig.invertLightness,
          invertHue: fontConfig.invertHue),
      themeMode: brightnessModeToThemeMode(currentMode),
      builder: (context, child) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        // Windows 原生标题栏（AriCove / 最小化 / 最大化 / 关闭 那一条）跟随
        // 应用主题：深色主题深色条、浅色主题浅灰条，不再是刺眼的白条。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          WindowChrome.sync(Theme.of(context).colorScheme);
        });
        // 统一文字缩放上限，避免超大字体挤坏卡片（无障碍与视觉稳定平衡）。
        final mq = MediaQuery.of(context);
        GlassBlurController.instance
            .bind(ProviderScope.containerOf(context, listen: false));
        return NotificationListener<ScrollNotification>(
          onNotification: (note) {
            if (note is ScrollStartNotification) {
              GlassBlurController.instance.freeze();
            } else if (note is ScrollEndNotification) {
              // 1.0.6：滚轮一格一个 End，立刻解冻会让全部玻璃卡反复重建
              // （设置页滚起来明显卡）。改成稍后解冻，连续滚动只冻一次。
              GlassBlurController.instance.unfreezeSoon();
            }
            return false;
          },
          child: DesktopShortcutHost(

          child: Stack(
            children: [
            Positioned.fill(
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                // 系统栏透明 + 图标明暗跟随主题：避免顶部出现黑条/白图标看不清。
                value: SystemUiOverlayStyle(
                  statusBarColor: Colors.transparent,
                  statusBarIconBrightness:
                      isDark ? Brightness.light : Brightness.dark,
                  statusBarBrightness:
                      isDark ? Brightness.dark : Brightness.light,
                  systemNavigationBarColor: Colors.transparent,
                  systemNavigationBarDividerColor: Colors.transparent,
                  systemNavigationBarIconBrightness:
                      isDark ? Brightness.light : Brightness.dark,
                ),
                child: MediaQuery(
                  data: mq.copyWith(
                    // 系统缩放 × 用户字号倍率，再统一夹紧上限，避免超大字体挤坏卡片。
                    textScaler: TextScaler.linear(
                      (mq.textScaler.scale(14) / 14 * fontScale)
                          .clamp(0.8, 1.45),
                    ),
                  ),
                  child: child ?? const SizedBox.shrink(),
                ),
              ),
            ),
            // 氛围粒子层（v1.0.5 第五轮）：全应用唯一一份，挂在路由**之上**，
            // 所以首页 / 曲库 / 浏览 / 设置 / 播放页 / 歌词页看到的是同一片在动，
            // 切页不重建、不重置。IgnorePointer 在层内部包好了，绝不会吃点击。
            const Positioned.fill(child: AtmosphereParticles()),
            // 悬浮歌词（应用内浮层；关闭时零成本，不占布局）。
            const FloatingLyricsOverlay(),
            // 模块8：闹钟响铃浮层（非响铃时为透明浮层，不占布局）。
            const RingingOverlay(),
            ],
          ),
          ),
        );
      },
    );
  }
}
