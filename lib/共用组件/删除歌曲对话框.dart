// 共用组件：删除歌曲（v0.9.8 第九批反馈）。
//
// 用户要求：搜索结果点开"三个点"、播放页右上"三个点"都要有删除，
// 而且删除时必须先问一句——是"只从列表移除"还是"连本地文件一起删"。
//
// 为什么必须问：这两个动作后果完全不同。前者只是本次不想看到它（文件还在，
// 换了别的播放器照样能播）；后者会把用户手机里的文件真删掉，不可撤销。
// 所以做成底部弹窗（比 AlertDialog 更好点），危险项单独用红色标出。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../数据层/取数仓库/音频文件操作.dart';
import '../数据层/数据模型/歌曲模型.dart';
import '../状态层/播放器状态/播放器状态.dart';
import '../状态层/歌曲列表状态/歌曲列表状态.dart';
import '设计令牌.dart';
import '../核心层/多语言/多语言服务.dart';

enum _DeleteChoice { removeOnly, deleteFile }

/// 弹出删除确认并执行；返回是否真的改动过列表。
Future<bool> confirmDeleteSong(
  BuildContext context,
  WidgetRef ref,
  Song song,
) async {
  final scheme = Theme.of(context).colorScheme;
  final isLocal = song.playableUri.isLocal &&
      (song.localFilePath != null ||
          song.playableUri.uri.startsWith('content://') ||
          song.playableUri.uri.startsWith('file://'));

  final choice = await showModalBottomSheet<_DeleteChoice>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 2),
            child: Text(
              t('删除「{0}」').replaceAll('{0}', '${song.title}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Text(
              isLocal ? t('选择删除方式') : t('这是在线来源的歌曲，只能从列表移除'),
              style: TextStyle(
                fontSize: 11.5,
                color: scheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
          ),
          _DeleteTile(
            icon: Icons.playlist_remove_rounded,
            title: t('仅从列表移除'),
            subtitle: t('文件保留在本机，下次扫描也不会再收进来'),
            onTap: () => Navigator.pop(sheetContext, _DeleteChoice.removeOnly),
          ),
          if (isLocal)
            _DeleteTile(
              icon: Icons.delete_forever_rounded,
              title: t('删除本地文件'),
              subtitle: t('从手机存储里真删掉，不可恢复（可能弹系统确认框）'),
              danger: true,
              onTap: () => Navigator.pop(sheetContext, _DeleteChoice.deleteFile),
            ),
          const SizedBox(height: 6),
        ],
      ),
    ),
  );
  if (choice == null) return false;

  final deleteFile = choice == _DeleteChoice.deleteFile;
  final (removed, outcome) = await ref
      .read(songListProvider.notifier)
      .removeSong(song, deleteFile: deleteFile);
  if (!context.mounted) return false;

  if (!removed) {
    final message = switch (outcome) {
      AudioDeleteOutcome.denied =>
        t('你取消了系统删除确认，文件没动；列表也保持不变'),
      AudioDeleteOutcome.unsupported =>
        t('当前平台不支持直接删文件；可改成「仅从列表移除」'),
      _ => t('删除失败：系统拒绝了这次操作。可到 设置 → 应用 → 权限 里打开「所有文件访问」再试，或先「仅从列表移除」'),
    };
    _toast(context, message);
    return false;
  }

  // 删的正是正在放的那首：停掉并清空队列，避免对着一个已删除的文件继续读。
  final current = ref.read(playerStateProvider).currentSong;
  if (current?.songId == song.songId) {
    await ref.read(playerStateProvider.notifier).clearQueue();
  }
  if (!context.mounted) return true;
  _toast(context, deleteFile ? t('已删除本地文件') : t('已从列表移除（文件保留）'));
  return true;
}

void _toast(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(text)));
}

class _DeleteTile extends StatelessWidget {
  const _DeleteTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = danger ? const Color(0xFFD9534F) : scheme.onSurface;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 11, 20, 11),
        child: Row(
          children: [
            Icon(icon, size: 20, color: color.withValues(alpha: 0.85)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: color)),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.4,
                      color: scheme.onSurface.withValues(alpha: 0.45),
                    ),
                  ),
                ],
              ),
            ),
            Icon(AppIcons.chevronRight,
                size: 16, color: scheme.onSurface.withValues(alpha: 0.25)),
          ],
        ),
      ),
    );
  }
}
