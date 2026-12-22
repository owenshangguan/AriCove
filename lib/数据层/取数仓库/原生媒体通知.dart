// 数据层：原生媒体通知桥（v0.16.7）。
//
// 背景：audio_service 的锁屏/状态栏控件反复不出现（渠道、图标、MediaSession
// 都试过），根因难以稳定复现；改为自己掌控：
//   · 原生 NativePlaybackService 持有真正的 MediaSession + MediaStyle 通知；
//   · 本类负责把「当前曲目/播放状态」推给原生；
//   · 通知/锁屏上的按钮通过同一通道回调 Dart，再交给 MediaKeyRouter 走四模式切歌。

import 'dart:io';

import 'package:flutter/services.dart';

import '媒体会话服务.dart' show MediaKeyRouter;

class NativeMediaSession {
  NativeMediaSession._();

  static const MethodChannel _channel =
      MethodChannel('aricove/native_media');
  static bool _callbacksRegistered = false;

  /// 注册原生 → Dart 的回调（幂等）。在 App 启动时调用一次。
  static void registerCallbacks() {
    if (_callbacksRegistered) return;
    _callbacksRegistered = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onPlay':
          await MediaKeyRouter.play?.call();
          break;
        case 'onPause':
          await MediaKeyRouter.pause?.call();
          break;
        case 'onNext':
          await MediaKeyRouter.next?.call();
          break;
        case 'onPrevious':
          await MediaKeyRouter.previous?.call();
          break;
        case 'onSeekTo':
          final ms = (call.arguments as num?)?.toInt() ?? 0;
          await MediaKeyRouter.seek?.call(Duration(milliseconds: ms));
          break;
        case 'onStop':
          await MediaKeyRouter.pause?.call();
          break;
      }
      return null;
    });
  }

  /// 推送/更新锁屏与状态栏控件。
  static Future<void> update({
    required String title,
    String? artist,
    String? album,
    String? artPath,
    Duration? duration,
    Duration? position,
    required bool playing,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('update', <String, Object?>{
        'title': title,
        'artist': artist ?? '',
        'album': album ?? '',
        'artPath': artPath,
        'durationMs': duration?.inMilliseconds ?? 0,
        'positionMs': position?.inMilliseconds ?? 0,
        'playing': playing,
      });
    } catch (_) {
      // 通知失败不影响播放本身。
    }
  }

  static Future<void> stop() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('stop');
    } catch (_) {}
  }
}
