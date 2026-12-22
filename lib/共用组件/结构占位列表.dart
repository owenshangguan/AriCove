// 共用组件：结构占位列表（StructureNotesList）。
//
// 用途：本阶段大量二级页还是空壳，但需要让开发者一眼看到"这里将来放什么、接哪个状态/接口"。
// 用最朴素的文本列表呈现结构说明，**不做任何视觉设计**（无卡片、无圆角、无配色）。
//
// UI 适配阶段：这些占位页会被按设计稿逐页替换，届时本组件只保留给"开发者调试页"用。

import 'package:flutter/material.dart';

/// 结构占位列表（StructureNotesList）。
class StructureNotesList extends StatelessWidget {
  const StructureNotesList({
    super.key,
    required this.notes,
    this.header,
  });

  /// 结构说明条目（每条一行；建议以"·"开头，纯文本）。
  final List<String> notes;

  /// 顶部说明（可选，用于一句话交代本页职责）。
  final String? header;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        if (header != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(header!, style: Theme.of(context).textTheme.bodyMedium),
          ),
        for (final note in notes)
          ListTile(dense: true, title: Text(note)),
      ],
    );
  }
}
