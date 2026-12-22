// 共用组件：说明型文案的统一排版。
//
// 问题背景：设置里不少页面是"大段纯文字 + 没有任何控件"，字号跟着系统字体放大，
// 段落间距随意，文字直接压在背景上——既看不清也不好看。
// 这里给说明文字一套统一规格：12 号、1.6 行高、中性灰、统一段间距；
// 成段说明放进浅底卡片，不再裸字贴背景。

import 'package:flutter/material.dart';

import '基础卡片.dart';

/// 说明段落：可选小标题 + 正文（统一排版规格）。
class NoteBlock extends StatelessWidget {
  const NoteBlock({
    super.key,
    this.title,
    required this.text,
    this.icon,
    this.card = true,
  });

  final String? title;
  final String text;
  final IconData? icon;

  /// 是否套一层浅底卡片（大段说明建议 true，短提示可为 false）。
  final bool card;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null) ...[
          Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 15, color: scheme.primary.withValues(alpha: 0.8)),
                const SizedBox(width: 6),
              ],
              Text(
                title!,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  height: 1.4,
                  color: scheme.onSurface.withValues(alpha: 0.82),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
        ],
        Text(
          text,
          style: TextStyle(
            fontSize: 12,
            height: 1.6,
            color: scheme.onSurface.withValues(alpha: 0.55),
          ),
        ),
      ],
    );
    if (!card) return content;
    return SoftCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: content,
    );
  }
}

/// 条目式说明（统一前缀圆点、统一行距）。
class NoteBullet extends StatelessWidget {
  const NoteBullet(this.text, {super.key, this.icon});

  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: icon != null
                ? Icon(icon, size: 12, color: scheme.onSurface.withValues(alpha: 0.35))
                : Container(
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(
                      color: scheme.onSurface.withValues(alpha: 0.3),
                      shape: BoxShape.circle,
                    ),
                  ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12,
                height: 1.55,
                color: scheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
