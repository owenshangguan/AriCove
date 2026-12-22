// 功能模块：设置页（独立上层，点击直达，不可滑动到达）。
//
// 对照 页面与导航规划 第六节，五分组：
//   6.1 外观 / 6.2 播放 / 6.3 音源与联网 / 6.4 功能默认参数 / 6.5 本机与关于。
//   v0.18.6：分组归属微调——「其他音频打断时」从 6.3 挪到 6.2（播放与音效），
//   因为它是播放行为，不依赖联网；键名与取值不变、旧配置照旧生效。
// 视觉：与首页同一套卡片、圆角、图标令牌；不采用草稿图配色。
//
// 分层纪律：页面只读状态层、只发动作；开关先持久化（经状态层/存储）再刷页面。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/设计令牌.dart';
import '../../共用组件/桌面适配.dart';
import '../../核心层/常量/应用常量.dart';
import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/主题/明暗模式.dart';
import '../../数据层/取数仓库/系统权限.dart';
import '../../状态层/设置状态/设置状态.dart';
import '歌词资源库页.dart';
import '下载设置页.dart';
import '私有存储页.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 设置页（SettingsPageShell）。
///
/// 两种挂载方式（返工指令整改6）：
///   · 独立路由 /settings：返回键 context.pop()（深链/外部入口）；
///   · 主页横向栈左二屏内嵌：传 [embeddedBack]，返回 = 滑回首页屏。
class SettingsPageShell extends ConsumerStatefulWidget {
  const SettingsPageShell({super.key, this.embeddedBack});

  /// 内嵌模式下的返回动作（null = 独立路由模式，走 context.pop）。
  final VoidCallback? embeddedBack;

  @override
  ConsumerState<SettingsPageShell> createState() => _SettingsPageShellState();
}

class _SettingsPageShellState extends ConsumerState<SettingsPageShell> {
  /// 补充开关（在线歌词补全 / 崩溃上报），本地持久化；默认均关闭。
  bool _onlineLyrics = false;
  bool _crashReport = false;

  /// v0.16.7：其他音频抢焦点时的处理策略（pause / duck）。
  String _focusPolicy = 'pause';

  @override
  void initState() {
    super.initState();
    _loadToggles();
  }

  Future<void> _loadToggles() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      final raw = await store.readJson(SettingsKeys.lyricsEnhance);
      final raw2 = await store.readJson(t('补充开关'));
      final raw3 = await store.readJson(SettingsKeys.audioFocusPolicy);
      if (!mounted) return;
      setState(() {
        _onlineLyrics = raw is Map && raw['onlineEnabled'] == true;
        _crashReport = raw2 is Map && raw2['crashReport'] == true;
        _focusPolicy = raw3 is Map && raw3['policy'] == 'duck' ? 'duck' : 'pause';
      });
    } catch (_) {}
  }

  Future<void> _saveToggle(String key, String field, bool value) async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    final existing = await store.readJson(key);
    final map = <String, Object?>{
      if (existing is Map) ...existing.cast<String, Object?>(),
      field: value,
    };
    await store.writeJson(key, map);
  }

  /// v0.17.0+50：音频焦点策略选择（弹窗跟随主题、当前项带选中态）。
  Future<void> _pickFocusPolicy(BuildContext context) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final picked = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: isDark ? 0.62 : 0.30),
      builder: (_) => _FocusPolicyDialog(current: _focusPolicy),
    );
    if (picked == null || !mounted) return;
    setState(() => _focusPolicy = picked);
    final store = SettingsStore.instance;
    if (store.isAttached) {
      await store.writeJson(SettingsKeys.audioFocusPolicy, {'policy': picked});
    }
    if (!mounted) return;
    // 交互反馈：关掉弹窗后立刻回显“现在生效的是哪一种”。
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(picked == 'duck'
            ? t('压低音量继续播放；来电会暂停，挂断后恢复')
            : t('暂停播放；来电挂断后自动恢复')),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final brightnessMode = ref.watch(brightnessModeProvider);
    final settings = ref.watch(settingsProvider);
    final burnIn = settings.burnInGuard;
    // 桌面：设置项限宽约 880 居中（宽屏下"整行横跨"很难读）。
    final double settingsSide = AppLayout.isDesktopPlatform
        ? ((MediaQuery.sizeOf(context).width - 880) / 2).clamp(18.0, 3000.0)
        : AppSpacing.page;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(AppIcons.back, size: 20),
          onPressed: widget.embeddedBack ?? () => context.pop(),
          tooltip: t('返回'),
        ),
        // 品牌标识：图案 + 中文名（品牌名是专有名词，不随语言翻译）。
        titleSpacing: 0,
        centerTitle: false,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset('assets/branding/logo_mark.png',
                height: 22, filterQuality: FilterQuality.high),
            const SizedBox(width: 8),
            Text(t('阿瑞湾音乐'),
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(settingsSide, 4, settingsSide, 28),
        children: [
          // ── 外观与字体 ──
          _GroupTitle(t('外观与字体')),
          SoftCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _NavTile(
                  icon: AppIcons.appearance,
                  title: t('外观自定义'),
                  subtitle: t('质感皮肤 / 色轮选色 / 动态取色'),
                  onTap: () => context.push(
                      '${RoutePaths.settings}/${RoutePaths.appearanceSub}'),
                ),
                _NavTile(
                  icon: Icons.palette_outlined,
                  title: t('配色方案'),
                  subtitle: t('命名保存，上限 10 套，长按删除'),
                  onTap: () => context.push(
                      '${RoutePaths.settings}/${RoutePaths.appearanceSub}/${RoutePaths.skinPresetsSub}'),
                ),
                _NavTile(
                  icon: Icons.wallpaper_rounded,
                  title: t('背景图'),
                  subtitle: t('最多 8 张，可轮换（仅本机）'),
                  onTap: () => context.push(
                      '${RoutePaths.settings}/${RoutePaths.appearanceSub}/${RoutePaths.backgroundImagesSub}'),
                ),
                _NavTile(
                  icon: AppIcons.motion,
                  title: t('动效与视效'),
                  subtitle: t('动效总开关 / 进度条形态 / 转场反馈'),
                  onTap: () => context
                      .push('${RoutePaths.settings}/${RoutePaths.motionSub}'),
                ),
                _NavTile(
                  icon: Icons.shield_outlined,
                  title: t('防烧屏'),
                  subtitle: burnIn.enabled
                      ? t('已开启 · 静置 {0}后微漂 + 反色轮换').replaceAll('{0}', '${_idleText(burnIn.idleTriggerSeconds)}')
                      : t('已关闭（长时间静态画面可能留残影）'),
                  onTap: () => context
                      .push('${RoutePaths.settings}/${RoutePaths.burnInGuardSub}'),
                ),
                // v0.14.0（第十四批）：个性化页已有字体设置，这里的"字体管理"
                // 按用户要求换成"多语言管理"（9 门语言 + 跟随系统）。
                _NavTile(
                  icon: Icons.translate_rounded,
                  title: t('多语言'),
                  // 多语言说明：用英/俄/日/韩四种最常用的非中文写法标注"这是语言选择"，
                  // 用户即使看不懂当前界面语言，也能认出这里是切换语言的地方。
                  subtitle: 'Language · Язык · 言語 · 언어',
                  onTap: () => context
                      .push('${RoutePaths.settings}/${RoutePaths.languageSub}'),
                ),
                // 明暗模式：三选一分段
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
                  child: Row(
                    children: [
                      const Icon(Icons.brightness_6_outlined,
                          size: 18, color: null),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(t('明暗模式'),
                            style: TextStyle(fontSize: 13.5)),
                      ),
                      _BrightnessSegmented(
                        mode: brightnessMode,
                        onChanged: (m) => ref
                            .read(settingsProvider.notifier)
                            .changeBrightnessMode(m),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // ── 播放与音效 ──
          _GroupTitle(t('播放与音效')),
          SoftCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _NavTile(
                  icon: AppIcons.equalizer,
                  title: t('音效设置（12 段 EQ）'),
                  subtitle: t('31Hz–16kHz · ±15dB · 预设与节点链'),
                  onTap: () => context
                      .push('${RoutePaths.settings}/${RoutePaths.equalizerSub}'),
                ),
                _NavTile(
                  icon: AppIcons.speed,
                  title: t('播放与曲库'),
                  subtitle: t('播放模式 / 倍速 / 无缝与交叉淡变 / 队列恢复'),
                  onTap: () => context
                      .push('${RoutePaths.settings}/${RoutePaths.playDailySub}'),
                ),
                _NavTile(
                  icon: Icons.picture_in_picture_alt_outlined,
                  title: t('悬浮歌词'),
                  subtitle: t('安卓桌面悬浮窗，其余平台应用内浮层'),
                  onTap: () => context.push(
                      '${RoutePaths.settings}/${RoutePaths.floatingLyricsSub}'),
                ),
                _NavTile(
                  icon: AppIcons.lyrics,
                  title: t('沉浸式界面'),
                  subtitle: t('歌词 / 番茄钟 / 定时关闭 / 录音 / 闹钟 统一全屏界面'),
                  onTap: () => context.push(RoutePaths.immersiveLyrics),
                ),

                // v0.18.6（20261215 用户要求）：其他音频打断策略属于"播放行为"，
                // 从「音源与联网」挪到「播放与音效」；键名/开关行为/弹窗都没改。
                // v0.16.7：其他音频抢焦点时的处理（来电一律暂停，结束后恢复）。
                // v0.17.0+50：弹窗改用应用主题色 + 当前项选中态
                //（旧 SimpleDialog 吃 Material 默认底，深色下是一整块黑，选项也没有选中提示）。
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.hearing_rounded, size: 18),
                  title: Text(t('其他音频打断时'),
                      style: const TextStyle(fontSize: 13.5)),
                  subtitle: Text(
                    _focusPolicy == 'duck'
                        ? t('压低音量继续播放；来电会暂停，挂断后恢复')
                        : t('暂停播放；来电挂断后自动恢复'),
                    style: const TextStyle(fontSize: 10.5),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                  onTap: () => _pickFocusPolicy(context),
                ),
              ],
            ),
          ),

          // ── 音源与联网（含下载：下载本来就依赖在线音源） ──
          _GroupTitle(t('音源与联网')),
          SoftCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _NavTile(
                  icon: AppIcons.source,
                  title: t('音源管理'),
                  subtitle: CopyrightNotices.sourceManage,
                  onTap: () => context
                      .push('${RoutePaths.settings}/${RoutePaths.sourceManageSub}'),
                ),
                _NavTile(
                  icon: AppIcons.download,
                  title: t('下载设置'),
                  subtitle: t('码率 / 保存目录 / 仅 Wi-Fi / 同时下载数 / 命名'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const DownloadSettingsPage(),
                    ),
                  ),
                ),
                SwitchListTile(
                  secondary: const Icon(AppIcons.lyrics, size: 18),
                  title: Text(t('在线歌词补全'),
                      style: TextStyle(fontSize: 13.5)),
                  subtitle: Text(
                    _onlineLyrics
                        ? t('已开启：仅从开放歌词库拉取纯文本，存本地')
                        : t('默认关闭：本地无歌词时，可主动从开放歌词库拉取纯文本'),
                    style: const TextStyle(fontSize: 10.5),
                  ),
                  value: _onlineLyrics,
                  onChanged: (v) async {
                    setState(() => _onlineLyrics = v);
                    await _saveToggle(
                        SettingsKeys.lyricsEnhance, 'onlineEnabled', v);
                  },
                ),
                // v0.16.5：歌词资源库导入（内置 LRCLIB，其余用户自建并通过检测）。
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.public_rounded, size: 18),
                  title: Text(t('歌词资源库'), style: const TextStyle(fontSize: 13.5)),
                  subtitle: Text(
                    t('内置 LRCLIB；可导入自建歌词库，优先使用并自动超时换库'),
                    style: const TextStyle(fontSize: 10.5),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const LyricsSourcePage(),
                    ),
                  ),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.code_rounded, size: 18),
                  title: Text(t('JS 音源（运行你导入的 .js 脚本）'),
                      style: TextStyle(fontSize: 13.5)),
                  subtitle: Text(
                    !settings.jsSandboxEnabled
                        ? t('沙箱已关闭：即使打开这个开关，脚本也跑不起来')
                        : settings.jsSourceAuthorized
                            ? t('已开启：导入的 .js 音源可以搜索与播放')
                            : t('默认关闭：要用脚本音源请手动打开（会先提示一次风险）'),
                    style: const TextStyle(fontSize: 10.5),
                  ),
                  value: settings.jsSourceAuthorized,
                  onChanged: (enable) async {
                    final notifier = ref.read(settingsProvider.notifier);
                    if (!enable) {
                      await notifier.setJsSourceAuthorized(false);
                      return;
                    }
                    if (!settings.jsSandboxEnabled) {
                      final go = await showDialog<bool>(
                        context: context,
                        builder: (dialogContext) => AlertDialog(
                          title: Text(t('JS 沙箱当前是关闭的')),
                          content: Text(
                            t('JS 源要靠沙箱执行脚本。现在沙箱被关掉了，打开 JS 源也不会有任何效果。\n\n要先去打开「JS 沙箱」吗？'),
                            style: TextStyle(height: 1.55, fontSize: 13),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(false),
                              child: Text(t('先算了')),
                            ),
                            FilledButton(
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(true),
                              child: Text(t('去打开沙箱')),
                            ),
                          ],
                        ),
                      );
                      if (go != true || !context.mounted) return;
                      await notifier.setJsSandboxEnabled(true);
                    }
                    if (!context.mounted) return;
                    final ok = await _confirmEnableJsSource(context);
                    if (!ok) return;
                    await notifier.setJsSourceAuthorized(true);
                  },
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.security_rounded, size: 18),
                  title: Text(t('JS 沙箱（脚本运行环境）'),
                      style: TextStyle(fontSize: 13.5)),
                  subtitle: Text(
                    settings.jsSandboxEnabled
                        ? t('已开启（默认）：独立 WebView，禁文件访问、只允许 http/https、30 秒超时')
                        : t('已关闭：没有任何脚本能运行；导入的 .js 源全部不可用'),
                    style: const TextStyle(fontSize: 10.5),
                  ),
                  value: settings.jsSandboxEnabled,
                  onChanged: (enable) async {
                    final notifier = ref.read(settingsProvider.notifier);
                    if (enable) {
                      await notifier.setJsSandboxEnabled(true);
                      return;
                    }
                    // 用户明确要求：关闭沙箱要三次确认。
                    final ok = await _confirmDisableJsSource(context);
                    if (!ok) return;
                    await notifier.setJsSandboxEnabled(false);
                  },
                ),
                _NavTile(
                  icon: Icons.dns_outlined,
                  title: t('私有存储连接'),
                  subtitle: t('WebDAV 可填写并测试连接（SMB / NAS 待接入）'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const PrivateStoragePage(),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // ── 时间与辅助（闹钟/番茄钟/定时/录音/问候） ──
          _GroupTitle(t('时间与辅助')),
          SoftCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _NavTile(
                  icon: AppIcons.alarm,
                  title: t('音乐闹钟'),
                  subtitle: t('重复规则 / 贪睡 2 次 / 独立音量 / 渐入'),
                  onTap: () =>
                      context.push('${RoutePaths.settings}/${RoutePaths.alarmSub}'),
                ),
                _NavTile(
                  icon: AppIcons.pomodoro,
                  title: t('番茄钟'),
                  subtitle: t('25 分钟起、最长 300 / 长休息 / 提示三选一'),
                  onTap: () => context.push(
                      '${RoutePaths.settings}/${RoutePaths.pomodoroSub}'),
                ),
                _NavTile(
                  icon: AppIcons.sleep,
                  title: t('定时停止'),
                  subtitle: t('进入沉浸界面：60 分钟圆盘选时间，到点自动停'),
                  onTap: () => context
                      .push('${RoutePaths.immersiveLyrics}?mode=sleep'),
                ),
                _NavTile(
                  icon: AppIcons.recorder,
                  title: t('录音机'),
                  subtitle: t('进入沉浸界面：大麦克风，开始/结束/取消'),
                  onTap: () => context
                      .push('${RoutePaths.immersiveLyrics}?mode=recorder'),
                ),
                _NavTile(
                  icon: Icons.wb_cloudy_outlined,
                  title: t('天气与问候'),
                  subtitle: t('按时段问候；天气点击才询问'),
                  onTap: () => context
                      .push('${RoutePaths.settings}/${RoutePaths.greetingSub}'),
                ),
              ],
            ),
          ),

          // ── 本机与关于 ──
          _GroupTitle(t('本机与关于')),
          SoftCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _NavTile(
                  icon: AppIcons.format,
                  title: t('本机支持格式'),
                  subtitle: t('启动时自动实测这台设备能解哪些格式'),
                  onTap: () => context.push(
                      '${RoutePaths.settings}/${RoutePaths.formatSupportSub}'),
                ),
                _NavTile(
                  icon: AppIcons.backup,
                  title: t('备份 / 导出'),
                  subtitle: t('歌单与设置本地导出、导入（不上传）'),
                  onTap: () => _showBackupDialog(context),
                ),
                _NavTile(
                  icon: AppIcons.log,
                  title: t('运行日志'),
                  subtitle: t('查看 / 复制 / 清空（反馈问题时把日志发我）'),
                  onTap: () =>
                      context.push('${RoutePaths.settings}/${RoutePaths.logsSub}'),
                ),
                // 后台保活指引（整改3b）：部分定制系统会杀后台进程。
                _NavTile(
                  icon: AppIcons.play,
                  title: t('后台播放与省电'),
                  subtitle: t('退桌面音乐停了？按指引把本应用加入电池优化白名单'),
                  onTap: () => _showBatteryGuideDialog(context),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.bug_report_outlined, size: 18),
                  title: Text(t('错误上报'), style: TextStyle(fontSize: 13.5)),
                  subtitle: Text(t('默认关闭；开启前会说明上报内容（本版仅本地）'),
                      style: TextStyle(fontSize: 10.5)),
                  value: _crashReport,
                  onChanged: (v) async {
                    if (v) {
                      await showDialog<void>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: Text(t('错误上报'),
                              style: TextStyle(fontSize: 16)),
                          content: Text(
                            t('本版本仅把崩溃信息写入本地日志，不联网、不上传。反馈问题时请在"运行日志"页复制日志发送给开发者。'),
                            style: TextStyle(fontSize: 13, height: 1.6),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: Text(t('知道了')),
                            ),
                          ],
                        ),
                      );
                    }
                    setState(() => _crashReport = v);
                    await _saveToggle(t('补充开关'), 'crashReport', v);
                  },
                ),
                _NavTile(
                  icon: AppIcons.refresh,
                  title: t('检查更新'),
                  subtitle: t('当前版本暂不支持在线更新'),
                  onTap: () => _showUpdateDialog(context),
                ),
                _NavTile(
                  icon: AppIcons.info,
                  title: t('关于 AriCove'),
                  subtitle: t('版本 {0}').replaceAll('{0}', '${AppVersionInfo.display}'),
                  onTap: () => _showAboutDialog(context),
                ),
                _NavTile(
                  icon: Icons.article_outlined,
                  title: t('开源许可'),
                  subtitle: t('libmpv / FFmpeg（LGPL-3.0+）与全部第三方依赖的许可全文'),
                  onTap: () => _showOpenSourceLicenses(context),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),
          Text(
            CopyrightNotices.firstLaunch,
            style: TextStyle(
              fontSize: 10.5,
              height: 1.6,
              color: scheme.onSurface.withValues(alpha: 0.4),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            NetworkBoundaryNotices.summary,
            style: TextStyle(
              fontSize: 10.5,
              height: 1.6,
              color: scheme.onSurface.withValues(alpha: 0.4),
            ),
          ),
        ],
      ),
    );
  }

  String _idleText(int seconds) =>
      seconds % 60 == 0 ? t('{0} 分钟').replaceAll('{0}', '${seconds ~/ 60}') : t('{0} 秒').replaceAll('{0}', '${seconds}');

  /// 后台播放指引：各厂商系统电池策略不同，给出通用放行路径。
  void _showBatteryGuideDialog(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('后台播放与省电'), style: TextStyle(fontSize: 16)),
        content: Text(
          t('如果退到桌面/锁屏后音乐停止：\n\n1. 系统设置 → 应用 → AriCove → 电池 → 选"不受限制"；\n2. 允许"后台运行 / 自启动"（部分国产系统在权限管理里）；\n3. 通知权限请保持允许（播放中通知栏常驻是前台服务的标志）；\n4. 不要用最近任务里"上滑清理"关闭应用——那会直接杀进程。\n\n已按规范启用媒体前台服务与音频焦点，正常系统无需以上设置。'),
          style: TextStyle(
            fontSize: 12.5,
            height: 1.6,
            color: scheme.onSurface.withValues(alpha: 0.75),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(t('知道了')),
          ),
          // v0.16.0 保活加固：一键弹出系统"忽略电池优化？"确认框。
          FilledButton(
            onPressed: () async {
              final ok =
                  await SystemCapability.requestIgnoreBatteryOptimizations();
              if (!context.mounted) return;
              final whitelist =
                  await SystemCapability.isIgnoringBatteryOptimizations();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context)
                ..clearSnackBars()
                ..showSnackBar(SnackBar(
                  content: Text(t(whitelist
                      ? '已在电池优化白名单，后台播放更稳了'
                      : ok
                          ? '已弹出系统确认框，请选择"允许"'
                          : '弹窗通道不可用：请手动到 应用 → AriCove → 电池 → 不受限制')),
                ));
            },
            child: Text(t('一键申请电池优化白名单')),
          ),
          TextButton(
            onPressed: () async {
              Navigator.of(dialogContext).pop();
              final ok = await SystemCapability.openBatterySettings();
              if (!context.mounted) return;
              if (!ok) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(t('没打开系统设置：请手动到 应用 → AriCove → 电池 → 不受限制')),
                  ),
                );
              }
            },
            child: Text(t('去设置不受限制')),
          ),
        ],
      ),
    );
  }

  void _showBackupDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('备份 / 导出'), style: TextStyle(fontSize: 16)),
        // 用户反馈：这段说明字挤在一起看不清。改为分段 + 更大行高 + 段间留白，
        // 每段只讲一件事，扫一眼就能看懂。
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _DialogParagraph(
              title: t('导出什么'),
              body: t('歌单、收藏与喜欢、播放记录、各项设置。\n全部写成本机文件，不上传任何服务器。'),
            ),
            SizedBox(height: 14),
            _DialogParagraph(
              title: t('怎么导入'),
              body: t('选择备份文件 → 先预览会覆盖哪些内容 → 确认后才写入。'),
            ),
            SizedBox(height: 14),
            _DialogParagraph(
              title: t('现在能做什么'),
              body: t('歌单与设置已支持本地备份，可随时导出为 JSON 文件；入口在「播放与曲库 → 导出备份」。'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('知道了')),
          ),
        ],
      ),
    );
  }

  void _showUpdateDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('检查更新'), style: TextStyle(fontSize: 16)),
        content: Text(
          t('当前版本暂不支持在线更新。\n有新版本时请通过发布渠道获取安装包。'),
          style: TextStyle(fontSize: 13, height: 1.7),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('知道了')),
          ),
        ],
      ),
    );
  }

  /// 开源许可（v0.16.9+32 许可合规版）：libmpv / FFmpeg 的 LGPL 全文与全部 pub 依赖许可。
  /// 许可证全文来自 LicenseRegistry（Flutter 自动汇总 pub 依赖 + 第三方许可登记.dart 注册的 libmpv/FFmpeg），
  /// 随包文本见 06_许可与第三方声明/。
  void _showOpenSourceLicenses(BuildContext context) {
    showLicensePage(
      context: context,
      applicationName: 'AriCove',
      applicationVersion: AppVersionInfo.display,
      applicationLegalese: '© 2026 AriCove · 本地音乐播放器\n'
          '音频内核使用 libmpv 与 FFmpeg（LGPL-3.0-or-later，动态链接，未修改源码）。\n'
          '许可全文与源码获取地址见随包 06_许可与第三方声明/。',
    );
  }

  void _showAboutDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('关于 AriCove'), style: TextStyle(fontSize: 16)),
        content: Text(
          t('AriCove · 本地音乐播放器\n版本 {0}\n\n本地功能优先，在线音源仅限您自行导入并已获授权的配置；不内置、不分发任何曲库与音源。').replaceAll('{0}', '${AppVersionInfo.display}'),
          style: TextStyle(fontSize: 13, height: 1.7),
        ),
        actions: [
          TextButton(
            onPressed: () => _showOpenSourceLicenses(context),
            child: Text(t('开源许可')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('好的')),
          ),
        ],
      ),
    );
  }
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 20, 6, 8),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 11.5,
          letterSpacing: 1.1,
          fontWeight: FontWeight.w700,
          color: scheme.onSurface.withValues(alpha: 0.38),
        ),
      ),
    );
  }
}

class _NavTile extends StatelessWidget {
  const _NavTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = scheme.onSurface;
    // 成熟桌面项目的设置行：左侧一个浅底圆角图标块 + 主标题/说明两行，
    // 右侧淡箭头；行高统一 58，点/悬停反馈由 ListTile 提供。
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      minVerticalPadding: 9,
      horizontalTitleGap: 12,
      leading: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: scheme.onSurface.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Icon(icon, size: 17, color: color.withValues(alpha: 0.75)),
      ),
      title: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: color,
        ),
      ),
      subtitle: Text(
        subtitle,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 10.5,
          height: 1.45,
          color: scheme.onSurface.withValues(alpha: 0.42),
        ),
      ),
      trailing: Icon(AppIcons.chevronRight,
          size: 16, color: scheme.onSurface.withValues(alpha: 0.26)),
      onTap: onTap,
    );
  }
}

class _BrightnessSegmented extends StatelessWidget {
  const _BrightnessSegmented({required this.mode, required this.onChanged});

  final BrightnessMode mode;
  final ValueChanged<BrightnessMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = [
      (BrightnessMode.light, t('浅')),
      (BrightnessMode.dark, t('深')),
      (BrightnessMode.followSystem, t('系统')),
    ];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final item in items)
            GestureDetector(
              onTap: () => onChanged(item.$1),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: mode == item.$1
                      ? scheme.primary.withValues(alpha: 0.16)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  item.$2,
                  style: TextStyle(
                    fontSize: 11,
                    color: mode == item.$1
                        ? scheme.primary
                        : scheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}


/// 对话框里的说明段落（小标题 + 正文，行高放宽，段间留白）。
class _DialogParagraph extends StatelessWidget {
  const _DialogParagraph({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: scheme.onSurface.withValues(alpha: 0.85),
          ),
        ),
        const SizedBox(height: 5),
        Text(
          body,
          style: TextStyle(
            fontSize: 12.5,
            height: 1.85,
            color: scheme.onSurface.withValues(alpha: 0.62),
          ),
        ),
      ],
    );
  }
}


/// 关闭 JS 沙箱的三次确认。
///
/// 用户要求："如果用户要关闭的话，就建议他不要关闭；如果他一定要关闭，
/// 需要三次确认才能关闭。" 三次都用同一个文案不足以让人真的读到，
/// 所以每步提示的信息不同（影响 → 后果 → 最后确认）。
Future<bool> _confirmDisableJsSource(BuildContext context) async {
  final steps = <(String, String, String)>[
    (
      t('不建议关闭 JS 沙箱'),
      t('JS 沙箱只做两件事：执行你导入的脚本、按脚本要求发网络请求。它碰不到你的文件、相册、通讯录，也不会后台上传任何东西。\n\n关掉之后，你导入的所有 JS 音源都会立刻停止工作。'),
      t('我知道了，继续'),
    ),
    (
      t('关闭后的实际影响'),
      t('· 所有 .js 音源无法搜索、无法播放\n· 已经导入的脚本不会被删除，重新打开开关即可恢复\n· JSON / YAML / TOML 静态配置源不受影响\n\n如果你的音源是 .js 脚本，关掉后就等于没有在线音源了。'),
      t('仍然要关闭'),
    ),
    (
      t('最后确认'),
      t('确定关闭 JS 音源沙箱吗？\n\n这个开关默认是打开的，就是为了避免"导入了却搜不到歌"的情况。'),
      t('确认关闭'),
    ),
  ];

  for (var i = 0; i < steps.length; i++) {
    final (title, body, action) = steps[i];
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('${i + 1}/3 · $title'),
        content: Text(body, style: const TextStyle(height: 1.55, fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(t('保持开启')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(action),
          ),
        ],
      ),
    );
    if (result != true) return false;
    if (!context.mounted) return false;
  }
  return true;
}

/// 打开 JS 源时的一次风险确认（不是三次——用户要求三次的是"关闭沙箱"）。
Future<bool> _confirmEnableJsSource(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(t('打开 JS 音源？')),
      content: Text(
        t('打开后，你导入的 .js 脚本会在独立沙箱里执行，并按脚本要求替你发网络请求。沙箱碰不到你的文件与相册，也不会后台上传数据。\n\n只导入你信任来源的脚本。'),
        style: TextStyle(height: 1.55, fontSize: 13),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(t('先不开')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(t('我了解，打开')),
        ),
      ],
    ),
  );
  return result == true;
}


/// 音频焦点打断策略选择弹窗（v0.17.0+50）。
///
/// 旧实现用 SimpleDialog：底色走 Material 默认值，跟本应用的卡片底色/圆角对不上
///（深色模式下看起来就是一整块黑）；而且选项没有选中态，
///点完就关掉，看不出当前选的是哪一个。
/// 这里底色/描边/文字色全部取自当前 Theme，当前生效项带勾选标记与强调底。
class _FocusPolicyDialog extends StatelessWidget {
  const _FocusPolicyDialog({required this.current});

  /// 当前生效策略（'pause' / 'duck'）。
  final String current;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final cardColor = isDark ? AppColors.darkSurface : AppColors.lightSurface;
    final textColor = scheme.onSurface;
    return Dialog(
      backgroundColor: cardColor,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 26, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.sheet),
        side: BorderSide(color: textColor.withValues(alpha: 0.10)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.hearing_rounded,
                    size: 18, color: textColor.withValues(alpha: 0.85)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    t('其他音频打断时'),
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: textColor),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _FocusOptionTile(
              icon: Icons.pause_circle_outline_rounded,
              title: t('暂停播放（推荐）'),
              subtitle: t('暂停播放；来电挂断后自动恢复'),
              selected: current == 'pause',
              onTap: () => Navigator.of(context).pop('pause'),
            ),
            const SizedBox(height: 8),
            _FocusOptionTile(
              icon: Icons.volume_down_rounded,
              title: t('压低音量，继续播放'),
              subtitle: t('压低音量继续播放；来电会暂停，挂断后恢复'),
              selected: current == 'duck',
              onTap: () => Navigator.of(context).pop('duck'),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(t('取消')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 弹窗里的一行选项：选中时底色/描边/文字同步变为强调色并带实心勾。
class _FocusOptionTile extends StatelessWidget {
  const _FocusOptionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final onSurface = scheme.onSurface;
    final bg = selected
        ? scheme.primary.withValues(alpha: 0.14)
        : onSurface.withValues(alpha: 0.05);
    final border = selected
        ? scheme.primary.withValues(alpha: 0.55)
        : onSurface.withValues(alpha: 0.08);
    final radius = BorderRadius.circular(AppRadii.chip);
    return Material(
      color: bg,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: border),
          ),
          child: Row(
            children: [
              Icon(icon,
                  size: 20,
                  color: selected
                      ? scheme.primary
                      : onSurface.withValues(alpha: 0.7)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: selected ? scheme.primary : onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.4,
                        color: onSurface.withValues(alpha: 0.55),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 18,
                color: selected
                    ? scheme.primary
                    : onSurface.withValues(alpha: 0.3),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

