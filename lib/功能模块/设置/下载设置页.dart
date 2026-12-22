// 功能模块：下载设置（v0.9.4 新增）。
//
// 来由（用户反馈）：网络音源出来的歌要有下载图标，"同时在设置里新增一个
// 下载设置项目，把下载需要的项安排详细，比如下载的码率之类"。
//
// 边界（如实写清，不做假开关）：
//   · 本页保存的是**下载偏好**：码率、保存目录、仅 Wi-Fi、同时下载数、命名规则；
//   · 真正的下载执行层依赖"在线音源"接入（当前版本还没有任何可用音源），
//     所以这里不提供"开始下载"按钮，也不显示假进度条；
//   · 偏好一旦保存，音源接入后即按此执行（配置项全部持久化并回读验证）。

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/说明段落.dart';
import '../../共用组件/页面空壳.dart';
import '../../共用组件/设计令牌.dart';
import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/工具/应用日志.dart';
import '../../数据层/取数仓库/系统选择器.dart';
import '../../状态层/歌曲列表状态/歌曲列表状态.dart';
import '../../状态层/补齐状态/补齐状态.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 下载码率选项（"自动"表示跟随音源给出的最高可用码率）。
class DownloadBitrateOption {
  const DownloadBitrateOption(this.value, this.label, this.hint);

  /// 存储值（0 表示自动）。
  final int value;
  final String label;
  final String hint;
}

final List<DownloadBitrateOption> downloadBitrates = [
  DownloadBitrateOption(0, t('自动'), t('与音源一致，优先最高')),
  DownloadBitrateOption(128, '128 kbps', t('省流量')),
  DownloadBitrateOption(192, '192 kbps', t('均衡')),
  DownloadBitrateOption(320, '320 kbps', t('MP3 最高')),
  DownloadBitrateOption(-1, t('无损'), t('FLAC / ALAC，文件大')),
];

/// 命名规则（写进文件名，方便在文件管理器里认得出）。
enum DownloadNamePattern { artistTitle, titleArtist, titleOnly }

extension DownloadNamePatternLabel on DownloadNamePattern {
  String get label => switch (this) {
        DownloadNamePattern.artistTitle => t('歌手 - 歌名'),
        DownloadNamePattern.titleArtist => t('歌名 - 歌手'),
        DownloadNamePattern.titleOnly => t('只用歌名'),
      };
}

class DownloadSettingsData {
  const DownloadSettingsData({
    this.bitrate = 0,
    this.wifiOnly = true,
    this.concurrency = 2,
    this.directory = '',
    this.pattern = DownloadNamePattern.artistTitle,
    this.withCoverAndLyrics = true,
  });

  final int bitrate;
  final bool wifiOnly;
  final int concurrency;
  final String directory;
  final DownloadNamePattern pattern;

  /// 下载音频时同时取封面与歌词（默认开；对齐用户"同时下载封面与歌词"的要求）。
  final bool withCoverAndLyrics;

  DownloadSettingsData copyWith({
    int? bitrate,
    bool? wifiOnly,
    int? concurrency,
    String? directory,
    DownloadNamePattern? pattern,
    bool? withCoverAndLyrics,
  }) =>
      DownloadSettingsData(
        bitrate: bitrate ?? this.bitrate,
        wifiOnly: wifiOnly ?? this.wifiOnly,
        concurrency: concurrency ?? this.concurrency,
        directory: directory ?? this.directory,
        pattern: pattern ?? this.pattern,
        withCoverAndLyrics: withCoverAndLyrics ?? this.withCoverAndLyrics,
      );

  Map<String, Object?> toJson() => {
        'bitrate': bitrate,
        'wifiOnly': wifiOnly,
        'concurrency': concurrency,
        'directory': directory,
        'pattern': pattern.name,
        'withCoverAndLyrics': withCoverAndLyrics,
      };

  static DownloadSettingsData fromJson(Map<String, Object?> json) {
    final rawPattern = json['pattern'];
    final pattern = DownloadNamePattern.values.firstWhere(
      (p) => p.name == rawPattern,
      orElse: () => DownloadNamePattern.artistTitle,
    );
    final concurrency = (json['concurrency'] as num?)?.toInt() ?? 2;
    return DownloadSettingsData(
      bitrate: (json['bitrate'] as num?)?.toInt() ?? 0,
      wifiOnly: json['wifiOnly'] as bool? ?? true,
      // 同时下载数夹紧到 1–3：再多对手机存储与网络都没好处。
      concurrency: concurrency.clamp(1, 3),
      directory: json['directory'] as String? ?? '',
      pattern: pattern,
      withCoverAndLyrics: json['withCoverAndLyrics'] as bool? ?? true,
    );
  }
}

class DownloadSettingsPage extends ConsumerStatefulWidget {
  const DownloadSettingsPage({super.key});

  @override
  ConsumerState<DownloadSettingsPage> createState() =>
      _DownloadSettingsPageState();
}

class _DownloadSettingsPageState extends ConsumerState<DownloadSettingsPage> {
  DownloadSettingsData _data = const DownloadSettingsData();
  bool _loaded = false;

  // 补齐任务状态（true 时按钮变进度条，避免重复点击并发跑）。

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) {
      if (mounted) setState(() => _loaded = true);
      return;
    }
    try {
      final raw = await store.readJson(SettingsKeys.downloadSettings);
      if (raw is Map) {
        _data = DownloadSettingsData.fromJson(
            raw.map((k, v) => MapEntry(k.toString(), v)));
      }
    } catch (e) {
      // 坏数据回默认值，不让设置页打不开。
      AppLog.w('download', '下载设置读取失败，已回落默认值', detail: '$e');
    }
    if (mounted) setState(() => _loaded = true);
  }

  Future<void> _save(DownloadSettingsData next) async {
    setState(() => _data = next);
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    await store.writeJson(SettingsKeys.downloadSettings, next.toJson());
    AppLog.i('download', '下载设置已保存', detail: jsonEncode(next.toJson()));
  }

  Future<void> _pickDirectory() async {
    final picked = await SystemPicker.pickFolder();
    if (!mounted) return;
    if (!picked.ok) {
      if (picked.cancelled) return;
      _toast(picked.error ?? t('选择文件夹失败'));
      return;
    }
    await _save(_data.copyWith(directory: picked.path));
    if (mounted) _toast(t('保存目录已设为 {0}').replaceAll('{0}', '${SystemPicker.shortPath(picked.path!)}'));
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// 对整库执行封面 + 歌词补齐。
  ///
  /// v0.11.0：任务交给全局队列（enrichController），页面只负责"看进度"。
  /// 这样退出本页 / 回桌面再进来，进度不会归零，下载也不会中断。
  Future<void> _enrichAll() async {
    final songs = ref.read(songListProvider).songs;
    if (songs.isEmpty) {
      _toast(t('曲库还是空的，先扫一遍本地音乐再补齐'));
      return;
    }
    await ref.read(enrichProgressProvider.notifier).start(
          songs,
          withCover: true,
          withLyrics: _data.withCoverAndLyrics,
        );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 进度来自全局队列：退出页面再回来，进度还是那个进度（不会归零）。
    final enrich = ref.watch(enrichProgressProvider);
    if (!_loaded) {
      return PageShell(
        title: t('下载设置'),
        showBackButton: true,
        body: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    return PageShell(
      title: t('下载设置'),
      showBackButton: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          NoteBlock(
            title: t('先说清楚：下载执行层还没接'),
            icon: Icons.info_outline_rounded,
            text: t('当前版本没有可用的在线音源，所以还没有"真正下载"的能力。本页把下载需要定的项目全部列出来并保存好，等音源接入后按这里的设置执行；不做假进度条、不做点了没反应的下载按钮。'),
          ),
          const SizedBox(height: 16),

          // ── 码率 ──
          _SectionLabel(t('下载码率'), scheme: scheme),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in downloadBitrates)
                ChoiceChip(
                  label: Text(option.label, style: const TextStyle(fontSize: 12.5)),
                  selected: _data.bitrate == option.value,
                  onSelected: (_) => _save(_data.copyWith(bitrate: option.value)),
                  tooltip: option.hint,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            t('「自动」= 跟随音源实际提供的最高码率；「无损」只在音源提供 FLAC/ALAC 时可用，否则自动降级到 320 kbps。'),
            style: TextStyle(
              fontSize: 11,
              height: 1.6,
              color: scheme.onSurface.withValues(alpha: 0.45),
            ),
          ),
          const SizedBox(height: 18),

          // ── 保存目录 ──
          _SectionLabel(t('保存目录'), scheme: scheme),
          SoftCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            onTap: _pickDirectory,
            child: Row(
              children: [
                Icon(AppIcons.folder, size: 18, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _data.directory.isEmpty
                        ? t('默认：应用下载目录（点这里改成指定文件夹）')
                        : SystemPicker.shortPath(_data.directory),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: scheme.onSurface.withValues(alpha: 0.8),
                    ),
                  ),
                ),
                Icon(AppIcons.chevronRight,
                    size: 16, color: scheme.onSurface.withValues(alpha: 0.35)),
              ],
            ),
          ),
          if (_data.directory.isNotEmpty) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => _save(_data.copyWith(directory: '')),
                child: Text(t('恢复默认目录'), style: TextStyle(fontSize: 12)),
              ),
            ),
          ],
          const SizedBox(height: 18),

          // ── 网络与并发 ──
          _SectionLabel(t('网络与并发'), scheme: scheme),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _data.wifiOnly,
            onChanged: (v) => _save(_data.copyWith(wifiOnly: v)),
            title: Text(t('仅 Wi-Fi 下载'), style: TextStyle(fontSize: 13.5)),
            subtitle: Text(t('移动网络下暂停，接回 Wi-Fi 自动继续'),
                style: TextStyle(fontSize: 11)),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(t('同时下载数'), style: TextStyle(fontSize: 13.5)),
              ),
              for (final n in const [1, 2, 3])
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: ChoiceChip(
                    label: Text('$n', style: const TextStyle(fontSize: 12.5)),
                    selected: _data.concurrency == n,
                    onSelected: (_) => _save(_data.copyWith(concurrency: n)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),

          // ── 命名规则 ──
          _SectionLabel(t('文件命名'), scheme: scheme),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final pattern in DownloadNamePattern.values)
                ChoiceChip(
                  label: Text(pattern.label, style: const TextStyle(fontSize: 12.5)),
                  selected: _data.pattern == pattern,
                  onSelected: (_) => _save(_data.copyWith(pattern: pattern)),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            t('示例：{0}').replaceAll('{0}', '${_fileNamePreview()}'),
            style: TextStyle(
              fontSize: 11.5,
              color: scheme.onSurface.withValues(alpha: 0.5),
            ),
          ),
          const SizedBox(height: 22),
          // ── 封面与歌词（v0.9.6：用户要求"同时下载封面与歌词"并可执行） ──
          _SectionLabel(t('封面与歌词'), scheme: scheme),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _data.withCoverAndLyrics,
            onChanged: (v) => _save(_data.copyWith(withCoverAndLyrics: v)),
            title: Text(t('下载时同时保存封面与歌词'),
                style: TextStyle(fontSize: 13.5)),
            subtitle: Text(t('封面取音频内嵌图；歌词取本地 .lrc 或在线歌词库（纯文本）'),
                style: TextStyle(fontSize: 11)),
          ),
          const SizedBox(height: 8),
          SoftCard(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.auto_awesome_motion_rounded,
                        size: 18, color: scheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(t('立即为曲库补齐封面与歌词'),
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w500)),
                    ),
                    if (enrich.running)
                      TextButton(
                        onPressed: () =>
                            ref.read(enrichProgressProvider.notifier).cancel(),
                        child: Text(t('停止'),
                            style: TextStyle(fontSize: 12)),
                      )
                    else
                      FilledButton.tonal(
                        onPressed: _enrichAll,
                        child: Text(t('开始补齐'),
                            style: TextStyle(fontSize: 12)),
                      ),
                  ],
                ),
                if (enrich.running) ...[
                  const SizedBox(height: 10),
                  LinearProgressIndicator(
                    value: enrich.total == 0 ? null : enrich.ratio,
                    minHeight: 5,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    t('正在处理 {0} / {1}{2}可退出本页甚至回到桌面，下载会继续；已下过的不会再下。').replaceAll('{0}', '${enrich.done}').replaceAll('{1}', '${enrich.total}').replaceAll('{2}', '${enrich.current.isEmpty ? '' : ' · ${enrich.current}'}\n'),
                    style: TextStyle(
                        fontSize: 11,
                        height: 1.5,
                        color: scheme.onSurface.withValues(alpha: 0.55)),
                  ),
                ] else if (enrich.finishedAt != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    t('{0}：共 {1} 首 · 封面 {2} · 歌词 {3} · 无图无词 {4}').replaceAll('{0}', '${enrich.cancelled ? t('已停止') : t('上次结果')}').replaceAll('{1}', '${enrich.total}').replaceAll('{2}', '${enrich.coverOk}').replaceAll('{3}', '${enrich.lyricOk}').replaceAll('{4}', '${enrich.skipped}'),
                    style: TextStyle(
                        fontSize: 11,
                        height: 1.4,
                        color: scheme.onSurface.withValues(alpha: 0.55)),
                  ),
                ] else ...[
                  const SizedBox(height: 6),
                  Text(
                    t('对本机曲库逐首提取内嵌封面、补全缺失歌词；没有内嵌图的歌不会伪造封面，会如实计入"无图无词"。'),
                    style: TextStyle(
                        fontSize: 11,
                        height: 1.4,
                        color: scheme.onSurface.withValues(alpha: 0.45)),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 22),
          NoteBlock(
            title: t('关于版权'),
            icon: Icons.copyright_rounded,
            text: t('下载只对用户自行导入、且已获授权的音源生效。应用不内置任何音源、不提供任何绕过授权的下载通道。'),
          ),
        ],
      ),
    );
  }

  String _fileNamePreview() {
    final artist = t('周杰伦');
    final title = t('晴天');
    final ext = _data.bitrate == -1 ? 'flac' : 'mp3';
    return switch (_data.pattern) {
      DownloadNamePattern.artistTitle => '$artist - $title.$ext',
      DownloadNamePattern.titleArtist => '$title - $artist.$ext',
      DownloadNamePattern.titleOnly => '$title.$ext',
    };
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text, {required this.scheme});

  final String text;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
          color: scheme.onSurface.withValues(alpha: 0.85),
        ),
      ),
    );
  }
}
