// 数据层/取数仓库：在线音源搜索结果 → Song 的宽松映射。
//
// 静态配置源和 JS 沙箱源返回的 JSON 结构千差万别，但字段名有共性。
// 这里集中一套"认得就取、认不得就跳过"的映射规则，两边共用，避免两份实现漂移。

import '../数据模型/歌曲模型.dart';
import '../数据模型/音源配置模型.dart';

/// 从任意层级里找出"歌曲列表"。
List? extractSongList(Object? json, [int depth = 0]) {
  if (depth > 4) return null;
  if (json is List) {
    if (json.isEmpty) return json;
    // 列表里是对象 → 认为就是歌曲列表。
    return json.first is Map ? json : null;
  }
  if (json is Map) {
    for (final key in const [
      'songs',
      'data',
      'list',
      'result',
      'results',
      'items',
      'tracks',
      'musics',
    ]) {
      final value = json[key];
      if (value is List && (value.isEmpty || value.first is Map)) return value;
      if (value is Map) {
        final inner = extractSongList(value, depth + 1);
        if (inner != null) return inner;
      }
    }
    for (final value in json.values) {
      if (value is Map) {
        final inner = extractSongList(value, depth + 1);
        if (inner != null) return inner;
      }
    }
  }
  return null;
}

String? pickString(Map item, List<String> keys) {
  for (final key in keys) {
    final value = item[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}

Duration? parseDurationOf(Map<String, Object?> map) {
  for (final key in const ['duration', 'interval', 'length', 'time', 'dt']) {
    final value = map[key];
    if (value is num && value > 0) {
      return value > 10000
          ? Duration(milliseconds: value.toInt())
          : Duration(seconds: value.toInt());
    }
    if (value is String) {
      final parts = value.split(':');
      if (parts.length == 2) {
        final m = int.tryParse(parts[0]);
        final s = int.tryParse(parts[1]);
        if (m != null && s != null) return Duration(minutes: m, seconds: s);
      }
      final asInt = int.tryParse(value);
      if (asInt != null && asInt > 0) {
        return asInt > 10000
            ? Duration(milliseconds: asInt)
            : Duration(seconds: asInt);
      }
    }
  }
  return null;
}

/// 宽松把一条 JSON 记录映射成 Song。
///
/// [requirePlayUrl]：是否要求必须有直链。静态配置源要求（没有直链点了也放不出），
/// JS 源也要求（插件通常在 search 里就能给出 url；给不出说明还需要 getMediaSource，
/// 本版不假装支持）。
Song? songFromJson(
  Object? raw,
  AudioSourceConfig config, {
  bool requirePlayUrl = true,
}) {
  if (raw is! Map) return null;
  final map = raw.map((k, v) => MapEntry('$k', v));
  final title = pickString(map, const [
    'title',
    'name',
    'songname',
    'songName',
    'song',
    'trackName',
    'musicName',
  ]);
  if (title == null) return null;
  final playUrl = pickString(map, const [
    'url',
    'playUrl',
    'play_url',
    'src',
    'source',
    'audio',
    'streamUrl',
    'location',
  ]);
  if (requirePlayUrl && (playUrl == null || !playUrl.startsWith('http'))) {
    return null;
  }
  final id = pickString(map, const ['id', 'songId', 'songid', 'mid', 'hash']) ??
      playUrl?.hashCode.toString() ??
      title.hashCode.toString();
  final artist = pickString(map, const [
    'artist',
    'singer',
    'author',
    'artists',
    'singerName',
  ]);
  final album = pickString(map, const ['album', 'albumName', 'album_name']);
  final cover = pickString(map, const [
    'pic',
    'cover',
    'coverUrl',
    'artwork',
    'albumPic',
    'image',
  ]);
  // v0.17：插件 getMediaSource 可能同时给 headers（防盗链 / Referer / UA），
  // 丢掉就会出现“有直链却放不出”：搜索能出结果、点一首后整队列报错。
  Map<String, String>? httpHeaders;
  final rawHeaders = map['headers'];
  if (rawHeaders is Map) {
    final h = <String, String>{};
    rawHeaders.forEach((k, v) {
      final kk = '$k'.trim();
      final vv = '$v'.trim();
      if (kk.isNotEmpty && vv.isNotEmpty) h[kk] = vv;
    });
    if (h.isNotEmpty) httpHeaders = h;
  }
  return Song(
    songId: 'online:${config.sourceId}:$id',
    title: title,
    artist: artist,
    album: album,
    duration: parseDurationOf(map),
    playableUri: PlayableUri(
      uri: playUrl ?? 'source://${config.sourceId}/$id',
      sourceType: PlaySourceType.importedSource,
      sourceId: config.sourceId,
    ),
    coverUri: cover,
    sourceTag: config.name,
    httpHeaders: httpHeaders,
  );
}
