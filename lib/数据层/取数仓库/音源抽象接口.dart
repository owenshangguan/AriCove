// 取数仓库层：音源抽象接口。
// 统一音源抽象（AudioSource）：搜索、取单曲信息、取可播放地址。
// 本地音源为第一个实现；用户导入的在线音源为后续实现（本阶段留空）。
// 上层（状态层/页面层）只能经由此抽象与各实现接触，不接触底层细节。

import '../数据模型/歌曲模型.dart';

/// 单曲信息（TrackInfo；取单曲信息接口的返回结构，比列表条目更详细）。
class TrackInfo {
  const TrackInfo({
    required this.songId,
    required this.title,
    this.artist,
    this.album,
    this.duration,
    this.coverUri,
    this.extraMetadata = const {},
  });

  final String songId;
  final String title;
  final String? artist;
  final String? album;
  final Duration? duration;
  final String? coverUri;

  /// 音源自带的额外元数据（键值对，不参与核心逻辑）。
  final Map<String, String> extraMetadata;
}

/// 音源搜索结果（单个音源返回的原始结果）。
class AudioSourceResult {
  const AudioSourceResult({
    required this.sourceTag,
    required this.songs,
  });

  /// 来源标记（"本地"或用户导入音源名称）。
  final String sourceTag;
  final List<Song> songs;
}

/// 统一音源抽象接口。
abstract class AudioSource {
  /// 音源显示名称（同时作为来源标记）。
  String get sourceTag;

  /// 音源当前是否可用（本地音源恒可用；在线音源取决于导入与启用状态）。
  bool get available;

  /// 搜索：按关键词返回结果。
  Future<AudioSourceResult> search(String keyword, {int? limit});

  /// 取单曲信息。
  Future<TrackInfo> fetchTrackInfo(String songId);

  /// 取可播放地址：返回统一抽象的"可播放地址"，交给播放内核，内核不区分来源。
  Future<PlayableUri> fetchPlayableUri(String songId);
}

// TODO(后续阶段)：在线音源实现类（按统一契约接入用户导入的标准接口源；
// 只接入固定格式接口源，不运行用户导入的脚本代码）。
