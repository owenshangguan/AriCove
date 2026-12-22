// 状态层：封面氛围取色（开/关与强度、当前歌曲配色、650ms 插值过渡）。
//
// 为什么单独拆一份而不改老的"强调色"链路：
//   老的 accentColorProvider 负责按钮/EQ/语义色，那是**已经定好的视觉体系**；
//   本轮只新增"氛围层"，两者互不打扰 —— 关掉氛围取色，导航/按钮/QE 一点不变。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/主题/封面取色/取色核心.dart';
import '../../核心层/主题/封面取色/取色服务.dart';
import '../../数据层/取数仓库/封面仓库.dart';
import '../播放器状态/播放器状态.dart';
import '../外观状态/外观状态.dart';

export '../../核心层/主题/封面取色/取色核心.dart'
    show CoverPalette, CoverPaletteMode, CoverPaletteScheme;

/// 当前强度设置（关闭 / 50% / 100%）。
final coverPaletteModeProvider = Provider<CoverPaletteMode>((ref) {
  return ref.watch(
    appearanceStateProvider.select((s) => s.settings.coverPaletteMode),
  );
});

/// 当前歌曲的氛围配色。
///
/// 依赖收敛到 songId：同曲内的暂停/拖动不会重复解码（走缓存）。
/// 返回 null = 关闭或没有歌。
final coverPaletteProvider = FutureProvider<CoverPalette?>((ref) async {
  final mode = ref.watch(coverPaletteModeProvider);
  if (mode == CoverPaletteMode.off) return null;

  final songId = ref.watch(
    playerStateProvider.select((s) => s.currentSong?.songId),
  );
  if (songId == null) return null;

  final song = ref.read(playerStateProvider).currentSong;
  if (song == null) return null;

  String? path;
  try {
    // 走 CoverStore：它处理内嵌图/content:// /系统缩略图回退，File 读不了的坑已踩过。
    path = await CoverStore.instance.coverFor(song);
  } catch (_) {
    path = null;
  }

  final result = await CoverPaletteService.instance.paletteFor(
    songId: songId,
    coverPath: path,
  );
  if (result == null) return null;
  return result.palette.withStrength(mode.strength);
});

/// 情绪层插值器：颜色切换一律 650ms 插值，定时器在 provider 销毁时取消。
class CoverPaletteBlend extends Notifier<CoverPalette?> {
  static const Duration duration = Duration(milliseconds: 650);
  static const Duration tick = Duration(milliseconds: 16);

  Timer? _timer;
  CoverPalette? _current;
  CoverPalette? _target;
  bool _targetIsNull = false;

  @override
  CoverPalette? build() {
    ref.onDispose(() {
      _timer?.cancel();
      _timer = null;
    });

    final async = ref.watch(coverPaletteProvider);
    if (async.isLoading) return _current; // 换歌取色中：保持旧色，不闪

    final next = async.valueOrNull;
    if (next == null) {
      if (_current == null && !_targetIsNull) return null;
      if (!_targetIsNull) _startAnimation(null);
      return _current;
    }
    if (_samePalette(_target, next)) return _current;
    _startAnimation(next);
    return _current ?? next;
  }

  bool _samePalette(CoverPalette? a, CoverPalette? b) {
    if (a == null || b == null) return false;
    return a.seedArgb == b.seedArgb &&
        a.fromFallback == b.fromFallback &&
        a.light.surfaceTop.toARGB32() == b.light.surfaceTop.toARGB32();
  }

  void _startAnimation(CoverPalette? target) {
    _timer?.cancel();
    final from = _current ?? CoverPalette.neutral();
    final to = target ?? CoverPalette.neutral();
    _target = target;
    _targetIsNull = target == null;
    final sw = Stopwatch()..start();

    _timer = Timer.periodic(tick, (timer) {
      final raw =
          (sw.elapsedMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
      _current = from.lerpTo(to, Curves.easeInOutCubic.transform(raw));
      state = _current;
      if (raw >= 1.0) {
        timer.cancel();
        _timer = null;
        if (_targetIsNull) {
          _current = null;
          _target = null;
          _targetIsNull = false;
          state = null;
        }
      }
    });
  }
}

final coverPaletteBlendProvider =
    NotifierProvider<CoverPaletteBlend, CoverPalette?>(
      CoverPaletteBlend.new,
    );

/// 取当前亮/暗对应的一套 token（null = 关闭，调用方用主题默认配色）。
///
/// 所有氛围层（播放页背景、首页氛围底、歌词遮罩、八种光效）只允许从这里拿色。
CoverPaletteScheme? coverSchemeOf(BuildContext context, WidgetRef ref) {
  final palette = ref.watch(coverPaletteBlendProvider);
  return palette?.forBrightness(Theme.of(context).brightness);
}

/// 声明式包装：builder 拿到 null 时必须走主题默认配色。
class CoverPaletteBuilder extends ConsumerWidget {
  const CoverPaletteBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, CoverPaletteScheme? scheme)
  builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = ref.watch(coverPaletteBlendProvider);
    final scheme = palette?.forBrightness(Theme.of(context).brightness);
    return builder(context, scheme);
  }
}
