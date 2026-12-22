// 功能模块/设置：运行日志查看页（维护通道）。
//
// 用途：用户反馈问题时的唯一通道——
//   ① 完整日志已落盘（核心层/本地存储/日志落盘.dart，分级记录、崩溃兜底）；
//   ② 本页可查看最新日志、一键复制全文、清空；
//   ③ 复制后直接粘贴发给开发者即可定位（含时间、级别、模块 tag、详情）。
//
// 隐私：日志只包含运行信息（不含音频内容），只存本机、不上传。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/设计令牌.dart';
import '../../核心层/本地存储/日志落盘.dart';
import '../../核心层/多语言/多语言服务.dart';

class LogViewerPage extends StatefulWidget {
  const LogViewerPage({super.key});

  @override
  State<LogViewerPage> createState() => _LogViewerPageState();
}

class _LogViewerPageState extends State<LogViewerPage> {
  String _text = t('加载中…');
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    final text = await LogFileSink.instance.readAll();
    if (!mounted) return;
    setState(() {
      // 只展示最近 2000 行，避免超长文本渲染卡顿；完整内容复制时仍取全文。
      final lines = text.split('\n');
      _text = lines.length > 2000
          ? t('…（仅显示最近 2000 行，复制仍为全文）\n{0}').replaceAll('{0}', '${lines.sublist(lines.length - 2000).join('\n')}')
          : text;
      _loading = false;
    });
  }

  /// v0.16.0：按时间段复制日志（近 1 小时 / 5 小时 / 1 天 / 10 天 / 全部）。
  ///
  /// 问题反馈往往只需要"刚出问题的那几分钟"，全文复制又大又难翻——
  /// 给用户按时间圈定范围的能力。
  Future<void> _showCopyRangeSheet() async {
    final options = <(String, Duration?)>[
      (t('近 1 小时'), const Duration(hours: 1)),
      (t('近 5 小时'), const Duration(hours: 5)),
      (t('近 1 天'), const Duration(days: 1)),
      (t('近 10 天'), const Duration(days: 10)),
      (t('全部日志'), null),
    ];
    final picked = await showModalBottomSheet<(String, Duration?)>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(t('选择要复制的日志范围'),
                    style: TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600)),
              ),
            ),
            for (final (label, span) in options)
              ListTile(
                dense: true,
                leading: Icon(
                  span == null
                      ? Icons.copy_all_rounded
                      : Icons.schedule_rounded,
                  size: 18,
                ),
                title: Text(label, style: TextStyle(fontSize: 13.5)),
                onTap: () => Navigator.of(sheetContext).pop((label, span)),
              ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final (_, span) = picked;
    var text =
        span == null ? await LogFileSink.instance.readAll() : await LogFileSink.instance.readSince(span);
    // v0.16.4：日志可能有几百 KB，整段丢进剪贴板在部分系统/机型上会被
    // 静默丢弃（界面提示"已复制"，粘贴却是空的）。这里只复制**末尾**
    // 最关键的片段（近期出问题的部分），并明确告诉用户被截断了。
    const maxCopyChars = 120 * 1024;
    var truncated = false;
    if (text.length > maxCopyChars) {
      text = '${t('…（日志较长，仅复制最近部分）')}\n'
          '${text.substring(text.length - maxCopyChars)}';
      truncated = true;
    }
    var ok = true;
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (e) {
      ok = false;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(ok
            ? (truncated ? t('日志已复制（较长，仅复制最近部分）') : t('日志已复制'))
            : t('复制失败，请重试')),
        duration: const Duration(seconds: 3),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final path = LogFileSink.instance.filePath ?? t('（日志文件未初始化）');
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(AppIcons.back, size: 20),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(t('运行日志'), style: TextStyle(fontSize: 17)),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(AppIcons.refresh, size: 20),
            onPressed: _reload,
            tooltip: t('刷新'),
          ),
          IconButton(
            icon: const Icon(AppIcons.delete, size: 20),
            onPressed: () async {
              await LogFileSink.instance.clear();
              await _reload();
            },
            tooltip: t('清空日志'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.page, 4, AppSpacing.page, 20),
        children: [
          SoftCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(AppIcons.log,
                        size: 16, color: scheme.primary.withValues(alpha: 0.8)),
                    const SizedBox(width: 6),
                    Text(t('反馈方法'),
                        style: TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w600)),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  t('点下方"复制日志"选时间范围，把内容粘贴给开发者即可定位问题。日志含时间、级别（D/I/W/E）、模块与详情，不含音频内容。'),
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.6,
                    color: scheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
                const SizedBox(height: 8),
                SelectableText(
                  t('文件：{0}').replaceAll('{0}', '${path}'),
                  style: TextStyle(
                    fontSize: 9.5,
                    color: scheme.onSurface.withValues(alpha: 0.4),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _showCopyRangeSheet,
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: Text(t('复制日志'),
                            style: TextStyle(fontSize: 12.5)),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(AppRadii.chip),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  t('可以选"近 1 小时 / 5 小时 / 1 天 / 10 天 / 全部"；日志超过 10 天或总量超过 10MB 会自动删除旧日志。'),
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.5,
                    color: scheme.onSurface.withValues(alpha: 0.5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (_loading)
            const Center(child: Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(strokeWidth: 2),
            ))
          else
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: scheme.onSurface.withValues(alpha: 0.035),
                borderRadius: BorderRadius.circular(AppRadii.chip),
              ),
              child: SelectableText(
                _text.isEmpty ? t('（暂无日志）') : _text,
                style: TextStyle(
                  fontSize: 10,
                  height: 1.5,
                  fontFamily: 'monospace',
                  fontFamilyFallback: const ['Courier'],
                  color: scheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
