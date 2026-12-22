// 功能模块/设置：私有存储页的 WebDAV 区块（v0.18.0 从旧页拆出）。
//
// 行为与旧版一致：填地址/账号 → "测试连接"真发一次 PROPFIND → 保存到本机
// → "浏览服务器文件"进 webdav览页。密码只存本机、不上传。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/说明段落.dart';
import '../../核心层/多语言/多语言服务.dart';
import '../../核心层/工具/应用日志.dart';
import '存储结果框.dart';
import 'webdav浏览页.dart';
import '../../数据层/取数仓库/webdav仓库.dart';
import '../../数据层/数据模型/网络存储模型.dart';
import '../../状态层/网络存储状态/网络存储状态.dart';
import '../首页/首页界面状态.dart';

class WebdavSection extends StatefulWidget {
  const WebdavSection({super.key});

  @override
  State<WebdavSection> createState() => _WebdavSectionState();
}

class _WebdavSectionState extends State<WebdavSection> {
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
    try {
      // v1.0.5：密码可能已迁到系统密钥库，统一走 WebdavConfig.load() 取。
      final cfg = await WebdavConfig.load();
      if (!mounted) return;
      setState(() {
        _urlController.text = cfg.url;
        _userController.text = cfg.user;
        _passController.text = cfg.pass;
      });
    } catch (e) {
      AppLog.w('webdav', '读取配置失败', detail: '$e');
    }
  }

  Future<void> _save() async {
    final cfg = WebdavConfig(
      url: _urlController.text.trim(),
      user: _userController.text.trim(),
      pass: _passController.text,
    );
    if (!cfg.isConfigured) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(t('请先填写 WebDAV 地址'))));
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

  /// 把刚保存的 WebDAV 配置登记成歌单页的快捷入口卡片（同地址不重复堆）。
  Future<void> _attachQuickCard(WebdavConfig cfg) async {
    try {
      final container = ProviderScope.containerOf(context, listen: false);
      await container.read(networkStorageProvider.notifier).upsertByAddress(
            kind: NetworkStorageKind.webdav,
            config: <String, String>{
              'url': cfg.url.trim(),
              'user': cfg.user,
            },
            password: cfg.pass,
          );
    } catch (e) {
      AppLog.w('webdav', '生成快捷入口卡片失败', detail: '$e');
    }
  }

  /// 已保存提示里的「去看看」：退回主页并切到歌单屏。
  void _goLibrary() {
    final container = ProviderScope.containerOf(context, listen: false);
    Navigator.of(context).popUntil((route) => route.isFirst);
    container.read(homeUiProvider.notifier).goPage(HomeUiState.libraryIndex);
  }

  Future<void> _test() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      setState(() {
        _result = t('请先填写 WebDAV 地址');
        _ok = false;
      });
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      setState(() {
        _result = t('地址需以 http:// 或 https:// 开头');
        _ok = false;
      });
      return;
    }
    setState(() {
      _testing = true;
      _result = null;
    });
    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
      final request = await client.openUrl('PROPFIND', uri);
      request.headers.set('Depth', '0');
      final user = _userController.text.trim();
      if (user.isNotEmpty) {
        final token = base64Encode(utf8.encode('$user:${_passController.text}'));
        request.headers.set('Authorization', 'Basic $token');
      }
      final response = await request.close().timeout(const Duration(seconds: 10));
      final code = response.statusCode;
      final ok = code == 207 || code == 200 || code == 301 || code == 302;
      if (mounted) {
        setState(() {
          _ok = ok;
          _result = ok
              ? t('连接成功（HTTP {0}）：服务器接受 WebDAV 请求')
                  .replaceAll('{0}', '$code')
              : t('连接失败：HTTP {0}{1}')
                  .replaceAll('{0}', '$code')
                  .replaceAll('{1}',
                      code == 401 ? t('（账号或密码不对）') : '');
        });
      }
      await response.drain<void>();
    } on SocketException catch (e) {
      if (mounted) {
        setState(() {
          _ok = false;
          _result = t('连接失败：无法访问该地址（{0}）').replaceAll('{0}', '${e.message}');
        });
      }
    } on TimeoutException {
      if (mounted) {
        setState(() {
          _ok = false;
          _result = t('连接超时：服务器无响应');
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _ok = false;
          _result = t('连接失败：{0}').replaceAll('{0}', '$e');
        });
      }
    } finally {
      client?.close(force: true);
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
          title: t('WebDAV（可用）'),
          icon: Icons.dns_outlined,
          text: t('填写你自己 NAS / 网盘的 WebDAV 地址，点"测试连接"会发起一次 PROPFIND 请求。账号密码只存在本机，不上传。'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _urlController,
          style: const TextStyle(fontSize: 13.5),
          decoration: InputDecoration(
            labelText: t('WebDAV 地址'),
            hintText: 'https://example.com/dav/music',
            border: const OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _userController,
          style: const TextStyle(fontSize: 13.5),
          decoration: InputDecoration(
            labelText: t('用户名（可空）'),
            border: const OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _passController,
          obscureText: true,
          style: const TextStyle(fontSize: 13.5),
          decoration: InputDecoration(
            labelText: t('密码（可空）'),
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
              MaterialPageRoute<void>(builder: (_) => WebdavBrowsePage()),
            );
          },
          icon: const Icon(Icons.folder_open_rounded, size: 18),
          label: Text(t('浏览服务器文件（列目录 / 播放）'),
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
