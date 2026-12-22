// 状态层：悬浮歌词配置（真实生效：应用内浮层 + 参数持久化）。
//
// 平台差异如实处理：只有 Android 能盖在别的应用上（需悬浮窗权限）；
// 其余平台一律降级为"应用内浮层"。当前实现为应用内浮层（全平台可用），
// 桌面级悬浮窗随原生悬浮服务接入，页面会标注当前处于哪种形态。

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/工具/应用日志.dart';
import '../../核心层/工具/平台判定.dart';
import '../../数据层/数据模型/悬浮歌词模型.dart';
import '../../核心层/多语言/多语言服务.dart';

class FloatingLyricsController extends Notifier<FloatingLyricsConfig> {
  @override
  FloatingLyricsConfig build() {
    Future.microtask(restore);
    return const FloatingLyricsConfig();
  }

  Future<void> restore() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      final raw = await store.readJson(SettingsKeys.floatingLyrics);
      if (raw is! Map) return;
      state = FloatingLyricsConfig(
        enabled: raw['enabled'] as bool? ?? false,
        fontSize: (raw['fontSize'] as num?)?.toDouble() ?? 18,
        textColor: (raw['textColor'] as num?)?.toInt() ?? 0xFFFFFFFF,
        opacity: (raw['opacity'] as num?)?.toDouble() ?? 0.9,
        positionX: (raw['x'] as num?)?.toDouble() ?? 0.5,
        positionY: (raw['y'] as num?)?.toDouble() ?? 0.15,
        locked: raw['locked'] as bool? ?? false,
        clickThrough: raw['clickThrough'] as bool? ?? true,
        showNextLine: raw['nextLine'] as bool? ?? false,
        maxWidthRatio: (raw['maxWidth'] as num?)?.toDouble() ?? 0.8,
        scrollSpeed: (raw['scrollSpeed'] as num?)?.toDouble() ?? 1.0,
        tapToSeek: raw['tapToSeek'] as bool? ?? false,
        lineCount: (raw['lineCount'] as num?)?.toInt() ?? 2,
        underline: raw['underline'] as bool? ?? false,
      ).sanitized();
    } catch (e) {
      AppLog.w('floating', '悬浮歌词读取失败', detail: '$e');
    }
  }

  Future<void> update(FloatingLyricsConfig config) async {
    state = config.sanitized();
    await _persist();
  }

  /// 拖动后更新位置（不落盘高频写：拖动结束由调用方调用 [update]）。
  void previewPosition(double x, double y) {
    state = state.copyWith(
      positionX: x.clamp(0.0, 1.0),
      positionY: y.clamp(0.0, 1.0),
    );
  }

  Future<void> _persist() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    final c = state;
    try {
      await store.writeJson(SettingsKeys.floatingLyrics, {
        'enabled': c.enabled,
        'fontSize': c.fontSize,
        'textColor': c.textColor,
        'opacity': c.opacity,
        'x': c.positionX,
        'y': c.positionY,
        'locked': c.locked,
        'clickThrough': c.clickThrough,
        'nextLine': c.showNextLine,
        'maxWidth': c.maxWidthRatio,
        'scrollSpeed': c.scrollSpeed,
        'tapToSeek': c.tapToSeek,
        'lineCount': c.lineCount,
        'underline': c.underline,
      });
    } catch (e) {
      AppLog.w('floating', '悬浮歌词保存失败', detail: '$e');
    }
  }
}

final floatingLyricsProvider =
    NotifierProvider<FloatingLyricsController, FloatingLyricsConfig>(
        FloatingLyricsController.new);

/// 当前平台形态（页面据此显示"应用内浮层 / 桌面悬浮窗"）。
FloatingLyricsCapability get currentFloatingCapability =>
    FloatingLyricsCapability.byPlatform[PlatformKeys.current] ??
    FloatingLyricsCapability(
      platformKey: 'unknown',
      supportsDesktopOverlay: false,
      requiresOverlayPermission: false,
      noteForUi: t('当前平台已降级为应用内悬浮歌词。'),
    );
