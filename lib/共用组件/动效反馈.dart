// 共用组件：动效反馈（按压缩放 / 列表交错进入）。
//
// 这两个效果由 设置 → 动效与视效 的开关控制：
//   · buttonFeedback：点按缩放（关闭或动效级别非"完整"时不动，只保留点击）；
//   · listStagger：列表逐条淡入上移（按 index 递增延迟 24ms）。
// 动效总开关关闭时一律不播放，不影响点击与滚动。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../数据层/数据模型/动效视效模型.dart';
import '../状态层/设置状态/设置状态.dart';

/// 可点按 + 按压缩放。
class PressableScale extends ConsumerStatefulWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scale = 0.97,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;

  @override
  ConsumerState<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends ConsumerState<PressableScale> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final motion = ref.watch(settingsProvider.select((s) => s.motion));
    final animated = motion.level == MotionLevel.full && motion.buttonFeedback;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onTapDown: animated ? (_) => setState(() => _pressed = true) : null,
      onTapUp: animated ? (_) => setState(() => _pressed = false) : null,
      onTapCancel: animated ? () => setState(() => _pressed = false) : null,
      child: AnimatedScale(
        scale: animated && _pressed ? widget.scale : 1,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// 列表交错进入：淡入 + 轻微上移（只播一次，重建不重复）。
class StaggerIn extends ConsumerStatefulWidget {
  const StaggerIn({
    super.key,
    required this.child,
    this.index = 0,
  });

  final Widget child;
  final int index;

  @override
  ConsumerState<StaggerIn> createState() => _StaggerInState();
}

class _StaggerInState extends ConsumerState<StaggerIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final motion = ref.read(settingsProvider).motion;
      final enabled =
          motion.level == MotionLevel.full && motion.listStagger;
      if (!enabled) {
        _controller.value = 1;
        return;
      }
      final delay = Duration(milliseconds: (widget.index.clamp(0, 12) * 24));
      Future<void>.delayed(delay, () {
        if (mounted) _controller.forward();
      });
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = Curves.easeOutCubic.transform(_controller.value);
        return Opacity(
          opacity: 0.15 + 0.85 * t,
          child: Transform.translate(offset: Offset(0, 8 * (1 - t)), child: child),
        );
      },
      child: widget.child,
    );
  }
}
