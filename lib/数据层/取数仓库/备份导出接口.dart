// 数据层/取数仓库：本地备份/导出接口（规格十二·补 D9）。
//
// 需求：本地导出歌单与设置，**不上传**；导入前先预览内容与版本，避免覆盖错数据。
// 本阶段只定接口、预览结构、错误类型，不实现序列化与文件读写。

import '../数据模型/播放日常模型.dart';

/// 备份文件格式（BackupFileFormat）。
///
/// 说明：只做"本地文件"，不涉及任何云同步；
/// 格式需带版本号，升级后可做迁移，避免旧备份导入即崩。
enum BackupFileFormat {
  /// JSON（可读、易调试，体积略大）——首期采用
  json,

  /// 压缩包（含封面等附件，体积小）——后期可选
  archive,
}

/// 备份文件头（BackupManifest）：不读全量数据也能预览内容。
class BackupManifest {
  const BackupManifest({
    required this.formatVersion,
    required this.appVersion,
    required this.createdAt,
    required this.scope,
    this.songCount = 0,
    this.playlistCount = 0,
    this.markCount = 0,
  });

  /// 备份格式版本（如 '1.0'）；导入时按此判断兼容性。
  final String formatVersion;

  /// 生成备份的 App 版本（便于排查"老版本备份"）。
  final String appVersion;

  /// 备份生成时间。
  final DateTime createdAt;

  /// 包含的内容范围。
  final BackupScope scope;

  /// 摘要：歌曲数 / 歌单数 / 标记数（UI 预览用，不代表文件完整大小）。
  final int songCount;
  final int playlistCount;
  final int markCount;
}

/// 导入预览（BackupPreview）：在真正写入前给用户看"会导入什么"。
class BackupPreview {
  const BackupPreview({
    required this.manifest,
    required this.filePath,
    required this.bytes,
    this.warnings = const <String>[],
  });

  /// 文件头信息。
  final BackupManifest manifest;

  /// 文件路径。
  final String filePath;

  /// 文件大小（字节）。
  final int bytes;

  /// 警告（如"包含音源私有地址"、"版本较旧"）；UI 应展示并要求确认。
  final List<String> warnings;
}

/// 备份错误（BackupException）。
class BackupException implements Exception {
  const BackupException(this.message);

  /// 用户可读说明。
  final String message;

  @override
  String toString() => 'BackupException: $message';
}

/// 备份服务抽象（BackupService）。
///
/// 实现约定：
/// 1. 只写本地文件（应用文档目录或用户通过系统选择器指定的目录）；
/// 2. 导出内容按 [BackupScope] 过滤，未选中的项不得写入文件；
/// 3. 导入必须是"先预览 → 用户确认 → 再写入"，禁止静默覆盖；
/// 4. 导入失败要保留原数据（先写临时表/文件，成功后再替换）。
abstract class BackupService {
  /// 导出到本地文件。
  ///
  /// 参数 [scope]：导出范围（默认只含设置/歌单/标记/队列快照）；
  /// 参数 [targetDirectory]：目标目录；null 表示应用默认导出目录。
  Future<BackupResult> export({
    required BackupScope scope,
    String? targetDirectory,
  });

  /// 读取备份文件头与预览信息（不写入任何数据）。
  Future<BackupPreview> preview(String filePath);

  /// 执行导入（调用前必须已完成预览与用户确认）。
  ///
  /// 参数 [mode]：导入策略（合并/覆盖）；合并时同 ID 以文件内容为准，冲突项记入日志。
  Future<void> import(String filePath, {ImportMode mode = ImportMode.merge});
}

/// 导入策略（ImportMode）。
enum ImportMode {
  /// 合并：保留本机数据，同 ID 项以备份内容覆盖。
  merge,

  /// 覆盖：清空对应类别后写入备份内容。
  replace,
}
