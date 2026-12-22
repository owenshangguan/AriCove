// 统一接口层：统一接口出口（AppApi）。
// 规格文档第八节：所有对外能力通过统一接口层提供；外部不接触底层。
//
// 全局禁止项（本层强制执行点）：
// - 禁止外部直接访问数据库、文件系统；
// - 禁止绕过状态层直接操作播放器内核；
// - 禁止拦截、打断播放主流程；
// - 禁止私自联网上传用户文件；
// - 禁止在受控沙箱之外动态执行外部代码；
// - 所有调用必须经过统一接口层。
//
// 本阶段为占位：实现绑定在各阶段完成（播放器控制接口=第三阶段；
// 歌曲数据接口=第二/四阶段；皮肤/挂载=UI 适配阶段；事件总线=第三阶段）。

import '事件订阅接口.dart';
import '外观皮肤接口.dart';
import '播放器控制接口.dart';
import '歌曲数据接口.dart';
import '页面挂载接口.dart';

/// 统一接口出口（AppApi）：外部能力的唯一获取点。
class AppApi {
  AppApi._();

  /// 全局唯一实例（构造时机：主入口初始化后；本阶段未绑定实现）。
  static final AppApi instance = AppApi._();

  /// 外观皮肤接口（UI 适配阶段绑定实现）。
  SkinApi get skin => _require<SkinApi>('skin');

  /// 播放器控制接口（第三阶段绑定实现，转发 PlayerController）。
  PlayerControlApi get player => _require<PlayerControlApi>('player');

  /// 歌曲数据接口（第二/四阶段绑定实现）。
  SongDataApi get songs => _require<SongDataApi>('songs');

  /// 事件订阅接口（第三阶段绑定事件总线实现）。
  EventSubscriptionApi get events => _require<EventSubscriptionApi>('events');

  /// 页面挂载接口（UI 适配阶段绑定实现）。
  PageMountApi get pages => _require<PageMountApi>('pages');

  /// 各接口实现注册点（框架内部使用；外部禁止调用）。
  void bindForFramework({
    SkinApi? skin,
    PlayerControlApi? player,
    SongDataApi? songs,
    EventSubscriptionApi? events,
    PageMountApi? pages,
  }) {
    if (skin != null) _skin = skin;
    if (player != null) _player = player;
    if (songs != null) _songs = songs;
    if (events != null) _events = events;
    if (pages != null) _pages = pages;
  }

  SkinApi? _skin;
  PlayerControlApi? _player;
  SongDataApi? _songs;
  EventSubscriptionApi? _events;
  PageMountApi? _pages;

  /// 未绑定实现时显式报错（不静默失败，方便定位阶段错序调用）。
  T _require<T>(String name) {
    final Object? impl = switch (name) {
      'skin' => _skin,
      'player' => _player,
      'songs' => _songs,
      'events' => _events,
      'pages' => _pages,
      _ => null,
    };
    if (impl is! T) {
      throw StateError('AppApi.$name 尚未绑定实现（对应阶段未到）');
    }
    return impl;
  }
}
