// 功能模块/设置：Navidrome 曲库浏览页（v0.18.0）。
//
// 层级：根（歌手）→ 歌手（专辑）→ 专辑（歌曲）。点歌把当前目录整张
// 装进队列播放（stream 直链已带鉴权参数，不需要额外 HTTP 头）。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/页面空壳.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../状态层/私有存储状态/navidrome浏览状态.dart';
import '../../数据层/取数仓库/navidrome仓库.dart';
import '../../数据层/数据模型/歌曲模型.dart';
import '../../核心层/多语言/多语言服务.dart';

class NavidromeBrowsePage extends ConsumerStatefulWidget {
  const NavidromeBrowsePage({super.key});

  @override
  ConsumerState<NavidromeBrowsePage> createState() =>
      _NavidromeBrowsePageState();
}

class _NavidromeBrowsePageState extends ConsumerState<NavidromeBrowsePage> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      final state = ref.read(navidromeBrowseProvider);
      if (state.entries.isEmpty && !state.loading) {
        ref.read(navidromeBrowseProvider.notifier).openRoot();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final state = ref.watch(navidromeBrowseProvider);
    final notifier = ref.read(navidromeBrowseProvider.notifier);
    final trailText = state.trail.isEmpty
        ? t('全部歌手')
        : state.trail.map((e) => e.name).join(' / ');

    return PageShell(
      title: t('Navidrome 浏览'),
      showBackButton: true,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Row(
              children: [
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.arrow_upward_rounded, size: 20),
                  tooltip: t('上一级'),
                  onPressed:
                      state.loading ? null : () => notifier.up(),
                ),
                Expanded(
                  child: Text(
                    trailText,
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
                      : () {
                          final s = ref.read(navidromeBrowseProvider);
                          if (s.trail.isEmpty) {
                            notifier.openRoot();
                          } else {
                            notifier.openEntry(s.trail.last);
                          }
                        },
                ),
              ],
            ),
          ),
          Expanded(child: _buildBody(context, scheme, state, notifier)),
        ],
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ColorScheme scheme,
    NavidromeBrowseState state,
    NavidromeBrowseController notifier,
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
                  onPressed: () => notifier.openRoot(),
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
          t('曲库为空'),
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
            leading: Icon(
              state.trail.isEmpty
                  ? Icons.person_rounded
                  : Icons.album_rounded,
              size: 22,
              color: scheme.primary.withValues(alpha: 0.75),
            ),
            title: Text(entry.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.5)),
            subtitle: entry.artist == null
                ? null
                : Text(entry.artist!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 10.5,
                        color: scheme.onSurface.withValues(alpha: 0.45))),
            trailing: Icon(Icons.chevron_right_rounded,
                size: 20, color: scheme.onSurface.withValues(alpha: 0.35)),
            onTap: () => notifier.openEntry(entry),
          );
        }
        return ListTile(
          dense: true,
          leading: Icon(Icons.music_note_rounded,
              size: 20, color: scheme.primary.withValues(alpha: 0.75)),
          title: Text(entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13)),
          subtitle: Text(
            [
              if (entry.artist != null) entry.artist!,
              if (entry.durationSec != null) _mmss(entry.durationSec!),
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 10.5,
                color: scheme.onSurface.withValues(alpha: 0.45)),
          ),
          onTap: () => _playDirectory(context, ref, entry),
        );
      },
    );
  }

  static String _mmss(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  Future<void> _playDirectory(
    BuildContext context,
    WidgetRef ref,
    NavidromeEntry target,
  ) async {
    final state = ref.read(navidromeBrowseProvider);
    final client = state.client;
    if (client == null) return;
    final songs = client.songsOf(state.entries);
    if (songs.isEmpty) return;
    final index =
        songs.indexWhere((s) => s.songId == 'navidrome:${target.id}');
    try {
      await ref.read(playerStateProvider.notifier).playQueue(
            songs,
            startIndex: index < 0 ? 0 : index,
          );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(
            content: Text(t('播放失败：{0}').replaceAll('{0}', '$e'))));
      return;
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 2),
        content: Text(t('正在流式播放 {0}（同目录 {1} 首已入队）')
            .replaceAll('{0}', target.name)
            .replaceAll('{1}', '${songs.length}')),
      ));
  }
}
