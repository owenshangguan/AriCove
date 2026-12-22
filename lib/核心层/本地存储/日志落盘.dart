// 本地存储：日志落盘（LogFileSink）。
//
// 维护通道（用户反馈链路）：
//   · 所有 [AppLog] 条目经本 sink 追加写入应用文档目录下的日志文件；
//   · 用户在"设置 → 日志查看"页可看最新日志、按时间段复制、清空；
//   · v0.16.0 自动清理：文件超过 10 天、或 logs 目录总量超过 10MB，
//     自动删除旧的——不再无限累积占用空间；
//   · 文件超过 [maxBytes] 自动轮转（重命名为 .old，只保留一代）。
//
// 纪律：日志只落本地，不联网、不上传（规格十七·补）；
//       写日志失败绝不抛出到业务流程（日志失败不能影响播放），只记内存缓冲。

import 'dart:io';

import '../工具/应用日志.dart';

/// 日志文件落盘器（LogFileSink）。
class LogFileSink {
  LogFileSink._();

  static final LogFileSink instance = LogFileSink._();

  /// 单文件上限（字节）：超出轮转。
  static const int maxBytes = 256 * 1024;

  /// v0.16.0：日志最长保留天数（更旧的自动删除）。
  static const int maxAgeDays = 10;

  /// v0.16.0：logs 目录总大小上限（字节），超出从最旧开始删。
  static const int maxTotalBytes = 10 * 1024 * 1024;

  File? _file;
  IOSink? _sink;

  /// 日志文件当前路径（未初始化时为 null）。
  String? get filePath => _file?.path;

  /// 初始化：绑定日志文件、挂到 AppLog.fileSink，并做一次自动清理。
  /// [directory]：日志目录（应用文档目录/logs）；测试可注入临时目录。
  Future<void> init(Directory directory) async {
    try {
      final dir = Directory('${directory.path}/logs');
      await dir.create(recursive: true);
      // 重复初始化（如测试注入不同目录）时先关掉旧句柄，避免占住旧文件。
      await close();
      _file = File('${dir.path}/app.log');
      _sink = _file!.openWrite(mode: FileMode.append);
      AppLog.fileSink = (entry) {
        // 写日志失败不影响业务：catch 后静默丢弃（内存缓冲仍有记录）。
        try {
          _sink?.writeln(entry.toLine());
        } catch (_) {}
      };
      await cleanup(dir);
      AppLog.i('log', '日志落盘已启用（保留 $maxAgeDays 天 / 上限 10MB）',
          detail: _file!.path);
    } catch (e) {
      AppLog.w('log', '日志文件初始化失败，仅保留内存日志', detail: e.toString());
    }
  }

  /// v0.16.0 自动清理：
  ///   ① 目录里修改时间超过 10 天的日志文件直接删除；
  ///   ② 目录总量超过 10MB 时，按修改时间从最旧开始删，直到达标
  ///      （当前正在写的 app.log 永远保留最后删）。
  /// 任何一步失败都静默跳过——清理不能影响日志写入本身。
  Future<void> cleanup(Directory dir) async {
    try {
      final now = DateTime.now();
      final files = (await dir.list(followLinks: false).toList())
          .whereType<File>()
          .where((f) => f.path.endsWith('.log') || f.path.endsWith('.log.old'))
          .toList()
        ..sort((a, b) {
          // 按修改时间升序（最旧在前）；app.log（当前文件）排最后兜底。
          final aCurrent = a.path == _file?.path ? 1 : 0;
          final bCurrent = b.path == _file?.path ? 1 : 0;
          if (aCurrent != bCurrent) return aCurrent - bCurrent;
          return a.lastModifiedSync().compareTo(b.lastModifiedSync());
        });
      // ① 按天清理。
      for (final f in List<File>.from(files)) {
        if (f.path == _file?.path) continue; // 当前文件轮转兜底，不按天删。
        final age = now.difference(f.lastModifiedSync());
        if (age.inDays >= maxAgeDays && await f.exists()) {
          await f.delete();
          files.remove(f);
        }
      }
      // ② 按总量清理（10MB）。
      int total() {
        var sum = 0;
        for (final f in files) {
          if (f.existsSync()) sum += f.lengthSync();
        }
        return sum;
      }

      while (total() > maxTotalBytes && files.length > 1) {
        final victim = files.first; // 最旧的（app.log 排最后不会被选中）。
        if (await victim.exists()) await victim.delete();
        files.remove(victim);
      }
    } catch (_) {}
  }

  /// 全文读取（日志查看页"复制全部"用）；文件不存在返回内存缓冲文本。
  Future<String> readAll() async => _read([_file, _oldFile].whereType<File>());

  /// 按时间段读取（v0.16.0：复制"近 1 小时/5 小时/1 天/10 天"用）。
  ///
  /// 逐行解析行首 `yyyy-MM-dd HH:mm:ss.mmm` 时间戳，只保留 >= 截止时间的行；
  /// 解析失败的行（老格式/异常行）保守保留，避免把上下文撕出空洞。
  Future<String> readSince(Duration span) async {
    final cutoff = DateTime.now().subtract(span);
    final all = await _read([_oldFile, _file].whereType<File>());
    final kept = <String>[];
    for (final line in all.split('\n')) {
      final ts = _parseLeadingTimestamp(line);
      if (ts == null || !ts.isBefore(cutoff)) kept.add(line);
    }
    if (kept.isEmpty) {
      return '${AppLog.exportText()}'; // 文件没有该时段内容时回退内存缓冲。
    }
    return kept.join('\n');
  }

  /// 关闭落盘句柄（测试/退出时用）。
  ///
  /// Windows 下句柄未关会占住 app.log，导致临时目录无法删除；
  /// 关闭后 AppLog 仍保留内存缓冲，后续 init 会重新打开。
  Future<void> close() async {
    try {
      await _sink?.flush();
      await _sink?.close();
    } catch (_) {}
    _sink = null;
  }

  /// 清空日志文件（用户手动清理）。
  Future<void> clear() async {
    try {
      final f = _file;
      if (f != null && await f.exists()) await f.writeAsString('');
      final old = _oldFile;
      if (old != null && await old.exists()) await old.writeAsString('');
      AppLog.clearBuffer();
    } catch (_) {}
  }

  /// 轮转检查：超出上限时把当前文件改名 .old 重新开写（只保留一代）。
  Future<void> rotateIfNeeded() async {
    try {
      final f = _file;
      if (f == null || !await f.exists()) return;
      if (await f.length() <= maxBytes) return;
      await _sink?.flush();
      await _sink?.close();
      final old = _oldFile;
      if (old != null && await old.exists()) await old.delete();
      await f.rename('${f.path}.old');
      _sink = f.openWrite(mode: FileMode.append);
    } catch (_) {}
  }

  // ─────────────────────────── 内部 ───────────────────────────

  File? get _oldFile {
    final f = _file;
    return f == null ? null : File('${f.path}.old');
  }

  Future<String> _read(Iterable<File> files) async {
    final parts = <String>[];
    for (final f in files) {
      try {
        if (await f.exists()) parts.add(await f.readAsString());
      } catch (_) {}
    }
    if (parts.isEmpty) return AppLog.exportText();
    return parts.join();
  }

  /// 解析行首 `yyyy-MM-dd HH:mm:ss.mmm`（[AppLog] 单行格式）；失败返回 null。
  static DateTime? _parseLeadingTimestamp(String line) {
    if (line.length < 23) return null;
    try {
      return DateTime.parse(line.substring(0, 23));
    } catch (_) {
      return null;
    }
  }
}
