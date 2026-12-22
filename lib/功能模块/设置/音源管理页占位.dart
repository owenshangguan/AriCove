// 功能模块：音源管理（本轮从纯文字占位改为真实可操作）。
//
// 版权红线：不提供任何源地址推荐；源内容合法性由用户自行负责。
// 本页只做"配置管理"：导入（名称/地址/类型/格式）、启用停用、排序、删除，
// 全部落盘持久化。**不承诺能取流**——真正的解析与联网取流属于音源解析模块，
// 页面里如实标注这一点，不写"已接入"的假话。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/说明段落.dart';
import '../../核心层/常量/应用常量.dart';
import '../../共用组件/页面空壳.dart';
import '../../数据层/数据模型/音源配置模型.dart';
import '../../数据层/取数仓库/在线音源搜索.dart';
import '../../数据层/取数仓库/系统选择器.dart';
import '../../数据层/取数仓库/源配置文本解析.dart';
import '../../数据层/取数仓库/音源导入服务.dart';
import '../../状态层/设置状态/设置状态.dart';
import '../../核心层/多语言/多语言服务.dart';

class SourceManagePageStub extends ConsumerWidget {
  const SourceManagePageStub({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final sources = settings.sourceConfigs;

    return PageShell(
      title: t('音源管理'),
      showBackButton: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          NoteBlock(
            title: t('只放你自己授权的源'),
            icon: Icons.gavel_rounded,
            // 版权红线文案必须原样保留（测试与合规都以此为准）。
            text: t('{0}应用不内置任何源、不提供搜索源；导入的配置只存在本机。').replaceAll('{0}', '${CopyrightNotices.sourceManage}\n\n'),
          ),
          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _showImportDialog(context, ref),
                  icon: const Icon(Icons.add_link_rounded, size: 18),
                  label: Text(t('导入音源'), style: TextStyle(fontSize: 13)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _showImportDialog(context, ref, initialMode: _ImportMode.file),
                  icon: const Icon(Icons.extension_rounded, size: 18),
                  label: Text(t('导入插件'), style: TextStyle(fontSize: 13)),
                ),
              ),
            ],
          ),
          Text(
            t('支持在线地址、本地文件、直接粘贴三种方式；JSON / YAML / TOML / JS 都会自动识别（解析结果会显示识别到的字段）。配置只存在本机；实际取流需该源自身接口可用。JS 源还须先在「设置 → 启用 JS 源」打开全局开关。'),
            style: TextStyle(
              fontSize: 11,
              height: 1.5,
              color: scheme.onSurface.withValues(alpha: 0.42),
            ),
          ),
          const SizedBox(height: 18),

          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              t('已导入（{0}）').replaceAll('{0}', '${sources.length}'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface.withValues(alpha: 0.45),
              ),
            ),
          ),

          if (sources.isEmpty)
            NoteBlock(
              card: false,
              text: t('还没有音源。点"导入音源"填写名称与地址；没有源也不影响本地音乐播放。'),
            )
          else
            for (var i = 0; i < sources.length; i++)
              _SourceRow(
                source: sources[i],
                isFirst: i == 0,
                isLast: i == sources.length - 1,
                onToggle: (v) => notifier.toggleSource(sources[i].sourceId, v),
                onUp: () => notifier.reorderSource(sources[i].sourceId, i - 1),
                onDown: () => notifier.reorderSource(sources[i].sourceId, i + 1),
                onDelete: () => notifier.removeSource(sources[i].sourceId),
              ),
        ],
      ),
    );
  }

  /// 导入音源（v0.9.5：在线 / 本地 / 粘贴 三种方式，JSON/YAML/TOML 自动解析）。
  Future<void> _showImportDialog(BuildContext context, WidgetRef ref, {_ImportMode initialMode = _ImportMode.url}) async {
    final result = await showModalBottomSheet<SourceImportResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _SourceImportSheet(initialMode: initialMode),
    );
    if (result == null) return;

    if (!result.ok) {
      if (!context.mounted) return;
      _toast(context, result.error ?? t('导入失败'));
      return;
    }
    final contract = result.contract!;
    final existing = ref.read(settingsProvider).sourceConfigs;
    if (existing.any((s) => s.sourceUrl == contract.sourceUrl)) {
      if (!context.mounted) return;
      _toast(context, t('这个地址已经在列表里了，不用重复导入'));
      return;
    }
    final imported =
        await ref.read(settingsProvider.notifier).importSource(contract);
    if (!context.mounted) return;

    // 导入即探活（用户要求："音源导入之后 自动检测一下它能不能用"）。
    // 这一步会真的发一次请求，结果直接决定用户看到的是"可用"还是"连不上"。
    _toast(context, t('正在检测「{0}」是否可用…').replaceAll('{0}', '${contract.sourceName}'));
    final probe = await OnlineSourceSearchService.probe(imported);
    if (!context.mounted) return;

    final ok = probe.ok;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Row(
          children: [
            Icon(
              ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
              size: 20,
              color: ok
                  ? const Color(0xFF2E7D32)
                  : Theme.of(dialogContext).colorScheme.error,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                ok ? t('音源可用') : t('音源已导入，但暂时搜不到'),
                style: const TextStyle(fontSize: 16),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('「${contract.sourceName}」· ${contract.format.name.toUpperCase()}',
                  style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 10),
              Text(probe.message,
                  style: const TextStyle(fontSize: 12.5, height: 1.6)),
              const SizedBox(height: 12),
              if (contract.kind == SourceKind.jsSandbox)
                Text(
                  t('JS 源在独立沙箱里运行：脚本只能发网络请求，碰不到你的文件、相册和通讯录。沙箱崩溃或超时只影响这一个源，不会影响播放。'),
                  style: TextStyle(fontSize: 11.5, height: 1.6),
                )
              else
                Text(
                  t('静态配置源只按配置里的接口地址发请求，不执行任何代码。'),
                  style: TextStyle(fontSize: 11.5, height: 1.6),
                ),
              const SizedBox(height: 10),
              Text(
                ok
                    ? t('下一步：在列表里打开这个源的开关，然后回首页搜索框勾上「搜音源」就能搜歌了。')
                    : t('如果一直连不上：确认手机能访问该地址（换个网络试试）、确认这个源没有过期。需要签名的接口本版无法直接搜索。'),
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.6,
                  color: Theme.of(dialogContext)
                      .colorScheme
                      .onSurface
                      .withValues(alpha: 0.7),
                ),
              ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () async {
              Navigator.of(dialogContext).pop();
              // 探测通过就直接帮用户打开开关：少一步操作，少一次"导入了却没用"。
              if (ok) {
                await ref
                    .read(settingsProvider.notifier)
                    .toggleSource(imported.sourceId, true);
              }
            },
            child: Text(ok ? t('启用并开始使用') : t('知道了')),
          ),
        ],
      ),
    );
  }

  void _toast(BuildContext context, String text) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    required this.source,
    required this.isFirst,
    required this.isLast,
    required this.onToggle,
    required this.onUp,
    required this.onDown,
    required this.onDelete,
  });

  final AudioSourceConfig source;
  final bool isFirst;
  final bool isLast;
  final ValueChanged<bool> onToggle;
  final VoidCallback onUp;
  final VoidCallback onDown;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = source.status == SourceStatus.enabled;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.onSurface.withValues(alpha: 0.05)),
      ),
      child: Row(
        children: [
          Icon(
            source.isJsSandbox
                ? Icons.code_rounded
                : Icons.cloud_queue_rounded,
            size: 19,
            color: enabled
                ? scheme.primary
                : scheme.onSurface.withValues(alpha: 0.35),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        source.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w500),
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (source.isJsSandbox)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text('JS',
                            style: TextStyle(
                                fontSize: 9, color: scheme.primary)),
                      ),
                  ],
                ),
                Text(
                  source.sourceUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: scheme.onSurface.withValues(alpha: 0.4),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.keyboard_arrow_up_rounded,
                size: 20,
                color: isFirst
                    ? scheme.onSurface.withValues(alpha: 0.15)
                    : scheme.onSurface.withValues(alpha: 0.5)),
            onPressed: isFirst ? null : onUp,
            tooltip: t('上移'),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.keyboard_arrow_down_rounded,
                size: 20,
                color: isLast
                    ? scheme.onSurface.withValues(alpha: 0.15)
                    : scheme.onSurface.withValues(alpha: 0.5)),
            onPressed: isLast ? null : onDown,
            tooltip: t('下移'),
          ),
          Switch(
            value: enabled,
            onChanged: onToggle,
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.delete_outline_rounded,
                size: 19, color: scheme.onSurface.withValues(alpha: 0.4)),
            onPressed: onDelete,
            tooltip: t('删除'),
          ),
        ],
      ),
    );
  }
}


/// 音源导入面板（在线 / 本地 / 粘贴，三选一）。
class _SourceImportSheet extends StatefulWidget {
  const _SourceImportSheet({this.initialMode = _ImportMode.url});

  final _ImportMode initialMode;

  @override
  State<_SourceImportSheet> createState() => _SourceImportSheetState();
}

enum _ImportMode { url, file, paste }

class _SourceImportSheetState extends State<_SourceImportSheet> {
  late _ImportMode _mode = widget.initialMode;
  final TextEditingController _name = TextEditingController();
  final TextEditingController _url = TextEditingController();
  final TextEditingController _paste = TextEditingController();
  String? _pickedPath;
  String? _pickedName;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _paste.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(
        left: 18,
        right: 18,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(t('导入音源'),
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(
              t('只导入你自己拥有授权的源；配置只存在本机，不上传。'),
              style: TextStyle(
                  fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.45)),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _ModeChip(
                  label: t('在线地址'),
                  selected: _mode == _ImportMode.url,
                  onTap: () => setState(() => _mode = _ImportMode.url),
                ),
                const SizedBox(width: 8),
                _ModeChip(
                  label: t('本地文件'),
                  selected: _mode == _ImportMode.file,
                  onTap: () => setState(() => _mode = _ImportMode.file),
                ),
                const SizedBox(width: 8),
                _ModeChip(
                  label: t('粘贴内容'),
                  selected: _mode == _ImportMode.paste,
                  onTap: () => setState(() => _mode = _ImportMode.paste),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              style: const TextStyle(fontSize: 13.5),
              decoration: InputDecoration(
                labelText: t('显示名称（可留空，自动从配置里取）'),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            if (_mode == _ImportMode.url)
              TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                style: const TextStyle(fontSize: 13.5),
                decoration: InputDecoration(
                  labelText: t('配置地址'),
                  hintText: t('https://…/source.json（也支持 .yaml / .toml / .js）'),
                  isDense: true,
                ),
              ),
            if (_mode == _ImportMode.file) ...[
              OutlinedButton.icon(
                onPressed: _pickFile,
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                label: Text(
                  _pickedName == null ? t('选择配置文件') : t('已选：{0}').replaceAll('{0}', '${_pickedName}'),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              const SizedBox(height: 4),
              Text(t('支持 .json / .yaml / .yml / .toml / .js'),
                  style: TextStyle(
                      fontSize: 10, color: scheme.onSurface.withValues(alpha: 0.45))),
            ],
            if (_mode == _ImportMode.paste)
              TextField(
                controller: _paste,
                maxLines: 7,
                minLines: 5,
                style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                decoration: InputDecoration(
                  labelText: t('粘贴配置内容'),
                  hintText: t('{\n  "name": "我的源",\n  "baseUrl": "https://…"\n}'),
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: TextStyle(fontSize: 11.5, color: scheme.error),
              ),
            ],
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _busy ? null : _submit,
                child: Text(_busy ? t('正在解析…') : t('解析并导入'),
                    style: const TextStyle(fontSize: 13.5)),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              t('导入后默认「停用」，确认无误再打开开关；解析失败会直接告诉你哪一步不对。'),
              style: TextStyle(
                  fontSize: 10, color: scheme.onSurface.withValues(alpha: 0.42)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickFile() async {
    final picked = await SystemPicker.pickConfig();
    if (!mounted) return;
    if (!picked.ok) {
      setState(() => _error = picked.error);
      return;
    }
    setState(() {
      _pickedPath = picked.path;
      _pickedName = picked.path!.split('/').last;
      _error = null;
    });
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    SourceImportResult result;
    switch (_mode) {
      case _ImportMode.url:
        result = await SourceImportService.fromUrl(
          url: _url.text.trim(),
          fallbackName: _name.text.trim(),
        );
        break;
      case _ImportMode.file:
        final path = _pickedPath;
        if (path == null) {
          setState(() {
            _busy = false;
            _error = t('还没选配置文件');
          });
          return;
        }
        result = await SourceImportService.fromFile(
          path,
          fallbackName: _name.text.trim(),
        );
        break;
      case _ImportMode.paste:
        final text = _paste.text;
        final format = detectSourceFormat(text);
        result = SourceImportService.fromText(
          text: text,
          format: format,
          origin: ImportOrigin.remoteUrl,
          fallbackName: _name.text.trim(),
        );
        break;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (!result.ok) {
      setState(() => _error = result.error);
      return;
    }
    Navigator.pop(context, result);
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({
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
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.16)
              : scheme.onSurface.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? scheme.primary.withValues(alpha: 0.45)
                : scheme.onSurface.withValues(alpha: 0.08),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: selected ? scheme.primary : scheme.onSurface.withValues(alpha: 0.7),
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}
