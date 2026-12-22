// 主入口：程序启动，初始化基础设施。
// 分层纪律：入口只负责装配（目录/日志/存储 + ProviderScope + 应用根），不做业务。
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mpv_audio_kit/mpv_audio_kit.dart';
import 'package:path_provider/path_provider.dart';


import '核心层/常量/应用常量.dart';
import '核心层/本地存储/日志落盘.dart';
import '核心层/本地存储/设置存储.dart';
import '核心层/工具/应用日志.dart';
import '核心层/许可/第三方许可登记.dart';
import '数据层/取数仓库/曲库缓存仓库.dart';
import '数据层/取数仓库/原生媒体通知.dart';
import '数据层/取数仓库/音效/均衡器引擎.dart';
import '数据层/取数仓库/播放内核.dart';
import '应用根.dart';
import '核心层/路由/应用路由.dart';
import '状态层/定时关闭状态/定时关闭状态.dart';
import '核心层/本地存储/密钥存储.dart';

Future<void> main() async {
  // 全局错误兜底（规格十七·补第 1 条）：未捕获异常与 FlutterError 先写本地日志，
  // 不导致白屏崩溃；远程上报默认关（见 核心层/工具/错误上报接口.dart）。
  await runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();

    // 许可合规（v0.16.9+32 许可合规版）：把 libmpv / FFmpeg 等许可全文注册进
    // LicenseRegistry，供「设置 → 本机与关于 → 开源许可」显示；必须在 runApp 前。
    registerThirdPartyLicenses();

    AppLog.installErrorHooks();

    // mpv 音频内核（v0.13.0）：libmpv 后端，必须在任何 Player 创建前初始化一次。
    // 失败不阻塞启动：播放时 engine 会再给出可读错误。
    try {
      MpvAudioKit.ensureInitialized();
      AppLog.i('app', 'mpv 音频内核已初始化');
    } catch (e) {
      AppLog.e('app', 'mpv 音频内核初始化失败', detail: e.toString());
    }

    // 全屏铺满（本轮整改）：内容延伸到状态栏/导航栏之下、系统栏透明。
    // 避免非沉浸页在状态栏区域出现黑色底条（尤其深色系统主题下）。
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
    ));

    // 基础设施装配：应用支持目录下的设置文件与日志文件。
    // 失败不阻塞启动（App 仍可用，只是设置不持久化/日志仅内存）。
    try {
      final supportDir = await getApplicationSupportDirectory();
      // 窗口标题/ProductName 从 local_music_player 改成 AriCove 后，应用支持目录
      // 也从 ...\local_music_player 变成了 ...\AriCove，老用户的设置与曲库缓存
      // 会看起来"凭空消失"。这里做一次性迁移：新目录还没有 settings.json、
      // 而同级的老目录里有，就把设置与曲库缓存拷过来。
      if (!Platform.isAndroid && !Platform.isIOS) {
        try {
          final legacyDir =
              Directory('${supportDir.parent.path}${Platform.pathSeparator}local_music_player');
          final newSettings = File('${supportDir.path}/settings.json');
          if (legacyDir.existsSync() && !newSettings.existsSync()) {
            await Directory(supportDir.path).create(recursive: true);
            for (final name in const ['settings.json', 'library_cache.json']) {
              final srcFile = File('${legacyDir.path}/$name');
              if (await srcFile.exists()) {
                await srcFile.copy('${supportDir.path}/$name');
              }
            }
          }
        } catch (_) {
          // 迁移失败不阻塞启动：按默认设置重新开始。
        }
      }
      SettingsStore.instance.attach('${supportDir.path}/settings.json');
  // v1.0.5：网络存储密码保险箱的兜底目录（桌面端用；Android 走系统 Keystore）。
  SecretVault.instance.attachDir(supportDir.path);
      // 曲库缓存（冷启动恢复曲库与上次播放会话的数据源）。
      LibraryCacheStore.instance.attach(
          '${supportDir.path}/library_cache.json');
      await LogFileSink.instance.init(supportDir);
      // 卷积混响内置 IR 的解包目录（应用支持目录下 ir/）。
      MpvFxEngine.irCacheDir = '${supportDir.path}/ir';
      // 上次运行日志若超限，启动时轮转一次。
      unawaited(LogFileSink.instance.rotateIfNeeded());
      AppLog.i('app', '启动完成',
          detail: 'AriCove ${AppVersionInfo.display} · 目录 ${supportDir.path}');
    } catch (e) {
      AppLog.e('app', '基础设施初始化失败', detail: e.toString());
    }

    // 后台保活 / 锁屏与状态栏控件（v0.16.7）。
    //
    // 不再使用 audio_service：它的通知渠道被硬编码成 IMPORTANCE_LOW，
    // 且与 mpv 内核的会话存在竞争，多轮修复仍无法稳定出现锁屏控件。
    // 现在改由原生 NativePlaybackService 持有 MediaSession + MediaStyle 通知，
    // 这里只注册回调通道（通知按钮 → Dart 的四模式切歌逻辑）。
    try {
      NativeMediaSession.registerCallbacks();
      AppLog.i('media', '原生媒体通知通道已注册（锁屏/状态栏控件就绪）');
    } catch (e) {
      AppLog.w('media', '原生媒体通知通道注册失败', detail: '$e');
    }

    // 取证钩子（v0.18.12）：只有构建时显式传 --dart-define=ARICOVE_SELFTEST
    // 才走下面这条分支；正式包里这个常量是空串，整段被编译器消掉，
    // 启动路径与原来完全一致。
    const selftest = String.fromEnvironment('ARICOVE_SELFTEST');
    if (selftest.isEmpty) {
      runApp(const ProviderScope(child: MusicAppRoot()));
    } else {
      final container = ProviderContainer();
      runApp(UncontrolledProviderScope(
        container: container,
        child: const MusicAppRoot(),
      ));
      unawaited(_runSelfTest(container, selftest));
    }

    // 首帧后预热播放内核（v0.17.0+50）：把 libmpv 加载与音频管线初始化
    // 挪到用户还停在首页的这段时间，避免首次点播放再等好几秒。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(AudioEngine.instance.warmUp());
    });
  }, (error, stack) {
    // 兜底：zone 内未捕获的异步错误 → 本地日志（不吞，交给默认处理链）。
    AppLog.e('main', error.toString(), detail: stack.toString());
  });
}

/// 自检/取证专用：把「定时关闭」页拉起来，可选自动开始倒计时。
/// 只被 --dart-define=ARICOVE_SELFTEST 触发，正式构建里不会编译进有效分支。
Future<void> _runSelfTest(ProviderContainer c, String mode) async {
  AppLog.i('selftest', '取证启动', detail: 'mode=$mode');
  await Future<void>.delayed(const Duration(seconds: 2));
  appRouter.push('${RoutePaths.immersiveLyrics}?mode=sleep');
  AppLog.i('selftest', '已进入定时关闭页（未开始状态）');
  if (mode == 'sleep_start') {
    await Future<void>.delayed(const Duration(seconds: 2));
    c.read(sleepTimerProvider.notifier).start();
    AppLog.i('selftest', '已开始倒计时（运行中状态）');
  }
}
