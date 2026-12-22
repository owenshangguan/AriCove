// 功能模块：曲库（本地歌曲列表、分类、统一搜索框、歌单与分类入口）。
// 本阶段空壳：统一搜索框的来源勾选与结果分组数据结构已在数据层定义，
// 搜索编排结构见 数据层/取数仓库/搜索编排器.dart；本地搜索实现第二阶段做，
// 在线源实现占位。UI 样式（卡片、按钮）UI 适配阶段填。

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../共用组件/页面空壳.dart';
import '../../核心层/常量/应用常量.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 曲库壳（LibraryPageShell；空壳占位）。
class LibraryPageShell extends StatelessWidget {
  const LibraryPageShell({super.key});

  @override
  Widget build(BuildContext context) {
    // TODO(第二阶段)：本地歌曲列表打通（读 songListProvider，配 FourStateView）。
    //   扫描时只记录扩展名/格式，不用白名单过滤文件；
    //   展示与播放前用 FormatRouter（数据层/格式分流/格式分流器.dart）判断可播性，
    //   不可播的条目置灰并显示 decision.message，禁止直接崩溃。
    // TODO(UI适配阶段)：统一搜索框 UI——
    //   来源勾选："本地""已导入音源"两个可勾选来源，可单选、可同选；
    //   结果分区：本地区块与在线区块分开，不混排；每条结果带来源标记；
    //   无可用在线源时提示先导入（设置 → 音源管理）。
    return PageShell(
      title: t('曲库'),
      body: ListView(
        children: [
          ListTile(
            title: Text(t('本地歌曲（结构位）')),
            subtitle: Text(t('扫描 → 存库 → 列表，四态：加载中 / 成功 / 出错 / 空')),
          ),
          ListTile(
            title: Text(t('歌单与分类')),
            subtitle: Text(t('歌单 / 收藏 / 评分 / 标签 / 按歌手·专辑·文件夹·风格·年份分组')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(
              '${RoutePaths.library}/${RoutePaths.libraryPlaylistsSub}',
            ),
          ),
        ],
      ),
    );
  }
}
