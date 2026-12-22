// 功能模块/设置：私有存储页的 SMB / NAS 区块（v0.18.0）。
//
// 与 WebDAV 同等待遇：填地址/共享名/账号 → 测试连接（登录并列共享根）
// → 保存到本机 → 进浏览页列目录并点播（直链走本机 SMB 串流桥）。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../共用组件/说明段落.dart';
import '../../核心层/多语言/多语言服务.dart';
import '../../核心层/工具/应用日志.dart';
import '../../数据层/取数仓库/smb仓库.dart';
import 'smb浏览页.dart';
import '../../数据层/数据模型/网络存储模型.dart';
import '../../状态层/网络存储状态/网络存储状态.dart';
import '../首页/首页界面状态.dart';
import '存储结果框.dart';

class SmbSection extends StatefulWidget {
  const SmbSection({super.key});

  @override
  State<SmbSection> createState() => _SmbSectionState();
}

class _SmbSectionState extends State<SmbSection> {
  final _hostController = TextEditingController();
  final _portController = TextEditingController(text: '445');
  final _shareController = TextEditingController();
  final _subController = TextEditingController();
  final _userController = TextEditingController();
  final _passController = TextEditingController();
  final _domainController = TextEditingController();
  bool _testing = false;
  String? _result;
  bool _ok = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    final cfg = await SmbConfig.load();
    if (!mounted) return;
    setState(() {
      _hostController.text = cfg.host;
      _portController.text = '${cfg.port}';
      _shareController.text = cfg.share;
      _subController.text = cfg.subPath;
      _userController.text = cfg.user;
      _passController.text = cfg.pass;
      _domainController.text = cfg.domain;
    });
  }

  SmbConfig _currentConfig() => SmbConfig(
        host: _hostController.text.trim(),
        port: int.tryParse(_portController.text.trim()) ?? 445,
        share: _shareController.text.trim(),
        subPath: _subController.text.trim(),
        user: _userController.text.trim(),
        pass: _passController.text,
        domain: _domainController.text.trim(),
      );

  Future<void> _save() async {
    final cfg = _currentConfig();
    if (!cfg.isConfigured) {
      setState(() {
        _ok = false;
        _result = t('请先填写服务器地址与共享名');
      });
      return;
    }
    await cfg.save();
    // v1.0.5：保存的同时在歌单页落一张快捷入口卡片，以后点卡片就能连。
    await _attachQuickCard(cfg);
    if (!mounted) return;
    // 1.0.6 修复：带 action 的 SnackBar 在 Flutter 里默认 `persist = true`
    // （见 snack_bar.dart：`persist = persist ?? action != null`），
    // duration 形同虚设 —— 于是「已保存」提示会一直挂在屏幕底部不肯走。
    // 这里显式 persist: false + 4 秒，提示自己消失；想点「去看看」来得及。
    // 销毁时也无需清理定时器：消失由 SnackBar 自己的计时器负责，页面里不留 Timer。
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(t('已保存，歌单页已生成快捷入口卡片')),
        duration: const Duration(seconds: 4),
        persist: false,
        action: SnackBarAction(label: t('去看看'), onPressed: _goLibrary),
      ));
  }

  /// 把刚保存的 SMB / NAS 配置登记成歌单页的快捷入口卡片（同地址不重复堆）。
  Future<void> _attachQuickCard(SmbConfig cfg) async {
    try {
      final container = ProviderScope.containerOf(context, listen: false);
      await container.read(networkStorageProvider.notifier).upsertByAddress(
            kind: NetworkStorageKind.smb,
            config: <String, String>{
              'host': cfg.host,
              'port': '${cfg.port}',
              'share': cfg.share,
              'sub': cfg.subPath,
              'user': cfg.user,
              'domain': cfg.domain,
            },
            password: cfg.pass,
          );
    } catch (e) {
      AppLog.w('smb', '生成快捷入口卡片失败', detail: '$e');
    }
  }

  /// 已保存提示里的「去看看」：退回主页并切到歌单屏。
  void _goLibrary() {
    final container = ProviderScope.containerOf(context, listen: false);
    Navigator.of(context).popUntil((route) => route.isFirst);
    container.read(homeUiProvider.notifier).goPage(HomeUiState.libraryIndex);
  }

  Future<void> _test() async {
    final cfg = _currentConfig();
    if (!cfg.isConfigured) {
      setState(() {
        _ok = false;
        _result = t('请先填写服务器地址与共享名');
      });
      return;
    }
    setState(() {
      _testing = true;
      _result = null;
    });
    final client = SmbClient(cfg);
    try {
      final message = await client.testConnection();
      if (!mounted) return;
      setState(() {
        _ok = true;
        _result = message;
      });
    } on PrivateStorageException catch (e) {
      if (!mounted) return;
      setState(() {
        _ok = false;
        _result = e.message;
      });
    } catch (e) {
      AppLog.w('smb', '测试连接异常', detail: '$e');
      if (!mounted) return;
      setState(() {
        _ok = false;
        _result = t('SMB 连接失败：{0}').replaceAll('{0}', '$e');
      });
    } finally {
      await client.close();
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  void dispose() {
    _hostController.dispose();
    _portController.dispose();
    _shareController.dispose();
    _subController.dispose();
    _userController.dispose();
    _passController.dispose();
    _domainController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NoteBlock(
          title: t('SMB / NAS（可用）'),
          icon: Icons.storage_rounded,
          text: t('填写 NAS 的 SMB 地址与共享名（如 music），点"测试连接"会登录并列出共享根。只读访问，账号密码只存本机，不上传。'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _hostController,
          style: const TextStyle(fontSize: 13.5),
          decoration: InputDecoration(
            labelText: t('服务器地址'),
            hintText: '192.168.1.10 或 nas.local',
            border: const OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: TextField(
                controller: _shareController,
                style: const TextStyle(fontSize: 13.5),
                decoration: InputDecoration(
                  labelText: t('共享名'),
                  hintText: 'music',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _portController,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                style: const TextStyle(fontSize: 13.5),
                decoration: InputDecoration(
                  labelText: t('端口'),
                  hintText: '445',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _subController,
          style: const TextStyle(fontSize: 13.5),
          decoration: InputDecoration(
            labelText: t('子目录（可空）'),
            hintText: '音乐/古典',
            border: const OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _userController,
                style: const TextStyle(fontSize: 13.5),
                decoration: InputDecoration(
                  labelText: t('用户名'),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _passController,
                obscureText: true,
                style: const TextStyle(fontSize: 13.5),
                decoration: InputDecoration(
                  labelText: t('密码'),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _domainController,
          style: const TextStyle(fontSize: 13.5),
          decoration: InputDecoration(
            labelText: t('域（可空）'),
            hintText: 'WORKGROUP',
            border: const OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _testing ? null : _test,
                icon: _testing
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.wifi_tethering_rounded, size: 18),
                label: Text(_testing ? t('测试中…') : t('测试连接'),
                    style: const TextStyle(fontSize: 13)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: _save,
                icon: const Icon(Icons.save_outlined, size: 18),
                label: Text(t('保存'), style: const TextStyle(fontSize: 13)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        FilledButton.tonalIcon(
          onPressed: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SmbBrowsePage()),
            );
          },
          icon: const Icon(Icons.folder_open_rounded, size: 18),
          label: Text(t('浏览共享目录（列目录 / 播放）'),
              style: const TextStyle(fontSize: 13)),
        ),
        if (_result != null) ...[
          const SizedBox(height: 12),
          StorageResultBox(message: _result!, ok: _ok),
        ],
      ],
    );
  }
}
