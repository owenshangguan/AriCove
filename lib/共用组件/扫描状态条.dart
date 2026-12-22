// 共用组件：扫描状态条（ScanStatusBar，v1.0.2 新增）。
//
// 为什么要有：启动自动扫描开了以后，首启会盯着"0 首"发呆几秒（大目录更久），
// 完全看不出程序在干活。这里给一条极窄的状态条：
//
//   · 扫描开始 550ms 仍未结束才上屏 —— 6 首小库 100ms 扫完，一次都不闪；
//   · 上屏文案："正在扫描音频，目录较大请稍候"；有数量就补"已发现 N 首"，
//     拿不到数量就报"已扫描 X 秒"，绝不让界面看起来像卡死；
//   · 扫完变成一条绿色结果条（"扫描完成：曲库 N 首 · 耗时 X 毫秒"），
//     2.2 秒后自己收起来；小库因为提示没上过屏，结果条也不出现（不闪）；
//   · 高度 0 → 38 动画，是**版面里的一行**，不是盖在内容上的浮层，
//     所以不会挡住底部播放条，也不会遮住页面标题。
//
// 桌面上挂在内容区顶部（首页/曲库/设置都看得到）；手机端挂在首页顶栏下方。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../核心层/多语言/多语言服务.dart';
import '../核心层/工具/应用日志.dart';
import '../状态层/歌曲列表状态/扫描进度状态.dart';

/// 提示上屏阈值：扫描超过这个时长才显示（小库不闪）。
const Duration kScanHintDelay = Duration(milliseconds: 550);

/// 结束结果条停留时长。
const Duration kScanDoneHold = Duration(milliseconds: 2200);

class ScanStatusBar extends ConsumerStatefulWidget {
  const ScanStatusBar({super.key, this.floating = false});

  /// 手机端浮在首页顶栏下方时传 true（圆角卡片 + 阴影）；
  /// 桌面端在内容区顶部占一行，用 false（通栏细条）。
  final bool floating;

  @override
  ConsumerState<ScanStatusBar> createState() => _ScanStatusBarState();
}

class _ScanStatusBarState extends ConsumerState<ScanStatusBar> {
  Timer? _delayTimer;
  Timer? _doneTimer;

  /// 是否已上屏（false = 高度 0，什么都不占）。
  bool _visible = false;

  /// 上一次看到的扫描状态，用于判断"开始/结束"两个跳变。
  bool _wasActive = false;

  @override
  void dispose() {
    _delayTimer?.cancel();
    _doneTimer?.cancel();
    super.dispose();
  }

  void _onStatusChanged(ScanStatus? prev, ScanStatus next) {
    final started = next.active && !(prev?.active ?? false);
    final finished = !next.active && (prev?.active ?? false);

    if (started) {
      _wasActive = true;
      _doneTimer?.cancel();
      _delayTimer?.cancel();
      // 已经上屏的（连续两次扫描）不再等阈值。
      if (_visible) return;
      _delayTimer = Timer(kScanHintDelay, () {
        if (!mounted) return;
        if (!ref.read(scanStatusProvider).active) return;
        setState(() => _visible = true);
        AppLog.i('scan', '扫描提示已上屏', detail: 'delay=${kScanHintDelay.inMilliseconds}ms');
      });
      return;
    }

    if (finished) {
      _wasActive = false;
      _delayTimer?.cancel();
      _delayTimer = null;
      // 小库：提示还没上屏就扫完了 → 什么都不显示，避免闪一下。
      if (!_visible) {
        AppLog.i('scan', '小库快速扫描，提示未上屏（防闪烁）',
            detail: 'elapsed=${next.elapsed.inMilliseconds}ms');
        return;
      }
      _doneTimer?.cancel();
      _doneTimer = Timer(kScanDoneHold, () {
        if (!mounted) return;
        setState(() => _visible = false);
        ref.read(scanStatusProvider.notifier).clearNote();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ScanStatus>(scanStatusProvider, _onStatusChanged);
    final status = ref.watch(scanStatusProvider);
    // 首次挂载时如果已经在扫（热重启/页面重进），按"开始"处理一次。
    if (!_wasActive && status.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _onStatusChanged(
          const ScanStatus(active: false),
          ref.read(scanStatusProvider),
        );
      });
    }
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: !_visible
          ? const SizedBox(width: double.infinity, height: 0)
          : _Bar(
              active: status.active,
              title: status.active
                  ? t('正在扫描音频，目录较大请稍候')
                  : (status.doneNote ?? t('扫描完成')),
              detail: _detailText(status),
              floating: widget.floating,
            ),
    );
  }

  String _detailText(ScanStatus s) {
    if (!s.active) return '';
    final seconds = (s.elapsed.inMilliseconds / 1000).floor();
    if (s.found > 0) {
      return t('已发现 {0} 首 · 已扫描 {1} 秒')
          .replaceAll('{0}', '${s.found}')
          .replaceAll('{1}', '$seconds');
    }
    return t('已扫描 {0} 秒').replaceAll('{0}', '$seconds');
  }
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.active,
    required this.title,
    required this.detail,
    required this.floating,
  });

  final bool active;
  final String title;
  final String detail;
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = scheme.primary;
    final done = Colors.green;
    final tone = active ? accent : done;
    final bg = Color.alphaBlend(
      tone.withValues(alpha: dark ? 0.16 : 0.10),
      dark ? const Color(0xFF17181C) : const Color(0xFFFFFFFF),
    );
    return Padding(
      padding: floating
          ? const EdgeInsets.fromLTRB(14, 0, 14, 6)
          : const EdgeInsets.fromLTRB(32, 6, 32, 0),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: tone.withValues(alpha: 0.35)),
          boxShadow: floating
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.18),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Row(
          children: [
            SizedBox(
              width: 15,
              height: 15,
              child: active
                  ? CircularProgressIndicator(
                      strokeWidth: 1.8,
                      valueColor: AlwaysStoppedAnimation<Color>(tone),
                    )
                  : Icon(Icons.check_circle_rounded, size: 15, color: tone),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface.withValues(alpha: 0.86),
                ),
              ),
            ),
            if (detail.isNotEmpty) ...[
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.2,
                    color: scheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}