// 功能模块：AI 助手（本期空模块占位，不实现——见规格文档第七节）。
// - 预留独立空模块和接口契约；以后通过统一接口层调用播放器控制、歌曲数据、
//   事件订阅，不直接接触底层。
// - 路由已留注册位（核心层/路由/应用路由.dart），暂不暴露入口，菜单中不显示。
// - 本期不引入大模型、联网对话相关依赖，不增加体积。
// - 以后真做时，只在空模块内填内容，主干、播放器、页面均不用改。

import 'package:flutter/material.dart';

import '../../共用组件/页面空壳.dart';
import '../../核心层/多语言/多语言服务.dart';

/// AI 助手页占位（AiAssistantPageStub；仅路由注册位可达，无任何入口暴露）。
class AiAssistantPageStub extends StatelessWidget {
  const AiAssistantPageStub({super.key});

  @override
  Widget build(BuildContext context) {
    return PageShell(title: t('AI 助手（预留）'));
  }
}

/// AI 助手能力接口契约（AiAssistantCapability）：
/// 真做时 AI 助手只通过这些抽象访问 App 能力，不直接接触状态层实现与取数仓库实现。
abstract class AiAssistantCapability {
  /// 经统一接口层订阅事件（播放开始/暂停/切歌/结束/错误/页面/设置变更）。
  /// 只订阅，不拦截、不打断主流程。
  Stream<String> subscribeEvent(String eventName);

  /// 经统一接口层调用播放器控制（受控调用）。
  Future<void> invokePlayerControl(String action, {Map<String, Object?> params});

  /// 经统一接口层读取歌曲数据（只读为主；受控写操作需校验）。
  Future<Object?> fetchSongData(String query, {Map<String, Object?> params});
}
