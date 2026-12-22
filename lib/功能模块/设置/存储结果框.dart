// 功能模块/设置：私有存储页共用的“测试结果”提示框（v0.18.0）。
//
// 为什么单独拆：WebDAV / SMB / Navidrome 三个区块的结果样式要一致，
// 颜色跟随主题（成功用绿色、失败用 surface 中性色 + error 图标）。

import 'package:flutter/material.dart';

class StorageResultBox extends StatelessWidget {
  const StorageResultBox({super.key, required this.message, required this.ok});

  final String message;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = ok ? Colors.green : scheme.error;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            ok ? Icons.check_circle_outline_rounded : Icons.error_outline_rounded,
            size: 18,
            color: ok ? Colors.green.shade700 : scheme.error,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: ok
                    ? Colors.green.shade800
                    : scheme.onSurface.withValues(alpha: 0.75),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
