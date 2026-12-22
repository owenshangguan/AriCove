// 数据层/取数仓库：在线歌词补全（LRCLIB + lyrics.ovh 双源）。
//
// 背景（用户反馈第 8 条 / 第九批再次反馈）：设置里的「在线歌词补全」开关早就有了，
// 但开启后播放依旧没有歌词。第九批排查出两类原因：
//   1. 之前只有 LRCLIB 一个源，国内网络访问经常超时，而失败被静默吞成"没找到"，
//      用户完全不知道是网络问题还是曲库没有 → 现在**把失败原因分清楚**并回给界面；
//   2. 界面没有任何"重试/联网找歌词"入口，开关开了也没反馈 → 界面补按钮。
//
// 边界不变：只取**纯文本/带时间轴的歌词文本**，不抓音乐、不下载音频，不访问其它接口。
//
// 依赖纪律：用 dart:io 的 HttpClient，不引入 http 包。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../核心层/多语言/多语言服务.dart';
import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/工具/应用日志.dart';
import '歌词插件补全.dart';

/// 在线歌词获取结果状态。
enum OnlineLyricStatus {
  /// 拿到了歌词。
  ok,

  /// 联网成功，但两个库里都没有这首歌。
  notFound,

  /// 网络不可用/超时/被拦（需要提示用户换个网络或稍后再试）。
  networkError,

  /// 用户没打开"在线歌词补全"开关。
  disabled,
}

/// 一次在线歌词获取的结果（带原因，界面据此给准确提示）。
class OnlineLyricResult {
  const OnlineLyricResult(this.status, {this.text, this.detail});

  final OnlineLyricStatus status;
  final String? text;

  /// 具体原因（例如"LRCLIB 超时；备用源 404"），只用于日志与调试展示。
  final String? detail;

  bool get ok => status == OnlineLyricStatus.ok && (text?.isNotEmpty ?? false);

  /// 给用户看的一句话。
  String get message => switch (status) {
        OnlineLyricStatus.ok => t('已从在线歌词库找到歌词'),
        OnlineLyricStatus.notFound =>
          t('搜索了几个歌词库，均未收录这首歌的歌词'),
        OnlineLyricStatus.networkError =>
          t('歌词资源库连接超时，请检查网络或在设置里换一个资源库'),
        OnlineLyricStatus.disabled =>
          t('还没打开「在线歌词补全」开关（设置 → 音源与联网）'),
      };
}

class OnlineLyricsService {
  const OnlineLyricsService._();

  /// v0.16.5：用户自建歌词资源库（LRCLIB 兼容协议）。
  ///
  /// 为什么要它：内置 LRCLIB 在部分网络下超时；用户希望能导入自己的
  /// 歌词/封面渠道。这里只支持 **LRCLIB 兼容**的 base URL（`/api/get`、
  /// `/api/search` 返回同结构 JSON），导入手动填地址，导入后先检测再启用。
  /// 内置库永远保留作为兜底。
  static const String builtinBase = 'https://lrclib.net';

  static List<String> _customSources = const [];
  static bool _sourcesLoaded = false;

  /// 归一化 base URL：去尾部斜杠、只接受 http(s)。
  static String? normalizeBase(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return null;
    if (!s.startsWith('http://') && !s.startsWith('https://')) {
      s = 'https://$s';
    }
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    final uri = Uri.tryParse(s);
    if (uri == null || uri.host.isEmpty) return null;
    return s;
  }

  static Future<List<String>> customSources({bool force = false}) async {
    if (_sourcesLoaded && !force) return _customSources;
    _sourcesLoaded = true;
    final store = SettingsStore.instance;
    if (!store.isAttached) return _customSources;
    try {
      final raw = await store.readJson(SettingsKeys.lyricsSources);
      if (raw is List) {
        _customSources = [
          for (final v in raw)
            if (v is String && normalizeBase(v) != null) normalizeBase(v)!,
        ];
      }
    } catch (_) {}
    return _customSources;
  }

  static Future<void> saveCustomSources(List<String> bases) async {
    final clean = <String>[
      for (final b in bases) if (normalizeBase(b) != null) normalizeBase(b)!,
    ];
    _customSources = clean;
    _sourcesLoaded = true;
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    await store.writeJson(SettingsKeys.lyricsSources, clean);
  }

  /// 检测一个资源库是否可用（3 秒内能拿到响应即视为可用）。
  ///
  /// 返回 (可用, 说明文案)。
  static Future<(bool, String)> testSource(String base) async {
    final normalized = normalizeBase(base);
    if (normalized == null) {
      return (false, t('地址格式不正确，请填写 http(s):// 开头的地址'));
    }
    var reachable = false;
    for (final params in <Map<String, String>>[
      {'q': 'hello'},
      {'track_name': 'hello', 'artist_name': 'adele'},
    ]) {
      final result = await _getJson(_searchUri(Uri.parse(normalized), params),
          timeoutSeconds: 4);
      if (result.statusCode != null) {
        reachable = true;
        break;
      }
      if (result.timeOut) break;
    }
    if (reachable) return (true, t('连接成功，可用于补全歌词'));
    return (false, t('该资源库连接超时或不可用'));
  }

  static Uri _searchUri(Uri base, Map<String, String> params) {
    final prefix = base.path.endsWith('/')
        ? base.path.substring(0, base.path.length - 1)
        : base.path;
    return base.replace(path: '$prefix/api/search', queryParameters: params);
  }

  static Uri _getUri(Uri base, Map<String, String> params) {
    final prefix = base.path.endsWith('/')
        ? base.path.substring(0, base.path.length - 1)
        : base.path;
    return base.replace(path: '$prefix/api/get', queryParameters: params);
  }

  /// LRCLIB 要求带可识别的 User-Agent（便于对方统计，不做追踪）。
  static const String _userAgent = 'AriCove/0.9.8 (local music player)';

  /// 失败冷却（同一首歌 60 秒内不重复打网络；用户手动重试会强制绕过）。
  static final Map<String, DateTime> _failureCooldown = {};

  /// 是否已开启"在线歌词补全"（设置页写入 SettingsKeys.lyricsEnhance）。
  static Future<bool> isEnabled() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return false;
    try {
      final raw = await store.readJson(SettingsKeys.lyricsEnhance);
      return raw is Map && raw['onlineEnabled'] == true;
    } catch (_) {
      return false;
    }
  }

  /// 为某首歌拉取歌词文本（含时间轴优先）。
  ///
  /// 兼容旧调用方：只关心"有没有歌词"时用它。
  static Future<String?> fetchForSong({
    required String songId,
    required String title,
    String? artist,
    String? album,
    Duration? duration,
    bool force = false,
  }) async {
    final result = await fetch(
      songId: songId,
      title: title,
      artist: artist,
      album: album,
      duration: duration,
      force: force,
    );
    return result.ok ? result.text : null;
  }

  /// 带状态的获取入口（界面用这个，才能把"为什么没有"说清楚）。
  static Future<OnlineLyricResult> fetch({
    required String songId,
    required String title,
    String? artist,
    String? album,
    Duration? duration,
    bool force = false,
  }) async {
    if (title.trim().isEmpty) {
      return const OnlineLyricResult(OnlineLyricStatus.notFound);
    }
    // v0.11.0 修：先看本地缓存，再看开关。
    // 之前顺序反了——用户在补齐时下过的歌词，一旦把"在线补全"开关关掉，
    // 播到那首歌仍然显示"没有歌词"，等于白下了。本地文件与开关无关。
    final cached = await _readCache(songId);
    if (cached != null) {
      return OnlineLyricResult(OnlineLyricStatus.ok, text: cached);
    }
    if (!await isEnabled()) {
      return const OnlineLyricResult(OnlineLyricStatus.disabled);
    }

    if (!force) {
      final last = _failureCooldown[songId];
      if (last != null && DateTime.now().difference(last).inSeconds < 60) {
        return const OnlineLyricResult(OnlineLyricStatus.notFound);
      }
    }

    var networkErrors = 0;
    var anyReachable = false;
    var anyTimeout = false;
    final details = <String>[];

    // 源 0（v0.18.5）：用户导入的歌词插件。
    //
    // 为什么放在 LRCLIB 前面：用户专门导入了插件，就是希望它先说话；
    // 插件没结果（或没导入插件）时立刻落回原来的 LRCLIB 链路，
    // 所以"填网址"那条路的行为一点没变。
    final plugin = await LyricsPluginService.fetchForSong(
      title: title.trim(),
      artist: artist,
      album: album,
      duration: duration,
    );
    if (plugin.text != null) {
      await _writeCache(songId, plugin.text!);
      _failureCooldown.remove(songId);
      return OnlineLyricResult(
        OnlineLyricStatus.ok,
        text: plugin.text,
        detail: plugin.detail,
      );
    }
    if (plugin.detail != null && plugin.detail!.isNotEmpty) {
      details.add(plugin.detail!);
    }

    // 源 1：LRCLIB 兼容库（用户导入的优先，内置库兜底）。
    final custom = await customSources();
    final bases = <String>[...custom, builtinBase];
    for (final base in bases) {
      final lrclib = await _fromLrclib(
        base: Uri.parse(base),
        title: title.trim(),
        artist: (artist ?? '').trim(),
        album: (album ?? '').trim(),
        duration: duration,
      );
      if (lrclib.text != null) {
        await _writeCache(songId, lrclib.text!);
        _failureCooldown.remove(songId);
        return OnlineLyricResult(OnlineLyricStatus.ok, text: lrclib.text);
      }
      if (lrclib.networkError) networkErrors++;
      if (lrclib.timeOut) anyTimeout = true;
      if (lrclib.reached) anyReachable = true;
      final host = Uri.tryParse(base)?.host ?? base;
      details.add('$host:${lrclib.timeOut ? t('连接超时') : lrclib.networkError ? t('网络失败') : t('无结果')}');
    }

    // 源 2：lyrics.ovh（只有纯文本，做兜底；LRCLIB 被墙时它常能通）。
    final ovhArtist = (artist ?? '').trim();
    if (ovhArtist.isNotEmpty) {
      final ovh = await _fromLyricsOvh(title: title.trim(), artist: ovhArtist);
      if (ovh.text != null) {
        await _writeCache(songId, ovh.text!);
        _failureCooldown.remove(songId);
        return OnlineLyricResult(OnlineLyricStatus.ok, text: ovh.text);
      }
      if (ovh.networkError) networkErrors++;
      if (ovh.timeOut) anyTimeout = true;
      if (ovh.reached) anyReachable = true;
      details.add(t('lyrics.ovh:{0}').replaceAll('{0}', '${ovh.networkError ? t('网络失败') : t('无结果')}'));
    } else {
      details.add(t('lyrics.ovh:跳过（没有歌手名）'));
    }

    _failureCooldown[songId] = DateTime.now();
    if (anyTimeout) details.add(t('有资源库连接超时'));
    // 只要有一个源真的连上了（哪怕是 404），就说明网络没问题，只是库里没有这首歌。
    final status = (!anyReachable && networkErrors > 0)
        ? OnlineLyricStatus.networkError
        : OnlineLyricStatus.notFound;
    AppLog.w('lyrics', '在线歌词未取到', detail: details.join(' / '));
    return OnlineLyricResult(status, detail: details.join(' / '));
  }

  // ── 源 1：LRCLIB ──

  static Future<_SourceResult> _fromLrclib({
    required Uri base,
    required String title,
    required String artist,
    required String album,
    Duration? duration,
  }) async {
    var networkError = false;
    var timeOut = false;
    var reached = false;

    // v0.11.0 修 400：LRCLIB 的 /api/get 要求 track/artist/album/duration **四个都齐**，
    // 少一个直接回 400（日志里那一串"在线歌词接口返回 400 | lrclib.net"就是它）。
    // 本地歌经常没有专辑或时长 → 这种歌直接跳过精确查询，走 /api/search。
    final canExact = album.isNotEmpty &&
        duration != null &&
        duration.inSeconds > 0 &&
        artist.isNotEmpty;
    if (canExact) {
      final exact = await _getJson(
        _getUri(base, {
          'track_name': title,
          'artist_name': artist,
          'album_name': album,
          'duration': duration.inSeconds.toString(),
        }),
      );
      networkError |= exact.networkError;
      timeOut |= exact.timeOut;
      reached = exact.statusCode != null;
      final fromExact = _textOf(exact.json);
      if (fromExact != null) return _SourceResult(fromExact, reached: true);
    }

    // 模糊搜索：先 track+artist，再退回整串关键词（很多歌的标签里带后缀）。
    final searches = <Map<String, String>>[
      {
        'track_name': title,
        if (artist.isNotEmpty) 'artist_name': artist,
      },
      if (artist.isNotEmpty) {'q': '$title $artist'} else {'q': title},
    ];
    for (final params in searches) {
      final search = await _getJson(_searchUri(base, params));
      networkError |= search.networkError;
      timeOut |= search.timeOut;
      reached |= search.statusCode != null;
      final list = search.json;
      if (list is List) {
        for (final item in list) {
          final text = _textOf(item);
          if (text != null) return _SourceResult(text, reached: true);
        }
      }
    }
    return _SourceResult(null,
        networkError: networkError, reached: reached, timeOut: timeOut);
  }

  // ── 源 2：lyrics.ovh（免费、无需密钥；只有纯文本） ──

  static Future<_SourceResult> _fromLyricsOvh({
    required String title,
    required String artist,
  }) async {
    final uri = Uri.https('api.lyrics.ovh', '/v1/${Uri.encodeComponent(artist)}/${Uri.encodeComponent(title)}');
    final response = await _getJson(uri);
    if (response.networkError) {
      return const _SourceResult(null, networkError: true);
    }
    final reached = response.statusCode != null;
    final json = response.json;
    if (json is Map) {
      final lyrics = json['lyrics'];
      if (lyrics is String && lyrics.trim().length > 10) {
        return _SourceResult(_cleanOvh(lyrics), reached: true);
      }
    }
    return _SourceResult(null, reached: reached);
  }

  /// lyrics.ovh 返回的正文带 `\r\n` 与首行标题，简单规整成可显示的纯文本。
  static String _cleanOvh(String raw) {
    final lines = raw
        .replaceAll('\r', '')
        .split('\n')
        .map((l) => l.trimRight())
        .toList();
    while (lines.isNotEmpty && lines.first.trim().isEmpty) {
      lines.removeAt(0);
    }
    return lines.join('\n').trim();
  }

  /// 从一条 LRCLIB 记录里取歌词：优先带时间轴的，其次纯文本。
  static String? _textOf(Object? json) {
    if (json is! Map) return null;
    final synced = json['syncedLyrics'];
    if (synced is String && synced.trim().length > 10) return synced.trim();
    final plain = json['plainLyrics'];
    if (plain is String && plain.trim().length > 10) return plain.trim();
    return null;
  }

  static Future<_HttpResult> _getJson(Uri uri, {int timeoutSeconds = 8}) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..userAgent = _userAgent;
    try {
      final request = await client.getUrl(uri).timeout(
            Duration(seconds: timeoutSeconds),
          );
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(
            Duration(seconds: timeoutSeconds + 2),
          );
      if (response.statusCode != 200) {
        // 404 = 库里没有，属正常；其它状态码记一条日志便于排查。
        if (response.statusCode != 404) {
          AppLog.w('lyrics', '在线歌词接口返回 ${response.statusCode}',
              detail: uri.host);
        }
        await response.drain<void>();
        return _HttpResult(null, statusCode: response.statusCode);
      }
      final body = await response.transform(utf8.decoder).join();
      if (body.isEmpty) return const _HttpResult(null);
      return _HttpResult(jsonDecode(body), statusCode: 200);
    } catch (e) {
      AppLog.w('lyrics', '在线歌词请求失败', detail: '${uri.host}: $e');
      return _HttpResult(null,
          networkError: true, timeOut: e is TimeoutException);
    } finally {
      client.close(force: true);
    }
  }

  // ── 本地缓存 ──
  //
  // 历史 bug（第十批用户反馈"放这首歌却是另一首歌的歌词"）：
  // 旧实现把 songId 清洗后**截断到 80 字符**当文件名。而本地歌曲的 songId 是
  // `local:/storage/emulated/0/Music/xxx/歌名.mp3`，同一目录下前 80 个字符完全
  // 相同 → 几十首歌共用同一个 .lrc 文件，后下载的歌词把前面的覆盖了。
  // 现在改为 128 位哈希（双 FNV-1a）当文件名，碰撞概率可忽略，且不依赖路径长度。
  //
  // 持久性：缓存放在 ApplicationDocumentsDirectory（覆盖安装保留），
  // 并按最后访问时间做 LRU 清理（默认保留 180 天、最多 4000 首），
  // 避免用户反馈的"越堆越多还找不到用不上"。

  /// 缓存最多保留的歌词文件数。
  static const int _maxCachedFiles = 4000;

  /// 缓存最长保留天数（按最后访问时间）。
  static const int _maxCacheAgeDays = 180;

  static Directory? _cacheDirCache;

  static Future<Directory?> _cacheDir() async {
    if (_cacheDirCache != null) return _cacheDirCache;
    try {
      final base = await getApplicationDocumentsDirectory();
      final dir = Directory('${base.path}/lyrics_cache');
      if (!await dir.exists()) await dir.create(recursive: true);
      _cacheDirCache = dir;
      return dir;
    } catch (_) {
      return null;
    }
  }

  /// 稳定的缓存键：4 段 32 位 FNV-1a → 32 位十六进制。
  ///
  /// 为什么要 4 段：Dart 的 int 是有符号 64 位，`toUnsigned(64)` 再
  /// `toRadixString` 在负数时会带 '-'，当文件名不合法。用 32 位掩码逐段算，
  /// 结果永远是非负的 8 位十六进制，拼起来 32 位，碰撞概率可忽略。
  static String cacheKeyOf(String songId) {
    const seeds = <int>[0x811c9dc5, 0x01000193, 0x9e3779b9, 0x85ebca6b];
    final units = songId.codeUnits;
    final buffer = StringBuffer();
    for (final seed in seeds) {
      var h = seed;
      for (var i = 0; i < units.length; i++) {
        h = (h ^ (units[i] + i)) & 0xFFFFFFFF;
        h = (h * 0x01000193) & 0xFFFFFFFF;
        h ^= (h >> 13);
      }
      buffer.write(h.toRadixString(16).padLeft(8, '0'));
    }
    return buffer.toString();
  }

  static Future<File?> _cacheFile(String songId) async {
    final dir = await _cacheDir();
    if (dir == null) return null;
    return File('${dir.path}/${cacheKeyOf(songId)}.lrc');
  }

  /// 是否已有这首的在线歌词缓存（补齐服务用来跳过重复下载）。
  static Future<bool> hasCache(String songId) async {
    final file = await _cacheFile(songId);
    return file != null && await file.exists();
  }

  static Future<String?> _readCache(String songId) async {
    final file = await _cacheFile(songId);
    if (file == null || !await file.exists()) return null;
    try {
      final text = await file.readAsString();
      if (text.trim().isEmpty) return null;
      // 触碰 mtime：LRU 清理据此判断"最近还在用"。
      unawaited(file.setLastModified(DateTime.now()));
      return text.trim();
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeCache(String songId, String text) async {
    final file = await _cacheFile(songId);
    if (file == null) return;
    try {
      await file.writeAsString(text, flush: true);
    } catch (e) {
      AppLog.w('lyrics', '歌词缓存写入失败', detail: '$e');
    }
  }

  /// 删除一首歌的在线歌词缓存（用户手动"重新联网找"时用）。
  static Future<void> evict(String songId) async {
    final file = await _cacheFile(songId);
    if (file == null) return;
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// 写入一首"外部来源"的歌词缓存（v0.12 批次：WebDAV 同目录 .lrc 预下载）。
  ///
  /// WebDAV 目录里的歌配了同名 .lrc 时，浏览页会把它下到这里——
  /// 之后歌词管线读缓存就直接命中，不需要联网搜索。
  static Future<void> writeExternalCache(String songId, String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    await _writeCache(songId, trimmed);
  }

  /// LRU 清理：删除过旧文件，再按数量裁剪到上限。
  ///
  /// 返回删掉的文件数（启动后台跑一次即可，不阻塞前台）。
  static Future<int> pruneCache() async {
    final dir = await _cacheDir();
    if (dir == null) return 0;
    var removed = 0;
    try {
      final entries = <MapEntry<File, DateTime>>[];
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.lrc')) continue;
        try {
          entries.add(MapEntry(entity, await entity.lastModified()));
        } catch (_) {}
      }
      final now = DateTime.now();
      for (final entry in entries) {
        if (now.difference(entry.value).inDays > _maxCacheAgeDays) {
          try {
            await entry.key.delete();
            removed++;
          } catch (_) {}
        }
      }
      final alive = entries.where((e) => now.difference(e.value).inDays <= _maxCacheAgeDays).toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      for (var i = _maxCachedFiles; i < alive.length; i++) {
        try {
          await alive[i].key.delete();
          removed++;
        } catch (_) {}
      }
      if (removed > 0) {
        AppLog.i('lyrics', '歌词缓存清理完成', detail: '删除 $removed 个过期文件');
      }
    } catch (e) {
      AppLog.w('lyrics', '歌词缓存清理失败', detail: '$e');
    }
    return removed;
  }

  /// 启动维护：清掉旧版碰撞缓存目录 + 按 LRU 裁剪。
  ///
  /// 旧版（v0.9.8 及以前）把 songId 截断 80 字符当文件名，同一目录的歌互相覆盖，
  /// 内容本身可能是**错的**，所以不迁移、直接丢弃（迁移只会把错误延续下去）。
  static Future<void> maintainCache() async {
    try {
      final legacyBase = await getApplicationSupportDirectory();
      final legacy = Directory('${legacyBase.path}/lyrics');
      if (await legacy.exists()) {
        await legacy.delete(recursive: true);
        AppLog.i('lyrics', '已清理旧版歌词缓存（文件名会碰撞，内容不可靠）');
      }
    } catch (_) {}
    await pruneCache();
  }

  /// 已缓存的歌词数量（设置页展示"已缓存 N 首"用）。
  static Future<int> cacheCount() async {
    final dir = await _cacheDir();
    if (dir == null) return 0;
    var count = 0;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File && entity.path.endsWith('.lrc')) count++;
      }
    } catch (_) {}
    return count;
  }
}

/// 单源结果（内部用）。
class _SourceResult {
  const _SourceResult(
    this.text, {
    this.networkError = false,
    this.reached = false,
    this.timeOut = false,
  });

  final String? text;
  final bool networkError;

  /// 是否真的收到过对方响应（哪怕是 404）。用来区分"网不通"与"库里没有"。
  final bool reached;

  /// 是否因超时失败（界面据此提示"该资源库连接超时"）。
  final bool timeOut;
}

/// HTTP 结果（内部用）：区分"没内容"与"网络失败"。
class _HttpResult {
  const _HttpResult(this.json,
      {this.statusCode, this.networkError = false, this.timeOut = false});
  final Object? json;
  final int? statusCode;
  final bool networkError;
  final bool timeOut;
}
