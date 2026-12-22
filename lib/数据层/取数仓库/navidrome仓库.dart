// 数据层/取数仓库：Navidrome / Subsonic 客户端（v0.18.0）。
//
// 为什么走 Subsonic API：Navidrome、Gonic、Airsonic 都实现了 Subsonic REST，
// 一套请求（token 鉴权 + JSON）能同时覆盖；不需要额外的原生库。
//
// 浏览结构：根 → 歌手（getIndexes，拿不到时回退 getAlbumList2）→ 专辑
//（getMusicDirectory）→ 歌曲。播放用 stream，封面用 getCoverArt。
//
// 边界：只读；账号密码只存本机设置表。

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../../核心层/工具/应用日志.dart';
import '../../核心层/本地存储/设置存储.dart';
import '../数据模型/歌曲模型.dart';
import '../格式分流/平台音频格式表.dart' show AudioFormat, AudioFormatInfo;
import 'smb仓库.dart' show PrivateStorageException;

/// Navidrome 连接配置（存本机，不上传）。
class NavidromeConfig {
  const NavidromeConfig({required this.url, this.user = '', this.pass = ''});

  /// 服务器地址，如 `http://192.168.1.10:4533`。
  final String url;
  final String user;
  final String pass;

  bool get isConfigured => url.trim().isNotEmpty;

  String get baseUrl => url.trim().replaceAll(RegExp(r'/+$'), '');

  Map<String, Object?> toJson() => <String, Object?>{
        'url': url.trim(),
        'user': user.trim(),
        'pass': pass,
      };

  static NavidromeConfig fromJson(Map raw) => NavidromeConfig(
        url: raw['url']?.toString() ?? '',
        user: raw['user']?.toString() ?? '',
        pass: raw['pass']?.toString() ?? '',
      );

  static Future<NavidromeConfig> load() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return const NavidromeConfig(url: '');
    try {
      final raw = await store.readJson(SettingsKeys.navidrome);
      if (raw is! Map) return const NavidromeConfig(url: '');
      return NavidromeConfig.fromJson(raw);
    } catch (_) {
      return const NavidromeConfig(url: '');
    }
  }

  Future<void> save() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    await store.writeJson(SettingsKeys.navidrome, toJson());
  }
}

/// 曲库里的一个条目（歌手 / 专辑 / 歌曲）。
class NavidromeEntry {
  const NavidromeEntry({
    required this.id,
    required this.name,
    required this.isDir,
    this.artist,
    this.album,
    this.durationSec,
    this.suffix,
    this.coverId,
    this.sizeBytes = 0,
  });

  final String id;
  final String name;
  final bool isDir;
  final String? artist;
  final String? album;
  final int? durationSec;
  final String? suffix;
  final String? coverId;
  final int sizeBytes;
}

class NavidromeClient {
  NavidromeClient(this.config);

  final NavidromeConfig config;

  Uri _uri(String method, [Map<String, String> extra = const {}]) {
    final salt = _randomSalt();
    final token = md5.convert(utf8.encode('${config.pass}$salt')).toString();
    final params = <String, String>{
      'u': config.user,
      't': token,
      's': salt,
      'v': '1.16.1',
      'c': 'AriCove',
      'f': 'json',
      ...extra,
    };
    return Uri.parse('${config.baseUrl}/rest/$method')
        .replace(queryParameters: params);
  }

  Future<Map<String, dynamic>> _call(String method,
      [Map<String, String> extra = const {}]) async {
    if (!config.isConfigured) {
      throw const PrivateStorageException('请先填写 Navidrome 服务器地址');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(_uri(method, extra));
      final response =
          await request.close().timeout(const Duration(seconds: 15));
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw PrivateStorageException(
            '服务器返回 HTTP ${response.statusCode}（地址或服务是否正常？）');
      }
      final Object? decoded = jsonDecode(body);
      if (decoded is! Map) {
        throw const PrivateStorageException('服务器返回的不是 Subsonic JSON（地址填对了吗？）');
      }
      final root = decoded['subsonic-response'];
      if (root is! Map) {
        throw const PrivateStorageException('服务器返回格式不对：缺少 subsonic-response');
      }
      final status = root['status']?.toString();
      if (status != 'ok') {
        final err = root['error'];
        final code = err is Map ? err['code']?.toString() : null;
        final message = err is Map ? err['message']?.toString() : null;
        if (code == '40') {
          throw const PrivateStorageException('连接失败：账号或密码不对');
        }
        throw PrivateStorageException(
            '服务器报错${code == null ? '' : '（$code）'}：${message ?? '未知原因'}');
      }
      return Map<String, dynamic>.from(root);
    } on PrivateStorageException {
      rethrow;
    } on SocketException {
      throw const PrivateStorageException('连不上服务器：请检查地址、端口与网络');
    } on TimeoutException {
      throw const PrivateStorageException('服务器响应超时');
    } catch (e) {
      throw PrivateStorageException('请求失败：$e');
    } finally {
      client.close(force: true);
    }
  }

  /// 测试连接；成功返回一句可展示的中文结果。
  Future<String> testConnection() async {
    final root = await _call('ping');
    final version = root['version']?.toString() ?? '?';
    final type = root['type']?.toString();
    final server = (type == null || type.isEmpty) ? 'Subsonic' : type;
    return '连接成功（Subsonic $version）：服务器「$server」可用';
  }

  /// 根层：歌手列表（拿不到歌手时回退专辑列表）。
  Future<List<NavidromeEntry>> rootEntries() async {
    final out = <NavidromeEntry>[];
    try {
      final root = await _call('getIndexes');
      final indexes = root['indexes'];
      if (indexes is Map) {
        final list = indexes['index'];
        if (list is List) {
          for (final bucket in list) {
            if (bucket is! Map) continue;
            final artists = bucket['artist'];
            if (artists is! List) continue;
            for (final artist in artists) {
              if (artist is! Map) continue;
              final id = artist['id']?.toString();
              final name = artist['name']?.toString();
              if (id == null || name == null) continue;
              out.add(NavidromeEntry(id: id, name: name, isDir: true));
            }
          }
        }
      }
    } catch (e) {
      AppLog.d('navidrome', 'getIndexes 不可用，回退专辑列表', detail: '$e');
    }
    if (out.isNotEmpty) return out;

    final root = await _call('getAlbumList2', {
      'type': 'alphabeticalByArtist',
      'size': '500',
      'offset': '0',
    });
    final albums = root['albumList2'];
    if (albums is Map) {
      final list = albums['album'];
      if (list is List) {
        for (final album in list) {
          if (album is! Map) continue;
          final id = album['id']?.toString();
          final name = album['name']?.toString() ?? album['title']?.toString();
          if (id == null || name == null) continue;
          out.add(NavidromeEntry(
            id: id,
            name: name,
            isDir: true,
            artist: album['artist']?.toString(),
            coverId: album['coverArt']?.toString(),
          ));
        }
      }
    }
    return out;
  }

  /// 某个目录 ID 下的子项（歌手→专辑，专辑→歌曲）。
  Future<List<NavidromeEntry>> children(String id) async {
    final root = await _call('getMusicDirectory', {'id': id});
    final directory = root['directory'];
    final out = <NavidromeEntry>[];
    if (directory is Map) {
      final list = directory['child'];
      if (list is List) {
        for (final item in list) {
          if (item is! Map) continue;
          final childId = item['id']?.toString();
          if (childId == null) continue;
          final isDir = item['isDir'] == true;
          final name = item['title']?.toString() ?? item['name']?.toString();
          if (name == null) continue;
          out.add(NavidromeEntry(
            id: childId,
            name: name,
            isDir: isDir,
            artist: item['artist']?.toString(),
            album: item['album']?.toString(),
            durationSec: item['duration'] is num
                ? (item['duration'] as num).toInt()
                : int.tryParse(item['duration']?.toString() ?? ''),
            suffix: item['suffix']?.toString(),
            coverId: item['coverArt']?.toString(),
            sizeBytes: item['size'] is num ? (item['size'] as num).toInt() : 0,
          ));
        }
      }
    }
    out.sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return out;
  }

  /// 播放地址（鉴权参数已在 query 里，不需要额外 HTTP 头）。
  String streamUrl(String id) => _uri('stream', {'id': id}).toString();

  String coverUrl(String id) => _uri('getCoverArt', {'id': id}).toString();

  /// 当前目录的歌曲子项 → 歌曲列表。
  List<Song> songsOf(List<NavidromeEntry> entries) {
    final songs = <Song>[];
    for (final e in entries) {
      if (e.isDir) continue;
      songs.add(Song(
        songId: 'navidrome:${e.id}',
        title: e.name,
        artist: e.artist ?? 'Navidrome',
        album: e.album,
        duration: e.durationSec == null
            ? null
            : Duration(seconds: e.durationSec!),
        playableUri: PlayableUri(
          uri: streamUrl(e.id),
          sourceType: PlaySourceType.importedSource,
          sourceId: 'navidrome',
        ),
        coverUri: e.coverId == null ? null : coverUrl(e.coverId!),
        sourceTag: 'Navidrome',
        audioFormat: _formatOfSuffix(e.suffix),
      ));
    }
    return songs;
  }

  static String _randomSalt() {
    final rnd = Random.secure();
    final sb = StringBuffer();
    for (var i = 0; i < 8; i++) {
      sb.write(rnd.nextInt(16).toRadixString(16));
    }
    return sb.toString();
  }

  static AudioFormat? _formatOfSuffix(String? suffix) {
    if (suffix == null || suffix.isEmpty) return null;
    final lower = suffix.toLowerCase();
    for (final format in AudioFormat.values) {
      for (final ext in format.extensions) {
        if (ext.toLowerCase() == lower) return format;
      }
    }
    return null;
  }
}
