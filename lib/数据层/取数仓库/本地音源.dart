// 取数仓库层：本地音源（LocalAudioSource；音源抽象接口的第一个实现）。
// 本阶段为占位实现：只定结构，不实现扫描与元数据读取（第二阶段打通）。

import '../数据模型/歌曲模型.dart';
import '音源抽象接口.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 本地音源：手机本地已有的音频文件构成的音源。
class LocalAudioSource implements AudioSource {
  @override
  String get sourceTag => t('本地');

  @override
  bool get available => true; // 本地音源恒可用（扫描打通前结果恒为空）。

  @override
  Future<AudioSourceResult> search(String keyword, {int? limit}) async {
    // TODO(第二阶段)：本地扫歌打通后，从本地歌曲库检索。
    return AudioSourceResult(sourceTag: sourceTag, songs: const []);
  }

  @override
  Future<TrackInfo> fetchTrackInfo(String songId) {
    // TODO(第二阶段)：读取本地文件元数据。
    throw UnimplementedError('LocalAudioSource.fetchTrackInfo 尚未实现');
  }

  @override
  Future<PlayableUri> fetchPlayableUri(String songId) {
    // TODO(第三阶段)：返回本地文件路径包装的可播放地址。
    throw UnimplementedError('LocalAudioSource.fetchPlayableUri 尚未实现');
  }

  /// 扫描本地音频文件（扫文件 → 存库）：第二阶段实现。
  Future<List<Song>> scanLocalSongs() async {
    // TODO(第二阶段)：平台通道/官方文件访问能力扫描本地音频，提取元数据存库。
    return const [];
  }
}
