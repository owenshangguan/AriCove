// 数据层/取数仓库：SMB 串流桥（v0.18.0）。
//
// 为什么需要它：播放内核（mpv）只会拉 http/file 地址，不会说 SMB；而 NAS
// 上的歌可能有几百 MB，不能“先下完再放”。所以在本机 loopback 起一个只读
// 的小 HTTP 服务，把 Range 请求映射成 SMB 的随机读（setPosition + read）。
//
// 安全：只监听 127.0.0.1，端口随机，只服务 GET/HEAD，只读共享内文件。

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import '../../核心层/工具/应用日志.dart';
import 'smb仓库.dart';

class SmbStreamBridge {
  SmbStreamBridge._();

  static final SmbStreamBridge instance = SmbStreamBridge._();

  HttpServer? _server;
  int _port = 0;

  Future<int> ensureStarted() async {
    final existing = _server;
    if (existing != null) return _port;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    _port = server.port;
    server.listen(
      (request) {
        unawaited(_handle(request));
      },
      onError: (Object e) {
        AppLog.w('smb', '串流桥监听异常', detail: '$e');
      },
      cancelOnError: false,
    );
    AppLog.i('smb', 'SMB 串流桥已启动', detail: '127.0.0.1:$_port');
    return _port;
  }

  /// 把共享内相对路径包装成本机可播的 http 地址。
  Future<String> urlFor(String relPath) async {
    final port = await ensureStarted();
    return 'http://127.0.0.1:$port/smb?p=${Uri.encodeQueryComponent(relPath)}';
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    SmbClient? client;
    RandomAccessFile? raf;
    try {
      if (request.uri.path != '/smb') {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
        await response.close();
        return;
      }
      final rel = request.uri.queryParameters['p'] ?? '';
      if (rel.isEmpty) {
        response.statusCode = HttpStatus.badRequest;
        await response.close();
        return;
      }
      final config = await SmbConfig.load();
      if (!config.isConfigured) {
        response.statusCode = HttpStatus.serviceUnavailable;
        response.write('SMB 未配置');
        await response.close();
        return;
      }
      client = SmbClient(config);
      final int total = await client.sizeOf(rel);
      if (total <= 0) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }

      var start = 0;
      var end = total - 1;
      var partial = false;
      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
        final spec = rangeHeader.substring('bytes='.length).split(',').first.trim();
        final dash = spec.indexOf('-');
        if (dash >= 0) {
          final startText = spec.substring(0, dash).trim();
          final endText = spec.substring(dash + 1).trim();
          if (startText.isEmpty && endText.isNotEmpty) {
            final suffix = int.tryParse(endText) ?? 0;
            if (suffix > 0) {
              start = math.max(0, total - suffix);
              partial = true;
            }
          } else {
            final s = int.tryParse(startText);
            final e = int.tryParse(endText);
            if (s != null) {
              start = s;
              partial = true;
            }
            if (e != null && e >= start) end = e;
          }
        }
      }
      if (start >= total) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
        await response.close();
        return;
      }
      if (end >= total) end = total - 1;
      final length = end - start + 1;

      response.statusCode = partial ? HttpStatus.partialContent : HttpStatus.ok;
      response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      response.headers.set(HttpHeaders.contentTypeHeader, _mimeOf(rel));
      response.headers.set(HttpHeaders.contentLengthHeader, '$length');
      if (partial) {
        response.headers.set(
            HttpHeaders.contentRangeHeader, 'bytes $start-$end/$total');
      }
      if (request.method == 'HEAD') {
        await response.close();
        return;
      }

      raf = await client.openRaw(rel);
      await raf.setPosition(start);
      var remaining = length;
      while (remaining > 0) {
        final want = math.min(131072, remaining);
        List<int> chunk;
        try {
          chunk = await raf.read(want);
        } catch (_) {
          break;
        }
        if (chunk.isEmpty) break;
        response.add(chunk);
        remaining -= chunk.length;
        await response.flush();
      }
      await response.close();
    } catch (e) {
      AppLog.w('smb', '串流失败', detail: '$e');
      try {
        response.statusCode = HttpStatus.internalServerError;
        await response.close();
      } catch (_) {}
    } finally {
      try {
        await raf?.close();
      } catch (_) {}
      await client?.close();
    }
  }

  static String _mimeOf(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.mp3')) return 'audio/mpeg';
    if (lower.endsWith('.m4a') || lower.endsWith('.aac')) return 'audio/mp4';
    if (lower.endsWith('.flac')) return 'audio/flac';
    if (lower.endsWith('.wav')) return 'audio/wav';
    if (lower.endsWith('.ogg') || lower.endsWith('.opus')) return 'audio/ogg';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    return 'application/octet-stream';
  }
}
