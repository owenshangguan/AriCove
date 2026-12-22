// 功能模块：私有存储连接页（v0.18.0：WebDAV / SMB · NAS / Navidrome 三档）。
//
// 三个协议同等待遇：填地址与账号 → "测试连接"真实发起一次请求 →
// 保存到本机（不上传）→ 进浏览页列目录 / 曲库并直接播放。
//
// 边界：只读访问；账号密码只存本机设置表。

import 'package:flutter/material.dart';

import '../../共用组件/页面空壳.dart';
import '../../核心层/多语言/多语言服务.dart';
import 'webdav连接区块.dart';
import 'smb连接区块.dart';
import 'navidrome连接区块.dart';

class PrivateStoragePage extends StatefulWidget {
  const PrivateStoragePage({super.key});

  @override
  State<PrivateStoragePage> createState() => _PrivateStoragePageState();
}

class _PrivateStoragePageState extends State<PrivateStoragePage> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    return PageShell(
      title: t('私有存储连接'),
      showBackButton: true,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<int>(
                showSelectedIcon: false,
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 12)),
                ),
                segments: [
                  ButtonSegment<int>(value: 0, label: Text(t('WebDAV'))),
                  ButtonSegment<int>(value: 1, label: Text(t('SMB / NAS'))),
                  ButtonSegment<int>(value: 2, label: Text(t('Navidrome'))),
                ],
                selected: <int>{_tab},
                onSelectionChanged: (selection) {
                  setState(() => _tab = selection.first);
                },
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              child: switch (_tab) {
                0 => const WebdavSection(),
                1 => const SmbSection(),
                _ => const NavidromeSection(),
              },
            ),
          ),
        ],
      ),
    );
  }
}
