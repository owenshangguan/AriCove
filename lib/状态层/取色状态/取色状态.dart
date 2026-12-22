// 状态层：全局取色状态（封面动态取色唯一真源）。
//
// 播放器当前曲目变化 → 提取封面主色 → 全 App 主题/卡片/进度条/歌词页/番茄钟共用。
// 无封面/取色失败 → null（各页面用中性底兜底，不硬编彩色）。
// 缓存与夹紧逻辑在 核心层/工具/动态取色.dart。
//
// 本轮整改：新增"手动主色"覆盖（外观自定义 → 色轮选色/配色方案应用）。
//   · 手动主色为 null 时照旧跟随封面；
//   · 手动选色后立即全 App 生效（不必等封面），重启后由设置文件恢复。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/工具/动态取色.dart';
import '../../核心层/工具/应用日志.dart';
import '../../数据层/取数仓库/封面仓库.dart';
import '../播放器状态/播放器状态.dart';

/// 手动指定主色（null = 跟随封面；外观页选色/应用方案时写入）。
final manualAccentProvider = StateProvider<Color?>((ref) => null);

/// 当前强调色（手动主色优先，其次封面取色；都没有则 null）。
///
/// 依赖收敛到 songId：只要换歌就重算一次，同曲内的暂停/拖动不会重复解码。
/// （之前直接 select(currentSong)：Song 没实现 ==，每次状态变化都当新值，
/// 一首歌能触发几十次封面解码，白白拖慢滚动。）
final accentColorProvider = FutureProvider<Color?>((ref) async {
  final manual = ref.watch(manualAccentProvider);
  if (manual != null) return manual;
  final songId = ref.watch(
    playerStateProvider.select((s) => s.currentSong?.songId),
  );
  if (songId == null) return null;
  final song = ref.read(playerStateProvider).currentSong;
  if (song == null) return null;
  // v0.16.3：始终走 CoverStore.coverFor（它内部判断 coverUri 是否为真实文件、
  // 命中缓存则复用、否则提取；提取现支持"内嵌图 → 系统缩略图"回退）。
  // 不直接把 song.coverUri 交给 DominantColor.fromFile：它可能是 content://，
  // File 读不了会静默返回 null → 取色回退固定主题色，表现为"颜色从不随封面变"。
  final path = await CoverStore.instance.coverFor(song);
  if (path == null || path.isEmpty) {
    // v0.16.7：无封面不再返回 null（页面会变成没颜色），随机给一个稳定色。
    final fallback = DominantColor.randomFor(songId);
    AppLog.i('accent',
        '取色：无封面，使用随机主题色 songId=$songId title=${song.title} color=$fallback');
    return fallback;
  }
  final color = await DominantColor.fromFile(path);
  if (color == null) {
    final fallback = DominantColor.randomFor(songId);
    AppLog.i('accent',
        '取色失败，使用随机主题色 songId=$songId title=${song.title} color=$fallback');
    return fallback;
  }
  AppLog.i('accent',
      '取色完成 songId=$songId title=${song.title} color=$color path=$path');
  return color;
});

/// 同步读取最近一次取色结果（番茄钟"颜色随曲目缓慢变化"的过渡起点用）。
///
/// 说明：FutureProvider 的 loading 期间返回 null，由调用方用上一次颜色兜底。
final lastAccentSeedProvider = StateProvider<Color?>((ref) => null);
