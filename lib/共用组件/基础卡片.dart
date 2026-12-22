// 共用组件：基础卡片与列表行（全 App 统一外观）。
//
// 所有页面共用同一套圆角/间距/图标（令牌见 设计令牌.dart），
// 保证"控件图标与首页保持风格一致"。

import 'dart:io';

import 'package:flutter/material.dart';

import '../核心层/多语言/多语言服务.dart';

import '../数据层/取数仓库/封面仓库.dart';
import '../数据层/数据模型/歌曲模型.dart';
import '../数据层/格式分流/平台音频格式表.dart';
import '桌面适配.dart';
import '设计令牌.dart';
import '玻璃质感.dart';

/// 柔光卡片（SoftCard）：低对比底色 + 极细描边，替代重阴影。
class SoftCard extends StatelessWidget {
  const SoftCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapAt,
    this.radius = AppRadii.card,
    this.borderRadius,
    this.color,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// 桌面右键（带光标坐标）。
  final ValueChanged<Offset>? onSecondaryTapAt;
  final double radius;

  /// 自定义圆角（如底部托盘只圆上面两个角）；null = 四角按 [radius]。
  final BorderRadius? borderRadius;
  final Color? color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    // 质感渲染统一交给 GlassPanel（毛玻璃/液态玻璃/纸质/磨砂可切）；
    // SoftCard 只保留旧 API（padding/color/onTap 等）作为薄封装。
    return GlassPanel(
      radius: radius,
      borderRadius: borderRadius,
      padding: padding,
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTapAt: onSecondaryTapAt,
      color: color,
      borderColor: borderColor,
      child: child,
    );
  }
}

/// 封面缩略图（CoverThumb）：有封面读文件，无封面用强调色渐变 + 音符。
///
/// v0.9.5：曲库的 `coverUri` 一直是 null（扫描阶段没读过内嵌封面），
/// 所以这里改成"自己按需去要"——先看 song.coverUri，没有就向 CoverStore
/// 要内嵌封面（结果落盘 + 内存缓存），拿到后再重建一次显示。
/// 这样列表滚动时只对**真正渲染出来的行**做提取，不会一次性解 200 首歌。
class CoverThumb extends StatefulWidget {
  const CoverThumb({
    super.key,
    required this.song,
    this.size = 44,
    this.radius = AppRadii.chip,
    this.accent,
  });

  final Song? song;
  final double size;
  final double radius;
  final Color? accent;

  @override
  State<CoverThumb> createState() => _CoverThumbState();
}

class _CoverThumbState extends State<CoverThumb> {
  String? _resolvedPath;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant CoverThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song?.songId != widget.song?.songId) {
      _resolvedPath = null;
      _resolve();
    }
  }

  Future<void> _resolve() async {
    final song = widget.song;
    if (song == null) return;
    final existing = song.coverUri;
    if (existing != null && File(existing).existsSync()) {
      if (mounted) setState(() => _resolvedPath = existing);
      return;
    }
    final path = await CoverStore.instance.coverFor(song);
    if (!mounted || path == null) return;
    setState(() => _resolvedPath = path);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = widget.accent ?? scheme.primary;
    final size = widget.size;
    final coverPath = _resolvedPath ?? widget.song?.coverUri;
    Widget fallback() => DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                base.withValues(alpha: 0.38),
                base.withValues(alpha: 0.12),
              ],
            ),
          ),
          child: Center(
            child: Icon(
              AppIcons.note,
              size: size * 0.42,
              color: base.withValues(alpha: 0.85),
            ),
          ),
        );

    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: SizedBox(
        width: size,
        height: size,
        child: coverPath != null && File(coverPath).existsSync()
            ? Image.file(
                File(coverPath),
                fit: BoxFit.cover,
                // 图片损坏时回落到占位，不留白块。
                errorBuilder: (_, __, ___) => fallback(),
              )
            : fallback(),
      ),
    );
  }
}

/// 歌曲列表行（SongRow）：封面 + 标题/副标题 + 尾部控件。
class SongRow extends StatelessWidget {
  const SongRow({
    super.key,
    required this.song,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapAt,
    this.trailing,
    this.accent,
    this.showFormat = true,
    this.dense = false,
    this.sourceBadge,
  });

  final Song song;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// 桌面右键（带光标坐标）：弹出光标处菜单。
  final ValueChanged<Offset>? onSecondaryTapAt;
  final Widget? trailing;
  final Color? accent;
  final bool showFormat;
  final bool dense;

  /// 来源标记（搜索同选分区展示用，如"本地"/"已导入音源"；null 不显示）。
  final String? sourceBadge;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final subtitle = [
      if (sourceBadge != null) sourceBadge!,
      song.artist ?? t('未知歌手'),
      if (showFormat && song.audioFormat != null) song.audioFormat!.displayName,
    ].join(' · ');
    return HoverRegion(
      radius: AppRadii.chip,
      enabled: onTap != null || onLongPress != null,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTapDown: onSecondaryTapAt == null
            ? null
            : (details) => onSecondaryTapAt!(details.globalPosition),
        borderRadius: BorderRadius.circular(AppRadii.chip),
        child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: dense ? 4 : 6,
          vertical: dense ? 6 : 8,
        ),
        child: Row(
          children: [
            CoverThumb(song: song, size: dense ? 36 : 46, accent: accent),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: dense ? 13.5 : 14.5,
                      fontWeight: FontWeight.w500,
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurface.withValues(alpha: 0.55),
                    ),
                  ),
                ],
              ),
            ),
            if (trailing != null) trailing!,
          ],
          ),
        ),
      ),
    );
  }
}

/// 区块标题（SectionHeader）。
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.actionText,
    this.onAction,
    this.padding = const EdgeInsets.fromLTRB(4, 0, 4, 8),
  });

  final String title;
  final String? actionText;
  final VoidCallback? onAction;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.2,
                color: scheme.onSurface.withValues(alpha: 0.9),
              ),
            ),
          ),
          if (actionText != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                foregroundColor: scheme.primary,
              ),
              child: Text(actionText!, style: const TextStyle(fontSize: 12.5)),
            ),
        ],
      ),
    );
  }
}

/// 空态提示（EmptyHint）：图标 + 一句话 + 可选操作。
class EmptyHint extends StatelessWidget {
  const EmptyHint({
    super.key,
    required this.icon,
    required this.message,
    this.actionText,
    this.onAction,
    this.onTap,
    this.compact = false,
  });

  final IconData icon;
  final String message;
  final String? actionText;
  final VoidCallback? onAction;

  /// 整块空态是否可点（例如"还没有歌单"时点任意位置直接新建）。
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final content = Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 16 : 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: compact ? 26 : 34,
              color: scheme.onSurface.withValues(alpha: 0.28)),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.5,
              color: scheme.onSurface.withValues(alpha: 0.55),
            ),
          ),
          if (actionText != null) ...[
            const SizedBox(height: 10),
            TextButton(
              onPressed: onAction,
              child: Text(actionText!, style: const TextStyle(fontSize: 13)),
            ),
          ],
        ],
      ),
    );
    if (onTap == null) return content;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: content,
    );
  }
}

/// 胶囊标签页（PillTabs）：本地 / 在线 双标签。
class PillTabs extends StatelessWidget {
  const PillTabs({
    super.key,
    required this.labels,
    required this.currentIndex,
    required this.onChanged,
  });

  final List<String> labels;
  final int currentIndex;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.055),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < labels.length; i++)
            GestureDetector(
              onTap: () => onChanged(i),
              behavior: HitTestBehavior.opaque,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                decoration: BoxDecoration(
                  color: i == currentIndex
                      ? scheme.primary.withValues(alpha: 0.16)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  labels[i],
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight:
                        i == currentIndex ? FontWeight.w600 : FontWeight.w400,
                    color: i == currentIndex
                        ? scheme.primary
                        : scheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
