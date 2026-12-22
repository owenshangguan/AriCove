// 功能模块：字体管理（本轮从纯文字占位改为真实可用）。
//
// 能做什么（全部真生效，不是假开关）：
//   · 从系统文件选择器导入 .ttf/.otf，复制到应用私有目录；
//   · 点选启用 → 运行期 FontLoader 注册 → 整套 UI 立即换字体；
//   · 停用 → 回到系统默认（回退链仍保留，缺字不会变方框）；
//   · 删除已导入字体（正在使用会先停用）。
//
// 版权：字体仅本机使用、不上传；用户须自行确认所导入字体的授权。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/基础卡片.dart';
import '../../共用组件/说明段落.dart';
import '../../共用组件/页面空壳.dart';
import '../../核心层/主题/字体配置.dart';
import '../../核心层/主题/内置字体.dart';
import '../../数据层/取数仓库/系统选择器.dart';
import '../../数据层/取数仓库/系统权限.dart';
import '../../状态层/字体状态/字体状态.dart';
import '../../状态层/设置状态/设置状态.dart';
import '../../核心层/多语言/多语言服务.dart';

class FontManagePageStub extends ConsumerWidget {
  const FontManagePageStub({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fonts = ref.watch(importedFontsProvider);
    final display = ref.watch(settingsProvider);
    final config = display.fontConfig;
    final scheme = Theme.of(context).colorScheme;
    final notifier = ref.read(settingsProvider.notifier);

    return PageShell(
      title: t('字体管理'),
      showBackButton: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          NoteBlock(
            title: t('导入本机字体'),
            icon: Icons.font_download_outlined,
            text: t('支持 .ttf / .otf。可以「扫描本机字体」自动把手机里的字体列出来勾选导入，也可以手动选单个文件。字体复制到应用私有目录，仅本机显示、不上传；请自行确认所导入字体的使用授权。缺字时会自动回退到系统字体，不会出现方框。'),
          ),
          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _scanAndImport(context, ref),
                  icon: const Icon(Icons.search_rounded, size: 18),
                  label: Text(t('扫描本机字体'), style: TextStyle(fontSize: 13)),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => _import(context, ref),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: Text(t('选文件'), style: TextStyle(fontSize: 12.5)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: config.useCustomFont
                      ? () async {
                          await notifier.setFontConfig(const UserFontConfig());
                          ref.invalidate(userFontFamilyProvider);
                        }
                      : null,
                  child: Text(t('恢复默认字体'),
                      style: TextStyle(fontSize: 12.5)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // ── v0.9.7 内置字体：随包附带、点选即用（pubspec 原生声明） ──
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              t('内置字体（点选即用）'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface.withValues(alpha: 0.45),
              ),
            ),
          ),
          for (final font in BuiltInFonts.all)
            _BuiltInFontRow(
              font: font,
              active: config.useCustomFont &&
                  config.builtinFamily == font.family,
              onUse: () => _useBuiltin(context, ref, font),
            ),
          const SizedBox(height: 6),
          // 字号与字色（用户反馈：字体设置里要能调大小和颜色）。
          SoftCard(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    SizedBox(
                        width: 72,
                        child: Text(t('字号'), style: TextStyle(fontSize: 12.5))),
                    Expanded(
                      child: Slider(
                        value: display.fontScale,
                        min: 0.85,
                        max: 1.3,
                        divisions: 9,
                        label: '${(display.fontScale * 100).round()}%',
                        onChanged: (v) => ref
                            .read(settingsProvider.notifier)
                            .setFontScale(v),
                      ),
                    ),
                    SizedBox(
                      width: 44,
                      child: Text('${(display.fontScale * 100).round()}%',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                              fontSize: 11,
                              color: scheme.onSurface.withValues(alpha: 0.5))),
                    ),
                  ],
                ),
                Text(
                  t('字号是全局倍率（所有页面一起缩放），不是只改这一页。'),
                  style: TextStyle(
                      fontSize: 10, color: scheme.onSurface.withValues(alpha: 0.42)),
                ),
                SizedBox(height: 6),
                // v0.14.0：字色按当前明暗模式分别设置（深浅两份互不影响）。
                Builder(builder: (context) {
                  final currentDark =
                      Theme.of(context).brightness == Brightness.dark;
                  final currentColorArgb = currentDark
                      ? display.fontColorDarkArgb
                      : display.fontColorLightArgb;
                  return Row(
                    children: [
                      SizedBox(
                          width: 72,
                          child: Text(
                              currentDark
                                  ? t('文字颜色·深色')
                                  : t('文字颜色·浅色'),
                              style: TextStyle(fontSize: 12.5))),
                      Expanded(
                        child: Wrap(
                          spacing: 8,
                          children: [
                            _ColorDot(
                              color: scheme.onSurface,
                              label: t('主题'),
                              selected: currentColorArgb == null,
                              onTap: () => ref
                                  .read(settingsProvider.notifier)
                                  .setFontColor(null, dark: currentDark),
                            ),
                            _ColorDot(
                              color: Color(0xFF14161A),
                              label: t('墨黑'),
                              selected: currentColorArgb == 0xFF14161A,
                              onTap: () => ref
                                  .read(settingsProvider.notifier)
                                  .setFontColor(0xFF14161A, dark: currentDark),
                            ),
                            _ColorDot(
                              color: Color(0xFFF2EDE6),
                              label: t('暖白'),
                              selected: currentColorArgb == 0xFFF2EDE6,
                              onTap: () => ref
                                  .read(settingsProvider.notifier)
                                  .setFontColor(0xFFF2EDE6, dark: currentDark),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                }),
                Text(
                  t('与背景对比度不足时会自动退回主题色（避免"改了字色却看不见字"）。'),
                  style: TextStyle(
                      fontSize: 10, color: scheme.onSurface.withValues(alpha: 0.42)),
                ),
                const Divider(height: 18),
                // ── v0.9.7 自适应字色（用户要求，默认都开） ──
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: config.invertLightness,
                  onChanged: (v) =>
                      _toggleInvert(context, ref, lightness: v),
                  title: Text(t('取主题色动态反明度'),
                      style: TextStyle(fontSize: 12.5)),
                  subtitle: Text(
                    t('文字明度跟着封面主色的明暗反向走：主色亮就压暗字、主色暗就提亮字。'),
                    style: TextStyle(
                        fontSize: 10,
                        height: 1.4,
                        color: scheme.onSurface.withValues(alpha: 0.42)),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: config.invertHue,
                  onChanged: (v) => _toggleInvert(context, ref, hue: v),
                  title: Text(t('取主题色做动态反色'),
                      style: TextStyle(fontSize: 12.5)),
                  subtitle: Text(
                    t('文字取主色的补色（色相转 180°），跟封面呼应又不会和背景糊在一起。'),
                    style: TextStyle(
                        fontSize: 10,
                        height: 1.4,
                        color: scheme.onSurface.withValues(alpha: 0.42)),
                  ),
                ),
                if (config.invertLightness || config.invertHue)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          t('同时作用于歌词：{0}').replaceAll('{0}', '${config.invertToLyrics ? t('是') : t('否')}'),
                          style: TextStyle(
                              fontSize: 10.5,
                              color: scheme.onSurface.withValues(alpha: 0.5)),
                        ),
                      ),
                      TextButton(
                        onPressed: () async {
                          final apply = await _askLyricsScope(context);
                          if (apply == null) return;
                          await ref.read(settingsProvider.notifier).setFontConfig(
                              config.copyWith(invertToLyrics: apply));
                        },
                        child: Text(t('修改'),
                            style: TextStyle(fontSize: 11.5)),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              t('已导入（{0}）').replaceAll('{0}', '${fonts.valueOrNull?.length ?? 0}'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface.withValues(alpha: 0.45),
              ),
            ),
          ),

          if (fonts.isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(
                  child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))),
            )
          else if ((fonts.valueOrNull ?? const []).isEmpty)
            NoteBlock(
              card: false,
              text: t('还没有导入字体。点上方"导入字体文件"，从系统文件管理里选一个 .ttf/.otf。'),
            )
          else
            for (final font in fonts.valueOrNull!)
              _FontRow(
                font: font,
                active: config.useCustomFont &&
                    config.customFontFilePath == font.path,
                onUse: () => _activate(context, ref, font),
                onDelete: () => _delete(context, ref, font),
              ),

          // v0.12 批次：删除「字体圈欣意冠黑体」说明卡（用户要求删掉）。
        ],
      ),
    );
  }

  /// 扫描本机字体 → 勾选 → 逐个导入（用户不用自己翻文件夹）。
  Future<void> _scanAndImport(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    // 用户反馈"手机里有字体却没扫出来"：根因是没拿到读取公共目录的权限。
    // 扫描前先确认，没有就当场引导（Android 13+ 只能跳系统设置手动开）。
    var allowed = await SystemCapability.canManageAllFiles();
    if (!allowed && context.mounted) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(t('需要读取文件的权限'), style: TextStyle(fontSize: 16)),
          content: Text(
            t('要列出手机里的字体（.ttf / .otf），需要允许读取文件。\n\nAndroid 13 及以上请打开「所有文件访问权限」——系统会跳到设置页，找到 AriCove 打开开关后回到这里重新扫描即可。\n\n也可以不授权，直接用「选文件」手动挑一个字体。'),
            style: TextStyle(fontSize: 12.5, height: 1.7),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(t('用选文件代替')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t('去开启')),
            ),
          ],
        ),
      );
      if (go == true) {
        allowed = await SystemCapability.requestAllFilesAccess();
        // Android 13+ 是跳设置页，这里拿不到即时结果，回来后由下面的扫描再判。
      }
      if (!context.mounted) return;
      if (go != true) {
        await _import(context, ref);
        return;
      }
    }

    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(t('正在扫描本机字体…')),
        duration: Duration(seconds: 1),
      ));
    final candidates = await SystemPicker.scanFonts();
    if (!context.mounted) return;

    if (candidates.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(t('没有扫描到字体'), style: TextStyle(fontSize: 16)),
          content: Text(
            allowed
                ? t('这台手机的「下载 / 文档」目录里没有 .ttf / .otf 文件。\n\n可以用「选文件」手动指定：字体多半在聊天工具或网盘的下载目录里。')
                : t('还没有拿到文件读取权限，所以只能看到很少的目录。\n\n去系统设置 → 应用 → AriCove → 打开「所有文件访问权限」，再回来重新扫描；或者直接用「选文件」手动指定。'),
            style: const TextStyle(fontSize: 12.5, height: 1.7),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('知道了')),
            ),
          ],
        ),
      );
      return;
    }

    final selected = await showModalBottomSheet<List<FontCandidate>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _FontScanSheet(candidates: candidates),
    );
    if (selected == null || selected.isEmpty || !context.mounted) return;

    var ok = 0;
    var failed = 0;
    for (final item in selected) {
      final outcome = await SystemPicker.importFontUri(item.uri);
      if (outcome.ok) {
        ok++;
      } else {
        failed++;
      }
    }
    ref.invalidate(importedFontsProvider);
    if (!context.mounted) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(failed == 0
            ? t('已导入 {0} 个字体，点「启用」即可使用').replaceAll('{0}', '${ok}')
            : t('导入 {0} 个，失败 {1} 个（可能无权限或文件已删除）').replaceAll('{0}', '${ok}').replaceAll('{1}', '${failed}')),
      ));
  }

  /// 打开/关闭自适应字色开关。
  ///
  /// 用户要求"开启时询问是否作用于歌词"：只在**从关到开**那一次弹窗，
  /// 之后想改可以在同一张卡里点「修改」。关掉时不打扰。
  Future<void> _toggleInvert(
    BuildContext context,
    WidgetRef ref, {
    bool? lightness,
    bool? hue,
  }) async {
    final current = ref.read(settingsProvider).fontConfig;
    final turningOn = (lightness ?? hue) == true;
    var next = current.copyWith(invertLightness: lightness, invertHue: hue);
    if (turningOn) {
      final apply = await _askLyricsScope(context);
      if (!context.mounted) return;
      if (apply != null) next = next.copyWith(invertToLyrics: apply);
    }
    await ref.read(settingsProvider.notifier).setFontConfig(next);
  }

  /// 询问"是否同时作用于歌词"。返回 null = 用户离开（不改）。
  Future<bool?> _askLyricsScope(BuildContext context) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('作用于歌词吗？'), style: TextStyle(fontSize: 16)),
        content: Text(
          t('自适应字色会改变全局文字颜色。沉浸式界面的歌词是否也一起变？'),
          style: TextStyle(fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(t('只作用于界面')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('界面和歌词都用')),
          ),
        ],
      ),
    );
  }

  /// 启用一款内置字体（pubspec 原生声明，无需 FontLoader）。
  Future<void> _useBuiltin(
    BuildContext context,
    WidgetRef ref,
    BuiltInFont font,
  ) async {
    // 只换字体族，保留自适应字色等其它字体设置。
    final current = ref.read(settingsProvider).fontConfig;
    await ref.read(settingsProvider.notifier).setFontConfig(
          current.copyWith(
            useCustomFont: true,
            builtinFamily: font.family,
            customFontName: font.displayName,
          ),
        );
    ref.invalidate(userFontFamilyProvider);
    if (context.mounted) _toast(context, t('已启用：{0}').replaceAll('{0}', '${font.displayName}'));
  }

  Future<void> _import(BuildContext context, WidgetRef ref) async {
    final picked = await SystemPicker.pickFont();
    if (!picked.ok) {
      if (context.mounted) {
        _toast(context, picked.error ?? t('未导入（已取消选择）'));
      }
      return;
    }
    final path = picked.path!;
    ref.invalidate(importedFontsProvider);
    if (!context.mounted) return;
    // 导入后直接启用，减少"导入了但没生效"的困惑。
    final font = ImportedFont.fromPath(path);
    await _activate(context, ref, font);
  }

  Future<void> _activate(
    BuildContext context,
    WidgetRef ref,
    ImportedFont font,
  ) async {
    final family = await FontManagerImpl.ensureLoaded(font);
    if (family == null) {
      if (context.mounted) _toast(context, t('字体加载失败：文件可能损坏或不是有效字体'));
      return;
    }
    await ref.read(settingsProvider.notifier).setFontConfig(
          UserFontConfig(
            useCustomFont: true,
            customFontFilePath: font.path,
            customFontName: font.displayName,
          ),
        );
    ref.invalidate(userFontFamilyProvider);
    if (context.mounted) _toast(context, t('已启用：{0}').replaceAll('{0}', '${font.displayName}'));
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    ImportedFont font,
  ) async {
    final config = ref.read(settingsProvider).fontConfig;
    if (config.useCustomFont && config.customFontFilePath == font.path) {
      // 正在使用时先停用，避免主题指向一个已删除的字体族。
      await ref.read(settingsProvider.notifier).setFontConfig(
            const UserFontConfig(),
          );
      ref.invalidate(userFontFamilyProvider);
    }
    final ok = await FontManagerImpl.delete(font);
    ref.invalidate(importedFontsProvider);
    if (context.mounted) {
      _toast(context, ok ? t('已删除：{0}').replaceAll('{0}', '${font.displayName}') : t('删除失败：文件被占用'));
    }
  }

  void _toast(BuildContext context, String text) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
  }
}

/// 内置字体行：名称用该字体渲染（先看字形再启用），副行显示许可与说明。
class _BuiltInFontRow extends StatelessWidget {
  const _BuiltInFontRow({
    required this.font,
    required this.active,
    required this.onUse,
  });

  final BuiltInFont font;
  final bool active;
  final VoidCallback onUse;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: active
            ? scheme.primary.withValues(alpha: 0.10)
            : scheme.onSurface.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: active
              ? scheme.primary.withValues(alpha: 0.35)
              : scheme.onSurface.withValues(alpha: 0.05),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.font_download_rounded,
              size: 20,
              color: active
                  ? scheme.primary
                  : scheme.onSurface.withValues(alpha: 0.4)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  font.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  // 名称本身用该字体渲染（原生声明，直接可用）。
                  style: TextStyle(
                    fontFamily: font.family,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurface,
                  ),
                ),
                Text(
                  '${font.license} · ${font.note}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.4,
                    color: scheme.onSurface.withValues(alpha: 0.4),
                  ),
                ),
              ],
            ),
          ),
          if (active)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Text(t('使用中'),
                  style: TextStyle(fontSize: 11.5, color: scheme.primary)),
            )
          else
            TextButton(
              onPressed: onUse,
              child: Text(t('启用'), style: TextStyle(fontSize: 12.5)),
            ),
        ],
      ),
    );
  }
}

class _FontRow extends StatelessWidget {
  const _FontRow({    required this.font,
    required this.active,
    required this.onUse,
    required this.onDelete,
  });

  final ImportedFont font;
  final bool active;
  final VoidCallback onUse;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: active
            ? scheme.primary.withValues(alpha: 0.10)
            : scheme.onSurface.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: active
              ? scheme.primary.withValues(alpha: 0.35)
              : scheme.onSurface.withValues(alpha: 0.05),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.text_fields_rounded,
              size: 20,
              color: active
                  ? scheme.primary
                  : scheme.onSurface.withValues(alpha: 0.4)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  font.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  // 名称本身用该字体渲染，选之前就能看出字形。
                  style: TextStyle(
                    fontFamily: font.family,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurface,
                  ),
                ),
                Text(
                  '${_sizeText(font.sizeBytes)} · ${font.path.split('/').last}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: scheme.onSurface.withValues(alpha: 0.4),
                  ),
                ),
              ],
            ),
          ),
          if (active)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Text(t('使用中'),
                  style: TextStyle(fontSize: 11.5, color: scheme.primary)),
            )
          else
            TextButton(
              onPressed: onUse,
              child: Text(t('启用'), style: TextStyle(fontSize: 12.5)),
            ),
          IconButton(
            icon: Icon(Icons.delete_outline_rounded,
                size: 19, color: scheme.onSurface.withValues(alpha: 0.4)),
            onPressed: onDelete,
            tooltip: t('删除'),
          ),
        ],
      ),
    );
  }

  String _sizeText(int bytes) {
    if (bytes <= 0) return t('未知大小');
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}


/// 扫描结果勾选面板（底部弹出）。
class _FontScanSheet extends StatefulWidget {
  const _FontScanSheet({required this.candidates});

  final List<FontCandidate> candidates;

  @override
  State<_FontScanSheet> createState() => _FontScanSheetState();
}

class _FontScanSheetState extends State<_FontScanSheet> {
  final Set<int> _picked = <int>{};

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      maxChildSize: 0.92,
      builder: (context, controller) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t('发现 {0} 个字体').replaceAll('{0}', '${widget.candidates.length}'),
                          style: const TextStyle(
                              fontSize: 14.5, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(t('勾选后点右下角导入；可多选'),
                          style: TextStyle(
                              fontSize: 10.5,
                              color: scheme.onSurface.withValues(alpha: 0.45))),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    if (_picked.length == widget.candidates.length) {
                      _picked.clear();
                    } else {
                      _picked
                        ..clear()
                        ..addAll(List<int>.generate(
                            widget.candidates.length, (i) => i));
                    }
                  }),
                  child: Text(
                      _picked.length == widget.candidates.length ? t('全不选') : t('全选'),
                      style: const TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              controller: controller,
              itemCount: widget.candidates.length,
              itemBuilder: (context, i) {
                final item = widget.candidates[i];
                final checked = _picked.contains(i);
                return CheckboxListTile(
                  dense: true,
                  value: checked,
                  onChanged: (v) => setState(() {
                    v == true ? _picked.add(i) : _picked.remove(i);
                  }),
                  title: Text(item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13)),
                  subtitle: Text(
                    '${_size(item.sizeBytes)} · ${item.source}',
                    style: TextStyle(
                        fontSize: 10.5,
                        color: scheme.onSurface.withValues(alpha: 0.45)),
                  ),
                  secondary: Icon(Icons.text_fields_rounded,
                      size: 18, color: scheme.onSurface.withValues(alpha: 0.45)),
                );
              },
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _picked.isEmpty
                      ? null
                      : () => Navigator.pop(context,
                          [for (final i in _picked) widget.candidates[i]]),
                  child: Text(
                    _picked.isEmpty ? t('请先勾选字体') : t('导入选中的 {0} 个').replaceAll('{0}', '${_picked.length}'),
                    style: const TextStyle(fontSize: 13.5),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _size(int bytes) {
    if (bytes <= 0) return t('未知大小');
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}

/// 字色圆点（字体页用）。
class _ColorDot extends StatelessWidget {
  const _ColorDot({
    required this.color,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected
                    ? scheme.primary
                    : scheme.onSurface.withValues(alpha: 0.12),
                width: selected ? 2 : 1,
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(label,
              style: TextStyle(
                  fontSize: 9.5, color: scheme.onSurface.withValues(alpha: 0.5))),
        ],
      ),
    );
  }
}
