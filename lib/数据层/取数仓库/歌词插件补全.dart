// 数据层/取数仓库：歌词插件补全（v0.18.5）。
//
// 用户需求（原话）："歌词补全现在只支持网址，能不能也支持插件导入，
// 兼容别家的插件，比如歌词千寻、歌词网"。
//
// 本文件负责三件事：
//   1. 插件的存取（本地文件导入 / 插件地址导入都一样存成脚本正文）；
//   2. 把歌名/歌手喂给插件、把插件返回的歌词文本取回来；
//   3. 把结果归一化成**现有歌词结构**：一段 LRC 文本（含时间轴与 offset 处理），
//      没有时间轴就按纯文本降级（界面照旧显示，只是不做卡拉 OK）。
//
// 边界（不夸大）：
//   · 执行环境复用 JS 音源沙箱（同一个 MethodChannel、同一套 30 秒原生超时 /
//     36 秒 Dart 超时与错误回传），不新增任何脚本执行面；
//   · 只取歌词文本，不抓音频、不下载音频；
//   · "填网址"（LRCLIB 兼容库）那条链路一字未改，插件只是多出来的一个源。

import 'dart:async';

import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/工具/应用日志.dart';
import '../../核心层/多语言/多语言服务.dart';
import '../数据模型/歌词插件模型.dart';
import '../数据模型/音源配置模型.dart';
import 'js源沙箱.dart';

// ─────────────────────────────────────────────────────────────────────────────
// 一、纯函数：插件歌词 → 现有歌词结构
// ─────────────────────────────────────────────────────────────────────────────

/// LRC 时间标签（与 核心层/工具/歌词行.dart 的解析规则保持一致）。
const String _lrcTagPattern = r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]';

final RegExp _lrcTag = RegExp(_lrcTagPattern);
final RegExp _offsetTag =
    RegExp(r'\[offset:\s*([+-]?\d+)\]', caseSensitive: false);

/// 文本清洗：去 BOM / 零宽字符，统一换行，去首尾空行。
///
/// 为什么要做：插件返回的歌词常带 BOM（`\uFEFF`）与 `\r\n`，
/// 现有解析器按 `\n` 切行，留着 BOM 会让第一行的时间标签永远匹配不上。
String normalizePluginLyricText(String raw) {
  var s = raw.replaceAll('\uFEFF', '');
  s = s.replaceAll(RegExp('[\u200B-\u200D\u2060]'), '');
  s = s.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final lines = s.split('\n').map((l) => l.trimRight()).toList();
  while (lines.isNotEmpty && lines.first.trim().isEmpty) {
    lines.removeAt(0);
  }
  while (lines.isNotEmpty && lines.last.trim().isEmpty) {
    lines.removeLast();
  }
  return lines.join('\n');
}

/// 文本里是否有时间轴（决定界面要不要做逐行同步）。
bool pluginLyricHasTimeline(String text) => _lrcTag.hasMatch(text);

/// 读取 `[offset:+500]` 元信息（毫秒；没有则为 0）。
///
/// 语义与 LRC/ID3 一致：正值表示歌词应**提前**显示，即每个时间标签减去 offset。
int readLrcOffsetMs(String text) {
  final m = _offsetTag.firstMatch(text);
  if (m == null) return 0;
  return int.tryParse(m.group(1) ?? '') ?? 0;
}

String _formatTag(int ms) {
  final safe = ms < 0 ? 0 : ms;
  final minutes = safe ~/ 60000;
  final seconds = (safe % 60000) ~/ 1000;
  final millis = safe % 1000;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  final xxx = millis.toString().padLeft(3, '0');
  return '[$mm:$ss.$xxx]';
}

int _tagMillis(RegExpMatch m) {
  final minutes = int.tryParse(m.group(1) ?? '') ?? 0;
  final seconds = int.tryParse(m.group(2) ?? '') ?? 0;
  final fracRaw = m.group(3);
  var millis = 0;
  if (fracRaw != null && fracRaw.isNotEmpty) {
    millis = fracRaw.length == 1
        ? int.parse(fracRaw) * 100
        : fracRaw.length == 2
            ? int.parse(fracRaw) * 10
            : int.parse(fracRaw);
  }
  return minutes * 60000 + seconds * 1000 + millis;
}

/// 把 `[offset:N]` 实际作用到每一行时间标签上，并去掉元信息行。
///
/// 为什么必须落到时间戳上：现有歌词管线（parseLrcLines / LyricView）只认
/// 时间标签、忽略 `[offset:]`。不换算的话，插件给的偏移会被整条丢掉，
/// 表现为"歌词整体快/慢半秒"。
String applyLrcOffset(String text, int offsetMs) {
  if (offsetMs == 0) return text;
  final out = <String>[];
  for (final line in text.split('\n')) {
    // 纯元信息行（[offset:...]）：偏移已落到下面的时间戳上，这行不再保留。
    if (line.replaceAll(_offsetTag, '').trim().isEmpty) continue;
    final matches = _lrcTag.allMatches(line);
    if (matches.isEmpty) {
      out.add(line);
      continue;
    }
    final content = line.replaceAll(_lrcTag, '').trim();
    if (content.isEmpty) continue;
    for (final m in matches) {
      out.add('${_formatTag(_tagMillis(m) - offsetMs)}$content');
    }
  }
  return out.join('\n');
}

/// 把洛雪逐字歌词（`[00:00.000]<0,36>测<36,36>试`）降级成普通逐行 LRC。
///
/// 用在哪：部分插件只给 lxlyric 不给 lyric；逐字格式现有渲染器不认，
/// 这里按整行合并，至少保证"有时间轴、能滚、能高亮"。
String lrcFromLxEnhanced(String enhanced) {
  final out = <String>[];
  for (final line in enhanced.split('\n')) {
    final m = _lrcTag.firstMatch(line);
    if (m == null) continue;
    var content = line.substring(m.end);
    content = content.replaceAll(RegExp(r'<[^>]*>'), '');
    content = content.trim();
    if (content.isEmpty) continue;
    out.add('${m.group(0)}$content');
  }
  return out.join('\n');
}

/// 插件返回 → 可直接落进现有歌词结构的文本（null = 这条插件没给歌词）。
///
/// 优先级：原文 lyric → 逐字降级 → 翻译（都没有才是 null）。
/// 无时间轴的纯文本原样返回：界面按纯文本降级显示，不再做同步高亮。
String? lyricTextFromPayload(PluginLyricPayload payload) {
  var raw = payload.lyric.trim();
  if (raw.isEmpty) raw = lrcFromLxEnhanced(payload.enhanced).trim();
  if (raw.isEmpty) raw = payload.translation.trim();
  if (raw.isEmpty) return null;
  var text = normalizePluginLyricText(raw);
  if (text.trim().isEmpty) return null;
  final offset = readLrcOffsetMs(text);
  if (offset != 0) {
    text = normalizePluginLyricText(applyLrcOffset(text, offset));
  }
  if (text.trim().isEmpty) return null;
  return text;
}

/// 从脚本头部注释里取 @version（只用于展示）。
String? pluginVersionOf(String script) {
  final head = script.length > 4000 ? script.substring(0, 4000) : script;
  final m = RegExp(r'@version[ \t]+([^\r\n*]+)').firstMatch(head);
  final v = m?.group(1)?.trim();
  return (v == null || v.isEmpty) ? null : v;
}

// ─────────────────────────────────────────────────────────────────────────────
// 二、插件存取（落盘在设置表，键名 SettingsKeys.lyricsPlugins）
// ─────────────────────────────────────────────────────────────────────────────

class LyricsPluginStore {
  const LyricsPluginStore._();

  static List<LyricsPluginConfig> _cache = const <LyricsPluginConfig>[];
  static bool _loaded = false;

  /// 读回插件列表（缓存优先；[force] 强制重读）。
  static Future<List<LyricsPluginConfig>> list({bool force = false}) async {
    if (_loaded && !force) return _cache;
    _loaded = true;
    final store = SettingsStore.instance;
    if (!store.isAttached) return _cache;
    try {
      final raw = await store.readJson(SettingsKeys.lyricsPlugins);
      if (raw is List) {
        final out = <LyricsPluginConfig>[];
        for (final item in raw) {
          final plugin = LyricsPluginConfig.fromJson(item);
          if (plugin != null) out.add(plugin);
        }
        out.sort((a, b) => a.order.compareTo(b.order));
        _cache = out;
      }
    } catch (e) {
      AppLog.w('lyrics', '歌词插件列表读取失败', detail: '$e');
    }
    return _cache;
  }

  static Future<void> saveAll(List<LyricsPluginConfig> plugins) async {
    _cache = List<LyricsPluginConfig>.from(plugins);
    _loaded = true;
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    try {
      await store.writeJson(
        SettingsKeys.lyricsPlugins,
        [for (final p in _cache) p.toJson()],
      );
    } catch (e) {
      AppLog.w('lyrics', '歌词插件列表保存失败', detail: '$e');
    }
  }

  /// 新增一个插件（自动排到末尾）。
  static Future<LyricsPluginConfig> add({
    required String name,
    required String sourceUrl,
    required String scriptBody,
    required ImportOrigin origin,
  }) async {
    final current = await list();
    final plugin = LyricsPluginConfig(
      pluginId: 'lyric.${DateTime.now().microsecondsSinceEpoch}',
      name: name.trim().isEmpty ? t('未命名歌词插件') : name.trim(),
      sourceUrl: sourceUrl,
      scriptBody: scriptBody,
      origin: origin,
      enabled: true,
      order: current.length,
      version: pluginVersionOf(scriptBody),
    );
    await saveAll(<LyricsPluginConfig>[...current, plugin]);
    return plugin;
  }

  static Future<void> setEnabled(String pluginId, bool enabled) async {
    final current = await list();
    await saveAll([
      for (final p in current)
        p.pluginId == pluginId ? p.copyWith(enabled: enabled) : p,
    ]);
  }

  static Future<void> remove(String pluginId) async {
    final current = await list();
    final next = <LyricsPluginConfig>[
      for (final p in current)
        if (p.pluginId != pluginId) p,
    ];
    await saveAll([
      for (var i = 0; i < next.length; i++) next[i].copyWith(order: i),
    ]);
  }

  /// 移动顺序（歌词补全按列表顺序尝试，越靠前越优先）。
  static Future<void> move(String pluginId, int delta) async {
    final current = await list();
    final index = current.indexWhere((p) => p.pluginId == pluginId);
    if (index < 0) return;
    final target = index + delta;
    if (target < 0 || target >= current.length) return;
    final next = <LyricsPluginConfig>[...current];
    final moved = next.removeAt(index);
    next.insert(target, moved);
    await saveAll([
      for (var i = 0; i < next.length; i++) next[i].copyWith(order: i),
    ]);
  }

  /// 测试用：清空内存缓存（不写盘）。
  static void resetCacheForTest() {
    _cache = const <LyricsPluginConfig>[];
    _loaded = false;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 三、取歌词（供 OnlineLyricsService 调用）
// ─────────────────────────────────────────────────────────────────────────────

/// 一次插件取歌词的结果。
class PluginLyricAttempt {
  const PluginLyricAttempt({this.text, this.pluginName, this.detail});

  /// 归一化后的歌词文本（null = 没有插件给到歌词）。
  final String? text;

  /// 命中的插件名。
  final String? pluginName;

  /// 失败原因摘要（写进日志与联网提示的明细里，不假装成功）。
  final String? detail;

  bool get ok => text != null;
}

class LyricsPluginService {
  const LyricsPluginService._();

  /// 按列表顺序逐个插件尝试；第一个给出歌词的立即返回。
  ///
  /// 与音源沙箱共用同一通道：单个插件超时 30 秒（原生）/ 36 秒（Dart），
  /// 超时或报错只影响这一个插件，继续试下一个。
  static Future<PluginLyricAttempt> fetchForSong({
    required String title,
    String? artist,
    String? album,
    Duration? duration,
  }) async {
    if (title.trim().isEmpty) return const PluginLyricAttempt();
    final all = await LyricsPluginStore.list();
    final enabled = <LyricsPluginConfig>[
      for (final p in all)
        if (p.enabled) p,
    ];
    if (enabled.isEmpty) return const PluginLyricAttempt();

    if (!JsSourceSandbox.instance.supported) {
      return PluginLyricAttempt(
        detail: t('当前平台没有 JS 沙箱（只有 Android 版内置）'),
      );
    }
    final gate = await jsGateMessage();
    if (gate != null) return PluginLyricAttempt(detail: gate);

    final failures = <String>[];
    final keyword = [title.trim(), (artist ?? '').trim()]
        .where((s) => s.isNotEmpty)
        .join(' ');
    for (final plugin in enabled) {
      try {
        final payload = await JsSourceSandbox.instance.fetchLyric(
          plugin.toSandboxConfig(),
          keyword: keyword,
          title: title.trim(),
          artist: (artist ?? '').trim(),
          album: (album ?? '').trim(),
          duration: duration,
        );
        final text = lyricTextFromPayload(payload);
        if (text != null) {
          AppLog.i(
            'lyrics',
            '插件歌词命中',
            detail: '${plugin.name} · ${text.length} 字 · '
                '${pluginLyricHasTimeline(text) ? '有时间轴' : '纯文本'}',
          );
          return PluginLyricAttempt(
            text: text,
            pluginName: plugin.name,
            detail: '${t('插件')} ${plugin.name}',
          );
        }
        failures.add('${plugin.name}:${t('没有返回歌词')}');
      } on JsSandboxException catch (e) {
        failures.add('${plugin.name}:${e.message}');
      } catch (e) {
        failures.add('${plugin.name}:$e');
      }
    }
    return PluginLyricAttempt(detail: failures.join(' / '));
  }

  /// JS 全局闸门：歌词插件与音源脚本走同一套授权，不另开口子。
  ///
  /// 返回 null = 可以执行；否则返回给用户看的一句话。
  static Future<String?> jsGateMessage() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return null;
    try {
      final sandbox = await store.read(SettingsKeys.jsSandbox);
      if (sandbox == '0') {
        return t('JS 沙箱已关闭：歌词插件跑不起来（设置 → 音源与联网 → JS 沙箱）');
      }
      final authorized = await store.read(SettingsKeys.jsSourceAuthorized);
      if (authorized != '1') {
        return t('JS 源开关没打开：歌词插件不会运行（设置 → 音源与联网 → JS 音源）');
      }
    } catch (_) {}
    return null;
  }

  /// 导入后能力探测（不联网取歌词）：只执行脚本，看它注册了哪种歌词接口。
  static Future<PluginLyricCapability> capabilityOf(String scriptBody) async {
    if (scriptBody.trim().isEmpty) {
      return PluginLyricCapability(error: t('脚本正文是空的'));
    }
    if (!JsSourceSandbox.instance.supported) {
      return PluginLyricCapability(
        error: t('当前平台没有 JS 沙箱（只有 Android 版内置）'),
      );
    }
    final config = AudioSourceConfig(
      sourceId: 'lyric.probe',
      name: 'lyric.probe',
      sourceUrl: 'js://probe',
      kind: SourceKind.jsSandbox,
      format: SourceFormat.js,
      origin: ImportOrigin.remoteUrl,
      status: SourceStatus.enabled,
      sandboxAuthorized: true,
      scriptBody: scriptBody,
    );
    try {
      return await JsSourceSandbox.instance.probeLyric(config);
    } on JsSandboxException catch (e) {
      return PluginLyricCapability(error: e.message);
    } catch (e) {
      return PluginLyricCapability(error: '$e');
    }
  }

  /// 单个插件的真实取词（界面"测试"按钮用）：返回归一化文本或原因。
  static Future<PluginLyricAttempt> fetchWith(
    LyricsPluginConfig plugin, {
    required String keyword,
    String? album,
    Duration? duration,
  }) async {
    final gate = await jsGateMessage();
    if (gate != null) return PluginLyricAttempt(detail: gate);
    if (!JsSourceSandbox.instance.supported) {
      return PluginLyricAttempt(
        detail: t('当前平台没有 JS 沙箱（只有 Android 版内置）'),
      );
    }
    try {
      final payload = await JsSourceSandbox.instance.fetchLyric(
        plugin.toSandboxConfig(),
        keyword: keyword,
        title: keyword,
        artist: '',
        album: (album ?? '').trim(),
        duration: duration,
      );
      final text = lyricTextFromPayload(payload);
      if (text == null) {
        return PluginLyricAttempt(detail: t('插件没有返回可用歌词（可能没收录这首歌）'));
      }
      return PluginLyricAttempt(
        text: text,
        pluginName: plugin.name,
        detail: '${t('插件')} ${plugin.name}',
      );
    } on JsSandboxException catch (e) {
      return PluginLyricAttempt(detail: e.message);
    } catch (e) {
      return PluginLyricAttempt(detail: '$e');
    }
  }
}
