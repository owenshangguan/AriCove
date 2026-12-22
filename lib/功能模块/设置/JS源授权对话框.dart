// 功能模块/设置：JS 源授权二次确认对话框。
//
// 为什么单独成文件：
//   1. 这段风险提示属安全红线文案，任何入口（设置页开关、音源管理页引导、
//      首次导入 JS 源）都必须弹同一个对话框，避免各处文案不一致被弱化；
//   2. 对话框只做"提示 + 收集用户决定"，不改任何状态；
//      真正的状态变更由调用方交给设置状态层（SettingsController）执行，
//      符合"页面只发动作、状态层唯一持有数据"的分层纪律。
//
// 使用约定（重要）：
//   · 仅在用户**打开**开关时调用；关闭开关不需要二次确认（收紧权限应即时生效）。
//   · 返回值 true = 用户已了解风险并同意启用；false / 关闭弹窗 = 拒绝，调用方不得启用。

import 'package:flutter/material.dart';

import '../../核心层/常量/应用常量.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 展示 JS 源风险提示并收集用户决定（confirmEnableJsSource）。
///
/// 参数：
/// - [context]：调用方的 BuildContext（需在弹窗关闭后仍可用，调用方需检查 mounted）。
///
/// 返回：
/// - `true`：用户点击"我已了解风险，仍要启用"，调用方可以执行启用；
/// - `false`：用户点击取消、点遮罩关闭或返回键关闭，调用方必须保持关闭状态。
///
/// 交互约束：
/// - `barrierDismissible: true`（允许点外部关闭，但默认结果按 false 处理，即不启用）；
/// - 正文使用 [CopyrightNotices.jsSourceWarning] 常量，禁止在页面里另写一份。
Future<bool> confirmEnableJsSource(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    // 点遮罩关闭视为"未确认"，因此允许关闭但结果默认为 null → 下方按 false 处理。
    barrierDismissible: true,
    builder: (dialogContext) {
      return AlertDialog(
        // 图标只是提示语义，不参与视觉设计（UI 适配阶段统一替换样式）。
        icon: const Icon(Icons.warning_amber_rounded),
        title: Text(CopyrightNotices.jsSourceSwitchTitle),
        content: SingleChildScrollView(
          // 风险文案较长，小屏需可滚动，避免文字溢出。
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // ① 用户指定的核心风险提示（红线文案，不可删改）。
              Text(CopyrightNotices.jsSourceWarning),
              SizedBox(height: 12),
              // ② 补充说明：让用户明确"沙箱不是免死金牌"，仍须自行甄别来源。
              Text(t('提示：沙箱只能限制脚本的访问范围，无法判断脚本作者的意图；请只导入您信任来源的脚本。')),
            ],
          ),
        ),
        actions: [
          // 取消：返回 false（明确表达"不启用"，而非 null，便于调用方判断）。
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(CopyrightNotices.jsSourceCancelAction),
          ),
          // 确认：返回 true；只有这条路径才允许调用方启用开关。
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(CopyrightNotices.jsSourceConfirmAction),
          ),
        ],
      );
    },
  );

  // null（点遮罩/返回键关闭）按"未同意"处理 —— 安全默认。
  return confirmed ?? false;
}
