// 功能模块/设置：私有存储页的 Navidrome / Subsonic 区块（v0.18.0）。
//
// 填服务器地址与账号 → 测试连接（调一次 Subsonic ping）→ 保存到本机
// → 进浏览页按歌手 / 专辑 / 歌曲浏览并点播。

import 'package:flutter/material.dart';

import '../../共用组件/说明段落.dart';
import '../../核心层/多语言/多语言服务.dart';
import '../../核心层/工具/应用日志.dart';
import '../../数据层/取数仓库/navidrome仓库.dart';
import '../../数据层/取数仓库/smb仓库.dart' show PrivateStorageException;
import 'navidrome浏览页.dart';
import '存储结果框.dart';

class NavidromeSection extends StatefulWidget {
  const NavidromeSection({super.key});

  @override
  State<NavidromeSection> createState() => _NavidromeSectionState();
}

class _NavidromeSectionState extends State<NavidromeSection> {
  final _urlController = TextEditingController();
  final _userController = TextEditingController();
  final _passController = TextEditingController();
  bool _testing = false;
  String? _result;
  bool _ok = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    final cfg = await NavidromeConfig.load();
    if (!mounted) return;
    setState(() {
      _urlController.text = cfg.url;
      _userController.text = cfg.user;
      _passController.text = cfg.pass;
    });
  }

  NavidromeConfig _currentConfig() => NavidromeConfig(
        url: _urlController.text.trim(),
        user: _userController.text.trim(),
        pass: _passController.text,
      );

  Future<void> _save() async {
    final cfg = _currentConfig();
    if (!cfg.isConfigured) {
      setState(() {
        _ok = false;
        _result = t('请先填写 Navidrome 服务器地址');
      });
      return;
    }
    await cfg.save();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(t('已保存到本机'))));
  }

  Future<void> _test() async {
    final cfg = _currentConfig();
    if (!cfg.isConfigured) {
      setState(() {
        _ok = false;
        _result = t('请先填写 Navidrome 服务器地址');
      });
      return;
    }
    setState(() {
      _testing = true;
      _result = null;
    });
    final client = NavidromeClient(cfg);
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
      AppLog.w('navidrome', '测试连接异常', detail: '$e');
      if (!mounted) return;
      setState(() {
        _ok = false;
        _result = t('连接失败：{0}').replaceAll('{0}', '$e');
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  void dispose() {
    _urlController.dispose();
    _userController.dispose();
    _passController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NoteBlock(
          title: t('Navidrome（可用）'),
          icon: Icons.library_music_rounded,
          text: t('填 Navidrome（或任意 Subsonic 兼容服务）地址，如 http://192.168.1.10:4533，点"测试连接"会调一次 ping。只读访问，密码只存本机，不上传。'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _urlController,
          style: const TextStyle(fontSize: 13.5),
          decoration: InputDecoration(
            labelText: t('服务器地址'),
            hintText: 'http://192.168.1.10:4533',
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
              MaterialPageRoute<void>(
                  builder: (_) => const NavidromeBrowsePage()),
            );
          },
          icon: const Icon(Icons.queue_music_rounded, size: 18),
          label: Text(t('浏览曲库（歌手 / 专辑 / 歌曲）'),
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
