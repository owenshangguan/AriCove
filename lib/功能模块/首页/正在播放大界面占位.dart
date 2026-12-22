// 功能模块：正在播放大界面（占位）。
// 从首页进入的全屏正在播放界面；UI 适配阶段实现，本期只留路由与挂载点说明。

import 'package:flutter/material.dart';

import '../../共用组件/页面空壳.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 正在播放大界面（NowPlayingPageStub；空壳占位）。
class NowPlayingPageStub extends StatelessWidget {
  const NowPlayingPageStub({super.key});

  @override
  Widget build(BuildContext context) {
    // TODO(UI适配阶段)：按设计稿实现；数据一律读播放器状态层。
    return PageShell(title: t('正在播放'), showBackButton: true);
  }
}
