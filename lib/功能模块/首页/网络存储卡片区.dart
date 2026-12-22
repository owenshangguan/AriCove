// =============================================================================
// 📄 网络存储卡片区.dart
// =============================================================================
// 所属层级：功能模块 / 首页（歌单页左一屏）
// 职责：把 WebDAV / SMB / NAS 的「快捷入口卡片」排在歌单页。
//   · 卡片显示：自定义名称 + 类型 + 脱敏地址 + 上次连接状态；
//   · 点卡片 = 用已存凭据直接连（密码从 keystore 取，不重输地址）；
//   · 长按 / 菜单 = 改名、改地址、删除（删除二次确认）。
// 视觉：沿用歌单页现有的 SoftCard / SectionHeader / 设计令牌，不另造新样式。
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/动效反馈.dart';
import '../../共用组件/设计令牌.dart';
import '../../核心层/多语言/多语言服务.dart';
import '../../数据层/数据模型/网络存储模型.dart';
import '../../状态层/网络存储状态/网络存储状态.dart';
import '../../状态层/私有存储状态/smb浏览状态.dart';
import '../../状态层/webdav状态/webdav浏览状态.dart';
import '../设置/smb浏览页.dart';
import '../设置/webdav浏览页.dart';

/// 歌单页里的「网络存储」卡片区。
class NetworkStorageSection extends ConsumerWidget {
  const NetworkStorageSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(networkStorageProvider);
    // 首次读取很快，但也不要在读之前闪一下"空空如也"。
    if (state.loading && state.entries.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          title: t('网络存储'),
          actionText: t('添加快捷入口'),
          onAction: () => _addStorage(context, ref),
        ),
        if (state.entries.isEmpty)
          _EmptyStorageCard(onTap: () => _addStorage(context, ref))
        else
          LayoutBuilder(
            builder: (gridContext, constraints) {
              final cols = (constraints.maxWidth / 280).floor().clamp(1, 3);
              final width =
                  (constraints.maxWidth - (cols - 1) * AppSpacing.gap) / cols;
              return Wrap(
                spacing: AppSpacing.gap,
                runSpacing: AppSpacing.gap,
                children: [
                  for (var i = 0; i < state.entries.length; i++)
                    SizedBox(
                      width: width,
                      child: StaggerIn(
                        index: i,
                        child: _StorageEntryCard(
                          entry: state.entries[i],
                          busy: state.busyId == state.entries[i].id,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        const SizedBox(height: 18),
      ],
    );
  }
}

/// 空态：没有快捷入口时的那一行提示（也是添加入口）。
class _EmptyStorageCard extends StatelessWidget {
  const _EmptyStorageCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SoftCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        onTap: onTap,
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: scheme.secondaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.cloud_queue_rounded,
                  size: 20, color: scheme.onSecondaryContainer),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t('还没有网络存储入口'),
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    t('在 WebDAV / SMB 弹窗里点保存，或在这里手动添加'),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurface.withValues(alpha: 0.55),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Icon(AppIcons.chevronRight,
                size: 18, color: scheme.onSurface.withValues(alpha: 0.35)),
          ],
        ),
      ),
    );
  }
}

/// 一张快捷入口卡片。
class _StorageEntryCard extends ConsumerWidget {
  const _StorageEntryCard({required this.entry, required this.busy});

  final NetworkStorageEntry entry;
  final bool busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final dot = _statusColor(scheme, entry.status);
    final host = entry.displayHost;
    final user = entry.maskedUser;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SoftCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        onTap: busy ? null : () => _connect(context, ref, entry),
        onLongPress: () => _editStorage(context, ref, entry),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(_iconOf(entry.kind),
                  size: 20, color: scheme.primary),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      _KindBadge(kind: entry.kind),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          host.isEmpty ? t('地址未填写') : host,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: scheme.onSurface.withValues(alpha: 0.55),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration:
                            BoxDecoration(color: dot, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          busy
                              ? t('正在连接…')
                              : t(entry.status.labelKey),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: scheme.onSurface.withValues(alpha: 0.5),
                          ),
                        ),
                      ),
                      if (user.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            user,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: scheme.onSurface.withValues(alpha: 0.4),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            if (busy)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6),
                child: SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              PopupMenuButton<String>(
                icon: Icon(AppIcons.more,
                    size: 18, color: scheme.onSurface.withValues(alpha: 0.45)),
                onSelected: (value) => _menuAction(context, ref, entry, value),
                itemBuilder: (menuContext) => [
                  PopupMenuItem(value: 'rename', child: Text(t('重命名'))),
                  PopupMenuItem(value: 'edit', child: Text(t('编辑地址'))),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(t('删除入口'),
                        style: TextStyle(color: scheme.error)),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// 类型小标签。
class _KindBadge extends StatelessWidget {
  const _KindBadge({required this.kind});

  final NetworkStorageKind kind;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        kind.label,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          color: scheme.primary,
        ),
      ),
    );
  }
}

// ── 动作 ──

Future<void> _connect(
    BuildContext context, WidgetRef ref, NetworkStorageEntry entry) async {
  final status = await ref.read(networkStorageProvider.notifier).connect(entry.id);
  if (!context.mounted) return;
  if (status == NetworkStorageStatus.ok) {
    if (entry.kind.isSmbLike) {
      // 配置已激活：重建浏览状态，进去就从共享根重新列目录。
      ref.invalidate(smbBrowseProvider);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const SmbBrowsePage()),
      );
    } else {
      ref.invalidate(webdavBrowseProvider);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const WebdavBrowsePage()),
      );
    }
    // 从浏览页回来后刷新一下状态（列目录失败也会反映在上面）。
    await ref.read(networkStorageProvider.notifier).load();
    return;
  }
  final String message;
  switch (status) {
    case NetworkStorageStatus.authFailed:
      message = t('认证失败：账号或密码不对，长按卡片可改密码');
      break;
    case NetworkStorageStatus.unreachable:
      message = t('网络不可达：检查地址与 Wi-Fi 是否同一局域网');
      break;
    case NetworkStorageStatus.pathMissing:
      message = t('路径不存在：地址能通，但目录或共享名不对');
      break;
    default:
      message = t('连接失败');
  }
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(message),
        duration: const Duration(seconds: 4)));
}

Future<void> _menuAction(BuildContext context, WidgetRef ref,
    NetworkStorageEntry entry, String value) async {
  switch (value) {
    case 'rename':
      final name = await _askText(
        context,
        title: t('重命名'),
        label: t('名称'),
        initial: entry.displayName,
        hint: t('例如：客厅 NAS'),
      );
      if (name == null || name.trim().isEmpty) return;
      await ref.read(networkStorageProvider.notifier).rename(entry.id, name);
      break;
    case 'edit':
      await _editStorage(context, ref, entry);
      break;
    case 'delete':
      final ok = await _confirmDelete(context, entry);
      if (ok != true) return;
      await ref.read(networkStorageProvider.notifier).remove(entry.id);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(
            content: Text(t('已删除入口「{0}」')
                .replaceAll('{0}', entry.displayName))));
      break;
  }
}

/// 删除二次确认（提醒密码也会一并清掉）。
Future<bool?> _confirmDelete(
    BuildContext context, NetworkStorageEntry entry) {
  return showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(t('删除存储入口')),
      content: Text(
        t('确定删除「{0}」吗？本机保存的密码也会一并清除，下次要连需重新填地址。')
            .replaceAll('{0}', entry.displayName),
        style: const TextStyle(fontSize: 13, height: 1.4),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(t('取消')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(t('删除'), style: TextStyle(color: Theme.of(dialogContext).colorScheme.error)),
        ),
      ],
    ),
  );
}

Future<void> _addStorage(BuildContext context, WidgetRef ref) async {
  final kind = await showModalBottomSheet<NetworkStorageKind>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          ListTile(
            leading: Icon(_iconOf(NetworkStorageKind.webdav)),
            title: Text(t('WebDAV')),
            subtitle: Text(t('网页式文件服务，适合坚果云 / 自建 NAS')),
            onTap: () => Navigator.pop(sheetContext, NetworkStorageKind.webdav),
          ),
          ListTile(
            leading: Icon(_iconOf(NetworkStorageKind.smb)),
            title: Text(t('SMB')),
            subtitle: Text(t('局域网共享文件夹')),
            onTap: () => Navigator.pop(sheetContext, NetworkStorageKind.smb),
          ),
          ListTile(
            leading: Icon(_iconOf(NetworkStorageKind.nas)),
            title: Text(t('NAS')),
            subtitle: Text(t('群晖 / 威联通这类 NAS 共享')),
            onTap: () => Navigator.pop(sheetContext, NetworkStorageKind.nas),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (kind == null || !context.mounted) return;
  await _openEditor(context, ref, kind: kind);
}

Future<void> _editStorage(
    BuildContext context, WidgetRef ref, NetworkStorageEntry entry) {
  return _openEditor(context, ref, kind: entry.kind, entry: entry);
}

Future<void> _openEditor(
  BuildContext context,
  WidgetRef ref, {
  required NetworkStorageKind kind,
  NetworkStorageEntry? entry,
}) async {
  final result = await showDialog<_EditorResult>(
    context: context,
    builder: (dialogContext) => _StorageEditorDialog(kind: kind, entry: entry),
  );
  if (result == null || !context.mounted) return;
  final notifier = ref.read(networkStorageProvider.notifier);
  if (entry == null) {
    await notifier.addEntry(
      kind: kind,
      config: result.config,
      password: result.password,
      name: result.name,
    );
  } else {
    await notifier.updateEntry(
      entry.id,
      name: result.name,
      config: result.config,
      password: result.password,
    );
  }
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(t('已保存快捷入口'))));
}

Future<String?> _askText(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
  String hint = '',
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: InputDecoration(labelText: label, hintText: hint),
        onSubmitted: (v) => Navigator.pop(dialogContext, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(t('取消')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, controller.text),
          child: Text(t('确定')),
        ),
      ],
    ),
  ).whenComplete(controller.dispose);
}

// ── 编辑器弹窗（添加 / 改地址共用） ──

class _EditorResult {
  _EditorResult({required this.name, required this.config, this.password});

  final String name;
  final Map<String, String> config;
  final String? password;
}

class _StorageEditorDialog extends StatefulWidget {
  const _StorageEditorDialog({required this.kind, this.entry});

  final NetworkStorageKind kind;
  final NetworkStorageEntry? entry;

  @override
  State<_StorageEditorDialog> createState() => _StorageEditorDialogState();
}

class _StorageEditorDialogState extends State<_StorageEditorDialog> {
  late final TextEditingController _name;
  late final TextEditingController _url;
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _share;
  late final TextEditingController _sub;
  late final TextEditingController _user;
  late final TextEditingController _pass;
  String? _error;

  bool get _isWebdav => widget.kind == NetworkStorageKind.webdav;

  @override
  void initState() {
    super.initState();
    final cfg = widget.entry?.config ?? const <String, String>{};
    _name = TextEditingController(text: widget.entry?.name ?? '');
    _url = TextEditingController(text: cfg['url'] ?? '');
    _host = TextEditingController(text: cfg['host'] ?? '');
    _port = TextEditingController(text: cfg['port'] ?? '445');
    _share = TextEditingController(text: cfg['share'] ?? '');
    _sub = TextEditingController(text: cfg['sub'] ?? '');
    _user = TextEditingController(text: cfg['user'] ?? '');
    _pass = TextEditingController();
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _host.dispose();
    _port.dispose();
    _share.dispose();
    _sub.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (_isWebdav) {
      var url = _url.text.trim();
      if (url.isEmpty) {
        setState(() => _error = t('请填写 WebDAV 地址（以 http:// 或 https:// 开头）'));
        return;
      }
      if (!url.startsWith('http://') && !url.startsWith('https://')) {
        url = 'http://$url';
      }
      Navigator.pop(
        context,
        _EditorResult(
          name: name,
          config: <String, String>{
            'url': url,
            'user': _user.text.trim(),
          },
          password: _pass.text,
        ),
      );
      return;
    }
    final host = _host.text.trim();
    if (host.isEmpty) {
      setState(() => _error = t('请填写服务器地址'));
      return;
    }
    if (_share.text.trim().isEmpty) {
      setState(() => _error = t('请填写共享名'));
      return;
    }
    Navigator.pop(
      context,
      _EditorResult(
        name: name,
        config: <String, String>{
          'host': host,
          'port': _port.text.trim().isEmpty ? '445' : _port.text.trim(),
          'share': _share.text.trim(),
          'sub': _sub.text.trim(),
          'user': _user.text.trim(),
        },
        password: _pass.text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final editing = widget.entry != null;
    return AlertDialog(
      title: Text(editing
          ? t('编辑 {0} 入口').replaceAll('{0}', widget.kind.label)
          : t('添加 {0} 入口').replaceAll('{0}', widget.kind.label)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _name,
              decoration: InputDecoration(
                labelText: t('名称（可留空，自动取地址）'),
              ),
            ),
            const SizedBox(height: 6),
            if (_isWebdav)
              TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'URL',
                  hintText: 'http://192.168.1.10:8090/',
                ),
              )
            else ...[
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _host,
                      decoration: const InputDecoration(
                        labelText: 'Host',
                        hintText: '192.168.1.10',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 76,
                    child: TextField(
                      controller: _port,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Port'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _share,
                decoration: InputDecoration(
                  labelText: t('共享名'),
                  hintText: 'music',
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _sub,
                decoration: InputDecoration(
                  labelText: t('子目录（可选）'),
                ),
              ),
              const SizedBox(height: 6),
            ],
            TextField(
              controller: _user,
              decoration: InputDecoration(labelText: t('用户名（可选）')),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _pass,
              obscureText: true,
              decoration: InputDecoration(
                labelText: editing ? t('密码（留空则不修改）') : t('密码（可选）'),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              t('密码保存在系统密钥库里，不写进普通设置文件。'),
              style: TextStyle(
                fontSize: 11,
                color: scheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!,
                  style: TextStyle(fontSize: 11.5, color: scheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消')),
        ),
        TextButton(onPressed: _submit, child: Text(t('保存'))),
      ],
    );
  }
}

// ── 小工具 ──

IconData _iconOf(NetworkStorageKind kind) {
  switch (kind) {
    case NetworkStorageKind.webdav:
      return Icons.cloud_outlined;
    case NetworkStorageKind.smb:
      return Icons.folder_shared_outlined;
    case NetworkStorageKind.nas:
      return Icons.dns_outlined;
  }
}

Color _statusColor(ColorScheme scheme, NetworkStorageStatus status) {
  switch (status) {
    case NetworkStorageStatus.ok:
      return const Color(0xFF3FA96B);
    case NetworkStorageStatus.authFailed:
    case NetworkStorageStatus.pathMissing:
      return scheme.error;
    case NetworkStorageStatus.unreachable:
      return const Color(0xFFE08A2B);
    case NetworkStorageStatus.unknown:
      return scheme.onSurface.withValues(alpha: 0.28);
  }
}
