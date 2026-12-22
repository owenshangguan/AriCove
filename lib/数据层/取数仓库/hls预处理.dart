// 数据层/取数仓库：HLS（m3u8）播放前预处理。
//
// 起因（用户 20261215 真机日志，音源搜到的 bilibili 歌播不了）：
//   · 播放列表里的密钥是**内联地址**
//     `#EXT-X-KEY:METHOD=AES-128,URI="data:text/plain;base64,..."`；
//     ffmpeg 先以 "Filename extension of ... is blocked for security
//     reasons"（提示可设 allowed_extensions=ALL）拒绝打开它，接着
//     "hls: Error when loading first segment ...m4s"、
//     "HTTP response: End of file"、`avformat_open_input() failed`。
//   · 同一批分段地址用 ffmpeg/mpv 默认 UA 直接请求会被 CDN 拒绝：
//     实测（20261215，同一条在有效期内的地址）不带请求头 → 403，
//     只带 UA → 206 有数据。所以 Referer/UA 必须跟着"分段请求"走。
//
// 做法：不把安全开关整机放开，而是把 HLS 收进我们自己的代码里：
//   1. 由本类拉 m3u8（带音源给的请求头，缺了按音源补一套保守默认值）；
//   2. 内联 data: 密钥落成本地 16 字节密钥文件，URI 改写成该文件；
//      若内联数据其实是 `pssh` 盒（Widevine/PlayReady 的 DRM 初始化
//      数据 bilibili "/drm/" 变体就是这么给的），那 mpv/ffmpeg 根本解不开，
//      这里直接给出明确原因，不让它反复重试、也不再静默；
//   3. 相对分段地址一律补成绝对地址（mpv 拿到的是本地播放列表，相对地址
//      会解析到本地目录，必然 404/EOF）；
//   4. 播放列表落盘成本地 .m3u8 交给 mpv，并且**只对这一条**设
//      demuxer-lavf-o: allowed_extensions=ALL——因为内联密钥的 `.key`
//      扩展名不在 ffmpeg 的默认"安全扩展名"白名单里。放开的面是我们
//      自己生成、分段只可能是 http(s) 的播放列表，不是"任何远端播放列表
//      都能读本地文件"。
//
// 边界（不吹）：本类不改写 mpv 的全局策略，也不做 AES 解密；它只保证
// 密钥与分段能被正确取到。源本身是 DRM 流时，如实报错。

import 'dart:convert';
import 'dart:io';

import 'package:mpv_audio_kit/mpv_audio_kit.dart';

/// HLS 预处理结果。
class HlsPrepResult {
  const HlsPrepResult({
    this.media,
    this.reason,
    this.headers,
    this.localPath,
    this.keyCount = 0,
    this.segmentCount = 0,
  });

  /// 可交给 mpv 的本地播放列表（预处理成功时）。
  final Media? media;

  /// 放不了/接管不了的原因（给用户看；成功时为 null）。
  final String? reason;

  /// 实际用于请求的请求头（回传给 mpv，分段请求要用同一套）。
  final Map<String, String>? headers;

  /// 本地播放列表路径（诊断用）。
  final String? localPath;

  final int keyCount;
  final int segmentCount;
}

class HlsPreprocessor {
  HlsPreprocessor._();

  /// 缓存目录（主入口注入应用支持目录；未注入时用系统临时目录）。
  static String? _dirOverride;
  static set cacheDir(String? path) => _dirOverride = path;

  /// 播放列表大小上限（防止拿一个巨大文本把内存吃干）。
  static const int _maxPlaylistBytes = 4 * 1024 * 1024;

  /// 是不是 HLS 播放列表地址（只接管 http(s)，本地文件不碰）。
  static bool looksLikeHls(String uri) {
    if (!(uri.startsWith('http://') || uri.startsWith('https://'))) {
      return false;
    }
    final lower = uri.toLowerCase();
    return lower.contains('.m3u8') || lower.contains('format=m3u8');
  }

  /// 音源没给请求头时补一套保守默认值（只对已知必须带头的域名补 Referer）。
  static Map<String, String> withDefaultHeaders(
      String uri, Map<String, String>? given) {
    final out = <String, String>{...?given};
    bool has(String key) => out.keys.any((k) => k.toLowerCase() == key);
    final host = Uri.tryParse(uri)?.host.toLowerCase() ?? '';
    final bili = host.endsWith('bilivideo.com') ||
        host.endsWith('bilibili.com') ||
        host.endsWith('hdslb.com');
    if (!has('user-agent')) {
      out['User-Agent'] = bili
          ? 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36'
          : 'AriCove/0.18.6';
    }
    if (bili && !has('referer')) out['Referer'] = 'https://www.bilibili.com/';
    return out;
  }

  /// 预处理 [uri] 指向的 HLS 播放列表。
  ///
  /// 永远不抛：接管不了就带 [HlsPrepResult.reason] 返回，由状态层展示。
  static Future<HlsPrepResult> prepare(
      String uri, Map<String, String>? headers) async {
    final dir = _cacheDir();
    final hdrs = withDefaultHeaders(uri, headers);
    if (dir == null) {
      return HlsPrepResult(reason: '本地缓存目录不可用，HLS 播放列表无法落地', headers: hdrs);
    }
    String body;
    try {
      body = await _fetch(uri, hdrs);
    } on _HttpStatusError catch (e) {
      return HlsPrepResult(
        reason: '播放列表请求被拒绝（HTTP ${e.code}）：音源可能要 Referer/UA，或地址已过期',
        headers: hdrs,
      );
    } catch (e) {
      return HlsPrepResult(reason: '播放列表下载失败：$e', headers: hdrs);
    }
    if (!body.contains('#EXTM3U')) {
      // 不是标准 m3u8（有的源直接给单文件）：交回 mpv 自己处理。
      return HlsPrepResult(headers: hdrs);
    }

    final tag = _hashOf(uri);
    final lines = const LineSplitter().convert(body);
    final outLines = <String>[];
    var keyCount = 0;
    var segCount = 0;
    String? fatal;
    for (final raw in lines) {
      final line = raw.trimRight();
      if (line.isEmpty) {
        outLines.add(line);
        continue;
      }
      if (line.startsWith('#')) {
        final uriMatch = RegExp(r'URI="([^"]*)"').firstMatch(line);
        if (uriMatch == null) {
          outLines.add(line);
          continue;
        }
        final value = uriMatch.group(1)!;
        if (value.startsWith('data:')) {
          final decoded = _decodeDataUri(value);
          if (decoded == null) {
            fatal = '播放列表里的内联密钥无法解析（不是合法 base64）';
            break;
          }
          final drm = _drmSystemOf(decoded);
          if (drm != null) {
            fatal = '这个音源给的是 $drm 加密流（bilibili 的 DRM 变体），'
                'mpv 没有 DRM 模块、解不开——换个音源或清晰度再试';
            break;
          }
          final keyFile = File('${dir.path}/key_${tag}_$keyCount.key');
          await keyFile.writeAsBytes(decoded, flush: true);
          keyCount++;
          outLines.add(
              line.replaceFirst('URI="$value"', 'URI="${keyFile.path}"'));
          continue;
        }
        final abs = _absolute(value, uri);
        outLines.add(abs == value
            ? line
            : line.replaceFirst('URI="$value"', 'URI="$abs"'));
        continue;
      }
      // 分段 / 子播放列表地址：本地播放列表里相对地址会解析到本地目录。
      segCount++;
      outLines.add(_absolute(line, uri));
    }
    if (fatal != null) {
      return HlsPrepResult(reason: fatal, headers: hdrs);
    }

    final local = File('${dir.path}/playlist_$tag.m3u8');
    try {
      await local.writeAsString('${outLines.join('\n')}\n', flush: true);
    } catch (e) {
      return HlsPrepResult(reason: '本地播放列表写入失败：$e', headers: hdrs);
    }
    return HlsPrepResult(
      media: Media(
        local.path,
        httpHeaders: hdrs,
        // 只对这一条播放列表生效（file-local 选项，不碰全局策略）。
        demuxerLavfOptions: const <String, String>{'allowed_extensions': 'ALL'},
      ),
      headers: hdrs,
      localPath: local.path,
      keyCount: keyCount,
      segmentCount: segCount,
    );
  }

  static String _absolute(String value, String base) {
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return value;
    }
    if (value.startsWith('data:') || value.startsWith('file:')) return value;
    final b = Uri.tryParse(base);
    if (b == null) return value;
    try {
      return b.resolve(value).toString();
    } catch (_) {
      return value;
    }
  }

  static List<int>? _decodeDataUri(String value) {
    final comma = value.indexOf(',');
    if (comma < 0) return null;
    final meta = value.substring(5, comma);
    final payload = value.substring(comma + 1);
    try {
      if (meta.contains('base64')) {
        return base64Decode(Uri.decodeComponent(payload));
      }
      return utf8.encode(Uri.decodeComponent(payload));
    } catch (_) {
      try {
        return base64Decode(payload);
      } catch (_) {
        return null;
      }
    }
  }

  /// 内联密钥若是 ISO-BMFF 的 `pssh` 盒（Widevine/PlayReady/…），说明这
  /// 根本不是 AES-128 密钥，而是 DRM 初始化数据（首 8 字节 = 长度 + 'pssh'，
  /// 12–28 字节 = 系统 ID）。
  static String? _drmSystemOf(List<int> bytes) {
    if (bytes.length < 28) return null;
    final type = String.fromCharCodes(bytes.sublist(4, 8));
    if (type != 'pssh') return null;
    final sid = bytes
        .sublist(12, 28)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    if (sid == 'edef8ba979d64acea3c827dcd51d21ed') return 'Widevine（DRM）';
    if (sid == '9a04f07998404286ab92e65be0885f95') return 'PlayReady（DRM）';
    return 'DRM';
  }

  static Future<String> _fetch(
      String uri, Map<String, String> headers) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(Uri.parse(uri));
      headers.forEach(req.headers.set);
      final resp = await req.close().timeout(const Duration(seconds: 12));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        await resp.drain<void>();
        throw _HttpStatusError(resp.statusCode);
      }
      final bytes = <int>[];
      await for (final chunk in resp.timeout(const Duration(seconds: 20))) {
        bytes.addAll(chunk);
        if (bytes.length > _maxPlaylistBytes) break;
      }
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      client.close(force: true);
    }
  }

  static String _hashOf(String s) {
    var h = 0xcbf29ce484222325;
    for (final c in s.codeUnits) {
      h ^= c;
      h = (h * 0x100000001b3) & 0x7fffffffffffffff;
    }
    return h.toRadixString(16);
  }

  static Directory? _cacheDir() {
    final base = _dirOverride ?? Directory.systemTemp.path;
    try {
      final d = Directory('$base/hls');
      if (!d.existsSync()) d.createSync(recursive: true);
      return d;
    } catch (_) {
      return null;
    }
  }
}

class _HttpStatusError implements Exception {
  _HttpStatusError(this.code);
  final int code;
  @override
  String toString() => 'HTTP $code';
}
