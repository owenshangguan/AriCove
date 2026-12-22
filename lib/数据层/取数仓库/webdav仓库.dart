// 数据层/取数仓库：WebDAV 仓库（v0.12 批次补齐完整链路）。
//
// 用户反馈：之前只实现了"测试连接（PROPFIND 握手 207）"，保存后没有
// 浏览与播放链路。本文件补齐：
//   · PROPFIND Depth:1 列目录（轻量正则解析 multistatus XML，不引 XML 依赖）；
//   · 子文件夹下钻（调用方拼 path 逐层 list）；
//   · 过滤音频文件 → href 拼成可播放直链（Basic 鉴权头随 Song.httpHeaders 下发）；
//   · 发现同目录 .lrc（预下载进歌词缓存）与常见封面图（cover/front/folder）。
//
// 测试环境：http://192.168.31.27:8090 匿名，根目录有 海市蜃楼.mp3。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../核心层/本地存储/密钥存储.dart';

import '../../核心层/工具/应用日志.dart';
import '../数据模型/歌曲模型.dart';
import '../格式分流/平台音频格式表.dart' show AudioFormat, AudioFormatInfo;
import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/多语言/多语言服务.dart';

/// WebDAV 连接配置（存本机，不上传）。
class WebdavConfig {
  const WebdavConfig({
    required this.url,
    this.user = '',
    this.pass = '',
  });

  final String url;
  final String user;
  final String pass;

  bool get isConfigured => url.trim().isNotEmpty;

  /// 当前 WebDAV 密码在系统密钥库里的键（v1.0.5）。
  static const String secretKey = 'webdav/current';

  /// Basic 鉴权头（匿名时返回 null）。
  Map<String, String>? get authHeaders {
    if (user.isEmpty && pass.isEmpty) return null;
    final token = base64Encode(utf8.encode('$user:$pass'));
    return {'Authorization': 'Basic $token'};
  }

  static Future<WebdavConfig> load() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return const WebdavConfig(url: '');
    try {
      final raw = await store.readJson(SettingsKeys.webdav);
      if (raw is! Map) return const WebdavConfig(url: '');
      var pass = raw['pass'] as String? ?? '';
      // v1.0.5：密码优先取系统密钥库；设置文件里只留空占位（旧版明文仍兼容）。
      if (pass.isEmpty) {
        pass = await SecretVault.instance.read(secretKey) ?? '';
      }
      return WebdavConfig(
        url: raw['url'] as String? ?? '',
        user: raw['user'] as String? ?? '',
        pass: pass,
      );
    } catch (_) {
      return const WebdavConfig(url: '');
    }
  }

  Future<void> save() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    // v1.0.5：密码进系统密钥库；普通设置文件里不再落明文。
    if (pass.isEmpty) {
      await SecretVault.instance.delete(secretKey);
      await store.writeJson(SettingsKeys.webdav, <String, Object?>{
        'url': url.trim(),
        'user': user,
        'pass': '',
      });
      return;
    }
    final kept = await SecretVault.instance.write(secretKey, pass);
    await store.writeJson(SettingsKeys.webdav, <String, Object?>{
      'url': url.trim(),
      'user': user,
      // 密钥库不可用时才回退明文（桌面无原生实现且兜底写失败）。
      'pass': kept ? '' : pass,
    });
  }
}

/// 一个 WebDAV 条目（文件或目录）。
class WebdavEntry {
  const WebdavEntry({
    required this.name,
    required this.path,
    required this.isDir,
    this.sizeBytes = 0,
  });

  /// 显示名（不带路径）。
  final String name;

  /// 相对服务器根的完整路径（以 `/` 开头；目录以 `/` 结尾）。
  final String path;

  final bool isDir;
  final int sizeBytes;
}

/// WebDAV 客户端（每次请求独立建连——浏览页低频操作，简单可靠优先）。
class WebdavClient {
  WebdavClient(this.config);

  final WebdavConfig config;

  HttpClient _newClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = 'AriCove/0.12.0 (webdav)';

  Uri uriOf(String path) {
    final base = config.url.trim().replaceAll(RegExp(r'/+$'), '');
    final encoded = path
        .split('/')
        .where((s) => s.isNotEmpty)
        .map(Uri.encodeComponent)
        .join('/');
    return Uri.parse('$base/$encoded');
  }

  HttpClientRequest _prepare(HttpClientRequest request) {
    final headers = config.authHeaders;
    if (headers != null) {
      request.headers.set('Authorization', headers['Authorization']!);
    }
    return request;
  }

  /// 列目录（PROPFIND Depth:1）。失败抛 [WebdavException]。
  Future<List<WebdavEntry>> list(String path) async {
    final client = _newClient();
    try {
      final request = _prepare(await client.openUrl('PROPFIND', uriOf(path)));
      request.headers.set('Depth', '1');
      final response =
          await request.close().timeout(const Duration(seconds: 12));
      if (response.statusCode != 207) {
        await response.drain<void>();
        throw WebdavException(
          t('列目录失败：HTTP {0}{1}').replaceAll('{0}', '${response.statusCode}').replaceAll('{1}', '${response.statusCode == 401 ? t('（账号或密码不对）') : ''}'),
        );
      }
      final xml = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 12));
      return _parseMultistatus(xml);
    } on SocketException {
      throw WebdavException(t('连不上服务器：请检查网络与地址'));
    } on TimeoutException {
      throw WebdavException(t('服务器响应超时'));
    } finally {
      client.close(force: true);
    }
  }

  /// GET 一个小文本文件（同目录 .lrc 预下载用）；失败返回 null。
  Future<String?> fetchText(String path) async {
    final client = _newClient();
    try {
      final request = _prepare(await client.openUrl('GET', uriOf(path)));
      final response =
          await request.close().timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) {
        await response.drain<void>();
        return null;
      }
      return await response.transform(utf8.decoder).join();
    } catch (e) {
      AppLog.d('webdav', '读取文本失败 $path', detail: '$e');
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// 某文件的**可播放直链 URL**（鉴权走 [WebdavConfig.authHeaders] 随歌下发）。
  String streamUrl(String path) => uriOf(path).toString();

  /// 把某目录整理成歌曲列表（过滤音频 + 拼直链 + 封面 + 鉴权头）。
  List<Song> songsOfDirectory(List<WebdavEntry> entries) {
    final audio = entries
        .where((e) => !e.isDir && _isAudio(e.name))
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    // 同目录常见封面图（WebDAV 音乐目录的惯例：cover.jpg / front.png 等）。
    final coverEntry = entries
        .where((e) => !e.isDir && _isImage(e.name) && _looksLikeCover(e.name))
        .firstOrNull;
    return <Song>[
      for (final e in audio)
        Song(
          songId: 'webdav:${e.path}',
          title: e.name.replaceAll(_audioExtRegex, ''),
          artist: 'WebDAV',
          playableUri: PlayableUri(
            uri: streamUrl(e.path),
            sourceType: PlaySourceType.importedSource,
            sourceId: 'webdav',
          ),
          coverUri: coverEntry == null ? null : streamUrl(coverEntry.path),
          sourceTag: 'WebDAV',
          audioFormat: _formatOfName(e.name),
          localFilePath: null,
          httpHeaders: config.authHeaders,
        ),
    ];
  }

  /// 递归列出服务器上**所有**音频歌曲（v0.16.3：全局搜索框搜 WebDAV 用）。
  ///
  /// 逐目录 PROPFIND Depth:1 下钻；某个子目录列取失败就跳过（不影响其余）。
  /// 结果在调用方缓存，避免每次敲字都重走网络。
  Future<List<Song>> listAllSongs() async {
    final all = <Song>[];
    final visited = <String>{};
    Future<void> walk(String path) async {
      if (!visited.add(path)) return;
      List<WebdavEntry> entries;
      try {
        entries = await list(path);
      } catch (_) {
        return; // 单个目录失败不影响整棵树
      }
      all.addAll(songsOfDirectory(entries));
      for (final e in entries.where((e) => e.isDir)) {
        await walk(e.path);
      }
    }
    await walk('/');
    return all;
  }

  /// 同目录 .lrc 映射：音频文件名 → lrc 条目（有的话）。
  Map<String, WebdavEntry> lrcMapOf(List<WebdavEntry> entries) {
    final lrcs = entries
        .where((e) => !e.isDir && e.name.toLowerCase().endsWith('.lrc'))
        .toList();
    if (lrcs.isEmpty) return const {};
    final out = <String, WebdavEntry>{};
    for (final audio in entries.where((e) => !e.isDir && _isAudio(e.name))) {
      final stem = audio.name.replaceAll(_audioExtRegex, '');
      for (final lrc in lrcs) {
        final lrcStem =
            lrc.name.replaceAll(RegExp(r'\.lrc$', caseSensitive: false), '');
        if (lrcStem == stem) {
          out[audio.name] = lrc;
          break;
        }
      }
    }
    return out;
  }

  // ── 解析 ──

  /// 轻量解析 multistatus（不引 XML 依赖：WebDAV 返回结构固定）。
  List<WebdavEntry> _parseMultistatus(String xml) {
    final out = <WebdavEntry>[];
    final responseRe = RegExp(
        r'<(?:[\w.-]+:)?response>(.*?)</(?:[\w.-]+:)?response>',
        dotAll: true);
    final hrefRe = RegExp(r'<(?:[\w.-]+:)?href>(.*?)</(?:[\w.-]+:)?href>',
        dotAll: true);
    final sizeRe = RegExp(r'<(?:[\w.-]+:)?getcontentlength>\s*(\d+)');
    final collectionRe =
        RegExp(r'<(?:[\w.-]+:)?collection\s*/?>', dotAll: true);
    final base = config.url.trim().replaceAll(RegExp(r'/+$'), '');
    final baseUri = Uri.parse(base);
    final basePath =
        baseUri.path.endsWith('/') ? baseUri.path : '${baseUri.path}/';

    for (final m in responseRe.allMatches(xml)) {
      final block = m.group(1)!;
      final hrefMatch = hrefRe.firstMatch(block);
      if (hrefMatch == null) continue;
      var href = hrefMatch.group(1)?.trim() ?? '';
      if (href.isEmpty) continue;
      // href 可能是完整 URL 或相对路径；统一解码成"相对根路径"。
      if (href.startsWith('http')) {
        href = Uri.parse(href).path;
      }
      href = Uri.decodeComponent(href);
      final isDir = collectionRe.hasMatch(block);
      final sizeMatch = sizeRe.firstMatch(block);
      final size = sizeMatch == null ? 0 : int.tryParse(sizeMatch.group(1)!) ?? 0;

      // 归一：确保以 basePath 开头、目录以 / 结尾。
      var rel = href;
      if (rel.startsWith(basePath)) {
        rel = rel.substring(basePath.length - 1); // 保留开头 /
      } else if (!rel.startsWith('/')) {
        rel = '/$rel';
      }
      if (isDir && !rel.endsWith('/')) rel = '$rel/';
      final name = rel.endsWith('/')
          ? rel.substring(0, rel.length - 1).split('/').last
          : rel.split('/').last;
      if (name.isEmpty) continue; // Depth:1 会包含请求路径自身——跳过
      out.add(WebdavEntry(
        name: name,
        path: rel,
        isDir: isDir,
        sizeBytes: size,
      ));
    }
    // 目录在前、文件在后；各自按名排序。
    out.sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return out;
  }

  static final RegExp _audioExtRegex =
      RegExp(r'\.(m4a|mp3|aac|wav|flac|ogg|opus|amr|3gp)$', caseSensitive: false);

  static bool _isAudio(String name) => _audioExtRegex.hasMatch(name);

  static bool _isImage(String name) =>
      RegExp(r'\.(jpe?g|png|webp)$', caseSensitive: false).hasMatch(name);

  static bool _looksLikeCover(String name) {
    final lower = name.toLowerCase();
    return lower.startsWith('cover') ||
        lower.startsWith('front') ||
        lower.startsWith('folder') ||
        lower.startsWith('albumart');
  }

  /// 扩展名 → AudioFormat（与扫描端同一份映射表的轻量版）。
  static AudioFormat? _formatOfName(String name) {
    final lower = name.toLowerCase();
    for (final format in AudioFormat.values) {
      for (final ext in format.extensions) {
        if (lower.endsWith('.${ext.toLowerCase()}')) return format;
      }
    }
    return null;
  }
}

/// WebDAV 操作失败（中文原因，界面直接展示）。
class WebdavException implements Exception {
  const WebdavException(this.message);
  final String message;

  @override
  String toString() => message;
}
