// 数据层/取数仓库：音源导入服务（在线 / 本地 / 粘贴 三种入口统一走这里）。
//
// 用户反馈（第 7 条）：音源导入要支持在线导入和本地导入，JSON / YAML / TOML
// 三种格式默认都能解析，"用户输入后自动解析并进入导入流程"。
//
// 流程：取得文本（三种入口）→ 嗅探格式 → 解析成 Map → 宽松映射成草稿 →
// 交给设置状态层落库。任何一步失败都带中文原因返回，页面直接展示。

import 'dart:convert';
import 'dart:io';

import '../数据模型/音源配置模型.dart';
import '../../核心层/工具/应用日志.dart';
import '源配置文本解析.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 导入结果（成功时带契约与预览信息；失败时带原因）。
class SourceImportResult {
  const SourceImportResult.success({
    required this.contract,
    required this.draft,
    required this.rawPreview,
  }) : error = null;

  const SourceImportResult.failure(this.error)
      : contract = null,
        draft = null,
        rawPreview = null;

  final SourceAccessContract? contract;
  final SourceContractDraft? draft;

  /// 配置文本前 400 字（页面可以展开看"到底解析了什么"）。
  final String? rawPreview;

  final String? error;

  bool get ok => contract != null;
}

class SourceImportService {
  const SourceImportService._();

  /// 从文本导入（本地文件读出来的内容 / 用户粘贴的内容共用）。
  static SourceImportResult fromText({
    required String text,
    required String format,
    required ImportOrigin origin,
    String? fallbackName,
    String? fallbackUrl,
  }) {
    if (text.trim().isEmpty) {
      return SourceImportResult.failure(t('配置内容是空的'));
    }
    try {
      final map = parseSourceText(text, format);
      final draft = buildSourceDraft(
        map,
        format: format,
        fallbackName: fallbackName,
        fallbackUrl: fallbackUrl,
      );
      final isJs = format == 'js';
      // JS 脚本允许没有接口域名（很多脚本把域名写在函数体里动态拼接），
      // 这时用导入来源（文件路径/URL）当唯一标识，别把用户挡在门外。
      if (draft.url.isEmpty && !isJs) {
        return SourceImportResult.failure(
          t('解析成功，但配置里找不到接口地址（url / baseUrl / api / host），请补一个地址后再导入'),
        );
      }
      return SourceImportResult.success(
        contract: SourceAccessContract(
          contractVersion: draft.contractVersion,
          sourceName: draft.name,
          sourceUrl: draft.url.isEmpty ? (fallbackUrl ?? 'js://${draft.name}') : draft.url,
          kind: isJs ? SourceKind.jsSandbox : SourceKind.staticConfig,
          format: isJs
              ? SourceFormat.js
              : (format == 'yaml'
                  ? SourceFormat.yaml
                  : (format == 'toml' ? SourceFormat.toml : SourceFormat.json)),
          origin: origin,
          // 关键：把正文留下来。JS 源没正文 = 沙箱没东西可跑；
          // 静态源没 configJson = 搜索时不知道打哪个接口。
          scriptBody: isJs ? text : null,
          configJson: isJs ? null : map,
        ),
        draft: draft,
        rawPreview: text.length > 400 ? text.substring(0, 400) : text,
      );
    } on SourceTextParseException catch (e) {
      return SourceImportResult.failure(t('解析失败：{0}').replaceAll('{0}', '${e.message}'));
    } catch (e) {
      AppLog.w('source', '音源配置解析异常', detail: '$e');
      return SourceImportResult.failure(t('解析失败：{0}').replaceAll('{0}', '${e}'));
    }
  }

  /// 规范化用户粘贴的地址。
  ///
  /// 真机反馈：明明是 https 开头的正确地址却被判"需以 http 开头"。原因通常是
  /// 粘贴时混进了零宽字符/不换行空格，或协议部分被输入法写成大写/全角。
  /// 这里统一处理：去零宽字符与首尾空白 → 全角符号转半角 → 协议大小写不敏感。
  static String normalizeUrl(String raw) {
    var text = raw
        // 零宽空格/零宽连接符/BOM/不换行空格
        .replaceAll(RegExp('[\u200B-\u200D\uFEFF\u00A0]'), '')
        .replaceAll('：', ':')
        .replaceAll('／', '/')
        .trim();
    final lower = text.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      // 协议统一小写（HttpClient 也认大写，但统一后日志更清楚）。
      text = lower.startsWith('https://')
          ? 'https://${text.substring(8)}'
          : 'http://${text.substring(7)}';
      return text;
    }
    // 没写协议但看起来像域名（含点、无空格）：直接补 https://，别让用户自己补。
    if (text.contains('.') && !text.contains(' ')) {
      return 'https://$text';
    }
    return text;
  }

  /// 从在线地址导入（拉取配置文本 → 按扩展名/内容嗅探格式 → 解析）。
  static Future<SourceImportResult> fromUrl({
    required String url,
    String? fallbackName,
  }) async {
    final normalized = normalizeUrl(url);
    final lower = normalized.toLowerCase();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      return SourceImportResult.failure(
          t('地址格式不对：请填完整的 http:// 或 https:// 链接（也可只填域名）'));
    }
    if (lower.contains(' ')) {
      return SourceImportResult.failure(t('地址里不能有空格，请检查链接是否被截断'));
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..userAgent = 'AriCove/0.9.5 (source config fetch)';
    try {
      final request = await client.getUrl(Uri.parse(normalized))
          .timeout(const Duration(seconds: 10));
      final response = await request.close().timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        await response.drain<void>();
        final hint = switch (response.statusCode) {
          403 => t('（服务器拒绝访问：可能是防盗链，需要带 Referer，或该链接已失效）'),
          404 => t('（链接不存在：检查是否漏了文件名，或文件已被删除）'),
          >= 500 => t('（对方服务器出错，稍后再试）'),
          _ => '',
        };
        return SourceImportResult.failure(
            t('拉取配置失败：服务器返回 {0}{1}').replaceAll('{0}', '${response.statusCode}').replaceAll('{1}', '${hint}'));
      }
      // 配置一般是纯文本；按 UTF-8 解码，容错不抛异常。
      final bytes = await response.fold<List<int>>(
        <int>[],
        (acc, chunk) => acc..addAll(chunk),
      );
      // BOM / 零宽字符必须先去，否则"是不是网页"和格式嗅探都会被带偏。
      final text = normalizeSourceText(utf8.decode(bytes, allowMalformed: true));
      // 有些分享链接返回的是网页而不是配置文本：明确告诉用户，别让他以为是格式问题。
      final head = text.trimLeft().toLowerCase();
      if (head.startsWith('<!doctype') ||
          head.startsWith('<html') ||
          head.startsWith('<head')) {
        return SourceImportResult.failure(
            t('这个地址返回的是网页（HTML），不是音源配置文件；请填配置文件的直链地址（例如以 .js / .json / .yaml / .toml 结尾的原始文件链接）'));
      }
      if (text.trim().isEmpty) {
        return SourceImportResult.failure(t('这个地址返回了空内容，检查链接是否失效'));
      }
      final format = detectSourceFormat(text, fileName: normalized);
      return fromText(
        text: text,
        format: format,
        origin: ImportOrigin.remoteUrl,
        fallbackName: fallbackName,
        fallbackUrl: normalized,
      );
    } catch (e) {
      AppLog.w('source', '拉取音源配置失败', detail: '$e');
      return SourceImportResult.failure(
          t('拉取配置失败：{0}\n（如果是超时，多半是网络或该地址在墙外，可先下载到本地再选"本地文件"导入）').replaceAll('{0}', '${e}'));
    } finally {
      client.close(force: true);
    }
  }

  /// 从本机文件导入（系统选择器已经把文件复制进私有目录）。
  static Future<SourceImportResult> fromFile(
    String path, {
    String? fallbackName,
  }) async {
    try {
      final file = File(path);
      if (!await file.exists()) {
        return SourceImportResult.failure(t('文件不存在或已被删除'));
      }
      if (await file.length() > 2 * 1024 * 1024) {
        return SourceImportResult.failure(t('配置文件超过 2MB，已拒绝导入'));
      }
      final text = utf8.decode(await file.readAsBytes(), allowMalformed: true);
      final format = detectSourceFormat(text, fileName: path);
      return fromText(
        text: text,
        format: format,
        origin: ImportOrigin.localFile,
        fallbackName: fallbackName,
        fallbackUrl: path,
      );
    } catch (e) {
      return SourceImportResult.failure(t('读取配置文件失败：{0}').replaceAll('{0}', '${e}'));
    }
  }
}
