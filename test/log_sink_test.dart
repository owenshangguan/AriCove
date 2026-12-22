// 测试：日志落盘 v0.16.0 整改——自动清理（10 天 / 10MB）与分时段读取。
//
// 用临时目录注入 LogFileSink（不碰真实应用目录）；
// 直接以"应用日志单行格式"写文件，验证 cleanup 与 readSince 的口径。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:local_music_player/核心层/本地存储/日志落盘.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('aricove_log_test');
    await LogFileSink.instance.init(tmp);
  });

  tearDown(() async {
    // Windows 下必须先关句柄，否则文件占用导致目录删不掉。
    await LogFileSink.instance.close();
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  File logFile(String name) => File('${tmp.path}/logs/$name');

  Future<void> writeLines(File f, List<String> isoTimes) async {
    await f.parent.create(recursive: true);
    final sb = StringBuffer();
    for (final t in isoTimes) {
      sb.writeln('${t.substring(0, 23)} I [test] 条目');
    }
    await f.writeAsString(sb.toString());
  }

  test('超过 10 天的日志文件被自动删除，新文件保留', () async {
    final oldF = logFile('app.log.old');
    await writeLines(oldF, ['2020-01-01 00:00:00.000']);
    // 把修改时间拨到 11 天前。
    await oldF.setLastModified(DateTime.now().subtract(const Duration(days: 11)));

    await LogFileSink.instance.init(tmp);

    expect(await oldF.exists(), isFalse, reason: '超 10 天的旧日志应被删除');
  });

  test('总量超 10MB 时从最旧的文件开始删（当前 app.log 保留）', () async {
    final big = logFile('app.log.old');
    await big.parent.create(recursive: true);
    await big.writeAsBytes(List.filled(11 * 1024 * 1024, 0x61));
    await big.setLastModified(DateTime.now().subtract(const Duration(days: 1)));

    await LogFileSink.instance.init(tmp);

    // 11MB > 10MB：.old 被删掉（它是唯一可牺牲的文件），app.log 保留。
    expect(await big.exists(), isFalse, reason: '超总量上限的最旧日志应被删除');
  });

  test('readSince 只保留截止时间之后的行', () async {
    final now = DateTime.now();
    final old = now.subtract(const Duration(hours: 2));
    await writeLines(logFile('app.log'), [
      old.toIso8601String(),
      now.toIso8601String(),
    ]);

    final text = await LogFileSink.instance.readSince(const Duration(hours: 1));

    expect(text.contains(old.toIso8601String().substring(0, 23)), isFalse,
        reason: '2 小时前的行不应出现在"近 1 小时"里');
    expect(text.contains(now.toIso8601String().substring(0, 23)), isTrue);
  });

  test('readSince 覆盖 .old 轮转文件', () async {
    final now = DateTime.now();
    await writeLines(logFile('app.log.old'), [now.toIso8601String()]);
    await logFile('app.log').writeAsString('');

    final text = await LogFileSink.instance.readSince(const Duration(hours: 1));

    expect(text.contains(now.toIso8601String().substring(0, 23)), isTrue);
  });
}
