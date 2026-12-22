// 功能模块/外观自定义：配色方案管理页（本轮整改：真实控件）。
//
// 点选应用（全局主色立即变化），长按删除用户方案；内置方案只读。
// 新建方案在"外观自定义"页保存当前主色（这里不再重复一套颜色编辑器）。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/设计令牌.dart';
import '../../共用组件/页面空壳.dart';
import '../../状态层/外观状态/外观状态.dart';
import '../../核心层/多语言/多语言服务.dart';

class SkinPresetPageStub extends ConsumerWidget {
  const SkinPresetPageStub({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appearanceStateProvider);
    final scheme = Theme.of(context).colorScheme;
    final notifier = ref.read(appearanceStateProvider.notifier);

    return PageShell(
      title: t('配色方案'),
      showBackButton: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.page, 10, AppSpacing.page, 24),
        children: [
          Text(
            t('点一下立即应用；长按删除自定义方案（内置只读）。'),
            style: TextStyle(
                fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.5)),
          ),
          const SizedBox(height: 10),
          for (final preset in state.allPresets)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SoftCard(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                onTap: () async {
                  await notifier.applyPreset(preset);
                  await notifier
                      .applyManualAccent(Color(preset.primaryColor));
                },
                onLongPress: preset.isBuiltIn
                    ? null
                    : () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: Text(t('删除这个方案？'),
                                style: TextStyle(fontSize: 16)),
                            content: Text(t('「{0}」删除后不可恢复。').replaceAll('{0}', '${preset.name}'),
                                style: const TextStyle(fontSize: 13)),
                            actions: [
                              TextButton(
                                onPressed: () =>
                                    Navigator.pop(context, false),
                                child: Text(t('取消')),
                              ),
                              FilledButton(
                                onPressed: () =>
                                    Navigator.pop(context, true),
                                child: Text(t('删除')),
                              ),
                            ],
                          ),
                        );
                        if (ok == true) {
                          await notifier.deletePreset(preset.presetId);
                        }
                      },
                child: Row(
                  children: [
                    for (final c in [
                      preset.primaryColor,
                      preset.accentColor,
                      preset.backgroundColor,
                      preset.cardColor,
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 5),
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: Color(c),
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(
                                color: scheme.onSurface.withValues(alpha: 0.12),
                                width: 0.6),
                          ),
                        ),
                      ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(preset.name,
                              style: const TextStyle(fontSize: 13.5)),
                          Text(preset.isBuiltIn ? t('内置方案') : t('自定义方案'),
                              style: TextStyle(
                                  fontSize: 10,
                                  color:
                                      scheme.onSurface.withValues(alpha: 0.45))),
                        ],
                      ),
                    ),
                    if (state.settings.activePresetId == preset.presetId)
                      Icon(Icons.check_circle_rounded,
                          size: 18, color: scheme.primary)
                    else
                      Icon(AppIcons.chevronRight,
                          size: 16,
                          color: scheme.onSurface.withValues(alpha: 0.3)),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 6),
          Text(
            t('新建方案：外观自定义 → 主色 → 调好颜色 → 保存当前主色为方案。'),
            style: TextStyle(
                fontSize: 10.5,
                height: 1.5,
                color: scheme.onSurface.withValues(alpha: 0.42)),
          ),
        ],
      ),
    );
  }
}
