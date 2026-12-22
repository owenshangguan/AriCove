// 首页三个弹窗卡片（对照首页草图：搜索卡浮左、竖条菜单浮右上、扫描卡浮右）。
//
// 交互约定（规格）：
//   · 平时全部收起、不常驻、不遮挡；点控件弹出，点空白或返回收回；
//   · 同一时刻最多开一张（HomeOverlayCard）；
//   · 卡片位置贴近触发控件（草图的位置关系），不是居中对话框。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/歌曲快捷操作.dart';
import '../../共用组件/设计令牌.dart';
import '../../核心层/常量/应用常量.dart';
import '../../数据层/数据模型/播放日常模型.dart' show ScanSettings;
import '../../数据层/数据模型/歌曲模型.dart';
import '../../数据层/取数仓库/系统选择器.dart';
import '../../数据层/取数仓库/在线音源搜索.dart';
import '../../数据层/取数仓库/webdav仓库.dart';
import '../../数据层/数据模型/音源配置模型.dart';
import '../../状态层/设置状态/设置状态.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../状态层/歌曲列表状态/歌单状态.dart';
import '../../状态层/歌曲列表状态/歌曲列表状态.dart';
import '首页界面状态.dart';
import '../../共用组件/桌面适配.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 弹窗宿主（HomeOverlayHost）：遮罩 + 定位卡片。
class HomeOverlayHost extends ConsumerWidget {
  const HomeOverlayHost({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(homeUiProvider);
    final topInset = MediaQuery.of(context).padding.top;
    final size = MediaQuery.of(context).size;

    // 搜索卡是否在前台：收起时只隐藏、不销毁（见下方 Offstage）。
    final bool searchOpen = ui.overlay == HomeOverlayCard.search;

    // 菜单卡 / 扫描卡：按需构建（没有需要跨收起保留的状态）。
    Widget? card;
    if (ui.overlay == HomeOverlayCard.menu) {
      card = const _VerticalMenuCard();
    } else if (ui.overlay == HomeOverlayCard.scan) {
      card = const _ScanSettingsCard();
    }

    // 收起搜索卡时把输入焦点交还，避免键盘留在后台。
    ref.listen<HomeOverlayCard>(
      homeUiProvider.select((s) => s.overlay),
      (previous, next) {
        if (next != HomeOverlayCard.search) {
          FocusManager.instance.primaryFocus?.unfocus();
        }
      },
    );

    // 位置：搜索卡靠左上（顶栏下方），菜单卡右上窄条，扫描卡右侧中部。
    final double searchWidth = (size.width - 48).clamp(240.0, 340.0);
    // 桌面：搜索卡居中放大（像命令面板），不再挤在左上角 340 宽。
    final bool desktopSearch = AppLayout.isDesktopPlatform;
    final double otherWidth = ui.overlay == HomeOverlayCard.menu
        ? 60.0
        : (size.width - 72).clamp(250.0, 320.0);
    // 第十一批反馈"三个点菜单位置太高往下调"：再往下挪一档，
    // 落到搜索行/快捷方块之间的高度，单手够得着。
    final double otherTop =
        ui.overlay == HomeOverlayCard.menu ? topInset + 168 : topInset + 120;

    return Stack(
      children: [
        // 遮罩：点空白收回（半透明，不遮死内容）。
        if (ui.overlay != HomeOverlayCard.none)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => ref.read(homeUiProvider.notifier).closeOverlay(),
              child: ColoredBox(color: Colors.black.withValues(alpha: 0.16)),
            ),
          ),
        // 搜索卡：**常驻挂载**。收起时只用 Offstage 隐藏，绝不从树上摘掉：
        // 一旦摘掉，_SearchCardState 就会被 dispose，搜索词、音源结果与
        // 列表滚动位置全没了，点一首歌就得重搜一次（2026-12-15 用户反馈）。
        Positioned(
          top: desktopSearch ? 64 : topInset + 58,
          left: desktopSearch
              ? (size.width - (size.width - 180).clamp(420.0, 760.0)) / 2
              : 12,
          width: desktopSearch
              ? (size.width - 180).clamp(420.0, 760.0)
              : searchWidth,
          child: Offstage(
            offstage: !searchOpen,
            child: TickerMode(
              enabled: searchOpen,
              child: _OverlayCardShell(
                maxHeight: size.height * 0.62,
                keepDark: false,
                child: ExcludeFocus(
                  excluding: !searchOpen,
                  child: const _SearchCard(),
                ),
              ),
            ),
          ),
        ),
        // 菜单卡 / 扫描卡：按需出现（原有缩放动效不变）。
        if (card != null)
          Positioned(
            top: otherTop,
            right: 12,
            width: otherWidth,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.96, end: 1),
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOut,
              builder: (context, scale, child) => Transform.scale(
                  scale: scale,
                  alignment: Alignment.topCenter,
                  child: child),
              child: _OverlayCardShell(
                maxHeight: ui.overlay == HomeOverlayCard.menu
                    ? double.infinity
                    : size.height * 0.62,
                keepDark: ui.overlay == HomeOverlayCard.menu,
                child: card,
              ),
            ),
          ),
      ],
    );
  }
}

/// 弹窗卡外壳（材质 + 圆角 + 描边 + 最大高度）：三张卡共用。
class _OverlayCardShell extends StatelessWidget {
  const _OverlayCardShell({
    required this.maxHeight,
    required this.keepDark,
    required this.child,
  });

  final double maxHeight;
  final bool keepDark;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      // 第十一批反馈：三点菜单面板在浅色模式下也要保持深色
      //（用户明确要求"面板保持深色"）；其他弹窗卡跟随主题不变。
      color: keepDark
          ? AppColors.darkSurface
          : (Theme.of(context).brightness == Brightness.dark
              ? AppColors.darkSurface
              : AppColors.lightSurface),
      borderRadius: BorderRadius.circular(AppRadii.sheet),
      elevation: 0,
      child: Container(
        constraints: BoxConstraints(maxHeight: maxHeight),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadii.sheet),
          border: Border.all(
            color: Theme.of(context)
                .colorScheme
                .onSurface
                .withValues(alpha: 0.08),
          ),
        ),
        child: child,
      ),
    );
  }
}

// ───────────────────────────── 搜索弹窗卡 ─────────────────────────────

class _SearchCard extends ConsumerStatefulWidget {
  const _SearchCard();

  @override
  ConsumerState<_SearchCard> createState() => _SearchCardState();
}

class _SearchCardState extends ConsumerState<_SearchCard> {
  final TextEditingController _controller = TextEditingController();

  /// 结果列表的滚动控制器：搜索卡收起只是隐藏（不销毁），
  /// 显式持有控制器，保证回到这份搜索结果时滚动位置原样还在。
  final ScrollController _resultScroll = ScrollController();

  final FocusNode _searchFocus = FocusNode();
  /// 搜索范围（返工指令整改2：可多选同选，不再是单选）。
  /// 同选时结果分区展示：本地区在上、音源区在下，不混排、各带来源标记。
  bool _searchLocal = true;
  bool _searchSource = false;

  /// 在线搜索结果（sourceId → 结果；错误也存在这里，界面要如实显示）。
  final Map<String, OnlineSearchOutcome> _online = <String, OnlineSearchOutcome>{};
  bool _onlineSearching = false;
  Timer? _debounce;

  /// 上次真正发起搜索的关键词（防重复打网络）。
  String _lastOnlineKeyword = '';

  /// v0.16.3：WebDAV 搜索范围 + 递归拉取并缓存的服务器歌曲列表。
  /// 只有配置有效时才显示"搜 WebDAV"chip；结果打 WebDAV 来源标签。
  bool _searchWebdav = false;
  bool _webdavAvailable = false;
  bool _webdavLoading = false;
  List<Song> _webdavSongs = <Song>[];
  WebdavConfig? _webdavConfig;

  @override
  void initState() {
    super.initState();
    _loadWebdavAvailability();
  }

  /// 读取本机是否已配置 WebDAV（决定要不要显示"搜 WebDAV"范围）。
  Future<void> _loadWebdavAvailability() async {
    final config = await WebdavConfig.load();
    if (!mounted) return;
    setState(() {
      _webdavConfig = config.isConfigured ? config : null;
      _webdavAvailable = config.isConfigured;
    });
  }

  /// 递归拉取 WebDAV 全部歌曲并缓存（首次开启范围时触发一次，避免每敲字都打网络）。
  Future<void> _ensureWebdavLoaded() async {
    if (!_webdavAvailable || _webdavSongs.isNotEmpty || _webdavLoading) return;
    final config = _webdavConfig;
    if (config == null) return;
    setState(() => _webdavLoading = true);
    try {
      final songs = await WebdavClient(config).listAllSongs();
      if (!mounted) return;
      setState(() => _webdavSongs = songs);
    } catch (e) {
      // 拉取失败就当作没有可搜结果，不阻塞界面。
    } finally {
      if (mounted) setState(() => _webdavLoading = false);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _resultScroll.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// 输入停止 450ms 后再搜（避免每敲一个字都打一次网络）。
  void _scheduleOnlineSearch() {
    _debounce?.cancel();
    if (!_searchSource) return;
    ref.listen<HomeOverlayCard>(
      homeUiProvider.select((s) => s.overlay),
      (previous, next) {
        if (next == HomeOverlayCard.search) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _searchFocus.requestFocus();
          });
        } else {
          _searchFocus.unfocus();
        }
      },
    );
    final query = _controller.text.trim();
    if (query.isEmpty) {
      setState(() {
        _online.clear();
        _lastOnlineKeyword = '';
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 450), () {
      if (!mounted) return;
      _runOnlineSearch(query);
    });
  }

  Future<void> _runOnlineSearch(String keyword) async {
    if (keyword == _lastOnlineKeyword && _online.isNotEmpty) return;
    final settings = ref.read(settingsProvider);
    // v0.11.0：JS 源默认关闭，且还要沙箱开着才跑得起来——两条都满足才发请求。
    // 勾选“搜音源”后，只把启用过的源列出来；每个源都要给出一个结果，
    // 不能停在“等待搜索”（用户反馈：导入的源明明在列表里，却永远不搜）。
    final jsAllowed =
        settings.jsSourceAuthorized && settings.jsSandboxEnabled;
    final configs = settings.sourceConfigs
        .where((s) => s.status == SourceStatus.enabled)
        .toList();
    if (configs.isEmpty) return;
    _lastOnlineKeyword = keyword;
    setState(() => _onlineSearching = true);
    for (final config in configs) {
      if (config.kind == SourceKind.jsSandbox && !jsAllowed) {
        if (!mounted) return;
        setState(() => _online[config.sourceId] = OnlineSearchOutcome(
              songs: const [],
              sourceName: config.name,
              error: t('JS 音源开关或 JS 沙箱是关的，这个源跑不起来（设置 → 隐私与音源）'),
            ));
        continue;
      }
      if (!config.searchable) {
        if (!mounted) return;
        setState(() => _online[config.sourceId] = OnlineSearchOutcome(
              songs: const [],
              sourceName: config.name,
              error: t('这个源没保存脚本正文或接口配置，请重新导入'),
            ));
        continue;
      }
      // 洛雪（lx）自定义源只注册 inited/request，没有搜索事件；
      // 这类源直接说明它只能解播放地址，不要让它伪装成能搜的源。
      final body = config.scriptBody ?? '';
      final declaresSearch =
          body.contains('search') || body.contains('getMediaSource');
      if (config.kind == SourceKind.jsSandbox && !declaresSearch) {
        if (!mounted) return;
        setState(() => _online[config.sourceId] = OnlineSearchOutcome(
              songs: const [],
              sourceName: config.name,
              error: t('这个源只提供播放地址和歌词，不参与搜索'),
            ));
        continue;
      }
      final outcome = await OnlineSourceSearchService.search(config, keyword);
      if (!mounted) return;
      setState(() => _online[config.sourceId] = outcome);
    }
    if (mounted) setState(() => _onlineSearching = false);
  }

  /// 音源区：真实列出启用的源 + 搜索结果（不再写死"尚未导入"）。
  List<Widget> _buildOnlineSection(
    BuildContext context,
    WidgetRef ref,
    ColorScheme scheme,
    String query,
  ) {
    final settings = ref.watch(settingsProvider);
    final enabled = settings.sourceConfigs
        .where((s) => s.status == SourceStatus.enabled)
        .toList();
    if (enabled.isEmpty) {
      final anyImported = settings.sourceConfigs.isNotEmpty;
      return [
        EmptyHint(
          icon: AppIcons.source,
          message: anyImported
              ? t('已导入 {0} 个音源，但都还没启用\n去音源管理打开开关').replaceAll('{0}', '${settings.sourceConfigs.length}')
              : t('尚未导入在线音源\n音源需您自行导入已获授权的配置'),
          actionText: t('去音源管理'),
          compact: true,
          onAction: () {
            ref.read(homeUiProvider.notifier).closeOverlay();
            context.push('/settings/sources');
          },
        ),
      ];
    }

    final widgets = <Widget>[];
    // JS 源被关掉/沙箱被关掉时，明说"为什么没结果"，不要让人以为源坏了。
    final jsSources =
        enabled.where((s) => s.kind == SourceKind.jsSandbox).toList();
    if (jsSources.isNotEmpty &&
        (!settings.jsSourceAuthorized || !settings.jsSandboxEnabled)) {
      widgets.add(Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          !settings.jsSandboxEnabled
              ? t('有 {0} 个 JS 源，但「JS 沙箱」被关掉了，脚本跑不起来（设置 → 隐私与音源 里可打开）').replaceAll('{0}', '${jsSources.length}')
              : t('有 {0} 个 JS 源，但「JS 音源」开关是关闭的（默认关闭，需手动打开）').replaceAll('{0}', '${jsSources.length}'),
          style: const TextStyle(
            fontSize: 10.5,
            height: 1.5,
            color: Color(0xFFB26A00),
          ),
        ),
      ));
    }
    if (query.isEmpty) {
      widgets.add(Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(
          t('已启用 {0} 个源 · 输入关键词开始搜索').replaceAll('{0}', '${enabled.length}'),
          style: TextStyle(
            fontSize: 10.5,
            color: scheme.onSurface.withValues(alpha: 0.45),
          ),
        ),
      ));
      return widgets;
    }

    for (final config in enabled) {
      final outcome = _online[config.sourceId];
      widgets.add(Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 2),
        child: Row(
          children: [
            Icon(
              outcome == null
                  ? Icons.hourglass_empty_rounded
                  : (outcome.error == null
                      ? Icons.check_circle_outline_rounded
                      : Icons.error_outline_rounded),
              size: 12,
              color: outcome == null
                  ? scheme.onSurface.withValues(alpha: 0.4)
                  : (outcome.error == null
                      ? const Color(0xFF2E7D32)
                      : scheme.error),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                '${config.name}${config.kind == SourceKind.jsSandbox ? '（JS）' : ''}',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
            ),
            if (outcome != null && outcome.error == null)
              Text(t('{0} 条').replaceAll('{0}', '${outcome.songs.length}'),
                  style: TextStyle(
                      fontSize: 10,
                      color: scheme.onSurface.withValues(alpha: 0.4))),
          ],
        ),
      ));

      if (outcome == null) {
        widgets.add(Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            _onlineSearching ? t('搜索中…') : t('等待搜索'),
            style: TextStyle(
                fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.4)),
          ),
        ));
        continue;
      }

      if (outcome.error != null) {
        widgets.add(Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            outcome.error!,
            style: TextStyle(
                fontSize: 10.5, height: 1.45, color: scheme.error),
          ),
        ));
        continue;
      }

      if (outcome.songs.isEmpty) {
        widgets.add(Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(t('这个源里没有搜到（关键词或源本身没有这首）'),
              style: TextStyle(
                  fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.45))),
        ));
        continue;
      }

      for (var i = 0; i < outcome.songs.length; i++) {
        final song = outcome.songs[i];
        widgets.add(SongRow(
          song: song,
          dense: true,
          sourceBadge: outcome.sourceName,
          trailing: SongQuickActions(song: song),
          onTap: () async {
            // 播放但不收搜索卡：搜索词、结果列表与滚动位置都留在原处，
            // 返回后一步就能接着点下一首（2026-12-15 用户反馈）。
            await ref
                .read(playerStateProvider.notifier)
                .playQueue(outcome.songs, startIndex: i);
          },
        ));
      }
    }
    if (_onlineSearching) {
      widgets.add(Padding(
        padding: const EdgeInsets.only(top: 6),
        child: LinearProgressIndicator(
          minHeight: 2,
          backgroundColor: scheme.onSurface.withValues(alpha: 0.06),
        ),
      ));
    }
    return widgets;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final listState = ref.watch(songListProvider);
    ref.listen<HomeOverlayCard>(
      homeUiProvider.select((s) => s.overlay),
      (previous, next) {
        if (next == HomeOverlayCard.search) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _searchFocus.requestFocus();
          });
        } else {
          _searchFocus.unfocus();
        }
      },
    );
    final query = _controller.text.trim();
    final List<Song> results = query.isEmpty || !_searchLocal
        ? <Song>[]
        : ref.read(songListProvider.notifier).filter(query);
    // v0.16.3：WebDAV 结果（在已缓存的服务器曲库内按标题/歌手过滤）。
    final lowerQuery = query.toLowerCase();
    final List<Song> webdavResults = (query.isEmpty || !_searchWebdav)
        ? <Song>[]
        : _webdavSongs
            .where((s) =>
                s.title.toLowerCase().contains(lowerQuery) ||
                (s.artist ?? '').toLowerCase().contains(lowerQuery))
            .toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 搜索范围：本地 / 音源 / WebDAV，独立复选，可单选可同选。
          // 横滑防止三个 chip 在窄屏溢出。
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _ScopeChip(
                  label: t('搜本地'),
                  selected: _searchLocal,
                  onTap: () => setState(() => _searchLocal = !_searchLocal),
                ),
                const SizedBox(width: 8),
                _ScopeChip(
                  label: t('搜音源'),
                  selected: _searchSource,
                  onTap: () {
                  setState(() => _searchSource = !_searchSource);
                  _scheduleOnlineSearch();
                },
                ),
                if (_webdavAvailable) ...[
                  const SizedBox(width: 8),
                  _ScopeChip(
                    label: t('搜 WebDAV'),
                    selected: _searchWebdav,
                    onTap: () {
                      setState(() => _searchWebdav = !_searchWebdav);
                      if (_searchWebdav) _ensureWebdavLoaded();
                    },
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: scheme.onSurface.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(AppRadii.chip),
            ),
            child: TextField(
              controller: _controller,
              focusNode: _searchFocus,
              style: TextStyle(fontSize: 13.5, color: scheme.onSurface),
              decoration: InputDecoration(
                border: InputBorder.none,
                isDense: true,
                hintText: (!_searchLocal && !_searchSource && !_searchWebdav)
                    ? t('先勾选搜索范围（本地 / 音源 / WebDAV）')
                    : (_searchSource || _searchWebdav)
                        ? t('搜索本地 / 已导入音源 / WebDAV')
                        : t('搜索标题 / 歌手 / 专辑'),
                hintStyle: TextStyle(
                  fontSize: 13,
                  color: scheme.onSurface.withValues(alpha: 0.38),
                ),
                prefixIcon: Icon(AppIcons.search,
                    size: 18, color: scheme.onSurface.withValues(alpha: 0.45)),
                prefixIconConstraints:
                    const BoxConstraints(minWidth: 30, minHeight: 36),
              ),
              onChanged: (_) {
                setState(() {});
                _scheduleOnlineSearch();
                if (_searchWebdav) _ensureWebdavLoaded();
              },
            ),
          ),
          const SizedBox(height: 10),
          Flexible(
            child: !_searchLocal && !_searchSource && !_searchWebdav
                ? EmptyHint(
                    icon: AppIcons.search,
                    message: t('请至少勾选一个搜索范围'),
                    compact: true,
                  )
                : ListView(
                    controller: _resultScroll,
                    shrinkWrap: true,
                    children: [
                      // ── 本地区（带来源标记；同选时在上，不与音源区混排） ──
                      if (_searchLocal) ...[
                        _SectionMark(label: t('本地'), scheme: scheme),
                        if (query.isEmpty)
                          const _SearchHistoryHint()
                        else if (results.isEmpty)
                          EmptyHint(
                            icon: AppIcons.search,
                            message: t('没有匹配的本地歌曲'),
                            compact: true,
                          )
                        else
                          for (var i = 0; i < results.length; i++)
                            SongRow(
                              song: results[i],
                              dense: true,
                              sourceBadge: t('本地'),
                              // 右侧三点 → 向左展开 喜欢/加歌单/加队列（网络源另有下载）。
                              trailing: SongQuickActions(song: results[i]),
                              onTap: () async {
                                // 播放但不收搜索卡（保留搜索词/结果/滚动位置）。
                                await ref
                                    .read(playerStateProvider.notifier)
                                    .playQueue(results, startIndex: i);
                              },
                            ),
                      ],
                      // ── 音源区（独立分区；真实读取已导入并启用的源） ──
                      if (_searchSource) ...[
                        if (_searchLocal) const SizedBox(height: 6),
                        _SectionMark(label: t('已导入音源'), scheme: scheme),
                        ..._buildOnlineSection(context, ref, scheme, query),
                      ],
                      // ── WebDAV 区（v0.16.3：配置有效时可搜，结果打 WebDAV 标签） ──
                      if (_searchWebdav && _webdavAvailable) ...[
                        if (_searchLocal || _searchSource)
                          const SizedBox(height: 6),
                        _SectionMark(label: t('WebDAV'), scheme: scheme),
                        if (_webdavLoading)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              children: [
                                const SizedBox(
                                    width: 12,
                                    height: 12,
                                    child: CircularProgressIndicator(strokeWidth: 2)),
                                const SizedBox(width: 6),
                                Text(t('正在读取 WebDAV 曲库…'),
                                    style: TextStyle(
                                        fontSize: 10.5,
                                        color: scheme.onSurface
                                            .withValues(alpha: 0.4))),
                              ],
                            ),
                          )
                        else if (query.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(t('输入关键词搜索 WebDAV 歌曲'),
                                style: TextStyle(
                                    fontSize: 10.5,
                                    color: scheme.onSurface
                                        .withValues(alpha: 0.4))),
                          )
                        else if (webdavResults.isEmpty)
                          EmptyHint(
                            icon: AppIcons.search,
                            message: t('没有匹配的 WebDAV 歌曲'),
                            compact: true,
                          )
                        else
                          for (var i = 0; i < webdavResults.length; i++)
                            SongRow(
                              song: webdavResults[i],
                              dense: true,
                              sourceBadge: t('WebDAV'),
                              trailing:
                                  SongQuickActions(song: webdavResults[i]),
                              onTap: () async {
                                // 播放但不收搜索卡（保留搜索词/结果/滚动位置）。
                                await ref
                                    .read(playerStateProvider.notifier)
                                    .playQueue(webdavResults, startIndex: i);
                              },
                            ),
                      ],
                    ],
                  ),
          ),
          if (_searchLocal && !_searchSource && query.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                t('本地曲库 {0} 首 · 扫描后显示').replaceAll('{0}', '${listState.songs.length}'),
                style: TextStyle(
                  fontSize: 10.5,
                  color: scheme.onSurface.withValues(alpha: 0.4),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 搜索结果分区标记（同选时"本地 / 已导入音源"分区不混排）。
class _SectionMark extends StatelessWidget {
  const _SectionMark({required this.label, required this.scheme});

  final String label;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 6),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 12,
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.5,
              color: scheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}

class _SearchHistoryHint extends ConsumerWidget {
  const _SearchHistoryHint();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recent = ref.watch(playlistStateProvider).recentlyPlayedIds;
    if (recent.isEmpty) {
      return EmptyHint(
        icon: AppIcons.history,
        message: t('搜索历史区域\n播放过的歌会出现在这里'),
        compact: true,
      );
    }
    return Align(
      alignment: Alignment.topLeft,
      child: Text(
        t('最近播放 {0} 条，输入关键词搜索').replaceAll('{0}', '${recent.length}'),
        style: TextStyle(
          fontSize: 11.5,
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.45),
        ),
      ),
    );
  }
}

class _ScopeChip extends StatelessWidget {
  const _ScopeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.16)
              : scheme.onSurface.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected
                  ? Icons.check_box_rounded
                  : Icons.check_box_outline_blank_rounded,
              size: 15,
              color: selected
                  ? scheme.primary
                  : scheme.onSurface.withValues(alpha: 0.4),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                color: selected
                    ? scheme.primary
                    : scheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────── 三点竖条菜单 ─────────────────────────────

class _VerticalMenuCard extends ConsumerWidget {
  const _VerticalMenuCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = <(IconData, String, VoidCallback)>[
      (
        // 设置 = 左二屏：点菜单滑过去（也可继续左滑到达），不再推独立路由。
        AppIcons.settings,
        t('设置'),
        () => ref.read(homeUiProvider.notifier).openSettings(),
      ),
      (
        AppIcons.recorder,
        t('录音机'),
        () => context.push('${RoutePaths.immersiveLyrics}?mode=recorder'),
      ),
      (
        AppIcons.pomodoro,
        t('番茄钟'),
        () => context.push('${RoutePaths.immersiveLyrics}?mode=pomodoro'),
      ),
      (
        AppIcons.sleep,
        t('定时停止'),
        () => context.push('${RoutePaths.immersiveLyrics}?mode=sleep'),
      ),
      (
        AppIcons.alarm,
        t('音乐闹钟'),
        () => context.push('${RoutePaths.immersiveLyrics}?mode=alarm'),
      ),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      // 第十一批反馈：面板强制深色后，内部图标/分隔线不能再用主题的
      // scheme.onSurface（浅色模式下是深色字，深底上看不清），统一用深色面板字色。
      child: IconTheme(
        data: IconThemeData(
            color: AppColors.darkOnSurface.withValues(alpha: 0.78)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0)
                Container(
                  width: 30,
                  height: 1,
                  color: AppColors.darkOnSurface.withValues(alpha: 0.12),
                ),
            // 触控面积放大到 56×54（原来 48×44 用户嫌"太小不好点"）。
            Tooltip(
              message: items[i].$2,
              child: InkWell(
                onTap: () {
                  ref.read(homeUiProvider.notifier).closeOverlay();
                  items[i].$3();
                },
                child: SizedBox(
                  width: 56,
                  height: 54,
                  child: Icon(
                    items[i].$1,
                    size: 24,
                    color: AppColors.darkOnSurface.withValues(alpha: 0.78),
                  ),
                ),
              ),
            ),
            ],
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────── 扫描设置弹窗卡 ─────────────────────────────

class _ScanSettingsCard extends ConsumerStatefulWidget {
  const _ScanSettingsCard();

  @override
  ConsumerState<_ScanSettingsCard> createState() => _ScanSettingsCardState();
}

class _ScanSettingsCardState extends ConsumerState<_ScanSettingsCard> {
  late ScanSettings _settings;

  @override
  void initState() {
    super.initState();
    _settings = ref.read(songListProvider.notifier).scanSettings;
    // 异步读取持久化设置（若有）。
    ref.read(songListProvider.notifier).loadScanSettings().then((s) {
      if (mounted) setState(() => _settings = s);
    });
  }

  Future<void> _save(ScanSettings next) async {
    setState(() => _settings = next);
    await ref.read(songListProvider.notifier).saveScanSettings(next);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final listState = ref.watch(songListProvider);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // 快速扫描（草图橙色主按钮 → 这里用动态强调色，不用草稿橙）
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: listState.scanning
                  ? null
                  : () async {
                      await ref
                          .read(songListProvider.notifier)
                          .scanAndRefresh();
                      if (context.mounted) {
                        ref.read(homeUiProvider.notifier).closeOverlay();
                      }
                    },
              icon: Icon(
                listState.scanning ? Icons.hourglass_top_rounded : AppIcons.scan,
                size: 18,
              ),
              label: Text(listState.scanning ? t('扫描中…') : t('快速扫描')),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 10),
                textStyle: const TextStyle(fontSize: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.chip),
                ),
              ),
            ),
          ),
          if (listState.scanning)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      listState.scanProgressText ?? t('正在扫描…'),
                      style: TextStyle(
                        fontSize: 10.5,
                        color: scheme.onSurface.withValues(alpha: 0.5),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        ref.read(songListProvider.notifier).cancelScan(),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 26),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                    child: Text(t('取消'), style: TextStyle(fontSize: 11)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 10),
          _SettingRow(
            icon: AppIcons.folder,
            title: t('指定文件夹'),
            value: _settings.includeDirectories.isEmpty
                ? t('全盘（默认）')
                : t('{0} 个').replaceAll('{0}', '${_settings.includeDirectories.length}'),
            onTap: () => _editDirectories(include: true),
          ),
          _SettingRow(
            icon: AppIcons.folderAdd,
            title: t('排除文件夹'),
            value: _settings.excludeDirectories.isEmpty
                ? t('无')
                : t('{0} 个').replaceAll('{0}', '${_settings.excludeDirectories.length}'),
            onTap: () => _editDirectories(include: false),
          ),
          CheckboxListTile(
            value: _settings.scanByFormat,
            onChanged: (v) => _save(_rebuild(scanByFormat: v ?? false)),
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            visualDensity: VisualDensity.compact,
            title: Text(t('按文件格式扫描'), style: TextStyle(fontSize: 12.5)),
            subtitle: Text(
              t('开启后不跳过任何格式（不支持的播放时提示）'),
              style: TextStyle(
                fontSize: 10,
                color: scheme.onSurface.withValues(alpha: 0.45),
              ),
            ),
          ),
          _SettingRow(
            icon: AppIcons.recorder,
            title: t('本地录音文件'),
            value: t('{0} 个').replaceAll('{0}', '${listState.archivedSongs.length}'),
          ),
          _SettingRow(
            icon: AppIcons.format,
            title: t('其他音频文件'),
            value: t('{0} 个').replaceAll('{0}', '${listState.archivedSongs.length}'),
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  t('录音识别：目录命中（Recordings / Sounds / Ringtones 等）直接归档；时长 < {0} 秒且低码率语音格式/时间戳命名的文件也归入"录音及其他"，不进正式曲库与历史。存疑先按音乐。').replaceAll('{0}', '${_recordingThresholdText}'),
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.5,
                    color: scheme.onSurface.withValues(alpha: 0.42),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _ThresholdStepper(
                value: _settings.recordingMaxDurationSeconds,
                onChanged: (v) => _save(
                  _rebuild(recordingMaxDurationSeconds: v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            value: _settings.scanOnStartup,
            onChanged: (v) => _save(_rebuild(scanOnStartup: v)),
            dense: true,
            contentPadding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            title: Text(t('启动时自动扫描'), style: TextStyle(fontSize: 12.5)),
          ),
        ],
      ),
    );
  }

  ScanSettings _rebuild({
    List<String>? include,
    List<String>? exclude,
    bool? scanByFormat,
    bool? scanOnStartup,
    int? recordingMaxDurationSeconds,
  }) {
    return ScanSettings(
      includeDirectories: include ?? _settings.includeDirectories,
      excludeDirectories: exclude ?? _settings.excludeDirectories,
      scanByFormat: scanByFormat ?? _settings.scanByFormat,
      skipUnsupportedFormats: _settings.skipUnsupportedFormats,
      scanOnStartup: scanOnStartup ?? _settings.scanOnStartup,
      minDurationSeconds: _settings.minDurationSeconds,
      archiveOversizeMb: _settings.archiveOversizeMb,
      recordingMaxDurationSeconds:
          recordingMaxDurationSeconds ?? _settings.recordingMaxDurationSeconds,
    );
  }

  /// 录音时长阈值文案（实时跟随设置值）。
  String get _recordingThresholdText =>
      '${_settings.recordingMaxDurationSeconds}';

  /// 编辑目录清单（系统文件夹选择器；不再让用户手填路径）。
  Future<void> _editDirectories({required bool include}) async {
    final result = await showDialog<List<String>>(
      context: context,
      builder: (context) => _DirectoryPickerDialog(
        title: include ? t('指定扫描文件夹') : t('排除文件夹'),
        initial: include
            ? _settings.includeDirectories
            : _settings.excludeDirectories,
        isInclude: include,
      ),
    );
    if (result == null) return;
    await _save(include ? _rebuild(include: result) : _rebuild(exclude: result));
  }
}

/// 目录选择对话框：列出已选目录 + 调系统文件夹选择器添加。
///
/// 说明（本轮整改）：默认全盘扫描，所以"指定文件夹"是缩小范围的手段，
/// 用户点按钮在系统界面里选，不接触任何路径字符串。
class _DirectoryPickerDialog extends StatefulWidget {
  const _DirectoryPickerDialog({
    required this.title,
    required this.initial,
    required this.isInclude,
  });

  final String title;
  final List<String> initial;
  final bool isInclude;

  @override
  State<_DirectoryPickerDialog> createState() => _DirectoryPickerDialogState();
}

class _DirectoryPickerDialogState extends State<_DirectoryPickerDialog> {
  late final List<String> _dirs = List<String>.of(widget.initial);
  bool _picking = false;

  Future<void> _add() async {
    setState(() => _picking = true);
    final picked = await SystemPicker.pickFolder();
    if (!mounted) return;
    setState(() => _picking = false);
    if (!picked.ok) {
      final message = picked.error ??
          t('未选择文件夹（云盘/第三方网盘目录不支持，请选本机存储）');
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    final path = picked.path!;
    if (_dirs.contains(path)) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(t('这个文件夹已经加过了'))));
      return;
    }
    setState(() => _dirs.add(path));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(widget.title, style: const TextStyle(fontSize: 16)),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.isInclude
                  ? t('不选 = 默认扫描整个手机存储。想缩小范围时，在系统界面里点选文件夹。')
                  : t('不选 = 不排除任何目录。'),
              style: TextStyle(
                fontSize: 11.5,
                height: 1.5,
                color: scheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
            const SizedBox(height: 10),
            if (_dirs.isEmpty)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                decoration: BoxDecoration(
                  color: scheme.onSurface.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  widget.isInclude ? t('全盘扫描（默认）') : t('无排除目录'),
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final dir in _dirs)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(10, 4, 2, 4),
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.07),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            children: [
                              Icon(AppIcons.folder,
                                  size: 16,
                                  color: scheme.primary.withValues(alpha: 0.8)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  SystemPicker.shortPath(dir),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.close_rounded, size: 16),
                                visualDensity: VisualDensity.compact,
                                onPressed: () =>
                                    setState(() => _dirs.remove(dir)),
                                tooltip: t('移除'),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            OutlinedButton.icon(
              onPressed: _picking ? null : _add,
              icon: _picking
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(AppIcons.folderAdd, size: 18),
              label: Text(_picking ? t('正在打开系统选择器…') : t('选择文件夹…'),
                  style: const TextStyle(fontSize: 13)),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.chip),
                ),
              ),
            ),
            if (_dirs.isNotEmpty)
              TextButton(
                onPressed: () => setState(_dirs.clear),
                child: Text(
                  widget.isInclude ? t('恢复默认（全盘扫描）') : t('清空排除目录'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, List<String>.of(_dirs)),
          child: Text(t('保存')),
        ),
      ],
    );
  }
}

/// 录音时长阈值步进器（-/+ 调秒数，10s 步进，10–120s 夹紧）。
class _ThresholdStepper extends StatelessWidget {
  const _ThresholdStepper({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: value > 10 ? () => onChanged(value - 10) : null,
          child: Icon(Icons.remove_circle_outline_rounded,
              size: 18, color: scheme.onSurface.withValues(alpha: 0.5)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(
            '${value}s',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: scheme.primary,
            ),
          ),
        ),
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: value < 120 ? () => onChanged(value + 10) : null,
          child: Icon(Icons.add_circle_outline_rounded,
              size: 18, color: scheme.onSurface.withValues(alpha: 0.5)),
        ),
      ],
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.icon,
    required this.title,
    required this.value,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadii.chip),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
        child: Row(
          children: [
            Icon(icon, size: 17, color: scheme.onSurface.withValues(alpha: 0.55)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(title,
                  style: TextStyle(fontSize: 12.5, color: scheme.onSurface)),
            ),
            Text(
              value,
              style: TextStyle(
                fontSize: 11,
                color: scheme.onSurface.withValues(alpha: 0.45),
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 2),
              Icon(AppIcons.chevronRight,
                  size: 14, color: scheme.onSurface.withValues(alpha: 0.3)),
            ],
          ],
        ),
      ),
    );
  }
}
