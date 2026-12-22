// 功能模块/设置：多语言管理（v0.14.0 第十四批）。
//
// 用户要求：
//   · "跟随系统语言 / 手动选择"两种模式，默认跟随系统；
//   · 内置 9 门语言，切换后界面即时刷新（应用根按语言重建，无需重启）；
//   · 某语言缺键自动回退英语（基础设施保证，本页只做展示说明）；
//   · 阿拉伯语 RTL、印地语等本批不做（代码层已预留 isRtl 接口）。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/页面空壳.dart';
import '../../核心层/多语言/多语言服务.dart';
import '../../核心层/多语言/多语言状态.dart';

class LanguageManagePage extends ConsumerWidget {
  const LanguageManagePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final setting = ref.watch(languageSettingProvider);
    final notifier = ref.read(languageSettingProvider.notifier);
    final effective = setting.effective;

    return PageShell(
      title: t('多语言'),
      showBackButton: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
        children: [
          Text(
            t('跟随系统语言，或手动选择界面语言。切换后立即生效，某些语言暂缺的文案会临时显示英语。'),
            style: TextStyle(
              fontSize: 11,
              height: 1.6,
              color: scheme.onSurface.withValues(alpha: 0.5),
            ),
          ),
          const SizedBox(height: 12),
          // ── 模式：跟随系统 / 手动选择 ──
          SoftCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.phone_android_rounded, size: 18),
                  title: Text(t('跟随系统'), style: TextStyle(fontSize: 13.5)),
                  subtitle: Text(t('系统语言是：{0}').replaceAll('{0}', '${I18n.systemLanguage.displayName}'),
                      style: TextStyle(
                          fontSize: 10.5,
                          color: scheme.onSurface.withValues(alpha: 0.45))),
                  trailing: setting.followSystem
                      ? Icon(Icons.check_circle_rounded,
                          size: 18, color: scheme.primary)
                      : const SizedBox.shrink(),
                  onTap: () => notifier.setFollowSystem(true),
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.touch_app_rounded, size: 18),
                  title: Text(t('手动选择'), style: TextStyle(fontSize: 13.5)),
                  subtitle: Text(
                      setting.followSystem
                          ? t('未启用')
                          : t('当前：{0}').replaceAll('{0}', '${effective.displayName}'),
                      style: TextStyle(
                          fontSize: 10.5,
                          color: scheme.onSurface.withValues(alpha: 0.45))),
                  trailing: !setting.followSystem
                      ? Icon(Icons.check_circle_rounded,
                          size: 18, color: scheme.primary)
                      : const SizedBox.shrink(),
                  onTap: () =>
                      notifier.setManual(setting.manual ?? AppLanguage.zhHans),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // ── 语言清单（9 门；语言自称不翻译）──
          SoftCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final lang in AppLanguage.values)
                  ListTile(
                    dense: true,
                    title: Text(lang.displayName,
                        style: const TextStyle(fontSize: 13.5)),
                    subtitle: Text(lang.code,
                        style: TextStyle(
                            fontSize: 10.5,
                            color: scheme.onSurface.withValues(alpha: 0.45))),
                    trailing: !setting.followSystem && effective == lang
                        ? Icon(Icons.check_circle_rounded,
                            size: 18, color: scheme.primary)
                        : const SizedBox.shrink(),
                    onTap: () => notifier.setManual(lang),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            t('阿拉伯语等从右向左的语言将在后续版本支持。'),
            style: TextStyle(
              fontSize: 10.5,
              height: 1.6,
              color: scheme.onSurface.withValues(alpha: 0.4),
            ),
          ),
        ],
      ),
    );
  }
}
