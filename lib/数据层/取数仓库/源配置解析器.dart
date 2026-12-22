// 取数仓库层：源配置解析器（SourceConfigParser）。
//
// 职责边界（规格文档第九节第 2 条）：
//   静态配置源支持 JSON / YAML / TOML 三种文本格式，
//   **解析后统一转内部音源对象**（SourceAccessContract），
//   内部逻辑只认这一份结构 —— 上层与播放链路永远看不到"原始格式"。
//
// 本阶段范围：
//   · 建好抽象接口 + 三种格式的解析器注册位 + 统一转换出口；
//   · JSON 解析器用 Dart SDK 内建的 dart:convert 完成"文本 → 契约"的纯函数映射
//     （不涉及网络、不涉及播放，属数据结构转换，不是功能实现）；
//   · YAML / TOML 解析器为占位：本阶段不引入解析依赖（体积控制原则），
//     调用时显式抛 UnsupportedFormatError，绝不静默返回空配置。
//
// 后续实装须知（第四阶段）：
//   引入 YAML / TOML 解析包前，必须先核对 LICENSE（仅接受 MIT/Apache/BSD），
//   并在根目录 THIRD_PARTY_NOTICES.md 登记；禁止引入 GPL/AGPL/CC-NC 的解析库。

import 'dart:convert';

import '../数据模型/音源配置模型.dart';
import '源配置文本解析.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 源配置解析失败异常（SourceConfigParseException）。
///
/// 用途：把"格式错误 / 缺字段 / 版本不支持"统一向上抛出，
/// 由设置状态层捕获后在音源管理页提示（规格要求：出错必须提示，禁止空抓错）。
class SourceConfigParseException implements Exception {
  const SourceConfigParseException(this.message, {this.cause});

  /// 面向用户的中文提示文案（页面直接展示）。
  final String message;

  /// 底层原始异常（便于日志定位；不直接展示给用户）。
  final Object? cause;

  @override
  String toString() => 'SourceConfigParseException: $message';
}

/// 不支持的配置格式异常（UnsupportedFormatError）。
///
/// 场景：YAML/TOML 解析器尚未实装，或用户提供了未知扩展名。
/// 必须显式抛出而不是返回空对象，避免"导入成功但源不可用"的幽灵问题。
class UnsupportedFormatError extends SourceConfigParseException {
  UnsupportedFormatError(SourceFormat format)
      : super(t('暂不支持 {0} 格式的配置文件（本阶段仅 JSON 可解析，YAML/TOML 将在后续阶段实装）').replaceAll('{0}', '${format.name.toUpperCase()}'));
}

/// 源配置解析器抽象接口（SourceConfigParser）。
///
/// 实现约定：
/// 1. 输入是**已经取得的配置文本**（本地文件读取或 HTTP 拉取由取数仓库完成，
///    解析器不碰文件系统与网络，保持纯函数）；
/// 2. 输出统一为 [SourceAccessContract]，解析失败必须抛 [SourceConfigParseException]；
/// 3. 不得执行配置文本中的任何"代码"，只做数据结构解析（JS 源不走本接口）。
abstract class SourceConfigParser {
  /// 本解析器负责的格式（注册表按此键索引）。
  SourceFormat get format;

  /// 把配置文本解析为统一契约。
  ///
  /// [rawText] 原始配置文本（UTF-8 解码后的字符串）。
  /// 抛出：[SourceConfigParseException] 及其子类。
  SourceAccessContract parse(String rawText);
}

/// 把任意格式解析出来的 Map 宽松映射为契约（v0.9.5）。
///
/// 为什么宽松：用户手里的源配置几乎都不是 App 自定的那套严格字段名，
/// 常见写法是 `name`/`url`/`baseUrl`/`api`/`host`。这里按别名找，
/// 找得到就用，找不到才报"缺少接口地址"，而不是一上来就要求特定字段名。
SourceAccessContract _contractFromMap(
  Map<String, Object?> map, {
  required SourceFormat format,
}) {
  final draft = buildSourceDraft(map, format: format.name);
  if (draft.url.isEmpty) {
    throw SourceConfigParseException(
      t('配置里找不到接口地址：请确保有 url / baseUrl / api / host 其中一个字段'),
    );
  }
  return SourceAccessContract(
    contractVersion: draft.contractVersion,
    sourceName: draft.name,
    sourceUrl: draft.url,
    kind: SourceKind.staticConfig,
    format: format,
    origin: ImportOrigin.remoteUrl,
  );
}

/// JSON 配置解析器（JsonSourceConfigParser）。
///
/// 用 SDK 内建 dart:convert，不新增依赖。期望的配置结构（最小必需字段）：
/// ```json
/// {
///   "contractVersion": "1.0",
///   "sourceName": "用户自命名",
///   "sourceUrl": "https://example.invalid/config",
///   "kind": "staticConfig",
///   "format": "json",
///   "origin": "remoteUrl"
/// }
/// ```
/// 说明：`sourceUrl` 指该源自身的接口地址；App 只向用户填写的这个地址发请求，
/// 禁止向任何第三方转发（版权与隐私红线）。
class JsonSourceConfigParser implements SourceConfigParser {
  const JsonSourceConfigParser();

  @override
  SourceFormat get format => SourceFormat.json;

  @override
  SourceAccessContract parse(String rawText) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawText);
    } on FormatException catch (error) {
      // JSON 语法错误：转成用户可读提示，保留原始异常便于日志。
      throw SourceConfigParseException(t('配置文件不是合法的 JSON，请检查格式'), cause: error);
    }

    if (decoded is! Map) {
      throw SourceConfigParseException(t('配置文件顶层必须是对象（键值结构）'));
    }
    final map = <String, Object?>{
      for (final entry in decoded.entries) entry.key.toString(): entry.value,
    };

    // 严格契约（含 sourceName + sourceUrl）优先，保持老配置原样可用。
    final hasStrict = map['sourceName'] is String && map['sourceUrl'] is String;
    if (hasStrict) {
      return SourceAccessContract(
        contractVersion: map['contractVersion'] is String
            ? map['contractVersion']! as String
            : '1.0',
        sourceName: (map['sourceName']! as String).trim(),
        sourceUrl: (map['sourceUrl']! as String).trim(),
        kind: _parseEnum(
          map['kind'],
          SourceKind.values,
          SourceKind.staticConfig,
          'kind',
        ),
        format: _parseEnum(
          map['format'],
          SourceFormat.values,
          SourceFormat.json,
          'format',
        ),
        origin: _parseEnum(
          map['origin'],
          ImportOrigin.values,
          ImportOrigin.remoteUrl,
          'origin',
        ),
      );
    }
    // 宽松映射：用户自己的配置写法（name/url/baseUrl…）。
    return _contractFromMap(map, format: SourceFormat.json);
  }

  /// 把配置里的字符串映射为枚举值；未填则用默认值，填错则显式报错。
  T _parseEnum<T extends Enum>(
    Object? raw,
    List<T> values,
    T fallback,
    String key,
  ) {
    if (raw == null) return fallback;
    if (raw is! String) {
      throw SourceConfigParseException(t('字段 {0} 必须是字符串').replaceAll('{0}', '${key}'));
    }
    for (final value in values) {
      if (value.name == raw) return value;
    }
    throw SourceConfigParseException(
      t('字段 {0} 的取值 "{1}" 不受支持，可选：{2}').replaceAll('{0}', '${key}').replaceAll('{1}', '${raw}').replaceAll('{2}', '${values.map((v) => v.name).join(' / ')}'),
    );
  }
}

/// YAML 配置解析器（YamlSourceConfigParser；本阶段占位）。
///
/// 实装步骤（第四阶段）：
/// 1. 选一个 MIT/Apache/BSD 的 YAML 解析包并核对 LICENSE，登记 THIRD_PARTY_NOTICES.md；
/// 2. 解析结果（Map）复用 JsonSourceConfigParser 的字段映射逻辑
///    （建议把 _requireString/_parseEnum 抽成共享工具，避免两份校验代码漂移）；
/// 3. 保持输出结构完全等于 [SourceAccessContract]，上层无需感知格式差异。
class YamlSourceConfigParser implements SourceConfigParser {
  const YamlSourceConfigParser();

  @override
  SourceFormat get format => SourceFormat.yaml;

  @override
  SourceAccessContract parse(String rawText) {
    // v0.9.5：用自带的 YAML 子集解析（不引第三方包），再宽松映射为契约。
    try {
      final map = parseSourceText(rawText, 'yaml');
      return _contractFromMap(map, format: SourceFormat.yaml);
    } on SourceTextParseException catch (e) {
      throw SourceConfigParseException(e.message, cause: e);
    }
  }
}

/// TOML 配置解析器（TomlSourceConfigParser；本阶段占位）。
///
/// 实装要求与 YAML 相同：先核对 LICENSE、再统一映射为 [SourceAccessContract]。
class TomlSourceConfigParser implements SourceConfigParser {
  const TomlSourceConfigParser();

  @override
  SourceFormat get format => SourceFormat.toml;

  @override
  SourceAccessContract parse(String rawText) {
    // v0.9.5：自带 TOML 子集解析（键值 / [分节] / 数组 / 内联表）。
    try {
      final map = parseSourceText(rawText, 'toml');
      return _contractFromMap(map, format: SourceFormat.toml);
    } on SourceTextParseException catch (e) {
      throw SourceConfigParseException(e.message, cause: e);
    }
  }
}

/// 解析器注册表（SourceConfigParserRegistry）。
///
/// 唯一取解析器的入口：上层只说"我要解析这个格式"，
/// 不关心具体是哪个类；新增格式只需在此注册，不动调用方。
class SourceConfigParserRegistry {
  SourceConfigParserRegistry._();

  /// 全局唯一实例（无状态，可安全共享）。
  static final SourceConfigParserRegistry instance =
      SourceConfigParserRegistry._();

  /// 已注册的解析器（键=格式）。
  final Map<SourceFormat, SourceConfigParser> _parsers = {
    SourceFormat.json: const JsonSourceConfigParser(),
    SourceFormat.yaml: const YamlSourceConfigParser(),
    SourceFormat.toml: const TomlSourceConfigParser(),
  };

  /// 按格式取解析器；格式未注册时抛 [UnsupportedFormatError]。
  SourceConfigParser parserFor(SourceFormat format) {
    final parser = _parsers[format];
    if (parser == null) throw UnsupportedFormatError(format);
    return parser;
  }

  /// 统一解析出口：文本 + 格式 → 内部音源契约。
  ///
  /// [rawText] 配置文本；[format] 由文件扩展名或用户选择决定。
  /// 抛出：[SourceConfigParseException]（含格式不支持、语法错误、缺字段）。
  SourceAccessContract parse(String rawText, SourceFormat format) {
    return parserFor(format).parse(rawText);
  }

  /// 按文件扩展名推断静态配置格式（本地文件导入时用）。
  ///
  /// 支持 .json / .yaml / .yml / .toml（大小写不敏感）；无法识别返回 null，
  /// 由调用方提示用户手动选择格式 —— 不猜格式，避免把 YAML 当 JSON 解析后报错迷惑用户。
  SourceFormat? formatFromExtension(String filePath) {
    final dotIndex = filePath.lastIndexOf('.');
    if (dotIndex < 0 || dotIndex == filePath.length - 1) return null;
    final ext = filePath.substring(dotIndex + 1).toLowerCase();
    switch (ext) {
      case 'json':
        return SourceFormat.json;
      case 'yaml':
      case 'yml':
        return SourceFormat.yaml;
      case 'toml':
        return SourceFormat.toml;
      default:
        return null;
    }
  }
}
