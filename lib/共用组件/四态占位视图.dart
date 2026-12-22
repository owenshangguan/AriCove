// 共用组件：四态占位视图（FourStateView）。
// 所有异步加载统一处理四种状态：正在加载、成功拿到数据、出错、没有数据。
// 网络和数据库出错必须向上抛出并在页面提示，禁止空抓错、不提示。
// 本阶段只定结构与最简默认渲染，不做视觉样式。

import 'package:flutter/material.dart';
import '../核心层/多语言/多语言服务.dart';

/// 四态占位视图：按状态渲染默认提示；"成功"态由调用方注入内容组件。
class FourStateView extends StatelessWidget {
  const FourStateView({
    super.key,
    required this.loading,
    required this.error,
    required this.empty,
    this.errorMessage,
    this.content,
  });

  /// 正在加载
  final bool loading;

  /// 出错
  final bool error;

  /// 没有数据
  final bool empty;

  /// 出错提示文案（必须展示，不得吞错）。
  final String? errorMessage;

  /// 成功态内容组件。
  final Widget? content;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (error) {
      return Center(child: Text(errorMessage ?? t('加载出错')));
    }
    if (empty) {
      return Center(child: Text(t('暂无数据')));
    }
    return content ?? const SizedBox.shrink();
  }
}
