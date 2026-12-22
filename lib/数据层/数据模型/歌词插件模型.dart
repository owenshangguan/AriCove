// 数据模型：用户导入的歌词插件（v0.18.5）。
//
// 为什么单独一个模型，而不是塞进 AudioSourceConfig：
//   音源管的是"搜歌 / 取播放地址"，歌词插件只管"取歌词文本"。
//   两者的列表、开关、删除必须互不影响（删掉一个歌词插件不能动到音源），
//   但**执行环境完全共用** JS 音源沙箱——所以这里只多一层配置壳，
//   [toSandboxConfig] 负责把它转成沙箱认识的 AudioSourceConfig。
//
// 兼容的两类脚本（社区现存格式）：
//   1. 洛雪音乐（LX Music）自定义源：lx.on(EVENT_NAMES.request, ...) 里
//      action === 'lyric'，返回 {lyric, tlyric, rlyric, lxlyric}；
//   2. 插件式脚本：module.exports.getLyric(musicItem)，返回
//      {rawLrc, translation} 或直接返回一段歌词字符串。
// 两类脚本无需用户手动选类型：导入后由沙箱实际执行一次来判定（见能力探测）。

import '音源配置模型.dart';

/// 用户导入的一个歌词插件。
class LyricsPluginConfig {
  const LyricsPluginConfig({
    required this.pluginId,
    required this.name,
    required this.sourceUrl,
    required this.scriptBody,
    this.origin = ImportOrigin.remoteUrl,
    this.enabled = true,
    this.order = 0,
    this.version,
  });

  /// 本地生成的唯一 ID（导入时按时间戳生成，一经生成不可变）。
  final String pluginId;

  /// 显示名称（优先取脚本头部 @name，其次文件名/地址）。
  final String name;

  /// 导入来源：本地文件路径或在线地址（仅用于展示与去重）。
  final String sourceUrl;

  /// 脚本正文。歌词插件的全部逻辑都在这里，必须原样留存，
  /// 否则"导入了却跑不了"（v0.9.8 的音源就踩过这个坑）。
  final String scriptBody;

  /// 导入方式（本地文件 / 在线地址）。
  final ImportOrigin origin;

  /// 是否参与歌词补全（导入后默认启用）。
  ///
  /// 与音源相反（音源默认停用）：歌词插件只读歌词文本、不发播放请求，
  /// 用户导入它就是为了立刻用上；加上"JS 源"全局开关这一道闸门已经够。
  final bool enabled;

  /// 列表顺序（值越小越靠前，即越优先）。
  final int order;

  /// 脚本头部 @version（没有则为 null，只用于展示）。
  final String? version;

  LyricsPluginConfig copyWith({
    String? name,
    String? sourceUrl,
    String? scriptBody,
    ImportOrigin? origin,
    bool? enabled,
    int? order,
    String? version,
  }) {
    return LyricsPluginConfig(
      pluginId: pluginId,
      name: name ?? this.name,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      scriptBody: scriptBody ?? this.scriptBody,
      origin: origin ?? this.origin,
      enabled: enabled ?? this.enabled,
      order: order ?? this.order,
      version: version ?? this.version,
    );
  }

  /// 交给 JS 沙箱执行用的等价音源配置（沙箱只认这一份结构）。
  AudioSourceConfig toSandboxConfig() {
    return AudioSourceConfig(
      sourceId: pluginId,
      name: name,
      sourceUrl: sourceUrl,
      kind: SourceKind.jsSandbox,
      format: SourceFormat.js,
      origin: origin,
      status: SourceStatus.enabled,
      sandboxAuthorized: true,
      scriptBody: scriptBody,
    );
  }

  Map<String, Object?> toJson() => {
        'id': pluginId,
        'name': name,
        'url': sourceUrl,
        'script': scriptBody,
        'origin': origin.name,
        'enabled': enabled,
        'order': order,
        'version': version,
      };

  /// 反序列化：坏数据返回 null（调用方跳过，不整表丢弃）。
  static LyricsPluginConfig? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    final script = raw['script'];
    if (id is! String || id.isEmpty) return null;
    if (name is! String || name.isEmpty) return null;
    if (script is! String || script.trim().isEmpty) return null;
    final originName = raw['origin'];
    var origin = ImportOrigin.remoteUrl;
    for (final v in ImportOrigin.values) {
      if (v.name == originName) origin = v;
    }
    return LyricsPluginConfig(
      pluginId: id,
      name: name,
      sourceUrl: raw['url'] is String ? raw['url'] as String : '',
      scriptBody: script,
      origin: origin,
      enabled: raw['enabled'] is bool ? raw['enabled'] as bool : true,
      order: raw['order'] is num ? (raw['order'] as num).toInt() : 0,
      version: raw['version'] is String ? raw['version'] as String : null,
    );
  }
}

/// 插件返回的歌词三件套（字段与 LX 官方 lyric 返回值一一对应）。
///
/// 说明：三者可能只有其一——纯插件式脚本通常只给 rawLrc；
/// 洛雪自定义源通常给 lyric（+ 可选 tlyric / lxlyric）。
class PluginLyricPayload {
  const PluginLyricPayload({
    this.lyric = '',
    this.translation = '',
    this.enhanced = '',
    this.kind = '',
  });

  /// 原文歌词（一般为 LRC；也可能是纯文本）。
  final String lyric;

  /// 翻译歌词（tlyric / translation）。
  final String translation;

  /// 逐字歌词（lxlyric，格式 `[mm:ss.xxx]<开始,时长>字`）。
  final String enhanced;

  /// 命中的接口类型：'lx'（洛雪 lyric 动作）或 'plugin'（getLyric）。
  final String kind;

  bool get isEmpty =>
      lyric.trim().isEmpty &&
      translation.trim().isEmpty &&
      enhanced.trim().isEmpty;
}

/// 插件能力探测结果（导入后立刻执行一次脚本得到，不联网取歌词）。
class PluginLyricCapability {
  const PluginLyricCapability({
    this.pluginStyle = false,
    this.lxStyle = false,
    this.lxSources = const <String>[],
    this.error,
  });

  /// 是否导出 getLyric 之类的方法。
  final bool pluginStyle;

  /// 是否注册了 LX 的 request 事件（能接 action='lyric'）。
  final bool lxStyle;

  /// LX 脚本声明的源（kw/tx/wy/kg/mg/local…）。
  final List<String> lxSources;

  /// 探测失败原因（脚本报错/超时等）。
  final String? error;

  bool get usable => error == null && (pluginStyle || lxStyle);
}
