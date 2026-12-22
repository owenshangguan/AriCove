// 数据层/取数仓库：在线音源搜索（静态配置源 + JS 沙箱源）。
//
// 用户反馈（第十批）："音源已经导入了 已经打开了，搜索界面还是说没有导入音源，
// 音源导入之后 自动检测一下它能不能用，能不能搜到东西。"
//
// 之前的问题很直接：搜索卡片的"音源区"是**写死的 EmptyHint**（永远显示
// "尚未导入在线音源"），既不读已导入的源，也不发任何请求。所以用户导入了、
// 启用了、甚至脚本都买好了，界面还是那句话。
//
// 本文件做三件事：
//   1. probe()：对某个源做一次轻量探测（能不能连上、返回结构认不认），
//      导入后与用户点"检测"时调用，结果落盘供列表展示；
//   2. search()：按配置里的搜索接口发一次 GET，把 JSON 宽松映射成 Song；
//   3. JS 源：交给 JsSourceSandbox（WebView 沙箱）执行脚本的 search 函数。
//
// 协议边界（诚实说明，不假装万能）：
//   · 静态源支持"GET 一个返回 JSON 列表的接口"，字段名做宽松识别；
//   · 需要 POST / 需要签名 / 需要多步解密的老式接口，本版不支持，
//     会在源列表里明确标注"该源需要签名接口，当前版本无法直接搜索"。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../核心层/工具/应用日志.dart';
import '../数据模型/歌曲模型.dart';
import '../数据模型/音源配置模型.dart';
import 'js源沙箱.dart';
import '音源探测模型.dart';

export '音源探测模型.dart';
import '音源结果映射.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 一次在线搜索的结果。
class OnlineSearchOutcome {
  const OnlineSearchOutcome({
    required this.songs,
    required this.sourceName,
    this.error,
    this.skipped = 0,
  });

  final List<Song> songs;
  final String sourceName;
  final String? error;

  /// 结构认得、但缺少可播放地址而跳过的条数。
  final int skipped;
}

class OnlineSourceSearchService {
  const OnlineSourceSearchService._();

  static const String _userAgent = 'AriCove/0.10 (local music player)';

  /// 探测一个源（导入后自动调用一次）。
  static Future<SourceProbeResult> probe(AudioSourceConfig config) async {
    try {
      if (config.kind == SourceKind.jsSandbox) {
        final body = config.scriptBody ?? '';
        if (body.trim().isEmpty) {
          return SourceProbeResult(
            status: SourceProbeStatus.sandboxUnavailable,
            message: t('JS 脚本正文没有保存下来，请重新导入这个脚本'),
          );
        }
        // await 后沙箱异常才会落进本方法的 catch（否则返回裸 Future 逃逸）。
        return await JsSourceSandbox.instance.probe(config);
      }

      final endpoint = _endpointOf(config.configJson, config.sourceUrl);
      if (endpoint == null) {
        return SourceProbeResult(
          status: SourceProbeStatus.notConfigured,
          message: t('配置里没有搜索接口地址（searchUrl / api / url 都没有）'),
        );
      }
      // 探测用一个常见的词，实际能不能搜到取决于源本身。
      final uri = _buildUri(endpoint, _keywordParamOf(config.configJson), 'test', 1);
      final response = await _getJson(uri, _headersOf(config.configJson));
      if (response.networkError) {
        return SourceProbeResult(
          status: SourceProbeStatus.unreachable,
          message: t('连不上：{0}').replaceAll('{0}', '${response.error ?? t('网络错误')}'),
          at: DateTime.now(),
        );
      }
      if (response.statusCode != null &&
          (response.statusCode! < 200 || response.statusCode! >= 300)) {
        return SourceProbeResult(
          status: SourceProbeStatus.unreachable,
          message: t('服务器返回 {0}（可能需要签名或已失效）').replaceAll('{0}', '${response.statusCode}'),
          at: DateTime.now(),
        );
      }
      final list = extractSongList(response.json);
      if (list == null) {
        return SourceProbeResult(
          status: SourceProbeStatus.badResponse,
          message: t('能连上，但返回的不是歌曲列表结构（可能需要签名接口）'),
          at: DateTime.now(),
        );
      }
      return SourceProbeResult(
        status: SourceProbeStatus.ok,
        message: t('可用：接口能连上，返回 {0} 条样例').replaceAll('{0}', '${list.length}'),
        sampleCount: list.length,
        at: DateTime.now(),
      );
    } catch (e) {
      AppLog.w('source', '音源探测异常', detail: '${config.name}: $e');
      return SourceProbeResult(
        status: SourceProbeStatus.unreachable,
        message: t('探测失败：{0}').replaceAll('{0}', '${e}'),
        at: DateTime.now(),
      );
    }
  }

  /// 在某个源里搜歌。
  static Future<OnlineSearchOutcome> search(
    AudioSourceConfig config,
    String keyword, {
    int limit = 30,
  }) async {
    final word = keyword.trim();
    if (word.isEmpty) {
      return OnlineSearchOutcome(
        songs: const [],
        sourceName: config.name,
        error: t('关键词是空的'),
      );
    }
    try {
      if (config.kind == SourceKind.jsSandbox) {
        final body = config.scriptBody ?? '';
        if (body.trim().isEmpty) {
          return OnlineSearchOutcome(
            songs: const [],
            sourceName: config.name,
            error: t('脚本正文缺失，请重新导入'),
          );
        }
        final songs = await JsSourceSandbox.instance.search(config, word, limit: limit);
        return OnlineSearchOutcome(songs: songs, sourceName: config.name);
      }

      final endpoint = _endpointOf(config.configJson, config.sourceUrl);
      if (endpoint == null) {
        return OnlineSearchOutcome(
          songs: const [],
          sourceName: config.name,
          error: t('配置里没有搜索接口地址'),
        );
      }
      final uri = _buildUri(endpoint, _keywordParamOf(config.configJson), word, 1);
      final response = await _getJson(uri, _headersOf(config.configJson));
      if (response.networkError) {
        return OnlineSearchOutcome(
          songs: const [],
          sourceName: config.name,
          error: t('连不上：{0}').replaceAll('{0}', '${response.error ?? t('网络错误')}'),
        );
      }
      final list = extractSongList(response.json);
      if (list == null) {
        return OnlineSearchOutcome(
          songs: const [],
          sourceName: config.name,
          error: t('返回结构无法识别（该源可能需要签名接口）'),
        );
      }
      final songs = <Song>[];
      var skipped = 0;
      for (final item in list) {
        final song = songFromJson(item, config);
        if (song == null) {
          skipped++;
          continue;
        }
        songs.add(song);
        if (songs.length >= limit) break;
      }
      return OnlineSearchOutcome(
        songs: songs,
        sourceName: config.name,
        skipped: skipped,
      );
    } catch (e) {
      AppLog.w('source', '在线搜索异常', detail: '${config.name}: $e');
      return OnlineSearchOutcome(
        songs: const [],
        sourceName: config.name,
        error: '$e',
      );
    }
  }

  // ── 配置解析 ──

  /// 找搜索接口地址：配置里常见好几种写法，按优先级取第一个像样的。
  static String? _endpointOf(Map<String, Object?>? config, String fallbackUrl) {
    if (config != null) {
      for (final key in const [
        'searchUrl',
        'search_url',
        'searchEndpoint',
        'search',
        'apiSearch',
        'api',
        'apiUrl',
        'baseUrl',
        'base_url',
        'url',
        'host',
      ]) {
        final value = config[key];
        if (value is String && value.trim().isNotEmpty) {
          var text = value.trim();
          if (!text.startsWith('http')) {
            // baseUrl 常见写法是 "https://x.com/api"，也可能只给域名。
            if (text.contains('.')) {
              text = 'https://$text';
            } else {
              continue;
            }
          }
          // baseUrl 没有搜索路径时补一个最常见的 /search（不确定就如实失败）。
          if (key == 'baseUrl' || key == 'base_url' || key == 'host') {
            if (!text.contains('search') && !text.contains('{')) {
              text = '${text.replaceAll(RegExp(r'/+$'), '')}/search';
            }
          }
          return text;
        }
      }
      // 嵌套一层的情况：{ api: { search: "..." } }
      for (final key in const ['api', 'request', 'http']) {
        final nested = config[key];
        if (nested is Map) {
          final found = _endpointOf(
            nested.map((k, v) => MapEntry('$k', v)),
            fallbackUrl,
          );
          if (found != null) return found;
        }
      }
    }
    // 最后退到用户导入时填的地址（很多简单源就是"配置地址=接口地址"）。
    final url = fallbackUrl.trim();
    if (url.startsWith('http')) return url;
    return null;
  }

  static String _keywordParamOf(Map<String, Object?>? config) {
    if (config != null) {
      for (final key in const ['keywordParam', 'keyword_param', 'param', 'searchParam']) {
        final v = config[key];
        if (v is String && v.trim().isNotEmpty) return v.trim();
      }
    }
    return 'keyword';
  }

  static Map<String, String> _headersOf(Map<String, Object?>? config) {
    final out = <String, String>{};
    if (config == null) return out;
    final raw = config['headers'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        final value = entry.value;
        if (value is String) out['${entry.key}'] = value;
      }
    }
    return out;
  }

  /// 拼搜索 URL：优先占位替换，其次追加 query。
  static Uri _buildUri(String endpoint, String keywordParam, String keyword, int page) {
    final encoded = Uri.encodeQueryComponent(keyword);
    var text = endpoint;
    final hasPlaceholder = RegExp(
      r'\{(keyword|kw|query|q|word|page)\}',
      caseSensitive: false,
    ).hasMatch(text);
    if (hasPlaceholder) {
      text = text
          .replaceAll(RegExp(r'\{keyword\}', caseSensitive: false), encoded)
          .replaceAll(RegExp(r'\{kw\}', caseSensitive: false), encoded)
          .replaceAll(RegExp(r'\{query\}', caseSensitive: false), encoded)
          .replaceAll(RegExp(r'\{q\}', caseSensitive: false), encoded)
          .replaceAll(RegExp(r'\{word\}', caseSensitive: false), encoded)
          .replaceAll(RegExp(r'\{page\}', caseSensitive: false), '$page');
      return Uri.parse(text);
    }
    final uri = Uri.parse(text);
    return uri.replace(queryParameters: {
      ...uri.queryParameters,
      keywordParam: keyword,
      if (uri.queryParameters.containsKey('page')) 'page': '$page',
    });
  }

  // ── HTTP ──

  static Future<_HttpResult> _getJson(Uri uri, Map<String, String> headers) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..userAgent = _userAgent;
    try {
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 10));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      headers.forEach(request.headers.set);
      final response = await request.close().timeout(const Duration(seconds: 12));
      final status = response.statusCode;
      final body = await response.transform(utf8.decoder).join();
      if (status < 200 || status >= 300) {
        return _HttpResult(null, statusCode: status);
      }
      if (body.trim().isEmpty) return _HttpResult(null, statusCode: status);
      try {
        return _HttpResult(jsonDecode(body), statusCode: status);
      } on FormatException {
        return _HttpResult(null, statusCode: status);
      }
    } catch (e) {
      return _HttpResult(null, networkError: true, error: '$e');
    } finally {
      client.close(force: true);
    }
  }
}

class _HttpResult {
  const _HttpResult(
    this.json, {
    this.statusCode,
    this.networkError = false,
    this.error,
  });

  final Object? json;
  final int? statusCode;
  final bool networkError;
  final String? error;
}
