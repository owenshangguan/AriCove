// 功能模块/设置：WebDAV 目录浏览页（v0.12 批次）。
//
// 链路：私有存储页保存配置 → 点「浏览文件」→ 本页 PROPFIND 列目录 →
// 文件夹下钻 → 点音频文件把**整个目录**的音频装进队列播放（流式直链 +
// Basic 鉴权头）。同目录 .lrc 已由状态层预下载进歌词缓存；同目录
// cover/front/folder 图会作为封面；音频内嵌封面远端读不了（如实受限）。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/页面空壳.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../数据层/取数仓库/webdav仓库.dart';
import '../../状态层/webdav状态/webdav浏览状态.dart';
import '../../核心层/多语言/多语言服务.dart';

class WebdavBrowsePage extends ConsumerStatefulWidget {
  const WebdavBrowsePage({super.key});

  @override
  ConsumerState<WebdavBrowsePage> createState() => _WebdavBrowsePageState();
}

class _WebdavBrowsePageState extends ConsumerState<WebdavBrowsePage> {
  @override
  void initState() {
    super.initState();
    // 首次进入：从根目录开始（已是同一目录则不重复刷）。
    Future.microtask(() {
      final state = ref.read(webdavBrowseProvider);
      if (state.entries.isEmpty && !state.loading) {
        ref.read(webdavBrowseProvider.notifier).open(state.path);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final state = ref.watch(webdavBrowseProvider);
    final notifier = ref.read(webdavBrowseProvider.notifier);

    return PageShell(
      title: t('WebDAV 浏览'),
      showBackButton: true,
      body: Column(
        children: [
          // 路径条：上一级 + 当前路径。
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Row(
              children: [
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.arrow_upward_rounded, size: 20),
                  tooltip: t('上一级'),
                  onPressed: state.loading || state.path == '/'
                      ? null
                      : () => notifier.up(),
                ),
                Expanded(
                  child: Text(
                    state.path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurface.withValues(alpha: 0.55),
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                  tooltip: t('刷新'),
                  onPressed: state.loading
                      ? null
                      : () => notifier.open(state.path),
                ),
              ],
            ),
          ),
          Expanded(
            child: _buildBody(context, scheme, state, notifier),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ColorScheme scheme,
    WebdavBrowseState state,
    WebdavBrowseController notifier,
  ) {
    if (state.loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (state.error != null) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          SoftCard(
            child: Column(
              children: [
                Icon(Icons.cloud_off_rounded,
                    size: 40, color: scheme.onSurface.withValues(alpha: 0.35)),
                const SizedBox(height: 10),
                Text(
                  state.error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.6,
                    color: scheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
                const SizedBox(height: 10),
                TextButton(
                  onPressed: () => notifier.open(state.path),
                  child: Text(t('重试')),
                ),
              ],
            ),
          ),
        ],
      );
    }
    if (state.entries.isEmpty) {
      return Center(
        child: Text(
          t('这个目录是空的'),
          style: TextStyle(
              fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.45)),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      itemCount: state.entries.length,
      itemBuilder: (context, index) {
        final entry = state.entries[index];
        if (entry.isDir) {
          return ListTile(
            dense: true,
            leading: Icon(Icons.folder_rounded,
                size: 22, color: scheme.primary.withValues(alpha: 0.75)),
            title: Text(entry.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.5)),
            trailing: Icon(Icons.chevron_right_rounded,
                size: 20, color: scheme.onSurface.withValues(alpha: 0.35)),
            onTap: () => notifier.open(entry.path),
          );
        }
        final isAudio = _isAudio(entry.name);
        return ListTile(
          dense: true,
          leading: Icon(
            isAudio ? Icons.music_note_rounded : Icons.insert_drive_file_rounded,
            size: 20,
            color: isAudio
                ? scheme.primary.withValues(alpha: 0.75)
                : scheme.onSurface.withValues(alpha: 0.35),
          ),
          title: Text(entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: scheme.onSurface
                    .withValues(alpha: isAudio ? 0.9 : 0.45),
              )),
          subtitle: _sizeText(entry.sizeBytes),
          // 只有音频可点播；其他文件（图片/文档）点了给提示。
          onTap: isAudio ? () => _playDirectory(context, ref, entry) : () => _toastFileSkip(context, entry.name),
        );
      },
    );
  }

  Widget? _sizeText(int bytes) {
    if (bytes <= 0) return null;
    final mb = bytes / (1024 * 1024);
    final text = mb >= 1 ? '${mb.toStringAsFixed(1)} MB' : '${(bytes / 1024).round()} KB';
    return Builder(builder: (context) {
      return Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.45),
        ),
      );
    });
  }

  /// 播放：把**整个目录**的音频装进队列，从点中的这首开始（听一整个文件夹）。
  Future<void> _playDirectory(
    BuildContext context,
    WidgetRef ref,
    WebdavEntry target,
  ) async {
    final state = ref.read(webdavBrowseProvider);
    final client = state.client;
    if (client == null) return;
    final songs = client.songsOfDirectory(state.entries);
    if (songs.isEmpty) return;
    final index =
        songs.indexWhere((s) => s.songId == 'webdav:${target.path}');
    try {
      await ref
          .read(playerStateProvider.notifier)
          .playQueue(songs, startIndex: index < 0 ? 0 : index);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(t('播放失败：{0}').replaceAll('{0}', '${e}'))));
      return;
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 2),
        content: Text(t('正在流式播放 {0}（同目录 {1} 首已入队）').replaceAll('{0}', '${target.name}').replaceAll('{1}', '${songs.length}')),
      ));
  }

  void _toastFileSkip(BuildContext context, String name) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        duration: const Duration(milliseconds: 1500),
        content: Text(t('{0} 不是音频文件，双击目录里的歌才能播放').replaceAll('{0}', '${name}')),
      ));
  }

  static bool _isAudio(String name) =>
      RegExp(r'\.(m4a|mp3|aac|wav|flac|ogg|opus|amr|3gp)$', caseSensitive: false)
          .hasMatch(name);
}
