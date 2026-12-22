// 统一接口层：播放器控制接口（受控调用）。
// 规格文档第八节第2条。外部经此接口控制播放器，
// 内部转发到 状态层/播放器状态/播放器状态.dart 的 PlayerController；
// 禁止绕过状态层直接操作播放器内核（just_audio/audio_service）。

import '../数据层/数据模型/播放日常模型.dart' show PlayMode;
import '../数据层/数据模型/歌曲模型.dart';

/// 播放器控制接口（PlayerControlApi）。
abstract class PlayerControlApi {
  /// 播放。
  Future<void> play();

  /// 暂停。
  Future<void> pause();

  /// 上一首。
  Future<void> previous();

  /// 下一首。
  Future<void> next();

  /// 停止。
  Future<void> stop();

  /// 跳转进度（参数：位置 Duration；影响播放器状态层进度与内核 seek）。
  Future<void> seek(Duration position);

  /// 读取进度（当前播放位置）。
  Duration getPosition();

  /// 读取当前曲目（无则返回 null）。
  Song? getCurrentTrack();

  /// 获取队列（当前播放队列快照，只读副本）。
  List<Song> getQueue();

  /// 添加到队列（受控写：追加到队尾）。
  Future<void> addToQueue(Song song);

  /// 清空队列。
  Future<void> clearQueue();

  /// 读取播放模式（顺序/单曲循环/随机）。
  PlayMode getPlayMode();

  /// 设置播放模式。
  Future<void> setPlayMode(PlayMode mode);

  /// 读取音量（0.0–1.0）。
  double getVolume();

  /// 设置音量（0.0–1.0；影响播放器状态层与内核音量）。
  Future<void> setVolume(double volume);
}
