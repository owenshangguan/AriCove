// 数据层/取数仓库：音源配置文本解析（JSON / YAML / TOML）。
//
// 用户反馈（本批第 7 条）：音源导入要支持在线导入与本地导入，三种格式都要能解析，
// "用户输入后自动解析再导入"。
//
// 之前的状态：JSON 只能按 App 自定的严格契约解析（必须含 sourceName / sourceUrl），
// YAML、TOML 直接抛"暂不支持"——用户手里真实的源配置基本都不是我们那个格式，
// 所以导入了也用不了。
//
// 本文件做两件事：
//   1. 自己实现 YAML / TOML 的**最小可用子集**解析（不引依赖：体积纪律 + 无 GPL 风险）；
//      支持键值、嵌套缩进（YAML）、分节（TOML）、数组、字符串/数字/布尔；
//   2. 把解析结果**宽松映射**成音源契约：名称、地址字段能从常见别名里找
//      （name/title/sourceName、url/baseUrl/api/host…），找不到时用用户填的名称兜底。
// 解析失败一律抛出带中文原因的异常（页面直接展示），绝不静默返回空配置。

import 'dart:convert';

import '../../核心层/多语言/多语言服务.dart';

/// 解析失败（携带面向用户的中文原因）。
class SourceTextParseException implements Exception {
  const SourceTextParseException(this.message);
  final String message;
  @override
  String toString() => 'SourceTextParseException: $message';
}

/// 依据扩展名 / 文本特征判断格式。
String? _extOf(String? fileName) {
  if (fileName == null) return null;
  // 在线导入时传进来的是整条 URL：先切掉 query / fragment，
  // 否则 "x.js?token=1" 会被当成扩展名 "js?token=1"（用户反馈的在线导入失败之一）。
  var name = fileName;
  final q = name.indexOf('?');
  if (q >= 0) name = name.substring(0, q);
  final h = name.indexOf('#');
  if (h >= 0) name = name.substring(0, h);
  final slash = name.lastIndexOf('/');
  if (slash >= 0) name = name.substring(slash + 1);
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return null;
  return name.substring(dot + 1).toLowerCase();
}

/// 文本清洗：去掉 UTF-8 BOM 与零宽字符。
///
/// 真机反馈（第九批）：`xxx_念心音源.原生平台接口.js` 明明是以 `/**` 开头的 JS，
/// 却被判成 YAML 并报"缺少冒号: /**"。根因是文件被 Windows 编辑器保存成了
/// **带 BOM 的 UTF-8**：BOM（U+FEFF）不是 Dart 的空白字符，`trimLeft()` 去不掉，
/// 于是"以 `/*` 开头"这条判断直接失效，后面一路落到 YAML 分支。
/// 所以在**所有**格式判断与解析入口前先清洗一遍——这是同一类"看不见的字符"问题，
/// 用户粘贴的文本里也常混入零宽空格，一并处理。
String normalizeSourceText(String text) => text
    .replaceFirst('\uFEFF', '')
    .replaceAll(RegExp('[\u200B-\u200D\u2060]'), '');

/// 猜测格式：先看扩展名，再嗅探首个有效字符。
String detectSourceFormat(String text, {String? fileName}) {
  final clean = normalizeSourceText(text);
  final ext = _extOf(fileName);
  if (ext == 'json') return 'json';
  if (ext == 'yaml' || ext == 'yml') return 'yaml';
  if (ext == 'toml') return 'toml';
  // JS 音源脚本（用户真机反馈最多的那种）：.js / .mjs / .cjs。
  // 扩展名是 js 就按 js 走：脚本写法千奇百怪，"内容特征"判断经常漏
  // （第一行是注释块、函数名自定义、模块写法不同都会漏），
  // 只有"整份文件就是一个 JSON 对象"这一种例外仍按 JSON 解析。
  if (ext == 'js' || ext == 'mjs' || ext == 'cjs') {
    final head = clean.trimLeft();
    if (head.startsWith('{') && head.endsWith('}')) return 'json';
    return 'js';
  }

  final trimmed = clean.trimLeft();
  // 内容嗅探：JS 常见开头/特征（注释块、module.exports、对象赋值）。
  if (_looksLikeJs(trimmed)) return 'js';
  if (trimmed.startsWith('{')) return 'json';
  if (trimmed.startsWith('[')) {
    // 顶层数组是 JSON（[{…}] / [1,2]）；但第一行是 [section] 纯节名的是 TOML。
    final lineEnd = trimmed.indexOf('\n');
    final firstLine =
        (lineEnd < 0 ? trimmed : trimmed.substring(0, lineEnd)).trim();
    if (RegExp(r'^\[\s*[\w\-.]+\s*\]$').hasMatch(firstLine)) return 'toml';
    return 'json';
  }
  // 非 [ 开头：TOML 常见 [section] 分节；YAML 常见 "key:" 开头。
  if (RegExp(r'^\[[^\]]+\]\s*$', multiLine: true).hasMatch(trimmed)) {
    return 'toml';
  }
  if (RegExp(r'^\s*[\w".-]+\s*:', multiLine: true).hasMatch(trimmed)) {
    return 'yaml';
  }
  return 'yaml';
}

/// 统一入口：文本 + 格式 → 嵌套 Map。
Map<String, Object?> parseSourceText(String text, String format) {
  final clean = normalizeSourceText(text);
  switch (format) {
    case 'json':
      return _parseJson(clean);
    case 'js':
      try {
        return _parseJs(clean);
      } on SourceTextParseException {
        // 确实是 JS 脚本 → 保留准确的错误原因（不要退回"YAML 缺少冒号"）。
        if (_looksLikeJs(clean)) rethrow;
        // 扩展名骗人（把 YAML/TOML 存成了 .js）：按内容再解析一次。
        if (RegExp(r'^\[[^\]]+\]\s*$', multiLine: true).hasMatch(clean)) {
          return _parseToml(clean);
        }
        return _parseYaml(clean);
      }
    case 'toml':
      return _parseToml(clean);
    case 'yaml':
    default:
      return _parseYaml(clean);
  }
}

Map<String, Object?> _parseJson(String text) {
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException catch (e) {
    throw SourceTextParseException(t('JSON 格式有误：{0}').replaceAll('{0}', '${e.message}'));
  }
  if (decoded is Map) {
    return <String, Object?>{
      for (final e in decoded.entries) e.key.toString(): e.value,
    };
  }
  throw SourceTextParseException(t('JSON 顶层必须是对象（{…}）'));
}

/// 是否像 JS 音源脚本。
///
/// 真机反馈：`xxx_念心音源.原生平台接口.js` 被当成 YAML，
/// 报"YAML 缺少冒号：/**"——文件以块注释开头。
///
/// 判定放宽到"脚本里常见的语法特征"，宁可能认出来也别把脚本塞给 YAML 解析器：
/// 一旦落到 YAML，用户看到的错误就变成"缺少冒号"，完全对不上他的文件。
bool _looksLikeJs(String text) {
  final head = text.trimLeft();
  if (head.startsWith('/*') || head.startsWith('//')) return true;
  final sample = head.length > 1200 ? head.substring(0, 1200) : head;
  for (final signal in const [
    'module.exports',
    'export default',
    'exports.',
    'define(',
    'require(',
    'function ',
    '=>',
    'async ',
    'await ',
    'new Promise',
    '@name',
    'lx.',
  ]) {
    if (sample.contains(signal)) return true;
  }
  // `const xxx = {` / `let xxx = {` / `var xxx = {`
  if (RegExp(r'\b(const|let|var)\s+[\w$]+\s*=').hasMatch(sample)) return true;
  return false;
}

/// 从脚本头部注释里读 `@name` / `@version` / `@description` 之类的元信息。
///
/// 音源脚本（洛雪/念心一类）习惯在首屏 JSDoc 里写 `@name 念心音源`。
/// 这些就是作者自己给源起的名字，比正则乱抓一个 name 字段准得多。
Map<String, String> _jsHeaderMeta(String text) {
  final out = <String, String>{};
  final head = text.length > 4000 ? text.substring(0, 4000) : text;
  final pattern = RegExp(
    r'@(name|sourceName|version|description|author|homepage)[ \t]+([^\r\n*]+)',
    caseSensitive: false,
  );
  for (final match in pattern.allMatches(head)) {
    final key = match.group(1)!.toLowerCase();
    final value = match.group(2)!.trim();
    if (value.isEmpty) continue;
    out.putIfAbsent(key, () => value);
  }
  return out;
}

/// 从脚本正文里挑一个"最像接口地址"的 URL。
///
/// 没有 JS 引擎，只能按出现频次猜：脚本里反复用到的域名就是它的接口域名
/// （版权声明里的第三方链接通常只出现一两次）。返回 `scheme://host`，
/// 不带路径 —— 契约里的 sourceUrl 只作为该源的标识与请求白名单根。
String? _guessJsEndpoint(String text) {
  final matches = RegExp(r'''https?://[A-Za-z0-9._~:/?#\[\]@!$&'()*+,;=%-]+''')
      .allMatches(text);
  if (matches.isEmpty) return null;
  final weight = <String, int>{};
  var firstSeen = 0;
  final order = <String>[];
  for (final m in matches) {
    final raw = m.group(0)!.replaceAll(RegExp(r'''['"`)\]},;]+$'''), '');
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty) continue;
    // 跳过明显的文档/占位地址。
    final host = uri.host.toLowerCase();
    if (host == 'example.com' ||
        host == 'localhost' ||
        host.endsWith('github.com') ||
        host.endsWith('jsdelivr.net')) {
      continue;
    }
    final base = '${uri.scheme}://${uri.host}';
    weight.update(base, (v) => v + 1, ifAbsent: () {
      order.add(base);
      return 1;
    });
    firstSeen++;
  }
  if (weight.isEmpty || firstSeen == 0) return null;
  var best = order.first;
  var bestCount = 0;
  for (final entry in weight.entries) {
    if (entry.value > bestCount) {
      best = entry.key;
      bestCount = entry.value;
    }
  }
  return best;
}

/// JS 音源脚本 → Map（尽力而为，不引 JS 引擎）。
///
/// 真实音源脚本写法五花八门（对象字面量、单引号、无引号键、注释、函数值），
/// 这里按"由严到宽"四级尝试，只要能拿到名字/地址就能导入：
///   1. 直接按 JSON 解析（很多 .js 其实就是 JSON）；
///   2. 去注释 + 截取最外层 `{…}` 后再按 JSON 解析；
///   3. 再放宽：单引号→双引号、无引号键补引号、去尾逗号、`undefined`→null；
///   4. 正则 + 头部注释兜底：抓 @name 当名字、抓出现最多的域名当地址。
Map<String, Object?> _parseJs(String text) {
  final header = _jsHeaderMeta(text);
  Map<String, Object?> withHeader(Map<String, Object?> map) {
    final name = header['name'] ?? header['sourcename'];
    if (name != null && (map['name'] is! String || (map['name'] as String).isEmpty)) {
      map['name'] = name;
    }
    if (header['version'] != null) {
      map.putIfAbsent('version', () => header['version']);
    }
    if (header['description'] != null) {
      map.putIfAbsent('description', () => header['description']);
    }
    return map;
  }

  final stripped = _stripJsComments(text);

  Object? direct;
  try {
    direct = jsonDecode(stripped);
  } on FormatException {
    direct = null;
  }
  if (direct is Map) {
    return withHeader(<String, Object?>{
      for (final e in direct.entries) e.key.toString(): e.value,
    });
  }

  // 截取最外层对象（跳过 module.exports = / const x = 之类的头部）。
  final start = stripped.indexOf('{');
  final end = stripped.lastIndexOf('}');
  if (start >= 0 && end > start) {
    final body = stripped.substring(start, end + 1);
    Object? parsed;
    try {
      parsed = jsonDecode(body);
    } on FormatException {
      parsed = null;
    }
    if (parsed is Map) {
      return withHeader(<String, Object?>{
        for (final e in parsed.entries) e.key.toString(): e.value,
      });
    }
    try {
      final lenient = jsonDecode(_jsToJsonLoose(body));
      if (lenient is Map) {
        return withHeader(<String, Object?>{
          for (final e in lenient.entries) e.key.toString(): e.value,
        });
      }
    } on FormatException {
      // 落到下面的正则兜底。
    }
  }

  // 兜底：从脚本里直接找地址与名称，构造最小可用配置。
  final loose = <String, Object?>{};
  final urlMatch = RegExp(
    r'''(?:url|baseUrl|base_url|api|apiUrl|host|endpoint|server)\s*[:=]\s*['"`]([^'"`\s]+)['"`]''',
    caseSensitive: false,
  ).firstMatch(stripped);
  if (urlMatch != null) loose['url'] = urlMatch.group(1);
  final nameMatch = RegExp(
    r'''(?:name|sourceName|title|platform|source)\s*[:=]\s*['"`]([^'"`]+)['"`]''',
    caseSensitive: false,
  ).firstMatch(stripped);
  if (nameMatch != null) loose['name'] = nameMatch.group(1);

  // 头部注释里的 @name 优先于正文里随便抓到的 name。
  withHeader(loose);
  if (loose['url'] == null) {
    final endpoint = _guessJsEndpoint(stripped);
    if (endpoint != null) loose['url'] = endpoint;
  }
  // 脚本结构化信息：函数名与行数，仅用于导入后如实展示"识别到了什么"。
  final functions = RegExp(r'function\s+([A-Za-z_$][\w$]*)\s*\(')
      .allMatches(stripped)
      .map((m) => m.group(1)!)
      .toSet();
  if (functions.isNotEmpty) {
    loose['_functions'] = functions.take(12).toList();
  }
  loose['_lines'] = const LineSplitter().convert(stripped).length;

  if (loose['url'] == null && loose['name'] == null) {
    throw SourceTextParseException(
      t('这是一个 JS 脚本，但既没有 @name 注释、也找不到接口地址：请确认它是音源脚本，而不是普通网页脚本'),
    );
  }
  loose['_parsedFrom'] = 'js-loose';
  return loose;
}

/// 去掉 JS 注释（字符串 / 模板串内的 // 与 /* 不算注释）。
String _stripJsComments(String text) {
  final out = StringBuffer();
  var i = 0;
  String? quote;
  while (i < text.length) {
    final ch = text[i];
    final next = i + 1 < text.length ? text[i + 1] : '';
    if (quote != null) {
      out.write(ch);
      if (ch == r'\') {
        if (next.isNotEmpty) {
          out.write(next);
          i += 2;
          continue;
        }
      } else if (ch == quote) {
        quote = null;
      }
      i++;
      continue;
    }
    if (ch == '"' || ch == "'" || ch == '`') {
      quote = ch;
      out.write(ch);
      i++;
      continue;
    }
    if (ch == '/' && next == '/') {
      while (i < text.length && text[i] != '\n') {
        i++;
      }
      continue;
    }
    if (ch == '/' && next == '*') {
      i += 2;
      while (i + 1 < text.length && !(text[i] == '*' && text[i + 1] == '/')) {
        i++;
      }
      i += 2;
      continue;
    }
    out.write(ch);
    i++;
  }
  return out.toString();
}

/// 把"宽松 JS 对象字面量"转成 JSON 文本（单引号 / 裸键 / 尾逗号）。
String _jsToJsonLoose(String body) {
  final buffer = StringBuffer();
  var i = 0;
  String? quote;
  while (i < body.length) {
    final ch = body[i];
    if (quote == null) {
      if (ch == "'" || ch == '"') {
        quote = ch;
        buffer.write('"');
        i++;
        continue;
      }
      buffer.write(ch);
      i++;
      continue;
    }
    if (ch == r'\' && i + 1 < body.length) {
      final n = body[i + 1];
      // 单引号串里的 " 需要转义；其它照抄。
      buffer.write(n == '"' ? r'\"' : '\\$n');
      i += 2;
      continue;
    }
    if (ch == quote) {
      buffer.write('"');
      quote = null;
      i++;
      continue;
    }
    buffer.write(ch == '"' ? r'\"' : ch);
    i++;
  }
  var out = buffer.toString();
  // 裸键补引号：{ key:  / , key:
  out = out.replaceAllMapped(
    RegExp(r'([{,]\s*)([A-Za-z_$][\w$]*)\s*:'),
    (m) => '${m[1]}"${m[2]}":',
  );
  // 尾逗号
  out = out.replaceAll(RegExp(r',(\s*[}\]])'), r'$1');
  // 非 JSON 字面量
  out = out.replaceAll(RegExp(r'\b(undefined|NaN|Infinity)\b'), 'null');
  return out;
}

// ───────────────────────────── YAML（子集） ─────────────────────────────

Map<String, Object?> _parseYaml(String text) {
  final lines = <_YamlLine>[];
  for (final raw in const LineSplitter().convert(text)) {
    // 整行注释 / 文档分隔符
    final trimmedRight = raw.replaceAll(RegExp(r'\s+$'), '');
    if (trimmedRight.trim().isEmpty) continue;
    if (trimmedRight.trimLeft().startsWith('#')) continue;
    if (trimmedRight.trim() == '---' || trimmedRight.trim() == '...') continue;
    final indent = trimmedRight.length - trimmedRight.trimLeft().length;
    if (trimmedRight.substring(0, indent).contains('\t')) {
      throw SourceTextParseException(t('YAML 不允许用 Tab 缩进，请改用空格'));
    }
    final content = _stripYamlComment(trimmedRight.trimLeft());
    if (content.isEmpty) continue;
    lines.add(_YamlLine(indent, content));
  }
  if (lines.isEmpty) {
    throw SourceTextParseException(t('YAML 内容为空'));
  }
  var index = 0;
  final result = _parseYamlBlock(lines, index, lines.first.indent);
  index = result.$2;
  if (index < lines.length) {
    throw SourceTextParseException(t('YAML 第 {0} 行缩进不正确').replaceAll('{0}', '${index + 1}'));
  }
  final value = result.$1;
  if (value is Map<String, Object?>) return value;
  throw SourceTextParseException(t('YAML 顶层必须是键值结构'));
}

/// 去掉行尾注释（引号内的 # 不算注释）。
String _stripYamlComment(String line) {
  var inSingle = false;
  var inDouble = false;
  for (var i = 0; i < line.length; i++) {
    final ch = line[i];
    if (ch == "'" && !inDouble) inSingle = !inSingle;
    if (ch == '"' && !inSingle) inDouble = !inDouble;
    if (ch == '#' && !inSingle && !inDouble) {
      if (i == 0 || line[i - 1] == ' ') return line.substring(0, i).trimRight();
    }
  }
  return line;
}

class _YamlLine {
  const _YamlLine(this.indent, this.content);
  final int indent;
  final String content;
}

/// 递归解析一个缩进块，返回 (值, 下一个行号)。
(Object?, int) _parseYamlBlock(List<_YamlLine> lines, int start, int indent) {
  if (start >= lines.length) return (null, start);
  final isList = lines[start].content.startsWith('- ') ||
      lines[start].content == '-';
  if (isList) {
    final list = <Object?>[];
    var i = start;
    while (i < lines.length && lines[i].indent == indent) {
      final line = lines[i];
      if (!line.content.startsWith('-')) break;
      final rest = line.content.substring(1).trim();
      if (rest.isEmpty) {
        // "- " 下面跟一个嵌套块
        if (i + 1 < lines.length && lines[i + 1].indent > indent) {
          final nested = _parseYamlBlock(lines, i + 1, lines[i + 1].indent);
          list.add(nested.$1);
          i = nested.$2;
        } else {
          list.add(null);
          i++;
        }
        continue;
      }
      // "- key: value" 形式的映射项
      if (_looksLikeMapping(rest)) {
        final map = <String, Object?>{};
        final colon = _findColon(rest);
        final key = _unquote(rest.substring(0, colon).trim());
        final valueText = rest.substring(colon + 1).trim();
        if (valueText.isEmpty) {
          if (i + 1 < lines.length && lines[i + 1].indent > indent) {
            final nested = _parseYamlBlock(lines, i + 1, lines[i + 1].indent);
            map[key] = nested.$1;
            i = nested.$2;
          } else {
            map[key] = null;
            i++;
          }
        } else {
          map[key] = _parseYamlScalar(valueText);
          i++;
        }
        // 同一项的后续键（缩进比 "-" 更深）
        while (i < lines.length &&
            lines[i].indent > indent &&
            !lines[i].content.startsWith('-')) {
          final sub = _parseYamlBlock(lines, i, lines[i].indent);
          if (sub.$1 is Map) {
            map.addAll((sub.$1 as Map).cast<String, Object?>());
          }
          i = sub.$2;
        }
        list.add(map);
        continue;
      }
      list.add(_parseYamlScalar(rest));
      i++;
    }
    return (list, i);
  }

  final map = <String, Object?>{};
  var i = start;
  while (i < lines.length && lines[i].indent == indent) {
    final line = lines[i];
    final colon = _findColon(line.content);
    if (colon < 0) {
      throw SourceTextParseException(t('YAML 缺少冒号：{0}').replaceAll('{0}', '${line.content}'));
    }
    final key = _unquote(line.content.substring(0, colon).trim());
    final valueText = line.content.substring(colon + 1).trim();
    if (valueText.isEmpty) {
      if (i + 1 < lines.length && lines[i + 1].indent > indent) {
        final nested = _parseYamlBlock(lines, i + 1, lines[i + 1].indent);
        map[key] = nested.$1;
        i = nested.$2;
      } else if (i + 1 < lines.length &&
          lines[i + 1].indent == indent &&
          lines[i + 1].content.startsWith('-')) {
        final nested = _parseYamlBlock(lines, i + 1, indent);
        map[key] = nested.$1;
        i = nested.$2;
      } else {
        map[key] = null;
        i++;
      }
    } else {
      map[key] = _parseYamlScalar(valueText);
      i++;
    }
  }
  return (map, i);
}

bool _looksLikeMapping(String text) {
  final colon = _findColon(text);
  if (colon <= 0) return false;
  // "http://x" 这种不是映射（冒号后紧跟 //）
  if (text.length > colon + 1 && text[colon + 1] == '/') return false;
  return true;
}

int _findColon(String text) {
  var inSingle = false;
  var inDouble = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (ch == "'" && !inDouble) inSingle = !inSingle;
    if (ch == '"' && !inSingle) inDouble = !inDouble;
    if (ch == ':' && !inSingle && !inDouble) {
      if (i + 1 >= text.length || text[i + 1] == ' ') return i;
    }
  }
  return -1;
}

String _unquote(String text) {
  if (text.length >= 2) {
    if ((text.startsWith('"') && text.endsWith('"')) ||
        (text.startsWith("'") && text.endsWith("'"))) {
      return text.substring(1, text.length - 1);
    }
  }
  return text;
}

Object? _parseYamlScalar(String text) {
  final value = text.trim();
  if (value.isEmpty) return null;
  if (value == '~' || value.toLowerCase() == 'null') return null;
  if (value.toLowerCase() == 'true') return true;
  if (value.toLowerCase() == 'false') return false;
  if (value.startsWith('[') && value.endsWith(']')) {
    final inner = value.substring(1, value.length - 1).trim();
    if (inner.isEmpty) return <Object?>[];
    return <Object?>[
      for (final part in _splitTopLevel(inner))
        _parseYamlScalar(part),
    ];
  }
  if (value.startsWith('{') && value.endsWith('}')) {
    final inner = value.substring(1, value.length - 1).trim();
    final map = <String, Object?>{};
    if (inner.isEmpty) return map;
    for (final part in _splitTopLevel(inner)) {
      final colon = _findColon(part);
      if (colon < 0) continue;
      map[_unquote(part.substring(0, colon).trim())] =
          _parseYamlScalar(part.substring(colon + 1));
    }
    return map;
  }
  if ((value.startsWith('"') && value.endsWith('"')) ||
      (value.startsWith("'") && value.endsWith("'"))) {
    return _unquote(value);
  }
  final asInt = int.tryParse(value);
  if (asInt != null) return asInt;
  final asDouble = double.tryParse(value);
  if (asDouble != null) return asDouble;
  return value;
}

/// 按顶层逗号切分（忽略括号/引号内的逗号）。
List<String> _splitTopLevel(String text) {
  final out = <String>[];
  var depth = 0;
  var inSingle = false;
  var inDouble = false;
  var buffer = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (ch == "'" && !inDouble) inSingle = !inSingle;
    if (ch == '"' && !inSingle) inDouble = !inDouble;
    if (!inSingle && !inDouble) {
      if (ch == '[' || ch == '{') depth++;
      if (ch == ']' || ch == '}') depth--;
      if (ch == ',' && depth == 0) {
        out.add(buffer.toString().trim());
        buffer = StringBuffer();
        continue;
      }
    }
    buffer.write(ch);
  }
  if (buffer.toString().trim().isNotEmpty) out.add(buffer.toString().trim());
  return out;
}

// ───────────────────────────── TOML（子集） ─────────────────────────────

Map<String, Object?> _parseToml(String text) {
  final root = <String, Object?>{};
  var current = root;
  for (final raw in const LineSplitter().convert(text)) {
    var line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    // 去行尾注释（引号内不算）
    line = _stripTomlComment(line).trim();
    if (line.isEmpty) continue;

    if (line.startsWith('[') && line.endsWith(']')) {
      final sectionPath = line.substring(1, line.length - 1).trim();
      if (sectionPath.startsWith('[')) {
        throw SourceTextParseException(t('暂不支持 TOML 的数组表（[[…]]）'));
      }
      var node = root;
      for (final part in sectionPath.split('.')) {
        final key = _unquote(part.trim());
        final existing = node[key];
        if (existing is Map<String, Object?>) {
          node = existing;
        } else {
          final created = <String, Object?>{};
          node[key] = created;
          node = created;
        }
      }
      current = node;
      continue;
    }

    final eq = _findTomlEquals(line);
    if (eq < 0) {
      throw SourceTextParseException(t('TOML 行缺少 "="：{0}').replaceAll('{0}', '$line'));
    }
    final keyText = line.substring(0, eq).trim();
    final valueText = line.substring(eq + 1).trim();
    final keys = keyText.split('.').map((k) => _unquote(k.trim())).toList();
    var node = current;
    for (var i = 0; i < keys.length - 1; i++) {
      final existing = node[keys[i]];
      if (existing is Map<String, Object?>) {
        node = existing;
      } else {
        final created = <String, Object?>{};
        node[keys[i]] = created;
        node = created;
      }
    }
    node[keys.last] = _parseTomlValue(valueText);
  }
  return root;
}

String _stripTomlComment(String line) {
  var inSingle = false;
  var inDouble = false;
  for (var i = 0; i < line.length; i++) {
    final ch = line[i];
    if (ch == "'" && !inDouble) inSingle = !inSingle;
    if (ch == '"' && !inSingle) inDouble = !inDouble;
    if (ch == '#' && !inSingle && !inDouble) return line.substring(0, i);
  }
  return line;
}

int _findTomlEquals(String line) {
  var inSingle = false;
  var inDouble = false;
  for (var i = 0; i < line.length; i++) {
    final ch = line[i];
    if (ch == "'" && !inDouble) inSingle = !inSingle;
    if (ch == '"' && !inSingle) inDouble = !inDouble;
    if (ch == '=' && !inSingle && !inDouble) return i;
  }
  return -1;
}

Object? _parseTomlValue(String text) {
  final value = text.trim();
  if (value.isEmpty) return null;
  if (value.startsWith('[') && value.endsWith(']')) {
    final inner = value.substring(1, value.length - 1).trim();
    if (inner.isEmpty) return <Object?>[];
    return <Object?>[for (final part in _splitTopLevel(inner)) _parseTomlValue(part)];
  }
  if (value.startsWith('{') && value.endsWith('}')) {
    final map = <String, Object?>{};
    final inner = value.substring(1, value.length - 1).trim();
    if (inner.isEmpty) return map;
    for (final part in _splitTopLevel(inner)) {
      final eq = _findTomlEquals(part);
      if (eq < 0) continue;
      map[_unquote(part.substring(0, eq).trim())] =
          _parseTomlValue(part.substring(eq + 1));
    }
    return map;
  }
  if (value.toLowerCase() == 'true') return true;
  if (value.toLowerCase() == 'false') return false;
  if ((value.startsWith('"') && value.endsWith('"')) ||
      (value.startsWith("'") && value.endsWith("'"))) {
    return value.substring(1, value.length - 1);
  }
  final asInt = int.tryParse(value);
  if (asInt != null) return asInt;
  final asDouble = double.tryParse(value);
  if (asDouble != null) return asDouble;
  return value;
}

// ───────────────────────────── 宽松映射 ─────────────────────────────

/// 解析出来的音源草稿（给导入流程用；字段都可能缺失，由界面兜底）。
class SourceContractDraft {
  const SourceContractDraft({
    required this.name,
    required this.url,
    required this.contractVersion,
    required this.format,
    required this.entryCount,
    required this.summary,
  });

  final String name;
  final String url;
  final String contractVersion;
  final String format;

  /// 顶层键数量（用于界面上告诉用户"解析到了什么"）。
  final int entryCount;

  /// 一行说明（例如 "检测到 baseUrl / 3 个接口"）。
  final String summary;
}

/// 从解析结果里找"名称 / 地址"（各家配置写法不同，按常见别名依次尝试）。
SourceContractDraft buildSourceDraft(
  Map<String, Object?> map, {
  required String format,
  String? fallbackName,
  String? fallbackUrl,
}) {
  String? pick(List<String> keys) {
    for (final key in keys) {
      final value = _deepFind(map, key);
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }

  final name = pick(const [
        'sourceName',
        'name',
        'title',
        'source',
        'provider',
        'siteName',
        'displayName',
      ]) ??
      (fallbackName?.trim().isNotEmpty == true ? fallbackName!.trim() : t('未命名音源'));

  final url = pick(const [
        'sourceUrl',
        'url',
        'baseUrl',
        'base_url',
        'api',
        'apiUrl',
        'host',
        'endpoint',
        'server',
      ]) ??
      (fallbackUrl ?? '');

  final version = pick(const ['contractVersion', 'version', 'schemaVersion']) ?? '1.0';

  final isJs = format == 'js';
  final functions = map['_functions'];
  // 下划线开头的是解析器自己的元信息（函数名/行数），不是用户的配置项，
  // 展示数量时排掉，免得出现"识别到 5 个配置项"里混着 _parsedFrom。
  final visibleCount = map.keys.where((k) => !k.startsWith('_')).length;
  final summary = isJs
      ? (t('JS 脚本 · 识别到 {0} 个配置项').replaceAll('{0}', '$visibleCount') +
          (functions is List && functions.isNotEmpty
              ? t(' · 函数 {0}').replaceAll('{0}', '${functions.join(' / ')}')
              : '') +
          (url.isEmpty
              ? t(' · 未找到接口域名')
              : t(' · 接口 {0}').replaceAll('{0}', '$url')))
      : (t('识别到 {0} 个顶层配置项').replaceAll('{0}', '$visibleCount') +
          (url.isEmpty ? t(' · 未找到接口地址，将用你填写的地址') : ''));

  return SourceContractDraft(
    name: name,
    url: url,
    contractVersion: version,
    format: format,
    entryCount: visibleCount,
    summary: summary,
  );
}

/// 深度优先找键（顶层优先，其次一层嵌套）。
/// 键比较宽松：忽略大小写，`-` / `_` 视为等价（baseUrl = base_url = base-url）。
Object? _deepFind(Map<String, Object?> map, String key) {
  String norm(String k) => k.toLowerCase().replaceAll(RegExp(r'[_\-]'), '');
  final target = norm(key);
  final direct = map[key];
  if (direct != null) return direct;
  for (final entry in map.entries) {
    if (norm(entry.key) == target) return entry.value;
  }
  for (final entry in map.entries) {
    final value = entry.value;
    if (value is Map) {
      final hit = _deepFind(
        <String, Object?>{for (final e in value.entries) e.key.toString(): e.value},
        key,
      );
      if (hit != null) return hit;
    }
  }
  return null;
}
