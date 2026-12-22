// 功能模块/外观自定义：背景图管理页（本轮整改：真实控件）。
//
// 从系统相册选图（复制到应用私有目录），点选应用为首页背景，长按删除条目。
// 图片只存本机路径，不上传。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/设计令牌.dart';
import '../../共用组件/页面空壳.dart';
import '../../数据层/数据模型/外观自定义模型.dart';
import '../../数据层/取数仓库/系统选择器.dart';
import '../../状态层/外观状态/外观状态.dart';
import '../../核心层/多语言/多语言服务.dart';

class BackgroundImagePageStub extends ConsumerWidget {
  const BackgroundImagePageStub({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appearanceStateProvider);
    final images = state.settings.backgroundImages;
    final scheme = Theme.of(context).colorScheme;
    final notifier = ref.read(appearanceStateProvider.notifier);

    return PageShell(
      title: t('背景图'),
      showBackButton: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.page, 10, AppSpacing.page, 24),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  t('点图应用为首页背景，长按删除；自己最多放 {0} 张。那张演示用图不占这 {1} 个位置，也不能删。').replaceAll('{0}', '${AppearanceLimits.maxBackgroundImages}').replaceAll('{1}', '${AppearanceLimits.maxBackgroundImages}'),
                  style: TextStyle(
                      fontSize: 11.5,
                      height: 1.5,
                      color: scheme.onSurface.withValues(alpha: 0.5)),
                ),
              ),
              FilledButton.icon(
                onPressed: () async {
                  final picked = await SystemPicker.pickImage();
                  if (!context.mounted) return;
                  if (!picked.ok) {
                    ScaffoldMessenger.of(context)
                      ..clearSnackBars()
                      ..showSnackBar(
                          SnackBar(content: Text(picked.error ?? t('未选择图片'))));
                    return;
                  }
                  final path = picked.path!;
                  try {
                    await notifier.addBackgroundImage(path);
                  } on StateError catch (e) {
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context)
                      ..clearSnackBars()
                      ..showSnackBar(SnackBar(content: Text(e.message)));
                  }
                },
                icon: const Icon(AppIcons.add, size: 16),
                label: Text(t('添加'), style: TextStyle(fontSize: 12)),
                style: FilledButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadii.chip),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // 启用/关闭开关（用户反馈：设了图之后没办法关，只能换一张）。
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(t('启用背景图片'), style: TextStyle(fontSize: 13)),
            subtitle: Text(
              state.settings.backgroundImageEnabled
                  ? t('首页正在使用所选背景图')
                  : t('已关闭：图片与选择都保留，随时可再打开'),
              style: const TextStyle(fontSize: 10.5),
            ),
            value: state.settings.backgroundImageEnabled,
            onChanged: (v) => notifier.setBackgroundImageEnabled(v),
          ),
          const SizedBox(height: 8),
          // 内置图永远存在，所以这里不再有"空态"分支（否则用户会以为没图可用）。
          Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                // 内置图（v0.11.0）：随包发布，不可删除，不占 8 个位置。
                for (final image in BuiltInBackgrounds.forPlatform)
                  _Tile(
                    image: image,
                    active: state.settings.activeBackgroundImageId ==
                        image.imageId,
                    onTap: () async {
                      await notifier.setActiveBackgroundImage(image.imageId);
                      if (!state.settings.backgroundImageEnabled) {
                        await notifier.setBackgroundImageEnabled(true);
                      }
                    },
                  ),
                for (final image in images)
                  _Tile(
                    image: image,
                    active: state.settings.activeBackgroundImageId ==
                        image.imageId,
                    onTap: () async {
                      await notifier.setActiveBackgroundImage(image.imageId);
                      if (!state.settings.backgroundImageEnabled) {
                        await notifier.setBackgroundImageEnabled(true);
                      }
                    },
                    onLongPress: () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: Text(t('删除这张背景图？'),
                              style: TextStyle(fontSize: 16)),
                          content: Text(t('仅从应用移除，不删手机原图。'),
                              style: TextStyle(fontSize: 13)),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: Text(t('取消')),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(context, true),
                              child: Text(t('删除')),
                            ),
                          ],
                        ),
                      );
                      if (ok == true) {
                        await notifier.removeBackgroundImage(image.imageId);
                      }
                    },
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// 单张背景图方块（内置 asset 图 / 用户 file 图共用）。
class _Tile extends StatelessWidget {
  const _Tile({
    required this.image,
    required this.active,
    required this.onTap,
    this.onLongPress,
  });

  final BackgroundImageItem image;
  final bool active;
  final VoidCallback onTap;

  /// 内置图为 null（不可删，长按无反应）。
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        width: 104,
        height: 132,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active ? scheme.primary : scheme.onSurface.withValues(alpha: 0.08),
            width: active ? 2 : 1,
          ),
          image: DecorationImage(
            image: image.isAsset
                ? AssetImage(image.assetPath!) as ImageProvider
                : FileImage(File(image.filePath)),
            fit: BoxFit.cover,
            onError: (_, __) {},
          ),
        ),
        child: Column(
          children: [
            if (image.isBuiltIn)
              Align(
                alignment: Alignment.topLeft,
                child: Container(
                  margin: const EdgeInsets.all(4),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(t('演示用图'),
                      style: TextStyle(fontSize: 8.5, color: Colors.white)),
                ),
              ),
            const Spacer(),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.28),
                borderRadius:
                    const BorderRadius.vertical(bottom: Radius.circular(10)),
              ),
              child: Text(
                active ? t('使用中') : t('点按使用'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 10, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
