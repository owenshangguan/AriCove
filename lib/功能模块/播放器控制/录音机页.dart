// 功能模块/播放器控制：录音机（竖条菜单入口，独立路由）。
//
// v0.9.8（第九批反馈）重做：
//   · 录音文件命名统一为 `AricoveMIC-年-月-日-时-分-秒.m4a`；
//   · 录完同时导出一份到「内部存储/Music/AriCove」，用户能在文件管理器/分享面板里找到；
//   · 本页是**真实列表**（以前是一页"未开放"的说明书）：可直接播放、删除、看保存位置。
//
// 边界不变：录音只在本机，不上传；声控录音 / 定时录音仍属"只建接口"的部分，
// 这里如实标注，不做假按钮。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/设计令牌.dart';
import '../../数据层/格式分流/平台音频格式表.dart';
import '../../数据层/数据模型/歌曲模型.dart';
import '../../状态层/播放器状态/播放器状态.dart';
import '../../状态层/录音状态/录音状态.dart';
import '../../核心层/多语言/多语言服务.dart';

class RecorderPage extends ConsumerWidget {
  const RecorderPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final state = ref.watch(recorderProvider);
    final notifier = ref.read(recorderProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(AppIcons.back, size: 20),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(t('录音机'), style: TextStyle(fontSize: 17)),
        centerTitle: true,
      ),
      body: ListView(
        padding:
            const EdgeInsets.fromLTRB(AppSpacing.page, 8, AppSpacing.page, 24),
        children: [
          SoftCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(AppIcons.recorder,
                        size: 20, color: scheme.primary.withValues(alpha: 0.85)),
                    const SizedBox(width: 8),
                    Text(t('录音在「沉浸式界面 → 麦克风」里开始'),
                        style: TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w600)),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  t('录好的文件命名是 AricoveMIC-年-月-日-时-分-秒.m4a，会另存一份到「内部存储/Music/AriCove」——手机的文件管理器、音乐 App 和分享面板里都能直接看到。'),
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.65,
                    color: scheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionHeader(
            title: t('我的录音{0}').replaceAll('{0}', '${state.files.isEmpty ? '' : '（${state.files.length}）'}'),
            actionText: state.files.isEmpty ? null : t('刷新'),
            onAction: state.files.isEmpty ? null : notifier.loadFiles,
          ),
          if (state.loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (state.files.isEmpty)
            SoftCard(
              child: Row(
                children: [
                  Icon(Icons.mic_none_rounded,
                      size: 22, color: scheme.onSurface.withValues(alpha: 0.35)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      t('还没有录音。去沉浸式界面点麦克风录第一段吧。'),
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.6,
                        color: scheme.onSurface.withValues(alpha: 0.5),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            for (final file in state.files)
              _RecordingRow(
                file: file,
                onPlay: () => _play(context, ref, state.files, file),
                onDelete: () => _confirmDelete(context, ref, file),
              ),
          const SizedBox(height: 16),
          SectionHeader(title: t('尚未开放')),
          SoftCard(
            child: Column(
              children: [
                for (final item in [
                  t('默认录音格式与采样率设置'),
                  t('手动输入增益 / 电平表'),
                  t('声控录音（达到阈值自动开录）'),
                  t('定时录音（指定时段自动开始）'),
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Icon(Icons.circle,
                            size: 5,
                            color: scheme.onSurface.withValues(alpha: 0.3)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(item,
                              style: TextStyle(
                                  fontSize: 12,
                                  color:
                                      scheme.onSurface.withValues(alpha: 0.7))),
                        ),
                        Text(t('未开放'),
                            style: TextStyle(
                                fontSize: 10,
                                color: scheme.onSurface.withValues(alpha: 0.35))),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 播放一段录音：临时构造成一首"本地歌"交给播放器（不进正式曲库）。
  Future<void> _play(
    BuildContext context,
    WidgetRef ref,
    List<RecordingFile> files,
    RecordingFile target,
  ) async {
    final songs = [
      for (final f in files)
        Song(
          songId: 'local:${f.path}',
          title: f.name.replaceAll(RegExp(r'\.(m4a|mp3|aac|wav)$'), ''),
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
    final index = files.indexWhere((f) => f.path == target.path);
    await ref
        .read(playerStateProvider.notifier)
        .playQueue(songs, startIndex: index < 0 ? 0 : index);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(t('正在播放 {0}').replaceAll('{0}', '${target.name}'))));
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    RecordingFile file,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('删除这段录音？'), style: TextStyle(fontSize: 16)),
        content: Text(
          t('{0}\n\n会同时删除应用内的录音和「Music/AriCove/录音」里的副本。').replaceAll('{0}', '${file.name}'),
          style: const TextStyle(fontSize: 12.5, height: 1.6),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(t('删除')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final removed = await ref
        .read(recorderProvider.notifier)
        .delete(file.path, name: file.name);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(removed
            ? t('已删除 {0}').replaceAll('{0}', '${file.name}')
            : t('删除失败，文件可能正被占用，请重试')),
      ));
  }
}

class _RecordingRow extends StatelessWidget {
  const _RecordingRow({
    required this.file,
    required this.onPlay,
    required this.onDelete,
  });

  final RecordingFile file;
  final VoidCallback onPlay;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sizeKb = (file.sizeBytes / 1024).round();
    final sizeText =
        sizeKb >= 1024 ? '${(sizeKb / 1024).toStringAsFixed(1)} MB' : '$sizeKb KB';
    final time = file.createdAt;
    final timeText = '${time.year}-${_two(time.month)}-${_two(time.day)} '
        '${_two(time.hour)}:${_two(time.minute)}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SoftCard(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        onTap: onPlay,
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(AppIcons.play,
                  size: 20, color: scheme.primary.withValues(alpha: 0.9)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12.5, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$timeText · $sizeText',
                    style: TextStyle(
                        fontSize: 10.5,
                        color: scheme.onSurface.withValues(alpha: 0.45)),
                  ),
                ],
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(AppIcons.delete,
                  size: 19, color: scheme.onSurface.withValues(alpha: 0.45)),
              onPressed: onDelete,
              tooltip: t('删除'),
            ),
          ],
        ),
      ),
    );
  }

  static String _two(int v) => v.toString().padLeft(2, '0');
}

/// 给外部（如文件管理器入口提示）用的目录说明。
final String recorderSaveHint = t('内部存储/Music/AriCove');

/// 判断一个路径是不是录音文件（列表里过滤用）。
bool isRecordingFile(File file) {
  final name = file.path.toLowerCase();
  return name.endsWith('.m4a') || name.endsWith('.aac') || name.endsWith('.mp3');
}
