// 数据模型：一首歌长什么样。
// 全 App 通用的歌曲数据结构；页面层、状态层、取数仓库层共用。

import '../格式分流/平台音频格式表.dart' show AudioFormat;

/// 播放来源类型：本地文件 / 用户导入的在线音源。
/// App 不内置任何音源；在线源一律来自用户自行导入的已授权源。
enum PlaySourceType { localFile, importedSource }

/// 可播放地址（PlayableUri）：播放地址的统一抽象。
/// 本地文件路径与在线流地址都归一为该结构交给播放内核，播放内核不区分来源。
class PlayableUri {
  const PlayableUri({
    required this.uri,
    required this.sourceType,
    this.sourceId,
  });

  /// 本地文件绝对路径，或在线流地址 URL。
  final String uri;

  /// 来源类型。
  final PlaySourceType sourceType;

  /// 若来自用户导入音源，为该音源配置 ID；本地文件为 null。
  final String? sourceId;

  bool get isLocal => sourceType == PlaySourceType.localFile;

  /// 序列化（曲库缓存 / 备份用）。
  Map<String, Object?> toJson() => <String, Object?>{
        'uri': uri,
        'sourceType': sourceType.name,
        'sourceId': sourceId,
      };

  /// 反序列化；字段缺失或非法时返回 null（调用方跳过该条）。
  static PlayableUri? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final uri = raw['uri']?.toString();
    if (uri == null || uri.isEmpty) return null;
    final typeName = raw['sourceType']?.toString();
    final type = PlaySourceType.values.firstWhere(
      (t) => t.name == typeName,
      orElse: () => PlaySourceType.localFile,
    );
    return PlayableUri(
      uri: uri,
      sourceType: type,
      sourceId: raw['sourceId']?.toString(),
    );
  }
}

/// 歌曲模型（Song）。
class Song {
  const Song({
    required this.songId,
    required this.title,
    this.artist,
    this.album,
    this.duration,
    required this.playableUri,
    this.coverUri,
    this.sourceTag,
    this.audioFormat,
    this.genre,
    this.year,
    this.trackNumber,
    this.embeddedLyrics,
    this.localFilePath,
    this.httpHeaders,
  });

  /// 唯一标识（本地：文件路径哈希/数据库自增；在线：音源内单曲 ID）。
  final String songId;
  final String title;
  final String? artist;
  final String? album;
  final Duration? duration;

  /// 统一抽象的可播放地址（本地路径或在线流地址）。
  final PlayableUri playableUri;

  /// 封面图地址（本地路径或 URL）。
  final String? coverUri;

  /// 来源标记：如"本地"、"某音源名称"；列表展示时每条结果必须带来源标记。
  final String? sourceTag;

  /// 流派（内嵌 Genre 标签；缺失为 null，由用户手动补——规格 2.3）。
  final String? genre;

  /// 年份（内嵌 Year 标签）。
  final int? year;

  /// 曲目号（内嵌 Track Number）。
  final int? trackNumber;

  /// 内嵌歌词（模块9 ID3 读取后传入；歌词查找器本地 .lrc 优先于它）。
  final String? embeddedLyrics;

  /// 本机实际文件路径（仅本地曲库有值）。
  ///
  /// 为什么不直接用 [playableUri.uri]：Android 11+ 分区存储下播放走
  /// `content://media/external/audio/media/{id}`（系统授权，最稳），
  /// 而歌词同名查找、标签写回等仍需要真实文件路径。两者分开存，各取所需。
  final String? localFilePath;

  /// 音频格式（扫描时由扩展名识别；在线源可由源信息提供）。
  ///
  /// 为什么扫描就要记：
  ///   规格要求"扫描记录扩展名/格式，不硬编码白名单"——先记录、后判断，
  ///   播放前才用 FormatRouter 按当前平台判定可播性，避免扫描阶段漏掉
  ///   "本机暂不支持但换个平台/以后软解码能播"的文件。
  /// 调参影响：null 表示未识别（播放前会再按路径判定一次，不阻塞展示）。
  final AudioFormat? audioFormat;

  /// 远端流的 HTTP 头（v0.12 批次：WebDAV 直链播放需要 Basic 鉴权头）。
  ///
  /// 仅远端（WebDAV 等需要鉴权的 http(s) 源）有值；播放内核把它透传给
  /// just_audio 的 AudioSource.headers。
  final Map<String, String>? httpHeaders;

  Song copyWith({
    String? title,
    String? artist,
    String? album,
    Duration? duration,
    PlayableUri? playableUri,
    String? coverUri,
    AudioFormat? audioFormat,
    String? genre,
    int? year,
    int? trackNumber,
    String? embeddedLyrics,
    String? localFilePath,
    Map<String, String>? httpHeaders,
  }) {
    return Song(
      songId: songId,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      duration: duration ?? this.duration,
      playableUri: playableUri ?? this.playableUri,
      coverUri: coverUri ?? this.coverUri,
      sourceTag: sourceTag,
      audioFormat: audioFormat ?? this.audioFormat,
      genre: genre ?? this.genre,
      year: year ?? this.year,
      trackNumber: trackNumber ?? this.trackNumber,
      embeddedLyrics: embeddedLyrics ?? this.embeddedLyrics,
      localFilePath: localFilePath ?? this.localFilePath,
      httpHeaders: httpHeaders ?? this.httpHeaders,
    );
  }

  /// 序列化（曲库缓存 / 备份用；不含内嵌歌词，避免缓存过大）。
  Map<String, Object?> toJson() => <String, Object?>{
        'id': songId,
        'title': title,
        'artist': artist,
        'album': album,
        'durationMs': duration?.inMilliseconds,
        'uri': playableUri.toJson(),
        'cover': coverUri,
        'sourceTag': sourceTag,
        'format': audioFormat?.name,
        'genre': genre,
        'year': year,
        'track': trackNumber,
        'file': localFilePath,
        'headers': httpHeaders,
      };

  /// 反序列化；id/播放地址缺失视为无效条目（返回 null）。
  static Song? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString();
    final uri = PlayableUri.fromJson(raw['uri']);
    if (id == null || id.isEmpty || uri == null) return null;
    AudioFormat? fmt;
    final fmtName = raw['format']?.toString();
    if (fmtName != null && fmtName.isNotEmpty) {
      for (final f in AudioFormat.values) {
        if (f.name == fmtName) {
          fmt = f;
          break;
        }
      }
    }
    final headersRaw = raw['headers'];
    final headers = <String, String>{};
    if (headersRaw is Map) {
      headersRaw.forEach((k, v) {
        if (k is String && v is String) headers[k] = v;
      });
    }
    final title = raw['title']?.toString();
    return Song(
      songId: id,
      title: (title != null && title.isNotEmpty) ? title : id,
      artist: raw['artist']?.toString(),
      album: raw['album']?.toString(),
      duration: raw['durationMs'] is num
          ? Duration(milliseconds: (raw['durationMs'] as num).toInt())
          : null,
      playableUri: uri,
      coverUri: raw['cover']?.toString(),
      sourceTag: raw['sourceTag']?.toString(),
      audioFormat: fmt,
      genre: raw['genre']?.toString(),
      year: (raw['year'] as num?)?.toInt(),
      trackNumber: (raw['track'] as num?)?.toInt(),
      localFilePath: raw['file']?.toString(),
      httpHeaders: headers.isEmpty ? null : headers,
    );
  }
}
