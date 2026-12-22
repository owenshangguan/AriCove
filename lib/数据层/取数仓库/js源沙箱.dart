// 数据层/取数仓库：JS 音源沙箱（Dart 侧）。
//
// 原生实现见 android/.../JsSandboxBridge.kt：独立 WebView 里跑脚本，
// 只提供 CommonJS 垫片、LX（洛雪）接口层与受控 HTTP，不暴露文件系统/设备能力。
//
// 这一层负责：
//   1. 把脚本 + 关键词发给原生，拿回 JSON；
//   2. 兼容 LX 自定义源与插件式源（module.exports.search / platform.search）；
//   3. 把结果映射成 Song（与静态源共用同一套字段识别）；
//   4. 失败一律带可读原因，不假装成功。
//
// v0.17 变更：
//   · 补上 LX（洛雪）接口：之前沙箱根本没给脚本 globalThis.lx，
//      LX 格式的脚本一执行就报「播放器未提供 LX 音源接口」；
//   · 补上两步取播放地址：插件只给元数据时，沙箱内用 getMediaSource /
//     getMusicUrl 再取直链，取到的结果挂在 url 字段上;
//   · LX 自定义源按协议只提供 musicUrl/lyric/pic，不含搜索，
//     探测时直接说明，不再报「脚本执行失败」。
//
// 平台边界：只有 Android 有原生沙箱；其它平台直接返回「当前平台不支持」。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../核心层/工具/应用日志.dart';
import '../数据模型/歌曲模型.dart';
import '../数据模型/歌词插件模型.dart';
import '../数据模型/音源配置模型.dart';
import '音源结果映射.dart';
import '音源探测模型.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 沙箱一次执行的结果。
class _RawRun {
  const _RawRun({this.result, this.error, this.lx});

  final Object? result;
  final String? error;

  /// LX 快照：{sources: {...}, updateAlert: {...}}（非 LX 脚本为 null）。
  final Map<String, Object?>? lx;

  /// LX 声明的平台（tx/kw/kg/wy/mg/local → 显示名）。
  Map<String, String> get lxPlatforms {
    final sources = lx?['sources'];
    if (sources is! Map) return const {};
    final out = <String, String>{};
    sources.forEach((key, value) {
      final name = value is Map ? value['name'] : null;
      out['$key'] = name is String && name.trim().isNotEmpty ? name.trim() : '$key';
    });
    return out;
  }
}

class JsSourceSandbox {
  JsSourceSandbox._();

  static final JsSourceSandbox instance = JsSourceSandbox._();

  static const MethodChannel _channel = MethodChannel('aricove/js');

  bool get supported => Platform.isAndroid;

  /// 探测脚本：能不能跑、是不是 LX 源、能不能拿到结果。
  Future<SourceProbeResult> probe(AudioSourceConfig config) async {
    if (!supported) {
      return SourceProbeResult(
        status: SourceProbeStatus.sandboxUnavailable,
        message: t('当前平台没有 JS 沙箱（只有 Android 版内置）'),
      );
    }
    final run = await _run(config, action: 'probe', keyword: 'test', limit: 5);
    final platforms = run.lxPlatforms;
    if (run.error != null) {
      // LX 源：脚本能正常初始化，只是不提供搜索。这是能力边界，不是脚本报错。
      if (platforms.isNotEmpty) {
        return SourceProbeResult(
          status: SourceProbeStatus.badResponse,
          message: t('这个源已可正常加载：它提供 {0} 的播放地址解析，但不含搜索接口，所以搜不到歌。')
              .replaceAll('{0}', platforms.values.join('、')) +
              '\n' +
              declaredActionText(config.scriptBody ?? ''),
          at: DateTime.now(),
        );
      }
      return SourceProbeResult(
        status: SourceProbeStatus.badResponse,
        message: run.error!,
        at: DateTime.now(),
      );
    }
    final list = extractSongList(run.result);
    if (list == null) {
      return SourceProbeResult(
        status: SourceProbeStatus.badResponse,
        message: t('脚本能跑，但 search 返回的不是歌曲列表'),
        at: DateTime.now(),
      );
    }
    var playable = 0;
    for (final item in list) {
      if (songFromJson(item, config) != null) playable++;
    }
    if (list.isNotEmpty && playable == 0) {
      return SourceProbeResult(
        status: SourceProbeStatus.badResponse,
        message: t('脚本返回了 {0} 条，但都没能拿到播放直链（该插件可能还需要额外的参数或登录状态）')
            .replaceAll('{0}', '${list.length}'),
        sampleCount: list.length,
        at: DateTime.now(),
      );
    }
    return SourceProbeResult(
      status: SourceProbeStatus.ok,
      message: t('可用：脚本运行正常，返回 {0} 条样例').replaceAll('{0}', '${list.length}') +
          '\n' +
          declaredActionText(config.scriptBody ?? ''),
      sampleCount: list.length,
      at: DateTime.now(),
    );
  }

  /// 在 JS 源里搜索。
  Future<List<Song>> search(
    AudioSourceConfig config,
    String keyword, {
    int limit = 30,
  }) async {
    final run = await _run(config, action: 'search', keyword: keyword, limit: limit);
    if (run.error != null) {
      throw JsSandboxException(run.error!);
    }
    final list = extractSongList(run.result);
    if (list == null) {
      throw JsSandboxException(t('脚本返回结构无法识别（不是歌曲列表）'));
    }
    final out = <Song>[];
    for (final item in list) {
      final song = songFromJson(item, config);
      if (song != null) out.add(song);
      if (out.length >= limit) break;
    }
    if (out.isEmpty && list.isNotEmpty) {
      throw JsSandboxException(
        t('脚本返回了 {0} 条，但都没能拿到播放直链；这类插件需要先登录或补参数')
            .replaceAll('{0}', '${list.length}'),
      );
    }
    return out;
  }

  /// 用 LX 源的 musicUrl 动作取播放地址（给后续接歌单/歌听用）。
  ///
  /// [musicInfo] 是 LX 要求的歌曲信息对象（各平台字段不同，原样透传）。
  Future<String> resolveMusicUrl(
    AudioSourceConfig config, {
    required String source,
    required Map<String, Object?> musicInfo,
    String? quality,
  }) async {
    final run = await _run(
      config,
      action: 'musicUrl',
      // LX 自定义源的音质字典是 128k / 320k / flac，传 standard 会被直接报错。
      quality: _lxQuality(quality),
      info: {
        'source': source,
        // 洛雪脚本读的是 info.type，这里也必须给 128k/320k/flac，
        // 否则会报“请使用标准、320k 或 FLAC 音质”（真机：清凉源）。
        'info': {'type': _lxQuality(quality), 'musicInfo': musicInfo},
      },
    );
    if (run.error != null) throw JsSandboxException(run.error!);
    final url = run.result;
    if (url is String && url.startsWith('http')) return url;
    throw JsSandboxException(t('这个源没有返回可用的播放地址'));
  }


  /// LX 自定义源的音质字典是 128k / 320k / flac；
  /// 传 standard 会被脚本直接拒绝（真机：清凉源报“请使用标准、320k 或 FLAC 音质”）。
  String _lxQuality(String? quality) {
    switch ((quality ?? '').toLowerCase()) {
      case '320k':
      case 'high':
        return '320k';
      case 'flac':
      case 'lossless':
        return 'flac';
      default:
        return '128k';
    }
  }
  /// 取歌词（v0.18.5）：与搜索、取播放地址共用同一条通道。
  ///
  /// 超时与错误处理全部沿用 [_run]：原生 30 秒、Dart 36 秒；
  /// 失败带回可读原因，由调用方（歌词插件补全）决定换下一个插件。
  /// 这里只负责把插件原始返回拿回来，归一化交给纯函数（好测）。
  Future<PluginLyricPayload> fetchLyric(
    AudioSourceConfig config, {
    required String keyword,
    required String title,
    String artist = '',
    String album = '',
    Duration? duration,
  }) async {
    final run = await _run(
      config,
      action: 'lyric',
      keyword: keyword,
      info: {
        'title': title,
        'artist': artist,
        'album': album,
        'duration': duration?.inMilliseconds ?? 0,
      },
    );
    if (run.error != null) throw JsSandboxException(run.error!);
    final result = run.result;
    if (result is! Map) {
      throw JsSandboxException(t('插件返回的歌词结构无法识别'));
    }
    String field(String key) {
      final value = result[key];
      return value is String ? value : '';
    }

    return PluginLyricPayload(
      lyric: field('lyric'),
      translation: field('tlyric'),
      enhanced: field('lxlyric'),
      kind: field('kind'),
    );
  }

  /// 歌词能力探测（导入后立刻跑一次，不联网取歌词）。
  ///
  /// 为什么要单独一个动作：直接拿一首歌去试会发网络请求，慢且依赖对方站点；
  /// 这里只执行脚本、看它注册了哪种歌词接口，失败也能马上说清楚。
  Future<PluginLyricCapability> probeLyric(AudioSourceConfig config) async {
    final run = await _run(config, action: 'lyricProbe', keyword: 'test');
    if (run.error != null) return PluginLyricCapability(error: run.error);
    final result = run.result;
    if (result is! Map) {
      return PluginLyricCapability(error: t('插件没有返回能力信息'));
    }
    final sources = result['sources'];
    return PluginLyricCapability(
      pluginStyle: result['plugin'] == true,
      lxStyle: result['lx'] == true,
      lxSources: sources is List
          ? <String>[
              for (final s in sources)
                if (s is String) s,
            ]
          : const <String>[],
    );
  }

  Future<_RawRun> _run(
    AudioSourceConfig config, {
    required String action,
    String keyword = '',
    int limit = 30,
    String quality = 'standard',
    Map<String, Object?>? info,
  }) async {
    final script = config.scriptBody ?? '';
    if (script.trim().isEmpty) {
      return _RawRun(error: t('脚本正文是空的，请重新导入这个脚本'));
    }
    try {
      final args = <String, Object?>{
        'script': script,
        'keyword': keyword,
        'limit': limit,
        'quality': quality,
      };
      if (info != null) args['info'] = jsonEncode(info);
      final raw = await _channel
          .invokeMethod<String>(action, args)
          .timeout(const Duration(seconds: 36));
      if (raw == null || raw.trim().isEmpty) {
        return _RawRun(error: t('沙箱没有返回内容'));
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return _RawRun(result: decoded);
      final lx = decoded['lx'] is Map
          ? Map<String, Object?>.from(decoded['lx'] as Map)
          : null;
      final error = decoded['error'];
      if (error is String && error.isNotEmpty) {
        AppLog.w('js', 'JS 源执行失败', detail: '${config.name}: $error');
        return _RawRun(error: error, lx: lx);
      }
      return _RawRun(result: decoded['result'], lx: lx);
    } on MissingPluginException {
      return _RawRun(error: t('当前安装包没有内置 JS 沙箱（请更新到 v0.10 及以上）'));
    } on TimeoutException {
      return _RawRun(error: t('脚本执行超时（36 秒），已中止'));
    } catch (e) {
      AppLog.w('js', 'JS 沙箱调用异常', detail: '${config.name}: $e');
      return _RawRun(error: t('沙箱调用失败：{0}').replaceAll('{0}', '$e'));
    }
  }
}

/// JS 源搜索失败（带可读原因，界面直接显示）。
class JsSandboxException implements Exception {
  const JsSandboxException(this.message);

  final String message;

  @override
  String toString() => message;
}